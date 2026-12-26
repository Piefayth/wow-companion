local T = WC.Travel
local charge = ...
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
			if A ~= nil then
				i, hold = i + 1, {}
			end
			charge(stop)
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
	-- (each frame's elapsed time: the arrow's own frame, and the jobs' slice, the plans', reads' and paints')
	local arrowMs, jobsMs = 0, 0
	local function frame()
		frames = frames + 1
		Fight = fight and (frames * dt) % (2 * fight) < fight or false
		NEXT_FRAME()
		local t0 = WOWSIM_WALL_MS()
		ARROW_FRAME:OnUpdate(dt)
		local t1 = WOWSIM_WALL_MS()
		if runner:IsShown() then runner:OnUpdate(dt) end
		arrowMs, jobsMs = t1 - t0, WOWSIM_WALL_MS() - t1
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
			shownWorld or false, mode, kind or false, socket:IsShown() and 1 or 0, a.stand.at and a.stand.at.p or false, a.stand.why or false,
			w and w.left or false, w == first and 1 or 0, planned, w and w.k or false, a.replan and 1 or 0, blocked,
			false, false, Fight and 1 or 0, false, false, 0, 0, challenged, swaps, arrowMs, jobsMs }
		if a.way ~= shown then
			if shown and a.way then swaps = swaps + 1 row[29] = swaps end
			shown = a.way
		end
		-- whether the polygon the player stands on is one of the way's corridor's cells (on), or not (beside it or off)
		local C = w and w.walk and w.walk.corridor
		if C and a.stand.at then
			local key = a.stand.at.a * 65536 + a.stand.at.p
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
		if not a.stand.at or T.Sight(p.cont, a.stand.at, p.north, p.west, nn, nw) or select(2, T.Locate(p.cont, nn, nw)) == "unread" then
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
								a.stand.at = place or was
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
						if not moved and T.Sight(p.cont, a.stand.at, p.north, p.west, sn, sw) then moved = { sn, sw } end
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
