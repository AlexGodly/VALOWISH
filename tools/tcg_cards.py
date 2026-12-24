"""Card lists for VALOWISH Minigames' other card games (app 14.2).

Writes data/tcg/<game>.json (compact) and data/tcg/index.json, read by the app
only when a player turns that game on. Sources, both free and public:
  - tcgcsv.com: the TCGplayer catalog (sets, cards, rarities, images),
  - Riot's Legends of Runeterra Data Dragon (digital only, not on TCGplayer).
Sealed products (boxes, packs, bundles) are left out: only cards with a rarity
or a card number are kept.

File format (v1):
  {"v":1,"id","name","updated","img","thumb",
   "sets":[[id,name,abbr,date]], "rarities":[[name,tier]],
   "cards":[[cardId,name,setIndex,rarityIndex,number(,image)]]}
"img"/"thumb" turn a card id into its picture ({id}); a card with a 6th field
carries its own picture. Tier 1–6 sets the WishCoin price in the app.
"""
import json
import os
import re
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone

OUT = os.path.join(os.path.dirname(__file__), '..', 'data', 'tcg')
UA = {'User-Agent': 'VALOWISH card sync (github.com/AlexGodly/VALOWISH)'}

# id, name, TCGplayer category ids, colour.
GAMES = [
    ('pokemon', 'Pokémon TCG', [3], '#ffcb05'),
    ('digimon', 'Digimon Card Game', [63], '#f37021'),
    ('yugioh', 'Yu-Gi-Oh! TCG', [2], '#a46b2a'),
    ('mtg', 'Magic: The Gathering', [1], '#c3602d'),
    ('dbs', 'Dragon Ball Super Card Game', [27, 80], '#f7941d'),
    ('onepiece', 'One Piece Card Game', [68], '#d7261e'),
    ('lor', 'Legends of Runeterra', [], '#c89b3c'),
    ('shadowverse', 'Shadowverse Evolve', [73], '#7a5cd6'),
    ('lorcana', 'Disney Lorcana', [71], '#5b8bd9'),
    ('cookierun', 'CookieRun: Braverse', [90], '#e8a34a'),
    ('unionarena', 'Union Arena', [81], '#e2364b'),
    ('universus', 'UniVersus', [25], '#2f9ad7'),
    ('fftcg', 'Final Fantasy TCG', [24], '#5aa6e0'),
    ('gundam', 'Gundam Card Game', [86], '#3b6fd8'),
    ('riftbound', 'Riftbound', [89], '#1fa79a'),
    ('palworld', 'Palworld Card Game', [91], '#38b6e8'),
    ('cyberpunk', 'Cyberpunk TCG', [92], '#f3e600'),
]

TCGPLAYER_IMG = 'https://tcgplayer-cdn.tcgplayer.com/product/{id}_in_1000x1000.jpg'
TCGPLAYER_THUMB = 'https://tcgplayer-cdn.tcgplayer.com/product/{id}_400w.jpg'


def get(url, tries=4):
    for i in range(tries):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
                return json.loads(r.read().decode('utf-8'))
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            time.sleep(2 + i * 3)
        except Exception:
            time.sleep(2 + i * 3)
    return None


def tier(rarity: str) -> int:
    """1 common … 6 the rarest prints. Rarity names differ per game."""
    r = rarity.lower().strip()
    if not r:
        return 2
    if r in ('code card', 'don!!'):
        return 1
    if 'ultimate' in r:
        return 5
    if re.search(r'secret|hyper|manga|gold|showcase|special illustration|starlight|ghost|prismatic|quarter century|enchanted|iconic|overnumbered|serialized|god|\bsec\b|\bscr\b|\bsp\b|alternate art|alt art|treasure|\bsir\b|\bhr\b|\bur\b|epic', r):
        return 6 if re.search(r'secret|hyper|manga|gold|serialized|starlight|ghost|quarter century|enchanted|\bscr\b|\bsec\b', r) else 5
    if re.search(r'ultra|illustration|full art|legend|mythic|champion|\bsr\b|super rare|double rare|\bex\b|\bv\b|vmax|vstar|\brr\b|\brrr\b|leader|\bl\b', r):
        return 5 if re.search(r'ultra|illustration|full art|mythic|vmax|vstar|\brrr\b', r) else 4
    if re.search(r'holo|\br\b|rare|promo|\bp\b', r):
        return 4 if 'holo' in r else 3
    if re.search(r'uncommon|\bu\b|\buc\b', r):
        return 2
    if re.search(r'common|\bc\b|basic|token|energy', r):
        return 1
    return 3


def ext(p, key):
    for e in p.get('extendedData') or []:
        if e.get('name') == key or e.get('displayName') == key:
            return str(e.get('value') or '')
    return ''


