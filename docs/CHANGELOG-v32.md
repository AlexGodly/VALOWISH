# VALOWISH v32 — Fully Configurable Store Decision Engine

## What's New

### Decision engine (rebuilt)
- Every Daily Store offer gets one of: **BUY NOW**, **HIGH PRIORITY**, **CONSIDER**, **SAVE VP**, **SKIP**, **ALREADY OWNED**, **NOT ON WISHLIST**
- Each verdict lists the reasons behind it: rank, thresholds, weapon group, phase, rules that matched, budget and opportunity cost
- A skin is never recommended just because it's in the store; wrong weapon variants are explained (e.g. Phaseguard Ghost when only Phaseguard Vandal is wanted)
- When several offers are each affordable but not together, the best-ranked ones keep their call and the rest drop to CONSIDER
- Engine lives in its own file (`assets/engine.js`) with no DOM or storage access

### Daily Store tabs
- **Daily Store** — any number of offers (4 by default, up to 8), add/remove slots, mark the store as reviewed
- **Purchase Rules** — the full rule editor
- **Purchase Phases** — long-term buying stages
- **History** — past stores, what was recommended vs. what you bought, and your purchase log

### Purchase Rules
- **Strategy presets**: create (from Wishlist First or blank), switch, duplicate, rename, reset to defaults, delete, export and import as JSON
- **Skins & ranking**: wishlist-only on/off, owned handling, Priority levels (MUST raises, LOW lowers). Ranking reuses your existing Priority list (global and per-weapon order), then the rest of the Wishlist
- **Weapon priorities**: unlimited weapon groups with levels, relative (rank boost) or absolute (higher group always first)
- **Thresholds**: rank limits for BUY NOW / HIGH PRIORITY / CONSIDER, counted per weapon or across the whole list
- **VP & budget**: balance, reserve, max per purchase, max per period (any number of days), save for higher-ranked skins, allow delaying a higher priority, allow lower-priority buys
- **Advanced rules**: AND / OR conditions on wishlist rank, rank within weapon, weapon, weapon category, weapon priority level, price, current VP, owned, wishlisted, active phase, in phase, skin priority level, edition. Actions: BUY NOW, HIGH PRIORITY, CONSIDER, SAVE VP, SKIP, exclude, raise or lower priority by N ranks. Reorder, duplicate, disable. Conflicts resolve by "highest rule wins" or "strictest result wins". Invalid rules are flagged and ignored

### Purchase Phases
- Unlimited phases: rename, reorder, enable/disable, weapons and extra skins per phase
- Completion: every target owned, a number of skins owned, or manual only — always checked against your Locker
- Auto-advance or pick the active phase yourself
- Skins outside the active phase: skip, cap at CONSIDER, or no effect

### Wishlist First preset
- Phase 1: Vandal and Sheriff wishlist skins, either weapon can be bought, no order between them
- Phase 2 (after both are complete): every weapon, best-ranked wishlist skins first
- Only wishlisted, unowned skins; affordability and opportunity cost checked

### Simulation
- Compare buying vs. skipping any offer: VP after, skins still wanted, phase progress, which next targets stay affordable, and how the other offers' verdicts change
- Nothing is marked owned until you press CONFIRM PURCHASE

### Purchase tracking
- Confirmed purchases mark the skin owned, remove it from Wishlist/Priority, take the VP, save the date and price
- **Undo purchase** restores Locker, VP and the lists it was on; **Delete record** removes only the log entry
- ✓ BOUGHT anywhere in VALOWISH now records a purchase too

### Validation
- Warnings for impossible setups: limits in the wrong order, reserve above balance, weapon in two groups, phases on with none enabled, broken rules
- Imported or synced rules are repaired so bad data can't break the page

## Data
- New fields `strategy` and `purchases`, synced to the cloud with the rest of your data
- v31 decision settings (skip owned, VP buffer) carry over into the Wishlist First preset
