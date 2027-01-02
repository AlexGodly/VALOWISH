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
import urllib.parse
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


def get(url, tries=4, headers=None):
    last = ''
    for i in range(tries):
        try:
            h = dict(UA, Accept='application/json, */*', **(headers or {}))
            with urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=60) as r:
                return json.loads(r.read().decode('utf-8'))
        except urllib.error.HTTPError as e:
            last = f'HTTP {e.code}'
            if e.code in (401, 403, 404):
                break
            time.sleep(2 + i * 3)
        except Exception as e:
            last = str(e)[:120]
            time.sleep(2 + i * 3)
    if 'tcgcsv' not in url:
        print(f'  fetch failed: {url[:100]} ({last})')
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


def tcgplayer_game(gid, gname, cats, color):
    sets, cards, rar = [], [], {}
    by_name = {}
    for cat in cats:
        groups = (get(f'https://tcgcsv.com/tcgplayer/{cat}/groups') or {}).get('results') or []
        for g in groups:
            time.sleep(0.05)
            prods = (get(f"https://tcgcsv.com/tcgplayer/{cat}/{g['groupId']}/products") or {}).get('results') or []
            kept = []
            loose = gid not in {x[0] for x in GAMES} and not any(ext(p, 'Rarity') or ext(p, 'Number') for p in prods)
            for p in prods:
                rarity, number = ext(p, 'Rarity'), ext(p, 'Number')
                if not rarity and not number:
                    # 24.0: some games list cards without a rarity or number; skip
                    # only the sealed products there.
                    if not loose or re.search(r'booster|box|pack|deck|bundle|case|tin|kit|sleeve|display|starter', p.get('name') or '', re.I):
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
    return {'v': 1, 'id': gid, 'name': gname, 'color': color, 'img': TCGPLAYER_IMG, 'thumb': TCGPLAYER_THUMB,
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


# 24.0: 107 more collections. Their TCGplayer category is found by name each
# run (tcgcsv.com/tcgplayer/categories), so nothing breaks if an id changes.
# Games TCGplayer doesn't carry use their own free data (Hearthstone, Gods
# Unchained) or are skipped until a free source exists.
NEW_GAMES = [
    'Akora TCG', 'Alpha Clash', 'Altered', 'Android: Netrunner', 'Aquarian Age', 'Argent Saga',
    'Arkham Horror: The Card Game', 'Avatar: The Last Airbender TCG', 'Azuki TCG', 'Bakugan Battle Brawlers',
    'Bakugan TCG', 'Battle Spirits', 'Battle Spirits Japan', 'Battle Spirits Saga', 'BattleTech CCG', 'Bleach TCG',
    'Cardfight!! Vanguard', 'Cardfight!! Vanguard Japan', 'CS2 Skins', 'DC Deck-Building Game', 'Cataclysm Arcade', 'Chaotic', 'Chronicles of Arcane',
    'Demon Slayer: Kimetsu no Yaiba', 'Dice Masters', 'Divine Cross', 'Divine Cross Japan', 'Doomtown', 'Dragoborne',
    'Dragon Ball CCG', 'Dragon Ball Z TCG', 'Duel Masters', 'Duel Masters Japan', 'Echoes of Astra', 'Elestrals',
    'Exodus TCG', 'Flesh and Blood', 'Force of Will', 'Fortnite Cosmetics', 'Future Card Buddyfight', 'Gate Ruler', 'Genshin Impact TCG', 'Godzilla Card Game',
    'Gods Unchained', 'Grand Archive', 'Gundam War', 'GWENT', 'Harry Potter TCG', 'Hearthstone', 'Hellbreak',
    'hololive OFFICIAL CARD GAME', 'hololive OFFICIAL CARD GAME Japan', 'K-Pop Demon Hunters', 'Kaijudo', 'KeyForge',
    'Kryptik TCG', 'Legend of the Five Rings', 'Lightseekers TCG', 'The Lord of the Rings TCG',
    'The Lord of the Rings: The Card Game', 'Magi-Nation Duel', 'Marvel Champions', 'Marvel Snap',
    'Mega Man NT Warrior TCG', 'MetaX TCG', 'MetaZoo', 'Middle-earth CCG', 'Mitos y Leyendas', 'Monster Collection',
    'Munchkin CCG', 'My Little Pony CCG', 'My Little Pony TCG', 'Naruto Card Game', 'Naruto Kayou', 'Naruto Mythos',
    'Neopets Battledome TCG', 'Neopets TCG', 'Neuroscape', 'Nivel Arena', 'Oshi Push', 'OverPower', 'Primal TCG',
    'Raw Deal', 'Rift Runners', 'Sailor Moon CCG', 'Shadowfist', 'Shadowverse: Evolve', 'Slay the Spire',
    'Slay the Spire 2', 'Sorcery: Contested Realm', 'Spellfire', 'Star Trek CCG', 'Star Wars CCG', 'Star Wars TCG',
    'Star Wars: Destiny', 'Star Wars: Unlimited', 'Super Dragon Ball Heroes', 'The Caster Chronicles',
    'Transformers TCG', 'Vampire: The Eternal Struggle', 'VS System', 'Warhammer Age of Sigmar: Champions',
    'Weiss Schwarz', 'Weiss Schwarz Japan', 'WIXOSS', 'WONDRLND', 'World of Warcraft TCG', 'Yu Yu Hakusho TCG',
    'Zatch Bell CCG', 'Zombie World Order TCG', 'tokidoki',
]
# Already a collection under another id: don't add twice.
SAME_AS = {'Shadowverse: Evolve': 'shadowverse'}
# Extra names TCGplayer may use.
ALIASES = {
    'Android: Netrunner': ['netrunner'],
    'Arkham Horror: The Card Game': ['arkham horror lcg', 'arkham horror'],
    'Cardfight!! Vanguard': ['cardfight vanguard'],
    'Demon Slayer: Kimetsu no Yaiba': ['demon slayer'],
    'Flesh and Blood': ['flesh and blood tcg'],
    'Force of Will': ['force of will tcg'],
    'Future Card Buddyfight': ['buddyfight'],
    'Grand Archive': ['grand archive tcg'],
    'hololive OFFICIAL CARD GAME': ['hololive official card game', 'hololive'],
    'Legend of the Five Rings': ['l5r', 'legend of the five rings lcg', 'legend of five rings'],
    'Star Wars: Unlimited': ['star wars unlimited'],
    'Star Wars: Destiny': ['star wars destiny'],
    'Star Wars CCG': ['star wars ccg decipher', 'star wars customizable card game'],
    'Sorcery: Contested Realm': ['sorcery contested realm', 'sorcery'],
    'Vampire: The Eternal Struggle': ['vampire the eternal struggle', 'vtes'],
    'VS System': ['vs system 2pcg', 'vs system'],
    'Warhammer Age of Sigmar: Champions': ['warhammer age of sigmar champions', 'age of sigmar champions'],
    'Weiss Schwarz': ['weiss schwarz', 'weib schwarz'],
    'The Lord of the Rings TCG': ['lord of the rings tcg', 'lord of the rings'],
    'The Lord of the Rings: The Card Game': ['lord of the rings lcg', 'lord of the rings the card game'],
    'World of Warcraft TCG': ['world of warcraft', 'wow tcg'],
    'Dragon Ball Z TCG': ['dragon ball z', 'dragon ball z tcg panini'],
    'My Little Pony CCG': ['my little pony', 'my little pony ccg'],
    'Transformers TCG': ['transformers', 'transformers tcg'],
    'Marvel Champions': ['marvel champions lcg'],
    'Battle Spirits Saga': ['battle spirits saga'],
    'Bakugan TCG': ['bakugan'],
    'MetaZoo': ['metazoo'],
}


def slug(name):
    return re.sub(r'[^a-z0-9]+', '', name.lower())[:40]


def norm(name):
    n = name.lower().replace('&', 'and').replace('!', '')
    n = re.sub(r'\b(the|tcg|ccg|lcg|trading card game|card game|official|game)\b', ' ', n)
    return re.sub(r'[^a-z0-9]+', '', n)


def color_for(name):
    h = 0
    for ch in name:
        h = (h * 31 + ord(ch)) & 0xffffffff
    import colorsys
    r, g, b = colorsys.hls_to_rgb((h % 360) / 360, 0.58, 0.7)
    return '#%02x%02x%02x' % (int(r * 255), int(g * 255), int(b * 255))


def find_categories():
    cats = (get('https://tcgcsv.com/tcgplayer/categories') or {}).get('results') or []
    by = {}
    for c in cats:
        for k in (c.get('name') or '', c.get('displayName') or ''):
            if k:
                by.setdefault(norm(k), c['categoryId'])
    return by


HS_IMG = 'https://art.hearthstonejson.com/v1/render/latest/enUS/512x/{id}.png'  # 28.5: sharper
HS_TIER = {'FREE': 1, 'COMMON': 1, 'RARE': 3, 'EPIC': 4, 'LEGENDARY': 6}


def hearthstone_game(gid, name, color):
    data = get('https://api.hearthstonejson.com/v1/latest/enUS/cards.collectible.json') or []
    sets, set_i, cards, rar = [], {}, [], {}
    for c in data:
        if c.get('type') not in ('MINION', 'SPELL', 'WEAPON', 'HERO', 'LOCATION'):
            continue
        s = c.get('set') or 'CORE'
        if s not in set_i:
            set_i[s] = len(sets)
            sets.append([s, s.replace('_', ' ').title(), s, ''])
        r = (c.get('rarity') or 'COMMON').title()
        if r not in rar:
            rar[r] = len(rar)
        cards.append([c['id'], c.get('name') or 'Card', set_i[s], rar[r], str(c.get('dbfId') or '')])
    rarities = [[k, HS_TIER.get(k.upper(), 2)] for k in sorted(rar, key=rar.get)]
    return {'v': 1, 'id': gid, 'name': name, 'color': color, 'img': HS_IMG, 'thumb': HS_IMG, 'sets': sets, 'rarities': rarities, 'cards': cards}


GU_IMG = 'https://card.godsunchained.com/?id={id}&q=4'
GU_TIER = {'common': 1, 'rare': 3, 'epic': 4, 'legendary': 6, 'mythic': 6}


def gods_unchained_game(gid, name, color):
    sets, set_i, cards, rar = [], {}, [], {}
    page = 1
    while page < 40:
        d = get(f'https://api.godsunchained.com/v0/proto?perPage=500&page={page}') or {}
        rec = d.get('records') or []
        if not rec:
            break
        for c in rec:
            if not c.get('collectable', True):
                continue
            s = c.get('set') or 'core'
            if s not in set_i:
                set_i[s] = len(sets)
                sets.append([s, s.replace('_', ' ').title(), s, ''])
            r = (c.get('rarity') or 'common').title()
            if r not in rar:
                rar[r] = len(rar)
            cards.append([c['id'], c.get('name') or 'Card', set_i[s], rar[r], str(c['id'])])
        page += 1
    rarities = [[k, GU_TIER.get(k.lower(), 2)] for k in sorted(rar, key=rar.get)]
    return {'v': 1, 'id': gid, 'name': name, 'color': color, 'img': GU_IMG, 'thumb': GU_IMG, 'sets': sets, 'rarities': rarities, 'cards': cards}


CUSTOM = {'Hearthstone': hearthstone_game, 'Gods Unchained': gods_unchained_game}


def cdb_game(gid, name, color, base, tier_of, img_base=None):
    """The open *DB card databases (ArkhamDB, MarvelCDB, RingsDB): public JSON with pictures."""
    data = get(f'{base}/api/public/cards/') or []
    sets, set_i, cards, rar = [], {}, [], {}
    for c in data:
        img = c.get('imagesrc') or ''
        if not img or c.get('hidden'):
            continue
        s = c.get('pack_name') or c.get('pack_code') or 'Core'
        if s not in set_i:
            set_i[s] = len(sets)
            sets.append([c.get('pack_code') or s, s, c.get('pack_code') or '', ''])
        r, t = tier_of(c)
        if r not in rar:
            rar[r] = (len(rar), t)
        cards.append([c['code'], c.get('name') or 'Card', set_i[s], rar[r][0], c['code'], (img_base or base) + img])
    rarities = [[k, v[1]] for k, v in sorted(rar.items(), key=lambda e: e[1][0])]
    return {'v': 1, 'id': gid, 'name': name, 'color': color, 'img': '', 'thumb': '', 'sets': sets, 'rarities': rarities, 'cards': cards}


def arkham_tier(c):
    if c.get('type_code') == 'investigator':
        return 'Investigator', 6
    xp = c.get('xp') or 0
    if xp >= 5:
        return 'Level 5', 5
    if xp >= 3:
        return 'Level 3-4', 4
    if xp >= 1:
        return 'Level 1-2', 3
    return ('Weakness', 2) if 'weakness' in (c.get('subtype_code') or '') else ('Level 0', 1)


def marvel_tier(c):
    t = c.get('type_code') or ''
    if t in ('hero', 'villain'):
        return t.title(), 6
    if t in ('alter_ego', 'main_scheme'):
        return t.replace('_', ' ').title(), 5
    if t in ('ally', 'minion'):
        return t.title(), 3
    return ('Upgrade' if t == 'upgrade' else 'Event and support'), 2


def rings_tier(c):
    t = c.get('type_code') or ''
    if t == 'hero':
        return 'Hero', 6
    if t == 'ally':
        return 'Ally', 3
    if c.get('is_unique'):
        return 'Unique', 4
    return t.title() or 'Card', 1


def netrunner_game(gid, name, color):
    d = get('https://netrunnerdb.com/api/2.0/public/cards') or {}
    packs = {p['code']: p['name'] for p in ((get('https://netrunnerdb.com/api/2.0/public/packs') or {}).get('data') or [])}
    tpl = d.get('imageUrlTemplate') or 'https://card-images.netrunnerdb.com/v1/large/{code}.jpg'
    sets, set_i, cards, rar = [], {}, [], {}
    for c in d.get('data') or []:
        s = c.get('pack_code') or 'core'
        if s not in set_i:
            set_i[s] = len(sets)
            sets.append([s, packs.get(s, s), s, ''])
        t = c.get('type_code') or ''
        r, tr = ('Identity', 6) if t == 'identity' else ('Agenda', 4) if t == 'agenda' else (('Influence 3+', 3) if (c.get('faction_cost') or 0) >= 3 else ('Card', 1))
        if r not in rar:
            rar[r] = (len(rar), tr)
        cards.append([c['code'], c.get('title') or 'Card', set_i[s], rar[r][0], c['code'], c.get('image_url') or tpl.replace('{code}', c['code'])])
    rarities = [[k, v[1]] for k, v in sorted(rar.items(), key=lambda e: e[1][0])]
    return {'v': 1, 'id': gid, 'name': name, 'color': color, 'img': '', 'thumb': '', 'sets': sets, 'rarities': rarities, 'cards': cards}


def vtes_game(gid, name, color):
    data = get('https://static.krcg.org/data/vtes.json') or []
    sets, set_i, cards, rar = [], {}, [], {}
    for c in data:
        img = c.get('url') or ''
        if not img:
            continue
        sets_of = list((c.get('sets') or {}).keys()) or ['Base']
        s = sets_of[0]
        if s not in set_i:
            set_i[s] = len(sets)
            sets.append([s, s, s, ''])
        cap = c.get('capacity') or 0
        r, tr = ('Crypt 10+', 6) if cap >= 10 else ('Crypt 7-9', 4) if cap >= 7 else ('Crypt', 3) if cap else ('Library', 1)
        if r not in rar:
            rar[r] = (len(rar), tr)
        cards.append([str(c['id']), c.get('printed_name') or c.get('name') or 'Card', set_i[s], rar[r][0], str(c['id']), img])
    rarities = [[k, v[1]] for k, v in sorted(rar.items(), key=lambda e: e[1][0])]
    return {'v': 1, 'id': gid, 'name': name, 'color': color, 'img': '', 'thumb': '', 'sets': sets, 'rarities': rarities, 'cards': cards}


CUSTOM.update({
    'Arkham Horror: The Card Game': lambda gid, n, c: cdb_game(gid, n, c, 'https://arkhamdb.com', arkham_tier),
    'Marvel Champions': lambda gid, n, c: cdb_game(gid, n, c, 'https://marvelcdb.com', marvel_tier),
    'The Lord of the Rings: The Card Game': lambda gid, n, c: cdb_game(gid, n, c, 'https://ringsdb.com', rings_tier),
    'Android: Netrunner': netrunner_game,
    'Vampire: The Eternal Struggle': vtes_game,
})


def simple_game(gid, name, color, rows, tier_map):
    """rows: (id, name, set, rarity, image). Builds the compact file."""
    sets, set_i, cards, rar = [], {}, [], {}
    for cid, cname, sname, rname, img in rows:
        if not img:
            continue
        sname = sname or 'Base'
        if sname not in set_i:
            set_i[sname] = len(sets)
            sets.append([sname, sname, sname, ''])
        rname = rname or 'Card'
        if rname not in rar:
            rar[rname] = len(rar)
        cards.append([str(cid), cname or 'Card', set_i[sname], rar[rname], str(cid), img])
    rarities = [[k, tier_map(k)] for k in sorted(rar, key=rar.get)]
    return {'v': 1, 'id': gid, 'name': name, 'color': color, 'img': '', 'thumb': '', 'sets': sets, 'rarities': rarities, 'cards': cards}


def swccg_game(gid, name, color):
    rows = []
    for side in ('Light', 'Dark'):
        d = get(f'https://raw.githubusercontent.com/swccgpc/swccg-card-json/main/{side}.json') or {}
        for c in d.get('cards') or []:
            f = c.get('front') or {}
            if c.get('legacy') is True and not f.get('imageUrl'):
                continue
            rows.append((c.get('id'), (f.get('title') or '').lstrip('•<>').strip(), f"Set {c.get('set', '')} ({side})", (c.get('rarity') or '').strip(), f.get('imageUrl') or ''))
    def t(r):
        r = r.upper()
        return 6 if r.startswith('UR') else 5 if r.startswith('R1') else 4 if r.startswith('R') else 3 if r.startswith('U1') else 2 if r.startswith('U') else 4 if r in ('V', 'PM', 'P') else 1
    return simple_game(gid, name, color, rows, t)


def snap_game(gid, name, color):
    d = get('https://marvelsnapzone.com/getinfo/?searchtype=cards&searchcardstype=true') or {}
    cards = ((d.get('success') or {}).get('cards')) or d.get('cards') or []
    rows = []
    for c in cards:
        if (c.get('status') or 'released') not in ('released', ''):
            continue
        rows.append((c.get('cid') or c.get('name'), c.get('name'), c.get('source') or 'Collection', c.get('source') or 'Collection', c.get('art') or ''))
    def t(r):
        r = r.lower()
        return 6 if 'series 5' in r else 5 if 'series 4' in r else 4 if 'series 3' in r else 3 if 'pool 2' in r or 'pool 3' in r else 2 if 'pool' in r else 1
    return simple_game(gid, name, color, rows, t)


def altered_game(gid, name, color):
    rows, page = [], 1
    while page <= 60:
        d = get(f'https://api.altered.gg/cards?itemsPerPage=500&page={page}&locale=en-us') or {}
        items = d.get('hydra:member') or d.get('member') or []
        if page == 1:
            print('  altered:', list(d.keys())[:8])
        if not items:
            break
        for c in items:
            rows.append((c.get('reference'), c.get('name'), (c.get('cardSet') or {}).get('name'), (c.get('rarity') or {}).get('name'), c.get('imagePath') or ''))
        page += 1
    def t(r):
        r = r.lower()
        return 6 if 'unique' in r else 4 if 'rare' in r else 1
    return simple_game(gid, name, color, rows, t)


def wiki_lua(api, page):
    d = get(f'{api}?action=query&prop=revisions&rvprop=content&rvslots=main&format=json&formatversion=2&titles={urllib.parse.quote(page)}') or {}
    try:
        return d['query']['pages'][0]['revisions'][0]['slots']['main']['content']
    except Exception:
        return ''


def lua_cards(text):
    out = []
    for m in re.finditer(r'\["([^"]+)"\]\s*=\s*\{(.*?)\n\s*\},?', text, re.S):
        fields = dict(re.findall(r'(\w+)\s*=\s*"([^"]*)"', m.group(2)))
        out.append((m.group(1), fields))
    return out


def sts_game(gid, name, color, sequel=False):
    api = 'https://slaythespire.wiki.gg/api.php'
    pages = ['Module:Cards/data'] if not sequel else [f'Module:Cards/StS2 data/{c}' for c in ('Ironclad', 'Silent', 'Regent', 'Necrobinder', 'Defect', 'Colorless')]
    rows = []
    for pg in pages:
        txt = wiki_lua(api, pg)
        print(f'  sts {pg}: {len(txt)} chars, {len(lua_cards(txt))} entries', repr(txt[:160]))
        for cname, f in lua_cards(txt):
            if cname == 'nodata_fallback':
                continue
            img = f.get('Image') or ''
            if not img:
                continue
            rows.append((cname, cname, f.get('Character') or f.get('Color') or pg.split('/')[-1], f.get('Rarity') or 'Common',
                         'https://slaythespire.wiki.gg/wiki/Special:FilePath/' + urllib.parse.quote(img.replace(' ', '_'))))
    def t(r):
        r = r.lower()
        return 6 if 'rare' in r else 3 if 'uncommon' in r else 2 if 'special' in r else 1
    return simple_game(gid, name, color, rows, t)


CUSTOM.update({
    'Star Wars CCG': swccg_game,
    'Marvel Snap': snap_game,
    'Altered': altered_game,
    'Slay the Spire': lambda gid, n, c: sts_game(gid, n, c),
    'Slay the Spire 2': lambda gid, n, c: sts_game(gid, n, c, sequel=True),
})


def l5r_game(gid, name, color):
    """FiveRingsDB's open data on GitHub: one file per pack, with pictures."""
    files = get('https://api.github.com/repos/alsciende/fiveringsdb-data/contents/json/PackCard') or []
    rows = []
    for f in files:
        url = f.get('download_url') or ''
        pack = (f.get('name') or '').replace('.json', '')
        for c in get(url) or []:
            cid = c.get('card_id') or ''
            slug_ = re.sub(r'^\d+-', '', cid)
            nm = re.sub(r'-s-', "'s ", slug_ + '-').strip('-').replace('-', ' ').title()
            img = (c.get('image_url') or '').replace('http://', 'https://')
            rows.append((cid, nm, pack.replace('-', ' ').title(), 'Card', img))
    return simple_game(gid, name, color, rows, lambda r: 2)


CUSTOM.update({'Legend of the Five Rings': l5r_game})


# 28.4: Genshin Impact's Genius Invokation TCG (character cards). The list comes
# from github.com/Ronen6999/Genshin-TCG-Card-API, newer cards from the Genshin
# wiki's category, and the still card art from the wiki (not the heavy GIFs).
GENSHIN_JSON = 'https://raw.githubusercontent.com/Ronen6999/Genshin-TCG-Card-API/main/genshin-tcg.json'
GENSHIN_IMG = 'https://static.wikia.nocookie.net/gensin-impact/images/{a}/{ab}/{f}/revision/latest'


def wiki_file_url(fname):
    import hashlib
    fname = fname.replace(' ', '_')
    h = hashlib.md5(fname.encode('utf-8')).hexdigest()
    return GENSHIN_IMG.format(a=h[0], ab=h[:2], f=urllib.parse.quote(fname))


def url_ok(url):
    try:
        req = urllib.request.Request(url, headers=dict(UA), method='HEAD')
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status == 200 and 'image' in (r.headers.get('Content-Type') or '')
    except Exception:
        return False


def genshin_game(gid, name, color):
    base = get(GENSHIN_JSON) or []
    seen, rows = set(), []
    monsters = ('monster', 'hilichurl', 'fatui', 'ronin', 'abyss', 'eremite', 'treasure hoarder')

    def add(cname, faction, fallback=''):
        key = cname.lower()
        if not cname or key in seen:
            return
        clean = re.sub(r'[:"?]', '', cname).strip()
        img = wiki_file_url(f'{clean} Character Card.png')
        if not url_ok(img):
            img = fallback
        if not img:
            return
        seen.add(key)
        faction = (faction or 'Genshin Impact').replace('Monstad', 'Mondstadt')
        rar = 'Monster Card' if any(m in faction.lower() or m in key for m in monsters) else 'Character Card'
        rows.append((re.sub(r'[^a-z0-9]+', '-', key).strip('-'), cname, faction, rar, img))

    for c in base:
        add((c.get('Name') or '').strip(), c.get('Faction'), c.get('ImgLink') or '')
    # Newer character cards from the wiki's category.
    api = 'https://genshin-impact.fandom.com/api.php?action=query&list=categorymembers&cmtitle=Category:Character_Cards&cmlimit=500&cmnamespace=0&format=json'
    for m in ((get(api) or {}).get('query') or {}).get('categorymembers') or []:
        t = (m.get('title') or '').replace(' (Character Card)', '').strip()
        add(t, 'New cards')

    def t(r):
        return 2 if r == 'Monster Card' else 4
    return simple_game(gid, name, color, rows, t)


# 28.4: apitcg.com, for the games TCGplayer doesn't carry. Needs Alex's own
# free key (1,000 calls a month) as the APITCG_KEY secret; without it, skipped.
APITCG = {'Mitos y Leyendas': ['mitos-y-leyendas', 'mitosyleyendas', 'myl'], 'My Little Pony TCG': ['my-little-pony', 'mylittlepony', 'mlp']}


def apitcg_game(gid, name, color):
    key = os.environ.get('APITCG_KEY', '').strip()
    if not key:
        print(f'{gid}: no APITCG_KEY, skipped')
        return None
    hdr = {'x-api-key': key}
    for slug in APITCG[name]:
        rows, page = [], 1
        while page <= 40:  # at most 40 calls a game a run
            d = get(f'https://api.apitcg.com/api/products?tcg={slug}&limit=100&page={page}', tries=2, headers=hdr)
            if d is None:
                break
            items = d.get('data') if isinstance(d, dict) else d
            if isinstance(items, dict):
                items = items.get('products') or items.get('cards') or []
            if page == 1:
                print(f'  apitcg {slug}: keys {list(d.keys())[:8] if isinstance(d, dict) else "list"}; first {json.dumps((items or [None])[0])[:300]}')
            if not items:
                break
            for c in items:
                if not isinstance(c, dict):
                    continue
                im = c.get('images') or c.get('image') or ''
                if isinstance(im, dict):
                    im = im.get('large') or im.get('medium') or im.get('small') or ''
                elif isinstance(im, list):
                    im = (im[0] if im and isinstance(im[0], str) else '')
                st = c.get('set')
                st = (st.get('name') if isinstance(st, dict) else st) or c.get('setName') or ''
                rows.append((c.get('id') or c.get('code') or c.get('name'), c.get('name'), st, c.get('rarity') or '', im))
            if len(items) < 100:
                break
            page += 1
        if rows:
            return simple_game(gid, name, color, rows, tier)
    return None


CUSTOM.update({'Genshin Impact TCG': genshin_game, 'Mitos y Leyendas': apitcg_game, 'My Little Pony TCG': apitcg_game})


# 28.4: CS2 skins (github.com/ByMykel/CSGO-API), as a collection like VALORANT's.
def cs2_game(gid, name, color):
    d = get('https://raw.githubusercontent.com/ByMykel/CSGO-API/main/public/api/en/skins.json') or []
    rows = []
    for c in d:
        img = c.get('image') or ''
        if not img:
            continue
        # 28.5: Steam's largest render of the skin.
        if 'steamstatic.com/economy/image/' in img and not img.rstrip('/').endswith('f'):
            img = img.rstrip('/') + '/512fx384f'
        w = (c.get('weapon') or {}).get('name') or (c.get('category') or {}).get('name') or 'Skins'
        r = (c.get('rarity') or {}).get('name') or ''
        rows.append((c.get('id'), c.get('name'), w, r, img))
    order = {'consumer grade': 1, 'industrial grade': 1, 'mil-spec grade': 2, 'restricted': 3, 'classified': 4, 'covert': 5, 'extraordinary': 6, 'contraband': 6}
    return simple_game(gid, name, color, rows, lambda r: order.get(r.lower(), 3))


# 28.4: Chaotic (github.com/unitehenry/chaotic-api): its CSVs and card pictures.
CHAOTIC_RAW = 'https://raw.githubusercontent.com/unitehenry/chaotic-api/master'
CHAOTIC_SETS = {'DOP': 'Dawn of Perim', 'ZOTH': 'Zenith of the Hive', 'SS': 'Silent Sands', 'MI': "M'arrillian Invasion",
                'ROTO': 'Rise of the Oligarch', 'TOTT': 'Turn of the Tide', 'FUN': 'Forged Unity', 'AU': 'Alliance Unraveled', 'OP1': 'Organized Play'}


def chaotic_game(gid, name, color):
    import csv, io
    rows = []
    tree = get('https://api.github.com/repos/unitehenry/chaotic-api/git/trees/master?recursive=1') or {}
    have = {x.get('path') for x in tree.get('tree') or []}
    for kind in ('creatures', 'attacks', 'battlegear', 'locations', 'mugic'):
        try:
            with urllib.request.urlopen(urllib.request.Request(f'{CHAOTIC_RAW}/db/csv/{kind}.csv', headers=dict(UA)), timeout=60) as r:
                text = r.read().decode('utf-8', 'replace')
        except Exception as e:
            print(f'  chaotic {kind}: {e}')
            continue
        for c in csv.DictReader(io.StringIO(text)):
            st, cid = (c.get('set') or '').strip(), (c.get('id') or '').strip()
            if not st or not cid or (have and f'assets/{st}/{cid}.png' not in have):
                continue
            rows.append((f'{st}-{cid}', (c.get('name') or '').strip(), CHAOTIC_SETS.get(st, st), (c.get('rarity') or '').strip(), f'{CHAOTIC_RAW}/assets/{st}/{cid}.png'))
    order = {'common': 1, 'uncommon': 2, 'rare': 3, 'super rare': 4, 'ultra rare': 5, 'promo': 4}
    return simple_game(gid, name, color, rows, lambda r: order.get(r.lower(), 3))


# 28.4: the DC Deck-Building Game (cerberusdeckbuilding.com).
DCDB = 'https://cerberusdeckbuilding.com'
DCDB_SETS = {'Base': 'Base Set', 'INJ': 'Injustice', 'MV': 'Multiverse', 'RB': 'Rebirth', 'AA': 'Arkham Asylum', 'AASX': 'Arkham Asylum Shadows',
             'JLD': 'Justice League Dark', 'JLDX': 'Justice League Dark Expansion', 'TT': 'Teen Titans', 'TTG': 'Teen Titans Go!', 'TTGX': 'Teen Titans Go! Expansion',
             'FE': 'Forever Evil', 'CON': 'Confrontations', 'HU': 'Heroes Unite', 'DNM': 'Dark Nights: Metal', 'SUPER': 'Super Friends', 'DOOM': 'Legion of Doom',
             'SL': 'Supergirl and Lobo', 'XC1': 'Crossover Crisis 1', 'Promo': 'Promo', 'OS1': 'Rebirth One-Shot 1', 'OS2': 'Rebirth One-Shot 2', 'OS3': 'Rebirth One-Shot 3'}
for _i in range(1, 6):
    DCDB_SETS[f'C{_i}'] = f'Crisis {_i}'
    DCDB_SETS[f'R{_i}'] = f'Rivals {_i}'
for _i, _n in enumerate(['JSA', 'Arrow', 'Legion', 'Watchmen', 'Rogues', 'Birds of Prey', 'New Gods', 'Batman Ninja', 'Bombshells', 'Flashpoint', 'Dark Knights Rising', 'Batman Hush'], 1):
    DCDB_SETS[f'X{_i}'] = f'Crossover {_i}: {_n}'


def dcdb_game(gid, name, color):
    rows = []
    hdr = dict(UA, Accept='text/html', Referer=DCDB + '/cards')
    pat = re.compile(r'<a\s+href="/(cards|characters|nemesis)/(\d+)"[^>]*title="([^"]*)".*?<img src="(/img/thumbs/([^/"]+)/[^"]+)"', re.S)
    for page in range(1, 90):
        try:
            with urllib.request.urlopen(urllib.request.Request(f'{DCDB}/partials/grid-all?page={page}&q=&category=', headers=hdr), timeout=60) as r:
                html = r.read().decode('utf-8', 'replace')
        except Exception as e:
            print(f'  dcdb page {page}: {e}')
            break
        found = pat.findall(html)
        for kind, cid, title, thumb, code in found:
            full = DCDB + re.sub(r'\.jpg$', '.webp', thumb.replace('/img/thumbs/', '/img/'))
            rar = {'characters': 'Super Hero', 'nemesis': 'Super-Villain'}.get(kind, 'Card')
            rows.append((f'{kind[0]}{cid}', html_unescape(title), DCDB_SETS.get(code, code), rar, full))
        if len(found) < 60:
            break
        time.sleep(0.5)
    return simple_game(gid, name, color, rows, lambda r: {'Super Hero': 5, 'Super-Villain': 4}.get(r, 2))


def html_unescape(t):
    import html
    return html.unescape(t)


CUSTOM.update({'CS2 Skins': cs2_game, 'Chaotic': chaotic_game, 'DC Deck-Building Game': dcdb_game})


# 28.4: Fortnite cosmetics (fortnite-api.com, free, no key): outfits, pickaxes,
# back blings, gliders, sidekicks and kicks only.
FN_TYPES = {'outfit': 'Outfits', 'pickaxe': 'Pickaxes', 'backpack': 'Back Blings', 'glider': 'Gliders',
            'sidekick': 'Sidekicks', 'pet': 'Sidekicks', 'petcarrier': 'Sidekicks', 'shoe': 'Kicks', 'shoes': 'Kicks', 'kicks': 'Kicks'}


def fortnite_game(gid, name, color):
    d = get('https://fortnite-api.com/v2/cosmetics?language=en') or {}
    data = d.get('data') or {}
    items = data.get('br') if isinstance(data, dict) else data
    rows, seen_types = [], {}
    for c in items or []:
        tv = ((c.get('type') or {}).get('value') or '').lower()
        seen_types[tv] = seen_types.get(tv, 0) + 1
        group = FN_TYPES.get(tv)
        im = c.get('images') or {}
        # 31.0: the big render (1024) when there is one, else the 512 icon.
        img = im.get('featured') or im.get('icon') or im.get('smallIcon') or ''
        if not group or not img or (c.get('name') or '').strip() in ('', 'TBD', 'null'):
            continue
        r = ((c.get('series') or {}).get('value') or (c.get('rarity') or {}).get('displayValue') or '').strip()
        rows.append((c.get('id'), c.get('name'), group, r, img))
    print('  fortnite types:', sorted(seen_types.items(), key=lambda x: -x[1])[:25])
    # 31.0: outfits and sidekicks whose picture is cut off at the bottom (at the
    # chest) are marked '#bottom' so the app sets them on the card's bottom edge.
    rows = fortnite_mark_cropped(gid, rows)
    base = {'common': 1, 'uncommon': 2, 'rare': 3, 'epic': 4, 'legendary': 5, 'mythic': 6, 'exotic': 6, 'transcendent': 6}
    # Series (Marvel, Icon, DC, Gaming Legends…) count as legendary.
    return simple_game(gid, name, color, rows, lambda r: base.get(r.lower(), 5))


def fortnite_mark_cropped(gid, rows):
    import concurrent.futures, io
    try:
        from PIL import Image
    except Exception:
        print('  fortnite: no Pillow, crops not checked')
        return rows
    known = {}
    try:
        with open(os.path.join(OUT, f'{gid}.json'), encoding='utf-8') as f:
            for c in json.load(f).get('cards') or []:
                u = c[5] if len(c) > 5 else ''
                known[u.split('#')[0]] = u.endswith('#bottom')
    except Exception:
        pass

    def cropped(url):
        # A small copy is enough to see whether the bottom row is filled.
        q = 'https://wsrv.nl/?url=' + urllib.parse.quote(url, safe='') + '&w=64&output=png'
        try:
            with urllib.request.urlopen(urllib.request.Request(q, headers=dict(UA)), timeout=40) as r:
                im = Image.open(io.BytesIO(r.read())).convert('RGBA')
            w, h = im.size
            row = [im.getpixel((x, h - 1))[3] for x in range(w)]
            return sum(1 for a in row if a > 40) >= w * 0.15
        except Exception:
            return False

    todo = sorted({r[4] for r in rows if r[2] in ('Outfits', 'Sidekicks') and r[4] not in known})
    print(f'  fortnite: checking {len(todo)} new pictures for crops ({len(known)} known)')
    with concurrent.futures.ThreadPoolExecutor(8) as ex:
        for u, v in zip(todo, ex.map(cropped, todo)):
            known[u] = v
    out = []
    for r in rows:
        u = r[4]
        # Outfit icons are always chest-up portraits.
        if r[2] in ('Outfits', 'Sidekicks') and (known.get(u) or (r[2] == 'Outfits' and u.endswith('/icon.png'))):
            u = u + '#bottom'
        out.append((r[0], r[1], r[2], r[3], u))
    print(f"  fortnite: {sum(1 for r in out if r[4].endswith('#bottom'))} cropped")
    return out


CUSTOM.update({'Fortnite Cosmetics': fortnite_game})


# 43.1: fan-made card games (Gaichu's open database) and four older ones from fan
# databases for Cockatrice. Their pictures come through the free wsrv.nl image
# service: some of those servers are http only or don't let websites load them.
GAICHU = 'https://raw.githubusercontent.com/Gaichuuu/gaichu-tcg-database/main/data'
GAICHU_GAMES = {'WrennyMoo': 'wm', 'Tygadu': 'tygadu', 'After Skool Hobby': 'ash', 'OpenZoo': 'oz', 'Somethingmon': 'sm', 'Disgruntled Games': 'disgruntled'}
XML_GAMES = {
    'Fire Emblem Cipher': 'https://raw.githubusercontent.com/LunyaticCat/cipher-cockatrice-converter/main/cipher.xml',
    'Vs. System 2PCG': 'https://raw.githubusercontent.com/peterjschroeder/cockatrice-custom-sets/main/customsets/Vs.%20System%202PCG.xml',
    'The Simpsons TCG': 'https://raw.githubusercontent.com/peterjschroeder/cockatrice-custom-sets/main/customsets/The%20Simpsons%20TCG.xml',
    'Saint Seiya CCG': 'https://raw.githubusercontent.com/ARKMe/Cockatrice_CDZ/main/I%20Cavalieri%20Dello%20Zodiaco.xml',
}


def via(url, w=800):
    """A picture through wsrv.nl, as a light webp."""
    return f"https://wsrv.nl/?url={urllib.parse.quote(url.split('?')[0], safe='')}&w={w}&output=webp"


def pictures_open(rows, gid, need=0.7):
    """Whether most of a few pictures open, before a game is added."""
    pick = rows[::max(1, len(rows) // 12)][:12]
    ok = 0
    for r in pick:
        try:
            with urllib.request.urlopen(urllib.request.Request(r[4], headers={'User-Agent': 'Mozilla/5.0 VALOWISH'}), timeout=40) as x:
                ok += x.status == 200 and x.headers.get('Content-Type', '').startswith('image/')
        except Exception as e:
            print(f'  {gid}: {r[4][:120]} {str(e)[:60]}')
        time.sleep(0.4)
    print(f'  {gid}: {ok} of {len(pick)} pictures open')
    return pick and ok >= len(pick) * need


def _plain(v):
    return (v.get('en') or next(iter(v.values()), '')) if isinstance(v, dict) else (v or '')


def gaichu_game(gid, name, color):
    base = GAICHU_GAMES[name]
    l = get(f'{GAICHU}/{base}/cards.json') or []
    sets = {x['id']: _plain(x.get('name')) for x in get(f'{GAICHU}/sets.json') or []}
    rows, number = [], {}
    for c in l:
        img = c.get('image') or ''
        if not img or '*' in img:  # no picture yet
            continue
        sid = (c.get('set_ids') or [''])[0]
        cid = re.sub(r'[^a-z0-9-]', '', str(c['id']).lower())[:13]
        rar = c.get('rarity') or 'Common'
        if c.get('variant') and c['variant'] != 'Normal':
            rar += f" {c['variant']}"
        title = _plain(c.get('name'))
        if c.get('parody') and c['parody'] != title:
            title += f" ({_plain(c['parody'])})"
        rows.append((cid, title, sets.get(sid, 'Set One'), rar, via(img)))
        by = ', '.join(c.get('illustrators') or [])
        number[cid] = f"{c.get('number') or ''}" + (f', art by {by}' if by else '')
    if not pictures_open(rows, gid):
        return None

    def t(r):
        r = r.lower()
        return 6 if r.startswith('ssr') or 'secret' in r else 5 if r.startswith('sr') or 'gold' in r or 'reverse' in r else 4 if 'promo' in r or 'rare holo' in r else 3 if 'rare' in r or 'silver' in r or 'holo' in r else 2 if 'bronze' in r else 1
    g = simple_game(gid, name, color, rows, t)
    for r in g['cards']:
        r[4] = number.get(r[0], '')
    return g


XML_TIERS = {
    'Fire Emblem Cipher': {'N': 1, 'HN': 2, 'ST': 2, 'PR': 3, 'R': 3, 'ST+': 4, 'N+X': 4, 'HNX': 4, 'SR': 4, 'PRr': 4, 'R+': 5, 'R+X': 5, 'PR+': 5, 'HR': 6, 'SR+': 6},
    'The Simpsons TCG': {'common': 1, 'rare': 4, 'P': 5},
}


def xml_game(gid, name, color):
    import xml.etree.ElementTree as E
    with urllib.request.urlopen(urllib.request.Request(XML_GAMES[name], headers=dict(UA)), timeout=90) as r:
        root = E.fromstring(r.read())
    long = {s.findtext('name'): s.findtext('longname') for s in root.findall('.//sets/set')}
    rows, seen = [], set()
    for c in root.findall('.//cards/card'):
        title = re.sub(r'^\[CDZ\]\s*|\s*\([a-z0-9]+-[0-9a-z]+\)$', '', c.findtext('name') or '')
        kind = c.findtext('prop/maintype') or ''
        for st in c.findall('set'):
            url = st.get('picURL') or st.get('picurl') or ''
            if not url:
                continue
            cid = re.sub(r'[^a-zA-Z0-9]+', '-', urllib.parse.unquote('/'.join(url.split('/')[-2:] if name == 'Saint Seiya CCG' else url.split('/')[-1:])).rsplit('.', 1)[0] if '.' in url.split('/')[-1] else url.split('/')[-1]).strip('-').lower()
            cid = cid.replace('-sample', '')
            if cid in seen:
                continue
            seen.add(cid)
            code = (st.text or '').strip()
            rar = (st.get('rarity') or '').strip()
            if not rar:
                rar = 'Gold Saints' if code == 'oro' else kind or 'Card'
            rows.append((cid, title, long.get(code) or code, rar, via(url)))
    if not pictures_open(rows, gid):
        return None
    fixed = XML_TIERS.get(name)

    def t(r):
        if fixed:
            return fixed.get(r, 3)
        low = r.lower()
        return 5 if 'main character' in low or 'gold saints' in low else 4 if 'cavalier' in low else 3 if 'supporting' in low or 'tecnica' in low else 2 if 'plot' in low or 'fato' in low else 1
    g = simple_game(gid, name, color, rows, t)
    names = {'common': 'Common', 'rare': 'Rare', 'P': 'Promo'}
    for r in g['rarities']:
        r[0] = names.get(r[0], r[0])
    for r in g['cards']:
        # These two have no numbers of their own.
        r[4] = '' if name in ('The Simpsons TCG', 'Saint Seiya CCG') else r[0].upper()
    return g


CUSTOM.update({n: gaichu_game for n in GAICHU_GAMES})
CUSTOM.update({n: xml_game for n in XML_GAMES})
NEW_GAMES += [*GAICHU_GAMES, *XML_GAMES]


def write_game(g, gid, name, color, now, index):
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
        return False
    index.append({'id': gid, 'name': name, 'color': color, 'cards': len(g['cards']), 'sets': len(g['sets']),
                  'bytes': os.path.getsize(path), 'updated': g.get('updated', now)})
    return True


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
        write_game(g, gid, name, color, now, index)
    # 24.0: the new collections.
    known = {c for _, _, cs, _ in GAMES for c in cs}
    cats = find_categories()
    missing = []
    for name in NEW_GAMES:
        if name in SAME_AS:
            continue
        gid = slug(name)
        color = color_for(name)
        g = None
        try:
            if name in CUSTOM:
                g = CUSTOM[name](gid, name, color)
            else:
                cat = None
                for k in [name] + ALIASES.get(name, []):
                    cat = cats.get(norm(k))
                    if cat:
                        break
                if cat and cat not in known:
                    known.add(cat)
                    g = tcgplayer_game(gid, name, [cat], color)
        except Exception as e:
            print(f'{gid}: failed ({e})')
        if not write_game(g, gid, name, color, now, index):
            missing.append(name)
    print('No free card list found for:', ', '.join(missing) if missing else 'none')
    with open(os.path.join(OUT, 'index.json'), 'w', encoding='utf-8') as f:
        json.dump({'v': 1, 'updated': now, 'games': index, 'missing': missing}, f, ensure_ascii=False, separators=(',', ':'))


if __name__ == '__main__':
    main()
