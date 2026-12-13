-- Our own navigation's travel facts (player/research/own-navigation-plan-2026-12-05.md): the client's
-- flight masters' nodes, flight paths, boats' and zeppelins' courses, lifts and dungeon entrances
-- (TravelData.lua, written by tools/nav/travel.py from the client's own tables and EG Link's players'
-- timed flights), and the rules a flight follows. Pure: no game calls (tools/test_travel.py holds it
-- under Lua 5.1 against EG Link's timed flights and routes); the planner (Plan.lua) is pure too, and the
-- walking maps' reader (Walk.lua) asks the game only through T.Game. Load on demand: the arrow loads it for
-- the planner, the Compendium for the walking maps.
--
-- WowCompanionNavData:
--   speed           yards a second a flight flies along its track (below)
--   nodes[id]       a master's node a flight path names: { c (continent), x, y, z (world yards), side
--                   ("A", "H", "B" both), name (the client's English) }
--   flights[a][b]   the path a master at a flies to b: { yards (its track's length), cost (copper,
--                   before standing), second, penult ({ x, y, z }: its second and next to last points),
--                   track ({ x, y, z, ... }: for drawing, within 5 yd of its points, its ends whole),
--                   seconds and players (only where players fly it off its track: their seconds, and
--                   how many players' files timed it) }
--   transports[id]  a boat's or zeppelin's loop (TaxiPath id): legs ({ c, yards, points }: a new leg at
--                   another continent and where it is moved), stops ({ c, x, y, z, wait }: where it waits,
--                   wait seconds). Its speed, so its period, is the server's: measured by Harvest's rides
--   lifts[id]       a lift's or the tram's cycle (TransportAnimation's TransportID): period (ms), frames
--                   ({ ms, dx, dy, dz, ... } from its place); its place is the server's
--   entrances[map]  an instance's entrance outside: { c, x, y, name }, where a ghost walks to
--
-- A flight, measured against EG Link's players' timed flights (2026-12-05; tools/test_travel.py prints
-- and holds each figure):
--   - speed: their direct flights' tracks' yards over their seconds, the median: 29.96 yd/s. 127 of
--     their 132 timed direct flights are within 1.5 s of length / speed. The other 5 are flown faster
--     than the client's tracks by every player who timed them (The Sepulcher and Tarren Mill both ways,
--     74 s against 96 and 100; the Undercity to Kargath, 336 against 495; Everlook and the Tainted
--     Foothills both ways, about 80 against 133): the server flies another track there, so those keep
--     the players' seconds and no yards.
--   - through a node: the server joins the two paths without the node's own point, flying from the
--     first path's next to last point to the second path's second (of the joinings the test weighs,
--     dropping no point, one or two each side, one is nearest their timed multi-hop flights). A time
--     recorded shorter than that by much is a timing begun late; none is longer.
--   - which hops: the shortest by the tracks' yards over the nodes the character knows. No route EG
--     Link's players flew through nodes contradicts it, given the nodes each knew, but those from
--     Thunder Bluff (22) to the Crossroads (25) through Camp Taurajo (77), though the client holds the
--     direct path and they fly it direct when the Crossroads is the end. Harvest's flight records (the
--     game's own hops at each flight map) settle it.
--   T.Flight(from, to, knows) -> seconds, hops ({ node, ..., to }), yards (nil past a leg flown off
--       its track); nil when no way. knows(node) -> whether the character knows it (nil: every node
--       of from's side and both sides')
--   T.FlightSeconds(from, hops) -> the seconds and yards of flying from from through hops
--   T.FlightsFrom(from, knows) -> { [to] = { seconds, hops, yards } }: every node flown to from from
local D = WowCompanionNavData
WC.Travel = WC.Travel or {}
local T = WC.Travel
T.Data = D

-- Only the last walk can complete a trip. A caller can supply an evidenced
-- arrival radius in yards on that surface. By default only the point qualifies.
function T.Arrived(legs, at)
	if legs and legs.surface and legs.surface.window then return false end
	local last = legs and legs[#legs]
	if last and last.to and last.to.visit then return false end
	local e = last and last.kind == "walk" and last.walk and last.walk.endpoint
	return not not (e and at and not at.off and e.c == at.c and e.dataset == T.Dataset(e.c) and at.dataset == e.dataset
		and at.a == e.a and at.p == e.p and (at.x-e.x)^2 + (at.y-e.y)^2 <= (last.to.radius or 0)^2)
end

-- Shore anchors, not vehicle origins. Harvest's on-foot tracks across these
-- services (Unix times below), on the dry dock/platform floor of build 71309.
-- The neutral boat is also named by the client's Ratchet sign, object 165549;
-- Blizzard's game manual identifies it as neutral and the zeppelins as Horde.
local function dock(c,x,y,z,name) return {c=c,x=x,y=y,z=z,name=name} end
local tr = D.transports
tr[241].vessel, tr[241].side, tr[241].docks = "boat", "Both", { -- 1796194598 -> 1796195032
	dock(1,-988.66,-3801.62,5.1,"Ratchet"),
	dock(0,-14287.05,555.33,8.8,"Booty Bay"),
}
tr[285].vessel, tr[285].side, tr[285].docks = "zeppelin", "Horde", { -- 1796349844 -> 1796349996
	dock(0,-12432.24,217.12,31.4,"Grom'gol"),
	dock(1,1353.61,-4643.26,53.4,"Orgrimmar"),
}
tr[302].vessel, tr[302].side, tr[302].docks = "zeppelin", "Horde", { -- 1796520858 -> 1796521123
	dock(1,1326.65,-4649.70,54,"Orgrimmar"),
	dock(0,2070.39,287.66,98.3,"Undercity"),
}

-- Expected wait + ride seconds of a periodic lift from TransportAnimation's period (ms) and frames.
-- A single car departs once per period (mean wait period/2); twin counterweighted cars halve the interval.
function T.LiftSeconds(id, cars)
	local lf = D.lifts and D.lifts[id]
	if not lf then return 0 end
	local f = lf.frames
	local zmin, zmax = math.huge, -math.huge
	for i = 4, #f, 4 do
		if f[i] < zmin then zmin = f[i] end
		if f[i] > zmax then zmax = f[i] end
	end
	local eps = 0.5
	local ride = lf.period / 2000
	local lastLow, lastHigh
	for i = 1, #f, 4 do
		local t, z = f[i], f[i + 3]
		if z <= zmin + eps then
			if lastHigh then
				local dt = (t - lastHigh) / 1000
				if dt > 0 and dt < ride then ride = dt end
				lastHigh = nil
			end
			lastLow = t
		elseif z >= zmax - eps then
			if lastLow then
				local dt = (t - lastLow) / 1000
				if dt > 0 and dt < ride then ride = dt end
				lastLow = nil
			end
			lastHigh = t
		end
	end
	return lf.period / (2000 * (cars or 1)) + ride
end

-- Short, surveyed ground segments within one convex walk polygon. The
-- first end agrees with the mesh and the other is a client taxi node.
-- test_passages.py checks the entire body sweep, not just the two heights.
D.surveys = {
	{stops={dock(0,-5424.91,-2928.01,347.44), D.nodes[8]}},
	{stops={dock(0,-8363.61,-2738.35,185.36), D.nodes[71]}},
	{stops={dock(0,-6551.59,-1169.27,309.26), D.nodes[74]}},
}

-- Surveyed ground missing a mesh connection. test_passages.py checks the
-- swept body against client collision throughout each crossing.
D.passages = {
	{ halfWidth=1.5, stops={dock(1,1898.86960733,-4601.02941492,33.894),
		dock(1,1897.72278654,-4610.96827035,33.894)} },
	-- Thunder Bluff: level doorway to the inner spiral, then the incline.
	{ halfWidth=.5, riseFrom=4.25, stops={dock(1,-1196.25,21.5,164.852),
		dock(1,-1191.25,29.75,168.319)} },
}

-- Lift links: top and bottom landings from the client's WMO elevator shafts, timed by TransportAnimation (D.lifts).
local function lift(id, cars, a, b) return { anim = id, seconds = T.LiftSeconds(id, cars), stops = { a, b } } end
D.liftLinks = {
	[20649] = lift(20649, 1, dock(0, 1596.09, 282.81, 55.50, "Ruins of Lordaeron"), dock(0, 1594.70, 291.75, -41.25, "Undercity")),
	[20652] = lift(20652, 1, dock(0, 1595.31, 197.92, 55.50, "Ruins of Lordaeron"), dock(0, 1593.49, 188.80, -41.25, "Undercity")),
	[20655] = lift(20655, 1, dock(0, 1553.39, 240.63, 55.50, "Ruins of Lordaeron"), dock(0, 1544.44, 241.58, -41.25, "Undercity")),
	[4171]  = lift(4171,  2, dock(1, -1306.35, 172.92, 130.50, "Thunder Bluff"),   dock(1, -1309.38, 173.18, 69.00, "Mulgore")),
	[47296] = lift(47296, 2, dock(1, -1039.15, -23.61, 140.96, "Thunder Bluff"),   dock(1, -1039.90, -24.79, 70.30, "Mulgore")),
	[11899] = lift(11899, 2, dock(1, -4660.73, -1852.71, 85.70, "The Barrens"),    dock(1, -4664.24, -1834.90, -43.33, "Thousand Needles")),
}

local function dist(a, b)
	return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
end

local function first(f) return { f.track[1], f.track[2], f.track[3] } end
local function last(f) local t = f.track; local n = #t return { t[n - 2], t[n - 1], t[n] } end

function T.FlightSeconds(from, hops)
	local seconds, yards, prev, at = 0, 0, nil, from
	for _, to in ipairs(hops) do
		local f = D.flights[at] and D.flights[at][to]
		if not f then return nil end
		seconds = seconds + (f.seconds or f.yards / D.speed)
		yards = yards and not f.seconds and yards + f.yards or nil
		if prev and not prev.seconds and not f.seconds then
			-- the joint at `at`: the node's own point is not flown
			local cut = dist(prev.penult, last(prev)) + dist(first(f), f.second) - dist(prev.penult, f.second)
			seconds, yards = seconds - cut / D.speed, yards and yards - cut
		end
		prev, at = f, to
	end
	return seconds, yards
end

-- every node the server flies to from `from` over the known nodes: { [to] = { seconds, hops, yards } }, by
-- the shortest tracks (one search for them all)
function T.FlightsFrom(from, knows)
	local side = D.nodes[from] and D.nodes[from].side
	if not side then return {} end
	knows = knows or function(n)
		local s = D.nodes[n] and D.nodes[n].side
		return s == "B" or s == side or side == "B"
	end
	local best, prev, done = { [from] = 0 }, {}, {}
	while true do
		local at, d
		for n, v in pairs(best) do
			if not done[n] and (not d or v < d or (v == d and n < at)) then at, d = n, v end
		end
		if not at then break end
		done[at] = true
		for b, f in pairs(D.flights[at] or {}) do
			if knows(b) and not done[b] and (not best[b] or d + f.yards < best[b]) then
				best[b], prev[b] = d + f.yards, at
			end
		end
	end
	local out = {}
	for to in pairs(best) do
		if to ~= from then
			local hops, n = {}, to
			while n ~= from do
				table.insert(hops, 1, n)
				n = prev[n]
			end
			local seconds, yards = T.FlightSeconds(from, hops)
			out[to] = { seconds = seconds, hops = hops, yards = yards }
		end
	end
	return out
end

function T.Flight(from, to, knows)
	if from == to then return nil end
	local f = T.FlightsFrom(from, knows)[to]
	if not f then return nil end
	return f.seconds, f.hops, f.yards
end

-- Resolve a bind location or city name (from GetBindLocation() or a teleport spell)
-- against the client's own AreaPOI and TaxiNodes tables: -> { c, x, y, z, name } | nil.
function T.ResolvePlace(name, side)
	if type(name) ~= "string" or name == "" then return nil end
	local want = name:lower()
	local D = T.Data
	if not D then return nil end
	local fallback
	for _, n in pairs(D.nodes or {}) do
		local nm = n.name and n.name:lower()
		local short = nm and nm:match("^([^,]+)")
		if nm == want or short == want then
			if not side or not n.side or n.side == "B" or n.side == side then
				return { c = n.c, x = n.x, y = n.y, z = n.z, name = n.name }
			end
			fallback = fallback or { c = n.c, x = n.x, y = n.y, z = n.z, name = n.name }
		end
	end
	for _, p in pairs(D.pois or {}) do
		if p.name and p.name:lower() == want then
			return { c = p.c, x = p.x, y = p.y, z = p.z, name = p.name }
		end
	end
	return fallback
end
