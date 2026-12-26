# Walking on a Recast navmesh

Our walking maps are a navigation mesh: convex polygons where a player stands, baked offline with Recast from the game
client's own terrain, buildings and models, searched and followed in game by Travel's `Walk.lua` and the arrow. Built
2026-12-10 from the prototype the player approved (its measurements: the prototype's `RESULT.md`, 2026-12-09); it
replaced the sampled cell maps (`surfaces.py`, `reach.py`, the grid search, its straightening and sight lines).

## The bake (`crates/wc-nav`)

- `crates/wc-nav/recast/`: upstream recastnavigation's Recast library at commit 9f4ce644 (2026-02-27), under its zlib
  licence (`crates/wc-nav/recast/License.txt`). Vendored, not fetched: the bake needs no network and the exact source is in our
  history; only `Recast/` is kept (Detour's search and corridor are ours in Lua, `Walk.lua`). Altered in how holes are told from
  outlines and merged, and in how an outline is cut into triangles (each altered file says it at its top).
- `crates/wc-nav/cpp/rcbake_lib.cpp`, compiled into `wc-nav` in-process via `build.rs` (`cc` crate): one ADT a Recast tile (1024 cells
  of 0.52 yd), with a border holding the longest fall one of its edges starts. Around Recast's calls, ours:
  - **sunk**: a span deeper in the lowest liquid over it than SWIM (water), or under magma or slime at all, is no ground;
  - **body**: a cell is ground where no face steeper than SLOPE rises from the ground under the body's circle at the
    cell's middle, nor lies alone under that middle. Recast's rasterizer calls a cell ground that ground so much as
    touches, so ground meeting at a point between two cliffs was a way up them (Silverpine). A face falling away from
    the ground, or under it as the steps under Stormwind's ramps, bars nothing;
  - **step-over**: a steep strip is walkable where its face, followed along its own fall line, joins walkable spans
    within a climb of each other (along the grid's axes the side of a tall face passed for a step);
  - **portals**: the border two regions share is one straight edge between the corners each finds for itself; where only
    one of them has a corner, the other gets it, or the floor between is in no polygon;
  - **outlines**: Recast's simplified lines, up to 1.3 cells off, could cross each other or turn over. On the Eastern
    Kingdoms 119 outlines were not filled: 19 of them lost 586 square yards of floor, 9 folded over themselves, 91 were
    holes a few cells large taken for the outline, whose region's other holes were then floored over. Edges at fault get
    their raw corners back until none is, and a bake whose polygons do not cover its outlines exactly fails. Where an
    outline runs in along a ledge inside its region and straight back, that crack stays in the polygons: it is the
    ledge. An outline that simplifies to a line (a strip about a cell wide, or a speck) is still none;
  - **seams**: each contour edge on the tile's border gets back its raw vertices every 32 cells (the largest power of
    two under maxEdgeLen), so both sides of a border cut it at the same columns, with their own heights;
  - **bands**: a heightfield per band of walkable heights more than a fall and a body apart (a span holds 2,048 yd;
    Teldrassil's ADT reaches from the sea floor to the tree's top);
  - **drops**: one-way links off ground polygons' open edges (below);
  - **detail**: each polygon's detail mesh (`rcBuildPolyMeshDetail`), its height at every point (below, Settings).
- `wc-nav bake <map>` (`crates/wc-nav/src/bake.rs`): feeds each ADT (its terrain's triangles, 4 a quad to its middle height, holes out; its models'
  collision; liquids; water the game does not tire you in also as a walkable surface SWIM under its top) and caches
  the result in `target/nav/<build>/<map>-<settings>/` (a settings change never mixes bakes), using all cores allowed
  by the Job Object at below-normal priority.
- `wc-nav join <map>` (`crates/wc-nav/src/mesh.rs`): joins the ADTs: within an ADT, open edges running the same two columns whose heights agree within a
  climb at both ends, each the other's only such (Recast welds two regions' corner only within 2 voxels, and on steep ground their contours give it
  heights further apart: Thousand Needles' ramps were cut, walks 35 and 38); seams between ADTs (the edges of both on the border line, over their overlap, where their
  heights agree within a climb at both ends of the overlap, the weld's rule), drops resolved to
  the polygon they land on, walk components (polygons joined by edges and seams), storeys (`mesh::storeys`: Recast's
  layer partition, `rcBuildHeightfieldLayers`' flood, over polygons: a storey floods the joins to every polygon whose
  Recast region holds spans in no column a region already in it holds, the relation the bake emits; the bake splits a
  watershed region that holds two spans of one column by the same flood; T.Approach's decks are storeys), drops between
  components, and reach
  from the fixed places (the client's flight and transport nodes). A polygon's detail mesh (`Adt::tri`, Walk.lua's
  `heightAt`) is every height: drop landings, fixed places' contacts, T.Locate's floors, decks, and the Compendium's
  cells (`mesh::surfaces`). (Detail kept only where footprints overlap, with a vertex fan elsewhere, lost Kalimdor
  80,550 of 5.5 M drops, 2026-12-16: a lone polygon's height decides where a fall lands.)
- `crates/wc-nav/src/bound.rs`: the walk's lower bound (below, "The bound"): an ADT's regions, the relaxed graph and its landmarks' labels.
- `wc-nav pack <map>` (`crates/wc-nav/src/pack.rs`): the data addons, one string an ADT (its header says the bytes): the edges whose neighbour (`mesh.rs`'s
  `nei`) is not the shared-vertex rule's (the weld's joins, and Recast's few others: `Walk.lua` applies the rule and then
  those rows, so its adjacency is `mesh.rs`'s by construction), each polygon's region, the seams from that side with
  their crossing points' backward and forward labels, the drops into other ADTs grouped with their landing polygons'
  backward and forward labels, and each ADT's incoming cross-ADT landing polygons with their forward labels.

### Settings

| setting | value | source |
|---|---|---|
| cell size | 0.52 yd (UNIT / 8) | approved |
| cell height | 0.25 yd: walkableClimb 6 voxels (1.5 yd), walkableHeight 8 (2.0 yd) | approved |
| maxSimplificationError | 1.3 voxels | approved |
| maxEdgeLen | 28 yd | approved |
| maxVertsPerPoly | 6 | approved |
| regions | watershed, minRegionArea 0, mergeRegionArea 400 | approved |
| detail sample distance | 1 cell (0.52 yd) | the heightfield's own spacing: every column is sampled (RecastDemo's default is 6 cells; on Orgrimmar's ADT its height was a median 0.54 yd from the measured heights against 0.16 at one cell) |
| detail sample error | 1 voxel (0.25 yd) | the heightfield's own quantum, and RecastDemo's default |
| ledge and low-hanging filters | off | approved |
| body | SLOPE 50, HEIGHT 1.9, STEP 1.6, SWIM 1.3, DROP 14.57 | the old maps' starting values, to be measured in play (DROP kept by the player as an unmeasured baseline until play measures it) |
| radius | 0.3056 yd (CreatureModelData CollisionWidth / 2); erosion 0 cells (radius less the rasterizer's half cell) | approved |
| Recast tile | one an ADT (1024 cells) | measured: fewest seams; vertices stay under 65,535 |
| border | ceil(DROP / tan(SLOPE) / cs) + WALK_OUT + ceil(maxErr) = 34 cells | derived: the longest fall a tile's edge starts |

### Constants proposed, for the player's approval

| constant | value | where | why |
|---|---|---|---|
| drop takeoffs | an open edge cut into pieces of at most SPACING / 2 = 2.5 yd, each tried at the normal and ANGLES = 2 steps of ANGLE = 30 degrees either side | `rcbake_lib.cpp`, `bake.rs` SPACING 5 | a fall slides down steep ground, seldom along the normal (Thousand Needles' detours). Every direction, swept exactly, was measured (2026-12-10): Kalimdor 56.4 MB against 45.0, walks 35 and 38 about 1 s faster; the weld below was what they lacked |
| WALK_OUT | 8 cells | `rcbake_lib.cpp` | a takeoff walks out over walkable spans first: an open edge can lie inside the ledge |
| CROSS | 8 yd | Walk.lua | crossing points on a portal (the prototype's STEP8: midpoints alone went round the wrong side) |
| MOVED, ROUNDS | 1e-4 yd, 4 | Walk.lua | the shore slide stops when nothing moves, or after 4 rounds |
| golden section | 40 steps | Walk.lua | the shore crossing's minimum, to 4e-9 of the portal |
| MARKS (K) | 8 two-direction landmarks (16 `uint16`/node: 8 backward + 8 forward) | pack.py, bound.py | measured on the 41 walks (2026-12-10): Goldberg & Harrelson's `avoid` (SODA 2005 §4.3) 8x2 matches 16x1's byte budget while cutting walk 15 from 497,791 expanded to 282,501 (`10.4 s` CPU vs `17.9 s` with 16x1 on the fast loop, `38.4 s` in round 5) and total 41-walk CPU to `31.5 s` fresh / `30.3 s` one-state (vs `77.9 s` round 5, `63.1 s` today's grid). Bytes: Kalimdor `53.3 MB` (58 addons), Eastern Kingdoms `43.0 MB` (47 addons), under today's `58.5` and `45.6 MB` |
| REACH, RISE | RADIUS + CS / 2 + MAX_ERR x CS = 1.24 yd across; REACH x tan(SLOPE) + 2 x CH = 1.98 yd up and down | Walk.lua T.Locate, `mesh::REACH` | the bake's own bound: the body's centre may stand at the foot of a steep face, a cell is walkable where its middle is the body's radius from one, and the simplified contour lies within MAX_ERR cells of the cells' outline; up and down, walkable ground rises at most at SLOPE over it, and a polygon's height is its spans' tops (rounded up a voxel) within the detail mesh's error (a voxel). A body within it stands on the mesh at its point nearest; further out it is off the mesh, at the map's walkable point nearest it at any distance (Walk.lua's nearestAny: the locate buckets in rings until a ring lies further than the nearest found), nowhere only on a map with no polygon. Either way a walk from the body runs the straight line to that point first, its yards priced as the goal's are. The edge rule itself is exact (Shewchuk's orient2d): a path corner keeps its vertex's cells, a ray to it ends in the first polygon that has the vertex, and a line through a vertex leaves by either edge at it (2026-12-16, replacing a 1e-6-cell allowance) |
| EDGE | 2 yd (4 and 8 off the mesh) | Arrow.lua | the bearing takes over this near the mapped edge (the old maps' 2, 4 and 8 samples) |

Detour's own, taken with its corridor (Walk.lua's `T.Steer`), no choice of ours in them: `RANGE` = 30 x the body's
radius 0.3056 yd = 9.17 yd (`pathOptimizationRange`, as RecastDemo's `Tool_Crowd.cpp` sets it and `DetourCrowd.h`
advises, "radius * 30"); `moveAlongSurface`'s 64-node pool and `MAX_STACK` 48; `optimizePathTopology`'s `MAX_ITER` 32 and
the rays' `MAX_RES` 32; `findCorners`' `MIN_TARGET_DIST` 0.01; the search's `H_SCALE` 0.999. Ours: `optimizePathTopology`
runs whenever a move takes the player onto a polygon off the corridor, not on the crowd's 0.5 s timer (Detour: "Simply
adjust the frequency of the call to match the needs to the agent"; a player is never steered by the corridor, and on the
timer the needle pointed back through the portal just crossed for up to half a second at each cut corner).

Derived, no choice in them: UNREACHED 65535 (a label past any map's yards: the largest is 20,170 on Kalimdor); LAND_REACH
(bake.py's MAX_ERR, the furthest a landing lies from its polygon); the labels' whole yards (rounded down arc by arc, so
a lower bound whatever the rounding); the fall's reach (DROP / tan(SLOPE)), the drop ray's start (ceil(maxErr) behind the edge),
the landing's polygon (nearest within maxErr cells, where contour simplification may move an edge), the seams' 32-cell
cuts, the step-over's cells (a climb at SLOPE and the body's radius either side), the bands' gap (DROP + HEIGHT).

**Drop links are not thinned.** A link is redundant exactly when another way from its takeoff to its landing takes no
longer; a walk or another link takes at least the straight line at run speed, which is what a drop takes, so only
collinear ones would go. Only the same link twice goes: one takeoff's directions landing in the same cell (rcbake),
and the same row in the pack. The proximity thinning before (a link dropped near a kept one, decided before landings
were resolved, so a link that then found no polygon could hide one that would have) is gone.

## The data (`addon/WowCompanion_Walk*`)

An ADT's string (`pack.rs`'s `tile_bytes` says the bytes): vertices in Morton order (delta coded, byte planes), polygons each
begun at its least vertex and ordered by them, an index a polygon into the ADT's (component, storey) pairs, a region a polygon, the drops landing in
the ADT, then those landing in another (takeoff polygon, edge, piece, the landing cell's offset, the landing polygon),
the edges joined otherwise than the shared-vertex rule, the seams over its borders as this side sees them (border,
polygon, edge, the overlap's columns, the polygon across) with each crossing point's `2K` labels (`K` backward
`d(u, L)`, `K` forward `d(L, u)`), the groups of its drops into other ADTs (takeoff polygon and edge, the landing ADT
and polygon, the arc's yards) with their landing polygons' `2K` labels, and the ADT's distinct incoming cross-ADT
landing polygons (`inlands`) with their `K` forward labels `d(L, q)`. The map's part holds `K` (`marks`). Each ADT's
detail meshes are bytes of their own (`pack.rs`'s `detail_bytes`: a polygon's vertex and triangle counts, a byte each
as Recast's own limits are, then the meshes), in pieces the map's `details` directory places in parts. Same addon names as the
old maps; a part at most 384 KiB (`pack.rs`'s FILE: its load cannot be cut, so it begins only in a slice of
Background's (`WC.Slice`) Travel has not yet worked in, Walk.lua's `fresh`; the longest, 2.7 ms on this PC (mlua, 2026-12-16), is inside `WC.SLICE`, 3 ms). The map's `parts` directory is a uint16 an ADT key (its tile's part, 0 for none) and `details`
each ADT's uint16 key, uint16 piece count and a uint16 part a piece; piece i of ADT key is `detail[i * 4096 + key]`
(`pack.rs`'s `piece_id`). The drops between components lie in the last parts, piece i in the part `dropsIn[i]` names:
the map's own file is loaded in one go too, and they outgrow it.
`wc-nav pack <map>` prints the addons, `--measure` the parts and bytes without writing;
`wc-nav held <map>` what a pack's addons hold, `wc-nav floors <map> x y` the polygons over a point, `wc-nav cost` what
walks load and how long their steps run; `wc-dev addon-scan` times the file side of the client's start over an AddOns
folder (its folders listed, each .toc read and parsed), and over a tree made from it to any number of folders. Packed 2026-12-26: Eastern Kingdoms 800 addons (275.3 MB), Kalimdor 1,169
(402.3 MB), Zephras Isle 35 (11.8 MB), against the Python era's 171, 208 and 8.

## In game (`addon/WowCompanion_Travel/Walk.lua`)

- **Reading an ADT**: inflated, then read where its bytes lie as much as it can be (Detour's tiles are used in place,
  with no decoding: `dtNavMesh::addTile`); decoded in slices of DECODE items between askings of more(): vertices,
  polygons (with `pv` zero-padded to `NVP` so triangles stay 100% dense in Lua 5.1's array part), each vertex's edges
  built forward into dense 1-based `out`/`nxt` arrays (the shared-vertex rule's lists), each polygon's run of drops,
  the seams, drop groups, incoming cross-ADT landing polygons, landmark-major dense label arrays (`slab`, `sflab`,
  `glab`, `gflab`, `ilab`), and each region's exits. Hash-inserting decode stages (`joins`, `drops`, `seams`, `groups`,
  `exits`) cap new keys per slice so Lua 5.1's incremental collector never pauses a frame. A polygon's neighbours and
  its drops' points are worked out when a search first expands it. Walks and `T.Approach` locate start and goal by a
  direct zero-allocation polygon scan (no locate grid built during search); `T.Locate` (called at 60 fps by the arrow)
  builds a small dense 16 x 16 bucket index (`A.loc`) lazily on the ADT under the player only when its previous-polygon
  cache misses, keeping steady-state per-frame locate O(1). The seams are packed on both sides, so the ADT beyond is
  read only when the search reaches it.
- **The search**: A* over crossing points (every CROSS yards of each portal and seam overlap), drops' landings, the
  start and goal; from a point, every point of each polygon it is in at the polygon's speed (run on ground, swim on
  water), and each drop's landing off it through its takeoff (a takeoff's one way on is its drop, so it is no point of
  its own). Points are stored in chunked-4096 1-based structure-of-arrays tables (`PX..HPOS`), indexed by 1,021 hash
  shards for seams/landings and by a per-edge contiguous cache (`W.ebase`/`W.em`) for internal portals; the open list
  is a flat 1-based 4-ary indexed min-heap (`makeHeap`) with in-place decrease-key via `HPOS` (eliminating duplicate
  stale pops); closed nodes (`PSHUT`) are skipped before computing `sqrt`. A load or an inflate begins a frame of its
  own. Three exact search-space and evaluation reductions hold without changing any path cost:
  - **Skip incoming polygon** (on `PORTAL` expansions, skipping `a1/p1` or `a2/p2` when equal to `via`): a crossing
    point `x` reached across polygon `q = via` from parent `u` in `q` needs never re-expand `q`. Because `q` is convex
    with uniform speed, for any point `y` of `q`, `|uy| <= |ux| + |xy|` by the triangle inequality (and for any drop off
    `q` via takeoff `t` to landing `l`, `|ut| + |tl| <= |ux| + |xt| + |tl|`), so `u` already relaxed `y` with cost no
    greater than `g(x) + cost(x, y)`.
  - **Same-edge skip** (on internal portals, skipping `edge == self_edge` when `A.pw[p] == A.pw[q]`): if `x` was
    reached across a non-shore portal edge `e` and expands into the adjacent polygon `p` of the same speed, relaxing
    another crossing `y` on the same edge `e` costs `|xy|` on `p`; the parent `u` on the incoming same-speed convex
    polygon `q` already relaxed `y` directly with `|uy| <= |ux| + |xy|`. Shore portals (`A.pw[p] ~= A.pw[q]`) are never
    skipped because travelling along the faster side to another crossing on `e` can beat crossing through the slower
    side.
  - **Eager bound on loaded ADTs, lazy on unread ADTs**: internal portals, seams, starts, and drop landings in
    already-loaded ADTs compute their full bound eagerly when first relaxed (avoiding lazy re-insert pops); cross-ADT
    drop landings into unread ADTs stay lazy (Tolpin et al. 2013), pushed at straight-line distance and refined on
    first pop so relaxation never loads an ADT.
  - **Bucketed exit filter** (`BSUB = 16` in `hBox`): an ADT is partitioned into 16 x 16 cells $B$. For each exit $e$
    of region $r$, its worst-case value over $B$ is $u(e) = v(e) + \max_{x \in B} \text{dist}(x, e)$ (achieved at one
    of $B$'s four corners by convexity of Euclidean distance to a convex box). With $U = \min_e u(e)$, every $x \in B$
    satisfies $\min_e(\text{dist}(x, e) + v(e)) \le U$, so any exit with $v(e) + \text{boxdist}(B, e) > U$ can never
    attain the minimum for any $x \in B$ and is omitted from $B$'s cached exit list without changing `hBox(x)`.
  - **Paced in-place heapsort** in `valued()` over dense `vals[1..ne]`: avoids Lua 5.1 `table.sort` C-boundary GC
    bursts and guarantees worst-case $O(n \log n)$ paced sorting with zero allocations.
  A goal no walk and drop from the start's components reaches has no way, before any search. `crates/wc-nav/tests/nav/walk.rs` holds
  the search's seconds to Dijkstra's over the same graph.
- **The bound** (`crates/wc-nav/src/bound.rs`, consistent: the first pop of the goal is the fastest way): an ADT's polygons fall
  into regions, the strongly connected parts of its own edges and drops; inside one every way is at least its straight
  line. The relaxed graph $G'$'s nodes are the seam crossing points, the landing polygons (their box widened by
  `LAND_REACH`, where every landing on them lies) and the drop groups (one edge's drops to one landing polygon of
  another region: the edge's box); its arcs go from each entry of a region (its seam points and landing polygons) to
  each exit (its seam points and drop groups), and from a group to its landing polygon, each the least distance between
  their boxes in whole yards rounded down. Every way on the mesh maps to one no longer in $G'$, whatever the speeds: a
  distance in $G'$, over the faster speed, is a lower bound on the walk's seconds. `K = 8` landmarks (seam points of
  one strongly connected part, selected by Goldberg & Harrelson's `avoid`, SODA 2005 §4.3) store both backward
  distances $d_{G'}(u, L)$ (for seam points and drop groups) and forward distances $d_{G'}(L, u)$ (for seam points and
  landing polygons) in `uint16` yards. In game, for each goal point $g_p$ in region $r_g$:
  - **Backward bound (`toMarks`, `W.cp`)**: an upper bound on $d_{G'}(g_p, L_i)$ is the least over $r_g$'s exits of the
    box distance to the exit plus its backward label (recursing across intra-ADT inter-region drops on the acyclic
    region DAG: Goldenberg et al. 2011's bounds table); for multiple goal polygons $W.\text{cp}[i] = \max_{g_p}
    \text{toMarks}(g_p)[i]$ (omitted if any goal cannot reach $L_i$). Any node $u$ with $d_{G'}(u, L_i) =
    \text{UNREACHED}$ cannot reach any goal (since every goal reaches $L_i$) and returns $\infty$; otherwise it
    contributes $d_{G'}(u, L_i) - W.\text{cp}[i] \le d(u, g_p)$.
  - **Forward bound (`fromMarks`, `W.cf`)**: a lower bound on $d(L_i, g_p)$ is the least over all entries of $r_g$ —
    its seam points (`A.sflab`), incoming cross-ADT landing polygons (`A.ip`/`A.ilab`), and incoming intra-ADT
    inter-region drops (recursing up the acyclic region DAG via `A.exits` kind 3) — of the entry's forward distance
    plus the exact box distance into $g_p$; for multiple goal polygons $W.\text{cf}[i] = \min_{g_p}
    \text{fromMarks}(g_p)[i]$ (omitted if no goal is reachable from $L_i$). For any node $u$, if $d_{G'}(L_i, u) \ne
    \text{UNREACHED}$ it contributes $W.\text{cf}[i] - d_{G'}(L_i, u) \le d(u, g_p)$; if $d_{G'}(L_i, u) =
    \text{UNREACHED}$, the forward term contributes `0` (never $\infty$, because a node unreachable from $L_i$, such as
    a high ledge, can still drop down to the goal).
  Every real path from $u$ to $g_p$ enters the goal ADT at a seam point or cross-ADT landing $e$ and follows zero or
  more intra-ADT inter-region drops to $r_g$, so $d_{G'}(L_i, e) \le d_{G'}(L_i, u) + \text{dist}_{\text{real}}(u, e)$
  and $W.\text{cf}[i] \le d_{G'}(L_i, e) + \text{dist}_{\text{real}}(e, g_p)$, proving $W.\text{cf}[i] - d_{G'}(L_i, u)
  \le \text{dist}_{\text{real}}(u, g_p)$ and consistency across every arc. An exit's estimate `piLab` is the max of 0
  and all active backward and forward landmark bounds; a group into another region of the same ADT is its arc plus its
  landing box's estimate there; and a point's estimate is the max of its straight line to the goal and the least, over
  its region's exits by estimate, of the way to the exit plus the exit's estimate (and, in a goal's region, the way to
  the goal point): the portal heuristic of Goldenberg et al. 2010. Each part is consistent (feasible potentials stay
  feasible taken as max or min, Goldberg & Harrelson's Lemma 2.1), so no point is opened twice (verified with 0
  consistency or monotonicity violations across the 11 hardest Kalimdor walks).
- **Straightening**: stretches between fixed points (places, takeoffs, landings, shore portals), each pulled through its
  portals by the simple stupid funnel; each shore crossing slid to where the two speeds' seconds are least; again
  until nothing moves. The way's seconds are never more than the search's.
- **Point location**: `T.Locate`: the polygon kept from frame to frame while it holds the player, or moved along the
  surface from where it last located them (Detour's `moveAlongSurface`: across the portals within the circle on the move
  to the first polygon holding the point; the corridor moves the same way, so the two never disagree: taking any
  neighbour holding the point, polygons over each other at a vertex three share put the player on one the move never
  crossed into, and the corridor planned again, Silithus, 2026-12-10). With a height, one rule, Detour's
  `dtNavMeshQuery::findNearestPoly`: of the polygons within REACH (and RISE of the height), the nearest; one the point is over at the height
  between (its height there, `heightAt`) less a climb, at least 0, any other at the distance to its nearest point.
  Polygons meeting at the point (joined across an edge it lies on) are one floor; two floors as near are "floors".
  With no height and nothing kept, the floor holding the point, "floors" when there are more. Left by an edge no
  portal crosses, with no height given, the height is the kept polygon's where the player left it (a body changes
  floors only by a portal or a fall), and the rule takes the floor nearest it: past a deck's edge, the ground under it.
  (Taking the only polygon holding the point put the player on the ground under Orgrimmar's gate deck whenever they
  brushed its parapet, kept them there, as it holds the whole courtyard, and the arrow led them along the ground into the
  parapet, 2026-12-10.)
- **The arrow**: `T.Steer` follows the walk's corridor as Detour's `dtPathCorridor` is (ported, not vendored): the
  corridor is the polygons from the player's to the goal's, its start moved along with the player every frame
  (`movePosition`: `moveAlongSurface` through portals near the move, to the polygon `T.Locate` stands them on, merged by
  `dtMergeCorridorStartMoved`), so cutting a corner or drifting off the plan's own polygons keeps it attached with no
  plan; kept straight by `optimizePathVisibility` (a ray toward the second corner, `pathOptimizationRange` long, merged
  by `dtMergeCorridorStartShortcut`) every frame and `optimizePathTopology` (a 32-expansion search toward the goal, the
  front cut to the furthest corridor polygon it touched) whenever a move takes the player onto a polygon off the corridor; over a
  drop by its landing (`moveOverOffmeshConnection`). The needle turns to the first corner of the funnel from the player
  through the corridor (`findCorners`); the map's line runs from the player through those corners and on along the
  path. The itinerary is planned again only when the corridor cannot be followed to the player (Detour's guidance:
  "compare the desired and resulting polygon references. If the two do not match, then path replanning may be
  needed"): another floor, a fall off the way, a teleport.
- **The Compendium**: `T.GroundRead` derives the 128 x 128 cells of an ADT from its polygons (a cell holds a polygon
  where the polygon holds one of its 4 x 4 sample points), `T.Reach` seeds components from the player's points.

## Known limits

- The bound sees only what crosses an ADT's border or falls between its regions: a detour inside one region (round a
  hill, a lake) is invisible to it, so walks like 3, 8 and 23 expand about as many points as the straight line did.

- A polygon's height is its detail mesh's: Recast's voxel model of the surface (each column's top, rounded up to a
  voxel), not the collision surface itself. Against 449 measured heights on Orgrimmar, Cenarion Hold and Thunder Bluff
  it was a median 0.16 yd off (the vertices' fan: 0.74), at most about 2.4 yd where a voxel column takes a counter's
  or step's top. The collision surface was tried and is not used: which surface belongs to which polygon is not
  defined beyond the voxels (polygons too thin to hold a cell's middle, and polygon points over two of a region's
  surfaces 2 yd apart, 2026-12-16). A water polygon's height is its swim surface's (SWIM under the water's).
- A floor the bake never voxelised (Cenarion Hold's middle deck) is not on the maps.
- The detail mesh takes 30 to 50 s an ADT to bake (Eastern Kingdoms 1,470 s, Kalimdor 2,062 s in Rust, 2026-12-16).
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
  `dtPathCorridor` (DetourCrowd/Source/DetourPathCorridor.cpp, commit 9f4ce644): `movePosition`, `findCorners`,
  `optimizePathVisibility`, `optimizePathTopology`, `moveOverOffmeshConnection` and the `dtMergeCorridorStart*` merges;
  `dtNavMeshQuery::moveAlongSurface`, `raycast`'s path, `initSlicedFindPath`, `updateSlicedFindPath` and
  `finalizeSlicedFindPathPartial` (DetourNavMeshQuery.cpp); `dtCrowd::update`'s order and `updateTopologyOptimization`
  (DetourCrowd.cpp).
- J. S. B. Mitchell and C. H. Papadimitriou, "The weighted region problem", J. ACM 38(1), 1991: the fastest way bends
  at a region's border by Snell's law (the shore crossing's slide); L. Aleksandrov, A. Maheshwari, J.-R. Sack,
  "Determining approximate shortest paths on weighted polyhedral surfaces", J. ACM 52(1), 2005: Steiner points on
  edges (our crossing points) and their error.
- R. Ierusalimschy, "Lua Performance Tips", Lua Programming Gems 2008 (https://www.lua.org/gems/sample.pdf): a table
  grown is rehashed, garbage made in loops costs the collector; strings are kept once and read in place.
