"""Builds 404.html from index.html so /VALOWISH/gamer/<username> opens the profile page.

GitHub Pages serves 404.html for any path it doesn't know; the <base> tag makes its
relative links point at the site root. Run after every change to index.html."""
import pathlib
root = pathlib.Path(__file__).resolve().parent.parent
html = (root / 'index.html').read_text(encoding='utf-8')
out = html.replace('<head>', '<head><base href="/VALOWISH/">', 1)
(root / '404.html').write_text(out, encoding='utf-8')
print('404.html written')
