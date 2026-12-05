#!/usr/bin/env python3
"""Real VP prices and editions for every VALORANT skin, read from op.gg's skins page.

op.gg renders one weapon per page (?weapon=<Name>) and ships the data inside the
page (Next.js flight payload): skin uuid, content tier and VP price. This writes
data/prices.json, which the VALOWISH website and app read when no Riot account
gives them Riot's own price. Skins without a price on op.gg are left out (never guessed).
"""
import json
import pathlib
import re
import sys
import time
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "data/prices.json"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en-US,en;q=0.9"})
    with urllib.request.urlopen(req, timeout=40) as r:
        return r.read().decode("utf-8", "replace")


def flight(html):
    parts = re.findall(r'self\.__next_f\.push\(\[1,"((?:[^"\\]|\\.)*)"\]\)', html)
    return "".join(json.loads('"' + p + '"') for p in parts)


def arrays_after(text, key):
    dec = json.JSONDecoder()
    for m in re.finditer(re.escape(key), text):
        try:
            val, _ = dec.raw_decode(text, m.end())
            yield val
        except ValueError:
            continue


def skins_on(page):
    f = flight(page)
    out = {}
    for arr in arrays_after(f, '"skins":'):
        if not isinstance(arr, list):
            continue
        for s in arr:
            if isinstance(s, dict) and s.get("id") and "price" in s:
                out[s["id"].lower()] = s
    return f, out


def main():
    base = "https://op.gg/valorant/skins"
    first, skins = skins_on(get(base))
    weapons = []
    for arr in arrays_after(first, '"weaponOptions":'):
        if isinstance(arr, list):
            weapons = [w.get("value") for w in arr if isinstance(w, dict) and w.get("value")]
            break
    if not weapons:
        sys.exit("op.gg: no weapon list on the skins page (layout changed?)")
    for w in weapons:
        time.sleep(1.2)
        try:
            _, more = skins_on(get(base + "?" + urllib.parse.urlencode({"weapon": w})))
        except Exception as e:  # one weapon failing keeps the rest
            print(f"warning: {w}: {e}", file=sys.stderr)
            continue
        print(f"{w}: {len(more)} skins")
        skins.update(more)
    prices, tiers = {}, {}
    for sid, s in sorted(skins.items()):
        p = s.get("price")
        if isinstance(p, (int, float)) and p > 0:
            prices[sid] = int(p)
        t = s.get("contentTierUuid")
        if t:
            tiers[sid] = t.lower()
    if len(prices) < 300:
        sys.exit(f"op.gg: only {len(prices)} prices found, keeping the previous file")
    old = {}
    if OUT.exists():
        try:
            old = json.loads(OUT.read_text(encoding="utf-8"))
        except ValueError:
            old = {}
    # A skin op.gg drops keeps its last known price.
    merged = {**old.get("skins", {}), **prices}
    data = {"source": "op.gg", "updated": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "skins": dict(sorted(merged.items())), "tiers": dict(sorted({**old.get("tiers", {}), **tiers}.items())),
            "bundles": old.get("bundles", {})}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(data, separators=(",", ":"), sort_keys=False) + "\n", encoding="utf-8")
    print(f"{len(prices)} priced skins from {len(weapons)} weapons ({len(merged)} with earlier ones)")


if __name__ == "__main__":
    main()
