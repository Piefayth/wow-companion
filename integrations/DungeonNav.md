# DungeonNav

Dungeon Maps Navigation: maps of every dungeon and raid, level by level, with
bosses, rares, loot and the player's position and room (CurseForge 1833468,
All Rights Reserved, never copied into our code). Read from its source, 1.12.0 (2026-12-02).

- **Open**: `/dnav` (or `/dungeonnav`) toggles its window, in a dungeon on that
  dungeon. Its minimap button does the same.
- **M in a dungeon**: in a dungeon it takes the world map's keys with priority override
  bindings on a button of its own (`DungeonKeys`), so M opens its window; Blizzard's map is
  never opened or closed from its code (1.8.2 closed it with `HideUIPanel`, a taint; gone).
  Its own key is `DUNGEONNAV_TOGGLE` in Key Bindings.
- **Position in 1.12.0**. `Locator.lua` cycles through four to six flight-master
  pins, super-tracking each and reading its 3D range with `C_Navigation.GetDistance()`.
  It fits x, y and height by least squares using the pin positions in `Anchors.lua`.
  The game often answers a switch within the call, allowing up to six readings
  in one frame. While the player stands still it switches only every 0.5 s
  because each switch redraws the quest tracker. It restores the player's
  tracked quest, waypoint, content, vignette or pin.
- The [2.9.0 release notes](https://www.curseforge.com/wow/addons/dungeon-maps-navigation/files/10369455)
  describe how the arrow follows walking pace and slides along walls during gaps
  in position readings.
- **Harvest** leaves the tracker alone while `DungeonNavLocator.IsRunning()`.
  It records no predicted positions. For each range it reads x and y from
  `UnitPosition` and fits only height using Newton or Gauss-Newton steps,
  halving any step that increases the sum of squared range errors.
- **Its enlarged-minimap option** moves Blizzard's `Minimap` into its window
  (parent, size, mask): writing into Blizzard's frames. Leave it off.
- Controller: `addon/WowCompanion/Providers/DungeonNav.lua` puts its window and
  link box in the game's focus cycle; Circle backs out (its list, then the
  window); L3 and R3 zoom.
- Saved: `DungeonNavDB` (last map, options).