def tcgplayer_game(gid, name, cats, color):
    sets, cards, rar = [], [], {}
    by_name = {}
    for cat in cats:
        groups = (get(f'https://tcgcsv.com/tcgplayer/{cat}/groups') or {}).get('results') or []
        for g in groups:
            time.sleep(0.05)
            prods = (get(f"https://tcgcsv.com/tcgplayer/{cat}/{g['groupId']}/products") or {}).get('results') or []
            kept = []
            for p in prods:
                rarity, number = ext(p, 'Rarity'), ext(p, 'Number')
                if not rarity and not number:
                    continue  # sealed product
                if not p.get('imageUrl') or rarity.lower() == 'code card':
                    continue  # no picture, or a code for the online game
                kept.append((p, rarity, number))
            if not kept:
                continue
            si = len(sets)
            sets.append([g['groupId'], g.get('name', ''), g.get('abbreviation') or '', (g.get('publishedOn') or '')[:10]])
            for p, rarity, number in kept:
                if rarity not in rar:
                    rar[rarity] = len(rar)
                name = p.get('name') or p.get('cleanName') or 'Card'
                if number and name.endswith(' - ' + number):
                    name = name[:-len(' - ' + number)]
                row = [p['productId'], name, si, rar[rarity], number]
                if gid in ('mtg', 'yugioh'):
                    # Magic and Yu-Gi-Oh! reprint the same card dozens of times: keep each
                    # card once (its newest print) so the app stays light on phones.
                    key = re.sub(r'\s*\(.*?\)|\s*\[.*?\]', '', name).strip().lower()
                    prev = by_name.get(key)
                    if prev is None or sets[prev[2]][3] < sets[si][3]:
                        by_name[key] = row
                else:
                    cards.append(row)
    if gid in ('mtg', 'yugioh'):
        cards = list(by_name.values())
    rarities = [[k, tier(k)] for k in sorted(rar, key=rar.get)]
    return {'v': 1, 'id': gid, 'name': name, 'color': color, 'img': TCGPLAYER_IMG, 'thumb': TCGPLAYER_THUMB,
            'sets': sets, 'rarities': rarities, 'cards': cards}


LOR_SETS = ['set1', 'set2', 'set3', 'set4', 'set5', 'set6', 'set6cde', 'set7', 'set7b', 'set8', 'set9']
LOR_TIER = {'common': 1, 'rare': 3, 'epic': 4, 'champion': 5, 'none': 2}


def lor_game(gid, name, color):
    sets, cards, rar = [], [], {}
    for s in LOR_SETS:
        data = get(f'https://dd.b.pvp.net/latest/{s}/en_us/data/{s}-en_us.json')
        if not data:
            continue
        si = len(sets)
        sets.append([s, s.upper().replace('SET', 'Set '), s, ''])
        for c in data:
            if not c.get('collectible'):
                continue
            img = ((c.get('assets') or [{}])[0] or {}).get('gameAbsolutePath') or ''
            if not img:
                continue
            rarity = (c.get('rarityRef') or c.get('rarity') or 'None').title()
            if rarity not in rar:
                rar[rarity] = len(rar)
            cards.append([c['cardCode'], c.get('name') or 'Card', si, rar[rarity], c['cardCode'], img])
    rarities = [[k, LOR_TIER.get(k.lower(), 2)] for k in sorted(rar, key=rar.get)]
    return {'v': 1, 'id': gid, 'name': name, 'color': color, 'img': '', 'thumb': '', 'sets': sets, 'rarities': rarities, 'cards': cards}


def main():
    os.makedirs(OUT, exist_ok=True)
    now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    index = []
    for gid, name, cats, color in GAMES:
        try:
            g = lor_game(gid, name, color) if gid == 'lor' else tcgplayer_game(gid, name, cats, color)
        except Exception as e:  # keep the last good file for this game
            print(f'{gid}: failed ({e})')
            g = None
        path = os.path.join(OUT, f'{gid}.json')
        if g and g['cards']:
            g['updated'] = now
            with open(path, 'w', encoding='utf-8') as f:
                json.dump(g, f, ensure_ascii=False, separators=(',', ':'))
            print(f"{gid}: {len(g['cards'])} cards in {len(g['sets'])} sets")
        elif os.path.exists(path):
            with open(path, encoding='utf-8') as f:
                g = json.load(f)
            print(f'{gid}: kept the previous file')
        else:
            print(f'{gid}: no cards')
            continue
        index.append({'id': gid, 'name': name, 'color': color, 'cards': len(g['cards']), 'sets': len(g['sets']),
                      'bytes': os.path.getsize(path), 'updated': g.get('updated', now)})
    with open(os.path.join(OUT, 'index.json'), 'w', encoding='utf-8') as f:
        json.dump({'v': 1, 'updated': now, 'games': index}, f, ensure_ascii=False, separators=(',', ':'))


if __name__ == '__main__':
    main()
