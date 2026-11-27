# DungeonNav

Dungeon Maps Navigation: maps of every dungeon and raid, level by level, with
bosses, rares, loot and the player's position and room (CurseForge 1833468,
All Rights Reserved: never copied into our code). Read from its source, 1.8.2.

- **Open**: `/dnav` (or `/dungeonnav`) toggles its window, in a dungeon on that
  dungeon; its minimap button too. A button for it: macrotext `/dnav`. It has
  no keybinding and no public Lua API: its functions are local.
- **Our copy is changed in one place**: its hook on `ToggleWorldMap` (M in a
  dungeon closed Blizzard's world map from its code and opened its own) is taken
  out, since an addon closing a Blizzard panel taints the controller's focus. M
  opens Blizzard's map; its window opens only as above. A new release must have
  the hook taken out again before it is installed.
- **Its enlarged-minimap option** moves Blizzard's `Minimap` into its window
  (parent, size, mask): writing into Blizzard's frames. Leave it off.
- Controller: `addon/WowCompanion/Providers/DungeonNav.lua` puts its window and
  link box in the game's focus cycle; L3 and R3 zoom its map out and in.
- Saved: `DungeonNavDB` (last map, options).
