# Polestar

GPL: call it, never copy its code. A map, an arrow and levelling guides.

**Never read its databases** (the player, 2026-12-05): its Codex, quest database, NPC data,
guides' places and gear weights carry private servers' databases untagged, the data this
project bans (CLAUDE.md). No
`Polestar.Codex`, no `Polestar.Nav.nearby`, no `Polestar.Rares`, no `Polestar.Gear`, no
guide step's goals, no `Polestar.Nav.GetTravelData()`. Where a thing stands, who sells or
drops an item and the nearest service are the Compendium's (`WC.Use('itemSource')`,
`WC.Use('nav').find` / `.nearest`: what Harvest and other players recorded).

What is used:
- **Its arrow**: `WC.Use('nav').aim(map, x, y, label)` (x, y 0-100), never
  `Polestar.Nav.SetTarget` directly: aim makes it a trip, which ends at arrival and hands
  the arrow back to the guide (a target set directly is never cleared).
  `WC.Use('nav').clear()` clears it. Source: Polestar/Nav/Nav.lua. Polestar plans the whole
  way itself (passes, boats, zeppelins); `Polestar.Nav.GetRoute()` returns the legs (each
  `label`, `kind` walk/boat/..., `seconds`, `to`) to read the route back.
- **Its planner's times**, `WC.Use('nav').travel(...)` and `.jumps()` (Errands' routes):
  flagged, not cleared. The planner places its lifts, portals, class teleports and inns
  from private servers' databases (Polestar's THIRD_PARTY.md); the player has not ruled on
  it yet (docs/PLAN.md).
- **The route the player is on**, live: `WC.Use("guide").current()` (title, step, steps,
  stepTitle) and `.upcoming(n)`; under it, `Polestar.Engine`'s `GetGuide()`,
  `GetStepIndex()`, `GetStepCount()`. Titles only: never a step's places. Read them in a
  `lua` step through the data strip, not from Polestar's SavedVariables. **Name a guide by
  its `.title`, never its id**: ids are file slugs and can mislead. Source:
  Polestar/Core/Engine.lua.
- **Its pin layers** (`WC.Use('pins')`): our points drawn on its world map and minimap.
- Its install window, `PolestarWelcome`, opens on each new character: "the Polestar
  pop-up". `PolestarWelcome.Close:Click()` closes it as Skip install does.
- Polestar already does talents, trainer reminders, XP pace, vendoring greys, flight help
  and a bag button that deletes the cheapest junk (Polestar/QoL, Polestar/Talents): the
  player uses them; never rebuild those, and never read what they know.

Walking ground: the Compendium's walking maps are ours (Compendium_Walk<map>, built from the
game client's own files by tools/nav/); Polestar's are never an input.
