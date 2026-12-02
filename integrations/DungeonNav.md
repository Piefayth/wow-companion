# DungeonNav

Dungeon Maps Navigation: maps of every dungeon and raid, level by level, with
bosses, rares, loot and the player's position and room (CurseForge 1833468,
All Rights Reserved: never copied into our code). Read from its source, 1.8.2.

- **Open**: `/dnav` (or `/dungeonnav`) toggles its window, in a dungeon on that
  dungeon; its minimap button too. A button for it: macrotext `/dnav`. It has
  no keybinding; its functions are local.
- **M in a dungeon**: it hooks `ToggleWorldMap` and, in a dungeon, closes
  Blizzard's world map from its own code (`HideUIPanel`) and opens its window.
  An addon closing a Blizzard panel taints the controller's focus
  (docs/game-code-rules.md), so after M in a dungeon the controller's protected
  calls may be refused until a reload.
- **Its enlarged-minimap option** moves Blizzard's `Minimap` into its window
  (parent, size, mask): writing into Blizzard's frames. Leave it off.
- Controller: `addon/WowCompanion/Providers/DungeonNav.lua` puts its window and
  link box in the game's focus cycle; Circle backs out (its list, then the
  window); L3 and R3 zoom. Square fits the map, and the right stick with L1 held
  pans, with R1 held turns and tilts the 3D view, only where the copy installed
  defines `DungeonNavView` (`Pan(dx, dy)`, `Turn(dyaw, dtilt)`, `Fit()`), which
  the stock addon does not.
- Saved: `DungeonNavDB` (last map, options).
