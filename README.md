<div align="center">

<img src="./assets/valowish-wordmark.svg" alt="VALOWISH" width="420" />

<h3>Your VALORANT store, collection, stats and friends, in one app.</h3>

<p>
  <a href="https://alexgodly.github.io/VALOWISH/"><strong>Website</strong></a>
  &nbsp;·&nbsp;
  <a href="https://alexgodly.github.io/VALOWISH/app/"><strong>Web app</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/AlexGodly/VALOWISH-APP/releases/latest"><strong>Download the app</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/AlexGodly/VALOWISH/issues"><strong>Report an issue</strong></a>
</p>

<p>
  <img alt="Website version" src="https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2FAlexGodly%2FVALOWISH%2Fmain%2Frelease.json&query=%24.version&prefix=v&label=website&style=flat-square&color=ff4655&labelColor=111820" />
  <img alt="App release" src="https://img.shields.io/github/v/release/AlexGodly/VALOWISH-APP?style=flat-square&label=app&color=ff4655&labelColor=111820" />
  <img alt="Hosted on GitHub Pages" src="https://img.shields.io/badge/GitHub%20Pages-ff4655?style=flat-square&logo=github&logoColor=white&labelColor=111820" />
</p>

</div>

---

This repository is the VALOWISH website at **[alexgodly.github.io/VALOWISH](https://alexgodly.github.io/VALOWISH/)**. It shows what VALOWISH does, gives the downloads for every platform, and hosts the web app. The apps for Android, iOS, Windows, Mac and Linux live in [VALOWISH-APP](https://github.com/AlexGodly/VALOWISH-APP).

## What's here

| Address | What it is |
|:--|:--|
| [`/`](https://alexgodly.github.io/VALOWISH/) | The home page: features, the newest bundles from the game, downloads for your platform (straight from the latest app release), the live board add-on and how to install it. |
| [`/app/`](https://alexgodly.github.io/VALOWISH/app/) | The web app: the same VALOWISH as on phones and computers, in the browser. Sign in with your VALOWISH account to see your lists. Riot sign-in needs the app, because browsers can't reach Riot. |
| [`/legacy/`](https://alexgodly.github.io/VALOWISH/legacy/) | The classic VALOWISH website: the catalog, wishlist, locker, priority lists, loadouts and buying plans. |
| [`/#overwolf`](https://alexgodly.github.io/VALOWISH/#overwolf) | The optional Overwolf add-on for live kills, credits and guns, with the download that matches the newest app and the steps. |

Shared profile links (`gamer/<username>`) open anyone's public VALOWISH page.

## What VALOWISH does

- **Store:** your daily store and Night Market for every Riot account, store history and alerts.
- **Collection and gear:**
  - every cosmetic, owned or wanted, with priority lists
  - your real loadout with Random favorite skins
  - what your collection is worth
- **Live:** ranks, parties and skins in agent select and in the match, plus a live board.
- **Stats:** tracker.gg-style stats by mode and act (performance, activity, playtime, agents, maps, weapons, teammates, encounters), or your tracker.gg profile.
- **Friends:** Riot friends, chats and Riot Mail with notifications from every account, online alerts, and VALOWISH friends.
- **Discord status:** "Playing VALORANT" with where you are, the map, mode, score, rank and party.

## How the site is built

The site is plain HTML, CSS and JavaScript on GitHub Pages, with no build step. The web app is the Flutter build of VALOWISH-APP, copied into `app/` on each release.

| Path | What's inside |
|:--|:--|
| `index.html`, `assets/site.css`, `assets/site.js` | The home page. Downloads come from the GitHub API's latest app release. |
| `app/` | The web app (Flutter web build from VALOWISH-APP). |
| `legacy/`, `assets/app.js`, `assets/engine.js`, `assets/main.css` | The classic website and its store decision engine, which the app shares and is tested against. |
| `supabase/` | The database setup for accounts, sync, friends and shared profiles, kept here as SQL. |
| `sw.js`, `manifest.webmanifest` | Offline support and installing the site like an app. |
| `docs/` | The changelog of every website version. |
| `tools/`, `tests/` | Small scripts (the 404 page, prices) and the tests. |

Run it locally with any static server:

```sh
python3 -m http.server 8000
# then open http://localhost:8000/
```

**Versions:** `release.json` holds the website version. The app's version ends with the website version it matches (app `11.1.0.68` goes with website v68).

## Accounts and data

- A VALOWISH account is optional. It syncs your lists, settings and recent store days between your devices through Supabase.
- Your stats and chats stay on your own devices.
- Riot sign-in only happens in the apps, on your device.

---

<div align="center">
  <sub>
    <strong>Made by Alex Godly.</strong><br />
    VALOWISH is an independent fan project. It isn't endorsed by, affiliated with or sponsored by Riot Games.<br />
    VALORANT and its assets and trademarks belong to Riot Games. Game data from valorant-api.com.
  </sub>
</div>
