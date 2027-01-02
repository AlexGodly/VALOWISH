"""The characters after the first 200 of every show that has more, in
data/tcg/ani/<show>.json. The app asks AniList for the first 200 itself.

    python3 tools/anime_casts.py
"""
import json, os, re, sys, time, urllib.request

FIRST, EACH = 200, 25
PICS = 'https://s4.anilist.co/file/anilistcdn/character/'
OUT = 'data/tcg/ani'


def ask(query):
    for turn in range(12):
        try:
            r = urllib.request.Request('https://graphql.anilist.co', json.dumps({'query': query}).encode(), {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': 'VALOWISH (github.com/AlexGodly/VALOWISH)'})
            d = json.load(urllib.request.urlopen(r, timeout=40))['data']
            time.sleep(2.3)
            return d
        except Exception as e:
            print('waiting:', e, flush=True)
            time.sleep(65 if '429' in str(e) else 12)
    sys.exit('AniList does not answer')


shows = [r[0] for r in json.load(open('data/tcg/anime.json', encoding='utf8'))['shows']]
big, start = [], FIRST // EACH + 1
for i in range(0, len(shows), 12):
    part = shows[i:i + 12]
    d = ask('{' + ' '.join('m%d:Media(id:%d){characters(sort:[FAVOURITES_DESC],page:%d,perPage:%d){nodes{id}}}' % (x, x, start, EACH) for x in part) + '}')
    big += [x for x in part if ((d.get('m%d' % x) or {}).get('characters') or {}).get('nodes')]
print(len(big), 'shows with more than', FIRST, flush=True)
os.makedirs(OUT, exist_ok=True)
total = 0
for x in big:
    rows, seen, page = [], set(), start
    while True:
        d = ask('{Media(id:%d){%s}}' % (x, ' '.join('p%d:characters(sort:[FAVOURITES_DESC],page:%d,perPage:%d){pageInfo{hasNextPage}nodes{id name{full}image{large}}}' % (p, p, EACH) for p in range(page, page + 8))))['Media']
        for p in range(page, page + 8):
            for n in d['p%d' % p]['nodes']:
                pic, name = (n['image'] or {}).get('large') or '', re.sub(r'\s+', ' ', (n['name'] or {}).get('full') or '').strip()
                if n['id'] in seen or not name or name == 'Narrator' or not pic.startswith('https') or pic.endswith('/default.jpg'):
                    continue
                seen.add(n['id'])
                rows.append([n['id'], name, pic.replace(PICS, '')])
        if not d['p%d' % (page + 7)]['pageInfo']['hasNextPage']:
            break
        page += 8
    if rows:
        total += len(rows)
        with open(f'{OUT}/{x}.json', 'w', encoding='utf8') as f:
            f.write('{"v":1,"rows":[\n' + ',\n'.join(json.dumps(r, ensure_ascii=False, separators=(',', ':')) for r in rows) + '\n]}\n')
for f in os.listdir(OUT):
    if int(f[:-5]) not in big:
        os.remove(f'{OUT}/{f}')
print(total, 'characters')
