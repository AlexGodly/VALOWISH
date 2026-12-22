"""Builds 404.html from legacy/index.html so /VALOWISH/gamer/<username> opens the profile page.

Since website v65 the home page is the new VALOWISH website; the classic web app
lives in legacy/ and keeps serving shared profile links. GitHub Pages serves
404.html for any path it doesn't know; legacy/index.html already carries
<base href="/VALOWISH/"> so its relative links point at the site root.
Run after every change to legacy/index.html."""
import pathlib
root = pathlib.Path(__file__).resolve().parent.parent
html = (root / 'legacy' / 'index.html').read_text(encoding='utf-8')
(root / '404.html').write_text(html, encoding='utf-8')
print('404.html written')
