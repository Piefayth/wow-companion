# DungeonNav

Dungeon Maps Navigation: maps of every dungeon and raid, level by level, with
bosses, rares, loot and the player's position and room (CurseForge 1833468,
All Rights Reserved: never copied into our code). Read from its source, 1.8.2.

- **Open**: `/dnav` (or `/dungeonnav`) toggles its window, in a dungeon on that
  dungeon; its minimap button too. A button for it: macrotext `/dnav`. It has
  no keybinding; its functions are local, but for our DungeonNavView (below).
- **Our copy is changed in two places** (`python -I tools/patch_dungeonnav.py
  "<AddOns>/DungeonNav"` makes both; every new release gets it before it is
  installed): its hook on `ToggleWorldMap` (M in a dungeon closed Blizzard's
  world map from its code and opened its own) is taken out, since an addon
  closing a Blizzard panel taints the controller's focus, so M opens Blizzard's
  map; and `DungeonNavView` is added (`Pan(dx, dy)`, `Turn(dyaw, dtilt)`,
  `Fit()`, `Stacked()`), the view for a controller.
- **Its enlarged-minimap option** moves Blizzard's `Minimap` into its window
  (parent, size, mask): writing into Blizzard's frames. Leave it off.
- Controller: `addon/WowCompanion/Providers/DungeonNav.lua` puts its window and
  link box in the game's focus cycle; Circle backs out (its list, then the
  window); L3 and R3 zoom; Square fits the map; the right stick with L1 held
  pans, with R1 held turns and tilts the 3D view.
- Saved: `DungeonNavDB` (last map, options).
