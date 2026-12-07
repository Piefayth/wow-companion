-- The planner (player/research/own-navigation-plan-2026-12-05.md, stage 5): the fastest way between two
-- places in seconds, over walking, flights, boats' and zeppelins' courses and dungeon entrances. Pure: no game calls, the caller gives what the game says (tools/test_plan.py
-- holds it under Lua 5.1). A search in steps, run by the caller's background slices.
--
-- A place: { c, x, y, z }: c the continent or instance map UnitPosition says, x north and y west in yards,
-- z the height where known.
-- Walking is T.Walk's (Walk.lua: a job over the walking maps), asked only for a walk that could still be
-- the fastest: each walk from a place settled waits at its lower bound, its straight line at the faster of
-- run and swim speed (no walk is shorter or faster), and is walked when that bound is the least still open; its seconds then
-- take its place. The bound never overstates, so the way found is the one every walk walked would give.
-- A way's walks each end where something is done (a flight, a ride, an entrance, the goal): no walk goes on
-- from a place come to on foot, the walk from where that walk began being the one walk between the two
-- (one on would be T.Walk's way again with a corner where nothing is done; in Orgrimmar, the walk from its
-- master to Durotar's coast was walked beside the player's own, 550 ms of the plan's 1,170, 2026-12-07).
-- The way found is the fastest of such ways, exactly: a place's two states, below.
-- A walk between two places that are not `from` (masters, stops, the goal) is the same whoever asks it:
-- kept (the caller's table, per aim) and walked once at given speeds, a walk left part done by a plan let
-- go going on where it stopped in the next; only the walks from `from` are walked again as the player moves.
-- T.Plan(from, to, now, knows, speeds, kept) -> a job: job.Step(more) settles places and walks while more() and
--   is true when done; then job.legs is the way, nil when none was found: { { kind, to (place), at
--   (seconds from now it ends), node, name, hops, seconds (flight's), transport, path } ... }, the first
--   always a walk (of 0 s from where the player stands at a master), kind one of
--     walk    to the place, path its corners (T.Walk's)
--     flight  from the master at the place before to the node (node, name its client name, hops:
--             WC.Travel.FlightsFrom's, seconds: its flight time)
--     ride    a boat or zeppelin (transport) from its stop to the place, the wait for it included
--     enter   into an instance at its entrance (entrances: one an instance, the client's): its inside is
--             not counted, the same for every way in, so it never changes which way is fastest
--   from a place in the world (the game gives none in an instance), now the server's seconds (a boat's
--   departures), knows(node) whether the character knows the node, speeds { run, swim } (GetUnitSpeed's).
--   kept: the walks between places other than from, a table the caller keeps for plans to the same goal
--   (nil: none kept).
--   job.scheduled is true when any transport has a measured timetable (so server time enters the plan).
--   Places are ordered deterministically (node ID, then transport ID and stop) and ties break by index.
-- A boat's or zeppelin's leg is planned only once its timetable is measured (transports[id].times:
-- period, phase (the server's seconds a cycle began), leave (each stop's leaving, seconds into a
-- cycle); Harvest's rides); a lift only once its place is (the server's). Until then neither is a way.
-- T.RideArrival(from, to, time) gives the absolute arrival for boarding at or after time.
local T = WC.Travel
local D = T.Data

-- key: the place's name among the kept walks' ends
local function place(e, key) return { c = e.c, x = e.x, y = e.y, z = e.z, key = key } end

function T.RideArrival(from, to, time)
	local tr = D.transports[from.transport]
	local w, k = tr.times, from.stop
	local base = w.phase + w.leave[k]
	local leaves = base + math.ceil((time - base) / w.period) * w.period
	return leaves + (w.leave[to.stop] - tr.stops[to.stop].wait - w.leave[k]) % w.period
end

function T.Plan(from, to, now, knows, speeds, kept)
	local inn = from.c ~= to.c and D.entrances[to.c]
	local speed = speeds.run .. "/" .. speeds.swim
	kept = kept or {}
	kept[speed] = kept[speed] or {}
	kept = kept[speed]
	local places = {}
	local job = {}
	local GOAL = 2
	for n, e in pairs(D.nodes) do
		if knows(n) then
			local p = place(e, "n" .. n)
			p.node = n
			places[#places + 1] = p
		end
	end
	for id, tr in pairs(D.transports) do
		if tr.times then
			job.scheduled = true
			for k, s in ipairs(tr.stops) do
				local p = place(s, "t" .. id .. "." .. k)
				p.transport, p.stop = id, k
				places[#places + 1] = p
			end
		end
	end
	-- A place's index breaks ties below. Give it the same index for every ordering of the data.
	table.sort(places, function(a, b)
		if a.node and b.node then return a.node < b.node end
		if a.node or b.node then return a.node ~= nil end
		if a.transport ~= b.transport then return a.transport < b.transport end
		return a.stop < b.stop
	end)
	table.insert(places, 1, inn and place(inn, "in") or place(to, "to"))
	table.insert(places, 1, from)
	-- A place is come to in one of two ways, each settled on its own (a state: the place's index, or N more on
	-- foot): on foot it has walks from it no more, so a way on foot there never hides a later one by air or water
	-- that may walk on (with walks that never come out faster through a place on the way, the walk from the start
	-- is always that one; T.Walk's are such but for its straightening, so the planner does not lean on it).
	local N = #places
	local function placeOf(s) return s > N and s - N or s end
	local at, leg, done = { [1] = 0 }, {}, {}
	local open = {} -- the walks not yet walked: { from, to (places; from a state of its own), t (from's), bound }
	local fastest = math.max(speeds.run, speeds.swim)

	local function reach(s, t, l)
		if not done[s] and (not at[s] or t < at[s]) then
			at[s], leg[s] = t, l
		end
	end
	-- a walk is to the place's state on foot, wanted while neither of its states is settled (one settled
	-- before is as soon and may do more)
	local function wanted(j) return not done[j] and not done[j + N] end
	local function walks(i, t)
		local a = places[i]
		for j, p in ipairs(places) do
			if j ~= i and wanted(j) and p.c == a.c then
				open[#open + 1] = { from = i, to = j, t = t, bound = t + math.sqrt((p.x - a.x) ^ 2 + (p.y - a.y) ^ 2) / fastest }
			end
		end
	end
	local function flights(s, i, t)
		local n = places[i].node
		if not n then return end
		local fl = T.FlightsFrom(n, knows)
		for j, p in ipairs(places) do
			local f = p.node and fl[p.node]
			if f and f.seconds then
				reach(j, t + f.seconds, { kind = "flight", from = s, node = p.node, name = D.nodes[p.node].name, hops = f.hops, seconds = f.seconds })
			end
		end
	end
	local function rides(s, i, t)
		local id = places[i].transport
		if not id then return end
		for j, p in ipairs(places) do
			if p.transport == id and j ~= i then
				reach(j, T.RideArrival(places[i], p, now + t) - now, { kind = "ride", from = s, transport = id })
			end
		end
	end

	function job.Step(more)
		while more() do
			local s, t
			for j, v in pairs(at) do
				if not done[j] and (not t or v < t or (v == t and j < s)) then s, t = j, v end
			end
			-- the least open walk, walked when it could still arrive sooner than every state reached
			local w, wk
			for k = #open, 1, -1 do
				local o = open[k]
				if not wanted(o.to) then
					table.remove(open, k)
					if wk and wk > k then wk = wk - 1 end
				elseif not w or o.bound < w.bound or (o.bound == w.bound and (o.from < w.from or (o.from == w.from and o.to < w.to))) then
					w, wk = o, k
				end
			end
			if w and (not t or w.bound < t) then
				if not w.job then
					local a, b = places[w.from], places[w.to]
					if w.from == 1 then
						w.job = T.Walk(a, b, speeds)
					else
						local key = a.key .. ">" .. b.key
						kept[key] = kept[key] or T.Walk(a, b, speeds)
						w.job = kept[key]
					end
				end
				if not w.job.Step(more) then return false end
				table.remove(open, wk)
				if w.job.seconds then
					reach(w.to + N, w.t + w.job.seconds, { kind = "walk", from = w.from, path = w.job.path })
				end
			else
				if not s then return true end
				done[s] = true
				local i = placeOf(s)
				if i == GOAL then
					local legs, j = {}, s
					while j ~= 1 do
						local l = leg[j]
						table.insert(legs, 1, { kind = l.kind, to = places[placeOf(j)], at = at[j], node = l.node, name = l.name,
							hops = l.hops, seconds = l.seconds, transport = l.transport, path = l.path })
						j = l.from
					end
					if inn then legs[#legs + 1] = { kind = "enter", to = to, at = at[s] } end
					job.legs = legs
					return true
				end
				-- on foot, after its other state: that one was as soon and did all this one would
				if s == i or not done[i] then
					if s == i then walks(i, t) end
					flights(s, i, t)
					rides(s, i, t)
				end
			end
		end
		return false
	end
	return job
end
