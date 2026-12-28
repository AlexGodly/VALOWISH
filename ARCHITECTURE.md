# VALOWISH website architecture

A static site on GitHub Pages, with no build step.

- `index.html`, `assets/site.css`, `assets/site.js`: the home page and downloads (bump the `?v=` tag each release).
- `app/`: the web app, copied from the Flutter web build of VALOWISH-APP on each release.
- `404.html`: opens profile links (`/gamer/<username>`), shared lists and older addresses in the web app.
- `sw.js`, `manifest.webmanifest`: installable site and offline support. Site files are network-first, cosmetic images cache-first, Supabase is never cached.
- `data/`: prices, bundles, patch notes and card games, refreshed by the workflows in `.github/workflows` with the scripts in `tools/`.
- `supabase/`: the database setup as SQL, one file per version, and the edge functions.
- `docs/`: the changelog of every version.

## Releases
Push to `main` with an updated `release.json` and `docs/CHANGELOG-v<version>.md`. The `Publish VALOWISH Release` workflow creates the GitHub release, and Pages publishes the site.
