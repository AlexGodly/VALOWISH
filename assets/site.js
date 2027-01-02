// VALOWISH website (v65): fills the home page with live data.
//  - Downloads come from the latest stable GitHub release, so they're always current.
//  - The hero shows a real VALORANT bundle's art from valorant-api.com.
'use strict';
(function () {
  const REPO = 'AlexGodly/VALOWISH-APP';
  const $ = s => document.querySelector(s);
  const mb = n => n < 1048576 ? Math.max(1, Math.round(n / 1024)) + ' KB' : (n / 1048576).toFixed(n > 104857600 ? 0 : 1) + ' MB';

  // Which platform is this visitor on?
  const ua = navigator.userAgent;
  const os = /Android/i.test(ua) ? 'android' : /iPhone|iPad|iPod/i.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? 'ios'
    : /Windows/i.test(ua) ? 'windows' : /Macintosh|Mac OS X/i.test(ua) ? 'mac' : /Linux|X11/i.test(ua) ? 'linux' : '';
  const osName = { android: 'Android', ios: 'iPhone', windows: 'Windows', mac: 'Mac', linux: 'Linux' }[os] || '';

  // Each platform's files, main one first, with what they're for.
  const kinds = [
    ['android', /-Android\.apk$/, 'APK', 'Any phone, every chip', true],
    ['android', /-Android-arm64-v8a\.apk$/, 'arm64 APK', 'Smaller, most phones'],
    ['android', /-Android-armeabi-v7a\.apk$/, 'armv7 APK', 'Older phones'],
    ['android', /-Android-x86_64\.apk$/, 'x86_64 APK', 'Emulators and Chromebooks'],
    ['windows', /-Windows-x64-Setup\.exe$/, 'Installer', 'Start menu and updates', true],
    ['windows', /-Windows-x64-portable\.zip$/, 'Portable', 'No install, run from a folder'],
    ['mac', /-macOS\.dmg$/, 'DMG', 'Drag to Applications', true],
    ['mac', /-macOS\.zip$/, 'ZIP', 'The app on its own'],
    ['linux', /-Linux-x86_64\.AppImage$/, 'AppImage', 'One file, runs anywhere', true],
    ['linux', /-Linux-x86_64\.tar\.gz$/, 'tar.gz', 'The app folder'],
    ['ios', /-iOS-unsigned\.ipa$/, 'IPA', 'Sideload it yourself', true],
  ];

  // v68: the newest app release by version number (GitHub's "latest" goes by date and
  // can lag), never cached, so downloads and the add-on always match the newest app.
  const verOf = rel => String(rel.tag_name || '').replace(/^valowish-app-v/, '').split('.').map(n => parseInt(n, 10) || 0);
  const newer = (a, b) => {
    const x = verOf(a), y = verOf(b);
    for (let i = 0; i < Math.max(x.length, y.length); i++) {
      if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0);
    }
    return false;
  };
  async function release() {
    const opts = { cache: 'no-store', headers: { Accept: 'application/vnd.github+json' } };
    try {
      const r = await fetch('https://api.github.com/repos/' + REPO + '/releases?per_page=15', opts);
      if (!r.ok) throw new Error('GitHub answered ' + r.status);
      const list = (await r.json()).filter(x => !x.draft && !x.prerelease && (x.assets || []).length);
      if (list.length) {
        // v69: newest first; a platform missing from the newest release (a build that
        // couldn't run that day) falls back to its newest earlier build.
        list.sort((a, b) => (newer(a, b) ? -1 : newer(b, a) ? 1 : 0));
        list[0]._older = list.slice(1);
        return list[0];
      }
    } catch (e) { /* fall back to GitHub's latest */ }
    const r = await fetch('https://api.github.com/repos/' + REPO + '/releases/latest', opts);
    if (!r.ok) throw new Error('GitHub answered ' + r.status);
    return r.json();
  }

  function render(rel) {
    const tag = String(rel.tag_name || '').replace(/^valowish-app-v/, '');
    const date = rel.published_at ? new Date(rel.published_at).toLocaleDateString(undefined, { day: 'numeric', month: 'long', year: 'numeric' }) : '';
    $('#releaseLine').innerHTML = 'Latest version <b>' + tag + '</b>' + (date ? ', released ' + date : '') + '. <a href="' + rel.html_url + '">What\'s new</a>';
    $('#allFiles').href = rel.html_url;
    const assets = rel.assets || [];
    let main = null;
    for (const li of document.querySelectorAll('.platform')) {
      const p = li.dataset.os, box = li.querySelector('.files');
      box.textContent = '';
      for (const [k, re, label, what, primary] of kinds) {
        if (k !== p) continue;
        let a = assets.find(x => re.test(x.name)), from = '';
        if (!a) {
          for (const o of rel._older || []) {
            a = (o.assets || []).find(x => re.test(x.name));
            if (a) { from = String(o.tag_name || '').replace(/^valowish-app-v/, ''); break; }
          }
        }
        if (!a) continue;
        const el = document.createElement('a');
        el.className = 'file' + (primary ? ' main' : '');
        el.href = a.browser_download_url;
        el.innerHTML = '<b></b><small></small>';
        el.querySelector('b').textContent = label;
        el.querySelector('small').textContent = (from ? 'Version ' + from + ', ' : '') + what + ', ' + mb(a.size);
        box.appendChild(el);
        if (primary && p === os) main = a;
      }
      if (!box.children.length) box.innerHTML = '<span class="wait">Not in this release</span>';
      if (p === os) li.classList.add('mine');
    }
    // The Overwolf add-on (10.0): its own download.
    const addon = assets.find(x => /-Overwolf-addon\.zip$/.test(x.name));
    if (addon) {
      $('#addonDownload').href = addon.browser_download_url;
      $('#addonDownload').textContent = 'Download add-on ' + tag;
      $('#addonFile').textContent = addon.name + ', ' + mb(addon.size);
      $('#addonVersion').textContent = 'Matches VALOWISH ' + tag;
    } else {
      $('#addonFile').textContent = 'The add-on comes with releases from 10.0 on.';
    }
    // Your platform first, and the big button downloads it directly.
    const mine = document.querySelector('.platform.mine');
    if (mine) mine.parentNode.prepend(mine);
    if (main) {
      const b = $('#mainDownload');
      b.href = main.browser_download_url;
      b.textContent = 'Download for ' + osName;
    }
  }

  release().then(render).catch(() => {
    $('#releaseLine').textContent = 'GitHub didn\'t answer, so the version can\'t be shown right now.';
    for (const box of document.querySelectorAll('.files')) box.innerHTML = '<a class="file" href="https://github.com/' + REPO + '/releases/latest"><b>Releases</b><small>Open on GitHub</small></a>';
  });

  // Hero art: a real bundle and one of its guns, a different one each visit.
  const M = 'https://media.valorant-api.com/';
  const HERO = [
    ['Reaver', '2bd28382-48c6-8579-83e8-e9b64b783de3'], ['Prime', 'a26e0d1d-4886-7d62-6b4f-1996e706463d'],
    ['Glitchpop', '7dd3f7d8-455b-bc3a-94b8-af9fba0bebed'], ['Elderflame', '61583c81-4332-ff81-2ede-2a8248863c80'],
    ['Singularity', '36d14ec2-4376-a355-ad98-bdbc9b4b9e9a'], ['Oni', '6096a66f-43d2-d4ad-6421-84aee3386921'],
  ];
  const hero = HERO[Math.floor(Math.random() * HERO.length)];
  $('#heroGun').src = M + 'weaponskinchromas/' + hero[1] + '/fullrender.png';
  fetch('https://valorant-api.com/v1/bundles').then(r => r.json()).then(j => {
    const pick = (j.data || []).find(b => b.displayIcon && b.displayName === hero[0]);
    if (!pick) return;
    const img = new Image();
    img.onload = () => {
      $('#heroArt').style.backgroundImage = 'url("' + img.src + '")';
      $('#artCredit').textContent = pick.displayName + ' bundle';
    };
    img.src = pick.displayIcon;
  }).catch(() => {});
})();
