"""The arrow followed: the real Arrow.lua, Travel, Plan and Walk on the shipped walking maps (plan_replay's runtime), a
simulated player who turns toward the needle at a stated rate and runs where they face, every frame recorded.

    python tools/guard.py tools/arrow_follow.py [trip ...] [--speed 7] [--turn 180] [--fps 60] [--csv out.csv]

--turn is degrees a second (the game's keyboard turn, 180; 0: turned at once, the ideal follower). Each frame
records the player's point and facing, the needle's corner (its point and yards), the world bearing to it, the
bearing the needle shows, what the arrow shows (route, held, rest: the needle hidden, and whether the socket is
shown). Printed: each swing (the corner's bearing turning more than SWING degrees within WINDOW seconds) with
the yards to the corner when it began, the corner's own bend on the path, and whether a straight line from the
player to the corner after it lies on the mesh (T.Raycast) - a corner the straight line would have avoided.
The player is not stopped by walls (the sim has none): frames off the mesh are counted.
"""
import argparse
import csv
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)
import plan_replay  # noqa: E402

# name: (start c, x, y, z, aim c, x, y): walks only (no master known, no jump)
TRIPS = {
    # the auction house's floor to the flight master's tower foot, through Orgrimmar's streets
    "streets": (1, 1670.70, -4436.90, 18.5, 1, 1676.0, -4316.0),
    # by the flight master, out by the gate, onto Durotar's coast
    "gate": plan_replay.ORGRIMMAR + (1, 330.0, -4700.0),
    # Silithus to Cenarion Hold (test_walk's 14)
    "silithus": (1, -7740.01, 1495.98, None, 1, -6811.39, 836.74),
    # 70 yd north of Orgrimmar's flight master to it (test_arrow's walking cost)
    "tower": (1, 1747.59, -4315.71, 30.9, 1, 1677.59, -4315.71),
    # Razor Hill along Durotar's coast to Sen'jin
    "coast": (1, 300.0, -4700.0, None, 1, -800.0, -4900.0),
}
SWING, WINDOW = 30.0, 0.5  # degrees within seconds: what the report calls a swing (a report's threshold, not the arrow's)

