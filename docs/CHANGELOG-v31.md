# VALOWISH v31 — Store Decision Engine & Bundle Reserve

## What's New

### Store Decision Engine
- New Decision Engine panel on the Daily Store Check page
- Every skin in today's store gets a verdict: **BUY**, **SAVE UP** or **SKIP**, with the reason shown
- BUY: the skin is on your Priority (with its rank), Wishlist or a buying plan and you can afford it
- SAVE UP: you want it but your VP balance is short — shows exactly how much more you need
- SKIP: you already own it or it's not on any of your lists
- Day verdict at the top: BUY DAY, SAVE UP or SKIP DAY, with the total VP for everything worth buying
- Rules you can change: auto-skip owned items, which lists count as "want" (Wishlist, Priority, buying plans), and a minimum VP buffer to keep in reserve before buying
- If your VP balance is 0 (not set), affordability is not judged — set it in Settings

### Bundle Reserve
- New **Bundle Reserve** page under Operations
- Reserve any bundle you want to buy when it comes back to the store
- Add a note to each reserved bundle (e.g. which items you're after)
- Reserve or un-reserve straight from a bundle's details page
- Owned bundles are hidden from the picker

## Fixes
- Browser cache tags were still on v29 after the v30 release, so some returning visitors could get old files — app files and the offline cache now use v31

## Data
- New fields `bundleReserve` and `storeDecisionRules`, synced to the cloud like the rest of your data. Older backups load with the default rules.
