"""The arrow followed: the real Arrow.lua, Travel, Plan and Walk on the shipped walking maps (plan_replay's runtime), a
simulated player who turns toward the needle at a stated rate and runs where they face, every frame recorded.

    python tools/guard.py tools/arrow_follow.py [trip ...] [--speed 7] [--turn 180] [--fps 60] [--csv out.csv]
                                                [--busy] [--fight seconds] [--cut]

--turn is degrees a second (the game's keyboard turn, 180; 0: turned at once, the ideal follower). --busy runs a job of
the Compendium's kind beside the arrow (every frame's slice, reading other ground, which pushes the arrow's out), and
--fps under 60 shrinks the slice as long frames do (Background's headroom): the starved slice. --fight puts the player
in a fight for that many seconds, then out as long, in turn, from the aim on. Each frame
records the player's point and facing, the needle's corner (its point and yards), the world bearing to it, the
bearing the needle shows, what the arrow shows (route, held, rest: the needle hidden, and whether the socket is
shown), and whether the needle's point is back: behind the player along the way (its nearest place on the path before
theirs) and more than 90 degrees from the way ahead (the path's segment the player is on), and how far behind: within
the follower's turning circle (speed over turn rate) a needle back is the corner they are turning round (ridden past it,
into a wall), further it is a corner passed (on floors over each other the path's two dimensions cannot tell ahead from
behind: Orgrimmar's tower and streets). --cut has the player ride at the
path's point after the one the line leads on from, cutting its corners off the corridor; the route drawn (the pins
capability's last) is measured against the way too: how far behind the player its furthest-back point is, how far from
the player it begins, and whether its points past its head (the needle's corners) are the way's own. Printed: each swing (the corner's bearing turning more than SWING degrees within WINDOW seconds) with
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
    # Silithus's south to Gadgetzan: a walk to Cenarion Hold's master and a flight on (the player's masters known; the
    # minimap's triangle, 2026-12-10)
    "gadgetzan": (1, -7619.8, 1392.2, None, 1, -7126.2, -3799.8, True),
    # the player's live trip of 2026-12-10 (detour shots 1 to 3): from Silithus's west to Gadgetzan, a walk to Cenarion
    # Hold's master first
    "silithus-live": (1, -7325.9, 964.4, None, 1, -7126.2, -3799.8, True),
    # Razor Hill along Durotar's coast to Sen'jin
    "coast": (1, 300.0, -4700.0, None, 1, -800.0, -4900.0),
    # the Crossroads down the Barrens' road to Camp Taurajo: a long ride over many ADTs
    "barrens": (1, -450.0, -2650.0, None, 1, -2350.0, -1950.0),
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
-- the Compendium's kind of job beside the arrow: it wants every frame's whole slice, reading the ground of ADTs
-- far from the trip one after another (each read let go as the next begins), so the reads push the arrow's out
local function compendium()
	local d, keys, i, hold = nil, {}, 0, {}
	local tx, ty = T.TileAt(-4400, 220) -- Feralas: none of the trips' ground
	for dx = -3, 3 do for dy = -3, 3 do keys[#keys + 1] = tx + dx * 64 + dy end end
	WC.Background(function(stop)
		while debugprofilestop() < stop do
			d = d or T.WalkMaps(1)
			if d == true then d = nil return false end
			local A = T.Mesh.adt(1, d, keys[i % #keys + 1], hold, true)
			if A ~= nil then i, hold = i + 1, {} end
		end
		return false
	end)
end
-- point (x, y) against segment j of a path -> its square distance from it, how far along the path its nearest point is
local function onSegment(path, cum, j, x, y)
	local p, q = path[j], path[j + 1]
	local ex, ey = q.x - p.x, q.y - p.y
	local l2 = ex * ex + ey * ey
	local t = l2 > 0 and math.max(0, math.min(1, ((x - p.x) * ex + (y - p.y) * ey) / l2)) or 0
	local dx, dy = p.x + ex * t - x, p.y + ey * t - y
	return dx * dx + dy * dy, cum[j] + t * math.sqrt(l2)
end
-- how far along a path point (x, y) is: the nearest point of its segments from j0 on, the earliest of equals; with
-- step, the segment after j0 only while each next is as near as the last (a body moving along it: a later segment that
-- passes near, where the path doubles back, is never taken for where it is) -> yards, segment
local function along(path, cum, x, y, j0, step)
	local best, s = onSegment(path, cum, j0, x, y)
	local seg = j0
	for j = j0 + 1, #path - 1 do
		local dd, sj = onSegment(path, cum, j, x, y)
		if dd < best or step and dd == best then best, s, seg = dd, sj, j
		elseif step then break end
	end
	return s, seg
end
local function cumOf(path)
	local cum = { 0 }
	for j = 2, #path do cum[j] = cum[j - 1] + math.sqrt((path[j].x - path[j - 1].x) ^ 2 + (path[j].y - path[j - 1].y) ^ 2) end
	return cum
end
function follow(r, speed, turn, seconds, busy, fight, cut, track, stand)
	WowCompanionNavKnown = {}
	for _, n in ipairs(r.known) do WowCompanionNavKnown[n] = true end
	JUMPS = {}
	Maps[3000] = { cont = r.to.c, north0 = r.to.x, west0 = r.to.y, name = "follow" }
	local p = Player
	p.cont, p.north, p.west, p.z, p.speed, p.run, p.facing, p.taxi, p.time = r.c, r.x, r.y, r.z, 0, speed, 0, false, r.now
	local runner = Made[#Made]
	PROVIDED.aim(3000, 0, 0, "follow")
	local a = aimOf()
	local rows, dt, frames = {}, 1 / FPS, 0
	-- fight: seconds in a fight, then as many out, in turn, from the aim on (planned in the first)
	-- (each frame's CPU: the arrow's own frame, and the jobs' slice, the plans', reads' and paints')
	local arrowMs, jobsMs = 0, 0
	local function frame()
		frames = frames + 1
		Fight = fight and (frames * dt) % (2 * fight) < fight or false
		NEXT_FRAME()
		local t0 = CPU_MS()
		ARROW_FRAME:OnUpdate(dt)
		local t1 = CPU_MS()
		if runner:IsShown() then runner:OnUpdate(dt) end
		arrowMs, jobsMs = t1 - t0, CPU_MS() - t1
	end
	-- planned standing
	for i = 1, 60 * FPS do
		frame()
		if a.way and a.way.hx then break end
	end
	assert(a.way and a.way.hx, "no way")
	PLANNED_IN_FIGHT = Fight
	local first = a.way
	PATH, CORRIDOR = first.path, first.walk.corridor
	p.facing = math.atan2(a.way.hy - p.west, a.way.hx - p.north) % (2 * math.pi)
	Harvest = { Height = function(done) done(nearZ(a.way, p.north, p.west)) return true end }
	if busy then compendium() end
	local planned, blocked, walled = 0, 0, 0
	local plan = T.Plan
	-- (the plans by why: "compare trips" a challenge, the way challenged as the player left its corridor)
	local challenged, swaps, shown = 0, 0, a.way
	T.Plan = function(...)
		planned = planned + 1
		if a.planWhy == "compare trips" then challenged = challenged + 1 end
		return plan(...)
	end
	local progress = {} -- a way's path -> { cum, segment the player is on (never back) }
	-- track: the player rides the walks from the start through each of its points instead of following the needle, then
	-- stands stand seconds
	local ride, ri, stood
	if track then
		ride, ri, stood = {}, 1, 0
		local from = { c = p.cont, x = p.north, y = p.west }
		for _, q in ipairs(track) do
			local j = T.Walk(from, { c = p.cont, x = q[1], y = q[2] }, { run = 7, swim = 4.72 })
			while not j.Step(function() return true end) do end
			for k, pt in ipairs(j.path or {}) do if k > 1 then ride[#ride + 1] = { pt.x, pt.y } end end
			from = { c = p.cont, x = q[1], y = q[2] }
		end
	end
	for i = 1, seconds * FPS do
		p.speed = (track and not ride[ri]) and 0 or speed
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
			w and w.left or false, w == first and 1 or 0, planned, w and w.k or false, a.replan and 1 or 0, blocked,
			false, false, Fight and 1 or 0, false, false, 0, 0, challenged, swaps, arrowMs, jobsMs }
		if a.way ~= shown then
			if shown and a.way then swaps = swaps + 1 row[29] = swaps end
			shown = a.way
		end
		-- whether the polygon the player stands on is one of the way's corridor's cells (on), or not (beside it or off)
		local C = w and w.walk and w.walk.corridor
		if C and a.at then
			local key = a.at.a * 65536 + a.at.p
			for _, cell in ipairs(C.cells) do if cell[1] == key then row[27] = 1 break end end
		end
		-- the route drawn (the pins capability's last route): its walk line as the minimap draws it, from the player when
		-- it is "from" (else from its first point); how far from the player it begins, whether its points past the head are
		-- the way shown's own from the needle's on (stale: another way's, or a passed stretch's), and how far behind the
		-- player along the way its furthest-back point is
		local drawn = ROUTES[#ROUTES]
		local line = drawn and drawn.lines and drawn.lines[1]
		-- (held, the way on from here unknown while it is planned again: its line from the needle's last point, measured
		-- apart)
		if w and w.path and line and line.kind == "walk" and not line.later and kind ~= "held" then
			local pts = line.pts
			local first = line.from and 0 or math.sqrt((pts[1].x - p.north) ^ 2 + (pts[1].y - p.west) ^ 2)
			-- Paint reuses a line with identical geometry across plans. Check every rendered point.
			local h = w.head and #w.head
			local own = h and w.mapK and #pts == h + #w.path - w.mapK
			for j = 1, own and #pts or 0 do
				local want = w.head[j] or w.path[w.mapK + j - h]
				if pts[j].x ~= want.x or pts[j].y ~= want.y then own = false break end
			end
			local path = w.path
			local pr = progress[path]
			if not pr then pr = { cumOf(path), 1 } progress[path] = pr end
			local sp = along(path, pr[1], p.north, p.west, pr[2], true)
			local worst = 0
			for _, q in ipairs(pts) do
				local sq = along(path, pr[1], q.x, q.y, 1)
				if sp - sq > worst then worst = sp - sq end
			end
			row[24], row[25], row[26] = worst, first, own and 0 or 1
		end
		-- the way ahead: the direction of the path's segment the player is on (along(), stepping), and the bearing to the
		-- needle's point against it (the point it turns to: the turn shown eases to it, Arrow.lua's spring); "back" past
		-- more than 90 degrees with the point behind the player along the way
		-- (held: the bearing the needle holds, not its last point's)
		if w and w.path and raw and tx then
			if kind == "held" then raw = shownWorld end
			local path = w.path
			local pr = progress[path]
			if not pr then pr = { cumOf(path), 1 } progress[path] = pr end
			local sp, j = along(path, pr[1], p.north, p.west, pr[2], true)
			pr[2] = j
			local st = along(path, pr[1], tx, ty, 1)
			local ahead = math.atan2(path[j + 1].y - path[j].y, path[j + 1].x - path[j].x)
			local off = math.abs(math.deg((raw - ahead + math.pi) % (2 * math.pi) - math.pi))
			row[21], row[22] = off > 90 and (st < sp or kind == "held") and 1 or 0, kind ~= "held" and st < sp and (sp - st) or 0
		end
		rows[#rows + 1] = row
		-- (reached: within 3 yd, or within the turning circle of a follower too fast to come nearer)
		if not track and w and w.left and w.left < math.max(3, turn > 0 and speed / turn or 0) then break end
		if track and not ride[ri] then
			stood = stood + dt
			if stood >= stand then break end
		end
		-- turn toward what the needle shows, then run where faced
		-- (cut: the player rides at the path's point after the one the needle leads on from, cutting its corner; held by
		-- a wall, as the needle says, as a player does)
		local want = shownWorld
		if track then
			local q = ride[ri]
			while q and (q[1] - p.north) ^ 2 + (q[2] - p.west) ^ 2 < (speed * dt) ^ 2 do
				p.north, p.west, ri = q[1], q[2], ri + 1
				q = ride[ri]
			end
			if q then p.facing, want = math.atan2(q[2] - p.west, q[1] - p.north), nil else p.speed, want = 0, nil end
		end
		if cut and w and w.path and w.k and blocked == walled then
			local e = w.path[math.min(w.k + 1, #w.path)]
			if e.x ~= p.north or e.y ~= p.west then want = math.atan2(e.y - p.west, e.x - p.north) end
		end
		if want then
			local d = (want - p.facing + math.pi) % (2 * math.pi) - math.pi
			local step = turn > 0 and turn * dt or math.abs(d)
			p.facing = (p.facing + math.max(-step, math.min(step, d))) % (2 * math.pi)
		end
		-- on the mesh only (the game's walls): a step whose straight line leaves the mesh is not taken (blocked), but
		-- toward a drop's landing, which the player falls to, and onto ground the arrow has not read
		walled = blocked
		local go = (track and not ride[ri]) and 0 or speed -- (standing where the track ends)
		local nn, nw = p.north + math.cos(p.facing) * go * dt, p.west + math.sin(p.facing) * go * dt
		-- (ground the arrow has not read is no wall: the game walks the player onto it all the same)
		if not a.at or T.Sight(p.cont, a.at, p.north, p.west, nn, nw) or select(2, T.Locate(p.cont, nn, nw)) == "unread" then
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
	-- where the track ends: what the arrow shows (the needle's corners and the walk's yards from there) and a walk planned
	-- afresh from there to the shown walk's goal
	if track and a.way and a.way.walk then
		local w, goal = a.way, a.way.walk.path[#a.way.walk.path]
		local cs = {}
		for i, c in ipairs(w.corners or {}) do cs[i] = { c[1], c[2] } end
		if #cs == 0 then cs[1] = { w.hx, w.hy } end
		local j = T.Walk({ c = p.cont, x = p.north, y = p.west }, { c = p.cont, x = goal.x, y = goal.y }, { run = 7, swim = 4.72 })
		while not j.Step(function() return true end) do end
		local fresh, yards = {}, 0
		for k, pt in ipairs(j.path or {}) do
			fresh[k] = { pt.x, pt.y }
			if k > 1 then yards = yards + math.sqrt((pt.x - j.path[k - 1].x) ^ 2 + (pt.y - j.path[k - 1].y) ^ 2) end
		end
		ENDED = { x = p.north, y = p.west, corners = cs, yards = w.left, fresh = fresh, freshYards = yards }
	end
	PROVIDED.release()
	T.Plan, Fight = plan, false
	return rows
end
"""