FOLLOW = r"""
local T = WC.Travel
local function aimOf() for i = 1, 80 do local k, v = debug.getupvalue(WC.Arrow.Display, i) if k == "aim" then return v end end end
local socket
for _, m in ipairs(Made) do if rawget(m, "texture") == [[Interface\Buttons\UI-RadioButton]] then socket = m end end
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
-- the height of the way's path point nearest (x, y): Harvest's answer when the arrow asks
local function nearZ(way, x, y)
	local best, z = math.huge, Player.z
	for _, p in ipairs(way and way.path or {}) do
		local d = (p.x - x) ^ 2 + (p.y - y) ^ 2
		if d < best and p.z then best, z = d, p.z end
	end
	return z
end
function follow(r, speed, turn, seconds)
	WowCompanionNavKnown = {}
	JUMPS = {}
	Maps[3000] = { cont = r.to.c, north0 = r.to.x, west0 = r.to.y, name = "follow" }
	local p = Player
	p.cont, p.north, p.west, p.z, p.speed, p.run, p.facing, p.taxi, p.time = r.c, r.x, r.y, r.z, 0, speed, 0, false, r.now
	local runner = Made[#Made]
	PROVIDED.aim(3000, 0, 0, "follow")
	local a = aimOf()
	local rows, dt = {}, 1 / FPS
	local function frame()
		NEXT_FRAME()
		ARROW_FRAME:OnUpdate(dt)
		if runner:IsShown() then runner:OnUpdate(dt) end
	end
	-- planned standing
	for i = 1, 60 * FPS do
		frame()
		if a.way and a.way.hx then break end
	end
	assert(a.way and a.way.hx, "no way")
	local first = a.way
	PATH, CORRIDOR = first.path, first.walk.corridor
	p.facing = math.atan2(a.way.hy - p.west, a.way.hx - p.north) % (2 * math.pi)
	Harvest = { Height = function(done) done(nearZ(a.way, p.north, p.west)) return true end }
	local planned, blocked = 0, 0
	local plan = T.Plan
	T.Plan = function(...) planned = planned + 1 return plan(...) end
	for i = 1, seconds * FPS do
		p.speed = speed
		frame()
		local _, mode, angle = WC.Arrow.Display()
		local obs = { WC.Arrow.Observation() }
		local o = obs[5] or {}
		local tx, ty, dist, kind = o[23], o[24], o[25], o[26]
		local shownWorld = angle and (angle + p.facing) or nil
		local raw = tx and math.atan2(ty - p.west, tx - p.north) or nil
		local w = a.way
		local row = { i * dt, p.north, p.west, p.facing, tx or false, ty or false, dist or false, raw or false,
			shownWorld or false, mode, kind or false, socket:IsShown() and 1 or 0, a.at and a.at.p or false, a.why or false,
			w and w.left or false, w == first and 1 or 0, planned, w and w.k or false, a.replan and 1 or 0, blocked }
		rows[#rows + 1] = row
		if w and w.left and w.left < 3 and (not w.legs[w.walks + 1]) then break end
		-- turn toward what the needle shows, then run where faced
		local want = shownWorld
		if want then
			local d = (want - p.facing + math.pi) % (2 * math.pi) - math.pi
			local step = turn > 0 and turn * dt or math.abs(d)
			p.facing = (p.facing + math.max(-step, math.min(step, d))) % (2 * math.pi)
		end
		-- on the mesh only (the game's walls): a step whose straight line leaves the mesh is not taken (blocked), but
		-- toward a drop's landing, which the player falls to
		local nn, nw = p.north + math.cos(p.facing) * speed * dt, p.west + math.sin(p.facing) * speed * dt
		if not a.at or T.Sight(p.cont, a.at, p.north, p.west, nn, nw) then
			p.north, p.west = nn, nw
		else
			local landing
			for m, q in ipairs(w and w.path or {}) do
				if q.drop and q.x == tx and q.y == ty then landing = q end
			end
			if landing then
				-- (falling, the game's place left the mesh under the takeoff, then stands on the polygon landed on: the
				-- corridor's cell entered at the landing)
				p.north, p.west, p.z = landing.x, landing.y, landing.z
				local C = w.walk.corridor
				for item, m in pairs(C.at) do
					if w.path[m] == landing then
						for _, cell in ipairs(C.cells) do
							if cell[2] == item then
								-- (a landing lies on its polygon or within a cell and a third of it: stood on the mesh there)
								local was = { c = p.cont, a = math.floor(cell[1] / 65536), p = cell[1] % 65536, x = p.north, y = p.west }
								local place = T.Locate(p.cont, p.north, p.west, landing.z, was)
								a.at = place or was
								if place then p.north, p.west = place.x, place.y end
							end
						end
					end
				end
			else
				-- along the wall, as the game slides a body on it: the step turned the least (by 5 degrees at a time, either
				-- way, to a right angle) that the mesh holds, as long as its part along the way faced
				local moved
				for deg = 5, 90, 5 do
					for _, sgn in ipairs({ 1, -1 }) do
						local r = p.facing + sgn * math.rad(deg)
						local len = speed * dt * math.cos(math.rad(deg))
						local sn, sw = p.north + math.cos(r) * len, p.west + math.sin(r) * len
						if not moved and T.Sight(p.cont, a.at, p.north, p.west, sn, sw) then moved = { sn, sw } end
					end
					if moved then break end
				end
				if moved then p.north, p.west = moved[1], moved[2] end
				blocked = blocked + 1
			end
		end
		p.time = r.now + math.floor(i * dt)
	end
	PROVIDED.release()
	T.Plan = plan
	return rows
end
"""

COLUMNS = ["t", "north", "west", "facing", "tx", "ty", "dist", "raw", "shown", "mode", "kind", "socket", "poly", "why",
           "left", "first", "plans", "k", "replan", "blocked"]


