#!/usr/bin/env python3
"""HD VALORANT art for VALOWISH (website v94 / app 16.2).

Riot only publishes gun buddies and flex at 128 x 128 and player cards at
268 x 640, which look soft on big cards, phones and desktop. This makes HD
copies once with Real-ESRGAN (the anime 6B model, made for drawn art) and keeps
them in the website repo, served by GitHub Pages:

  data/hd/buddies/<uuid>.webp      512 x 512 (4x), transparency kept
  data/hd/flex/<uuid>.webp         512 x 512 (4x), transparency kept
  data/hd/playercards/<uuid>.webp  536 x 1280 (2x)
  data/hd/playercards-wide/<uuid>.webp   904 x 256 (2x, the profile banner)
  data/hd/playercards-small/<uuid>.webp  512 x 512 (4x, the square picture)
  data/hd/skins/<chroma uuid>.webp       3x (1536 wide), every gun skin variant

Only new items are processed, so later runs take seconds. Run with
SHARD=i TOTAL=n to split the work between jobs.
"""
import io
import json
import os
import sys
import time
import urllib.request

import numpy as np
import torch
from PIL import Image
from torch import nn
from torch.nn import functional as F

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'data', 'hd')
MODEL_URL = 'https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.2.4/RealESRGAN_x4plus_anime_6B.pth'
API = 'https://valorant-api.com/v1/'
BUDGET = float(os.environ.get('BUDGET_MIN', '300')) * 60  # stop before the job's time limit


# ------------------------------------------------------------ Real-ESRGAN (RRDBNet)

class RDB(nn.Module):
    def __init__(self, f=64, g=32):
        super().__init__()
        self.conv1 = nn.Conv2d(f, g, 3, 1, 1)
        self.conv2 = nn.Conv2d(f + g, g, 3, 1, 1)
        self.conv3 = nn.Conv2d(f + 2 * g, g, 3, 1, 1)
        self.conv4 = nn.Conv2d(f + 3 * g, g, 3, 1, 1)
        self.conv5 = nn.Conv2d(f + 4 * g, f, 3, 1, 1)
        self.lrelu = nn.LeakyReLU(0.2, True)

    def forward(self, x):
        x1 = self.lrelu(self.conv1(x))
        x2 = self.lrelu(self.conv2(torch.cat((x, x1), 1)))
        x3 = self.lrelu(self.conv3(torch.cat((x, x1, x2), 1)))
        x4 = self.lrelu(self.conv4(torch.cat((x, x1, x2, x3), 1)))
        x5 = self.conv5(torch.cat((x, x1, x2, x3, x4), 1))
        return x5 * 0.2 + x


class RRDB(nn.Module):
    def __init__(self, f=64, g=32):
        super().__init__()
        self.rdb1, self.rdb2, self.rdb3 = RDB(f, g), RDB(f, g), RDB(f, g)

    def forward(self, x):
        return self.rdb3(self.rdb2(self.rdb1(x))) * 0.2 + x


class RRDBNet(nn.Module):
    def __init__(self, blocks=6, f=64, g=32):
        super().__init__()
        self.conv_first = nn.Conv2d(3, f, 3, 1, 1)
        self.body = nn.Sequential(*[RRDB(f, g) for _ in range(blocks)])
        self.conv_body = nn.Conv2d(f, f, 3, 1, 1)
        self.conv_up1 = nn.Conv2d(f, f, 3, 1, 1)
        self.conv_up2 = nn.Conv2d(f, f, 3, 1, 1)
        self.conv_hr = nn.Conv2d(f, f, 3, 1, 1)
        self.conv_last = nn.Conv2d(f, 3, 3, 1, 1)
        self.lrelu = nn.LeakyReLU(0.2, True)

    def forward(self, x):
        feat = self.conv_first(x)
        feat = feat + self.conv_body(self.body(feat))
        feat = self.lrelu(self.conv_up1(F.interpolate(feat, scale_factor=2, mode='nearest')))
        feat = self.lrelu(self.conv_up2(F.interpolate(feat, scale_factor=2, mode='nearest')))
        return self.conv_last(self.lrelu(self.conv_hr(feat)))


def load_model(path):
    if not os.path.exists(path):
        urllib.request.urlretrieve(MODEL_URL, path)
    net = RRDBNet()
    state = torch.load(path, map_location='cpu', weights_only=True)
    net.load_state_dict(state.get('params_ema') or state.get('params') or state, strict=True)
    net.eval()
    torch.set_num_threads(os.cpu_count() or 2)
    return net


@torch.inference_mode()
def tiled(net, x, tile=128, pad=12, al=None):
    """Runs the model tile by tile (with overlap) so big pictures fit in memory."""
    _, _, h, w = x.shape
    out = torch.zeros((1, 3, h * 4, w * 4))
    for top in range(0, h, tile):
        for left in range(0, w, tile):
            b, r = min(top + tile, h), min(left + tile, w)
            t0, l0, b0, r0 = max(top - pad, 0), max(left - pad, 0), min(b + pad, h), min(r + pad, w)
            if al is not None and al[t0:b0, l0:r0].max() <= 0:
                continue  # nothing to see here
            part = x[:, :, t0:b0, l0:r0]
            # Small edge tiles get reflected padding so the model sees context.
            ph, pw = max(0, 16 - part.shape[2]), max(0, 16 - part.shape[3])
            if ph or pw:
                part = F.pad(part, (0, pw, 0, ph), mode='replicate')
            y = net(part)
            y = y[:, :, (top - t0) * 4:(top - t0 + b - top) * 4, (left - l0) * 4:(left - l0 + r - left) * 4]
            out[:, :, top * 4:b * 4, left * 4:r * 4] = y
    return out.clamp(0, 1)