planned_in_fight = False  # the last run's first way was planned in a fight
ended = None  # the last run with a track: where it ended, the arrow's corners and yards there, and a fresh walk's
COLUMNS = ["t", "north", "west", "facing", "tx", "ty", "dist", "raw", "shown", "mode", "kind", "socket", "poly", "why",
           "left", "first", "plans", "k", "replan", "blocked", "back", "behind", "fight", "drawnBehind", "drawnFirst",
           "stale", "on", "challenges", "swaps", "arrowMs", "jobsMs"]


def run(name, speed, turn, fps, seconds, walk=None, busy=False, fight=None, cut=False, track=None, stand=5.0):
    lua = plan_replay.runtime(fps, walk)
    g = lua.globals()
    lua.execute(FOLLOW)
    c, x, y, z, tc, tx, ty = TRIPS[name][:7]
    r = plan_replay.request((c, x, y, z, tc, tx, ty))
    known = plan_replay.KNOWN if TRIPS[name][7:] else []
    req = lua.table_from({**r, "to": lua.table_from(r["to"]), "known": lua.table_from(known), "jumps": lua.table_from([])})
    rows = g.follow(req, speed, math.radians(turn), seconds, busy, fight, cut,
                    lua.table_from([lua.table_from(q) for q in track]) if track else None, stand)
    global ended
    e = g.ENDED
    ended = e and {"x": e.x, "y": e.y, "yards": e.yards, "freshYards": e.freshYards,
                   "corners": [tuple(c.values()) for c in e.corners.values()],
                   "fresh": [tuple(c.values()) for c in e.fresh.values()]}
    global planned_in_fight
    planned_in_fight = bool(g.PLANNED_IN_FIGHT)
    if os.environ.get("FOLLOW_PATH"):
        C = g.CORRIDOR
        fixed = {k: item for item, k in C.at.items()}
        for i, q in g.PATH.items():
            item = fixed.get(i)
            it = C["items"][item] if item else None
            print("  path %d: %.3f, %.3f, %s%s%s" % (i, q.x, q.y, q.z, " drop" if q.drop else "",
                                                    ", item %s %s" % (item, it[1]) if it else ""))
    out = []
    for row in rows.values():
        vals = list(row.values())
        out.append({k: (None if v is False else (v.decode() if isinstance(v, bytes) else v)) for k, v in zip(COLUMNS, vals)})
    return out


