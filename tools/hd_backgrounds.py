#!/usr/bin/env python3
"""HD copies of the cards people use as profile backgrounds (35.0).

A card is about 700 pixels wide; a header on a computer needs 2,000 to 4,000.
This takes the few cards that are in use as a background right now (the server
gives card ids only, never who uses them) and enlarges each one once with
Real-ESRGAN, the same model as tools/hd_art.py:

  data/hd/bg/<card id, ':' written as '_'>.webp

  python tools/hd_backgrounds.py --list   how many are waiting (no model needed)
  python tools/hd_backgrounds.py          make them
"""
import io
import json
import os
import sys
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'data', 'hd', 'bg')
RPC = 'https://nbmcwhsxyvpmriyeozvh.supabase.co/rest/v1/rpc/vw_backgrounds'
KEY = 'sb_publishable_ViOtA4xlEHtICam3vvOkbQ_6K_vnjfI'
API = 'https://valorant-api.com/v1/'
WIDTH = 2560
BUDGET = float(os.environ.get('BUDGET_MIN', '40')) * 60


def get(url, data=None, headers=None):
    req = urllib.request.Request(url, data=data, headers={'User-Agent': 'VALOWISH HD art', **(headers or {})})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def name(card):
    return card.lower().replace(':', '_')


def waiting():
    ids = json.loads(get(RPC, b'{}', {'apikey': KEY, 'Content-Type': 'application/json'}))
    return [i for i in ids if not os.path.exists(os.path.join(OUT, name(i) + '.webp'))]


_api = {}


def riot(kind):
    if kind not in _api:
        _api[kind] = {x['uuid'].lower(): x for x in json.loads(get(API + kind))['data']}
    return _api[kind]


def picture(card):
    """The best original picture of a card, or None."""
    if card.startswith('tcg:'):
        _, game, cid = card.split(':', 2)
        path = os.path.join(ROOT, 'data', 'tcg', game + '.json')
        if not os.path.exists(path):
            return None
        g = json.load(open(path))
        for row in g['cards']:
            if str(row[0]).lower() == cid.lower():
                own = str(row[5]) if len(row) > 5 else ''
                if own == 'none':
                    return None
                return own.split('#')[0].replace('http://', 'https://') or g['img'].replace('{id}', str(row[0]))
        return None
    kind, _, uid = card.partition(':')
    if not uid:
        kind, uid = 'skins', card
    if kind == 'playercards':
        x = riot('playercards').get(uid)
        return x and x.get('wideArt')
    if kind == 'sprays':
        x = riot('sprays').get(uid)
        return x and (x.get('fullTransparentIcon') or x.get('displayIcon'))
    if kind in ('buddies', 'flex'):
        x = riot(kind).get(uid)
        return x and x.get('displayIcon')
    if kind == 'skins':
        x = riot('weapons/skins').get(uid)
        if x:
            return (x.get('chromas') or [{}])[0].get('fullRender') or x.get('displayIcon') or (x.get('levels') or [{}])[0].get('displayIcon')
    return None


def main():
    todo = waiting()
    print(f'{len(todo)} backgrounds waiting', flush=True)
    if '--list' in sys.argv:
        with open(os.environ.get('GITHUB_OUTPUT', os.devnull), 'a') as f:
            f.write(f'todo={len(todo)}\n')
        return
    if not todo:
        return
    from PIL import Image
    from hd_art import load_model, upscale4
    net = load_model('/tmp/anime6b.pth')
    os.makedirs(OUT, exist_ok=True)
    t0 = time.time()
    for card in todo:
        if time.time() - t0 > BUDGET:
            print('time budget reached, the rest is done next run', flush=True)
            break
        try:
            url = picture(card)
            if not url:
                print('no picture for', card)
                continue
            src = Image.open(io.BytesIO(get(url)))
            big = upscale4(net, src)
            if big.width < WIDTH and src.width < 600:
                # Riot's banners are only 452 pixels wide: a second pass.
                big = upscale4(net, big.resize((min(big.width, 1130), round(big.height * min(big.width, 1130) / big.width)), Image.LANCZOS))
            if big.width > WIDTH:
                big = big.resize((WIDTH, round(big.height * WIDTH / big.width)), Image.LANCZOS)
            if big.getchannel('A').getextrema()[0] == 255:
                big = big.convert('RGB')
            big.save(os.path.join(OUT, name(card) + '.webp'), 'WEBP', quality=88, method=6)
            print(f'{card}: {src.size} -> {big.size} at {time.time() - t0:.0f}s', flush=True)
        except Exception as e:  # one bad picture shouldn't stop the rest
            print(f'skipped {card}: {e}', flush=True)


if __name__ == '__main__':
    main()
