# DungeonNav

Dungeon Maps Navigation shows dungeon and raid floors, bosses, rares, loot
and the player's position and room. Checked the installed 2.5.6 source
on 2026-12-18 (CurseForge 1833468, All Rights Reserved, never copied).

- `/dnav`, `/dungeonnav` and the minimap button toggle the window.
  In a dungeon, `DungeonKeys` can override the world map keys (normally M)
  on DungeonNav's own button. Its separate binding is `DUNGEONNAV_TOGGLE`.
- Leave the enlarged minimap off. It reparents, resizes and masks Blizzard's
  `Minimap`.
- `addon/WowCompanion/Providers/DungeonNav.lua` puts the window and link box
  in the controller focus cycle. Circle backs out of the list, then the
  window. L3 and R3 zoom.
- `DungeonNavDB` saves the last map and options. `DungeonNavCharDB` stores
  learned height offsets by form.

## Installed locator (2.5.6)

`Locator.lua` super-tracks known map pins and reads each marker's screen
coordinates from `C_Navigation.GetFrame()`. `Fit` adjusts x, y, z, camera yaw and pitch to
match the projected pins, adding turn rates and facing when needed. It raises
least-squares damping after a failed trial and lowers it after an improvement.
`Hold` probes nearby positions to check the initial fix. During tracking,
`Sureness` estimates uncertainty, counting the height prior only with
`heightKnown`.

`PlanBox` combines room elevations with `map.heights` to bound the search.
`prior.Learn` estimates the offset above the floor. `prior.Walked` checks a
candidate floor by following the ground from the last known surface.
`Walk` integrates speed and heading between fixes, remembering forward
speed for when the game hides it.

`DungeonNavLocator.Get()` returns x, y, height, camera yaw, fix age, speed
and uncertainty when the locator has a confident fix. Harvest declines to
borrow the tracker while `DungeonNavLocator.IsRunning()`.

## Positioning in 2.9.0 and the Companion

The [2.9.0 release notes](https://www.curseforge.com/wow/addons/dungeon-maps-navigation/files/10369455)
report steadier tracking in fights, quicker recovery during turns and
sliding along walls during gaps. The announcement describes a Kalman
filter over the position fit and a particle filter for gaps.

`WowCompanion_Nav/Arrow.lua` calls `Harvest.Height` live. It accepts a fix
only if the instance and x, y still match. Travel applies floor geometry
after the fit so a presumed floor cannot bias the measurement.

- **Levenberg–Marquardt fit.** Harvest also needs damping when nearly
  horizontal ranges barely change with height. With x and y from
  `UnitPosition`, `M.Height` can calculate the extra Newton curvature
  directly. It uses the positive part to damp Gauss–Newton, halves uphill
  steps and keeps damping out of the standard error passed to the arrow.
- **Interacting multiple model Kalman filter.** DungeonNav smooths successive
  fits across movement changes. Mixing past fixes into a Harvest observation
  could carry an old height across a landing. Smoothing the arrow's x and y
  would also move them away from the point where the height was measured.
- **Learned walking pace.** Each range has its own measured x and y, even
  while moving. The arrow reads displacement directly and suspends steering
  when the position is hidden. Neither needs to infer distance from pace.
- **Wall collision.** Harvest predicts no path that could cross a wall.
  The arrow already uses `Travel.Locate` to follow connected walkable
  surfaces between height fixes.
- **Particle filter for gaps.** Sampled positions cannot supply a missing
  range. When several floors remain possible, the arrow requests another
  height measurement and can report “Need your floor”. A probable floor
  cannot establish where the route starts.
