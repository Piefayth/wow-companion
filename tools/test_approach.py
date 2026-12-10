"""The closest reachable approach (Travel's T.Approach through Plan.lua) on a baked cliff, with its flight and ride graph
and the arrow; where the player stands (T.Locate) on a deck over the ground; and the planner on the shipped maps.

    python tools/guard.py tools/test_approach.py        (test_walk's needs: numpy, scipy, lupa, MSVC)

  1. a cliff (the high ground x > 200, 12 yd over the low): down it one walk (its drop); up it, a walk to the mapped
     edge (the nearest point of the mesh a walk from the start reaches, worked out here over every polygon) and a
     bearing on; no map, no way; a known flight or a measured ride up it; a ride's stop on another map; the walks'
     cache keyed by their ends; an unknown timetable or an ineligible service. The arrow: the needle at the edge, its
     words, then the bearing at the edge, for 100 frames of walking past it planning nothing
  2. footing on a deck over the ground: off the mesh, "no mapped footing here"; an ADT not read yet is read in the
     background (never by a frame), not in a fight; two floors and no height, Harvest asked once and nothing planned
     before its height, which chooses the floor the walk starts on; a 3 yd hitch on the deck keeps the deck
  3. the shipped maps: the Durotar approaches and a mounted Orgrimmar trip, and errand 808's crossing, as walks,
     flights and rides of the kinds expected, each ending at its place; from the floor of Orgrimmar's auction house
     (three floors over each other there, no height), a plan from the polygon the arrow stands the player on steers
     from it (from the point alone the way began on another floor: "Finding direction..." for good, 2026-12-10)
"""
import math
import os
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_walk as w  # noqa: E402  (imports guard)
import luagame  # noqa: E402

tw = w.tw
problems = w.problems
check = w.check


