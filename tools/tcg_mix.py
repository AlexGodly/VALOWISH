#!/usr/bin/env python3
"""A light taste of every card game, for the shop.

Packs, crates, the Vault, bundles and drops mix cards from every game. Asking a
phone to download every full list for that would be 22 MB, so this writes 6 small
files (data/tcg/mix/0.json to 5.json) with a random handful of every game. The
shop uses the next file every 2 months. Cards are picked by a hash, so adding new
cards to a game barely changes a file.

The Vault, its bundles and the daily drops deal from the same file for everyone,
so a card game added in the middle of a file's 2 months is written under "later":
apps use it in your own shop at once, and in the shared places from the next file.
"""
import hashlib
import json
import pathlib
from datetime import datetime, timezone

ROOT = pathlib.Path(__file__).resolve().parent.parent / 'data' / 'tcg'
SLOTS, RANDOM, RARE = 6, 112, 24


def score(slot, game, card):
    return hashlib.md5(f'{slot}:{game}:{card}'.encode()).hexdigest()


def main():
    out = ROOT / 'mix'
    out.mkdir(exist_ok=True)
    games = {}
    for f in sorted(ROOT.glob('*.json')):
        if f.name == 'index.json':
            continue
        j = json.loads(f.read_text())
        if len(j.get('cards') or []) >= 20:
            games[j.get('id') or f.stem] = j
    t = datetime.now(timezone.utc)
    period = (t.year * 12 + t.month - 1) // 2
    for slot in range(SLOTS):
        f = out / f'{slot}.json'
        was = json.loads(f.read_text()) if f.exists() else {}
        # The file in use now keeps the games it started with.
        start = set(was.get('games') or {}) if slot == period % SLOTS and was.get('period', period) == period else set()
        mix = {}
        for gid, j in games.items():
            img = j.get('img') or ''
            tiers = [(r[1] if len(r) > 1 else 3) for r in j.get('rarities') or []]
            rows = [r for r in j['cards'] if (r[5] if len(r) > 5 else '') != 'none' and (img or (len(r) > 5 and r[5]))]
            if len(rows) < 12:
                continue
            rows.sort(key=lambda r: score(slot, gid, r[0]))
            pick = rows[:RANDOM]
            rare = [r for r in rows[RANDOM:] if 0 <= (r[3] if len(r) > 3 else -1) < len(tiers) and tiers[r[3]] >= 5]
            pick += rare[:RARE]
            # Only the sets these cards are from.
            sets, seen, cards = [], {}, []
            for r in pick:
                r = list(r)
                s = r[2] if len(r) > 2 else -1
                if isinstance(s, int) and 0 <= s < len(j.get('sets') or []):
                    if s not in seen:
                        seen[s] = len(sets)
                        sets.append([0, j['sets'][s][1] if len(j['sets'][s]) > 1 else ''])
                    r[2] = seen[s]
                cards.append(r)
            mix[gid] = {'img': img, 'thumb': j.get('thumb') or '', 'sets': sets, 'rarities': j.get('rarities') or [], 'cards': cards}
        later = {g: mix.pop(g) for g in list(mix) if start and g not in start}
        text = json.dumps({'v': 1, **({'period': period} if slot == period % SLOTS else {}), 'games': mix, **({'later': later} if later else {})}, ensure_ascii=False, separators=(',', ':'))
        f.write_text(text)
        print(slot, len(mix), 'games,', len(later), 'later,', sum(len(g['cards']) for g in mix.values()), 'cards', len(text) // 1024, 'KB')


if __name__ == '__main__':
    main()
