# VALOWISH v30 — Tier Lists, Wishlist Progress & Quality of Life

## What's New

### Tier Lists
- Create unlimited tier lists for any cosmetic type — skins, agents, sprays, player cards, buddies, and more
- Mixed lists: combine multiple item types in one tier list
- Default S/A/B/C/D tiers with custom labels and colours
- Reorder tiers, rename, duplicate, and delete tier lists
- **Link to Priority**: use a tier list as your purchase priority order — the top tiers become highest priority
- Unranked panel: items from your Wishlist, Priority, and Favorites that haven't been placed yet appear in the unranked row
- Item picker modal to add any cosmetic to any tier
- Tier Lists are under the Collection section in the navigation

### Wishlist Progress
- New progress panel on the Wishlist page showing how many wishlisted items you own
- Broken down by item kind (Skins, Agents, Sprays…) and by weapon
- "Got" means the item is in your Locker — not necessarily purchased through VALOWISH

### Price Fix
- Fixed a bug where skins priced by rarity (e.g. "Select Edition") didn't match the rarity price table
- Items like "Select Edition" now correctly look up the "Select" rarity price

### New-User Defaults
- New accounts start with a blank agent name and 0 VP instead of placeholder values

### In-App Modals
- All browser `confirm()` and `prompt()` dialogs replaced with styled in-app modals
- Affects: VP low-balance warning, buy plan rename/delete, loadout rename, goal VP amount, history clear, data reset, backup import, cloud conflict resolve, recovery restore, legacy restore, account delete

### Repo Cleanup
- All `CHANGELOG-vNN.md` files moved to `docs/`
- Removed `development/` folder
- Removed stale `CHANGELOG_READY.md`

## Technical
- `db.tierLists` array added to data model; normalized and migrated automatically
- `blank()` updated: `name: ''`, `vp: 0`, `tierLists: []`
- Tier list state: `activeTierListId`, `tierListPicker`, `tierListPickerKind`, `tierListPickerQuery`, `tierListPickerPage`, `tierListPickerTierIdx`
- Modal system: `modalKind`, `modalData`, `modalInput`, `openModal()`, `closeModal()`, `modalHTML()`
- NAV updated to include Tier Lists under COLLECTION
- `pageContent()` routes `'tierlists'` to `tierlists()`
- `wishlistProgress()` added, shown on Wishlist collection page