def cliff():
    tris = tw.ground(0.0, x1=204) + tw.ground(12.0, x0=204) + tw.wall(204, -20, 556, 0, 12)
    M = tw.one(tris)
    # the mapped edge: the nearest point to the high place of a polygon whose component a walk from the low one reaches
    import mesh
    low_comp = {int(M.comp[g]) for g in mesh.locate(M, 100, 100)}
    reach = set(low_comp)
    for a, b in M.comp_drops.tolist():
        if a in reach:
            reach.add(b)
    A = M.adts[31, 31]
    best = None
    for p in range(A.m):
        if int(M.comp[p]) in reach:
            x, z, d = None, None, None
            V = A.verts[A.poly[p, :A.count[p]]].astype(float)
            px, pz = (100 - A.y0) / mesh.CS, (300 - A.x0) / mesh.CS
            for j in range(len(V)):
                a, b = V[j], V[(j + 1) % len(V)]
                ex, ez = b[0] - a[0], b[2] - a[2]
                L = ex * ex + ez * ez
                t = 0 if L == 0 else max(0, min(1, ((px - a[0]) * ex + (pz - a[2]) * ez) / L))
                dd = math.hypot(a[0] + t * ex - px, a[2] + t * ez - pz)
                if d is None or dd < d:
                    d, x, z = dd, a[0] + t * ex, a[2] + t * ez
            if best is None or d < best[0]:
                best = (d, A.x0 + z * mesh.CS, A.y0 + x * mesh.CS)
    L = w.game(M)
    g = L.globals()
    g.EDGE_X, g.EDGE_Y = best[1], best[2]
    L.execute("""
local T = WC.Travel
local function place(x, y) return { c = 1, x = x, y = y } end
local low, high = place(100, 100), place(300, 100)
local memo, know = {}, false
function route(a, b)
    local j = T.Plan(a, b, 42, function() return know end, { run = 7, swim = 4.72 }, memo, "test")
    local k = 0
    repeat local done = j.Step(function() k = k + 1 return k % 9 ~= 0 end) until done
    return j.legs
end
local function walk(l) return #l == 1 and l[1].kind == "walk" end
assert(walk(route(high, low)), "directed drop")
local up = route(low, high)
assert(#up == 2 and up[2].kind == "bearing" and not up[2].at and up[1].to.x < 204, "disconnected goal")
assert(math.abs(up[1].to.x - EDGE_X) < 1e-6 and math.abs(up[1].to.y - EDGE_Y) < 1e-6, "the mapped edge not the nearest reachable point")
assert(not route(low, { c = 99, x = 100, y = 100 }))
local function p(x) return { x = x, y = 100, z = x < 204 and 0 or 12, c = 1, wait = 2 } end
T.Data.nodes = { [11] = p(105), [12] = p(290) }
T.FlightsFrom = function(n) return n == 11 and { [12] = { seconds = 5, hops = { 12 } } } or {} end
know = true
local fly = route(low, high)
assert(#fly == 3 and fly[2].kind == "flight" and fly[3].to.x == high.x)
know = false
local tr = { stops = { p(110), p(290) } }
T.Data.transports = { [12] = tr }
assert(route(low, high)[2].kind == "bearing", "unmeasured ride")
tr.docks, tr.side = tr.stops, "test"
tr.times = { period = 60, phase = 0, leave = { 20, 40 } }
local ride = route(low, high)
assert(#ride == 3 and ride[2].kind == "ride" and ride[3].to.x == high.x)
-- identical component numbers on another map must not make a route by themselves
T.Maps[0] = T.Maps[1]
local far = { c = 0, x = 300, y = 100 }
assert(not route(low, far), "mapped but unreachable continent")
tr.stops[2].c = 0
local across = route(low, far)
assert(#across == 3 and across[2].kind == "ride" and across[3].to.c == 0)
local far2 = { c = 0, x = 310, y = 105 }
local again = route(low, far2)
local path = again[#again].path
assert(path[#path].x == far2.x and path[#path].y == far2.y, "walk cache does not alias a different destination")
tr.stops[2].c = 1
tr.times = nil
local un = route(low, high)
assert(un[2].kind == "ride" and un[1].at and not un[2].at and not un[3].at and un[3].seconds, "unknown ride keeps actual walks only")
tr.side = "other"
assert(route(low, high)[2].kind == "bearing", "ineligible service")
T.Data.nodes, T.Data.transports = {}, {}
MAPEDGE, HIGH, LOW = up[1].to, high, low
local plan = T.Plan
PLANS = 0
T.Plan = function(...) PLANS = PLANS + 1 return plan(...) end
Maps[3000] = { name = "cliff", cont = 1, north0 = HIGH.x, west0 = HIGH.y }
Player.north, Player.west, Player.speed = LOW.x, LOW.y, 7
PROVIDED.aim(3000, 0, 0, "cliff")
local function update() ARROW_FRAME:OnUpdate() RunJobs(100) ARROW_FRAME:OnUpdate() end
local function words(t) for _, w in ipairs(Made) do if rawget(w, "text") == t then return true end end end
update() update()
local _, x, y = WC.Arrow.At()
assert(math.abs(x - MAPEDGE.x) < 1e-8 and math.abs(y - MAPEDGE.y) < 1e-8 and x ~= HIGH.x, "edge needle")
assert(words(math.floor(((x - LOW.x) ^ 2 + (y - LOW.y) ^ 2) ^ .5) .. " yd, to mapped edge"), "edge words")
assert(ROUTES[#ROUTES].lines[2].kind == "bearing")
Player.north, Player.west = x, y
update() update()
local _, xx, yy = WC.Arrow.At()
assert(xx == HIGH.x and yy == HIGH.y)
assert(words(math.floor(((xx - x) ^ 2 + (yy - y) ^ 2) ^ .5) .. " yd, unmapped"), "bearing words")
local plans = PLANS
for i = 1, 100 do Player.north = x + i * .1 Player.time = i update() end
assert(PLANS == plans and #Jobs == 0 and ROUTES[#ROUTES].lines[1].kind == "bearing" and ROUTES[#ROUTES].lines[1].from)
""")
    check("1 the cliff: a directed drop, the mapped edge the nearest reachable point, flights and rides, the arrow at the edge then the bearing", True)


def footing():
    deck = tw.ground(0.0) + tw.slab(100, 140, 100, 140, 20.0, 19.0)
    L = w.game(tw.one(deck))
    L.execute("""
local T, p = WC.Travel, Player
local from = {}
local plan = T.Plan
function T.Plan(h, g, ...) from[#from + 1] = h return plan(h, g, ...) end
local words
for _, m in ipairs(Made) do if m.kind == "FontString" then words = words or m end end
local loads = 0
local inflate = T.Game.Inflate
T.Game.Inflate = function(s) loads = loads + 1 return inflate(s) end
local function frame() ARROW_FRAME:OnUpdate(1 / 60) end
local function tick(dx) p.north = p.north + dx frame() RunJobs(100) end
local function aim(x)
    Maps[3000] = { name = "here", cont = 1, north0 = x, west0 = 120 }
    PROVIDED.aim(3000, 0, 0, "here")
end
-- off the mesh (the ADT north of this one is none): no mapped footing
p.north, p.west, p.speed = -12, 120, 7
aim(40)
for i = 1, 40 do tick(.01) end
assert(words:GetText():find("no mapped footing here", 1, true), words:GetText())
-- onto the ADT: read in the background, never by a frame; not in a fight
Fight = true
p.north = 2
local n = loads
for i = 1, 12 do frame() RunJobs(100) end
assert(loads == n, "read in a fight")
Fight = false
for i = 1, 200 do tick(.01) if ROUTES[#ROUTES].lines then break end end
assert(ROUTES[#ROUTES].lines, "no way once the ADT was read")
-- two floors and no height: Harvest asked once, its height the walk's start
PROVIDED.release()
local replies = {}
Harvest = { Height = function(done) replies[#replies + 1] = done return true end }
p.north = 120
local planned = #from
aim(160)
for i = 1, 20 do frame() RunJobs(100) end
assert(#replies == 1 and #from == planned, "two floors: Harvest asked " .. #replies .. " times, " .. (#from - planned) .. " plans before its height")
replies[1](20)
for i = 1, 60 do frame() RunJobs(100) if ROUTES[#ROUTES].lines then break end end
assert(from[#from].z == 20 and ROUTES[#ROUTES].lines, "the height not the walk's start")
-- a 3 yd hitch on the deck keeps the deck
local at = T.Locate(1, 115, 120, 20)
assert(at and T.Locate(1, 118.1, 120, nil, at) and T.Locate(1, 118.1, 120, nil, at).p == at.p, "the hitch lost the deck")
Harvest = nil
PROVIDED.release()
""")
    check("2 footing: off the mesh, read in the background and not in a fight, two floors and Harvest's height, a hitch", True)


