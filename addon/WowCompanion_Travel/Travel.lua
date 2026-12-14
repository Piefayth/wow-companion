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
-- The graph selects shortest known tracks. Joined tracks omit the intermediate
-- master's point. Server-selected hops and actual durations can differ.
local D = WowCompanionNavData
WC.Travel = WC.Travel or {}
local T = WC.Travel
T.Data = D

-- Only the last walk can complete a trip. A caller can supply an evidenced
-- arrival radius in yards on that surface. By default only the point qualifies.
function T.Arrived(legs, at)
	if legs and legs.surface and legs.surface.window then return false end
	local last = legs and legs[#legs]
	if last and last.to and (last.to.visit or last.to.visits or last.to.floors) then return false end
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
-- Dry pier/tower anchors verified against client collision and shipped walk polygons (build 71346).
tr[292].vessel, tr[292].side, tr[292].docks = "boat", "Alliance", {
	dock(0,-3901.4,-599.7,5.29,"Menethil Harbor"),
	dock(1,-4011.7,-4725.0,5.28,"Theramore"),
}
tr[293].vessel, tr[293].side, tr[293].docks = "boat", "Alliance", {
	dock(1,8547.0,1024.0,5.80,"Rut'theran Village"),
	dock(1,6580.2,758.9,5.96,"Auberdine"),
}
-- Note: Classic t295 (Menethil <-> Auberdine) is superseded in Forever 1.60.1 by 3-stop t11167
-- (identical Menethil & Auberdine berths and waypoints 0..11 / 25..41, plus Southshore Ferry).
tr[301].vessel, tr[301].side, tr[301].docks = "zeppelin", "Horde", {
	dock(0,-12405.9,208.2,31.68,"Grom'gol"),
	dock(0,2062.0,237.0,99.76,"Undercity"),
}
tr[303].vessel, tr[303].side, tr[303].docks = "boat", "Alliance", {
	dock(1,-4228.31,3286.63,11.00,"Feathermoon Stronghold"),
	dock(1,-4347.81,2429.37,7.75,"Feralas"),
	dock(1,-4228.31,3286.63,11.00,"Feathermoon Stronghold"),
}
tr[11167].vessel, tr[11167].side, tr[11167].docks = "boat", "Alliance", {
	dock(0,-3721.47,-582.10,5.25,"Menethil Harbor"),
	dock(0,-1088.61,-552.73,7.50,"Southshore Ferry"),
	dock(1,6419.22,819.08,6.25,"Auberdine"),
}
tr[11391].vessel, tr[11391].side, tr[11391].docks = "boat", "Both", {
	dock(1,-6931.60,-4936.78,5.75,"Steamwheedle Port"),
	dock(0,-8229.30,-5786.79,6.25,"Powderfuse Port"),
}
tr[11398].vessel, tr[11398].side, tr[11398].docks = "airship", "Alliance", {
	dock(0,533.80,423.21,110.25,"Dalaran"),
	dock(2991,1856.90,576.95,645.31,"Valanaar Skydocks"),
}
tr[11457].vessel, tr[11457].side, tr[11457].docks = "airship", "Horde", {
	dock(1,-794.03,372.52,190.25,"Thunder Bluff"),
	dock(2991,1961.98,1001.91,663.50,"Valanaar Skydocks"),
}
tr[11616].vessel, tr[11616].side, tr[11616].docks = "boat", "Alliance", {
	dock(1,6543.28,929.24,7.75,"Auberdine"),
	dock(0,-8647.46,1332.44,5.75,"Stormwind Harbor"),
}

-- Estimated ranking seconds (expected half-cycle wait + per-leg sailing + intermediate stop waits)
-- for unmeasured N-stop transport loops when tr.times is absent (WoW vessels cruise at 30 yd/s).
local VESSEL_SPEED = 30.0
function T.TransportEstimate(id, fromStop, toStop)
	local tr = D.transports and D.transports[id]
	local stops = tr and tr.stops
	if not stops or #stops < 2 or fromStop == toStop then return 0 end
	local n = #stops
	local loopSec = 0
	for k = 1, n do
		loopSec = loopSec + (stops[k].nextYards or 0) / VESSEL_SPEED + (stops[k].wait or 60)
	end
	local rideSec, cur = 0, fromStop
	for _ = 1, n do
		rideSec = rideSec + (stops[cur].nextYards or 0) / VESSEL_SPEED
		cur = cur % n + 1
		if cur == toStop then break end
		rideSec = rideSec + (stops[cur].wait or 0)
	end
	return loopSec * 0.5 + rideSec
end

-- Expected wait + ride seconds of a periodic lift or tram from TransportAnimation's period (ms) and frames.
-- A single car departs once per period (mean wait period/2); twin counterweighted cars/tracks halve the interval.
function T.LiftSeconds(id, cars)
	local lf = D.lifts and D.lifts[id]
	if not lf then return 0 end
	local f = lf.frames
	if #f < 4 then return 0 end
	local x0, y0, z0 = f[2], f[3], f[4]
	local dmax = 0
	for i = 1, #f, 4 do
		local dx, dy, dz = f[i + 1] - x0, f[i + 2] - y0, f[i + 3] - z0
		local d = math.sqrt(dx * dx + dy * dy + dz * dz)
		if d > dmax then dmax = d end
	end
	local eps = 0.5
	local ride = lf.period / 2000
	local lastLow, lastHigh
	for i = 1, #f, 4 do
		local t = f[i]
		local dx, dy, dz = f[i + 1] - x0, f[i + 2] - y0, f[i + 3] - z0
		local d = math.sqrt(dx * dx + dy * dy + dz * dz)
		if d <= eps then
			if lastHigh then
				local dt = (t - lastHigh) / 1000
				if dt > 0 and dt < ride then ride = dt end
				lastHigh = nil
			end
			lastLow = t
		elseif d >= dmax - eps then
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

-- Outdoor WMO thresholds. Map.csv corpse markers can be behind
-- collision (Wailing Caverns) or below the doorway (Maraudon).
local function threshold(id, x, y, z)
	local e = D.entrances[id]
	if e then e.x, e.y, e.z = x, y, z end
end
threshold(43, -747.11479, -2213.62102, 14.95961) -- WMO 109550, portal 3
threshold(129, -4661.58434, -2530.36567, 81.97356) -- WMO 109496, portal 1
threshold(349, -1422.71004, 2936.17339, 135.23324) -- WMO 109381, portal 0

-- Each surveyed segment lies in one convex polygon. The measured
-- floor at either end can differ from the triangle fan.
D.surveys = {
	{stops={dock(0,-5424.91,-2928.01,347.44), D.nodes[8]}},
	{stops={dock(0,-8363.61,-2738.35,185.36), D.nodes[71]}},
	{stops={dock(0,-6551.59,-1169.27,309.26), D.nodes[74]}},
	{stops={dock(0,3000.71,-3052.1,116.47), D.nodes[84]}},
	{stops={dock(1,-747,-2221,17.2531), D.entrances[43]}},
	{stops={dock(1,7788.25,-2403.25,489.71906), D.nodes[63]}},
}

-- Surveyed ground missing a mesh connection. test_passages.py checks the
-- swept body against client collision throughout each crossing.
D.passages = {
	{ halfWidth=1.5, stops={dock(1,1898.86960733,-4601.02941492,33.894),
		dock(1,1897.72278654,-4610.96827035,33.894)} },
	-- Thunder Bluff: level doorway to the inner spiral, then the incline.
	{ halfWidth=.5, riseFrom=4.25, stops={dock(1,-1196.25,21.5,164.852),
		dock(1,-1191.25,29.75,168.319)} },
	-- Menethil Harbor south pier seam (Theramore boat dock).
	{ halfWidth=.5, stops={dock(0,-3884.5,-659.5,8.163),
		dock(0,-3884.5,-660.0,8.154)} },
	-- Feathermoon Stronghold pier ramp seam (t303 ferry dock).
	{ halfWidth=.25, stops={dock(1,-4365.1,3292.5,16.500),
		dock(1,-4366.5,3292.5,15.828)} },
	-- Thunder Bluff Skycutter landing deck seam (t11457 Zephras Isle airship).
	{ halfWidth=.5, stops={dock(1,-754.60,388.14,190.016),
		dock(1,-753.55,388.62,190.016)} },
	-- Orgrimmar Valley of Honor bridge seam (reconnects 1,493-polygon Valley of Honor district c202421 to c141).
	{ halfWidth=.5, stops={dock(1,1896.0,-4607.0,33.89),
		dock(1,1896.0,-4612.0,33.89)} },
	-- Timbermaw Hold, between Felwood, Moonglade and Winterspring.
	{ halfWidth=.05, stops={dock(1,7030,-2114,608.0959), dock(1,7030,-2115,608.362)} },
	{ halfWidth=.25, stops={dock(1,6918.25,-2280.5,590.0753), dock(1,6917,-2280.5,590.1477)} },
	-- Both mouths of the Darkwhisper Gorge tunnel into Hyjal.
	{ halfWidth=.1, stops={dock(1,4734.75,-4659.75,877.4836), dock(1,4734.25,-4659.75,877.5074)} },
	{ halfWidth=.25, stops={dock(1,4662,-4663,881.3362), dock(1,4661.75,-4663,881.3958)} },
	-- Blackrock Spire.
	{ halfWidth=.25, stops={dock(0,-7547.75,-1229.75,285.5094), dock(0,-7548.25,-1229.75,285.5002)} },
	-- Maraudon.
	{ halfWidth=.5, stops={dock(1,-1422.7,2929.75,136.0412), dock(1,-1422.7,2929.5,136.0773)} },
	-- Razorfen Downs.
	{ halfWidth=.25, stops={dock(1,-4703.25,-2360.25,88.7719), dock(1,-4703.75,-2360.25,88.7749)} },
	{ halfWidth=.1, stops={dock(1,-4639.75,-2378.5,86.7323), dock(1,-4641.75,-2378.5,86.6751)} },
	-- Ironforge bank and Darnassus auction house and tailoring shop.
	{ halfWidth=.05, stops={dock(0,-4908.25,-977.5,501.44031), dock(0,-4908,-977.5,501.44031)} },
	{ halfWidth=.05, stops={dock(1,9862.75,2319.25,1321.5875), dock(1,9862.75,2319,1321.5875)} },
	{ halfWidth=.05, stops={dock(1,10077.5,2290.75,1331.80135), dock(1,10077.5,2291,1331.69916)} },
	-- Bloodvenom bridge. The broken deck spans harmful liquid.
	{ motion="leap", halfWidth=.1, stops={
		dock(1,5252.75,-326,318.64177), dock(1,5250,-323.625,317.86058)} },
}

-- Two-stop transfers use the same graph edge in both directions.
local function lift(id, cars, a, b) return { kind = "lift", anim = id, seconds = T.LiftSeconds(id, cars), stops = { a, b } } end
D.transfers = {
	-- AreaTrigger 542 and 527. Instant transfer, excluding client load time.
	[542] = { kind = "portal", seconds = 0, stops = {
		dock(1, 8799.41, 969.787, 30.3393, "Rut'theran Village"),
		dock(1, 9947.48, 2630.04, 1318.5987, "Darnassus"),
	} },
	[20649] = lift(20649, 1, dock(0, 1596.09, 282.81, 55.50, "Ruins of Lordaeron"), dock(0, 1594.70, 291.75, -41.25, "Undercity")),
	[20652] = lift(20652, 1, dock(0, 1595.31, 197.92, 55.50, "Ruins of Lordaeron"), dock(0, 1593.49, 188.80, -41.25, "Undercity")),
	[20655] = lift(20655, 1, dock(0, 1553.39, 240.63, 55.50, "Ruins of Lordaeron"), dock(0, 1544.44, 241.58, -41.25, "Undercity")),
	[4171]  = lift(4171,  2, dock(1, -1306.35, 172.92, 130.50, "Thunder Bluff"),   dock(1, -1309.38, 173.18, 69.00, "Mulgore")),
	[47296] = lift(47296, 2, dock(1, -1039.15, -23.61, 140.96, "Thunder Bluff"),   dock(1, -1039.90, -24.79, 70.30, "Mulgore")),
	[11899] = lift(11899, 2, dock(1, -4660.73, -1852.71, 85.70, "The Barrens"),    dock(1, -4664.24, -1834.90, -43.33, "Thousand Needles")),
	-- Gnomeregan outer entrance elevator (Map 0, Dun Morogh -> Hall of Gears underground cavern, dz=100.1 yd).
	[80023] = lift(80023, 1, dock(0, -5172.0, 648.0, 349.00, "Dun Morogh"), dock(0, -5172.0, 648.0, 248.60, "Gnomeregan")),
	-- Deeprun Tram (Map 369): two counterweighted 3-car tracks (176080..176085, 143.3s period, 58.6s ride) + ~25s station portal walks.
	[176080] = { kind = "lift", anim = 176080, tram = true, side = "Alliance", seconds = T.LiftSeconds(176080, 2) + 25, stops = {
		dock(0, -8351.56, 520.83, 92.00, "Stormwind"),
		dock(0, -4838.63, -1323.44, 502.00, "Ironforge"),
	} },
}

-- Verified CASC/AreaTrigger floor heights for multi-floor dungeon entrances (Map.csv Corpse_0/1 omits Z).
local entranceZ = {
	[33]  = 77.0,   -- Shadowfang Keep
	[34]  = 87.5,   -- Stormwind Stockade
	[47]  = 84.5,   -- Razorfen Kraul
	[48]  = 146.9,  -- Blackfathom Deeps
	[70]  = 209.8,  -- Uldaman
	[90]  = 257.7,  -- Gnomeregan (Hall of Gears underground via elevator 80023)
	[109] = 22.1,   -- Sunken Temple
	[189] = 161.0,  -- Scarlet Monastery
	[209] = 9.1,    -- Zul'Farrak
	[229] = 285.7461, -- Blackrock Spire
	[230] = 167.4,  -- Blackrock Depths
	[289] = 90.8,   -- Scholomance
	[309] = 92.5,   -- Zul'Gurub
	[329] = 144.3,  -- Stratholme
	[389] = -18.8,  -- Ragefire Chasm
	[409] = 181.2,  -- Molten Core
	[469] = 288.4,  -- Blackwing Lair
}
for mid, z in pairs(entranceZ) do
	if D.entrances and D.entrances[mid] then D.entrances[mid].z = z end
end

local function dist(a, b)
	return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
end

local function first(f) return { f.track[1], f.track[2], f.track[3] } end
local function last(f) local t = f.track; local n = #t return { t[n - 2], t[n - 1], t[n] } end

-- EG Link d74e924305bd, build 1.60.1.71309. Recorded elapsed intervals
-- can begin late. Keep the measured lower bounds that exceed joined-track
-- estimates, keyed by the complete flight. No inference about individual arcs.
local elapsed = {
	["2-5-3276"]=245, ["4-5-3276"]=262, ["20-56-3203"]=375, ["22-40-79"]=397,
	["23-25-30"]=295, ["23-25-30-40-79"]=494, ["48-25-80"]=293,
	["55-23-44"]=316, ["55-23-44-53"]=536, ["69-48-25-30-40"]=726,
	["69-48-25-42"]=700, ["69-48-25-55"]=612, ["77-25-80"]=131,
	["80-25-23"]=210, ["80-25-42"]=320, ["80-25-48"]=322,
	["80-25-44-53"]=465, ["80-25-55"]=231, ["80-25-77"]=159,
}

function T.FlightSeconds(from, hops)
	local seconds, yards, prev, at = 0, 0, nil, from
	for _, to in ipairs(hops) do
		local f = D.flights[at] and D.flights[at][to]
		if not f then return nil end
		seconds = seconds + (f.seconds or f.yards / D.speed)
		yards = yards and not f.seconds and yards + f.yards or nil
		if prev and not prev.seconds and not f.seconds then
			-- the joint at `at`: the node's own point is not flown
			local cut = math.max(0, dist(prev.penult, last(prev)) + dist(first(f), f.second) - dist(prev.penult, f.second))
			seconds, yards = seconds - cut / D.speed, yards and yards - cut
		end
		prev, at = f, to
	end
	local observed = #hops>1 and elapsed[from.."-"..table.concat(hops,"-")]
	return math.max(seconds,observed or 0), yards
end

-- Settle equal distances by node ID.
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