def circle(speed, turn):
    """the follower's turning circle's radius (yards): speed (yards a second) over turn (degrees a second)"""
    return speed / math.radians(turn) if turn > 0 else 0.0


def wrap(a):
    return math.remainder(a, 2 * math.pi)


def report(name, rows, fps, circle):
    n = len(rows)
    rest = sum(1 for r in rows if r["shown"] is None)
    sock = sum(1 for r in rows if r["socket"])
    held = sum(1 for r in rows if r["kind"] == "held")
    offmesh = sum(1 for r in rows if r["poly"] is None)
    walled = rows[-1]["blocked"] if rows else 0
    replans = rows[-1]["plans"] if rows else 0
    print("%s: %d frames (%.1f s), needle hidden %d (socket %d), held %d, off the mesh %d, plans while following %d "
          "(challenges %d, ways swapped %d), steps into a wall %d, left %s" % (
              name, n, n / fps, rest, sock, held, offmesh, replans, rows[-1]["challenges"] if rows else 0,
              rows[-1]["swaps"] if rows else 0, walled, rows[-1]["left"] if rows else None))
    if rows:
        ams = sorted(r["arrowMs"] for r in rows)
        jms = sorted(r["arrowMs"] + r["jobsMs"] for r in rows)
        print("  CPU a frame: the arrow's frame mean %.3f, 99%% %.3f, max %.3f ms; with its jobs mean %.3f, 99%% %.3f, "
              "max %.3f ms" % (sum(ams) / n, ams[int(n * 0.99)], ams[-1], sum(jms) / n, jms[int(n * 0.99)], jms[-1]))
    back = [r for r in rows if r["back"]]
    passed = [r for r in back if r["behind"] > circle or r["kind"] == "held"]
    print("  needle back (behind along the way, over 90 deg from the way ahead): %d frames, %d of them past the turning "
          "circle (%.1f yd)%s (on the corridor's own cells %d, beside or off it %d); its point behind the player along "
          "the way: %d frames, at most %.1f yd; in a fight %d frames" % (
              len(back), len(passed), circle, " (first at t %.2f, %s)" % (passed[0]["t"], passed[0]["kind"]) if passed else "",
              sum(1 for r in back if r["on"]), sum(1 for r in back if not r["on"]),
              sum(1 for r in rows if r["behind"]), max([r["behind"] or 0 for r in rows] + [0]),
              sum(1 for r in rows if r["fight"])))
    drawn = [r for r in rows if r["drawnBehind"] is not None]
    print("  route drawn: %d frames; behind the player along the way %d frames (> 1 yd; %d past the turning circle), "
          "at most %.1f yd; begins away from the player %d frames, at most %.1f yd; not the way's own from its head on %d "
          "frames" % (len(drawn), sum(1 for r in drawn if r["drawnBehind"] > 1),
                      sum(1 for r in drawn if r["drawnBehind"] > circle),
                      max([r["drawnBehind"] for r in drawn] + [0]),
                      sum(1 for r in drawn if r["drawnFirst"] > 0), max([r["drawnFirst"] for r in drawn] + [0]),
                      sum(1 for r in drawn if r["stale"])))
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
    ap.add_argument("--busy", action="store_true", help="a Compendium's kind of job beside it: every frame's slice, "
                    "reading other ground (pushing the arrow's out)")
    ap.add_argument("--fight", type=float, help="seconds in a fight, then as many out, in turn")
    ap.add_argument("--cut", action="store_true", help="the player rides at the path's point after the one the needle "
                    "leads on from, cutting its corners (as the needle says the frame after a wall held them)")
    ap.add_argument("--walk", help="another version's Walk.lua (it must define T.Sight, the walls' test)")
    a = ap.parse_args()
    for name in a.trips or list(TRIPS):
        rows = run(name, a.speed, a.turn, a.fps, a.seconds, a.walk, a.busy, a.fight, a.cut)
        report(name, rows, a.fps, circle(a.speed, a.turn))
        if a.csv:
            path = a.csv.replace(".csv", "-%s.csv" % name)
            with open(path, "w", newline="") as f:
                wr = csv.DictWriter(f, COLUMNS)
                wr.writeheader()
                wr.writerows(rows)
    return 0


if __name__ == "__main__":
    sys.exit(main())