def run(name, speed, turn, fps, seconds, walk=None):
    lua = plan_replay.runtime(fps, walk)
    g = lua.globals()
    lua.execute(FOLLOW)
    c, x, y, z, tc, tx, ty = TRIPS[name]
    r = plan_replay.request((c, x, y, z, tc, tx, ty))
    r["known"] = []
    req = lua.table_from({**r, "to": lua.table_from(r["to"]), "known": lua.table_from([]), "jumps": lua.table_from([])})
    rows = g.follow(req, speed, math.radians(turn), seconds)
    if os.environ.get("FOLLOW_PATH"):
        C = g.CORRIDOR
        for i, q in g.PATH.items():
            pos = C.pos[i]
            it = C["items"][pos]
            print("  path %d: %.3f, %.3f, %s%s, item %s %s%s" % (i, q.x, q.y, q.z, " drop" if q.drop else "", pos, it[1],
                                                               " (takeoff)" if it.drop else ""))
    out = []
    for row in rows.values():
        vals = list(row.values())
        out.append({k: (None if v is False else (v.decode() if isinstance(v, bytes) else v)) for k, v in zip(COLUMNS, vals)})
    return out


def wrap(a):
    return math.remainder(a, 2 * math.pi)


def report(name, rows, fps):
    n = len(rows)
    rest = sum(1 for r in rows if r["shown"] is None)
    sock = sum(1 for r in rows if r["socket"])
    held = sum(1 for r in rows if r["kind"] == "held")
    offmesh = sum(1 for r in rows if r["poly"] is None)
    walled = rows[-1]["blocked"] if rows else 0
    replans = rows[-1]["plans"] if rows else 0
    print("%s: %d frames (%.1f s), needle hidden %d (socket %d), held %d, off the mesh %d, plans while following %d, "
          "steps into a wall %d, left %s" % (name, n, n / fps, rest, sock, held, offmesh, replans, walled,
                                             rows[-1]["left"] if rows else None))
    # demanded turn: the shown bearing against the facing
    dem = [abs(math.degrees(wrap(r["shown"] - r["facing"]))) for r in rows if r["shown"] is not None]
    if dem:
        dem_sorted = sorted(dem)
        print("  needle off the facing: median %.1f, 95%% %.1f, max %.1f deg; frames over 45: %d" % (
            dem_sorted[len(dem) // 2], dem_sorted[int(len(dem) * 0.95)], dem_sorted[-1], sum(1 for d in dem if d > 45)))
    # swings: the raw bearing's change over WINDOW
    w = max(1, int(WINDOW * fps))
    i, swings = 0, []
    while i + w < n:
        a, b = rows[i], rows[i + w]
        if a["raw"] is not None and b["raw"] is not None:
            turned = abs(math.degrees(wrap(b["raw"] - a["raw"])))
            if turned > SWING:
                # the swing's frames: from i, to where it stops turning
                j = i + w
                swings.append((i, j, turned))
                i = j
                continue
        i += 1
    print("  swings (> %g deg in %g s): %d" % (SWING, WINDOW, len(swings)))
    for i, j, turned in swings:
        a, b = rows[i], rows[j]
        print("    t %.2f-%.2f: %.0f deg, corner %.1f yd away (%s) -> %.1f yd, corners %s -> %s, at %.1f, %.1f" % (
            a["t"], b["t"], turned, a["dist"] or -1, a["kind"], b["dist"] or -1,
            "(%.1f,%.1f)" % (a["tx"], a["ty"]) if a["tx"] else "-", "(%.1f,%.1f)" % (b["tx"], b["ty"]) if b["tx"] else "-",
            a["north"], a["west"]))
    return swings


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("trips", nargs="*")
    ap.add_argument("--speed", type=float, default=7.0)
    ap.add_argument("--turn", type=float, default=180.0)
    ap.add_argument("--fps", type=float, default=60.0)
    ap.add_argument("--seconds", type=float, default=400.0)
    ap.add_argument("--csv")
    ap.add_argument("--walk", help="another version's Walk.lua (it must define T.Sight, the walls' test)")
    a = ap.parse_args()
    for name in a.trips or list(TRIPS):
        rows = run(name, a.speed, a.turn, a.fps, a.seconds, a.walk)
        report(name, rows, a.fps)
        if a.csv:
            path = a.csv.replace(".csv", "-%s.csv" % name)
            with open(path, "w", newline="") as f:
                wr = csv.DictWriter(f, COLUMNS)
                wr.writeheader()
                wr.writerows(rows)
    return 0


if __name__ == "__main__":
    sys.exit(main())
