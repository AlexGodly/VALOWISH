#!/usr/bin/env python3
"""Finds card pictures that don't exist and gives those cards another one.

Some prints (foils, promos, old sets) have no picture at the source: the CDN
answers 403 for them and the card was blank. Each game is sampled; when any
picture is missing, all of that game's are checked once, then only the missing
ones and new cards. A missing card gets the picture of the same card in another
print (row[5]), or 'none' when there isn't one: the app draws its own card.
"""
import concurrent.futures as cf
import json
import pathlib
import re
import sys
import time
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
DATA, STATE = ROOT / 'data/tcg', ROOT / 'data/tcg_pics.json'
ALWAYS = {'dicemasters', 'alphaclash'}


def there(url):
    for t in range(4):
        try:
            req = urllib.request.Request(url, method='HEAD', headers={'User-Agent': 'Mozilla/5.0 VALOWISH'})
            with urllib.request.urlopen(req, timeout=20) as r:
                return r.status == 200
        except urllib.error.HTTPError as e:
            if e.code in (403, 404):
                return False
        except Exception:
            pass
        time.sleep(1 + t)
    return True  # Not sure: leave it alone.


def base(name):
    while True:
        n = re.sub(r'\s*[(\[][^()\[\]]*[)\]]\s*$', '', name)
        if n == name or not n:
            return name.strip().lower()
        name = n


def apply(d, missing):
    """Sets row[5] of every card without a picture. Returns (borrowed, none)."""
    by_num, by_name = {}, {}
    for r in d['cards']:
        if r[0] in missing:
            continue
        by_num.setdefault((base(r[1]), r[2], r[4]), r[0])
        by_name.setdefault(base(r[1]), r[0])
    lent = none = 0
    for r in d['cards']:
        del r[5:]
        if r[0] not in missing:
            continue
        other = by_num.get((base(r[1]), r[2], r[4])) or by_name.get(base(r[1]))
        r.append(d['img'].replace('{id}', str(other)) if other else 'none')
        lent, none = lent + bool(other), none + (not other)
    return lent, none


def main():
    state = json.loads(STATE.read_text()) if STATE.exists() else {}
    with cf.ThreadPoolExecutor(24) as pool:
        for p in sorted(DATA.glob('*.json')):
            if p.name == 'index.json':
                continue
            d = json.loads(p.read_text(encoding='utf-8'))
            if 'tcgplayer-cdn' not in (d.get('thumb') or ''):
                continue
            gid, ids = d['id'], [r[0] for r in d['cards']]
            url = lambda i: d['thumb'].replace('_400w', '_200w').replace('{id}', str(i))
            known = state.get(gid)
            if known is None and gid not in ALWAYS:
                step = max(1, len(ids) // 60)
                if all(pool.map(lambda i: there(url(i)), ids[::step][:60])):
                    continue
            miss, top = set((known or {}).get('missing', [])), (known or {}).get('checked', 0)
            todo = [i for i in ids if i in miss or i > top]
            res = dict(zip(todo, pool.map(lambda i: there(url(i)), todo)))
            miss = {i for i in ids if (i in miss or i > top) and not res.get(i, True)}
            state[gid] = {'checked': max(ids), 'missing': sorted(miss)}
            lent, none = apply(d, miss)
            p.write_text(json.dumps(d, ensure_ascii=False, separators=(',', ':')), encoding='utf-8')
            print(f'{gid}: {len(todo)} checked, {len(miss)} without a picture, {lent} borrowed, {none} drawn')
    STATE.write_text(json.dumps(state, separators=(',', ':')))


if __name__ == '__main__':
    sys.exit(main())
