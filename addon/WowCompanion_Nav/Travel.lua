-- Our own navigation's travel facts (player/research/own-navigation-plan-2026-12-05.md): the client's
-- flight masters' nodes, flight paths, boats' and zeppelins' courses, lifts and dungeon entrances
-- (TravelData.lua, written by tools/nav/travel.py from the client's own tables), and the rules a
-- flight follows. Pure: no game calls (tools/test_travel.py holds it under Lua 5.1 against EG Link's
-- timed flights and routes).
--
-- WowCompanionNavData:
--   nodes[id]       { c (continent), x, y, z (world yards), side ("A", "H", "B" both; nil a transport's
--                   node, where no master stands), name (the client's English) }
--   flights[a][b]   the path a master at a flies to b: { yards (its track's length), cost (copper, before
--                   standing), seconds and players (EG Link's players' most often timed seconds flying it
--                   direct, and how many players' files timed it: CC BY 4.0, LICENSE-DATA.txt), second, penult ({ x, y, z }: its second and next to last points), track
--                   ({ x, y, z, ... }: for drawing, within 5 yd of its points, its ends whole) }
--   transports[id]  a boat's or zeppelin's loop (TaxiPath id): legs ({ c, yards, points }, a leg a
--                   continent), stops ({ c, x, y, z, wait }: where it waits, wait seconds). Its speed,
--                   so its period, is the server's: measured by Harvest's rides
--   lifts[id]       a lift's or the tram's cycle (TransportAnimation's TransportID): period (ms), frames
--                   ({ ms, dx, dy, dz, ... } from its place); its place is the server's
--   entrances[map]  an instance's entrance outside: { c, x, y, name }, where a ghost walks to
--
-- A flight, measured (2026-12-05):
--   - speed: SPEED yards a second along the track. EG Link's 132 timed direct flights against their
--     tracks' lengths: 29.96 (p10 29.86, p90 30.04), 127 within half a second of length / 29.96. The
--     other 5 are flown faster than their client tracks by every player who timed them (The Sepulcher
--     and Tarren Mill both ways, 74 s against 96 and 100; Undercity to Kargath, 336 against 495;
--     Everlook and the Tainted Foothills both ways, 80 against 133): the server flies another track. So
--     a leg players timed is their seconds, and a track's length / SPEED only a leg nobody timed.
--   - through a node: the server joins the two paths without the node's own point, flying from the
--     first path's next to last point to the second path's second (EG Link's consistent multi-hop
--     flights: median 0.37 s off, mean 0.62; the summed tracks were 0.76 s long, dropping two points
--     each side 0.56 s short; with players' timed legs in place of tracks, median 0.77 s). A recorded time shorter than this by much (14 of EG Link's 71 timed
--     multi-hop flights, all from one or two players) is a timing begun late; none is longer.
--   - which hops: the shortest by the tracks' yards over the nodes the character knows. EG Link's 394
--     recorded multi-hop routes: 388 are, given the nodes each player knew; the 6 that are not all
--     fly Thunder Bluff (22) to the Crossroads (25) through Camp Taurajo (77), though the client holds
--     the direct path and EG Link's players fly it direct (159 s) when the Crossroads is the end.
--     Harvest's flight records (the game's own hops at each flight map) settle it.
--   T.Flight(from, to, knows) -> seconds, hops ({ node, ..., to }), yards; nil when no way.
--       knows(node) -> whether the character knows it (nil: every master's node of from's side)
--   T.FlightSeconds(from, hops) -> the seconds of flying from from through hops
local D = WowCompanionNavData
local T = { Data = D, SPEED = 29.96 }
WC.Travel = T

local function dist(a, b)
	return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
end

local function first(f) return { f.track[1], f.track[2], f.track[3] } end
local function last(f) local t = f.track; local n = #t return { t[n - 2], t[n - 1], t[n] } end

function T.FlightSeconds(from, hops)
	local yards, seconds, prev, at = 0, 0, nil, from
	for _, to in ipairs(hops) do
		local f = D.flights[at] and D.flights[at][to]
		if not f then return nil end
		yards = yards + f.yards
		seconds = seconds + (f.seconds or f.yards / T.SPEED)
		if prev then
			-- the joint at `at`: the node's own point is not flown
			local cut = dist(prev.penult, last(prev)) + dist(first(f), f.second) - dist(prev.penult, f.second)
			yards, seconds = yards - cut, seconds - cut / T.SPEED
		end
		prev, at = f, to
	end
	return seconds, yards
end

function T.Flight(from, to, knows)
	local side = D.nodes[from] and D.nodes[from].side
	if not side then return nil end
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
		if not at or at == to then break end
		done[at] = true
		for b, f in pairs(D.flights[at] or {}) do
			if (b == to or knows(b)) and not done[b] and (not best[b] or d + f.yards < best[b]) then
				best[b], prev[b] = d + f.yards, at
			end
		end
	end
	if not best[to] or from == to then return nil end
	local hops, n = {}, to
	while n ~= from do
		table.insert(hops, 1, n)
		n = prev[n]
	end
	local seconds, yards = T.FlightSeconds(from, hops)
	return seconds, hops, yards
end
