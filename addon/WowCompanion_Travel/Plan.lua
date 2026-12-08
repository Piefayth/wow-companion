-- Plan over standable shores, known flight masters and directed walks (Walk.lua).
-- Choose the closest reachable endpoint. For the same endpoint prefer a fully timed
-- itinerary; with an unmeasured crossing compare only seconds spent walking and flying.
-- That score is not an arrival time. A measured ride uses its timetable; an untimed
-- one has no at, nor does anything after it. Only docks supported by observed service
-- for this faction participate; the vehicle path origin is never a boarding surface.
-- Searches run in background slices and reuse fixed walks across both graphs and replans.
local T = WC.Travel
local D = T.Data

-- Fixed walks share a key only for the same endpoints, including floor; the approach can change under one aim.
local function place(e, key) return { c=e.c, x=e.x, y=e.y, z=e.z,
	key=("%s:%d/%.17g/%.17g/%s"):format(key,e.c,e.x,e.y,e.z and ("%.17g"):format(e.z) or "-") } end

function T.RideArrival(from, to, time)
	local tr = D.transports[from.transport]
	local w, k = tr.times, from.stop
	local base = w.phase + w.leave[k]
	local leaves = base + math.ceil((time - base) / w.period) * w.period
	return leaves + (w.leave[to.stop] - tr.stops[to.stop].wait - w.leave[k]) % w.period
end

