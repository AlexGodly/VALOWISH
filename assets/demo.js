// VALOWISH website (v159): the app you can try on the front page. A phone and a
// computer draw the same state, so a tap in one shows in the other, like the real
// apps do through your account. Everything in it is sample data.
'use strict';
(function () {
  const M = 'https://media.valorant-api.com/';
  const TIER = { deluxe: ['Premium', '#d1548d'], ex: ['Exclusive', '#f5955b'], ultra: ['Ultra', '#fad663'] };
  const skin = (name, id, vp, t) => ({ name, img: M + 'weaponskinchromas/' + id + '/fullrender.png', vp, t });
  const SKINS = [
    skin('Prime Vandal', 'a26e0d1d-4886-7d62-6b4f-1996e706463d', 1775, 'deluxe'),
    skin('Glitchpop Phantom', '7dd3f7d8-455b-bc3a-94b8-af9fba0bebed', 2175, 'ex'),
    skin('Ion Sheriff', 'd3f81911-44e7-f0c1-cc6c-34bda3bff6d3', 1775, 'deluxe'),
    skin('Elderflame Operator', '61583c81-4332-ff81-2ede-2a8248863c80', 2475, 'ultra'),
    skin('Reaver Vandal', '2bd28382-48c6-8579-83e8-e9b64b783de3', 1775, 'deluxe'),
    skin('Singularity Phantom', '36d14ec2-4376-a355-ad98-bdbc9b4b9e9a', 2175, 'ex'),
    skin('Magepunk Sheriff', '2f82f035-47c9-e040-fb43-77a67ee408d9', 1775, 'deluxe'),
    skin('Forsaken Operator', 'e20d7984-4797-8c42-a90d-65a6ea15e71d', 1775, 'deluxe'),
    skin('RGX 11z Pro Vandal', '742740d0-4e50-57e1-af32-f991c7c640f8', 2175, 'ex'),
    skin('Oni Phantom', '6096a66f-43d2-d4ad-6421-84aee3386921', 1775, 'deluxe'),
    skin('Gaia\'s Vengeance Vandal', 'c9d93000-4133-3f68-20ea-81a307ef0540', 1775, 'deluxe'),
    skin('Reaver Operator', '27865910-4dd4-845f-8671-92988cc1c996', 1775, 'deluxe'),
  ];
  const AGENT = { Jett: 'add6443a-41bd-e414-f6ad-e58d267f4e95', Reyna: 'a3bfb853-43b2-7238-a4f1-ad90e9e46bcc', Omen: '8e253930-4c05-31dd-1b6c-968525494517', Sova: '320b2a48-4d9b-a075-30f1-1f93a9b638fa', Sage: '569fdd95-4d10-43ab-ca70-79becc718b46', Raze: 'f94c3b30-42be-e959-889c-5aa313dba261', Cypher: '117ed9e3-49f3-6512-3ccf-0cada7e3823b', Killjoy: '1e58de9c-4950-5125-93e9-a0aee9f98746', Viper: '707eab51-4836-f488-046a-cda6bf494859', Phoenix: 'eb93336a-449b-9c1b-0a54-a891f7921d69' };
  const face = a => M + 'agents/' + AGENT[a] + '/displayicon.png';
  const rank = n => M + 'competitivetiers/03621f52-342b-cf4e-4f86-9350a49c6d04/' + n + '/smallicon.png';
  const RANKS = { 17: 'Platinum 3', 18: 'Diamond 1', 20: 'Diamond 3', 21: 'Ascendant 1', 23: 'Ascendant 3', 24: 'Immortal 1' };
  const P = (name, agent, r, peak, level, party, gun) => ({ name, agent, r, peak, level, party, gun });
  const TEAMS = [
    [P('You', 'Jett', 21, 23, 214, 1, 'Reaver Vandal'), P('mintleaf', 'Sova', 20, 21, 168, 1, 'Oni Phantom'), P('kumo', 'Omen', 21, 24, 302, 0, 'Prime Vandal'), P('Dawnbreak', 'Sage', 18, 20, 97, 0, 'Ion Sheriff'), P('rio', 'Killjoy', 20, 20, 143, 0, 'Singularity Phantom')],
    [P('Halcyon', 'Reyna', 23, 24, 341, 2, 'RGX 11z Pro Vandal'), P('pixelpear', 'Raze', 21, 21, 188, 2, 'Glitchpop Phantom'), P('Nine', 'Viper', 20, 23, 256, 0, 'Magepunk Sheriff'), P('oslo', 'Cypher', 17, 18, 74, 0, 'Forsaken Operator'), P('Tamsin', 'Phoenix', 21, 21, 201, 0, 'Gaia\'s Vengeance Vandal')],
  ];
  const ART = ['d93ad22d-4db7-b6bc-5e9c-e5959bb9dd76', 'df3adf8c-4fa3-5f57-544d-eabf8b68713d', '90a0cd4b-4cd4-26ae-7a37-ee82f639bc04', 'd1f2aae0-4819-2e0e-8b15-61990259a9e3', 'aeca98db-4737-5e0f-3476-7eb8a16eb696', 'b06a92e4-48ab-81f5-244b-9987534a8603', '92ac6212-486a-03fb-b72d-18bde165f7cd', '7d2bc7ea-415a-ff08-6c12-27a73b7bad3e'];
  const NAMES = ['Prime', 'Glitchpop', 'Prime//2.0', 'Ruination', 'Oni', 'Oni, Ep 6', 'Glitchpop, EP 2', 'Prime, V26'];
  const RARE = [['Common', '#8fa3b5'], ['Rare', '#3fa9ff'], ['Ultra rare', '#ffc23d']];
  const STATS = [['Cards', '3,424', '#2fd18b'], ['Plays', '1,208', '#8a5cf6'], ['VALORANT games', '846', '#ff4655'], ['Trades', '57', '#2fd18b'], ['Sold to players', '193', '#4fb8e8'], ['Gifts sent', '24', '#e6c599']];
  const ICON = {
    store: '<path d="M4 8h16l-1 12H5L4 8Zm4 0a4 4 0 0 1 8 0"/>',
    live: '<path d="M12 3v4m0 10v4M3 12h4m10 0h4"/><circle cx="12" cy="12" r="5"/>',
    cards: '<path d="m9 5 9 2-3 13-9-2L9 5Z"/><path d="M6 7 4 16"/>',
    play: '<circle cx="12" cy="12" r="8"/><path d="M12 7v10M9 9.5h4.5a2 2 0 0 1 0 4H9"/>',
    profile: '<circle cx="12" cy="8" r="4"/><path d="M4 20c1-4 4-6 8-6s7 2 8 6"/>',
  };
  const PAGES = [['store', 'Store'], ['live', 'Live'], ['cards', 'Cards'], ['play', 'Party'], ['profile', 'Profile']];
  const svg = k => '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>';
  const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const fmt = n => n.toLocaleString('en-US');

  const S = { page: 'store', offers: [0, 1, 2, 3], open: new Set(), wish: new Set([3]), player: [0, 0], pack: null, side: 'heads', flip: null, chips: [10000, 10000, 10000], note: '', hide: new Set(), vp: 4695 };
  const shells = [...document.querySelectorAll('[data-app]')];
  if (!shells.length) return;

  function clock() {
    const s = 86400 - Math.floor(Date.now() / 1000) % 86400;
    return [s / 3600, (s % 3600) / 60, s % 60].map(x => String(Math.floor(x)).padStart(2, '0')).join(':');
  }

  const views = {
    store() {
      const all = S.offers.every(i => S.open.has(i));
      return '<div class="a-head"><b>Daily store</b><span>Resets in <i data-clock>' + clock() + '</i></span></div><div class="a-offers">' + S.offers.map(i => {
        const k = SKINS[i], t = TIER[k.t], on = S.open.has(i), w = S.wish.has(i);
        return '<div class="a-offer' + (on ? ' on' : '') + '" style="--t:' + t[1] + '">' +
          '<button class="a-flip" data-do="open" data-i="' + i + '" aria-label="' + (on ? esc(k.name) : 'Reveal this offer') + '"><span class="a-back"><img src="./assets/valowish-mark.svg" alt=""></span>' +
          '<span class="a-front"><img src="' + k.img + '" alt="" loading="lazy"><em>' + t[0] + '</em><b>' + esc(k.name) + '</b><small>' + fmt(k.vp) + ' VP</small></span></button>' +
          (on ? '<button class="a-wish' + (w ? ' on' : '') + '" data-do="wish" data-i="' + i + '" aria-pressed="' + w + '" aria-label="Wishlist"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 20 4 12a5 5 0 0 1 8-6 5 5 0 0 1 8 6l-8 8Z"/></svg></button>' : '') + '</div>';
      }).join('') + '</div><button class="a-btn" data-do="' + (all ? 'roll' : 'openall') + '">' + (all ? 'Draw another store' : 'Reveal all') + '</button>';
    },
    live() {
      const [a, b] = S.player, x = TEAMS[a][b];
      const team = (t, k) => '<div class="a-team t' + k + '">' + t.map((p, i) => '<button data-do="player" data-a="' + k + '" data-i="' + i + '" class="' + (a === k && b === i ? 'on' : '') + (p.party ? ' p' + p.party : '') + '"><img src="' + face(p.agent) + '" alt="' + p.agent + '" loading="lazy"><b>' + esc(p.name) + '</b><img class="r" src="' + rank(p.r) + '" alt="' + RANKS[p.r] + '" loading="lazy"></button>').join('') + '</div>';
      return '<div class="a-head"><b>Ascent, Competitive</b><span>7 : 5</span></div><div class="a-teams">' + team(TEAMS[0], 0) + team(TEAMS[1], 1) + '</div>' +
        '<div class="a-who"><img src="' + face(x.agent) + '" alt=""><div><b>' + esc(x.name) + '</b><span>' + RANKS[x.r] + ', peak ' + RANKS[x.peak] + '</span><span>Level ' + x.level + (x.party ? ', in a party' : '') + '</span><span>Plays with ' + esc(x.gun) + '</span></div></div>';
    },
    cards() {
      if (!S.pack) return '<div class="a-head"><b>Card shop</b><span>1 free pack</span></div><div class="a-packs"><button class="a-pack" data-do="pack" aria-label="Open the pack"><img src="./assets/valowish-mark.svg" alt=""><b>Daily pack</b><small>5 cards</small></button></div><button class="a-btn" data-do="pack">Open the pack</button>';
      return '<div class="a-head"><b>You got</b><span>' + S.pack.length + ' cards</span></div><div class="a-pull">' + S.pack.map((c, i) => '<div class="a-card" style="--t:' + RARE[c[1]][1] + ';--i:' + i + '"><img src="' + M + 'playercards/' + ART[c[0]] + '/largeart.png" alt=""><em>' + RARE[c[1]][0] + '</em><b>' + esc(NAMES[c[0]]) + '</b></div>').join('') + '</div><button class="a-btn" data-do="pack">Open another</button>';
    },
    play() {
      const f = S.flip, names = ['You', 'mintleaf', 'kumo'];
      return '<div class="a-head"><b>Coin Flip, together</b><span>' + (f ? (f.done ? (f.heads ? 'Heads' : 'Tails') : 'In the air') : 'Make your pick') + '</span></div><div class="a-table"><div class="a-coin' + (f ? (f.done ? ' done' : ' spin') : '') + (f && f.heads === false ? ' tails' : '') + '"><span><img src="./assets/valowish-mark.svg" alt=""></span><span>T</span></div></div>' +
        '<div class="a-seats">' + names.map((n, i) => { const d = f && f.done ? f.got[i] : 0; return '<div class="' + (d > 0 ? 'win' : '') + '"><b>' + n + '</b><span>' + fmt(S.chips[i]) + '</span><small>' + (f ? (f.done ? (d > 0 ? '+' : '-') + fmt(Math.abs(d)) : f.picks[i]) : i ? 'Ready' : 'Your turn') + '</small></div>'; }).join('') + '</div>' +
        '<div class="a-two"><button class="a-btn' + (S.side === 'heads' ? '' : ' off') + '" data-do="flip" data-i="heads"' + (f && !f.done ? ' disabled' : '') + '>Heads</button><button class="a-btn' + (S.side === 'tails' ? '' : ' off') + '" data-do="flip" data-i="tails"' + (f && !f.done ? ' disabled' : '') + '>Tails</button></div>';
    },
    profile() {
      return '<div class="a-hero"><div class="a-ring"><b>38</b><small>Level</small></div><div><b>Alex</b><span>Elite</span><div class="a-bar"><i></i></div></div></div><div class="a-head"><b>Stats</b><span>Tap one to hide it</span></div><div class="a-stats">' +
        STATS.map((x, i) => '<button data-do="stat" data-i="' + i + '" aria-pressed="' + !S.hide.has(i) + '" class="' + (S.hide.has(i) ? 'off' : '') + '" style="--t:' + x[2] + '"><small>' + x[0] + '</small><b>' + (S.hide.has(i) ? 'Hidden' : x[1]) + '</b></button>').join('') + '</div>';
    },
  };

  function draw() {
    for (const el of shells) {
      const f = document.activeElement && el.contains(document.activeElement) ? document.activeElement.dataset : null;
      const key = f && f.do ? '[data-do="' + f.do + '"]' + (f.i != null ? '[data-i="' + f.i + '"]' : '') + (f.a != null ? '[data-a="' + f.a + '"]' : '') : null;
      el.innerHTML = '<div class="a-top"><div class="a-plates"><span class="pl me">Alex</span><span class="pl riot">ALEX <i>#Godly</i></span><span class="pl coin"><b>' + fmt(S.vp) + '</b><b>200</b><b>2,405</b></span><span class="pl ic" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M6 17V11a6 6 0 0 1 12 0v6l1.5 2h-15L6 17Zm4 4h4"/></svg></span><span class="pl ic" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M4 5h12v9H8l-4 3V5Zm15 4v11l-4-3H9"/></svg></span><span class="pl ic end" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="m12 3 8 4.5v9L12 21l-8-4.5v-9L12 3Z"/><circle cx="12" cy="12" r="2.5"/></svg></span></div></div>' +
        '<nav class="a-nav" aria-label="Demo pages">' + PAGES.map(p => '<button data-do="page" data-i="' + p[0] + '" aria-current="' + (S.page === p[0] ? 'page' : 'false') + '" aria-label="' + p[1] + '">' + svg(p[0]) + '</button>').join('') + '</nav><div class="a-page a-' + S.page + '">' + views[S.page]() + '</div>';
      if (key) { const b = el.querySelector(key); if (b) b.focus({ preventScroll: true }); }
    }
    for (const b of document.querySelectorAll('[data-tour]')) b.setAttribute('aria-selected', String(b.dataset.tour === S.page));
    for (const b of document.querySelectorAll('[data-about]')) b.hidden = b.dataset.about !== S.page;
  }

  const some = (n, max, not) => { const out = []; while (out.length < n) { const i = Math.floor(Math.random() * max); if (!out.includes(i) && !(not || []).includes(i)) out.push(i); } return out; };
  const act = {
    page: d => { S.page = d.i; },
    open: d => { S.open.add(+d.i); },
    openall: () => { S.offers.forEach(i => S.open.add(i)); },
    roll: () => { S.offers = some(4, SKINS.length, S.offers); S.open = new Set(); },
    wish: d => { const i = +d.i; S.wish.has(i) ? S.wish.delete(i) : S.wish.add(i); },
    player: d => { S.player = [+d.a, +d.i]; },
    pack: () => { S.pack = some(5, ART.length).map((a, k) => [a, k === 4 ? (Math.random() < 0.35 ? 2 : 1) : Math.random() < 0.25 ? 1 : 0]); },
    stat: d => { const i = +d.i; S.hide.has(i) ? S.hide.delete(i) : S.hide.add(i); },
    flip: d => {
      if (S.flip && !S.flip.done) return;
      S.side = d.i;
      const heads = Math.random() < 0.5, side = () => Math.random() < 0.5 ? 'heads' : 'tails', picks = [d.i, side(), side()];
      const won = picks.map(p => (p === 'heads') === heads), n = won.filter(Boolean).length, pot = 1500;
      const f = S.flip = { heads, picks: picks.map(p => p === 'heads' ? 'Heads' : 'Tails'), done: false, got: won.map(w => w ? Math.floor(pot / n) - 500 : -500) };
      setTimeout(() => { f.done = true; if (S.flip === f) { f.got.forEach((g, i) => { S.chips[i] = Math.max(500, S.chips[i] + g); }); draw(); } }, matchMedia('(prefers-reduced-motion: reduce)').matches ? 200 : 1500);
    },
  };
  document.addEventListener('click', e => {
    const t = e.target.closest('[data-do]'), tour = e.target.closest('[data-tour]');
    if (tour) { S.page = tour.dataset.tour; return draw(); }
    if (!t || !t.closest('[data-app]')) return;
    act[t.dataset.do](t.dataset);
    draw();
  });
  // The arrow keys move between the tabs of the tour.
  document.addEventListener('keydown', e => {
    const t = e.target.closest && e.target.closest('[data-tour]');
    const by = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key];
    if (!t || !by) return;
    e.preventDefault();
    const l = [...document.querySelectorAll('[data-tour]')], n = l[(l.indexOf(t) + by + l.length) % l.length];
    n.focus(); n.click();
  });
  setInterval(() => { for (const c of document.querySelectorAll('[data-clock]')) c.textContent = clock(); }, 1000);

  // Phone or computer alone, where there is no room for both.
  const stage = document.querySelector('.stage');
  for (const b of document.querySelectorAll('[data-shell]')) b.addEventListener('click', () => {
    stage.dataset.show = b.dataset.shell;
    for (const x of document.querySelectorAll('[data-shell]')) x.setAttribute('aria-pressed', String(x === b));
  });
  draw();
})();
