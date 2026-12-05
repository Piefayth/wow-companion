# Our own walking maps

Walking maps built by us from the game client's own terrain, buildings and doodads
(`tools/nav/`), so the Compendium's ground questions need no other addon's maps. What was
measured is in the player's research note of 2026-12-04 (player/research/own-walking-maps-2026-12-04.md).
Built and read since 2026-12-05; this note says what the maps are and how the Compendium reads them.

## What the maps are

For each map tile (533.33 yd, 128 x 128 cells of 4.17 yd, the cell `Sources.lua` answers in):
every surface a player can stand on in each cell, with

- its **height** (quarter yards),
- its **kind**: ground, or water swum (the sea that tires is no surface),
- its **component**: the set of surfaces joined by walking (steps of a jump's height at most,
  under the game's 50 degree slope limit, through no wall).

And for the map: which components a walk from a fixed place (the client's flight and transport
nodes, `TaxiNodes`) reaches, and the **drops**: pairs of components, a fall of at most 14.57 yd
leading one way from the first to the second.

Every surface is kept, reached from a fixed place or not: the player's own walked points seed the
reach in game, and the ground only they reach (Hyjal's side) must be there.

Reach is therefore never a flood over cells in the game. "Where can a walk from these points
get to" is: the components those points stand on, and what the drops lead to from them, over
the fixed places' reach the maps carry. A few thousand table steps.

## The files

`python tools/nav/pack.py <map>` writes, per map, load-on-demand data addons in the WowCompanion
group, each needing `Harvest_Checklist` (so a dictation install, without the Agent, leaves them out):

- `Compendium_Walk<map>`: `Map.lua`, `HarvestChecklist.Sources.Maps[<map>] = { reach, drops, parts, tiles = {} }`
  (reach a byte a component: 2 walked to from a fixed place, 1 by a drop only, 0 not; drops pairs of
  uint32 as byte planes, sorted by the component left; parts a byte a tile, the part holding it);
- `Compendium_Walk<map>_<n>`: `Tiles.lua`, about 2 MB of tiles into that table.

A tile is one string, zlib in base64 (`C_EncodingUtil.DecodeBase64`, `DecompressString`):

    n         uint32            surfaces, in order of cell (I * 128 + J) then height
    counts    16384 x uint8     surfaces of each cell
    z         n x int16         quarter yards, each the difference from the one before (two byte planes)
    kind      n x uint8         1 ground, 2 water
    comp      n x uint16        an index into the tile's components (two byte planes)
    comps     uint16, then that many uint32 (four byte planes): the map's component numbers

Kalimdor 15.7 MB in 9 addons, the Eastern Kingdoms 12.2 MB in 7 (build 1.60.1.71139).

## The reader

`addon/Harvest_Checklist/Sources.lua` is the only reader (`tools/test_walkmaps.py` holds it to
`pack.py` under Lua 5.1):

- the map's addon is loaded when the map is first asked about, a part when a tile in it is: one
  load a call (the caller asks again), never in a fight;
- `Ground(inst, x, y, reach, ms)` -> `s, x0, y0, cs, C, spread, floors`, read in slices of `ms`;
  the last 32 tiles read are kept, and a read under way is resumed by whoever asks next;
- `Reach(inst, points)` -> a handle whose `Step(ms)` reads the points' tiles in slices: a point
  seeds the components of the floor it stood on (the cell's one floor its height allows, within
  its error; every floor when it has no height), and a cell where more than one floor is allowed
  seeds nothing; then the drops from those;
- an instance map with no maps installed answers nothing (every cell ground), as does a tile
  whose part would not load.

## Open

- Whether the ground Polestar's maps hold beyond slopes steeper than 50 degrees is walked (the
  research note's four test spots): it decides the step and slope rules, and so every component.
- Insides like Blackrock Mountain's join to the outside.
- Instances and Zephras Isle are not built.
