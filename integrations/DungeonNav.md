# DungeonNav

Dungeon Maps Navigation: maps of every dungeon and raid, level by level, with
bosses, rares, loot and the player's position and room (CurseForge 1833468,
All Rights Reserved, never copied into our code).

- **Open**: `/dnav` (or `/dungeonnav`) toggles its window, in a dungeon on that
  dungeon. Its minimap button does the same.
- **M in a dungeon**: in a dungeon it takes the world map's keys with priority override
  bindings on a button of its own (`DungeonKeys`), so M opens its window; Blizzard's map is
  never opened or closed from its code (1.8.2 closed it with `HideUIPanel`, a taint; gone).
  Its own key is `DUNGEONNAV_TOGGLE` in Key Bindings.
- **Position**. DungeonNav estimates position from 3D ranges to super-tracked
  flight masters. [Version 2.9.0](https://www.curseforge.com/wow/addons/dungeon-maps-navigation/files/10369455)
  carries the arrow through gaps using walking pace and wall collisions.
  Treat that position as an estimate even when the arrow keeps moving.
  Harvest leaves the tracker alone while `DungeonNavLocator.IsRunning()`.
  For its own fixes Harvest takes x and y from `UnitPosition` at each reading
  and fits only height by damped least squares. It records no predicted positions.
- **Its enlarged-minimap option** moves Blizzard's `Minimap` into its window
  (parent, size, mask): writing into Blizzard's frames. Leave it off.
- Controller: `addon/WowCompanion/Providers/DungeonNav.lua` puts its window and
  link box in the game's focus cycle; Circle backs out (its list, then the
  window); L3 and R3 zoom.
- Saved: `DungeonNavDB` (last map, options).
