# Polestar

GPL-3.0-or-later, as ours is: its code may be taken, its copyright and credit kept (as it credits Shortest Path Forever); never its databases or walking maps (below). A map, an arrow and levelling guides. The arrow our code
aims is ours (`WC.Use('nav').aim(map, x, y, label)`, x, y 0-100; `.release()`: WowCompanion_Nav), never
Polestar's (its own guide still has it).

**Never read its databases** (the player, 2026-12-05): its Codex, quest database, NPC data,
guides' places and gear weights carry private servers' databases untagged, the data this
project bans (see `CLAUDE.md` in the source repository). No
`Polestar.Codex`, no `Polestar.Nav.nearby`, no `Polestar.Rares`, no `Polestar.Gear`, no
guide step's goals, no `Polestar.Nav.GetTravelData()`. Where a thing stands, who sells or
drops an item and the nearest service are the Compendium's (`WC.Use('itemSource')`,
`WC.Use('nav').find` / `.nearest`: what Harvest and other players recorded).

What is used:
- **Its planner's times**, `WC.Use('nav').travel(...)` and `.jumps()` (Errands' routes):
  flagged, not cleared. The planner places its lifts, portals, class teleports and inns
  from private servers' databases (Polestar's THIRD_PARTY.md); the player has not ruled on
  it yet (tracked in `docs/PLAN.md` in the source repository).
- **The route the player is on**, live: `WC.Use("guide").current()` (title, step, steps,
  stepTitle) and `.upcoming(n)`; under it, `Polestar.Engine`'s `GetGuide()`,
  `GetStepIndex()`, `GetStepCount()`. Titles only: never a step's places. Read them in a
  `lua` step through the data strip, not from Polestar's SavedVariables. **Name a guide by
  its `.title`, never its id**: ids are file slugs and can mislead. Source:
  Polestar/Core/Engine.lua.
- **Paired walking trials only:** the optional `routeWitness.open()` adapter sets an owner-scoped manual point with Nav.API.Navigate/Cancel and observes Nav.arrow.GetAngle/GetMode and the visible needle parts. It reads no location database and never calls Nav.Sample.
- **Its pin layers** (`WC.Use('pins')`): our points drawn on its world map and minimap.
- Its install window, `PolestarWelcome`, opens on each new character: "the Polestar
  pop-up". `PolestarWelcome.Close:Click()` closes it as Skip install does.
- Polestar already does talents, trainer reminders, XP pace, vendoring greys, flight help
  and a bag button that deletes the cheapest junk (Polestar/QoL, Polestar/Talents): the
  player uses them; never rebuild those, and never read what they know.

Walking ground: our walking maps are ours (WowCompanion_Walk<map>, built from the
game client's own files by `crates/wc-nav`); Polestar's are never an input.

Player fork (rebased on upstream `v0.5.0.3`):
- `guide-native-focus` (installed): in `Polestar/UI/GamepadGuide.lua`, with Forever's
  gamepad interface enabled, the focus binding registers `PolestarGuideFrame` into the
  game's native focus cycle (`ShowUIPanel`, `GamepadMode.FrameControlsManager`, leaving on
  combat activation and refocusing after).
- `class-trainer-anywhere` (rebased on `v0.5.0.3`, not installed): removes the
  `goal.zone` / `Guides.AnyTrainer` zone-pinning rule on `train class` steps and ranks
  class trainers by route detour with teleports and Hearthstone back (`Nav.HearthInn`).
- `train-before-hearth` (rebased on `class-trainer-anywhere`, not installed): adds
  `Engine.TrainNow` / `GF.TrainIfNow` to point the arrow at a class trainer first before
  a Hearthstone leg when that detour is cheapest, counting a cooling Hearthstone's wait
  remaining on the way back.
- Removed as superseded: `nav-ground` (`Path.Ground` / `Polestar_Nav/Routing/Ground.lua`),
  deleted locally and from origin once `WowCompanion_Walk<map>` replaced it.