def shipped():
    import base64
    import zlib
    root = Path(__file__).resolve().parents[1] / "addon"
    if not (root / "WowCompanion_Walk1").is_dir():
        print("skip 3: no shipped maps")
        return
    lua = luagame.runtime(encoding="latin1")
    lua.execute("WC={}")
    for name in ("TravelData", "Travel", "Walk", "Plan"):
        lua.execute((root / "WowCompanion_Travel" / (name + ".lua")).read_bytes())

    def load(name):
        for file in (root / name).glob("*.lua"):
            lua.execute(file.read_bytes())
        return True
    T = lua.globals().WC.Travel
    T.Game = lua.table(AddOnExists=lambda name: (root / name).is_dir(), LoadAddOn=load,
                       Inflate=lambda s: zlib.decompress(base64.b64decode(s.encode("latin1"))).decode("latin1"), Fight=lambda: False)
    known = {22, 23, 25, 29, 30, 38, 40, 42, 44, 48, 53, 55, 58, 61, 69, 72, 77, 79, 80, 559, 3242}
    finish = lua.eval("function(j) while not j.Step(function() return true end) do end; return j.legs end")
    cases = [(-200.91667846682867, -4648.549691894563, False), (-415.9416710205405, -4928.787172485385, False),
             (1656.9699707031, -4425.3837890625, True)]
    for x, y, org in cases:
        origin = lua.table(c=1, x=-6815.1000976562 if org else -6830, y=813 if org else 746.63)
        speed = lua.table(run=11.199999809265 if org else 7, swim=4.7222218513489)
        legs = finish(T.Plan(origin, lua.table(c=1, x=x, y=y), 0, known.__contains__, speed, lua.table(), "Horde"))
        end = legs[len(legs)]
        kinds = [legs[i].kind for i in range(1, len(legs) + 1)]
        check("3 to %.0f, %.0f: %s, ending there" % (x, y, kinds), (end.to.x, end.to.y) == (x, y) and
              (kinds == ["walk", "flight", "walk"] and legs[2].node == 23 if org else end.kind in ("walk", "bearing")))
    speed = lua.table(run=11.199999809265, swim=4.7222218513489)
    job = T.Plan(lua.table(c=1, x=1650.4, y=-4417), lua.table(c=0, x=-14270.037, y=491.515), 0, known.__contains__, speed, lua.table(), "Horde")
    legs = finish(job)
    kinds = [legs[i].kind for i in range(1, len(legs) + 1)] if legs else []
    check("3 errand 808's crossing: %s" % kinds, bool(legs) and "ride" in kinds and kinds[0] == "walk" and
          (legs[len(legs)].to.x, legs[len(legs)].to.y) == (-14270.037, 491.515))
    steer = lua.eval("""function(known)
        local T = WC.Travel
        local x, y = 1670.7000732422, -4436.8999023438
        while not T.Load(1, x, y) do end
        local at
        for z = -20, 80, 0.5 do local a = T.Locate(1, x, y, z) if a and a.p == 1891 then at = a break end end
        if not at then return "no floor 1891 there" end
        local job = T.Plan({ c = 1, x = x, y = y, a = at.a, p = at.p }, { c = 1, x = -415.94, y = -4928.79 }, 0, known,
            { run = 7, swim = 4.72 }, {}, "Horde")
        while not job.Step(function() return true end) do end
        local l = job.legs and job.legs[1]
        if not (l and l.walk) then return "no first walk: " .. tostring(job.reason) end
        return T.Steer(l.walk, at, x, y, 1) and "steered" or "not steered from its floor"
    end""")
    said = steer(known.__contains__)
    check("3 from the auction house's floor to errand 989: %s" % said, said == "steered")


def main():
    footing()
    cliff()
    shipped()
    print("%d problems" % len(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
