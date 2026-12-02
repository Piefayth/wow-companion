# This player's copies of other addons

How the addons installed here differ from the stock ones that `integrations/<folder>.md`
describes. Every install, its patches and their backups are recorded in
`%LOCALAPPDATA%\wow-companion\addons.json`.

## Auctionator

Patched (2026-11-19): a price book per house, `PvE Horde` and `PvE Neutral` in the
saved variables, picked by the auctioneer's faction as the house opens;
`Auctionator.Database` and every API read are the house the player stands at, else
the faction's. Unproven until a neutral scan leaves the faction book's day unchanged.
Its price books are saved in 10,000-item pieces (2026-11-27: one book past
DeserializeCBOR's 100 MiB limit had loaded empty).

## DungeonNav

Our copy is changed in two places (`python -I player/tools/patch_dungeonnav.py
"<AddOns>/DungeonNav"` makes both; every new release gets it before it is installed):
its hook on `ToggleWorldMap` is taken out, so M opens Blizzard's map in a dungeon too;
and `DungeonNavView` is added (`Pan(dx, dy)`, `Turn(dyaw, dtilt)`, `Fit()`,
`Stacked()`), the view for a controller, which Providers/DungeonNav.lua drives.

## LayerSwap

Patched (2026-11-21, 2026-11-25): no panel popup after a host who did not move them; a
host confirmed on their layer stays out of searches for 10 minutes; an avoided host
stays out of searches on any layer.

## Polestar

Their own fork (Piefayth/polestar): upstream's release with the `guide-native-focus`
branch's files over it (gamepad focus in the guide).
