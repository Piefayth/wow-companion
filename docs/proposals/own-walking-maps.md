# Our own walking maps (a design note; the engine is not built)

Walking maps built by us from the game client's own terrain, buildings and doodads
(`tools/nav/`), so the Compendium's ground questions need no other addon's maps. What is
measured is in the player's research note of 2026-12-04; this is the design that follows from
it. Nothing here ships yet.

## What the maps are

For each map tile (533.33 yd, 128 x 128 cells of 4.17 yd, the cell `Sources.lua` already
answers in): every surface a player can stand on in each cell, with

- its **height** (quarter yards),
- its **kind**: ground, or water swum (the sea that tires is no surface),
- its **component**: the set of surfaces joined by walking (steps of a jump's height at most,
  under the game's 50 degree slope limit, through no wall).

And for the map: which components hold a fixed place (a flight or transport node), and the
**drops**: pairs of components, a fall of at most 14.57 yd leading one way from the first to the
second.

Reach is therefore never a flood over cells in the game. "Where can a walk from these points
get to" is: the components those points stand on, and what the drops lead to from them. A
few thousand table steps, against seconds of Lua for a flood over surfaces.

## The files

`tools/nav/pack.py` writes, per map, `Nav<map>.lua` (the map's part) and `Nav<map>_<n>.lua`
(the tiles, about 2 MB a file); `tools/nav/reader.lua` reads them, and
`tools/test_walkmaps.py` holds the two to each other under Lua 5.1. A tile is one string,
zlib in base64 (`C_EncodingUtil.DecodeBase64`, `DecompressString`), decoded when first asked
for:

    n         uint32            surfaces, in order of cell (I * 128 + J) then height
    counts    16384 x uint8     surfaces of each cell
    z         n x int16         quarter yards, each the difference from the one before (two byte planes)
    kind      n x uint8         1 ground, 2 water
    comp      n x uint16        an index into the tile's components (two byte planes)
    comps     uint16, then that many uint32 (four byte planes): the map's component numbers

Measured: Kalimdor 5.3 MB and Eastern Kingdoms 4.3 MB with only what a walk from a fixed place
reaches (15.7 MB for Kalimdor with every surface); loaded in 0.04 s; a tile's answer in 4.6 ms
of Lua 5.1.

## The engine addon

One addon, load on demand, with one more per continent for its tiles (a new folder needs a
game restart; a continent's files load when the player is first on it). It answers what
`addon/Harvest_Checklist/Sources.lua` asks today, so `Sources.lua` stays the only file that
names a walking engine and loses its Polestar parts in the same change:

- `Ground(inst, x, y, reach, ms)` -> `s, x0, y0, cs, C, spread, floors` exactly as
  `Sources.lua` documents them: `reader.lua`'s `Ground` is already this, per tile. A tile's
  decode is under a frame's budget, so `ms` needs no slicing; the decoded tiles are kept in a
  small cache (the last dozen: a decoded tile is four tables of its surfaces, some thousands of entries each).
- `Reach(inst, points)` -> a handle whose `Step` is done at once: each point's component (its
  tile read, the surface nearest the point's height, or the highest when it has none), then
  the drops from those and from the fixed places.
- A surface's reach has three answers, and the caller chooses which it shows: walked to (its
  component holds a fixed place or one of the player's points), by a drop only, not at all.
  `Sources.lua`'s 3 ("surfaces here, none reached") stays; "by a drop only" is a new fact a
  cell can carry.

Nothing class- or player-specific is in the maps; they are the same for every player of a
build. They are rebuilt per client build (`tools/nav/build.py`, about four minutes a
continent) and would ship as the addon's data.

## What must be true before it is built

- The reach question of the research note is settled in game (whether the ground Polestar's
  maps hold beyond slopes steeper than 50 degrees is walked): it decides the step and slope
  rules, and so every component.
- What is kept beyond the fixed places' reach is decided (ground only the player's own points
  reach exists: Hyjal's side): every surface (three times the size), or a stated rule.
- Insides like Blackrock Mountain's join to the outside.
