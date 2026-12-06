-- The planner (player/research/own-navigation-plan-2026-12-05.md, stage 5): the fastest way between two
-- places in seconds, over walking, flights, boats' and zeppelins' courses, the Hearthstone and the like,
-- and dungeon entrances. Pure: no game calls, the caller gives what the game says (tools/test_plan.py
-- holds it under Lua 5.1). A search in steps, run by the caller's background slices.
--
-- A place: { c, x, y }: c the continent or instance map UnitPosition says, x north and y west in yards.
-- T.Walk(from, places) -> { [i] = seconds }: walking from from to each of places (all on from's c; a
--   missing one has no way), one search for them all, answered at once. It is the walking maps' step
--   search (stage 4); until it is there T.Walk is nil and no way is found.
-- T.Plan(from, to, now, knows, jumps) -> a job: job.Step(more) settles places while more() and is true
--   when done; then job.legs is the way, nil when none was found: { { kind, to (place), at (seconds
--   from now it ends), node, hops, transport, jump } ... }, kind one of
--     walk    to the place
--     flight  from the master at the place before to the node (node, hops: WC.Travel.FlightsFrom's)
--     ride    a boat or zeppelin (transport) from its stop to the place, the wait for it included
--     jump    jumps[jump] from the start: { to = place, seconds } (the Hearthstone: its cast, cooldown)
--     enter   into an instance at its entrance, or out of it to its entrance: its inside is not
--             counted, the same for every way in, so it never changes which way is fastest
--   now the server's seconds (a boat's departures), knows(node) whether the character knows the node.
-- A boat's or zeppelin's leg is planned only once its timetable is measured (transports[id].times:
-- period, phase (the server's seconds a cycle began), leave (each stop's leaving, seconds into a
-- cycle); Harvest's rides); a lift only once its place is (the server's). Until then neither is a way.
local T = WC.Travel
local D = T.Data

local function place(e) return { c = e.c, x = e.x, y = e.y } end

function T.Plan(from, to, now, knows, jumps)
	local out, inn = D.entrances[from.c], D.entrances[to.c]
	if from.c == to.c then out, inn = nil, nil end
	local places = { out and place(out) or from, inn and place(inn) or to }
	local GOAL = 2
	for n, e in pairs(D.nodes) do
		if knows(n) then
			local p = place(e)
			p.node = n
			places[#places + 1] = p
		end
	end
	for id, tr in pairs(D.transports) do
		if tr.times then
			for k, s in ipairs(tr.stops) do
				local p = place(s)
				p.transport, p.stop = id, k
				places[#places + 1] = p
			end
		end
	end
	local at, leg, done = { [1] = 0 }, {}, {}
	local job = {}

	local function reach(j, t, l)
		if not done[j] and (not at[j] or t < at[j]) then
			at[j], leg[j] = t, l
		end
	end
	local function walks(i, t)
		if not T.Walk then return end
		local list, index = {}, {}
		for j, p in ipairs(places) do
			if j ~= i and not done[j] and p.c == places[i].c then
				list[#list + 1], index[#list + 1] = p, j
			end
		end
		for k, s in pairs(T.Walk(places[i], list)) do
			reach(index[k], t + s, { kind = "walk", from = i })
		end
	end
	local function flights(i, t)
		local n = places[i].node
		if not n then return end
		local fl = T.FlightsFrom(n, knows)
		for j, p in ipairs(places) do
			local f = p.node and fl[p.node]
			if f and f.seconds then reach(j, t + f.seconds, { kind = "flight", from = i, node = p.node, hops = f.hops }) end
		end
	end
	local function rides(i, t)
		local id, k = places[i].transport, places[i].stop
		if not id then return end
		local tr = D.transports[id]
		local w = tr.times
		local base = w.phase + w.leave[k]
		local leaves = base + math.ceil((now + t - base) / w.period) * w.period
		for j, p in ipairs(places) do
			if p.transport == id and j ~= i then
				local arrive = w.leave[p.stop] - tr.stops[p.stop].wait
				reach(j, leaves + (arrive - w.leave[k]) % w.period - now, { kind = "ride", from = i, transport = id })
			end
		end
	end
	local function hops(t)
		for n, jp in ipairs(jumps or {}) do
			places[#places + 1] = jp.to
			reach(#places, t + jp.seconds, { kind = "jump", from = 1, jump = n })
		end
	end

	function job.Step(more)
		while more() do
			local i, t
			for j, v in pairs(at) do
				if not done[j] and (not t or v < t or (v == t and j < i)) then i, t = j, v end
			end
			if not i then return true end
			done[i] = true
			if i == GOAL then
				local legs, j = {}, GOAL
				while j ~= 1 do
					local l = leg[j]
					table.insert(legs, 1, { kind = l.kind, to = places[j], at = at[j], node = l.node, hops = l.hops,
						transport = l.transport, jump = l.jump })
					j = l.from
				end
				if out then table.insert(legs, 1, { kind = "enter", to = places[1], at = 0 }) end
				if inn then legs[#legs + 1] = { kind = "enter", to = to, at = at[GOAL] } end
				job.legs = legs
				return true
			end
			if i == 1 then hops(t) end
			walks(i, t)
			flights(i, t)
			rides(i, t)
		end
		return false
	end
	return job
end
