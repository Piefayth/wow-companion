# Walking on a Recast navmesh

Our walking maps are a navigation mesh: convex polygons where a player stands, baked offline with Recast from the game
client's own terrain, buildings and models, searched and followed in game by Travel's `Walk.lua` and the arrow. Built
2026-12-10 from the prototype the player approved (its measurements: the prototype's `RESULT.md`, 2026-12-09); it
replaced the sampled cell maps (`surfaces.py`, `reach.py`, the grid search, its straightening and sight lines).

## The bake (`tools/nav/`)

- `recast/`: upstream recastnavigation's Recast library at commit 9f4ce644 (2026-02-27), unmodified, under its zlib
  licence (`recast/License.txt`). Vendored, not fetched: the bake needs no network and the exact source is in our
  history; only `Recast/` is kept (Detour is not used).
- `rcbake.cpp`, built by `bake.py` with MSVC into `<checkout>/target/nav/rcbake.exe`: one ADT a Recast tile (1024 cells
  of 0.52 yd), with a border holding the longest fall one of its edges starts. Around Recast's calls, ours:
  - **sunk**: a span deeper in the lowest liquid over it than SWIM (water), or under magma or slime at all, is no ground;
  - **step-over**: a steep strip between walkable spans within a climb of each other is walkable (below);
  - **seams**: each contour edge on the tile's border gets back its raw vertices every 32 cells (the largest power of
    two under maxEdgeLen), so both sides of a border cut it at the same columns, with their own heights;
  - **bands**: a heightfield per band of walkable heights more than a fall and a body apart (a span holds 2,048 yd;
    Teldrassil's ADT reaches from the sea floor to the tree's top);
  - **drops**: one-way links off ground polygons' open edges (below).
- `bake.py <map>`: feeds each ADT (its terrain's triangles, 4 a quad to its middle height, holes out; its models'
  collision; liquids; water the game does not tire you in also as a walkable surface SWIM under its top) and caches
  the result in `target/nav/<build>/<map>-<settings>/` (a settings change never mixes bakes). About 20 minutes a
  continent at below-normal priority.
