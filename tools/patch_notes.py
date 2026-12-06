#!/usr/bin/env python3
"""VALORANT patch notes from playvalorant.com, for the VALOWISH website and app.

Browsers can't read Riot's news site from another website, so this runs on a
schedule (GitHub Actions) and writes data/patchnotes.json: the latest patches
with title, version, date, banner and the article as simple blocks
(headings, paragraphs, list items). Only Riot's own text is kept, nothing added.
"""
import datetime
import json
import pathlib
import re
import sys
import urllib.request
from html.parser import HTMLParser

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "data/patchnotes.json"
BASE = "https://playvalorant.com"
LIST = BASE + "/en-us/news/tags/patch-notes/"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"
KEEP = 15


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en-US,en;q=0.9"})
    with urllib.request.urlopen(req, timeout=40) as r:
        return r.read().decode("utf-8", "replace")


def version_of(slug, title):
    m = re.search(r"(\d+)\.(\d+)", title)
    if m:
        return f"{int(m.group(1))}.{m.group(2)}"
    m = re.search(r"patch-notes-(\d+)-(\d+)", slug) or re.search(r"patch-notes-(\d{2})(\d{2})$", slug)
    return f"{int(m.group(1))}.{m.group(2)}" if m else ""


class Article(HTMLParser):
    """Collects headings, paragraphs and list items in reading order."""

    BLOCK = {"h1": "h1", "h2": "h2", "h3": "h3", "h4": "h3", "p": "p", "li": "li"}
    SKIP = {"script", "style", "nav", "footer", "header", "noscript", "svg", "button", "form"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.blocks, self.stack, self.skip, self.depth = [], [], 0, {}
        self.meta = {}

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "meta":
            k = a.get("property") or a.get("name")
            if k and a.get("content"):
                self.meta[k] = a["content"]
        if tag in self.SKIP:
            self.skip += 1
        elif tag in self.BLOCK and not self.skip:
            self.stack.append([self.BLOCK[tag], ""])
        elif tag == "br" and self.stack:
            self.stack[-1][1] += " "

    def handle_endtag(self, tag):
        if tag in self.SKIP:
            self.skip = max(0, self.skip - 1)
        elif tag in self.BLOCK and self.stack and not self.skip:
            kind, text = self.stack.pop()
            text = re.sub(r"\s+", " ", text).strip()
            if text:
                if self.stack and self.stack[-1][0] == "li":
                    self.stack[-1][1] += " " + text  # nested p inside li
                else:
                    self.blocks.append({"t": kind, "x": text})

    def handle_data(self, data):
        if self.stack and not self.skip:
            self.stack[-1][1] += data


def article(url):
    p = Article()
    p.feed(get(url))
    blocks = p.blocks
    # Start at the article's own title; stop at the site's closing sections.
    start = next((i for i, b in enumerate(blocks) if b["t"] == "h1"), -1)
    title = blocks[start]["x"] if start >= 0 else p.meta.get("og:title", "")
    blocks = blocks[start + 1:]
    out = []
    for b in blocks:
        if re.match(r"^(related articles|more news|follow us|©|privacy|terms of service)", b["x"], re.I):
            break
        if out and out[-1] == b:
            continue
        out.append(b)
    return title, out, p.meta.get("og:image", ""), p.meta.get("og:description", "")


def main():
    page = get(LIST)
    seen, items = set(), []
    for m in re.finditer(r'href="((?:https://playvalorant\.com)?/en-us/news/game-updates/(valorant-patch-notes-[a-z0-9-]+)/?)"', page):
        slug = m.group(2)
        if slug in seen:
            continue
        seen.add(slug)
        items.append((slug, BASE + "/en-us/news/game-updates/" + slug + "/"))
    old = {}
    if OUT.exists():
        try:
            old = {n["slug"]: n for n in json.loads(OUT.read_text())["notes"]}
        except Exception:
            pass
    notes = []
    for slug, url in items[:KEEP]:
        try:
            title, blocks, banner, summary = article(url)
        except Exception as e:  # keep the copy we had
            print("skip", slug, e, file=sys.stderr)
            if slug in old:
                notes.append(old[slug])
            continue
        title = title or ("VALORANT Patch Notes " + version_of(slug, ""))
        notes.append({
            "slug": slug,
            "url": url,
            "title": title,
            "version": version_of(slug, title),
            "date": (old.get(slug) or {}).get("date", ""),
            "banner": banner,
            "summary": summary,
            "blocks": blocks,
        })
    # Dates come from the list page (each card shows its ISO time next to the link).
    for n in notes:
        m = re.search(r'(\d{4}-\d{2}-\d{2})T[0-9:.]+Z?[^<]{0,400}?' + re.escape(n["slug"]), page, re.S) or \
            re.search(re.escape(n["slug"]) + r'[\s\S]{0,1200}?(\d{4}-\d{2}-\d{2})T', page)
        if m:
            n["date"] = m.group(1)
    if not notes:
        sys.exit("No patch notes found; keeping the old file")
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_text(json.dumps({"updated": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ"), "notes": notes},
                              ensure_ascii=False, indent=1))
    print(f"{len(notes)} patch notes, latest {notes[0]['version']}")


if __name__ == "__main__":
    main()
