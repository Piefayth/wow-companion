# Polestar

GPL: call it, never copy its code. Map, arrow, a full Forever database.

Polestar has the map, the arrow and a full NPC
database; use its arrow, never build a second one:
- `Polestar.Nav.nearby.Go(kind)`: aims the arrow at the nearest service by travel time
  and prints it; `.Find(kind)` returns place, seconds without aiming. Kinds: innkeeper,
  repair, vendor, food, reagents, trainer (+ profession), class, weapon, bank, mailbox,
  auction, flight, stable. `.EndTrip()` sends the arrow back to the guide.
- Aiming the arrow anywhere: `WC.Use('nav').aim(map, x, y, label)` (x, y 0-100),
  never `Polestar.Nav.SetTarget` directly: aim makes it a trip, which ends at
  arrival and hands the arrow back to the guide (a target set directly is never
  cleared). `WC.Use('nav').clear()` clears it. Source: Polestar/Nav/Nav.lua.
  Polestar plans the whole way itself (passes, boats, zeppelins): aimed at Booty
  Bay from Kalimdor it went through Ratchet's boat unasked. `Polestar.Nav.GetRoute()`
  returns the legs (each `label`, `kind` walk/boat/..., `seconds`, `to`) and the
  current one, to read the route back. Source: Polestar/Nav/Travel.lua.
- Its install window, `PolestarWelcome`, opens on each new character: "the
  Polestar pop-up". `PolestarWelcome.Close:Click()` closes it as Skip install
  does (settings unchanged; it does not come back on that character).
- `Polestar.Codex` is a full Forever database: `.Item(id)` gives sources (vendor
  with cost, drop with npc and chance, quest, craft, rep standing), `.Npc(id)`,
  `.Quest(id)`, `.Loot(kind, id)`, `.Each(kind, fn)`; call `.Load()` first. Use it
  for where an item comes from, what it costs, drop odds. Source: Polestar/Lookup/Codex.lua.
- Polestar already does talents, trainer reminders, XP pace, vendoring greys,
  flight help, a bag button that deletes the cheapest junk when the bags run low
  (QoL/Space.lua) and an offer to wear better gear from loot or a merchant
  (QoL/Wear.lua) (Polestar/QoL, Polestar/Talents): use it, never rebuild those.

Guidance for a quest Polestar has no guide for: aim its arrow
  (`WC.Use('nav').aim`) and pin the spots (`WCPins`), with places from
  `Polestar.Codex` (`.Quest(id)`, `.Npc(id)`). Polestar also takes guides as data
  (`Polestar.Import`, its import strings), a route not built yet.

The route the player is on, live: `WC.Use("guide").current()` (title, step, steps,
stepTitle) and `.upcoming(n)`; under it, `local E = Polestar.Engine`; `E.GetGuide()` (the
active guide: `.id`, `.title`, `.steps`, each step with `.title`), `E.GetStepIndex()`,
`E.GetStepCount()`, `E.GetTabs()`. Read them in a `lua` step through the data strip,
not from Polestar's SavedVariables (as of the last reload). **Name a guide by its
`.title`, never its id**: ids are file slugs and can mislead (a slug can name one
zone while the guide's title names others). Source: Polestar/Core/Engine.lua.

Gear scoring: `Polestar.Gear` (Polestar/Gear/Gear.lua). `GetSpec()` -> key, label,
source: the spec from the talent tree with the most points ("talents"), its
options' choice ("setting"), or the player's adjusted weights ("custom");
Forever's own spec API gives only the class.
`CompareToEquipped(link)` ({score, delta, pct, slot, usable, empty, ...}),
`IsUpgrade(link)`, `FillsEmptySlot(link)`, `WeightsFor(class, key, level)`. Our
`gear` capability's `upgrade(link)` is it (Providers/Gear.lua); the bag window
judges upgrades with it. **The player tunes the weights in Polestar, never in
ours**: every stat weight can be changed or added there, and our upgrades follow.
`Polestar.Gear.ShowWeightsSetting()` opens Polestar's settings at those weights
(its own window); `GetWeights()` gives the weights in use.

Walking ground: Polestar_Nav (load on demand; loaded once Polestar walks the arrow) sets
`Polestar_NavEngine`, its walking router. `Polestar_NavEngine.Ground(map, x, y, reach, ms)` (the
player's fork, branch nav-ground, Routing/Ground.lua) gives the walking map's tile holding
world point x, y (UnitPosition's frame, x north, y west; map the instance map ID) as a
string of C * C bytes (1 ground, 2 water only: swum, the sea the game tires you in is not in
the maps; 0 neither), then the tile's corner, cell size, C and a second string, each cell's
yards between its highest and lowest surface (floors over one another); false for a tile with
no data, nil where it cannot tell (that continent's part not loaded, outside the maps). With
`ms` it works in slices and answers true until done. `Polestar_NavEngine.Reach(map, seeds)`
(same file) walks from world points as the router does (steps, links, arcs, the entrance
graph, lifts), in slices (`.Step(ms)`); given to Ground, a cell whose surfaces it all misses
is 3. Seeds: `Polestar.Nav.GetTravelData()` (taxi, inns, transports, portals: `c`, `wx`,
`wy`). Harvest: Checklist reads these, and `Polestar.Codex`'s spawns, roles and quests, in its
`Sources.lua` alone.