- `mesh.py`: joins the ADTs: within an ADT, open edges running the same two columns whose heights agree within a
  climb at both ends, each the other's only such (Recast welds two regions' corner only within 2 voxels, and on steep ground their contours give it
  heights further apart: Thousand Needles' ramps were cut, walks 35 and 38); seams between ADTs (the edges of both on the border line, over their overlap, where their
  heights agree within a climb at both ends of the overlap, the weld's rule), drops resolved to
  the polygon they land on, walk components (polygons joined by edges and seams), drops between components, and reach
  from the fixed places (the client's flight and transport nodes). `mesh.surfaces` is the Compendium's cells of it.
- `bound.py`: the walk's lower bound (below, "The bound"): an ADT's regions, the relaxed graph and its landmarks' labels.
- `pack.py <map>`: the data addons, one string an ADT (its header says the bytes): the edges whose neighbour (mesh.py's
  nei) is not the shared-vertex rule's (the weld's joins, and Recast's few others: `Walk.lua` applies the rule and then
  those rows, so its adjacency is mesh.py's by construction), each polygon's region, the seams from that side with
  their crossing points' labels, and the drops into other ADTs grouped with their landing polygons' labels.

### Settings

| setting | value | source |
|---|---|---|
| cell size | 0.52 yd (UNIT / 8) | approved |
| cell height | 0.25 yd: walkableClimb 6 voxels (1.5 yd), walkableHeight 8 (2.0 yd) | approved |
| maxSimplificationError | 1.3 voxels | approved |
| maxEdgeLen | 28 yd | approved |
| maxVertsPerPoly | 6 | approved |
| regions | watershed, minRegionArea 0, mergeRegionArea 400 | approved |
| ledge and low-hanging filters | off | approved |
| body | SLOPE 50, HEIGHT 1.9, STEP 1.6, SWIM 1.3, DROP 14.57 | the old maps' starting values, to be measured in play (DROP kept by the player as an unmeasured baseline until play measures it) |
| radius | 0.3056 yd (CreatureModelData CollisionWidth / 2); erosion 0 cells (radius less the rasterizer's half cell) | approved |
| Recast tile | one an ADT (1024 cells) | measured: fewest seams; vertices stay under 65,535 |
| border | ceil(DROP / tan(SLOPE) / cs) + WALK_OUT + ceil(maxErr) = 34 cells | derived: the longest fall a tile's edge starts |

### Constants proposed, for the player's approval

| constant | value | where | why |
|---|---|---|---|
| STEP_OVER | 2 cells | rcbake.cpp | steep strips stepped over: the old maps' 1.04 yd sample a step was checked across |
| drop takeoffs | an open edge cut into pieces of at most SPACING / 2 = 2.5 yd, each tried at the normal and ANGLES = 2 steps of ANGLE = 30 degrees either side | rcbake.cpp, bake.py SPACING 5 | a fall slides down steep ground, seldom along the normal (Thousand Needles' detours). Every direction, swept exactly, was measured (2026-12-10): Kalimdor 56.4 MB against 45.0, walks 35 and 38 about 1 s faster; the weld below was what they lacked |
| WALK_OUT | 8 cells | rcbake.cpp | a takeoff walks out over walkable spans first: an open edge can lie inside the ledge |
| CROSS | 8 yd | Walk.lua | crossing points on a portal (the prototype's STEP8: midpoints alone went round the wrong side) |
| OFF | 3 yd | Walk.lua | a place off the mesh joins its nearest polygon within this |
| MOVED, ROUNDS | 1e-4 yd, 4 | Walk.lua | the shore slide stops when nothing moves, or after 4 rounds |
| golden section | 40 steps | Walk.lua | the shore crossing's minimum, to 4e-9 of the portal |
| MARKS (K) | 16 landmarks | pack.py | measured on walk 15 (the Barrens, 1,671 s; 2026-12-10): K 4: 1,195,328 points expanded, 78.7 s CPU; K 8: 1,152,551, 77.9 s; K 16: 497,791, 38.4 s (today's grid 39.2 s). Bytes: Kalimdor 55.7 MB, the Eastern Kingdoms 44.7 MB with K 16, under today's 58.5 and 45.6 |
| STALE | 8 yd | Arrow.lua | off the corridor, the last point held while the player stays this near where it was taken |
| EDGE | 2 yd (4 and 8 off the mesh) | Arrow.lua | the bearing takes over this near the mapped edge (the old maps' 2, 4 and 8 samples) |

Derived, no choice in them: UNREACHED 65535 (a label past any map's yards: the largest is 20,170 on Kalimdor); LAND_REACH
(bake.py's MAX_ERR, the furthest a landing lies from its polygon); the labels' whole yards (rounded down arc by arc, so
a lower bound whatever the rounding); the fall's reach (DROP / tan(SLOPE)), the drop ray's start (ceil(maxErr) behind the edge),
the landing's polygon (nearest within maxErr cells, where contour simplification may move an edge), the seams' 32-cell
cuts, the bands' gap (DROP + HEIGHT).

**Drop links are not thinned.** A link is redundant exactly when another way from its takeoff to its landing takes no
longer; a walk or another link takes at least the straight line at run speed, which is what a drop takes, so only
collinear ones would go. Only the same link twice goes: one takeoff's directions landing in the same cell (rcbake),
and the same row in the pack. The proximity thinning before (a link dropped near a kept one, decided before landings
were resolved, so a link that then found no polygon could hide one that would have) is gone.

## The data (`addon/WowCompanion_Walk*`)

An ADT's string (pack.py's docstring says the bytes): vertices in Morton order (delta coded, byte planes), polygons each
begun at its least vertex and ordered by them, a component index a polygon, a region a polygon, the drops landing in
the ADT, then those landing in another (takeoff polygon, edge, piece, the landing cell's offset, the landing polygon),
the edges joined otherwise than the shared-vertex rule, the seams over its borders as this side sees them (border,
polygon, edge, the overlap's columns, the polygon across) with each crossing point's K labels, and the groups of its
drops into other ADTs (takeoff polygon and edge, the landing ADT and polygon, the arc's yards) with their landing
polygons' K labels. The map's part holds K (`marks`). Same addon names as the old maps; a part at most 1 MB
(pack.py's FILE: its load cannot be cut and is held under a frame's 8 ms slice, measured 2026-12-10); the number of
part folders is what `pack.py` prints.

## In game (`addon/WowCompanion_Travel/Walk.lua`)

- **Reading an ADT**: inflated, then read where its bytes lie as much as it can be (Detour's tiles are used in place,
  with no decoding: `dtNavMesh::addTile`); decoded in slices of DECODE items between askings of more(): vertices,
  polygons, each vertex's edges (the shared-vertex rule's lists), each polygon's run of drops, the seams and their
  labels, each region's exits. A polygon's neighbours and its drops' points are worked out when a search first expands
  it; the locate grid (32 x 32 buckets of polygons by box) when a place is first located on the ADT. The seams are
  packed on both sides, so the ADT beyond is read only when the search reaches it.
- **The search**: A* over crossing points (every CROSS yards of each portal and seam overlap), drops' landings, the
  start and goal; from a point, every point of each polygon it is in at the polygon's speed (run on ground, swim on
  water), and each drop's landing off it through its takeoff (a takeoff's one way on is its drop, so it is no point of
  its own); the points kept in rows of 1,024, the index in 1,021 shards (no table copied or marked whole in a frame);
  a load or an inflate begins a frame of its own. The estimate is the bound below; a point is pushed at the straight
  line's and its bound worked out at its first pop, pushed again when more (lazy A*: Tolpin et al. 2013). A goal no
  walk and drop from the start's components reaches has no way, before any search. `tools/test_walk.py` holds the
  search's seconds to Dijkstra's over the same graph.
- **The bound** (`tools/nav/bound.py`, consistent: the first pop of the goal is the fastest way): an ADT's polygons fall
  into regions, the strongly connected parts of its own edges and drops; inside one every way is at least its straight
  line. The relaxed graph's nodes are the seam crossing points, the landing polygons (their box widened by LAND_REACH,
  where every landing on them lies) and the drop groups (one edge's drops to one landing polygon of another region: the
  edge's box); its arcs go from each entry of a region (its seam points and landing polygons) to each exit (its seam
  points and drop groups), and from a group to its landing polygon, each the least distance between their boxes in
  whole yards rounded down. Every way on the mesh maps to one no longer there, whatever the speeds: a distance there,
  over the faster speed, is a lower bound on the walk's seconds. K landmarks (seam points of one strongly connected
  part, Goldberg & Harrelson's farthest selection) and every seam point's and drop group's distance to each are packed
  (uint16 yards; computed on the rounded-down arcs, so a label is a lower bound however the arcs were rounded). In game
  the goal's own distance to each landmark is the least over its region's labelled exits of the way there and the
  label (the compressed differential heuristic's bounds table, Goldenberg et al. 2011), the most of them when the goal
  stands on several polygons; an exit's estimate is the most
  of 0 and its label less the goal's, over the landmarks (ALT's backward bound); a group into another region of the
  same ADT is its arc and its landing box's estimate there (the regions of an ADT form no cycle); and a point's estimate
  is the most of its straight line to the goal and the least, over its region's exits by estimate, of the way to the
  exit and the exit's estimate (and, in a goal's region, the way to the goal point): the portal heuristic of Goldenberg
  et al. 2010 with landmarks in place of its stored portal distances. Each part is consistent (feasible potentials stay
  feasible taken as max or min, Goldberg & Harrelson's Lemma 2.1), so no point is opened twice.
- **Straightening**: stretches between fixed points (places, takeoffs, landings, shore portals), each pulled through its
  portals by the simple stupid funnel; each shore crossing slid to where the two speeds' seconds are least; again
  until nothing moves. The way's seconds are never more than the search's.
- **Point location**: `T.Locate`: the polygon kept from frame to frame while it holds the player, or moved across its
  portals; else the polygons holding the point, chosen by height range (its vertices', widened by a climb) when there
  is a height (the nearest height there among those whose range holds it; none holding it, the nearest polygon within
  OFF whose range does), "floors" when more than one and none.
- **The arrow**: `T.Steer`: the funnel from where the player stands through the rest of its stretch: the needle turns
  to its first corner; the yards past it are the path's own when the corner is the path's (a fastest way's suffix from
  one of its corners is the fastest from there), else worked out once and kept. Straight on to a takeoff, it aims over
  the edge at the landing when the line there leaves by that edge. Off the corridor, the itinerary is planned again.
- **The Compendium**: `T.GroundRead` derives the 128 x 128 cells of an ADT from its polygons (a cell holds a polygon
  where the polygon holds one of its 4 x 4 sample points), `T.Reach` seeds components from the player's points.

## Known limits

- In one Lua state, the collector pays for a long walk's dead heap in the walks after it: walk 15 (547 MB at its
  peak) then the others in test_walk 14's order gave walk 23 a 46-50 ms frame (lupa's Lua 5.1; with the collector
  stopped no frame passed 12.3 ms, 2026-12-10). Only a smaller search (fewer points alive) removes it.
- The bound sees only what crosses an ADT's border or falls between its regions: a detour inside one region (round a
  hill, a lake) is invisible to it, so walks like 3, 8 and 23 expand about as many points as the straight line did.

- Polygon heights are their vertices' only (the detail mesh was not worth its bytes): water polygons take their shore's
  heights, and floors closer than about 2 yd may be told apart only by the polygon the player was on.
- Walks 15 and 18 of the 41: a surface crossing the body's band within a sample's width, which the old maps stepped
  past and Recast's columns block; walk 9 is slower for the same reason. Only play says which is right: try
  (-5032.6, -2596.2) and (-7477, 1778).
- Doors and gaps from 0.52 to 1.04 yd open or shut by cell alignment.
- Contour simplification drops specks under about 1.5 yd across; the Compendium loses them.
- The body constants are starting values.

## Sources

- A. V. Goldberg and C. Harrelson, "Computing the shortest path: A* search meets graph theory", SODA 2005
  (https://www.microsoft.com/en-us/research/wp-content/uploads/2005/01/soda05.pdf): ALT's bounds, feasible
  potentials combined by max and min (Lemma 2.1), the farthest and planar landmark selections, an active subset of
  landmarks per query.
- N. Sturtevant, A. Felner, M. Barrer, J. Schaeffer, N. Burch, "Memory-based heuristics for explicit state spaces",
  IJCAI 2009 (https://ijcai.org/proceedings/2009/107): the differential heuristic on game maps.
- M. Goldenberg, A. Felner, N. Sturtevant, J. Schaeffer, "Portal-based true-distance heuristics for path finding",
  SoCS 2010 (https://www.cs.du.edu/~sturtevant/papers/portals.pdf): a region's local estimate to its portals plus the
  portals' stored distances, admissible by the least over portals.
- M. Goldenberg, N. Sturtevant, A. Felner, J. Schaeffer, "The compressed differential heuristic", SoCS 2011
  (https://cdn.aaai.org/ojs/18213/18213-77-21729-1-2-20210717.pdf): labels kept on part of the states, the goal's
  missing distances bounded from the labelled states near it (its bounds table).
- M. Tolpin, T. Beja, S. E. Shimony, A. Felner, E. Karpas, "Toward rational deployment of multiple heuristics in A*",
  IJCAI 2013: lazy A*, a costlier estimate worked out only when a node is popped.
- Recast & Detour (https://github.com/recastnavigation/recastnavigation): `dtNavMesh::addTile` uses a tile's buffer in
  place, no decoding; polygons' `neis` hold each edge's neighbour or a border's side (`DT_EXT_LINK`), and the links
  across tiles are made when the second tile is added (`connectExtLinks`, `findConnectingPolys` within walkableClimb);
  off-mesh connections are one way unless `DT_OFFMESH_CON_BIDIR`. `dtNavMeshQuery::findPath` reopens closed nodes and
  scales its estimate by `H_SCALE` 0.999; its area costs must be at least 1 (an estimate at the cheapest speed).
- J. S. B. Mitchell and C. H. Papadimitriou, "The weighted region problem", J. ACM 38(1), 1991: the fastest way bends
  at a region's border by Snell's law (the shore crossing's slide); L. Aleksandrov, A. Maheshwari, J.-R. Sack,
  "Determining approximate shortest paths on weighted polyhedral surfaces", J. ACM 52(1), 2005: Steiner points on
  edges (our crossing points) and their error.
- R. Ierusalimschy, "Lua Performance Tips", Lua Programming Gems 2008 (https://www.lua.org/gems/sample.pdf): a table
  grown is rehashed, garbage made in loops costs the collector; strings are kept once and read in place.
