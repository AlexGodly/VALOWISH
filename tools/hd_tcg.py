#!/usr/bin/env python3
"""Sharper pictures for card games that only exist as tiny scans.

TCGplayer's Dice Masters cards are 200 x 282 pixels, far too small for a card on
a phone or a computer. This makes each one larger once with the same free
upscaler as the VALORANT art (tools/hd_art.py) and keeps it in
data/hd/tcg/<game>/<card>.webp, 640 pixels wide.

  python tools/hd_tcg.py          makes the missing ones (SHARD=i TOTAL=n)
  python tools/hd_tcg.py --link   points the games' card lists at them
"""
import io
import json
import os
import re
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GAMES = ['dicemasters']
WIDTH = 640
SITE = 'https://alexgodly.github.io/VALOWISH/data/hd/tcg'
TCG = 'https://tcgplayer-cdn.tcgplayer.com/product/{}_in_1000x1000.jpg'


def folder(game):
    return os.path.join(ROOT, 'data', 'hd', 'tcg', game)


def source(row):
    """The product whose picture a card shows, or None when it has none."""
    own = str(row[5]) if len(row) > 5 else ''
    if own == 'none':
        return None
    m = re.search(r'/(\d+)(?:_in_1000x1000\.jpg|_\d+w\.jpg|\.webp)', own)
    return m.group(1) if m else None if own else str(row[0])


def read(game):
    path = os.path.join(ROOT, 'data', 'tcg', f'{game}.json')
    with open(path, encoding='utf-8') as f:
        return path, json.load(f)


def link():
    for game in GAMES:
        path, j = read(game)
        have = {f[:-5] for f in os.listdir(folder(game))} if os.path.isdir(folder(game)) else set()
        if not have:
            continue
        n = 0
        for row in j['cards']:
            s = source(row)
            if s is None:
                continue
            del row[5:]
            if s in have:
                n += 1
                if s != str(row[0]):
                    row.append(f'{SITE}/{game}/{s}.webp')
            else:
                row.append(TCG.format(s))
        j['img'] = f'{SITE}/{game}/{{id}}.webp'
        # Small cards use it too: the shop's own small picture is the blurry scan.
        j['thumb'] = ''
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(j, f, ensure_ascii=False, separators=(',', ':'))
        print(f'{game}: {n} cards with a sharp picture')


def main():
    from PIL import Image
    import hd_art
    shard, total = int(os.environ.get('SHARD', '0')), int(os.environ.get('TOTAL', '1'))
    net, t0, done = None, time.time(), 0
    for game in GAMES:
        ids = sorted({s for s in map(source, read(game)[1]['cards']) if s})
        todo = [s for i, s in enumerate(ids) if i % total == shard and not os.path.exists(os.path.join(folder(game), s + '.webp'))]
        print(f'{game}: {len(todo)} to make', flush=True)
        os.makedirs(folder(game), exist_ok=True)
        for s in todo:
            if time.time() - t0 > hd_art.BUDGET:
                print('time budget reached, the rest is done next run', flush=True)
                return
            try:
                src = Image.open(io.BytesIO(hd_art.get(TCG.format(s)))).convert('RGB')
                big = src
                if src.width < 420:
                    net = net or hd_art.load_model('/tmp/anime6b.pth')
                    big = hd_art.upscale4(net, src).convert('RGB')
                if big.width > WIDTH:
                    big = big.resize((WIDTH, round(big.height * WIDTH / big.width)), Image.LANCZOS)
                big.save(os.path.join(folder(game), s + '.webp'), 'WEBP', quality=80, method=6)
                done += 1
                if done % 20 == 0:
                    print(f'{done}/{len(todo)} in {time.time() - t0:.0f}s', flush=True)
            except Exception as e:  # a bad picture shouldn't stop the rest
                print(f'skipped {s}: {e}', file=sys.stderr, flush=True)
    print(f'made {done}', flush=True)


if __name__ == '__main__':
    link() if '--link' in sys.argv else main()