@torch.inference_mode()
def upscale4(net, img):
    """4x: the colours through the model, transparency with a Lanczos resize."""
    rgba = img.convert('RGBA')
    a = rgba.getchannel('A')
    # Transparent pixels hold junk colour: fill them with the colour of the
    # nearest visible pixels so the model paints no halo around the edges.
    arr = np.asarray(rgba, dtype=np.float32) / 255.0
    rgb, al = arr[..., :3], arr[..., 3:4]
    if al.min() < 1:
        fill_c, fill_a = rgb * al, al.copy()
        t = torch.from_numpy(np.concatenate([fill_c, fill_a], 2)).permute(2, 0, 1)[None]
        acc = torch.zeros_like(t)
        for k in (3, 7, 15, 31, 63):
            acc = acc + F.avg_pool2d(F.pad(t, (k // 2,) * 4, mode='replicate'), k, 1)
        acc = acc[0].permute(1, 2, 0).numpy()
        fill = acc[..., :3] / np.maximum(acc[..., 3:4], 1e-4)
        rgb = np.where(al > 0, rgb, fill)
    x = torch.from_numpy(np.ascontiguousarray(rgb, dtype=np.float32)).permute(2, 0, 1)[None]
    y = tiled(net, x, al=al[..., 0])
    out = Image.fromarray((y[0].permute(1, 2, 0).numpy() * 255.0).round().astype(np.uint8), 'RGB')
    big_a = a.resize(out.size, Image.LANCZOS)
    out.putalpha(big_a)
    return out


# ------------------------------------------------------------ items

def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'VALOWISH HD art'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def items():
    out = []
    for x in json.loads(get(API + 'buddies'))['data']:
        if x.get('displayIcon'):
            out.append(('buddies', x['uuid'], x['displayIcon']))
    for x in json.loads(get(API + 'flex'))['data']:
        if x.get('displayIcon'):
            out.append(('flex', x['uuid'], x['displayIcon']))
    for x in json.loads(get(API + 'playercards'))['data']:
        if x.get('largeArt'):
            out.append(('playercards', x['uuid'], x['largeArt']))
        if x.get('wideArt'):
            out.append(('playercards-wide', x['uuid'], x['wideArt']))
        if x.get('smallArt'):
            out.append(('playercards-small', x['uuid'], x['smallArt']))
    for x in json.loads(get(API + 'weapons/skins'))['data']:
        for c in x.get('chromas') or []:
            u = c.get('fullRender') or c.get('displayIcon')
            if u:
                out.append(('skins', c['uuid'], u))
    return out


def main():
    shard, total = int(os.environ.get('SHARD', '0')), int(os.environ.get('TOTAL', '1'))
    todo = [it for i, it in enumerate(items()) if i % total == shard and not os.path.exists(os.path.join(OUT, it[0], it[1] + '.webp'))]
    print(f'{len(todo)} new pictures in shard {shard}/{total}', flush=True)
    if not todo:
        return
    net = load_model(os.path.join('/tmp', 'anime6b.pth'))
    t0 = time.time()
    done = 0
    for kind, uuid, url in todo:
        if time.time() - t0 > BUDGET:
            print('time budget reached, the rest is done next run', flush=True)
            break
        try:
            src = Image.open(io.BytesIO(get(url)))
            if src.width * src.height > 700_000:
                # Riot made this one large already: the model would run out of memory.
                print(f'large already: {kind} {uuid} {src.size}', flush=True)
                src.thumbnail((2048, 2048), Image.LANCZOS)
                os.makedirs(os.path.join(OUT, kind), exist_ok=True)
                src.save(os.path.join(OUT, kind, uuid + '.webp'), 'WEBP', quality=88, method=4, exact=False)
                continue
            big = upscale4(net, src)
            if kind in ('playercards', 'playercards-wide'):
                big = big.resize((src.width * 2, src.height * 2), Image.LANCZOS)
            if kind == 'skins':
                big = big.resize((src.width * 3, src.height * 3), Image.LANCZOS)
            os.makedirs(os.path.join(OUT, kind), exist_ok=True)
            big.save(os.path.join(OUT, kind, uuid + '.webp'), 'WEBP', quality=80 if kind == 'skins' else 88, method=6, exact=False)
            done += 1
            if done % 25 == 0:
                print(f'{done}/{len(todo)} in {time.time() - t0:.0f}s', flush=True)
        except Exception as e:  # a bad picture shouldn't stop the rest
            print(f'skipped {kind} {uuid}: {e}', file=sys.stderr, flush=True)
    print(f'made {done} HD pictures', flush=True)


if __name__ == '__main__':
    if len(sys.argv) > 2 and sys.argv[1] == '--test':
        net = load_model('/tmp/anime6b.pth')
        src = Image.open(sys.argv[2])
        t = time.time()
        upscale4(net, src).save(sys.argv[3])
        print(f'{src.size} -> 4x in {time.time() - t:.2f}s')
    else:
        main()
