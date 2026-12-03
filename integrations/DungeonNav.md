# DungeonNav

Dungeon Maps Navigation: maps of every dungeon and raid, level by level, with
bosses, rares, loot and the player's position and room (CurseForge 1833468,
All Rights Reserved: never copied into our code). Read from its source, 1.12.0 (2026-12-02).

- **Open**: `/dnav` (or `/dungeonnav`) toggles its window, in a dungeon on that
  dungeon; its minimap button too. A button for it: macrotext `/dnav`. It has
  no keybinding; its functions are local.
- **M in a dungeon**: in a dungeon it takes the world map's keys with priority override
  bindings on a button of its own (`DungeonKeys`), so M opens its window; Blizzard's map is
  never opened or closed from its code (1.8.2 closed it with `HideUIPanel`, a taint; gone).
  Its own key is `DUNGEONNAV_TOGGLE` in Key Bindings.
- **Where it puts you** (`Locator.lua`): `UnitPosition` gives no height on Forever, so it
  triangulates. It super-tracks a flight master's map pin (every one's 3D position is in
  `Anchors.lua`), reads `C_Navigation.GetDistance()` (a 3D distance), cycles through four to
  six, and solves x, y and height by least squares. The game often answers a pin switch
  within the call, so up to six readings are taken in one frame (1.9.2: first position in a
  fraction of a second, refound after a teleport within one); standing still it switches
  only every 0.5 s, since each switch redraws the quest tracker. It puts the player's own
  tracked quest, waypoint, content, vignette or pin back.
- **Its enlarged-minimap option** moves Blizzard's `Minimap` into its window
  (parent, size, mask): writing into Blizzard's frames. Leave it off.
- Controller: `addon/WowCompanion/Providers/DungeonNav.lua` puts its window and
  link box in the game's focus cycle; Circle backs out (its list, then the
  window); L3 and R3 zoom.
- Saved: `DungeonNavDB` (last map, options).
