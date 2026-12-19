#!/usr/bin/env python3
"""Real VP prices of every VALORANT bundle Riot has sold, for bundles no VALOWISH
player's store has shown yet (those use Riot's own numbers from the VALOWISH cloud).

Reads public bundle lists (gameboost.com first, beebom.com as a second source),
keeps the bundle name and its VP price, and writes data/bundles.json:
{"updated": ..., "bundles": {"<normalized name>": {"name": ..., "price": 8700}}}.
Nothing is guessed: a bundle without a price on these pages is left out.
"""
import html as htmllib
import json
import pathlib
import re
import sys
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "data/bundles.json"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"
SOURCES = [
    "https://gameboost.com/blog/all-valorant-bundles",
    "https://beebom.com/valorant-skins-bundles-tiers-prices/",
]


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en-US,en;q=0.9"})
    with urllib.request.urlopen(req, timeout=40) as r:
        return r.read().decode("utf-8", "replace")


def norm(name):
    n = htmllib.unescape(name).lower()
    n = re.sub(r"\b(bundle|collection|set|capsule)\b", " ", n)
    n = n.replace("//", " ").replace("&", " and ")
    return re.sub(r"[^a-z0-9]+", " ", n).strip()


def cell_text(c):
    return re.sub(r"\s+", " ", htmllib.unescape(re.sub(r"<[^>]+>", " ", c))).strip()


def rows_of(page):
    """Every table row as a list of cell texts."""
    for tr in re.findall(r"<tr[^>]*>(.*?)</tr>", page, flags=re.S | re.I):
        cells = [cell_text(c) for c in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", tr, flags=re.S | re.I)]
        if cells:
            yield cells


def prices_from(page):
    out = {}
    header = None
    for cells in rows_of(page):
        low = [c.lower() for c in cells]
        if any("bundle" in c for c in low) and any("price" in c or "vp" in c for c in low):
            header = low
            continue
        if not header:
            continue
        name_i = next((i for i, c in enumerate(header) if "bundle" in c or "name" in c), None)
        price_i = next((i for i, c in enumerate(header) if "price" in c or "(vp)" in c), None)
        if name_i is None or price_i is None or max(name_i, price_i) >= len(cells):
            continue
        name = cells[name_i]
        m = re.search(r"(\d{1,2}[,.]?\d{3})", cells[price_i])
        if not name or not m:
            continue
        price = int(re.sub(r"[,.]", "", m.group(1)))
        if 1000 <= price <= 20000 and norm(name):
            out.setdefault(norm(name), {"name": name, "price": price})
    return out


def main():
    found = {}
    for url in SOURCES:
        try:
            page = get(url)
        except Exception as e:
            print(f"warning: {url}: {e}", file=sys.stderr)
            continue
        got = prices_from(page)
        print(f"{url}: {len(got)} bundles")
        if not got:
            print(page[:1500], file=sys.stderr)
        for k, v in got.items():
            found.setdefault(k, v)  # the first source wins
        time.sleep(1)
    if len(found) < 60:
        sys.exit(f"only {len(found)} bundle prices found, keeping the previous file")
    old = {}
    if OUT.exists():
        try:
            old = json.loads(OUT.read_text(encoding="utf-8")).get("bundles", {})
        except ValueError:
            old = {}
    merged = {**old, **found}
    OUT.write_text(json.dumps({"source": "gameboost.com, beebom.com", "updated": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                               "bundles": dict(sorted(merged.items()))}, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"{len(found)} bundle prices ({len(merged)} with earlier ones)")


if __name__ == "__main__":
    main()