local function search(from, to, now, knows, speeds, kept, side, untimed, incumbent, jumps)
	local inn = from.c ~= to.c and D.entrances[to.c]
	local speed = ("%.17g/%.17g"):format(speeds.run,speeds.swim)

	local slot = untimed and "all" or "measured"
	kept[slot] = kept[slot] or {}
	local memo = kept[slot]
	if kept.speed ~= speed then
		kept.speed, kept.walks = speed, {}
	end
	kept = kept.walks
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
		if tr.docks and (tr.side and tr.side == side or tr.side == "Both" and (side == "Horde" or side == "Alliance")) then
			if tr.times then job.scheduled = true elseif not untimed then job.unmeasured = true end
			for k, s in ipairs((tr.times or untimed) and tr.docks or {}) do
				local p = place(s, "t" .. id .. "." .. k)
				p.transport, p.stop, p.name = id, k, s.name
				places[#places + 1] = p
			end
		end
	end
	for k, jp in ipairs(jumps or {}) do
		if jp.c and jp.x and jp.y then
			local p = place(jp, "j" .. k)
			p.jump, p.jumpIndex, p.name = jp, k, jp.name
			places[#places + 1] = p
		end
	end
	-- A place's index breaks ties below. Give it the same index for every ordering of the data.
	table.sort(places, function(a, b)
		if a.node and b.node then return a.node < b.node end
		if a.node or b.node then return a.node ~= nil end
		if a.transport and b.transport then
			if a.transport ~= b.transport then return a.transport < b.transport end
			return a.stop < b.stop
		end
		if a.transport or b.transport then return a.transport ~= nil end
		return (a.jumpIndex or 0) < (b.jumpIndex or 0)
	end)
	table.insert(places, 1, inn and place(inn, "in") or place(to, "to"))
	table.insert(places, 1, from)
	-- A place is come to in one of two ways, each settled on its own (a state: the place's index, or N more on
	-- foot): on foot it has walks from it no more, so a way on foot there never hides a later one by air or water
	-- that may walk on (with walks that never come out faster through a place on the way, the walk from the start
	-- is always that one; T.Walk's are such but for its straightening, so the planner does not lean on it).
	local N = #places
	local function placeOf(s) return s > N and s - N or s end
	local cost, leg, done = { [1] = 0 }, {}, {}
	local open = {} -- the walks not yet walked: { from, to (places; from a state of its own), t (from's), bound }
	local fastest = math.max(speeds.run, speeds.swim)

	local h, used, flight = { [GOAL] = 0 }, {}, {}
	local function straight(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) / fastest
	end
	local function flightsOf(i)
		local n = places[i].node
		if n and not flight[i] then flight[i] = T.FlightsFrom(n, knows) end
		return flight[i]
	end
	local coarseToGoal, coarseReady
	local function prepare(more)
		if not coarseReady then
			if T.WalkMaps and T.WalkMaps(places[GOAL].c) == true then return false end
			coarseReady = true
			if T.FindMany then
				coarseToGoal = T.FindMany(places[GOAL].c, places[GOAL], places, speeds)
			end
		end
		while more() do
			local j, best
			for i, v in pairs(h) do
				if not used[i] and (not best or v < best) then j, best = i, v end
			end
			if not j then return true end
			used[j] = true
			local b = places[j]
			for i, a in ipairs(places) do
				if not used[i] then
					local fl = b.node and flightsOf(i)
					local f = fl and fl[b.node]
					local walkEst = a.c == b.c and straight(a, b) or math.huge
					if j == GOAL and coarseToGoal and coarseToGoal[i] and walkEst < math.huge then
						walkEst = math.max(walkEst, coarseToGoal[i])
					end
					local t = math.min(walkEst,
						f and f.seconds or math.huge, a.transport and a.transport == b.transport and 0 or math.huge,
						i == 1 and b.jump and ((b.jump.ready or 0) + (b.jump.cast or 10)) or math.huge)
					if best + t < (h[i] or math.huge) then h[i] = best + t end
				end
			end
		end
	end

	local function reach(s, t, l)
		if not done[s] and (not cost[s] or t < cost[s]) then
			cost[s], leg[s] = t, l
		end
	end
	-- a walk is to the place's state on foot, wanted while neither of its states is settled (one settled
	-- before is as soon and may do more)
	local function wanted(j) return not done[j] and not done[j + N] end
	local function walks(i, t)
		local a = places[i]
		for j, p in ipairs(places) do
			if h[j] and j ~= i and wanted(j) and p.c == a.c then
				open[#open + 1] = { from = i, to = j, t = t, bound = t + straight(a,p) + h[j] }
			end
		end
	end
	local function flights(s, i, t)
		local n = places[i].node
		if not n then return end
		local fl = flightsOf(i)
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
				local score = untimed and t or T.RideArrival(places[i], p, now + t) - now
				reach(j, score, { kind = "ride", from = s, transport = id })
			end
		end
	end

	local pin = places[GOAL]
	local resolve = T.Approach(places, flightsOf, memo)
	local checkMaps = from.c ~= pin.c
	function job.Step(more)
		if checkMaps then
			if not prepare(more) then return false end
			if not h[1] then return true end
			checkMaps=false
		end
		if resolve then
			local done, goal, why = resolve(more)
			if not done then return false end
			if not goal then job.reason = why; return true end
			if incumbent and (goal.x-pin.x)^2+(goal.y-pin.y)^2 >= incumbent then return true end
			places[GOAL], resolve = goal, nil
			if used and used[GOAL] then
				if goal.x==pin.x and goal.y==pin.y then used=nil
				else h,used={[GOAL]=0},{} end
			end
		end
		if used then
			if not prepare(more) then return false end
			used = nil
		end
		while more() do
			local s, t, score
			for j, v in pairs(cost) do
				local remain = h[placeOf(j)]
				if remain and not done[j] then
					local bound = v + remain
					if not score or bound < score or (bound == score and j < s) then s, t, score = j, v, bound end
				end
			end
			-- Price the least open walk when its bound beats every reached state.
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
			if w and (not score or w.bound < score) then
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
				if not w.job.Step(more) then
					if w.job.bound then w.bound = math.max(w.bound, w.t + w.job.bound + h[w.to]) end
					return false
				end
				table.remove(open, wk)
				if w.job.seconds then
					reach(w.to + N, w.t + w.job.seconds, { kind = "walk", from = w.from, seconds = w.job.seconds, path = w.job.path })
				end
			else
				if not s then return true end
				done[s] = true
				local i = placeOf(s)
				if i == GOAL then
					local legs, j = {}, s
					while j ~= 1 do
						local l = leg[j]
						table.insert(legs, 1, { kind = l.kind, to = places[placeOf(j)], node = l.node, name = l.name,
							hops = l.hops, seconds = l.seconds, transport = l.transport, path = l.path, wait = l.wait, icon = l.icon })
						j = l.from
					end
					if places[GOAL].key ~= pin.key then legs[#legs+1] = {kind="bearing", to=pin}
					elseif inn then legs[#legs + 1] = { kind = "enter", to = to } end
					local elapsed = 0
					for k,l in ipairs(legs) do
						if l.kind == "ride" then
							if elapsed and D.transports[l.transport].times then
								elapsed = T.RideArrival(legs[k-1].to,l.to,now+elapsed)-now
							else elapsed = nil end
						elseif l.kind == "bearing" then elapsed = nil
						elseif elapsed then elapsed = elapsed + (l.seconds or 0) end
						l.at = elapsed
					end
					job.legs = legs
					return true
				end
				-- The settled arrival can do everything the foot state can, at no greater cost.
				if s == i or not done[i] then
					if s == i then walks(i, t) end
					if s == 1 then
						for j, p in ipairs(places) do
							if p.jump and h[j] then
								local wait = p.jump.ready or 0
								local cast = p.jump.cast or 10
								reach(j, t + wait + cast, { kind = "jump", from = 1, name = p.jump.name, icon = p.jump.icon, seconds = wait + cast, wait = wait > 0 and wait or nil })
							end
						end
					end
					flights(s, i, t)
					rides(s, i, t)
				end
			end
		end
		return false
	end
	return job
end

function T.Plan(from,to,now,knows,speeds,kept,side,jumps)
	kept = kept or {}
	local function pass(all,gap) return search(from,to,now,knows,speeds,kept,side,all,gap,jumps) end
	local current = pass(false)
	local job = {scheduled=current.scheduled}
	function job.Step(more)
		if not current.Step(more) then return false end
		local legs = current.legs
		if legs then job.legs = legs end
		if current.unmeasured and not current.reason then
			local last = legs and legs[#legs]
			if not last or last.kind == "bearing" and not legs[#legs-1].to.closest then
				local edge = last and legs[#legs-1].to
				current = pass(true,edge and (edge.x-last.to.x)^2+(edge.y-last.to.y)^2)
				return false
			end
		end
		if not job.legs then
			job.reason = current.reason or (from.c ~= (D.entrances[to.c] or to).c and "no verified crossing route" or nil)
		end
		return true
	end
	return job
end
