"""Adds anime shows to data/tcg/anime.json: the best known ones that aren't in it.

Only the list of shows is kept (number, name, colour, poster). Every season,
film and special of a show counts as the same show. Left out: anything AniList
marks as adult or with sexual tags, and the ones in SKIP.

    python3 tools/anime_shows.py 100
"""
import json, re, sys, time, urllib.request
from datetime import datetime, timezone

ADD = int(sys.argv[1]) if len(sys.argv) > 1 else 100
FILE = 'data/tcg/anime.json'
BAD = {'Nudity', 'Ahegao', 'Incest', 'Prostitution', 'Rape', 'Sexual Abuse', 'Bondage', 'Masturbation', 'Feet', 'Hypersexuality', 'Exhibitionism', 'Femdom', 'Inseki', 'Age Gap', 'Teacher-Student Relationship', 'Tentacles', 'Virginity', 'Public Sex', 'Large Breasts', 'Armpits', 'Omegaverse', 'Succubus'}
NEVER = {'Loli', 'Shota', 'Twincest'}
SAME = {'SEQUEL', 'PREQUEL', 'PARENT', 'SIDE_STORY', 'ALTERNATIVE', 'SPIN_OFF', 'SUMMARY', 'COMPILATION', 'CONTAINS'}
# Later parts of a show that isn't in the list itself, and shows left out by hand.
SKIP = {101291, 21875, 195539, 98251, 98320, 97996, 8675, 105914, 15225, 99540, 21509, 131548, 20047, 6573, 20767, 151380, 111852, 21104, 8888, 10495, 21088, 114195, 488, 98439, 101371, 5030, 11179, 5177, 21472, 189987, 199588, 20677, 154214, 10155, 97857, 156023, 10456, 11761, 201514, 710, 2926, 7590, 9330, 87517, 97757, 99939, 104147, 108487, 141350}

# The same show under another name.
PARTS = ('Free! -Dive', 'ARIA The ORIGINATION', 'Seitokai Yakuindomo', 'YuruYuri', 'Love, Election and Chocolate')


def ask(query):
    for turn in range(8):
        try:
            r = urllib.request.Request('https://graphql.anilist.co', json.dumps({'query': query}).encode(), {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': 'VALOWISH (github.com/AlexGodly/VALOWISH)'})
            return json.load(urllib.request.urlopen(r, timeout=30))['data']
        except Exception as e:
            print('waiting:', e)
            time.sleep(65 if '429' in str(e) else 12)
    sys.exit('AniList does not answer')


def name(m):
    t = (m['title']['english'] or m['title']['romaji']).strip()
    t = re.sub(r'\s*\((TV|\d{4})\)(\s*Seasons? .*)?$', '', t)
    t = re.sub(r'\s+Part I$|\s+The Animation$|\s+the Animation$', '', t) if len(t) > 24 else t
    return t.rstrip(' :').replace('’', "'").replace('：', ': ')


book = json.load(open(FILE, encoding='utf8'))
root = {}


def top(x):
    root.setdefault(x, x)
    while root[x] != x:
        root[x] = root[root[x]]
        x = root[x]
    return x


found, page = [], 1
need = 2 * (len(book['shows']) + ADD) + 400
while len(found) < need:
    d = ask('{Page(page:%d,perPage:50){media(type:ANIME,sort:[POPULARITY_DESC],isAdult:false,genre_not_in:["Ecchi","Hentai"],format_in:[TV,MOVIE,ONA,TV_SHORT,OVA]){id title{english romaji}coverImage{large color}tags{name rank}characters(perPage:1){pageInfo{hasNextPage}nodes{id}}relations{edges{relationType node{id type}}}}}}' % page)
    found += d['Page']['media']
    page += 1
    time.sleep(2.4)
for m in found:
    for e in m['relations']['edges']:
        if e['node']['type'] == 'ANIME' and e['relationType'] in SAME:
            root[top(m['id'])] = top(e['node']['id'])
have = {top(r[0]) for r in book['shows']}
names = {r[1].lower() for r in book['shows']}
now = datetime.now(timezone.utc)
period = (now.year * 12 + now.month - 1) // 2
new = []
for m in found:
    g = top(m['id'])
    if g in have:
        continue
    if m['id'] in SKIP or any(x in str(m['title']) for x in PARTS):
        have.add(g)
        continue
    if any(t['name'] in NEVER or (t['name'] in BAD and t['rank'] >= 20) for t in m['tags']):
        have.add(g)
        continue
    n, pic = name(m), (m['coverImage']['large'] or '').split('/')[-1]
    if not m['characters']['nodes'] or not m['characters']['pageInfo']['hasNextPage'] or not pic or 'default' in pic or n.lower() in names:
        continue
    have.add(g)
    names.add(n.lower())
    # The last number: the 2 months it came in. Shops deal it from the next ones.
    new.append([m['id'], n, m['coverImage']['color'] or '#8a8f99', pic, period])
    if len(new) == ADD:
        break
rows = book['shows'] + new
with open(FILE, 'w', encoding='utf8') as f:
    f.write('{"v":%d,"cover":%s,"shows":[\n' % (book['v'], json.dumps(book['cover'])))
    f.write(',\n'.join(json.dumps(r, ensure_ascii=False, separators=(',', ':')) for r in rows))
    f.write('\n]}\n')
print(len(new), 'added,', len(rows), 'in all')
