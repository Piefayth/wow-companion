-- Plan over standable shores, known flight masters (knows nil: none, e.g. as a ghost) and directed walks (Walk.lua).
-- Prefer the closest reachable endpoint, then a drop-free itinerary.
-- A ride is priced by T.TransportEstimate (Travel.lua), like any other leg. Only docks supported
-- by observed service for this faction participate.
-- Tighten the lower bounds on the best itinerary before pricing its last
-- unknown walk. Settle again after each change.
-- A plan answers legs, each with its seconds (a bearing's and an entrance's none), their score (legs.seconds) and the
-- place they end at (legs.goal, its key); legs that begin with a jump are given, once known, legs.rival: the score of
-- the fastest way to the same place that does not (nil: none). A destination over stacked decks with nothing to tell
-- them apart (decked, below) answers the legs its decks' ways share and a "split" leg naming the decks, never an arrival.
-- A trace, when the caller gives one (a table, and the clock it is timed by: ms), is filled as the plan goes: stages (ms of each:
-- "bound" the places' lower bounds, "approach" T.Approach, "walks" the walks' searches, "settle" the rest),
-- doing (the stage now), passes (the searches: a second over the graph with drops when the level one has no way,
-- one without jumps for the rival), walks ({ from, to (the
-- places' names: start, goal, entrance, near (the approach's point), n<node>, t<transport>.<stop>, j<jump>),
-- yards (straight), cpu, slices, expanded, seconds or reason, kept (walked by an earlier plan) }) and, while the plan steps,
-- the walking maps' reads (Walk.lua: loads, inflates, their ms, decodeMs).
local T = WC.Travel
local D = T.Data
local function doneStep() return true end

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

-- Cache by the complete geometric constraint. The caller's destination stays on the
-- itinerary even when an entrance or a boundary is the last routable point.
local function number(n) return n and ("%.17g"):format(n) or "-" end
local function evidence(p)
	local w = p.window or {}
	local visits = {}
	for i,v in ipairs(p.visits or {}) do
		visits[i] = table.concat({v.c,number(v.x),number(v.y),number(v.span)},",")
	end
	table.sort(visits)
	return table.concat({number(p.radius),number(w.x),number(w.y),number(w.span),number(w.entryX),
		number(w.entryY),number(w.node),table.concat(visits,";")}, "/")
end
local function place(e, id)
	local p = e.point
	local kind = p and (p.locationKind or not (p.npc or p.object or p.service) and "pin")
	return { c=e.c, x=e.x, y=e.y, z=e.z, ze=e.ze, a=e.a, p=e.p, dataset=e.dataset, id=id,
		locationKind=kind, interaction=e.interaction, radius=e.radius, window=e.window, visits=e.visits,
		key=table.concat({id, e.c, number(e.x), number(e.y), number(e.z), number(e.ze),
			e.a or "-", e.p or "-", tostring(e.dataset), tostring(e.interaction),evidence(e),kind or "-"}, "/") }
end

local function spend(trace, clock, stage, t0)
	local s = trace.stages
	s[stage] = (s[stage] or 0) + clock() - t0
end

local function ride(a, b)
	local id = a.transport
	if not id or id ~= b.transport then return end
	local docks = D.transports[id].docks
	if docks[a.stop] ~= docks[b.stop] then return T.TransportEstimate(id, a.stop, b.stop) end
end

local function search(from, to, knows, speeds, kept, side, jumps, trace, clock, policy, tracing)
	local inn = from.c ~= to.c and D.entrances[to.c]
	local speed = ("%.17g/%.17g"):format(speeds.run,speeds.swim)

	kept.approach = kept.approach or {}
	local memo = kept.approach
	if kept.speed ~= speed then
		kept.speed, kept.walks = speed, {}
	end
	kept = kept.walks
	local places = {}
	local job = {}
	local GOAL = 2
	if knows and not speeds.ghost then
		for n, e in pairs(D.nodes) do
			if knows(n) then
				local p = place(e, "n" .. n)
				p.node = n
				places[#places + 1] = p
			end
		end
	end
	for id, tr in pairs(D.transports) do
		if not speeds.ghost and tr.docks and (tr.side == side or tr.side == "Both" and (side == "Horde" or side == "Alliance")) then
			for k, s in ipairs(tr.docks) do
				local p = place(s, "t" .. id .. "." .. k)
				p.transport, p.stop, p.name = id, k, s.name
				places[#places + 1] = p
			end
		end
	end
	for id, lf in pairs(D.transfers or {}) do
		local okSide = not lf.side or lf.side == side or (lf.side == "Both" and (side == "Horde" or side == "Alliance"))
		if okSide and not (speeds.ghost and lf.tram) then
			for k, s in ipairs(lf.stops or {}) do
				local p = place(s, "l" .. id .. "." .. k)
				p.transfer, p.stop, p.name = id, k, s.name
				places[#places + 1] = p
			end
		end
	end
	for id, link in ipairs(D.passages or {}) do
		for k, s in ipairs(link.stops) do
			local p = place(s, "p" .. id .. "." .. k)
			p.passage, p.stop = id, k
			places[#places + 1] = p
		end
	end
	for k, jp in ipairs(not speeds.ghost and jumps or {}) do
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
		if a.transfer and b.transfer then
			if a.transfer ~= b.transfer then return a.transfer < b.transfer end
			return a.stop < b.stop
		end
		if a.transfer or b.transfer then return a.transfer ~= nil end
		if a.passage and b.passage then
			if a.passage ~= b.passage then return a.passage < b.passage end
			return a.stop < b.stop
		end
		if a.passage or b.passage then return a.passage ~= nil end
		return (a.jumpIndex or 0) < (b.jumpIndex or 0)
	end)
	table.insert(places, 1, inn and place(inn, "in" .. to.c) or place(to, "to"))
	table.insert(places, 1, from)
	-- A place is come to in one of two ways, each settled on its own (a state: the place's index, or N more on
	-- foot): on foot it has walks from it no more, so a way on foot there never hides a later one by air or water
	-- that may walk on (with walks that never come out faster through a place on the way, the walk from the start
	-- is always that one; T.Walk's are such but for its straightening, so the planner does not lean on it).
	local N = #places
	local function placeOf(s) return s > N and s - N or s end
	local cost, leg, done = { [1] = 0 }, {}, {}
	-- Only the small graph is speculative. A probe prices one directed walk on
	-- the best complete candidate. No unpriced walk can escape in the result.
	local priced, probe = {}, nil
	local fromSrc, fromOrder, goalSrc, closures = {}, {}, nil, {}
	local MAX_SOURCES = 4
	local function closeSources()
		for _, src in pairs(fromSrc) do src.Close() end
		if goalSrc then goalSrc.Close() end
		fromSrc, fromOrder, goalSrc, closures = nil, nil, nil, nil
	end
	local function getFromSrc(idx, a)
		local src = fromSrc[idx]
		if src then return src end
		if #fromOrder >= MAX_SOURCES then
			local evict = table.remove(fromOrder, 1)
			if fromSrc[evict] then fromSrc[evict].Close() fromSrc[evict] = nil end
		end
		-- Only the walk leaving the player needs steering data.
		src = T.WalkFrom(a, speeds, closures, policy, idx == 1 and {} or nil)
		fromSrc[idx] = src
		fromOrder[#fromOrder + 1] = idx
		return src
	end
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
	local flightAt = 1
	local function prepare(more)
		while flightAt <= N and more() do
			flightsOf(flightAt)
			T.Worked()
			flightAt = flightAt + 1
		end
		if flightAt <= N then return false end
		while more() do
			local j, best
			for i, v in pairs(h) do
				if not used[i] and (not best or v<best or v==best and i<j) then j,best=i,v end
			end
			if not j then return true end
			used[j] = true
			T.Worked()
			local b = places[j]
			for i, a in ipairs(places) do
				if not used[i] then
					local fl = b.node and flightsOf(i)
					local f = fl and fl[b.node]
					local walkEst = a.c == b.c and straight(a, b) or math.huge
					local t = math.min(walkEst,
						f and f.seconds or math.huge, ride(a, b) or math.huge,
						a.transfer and a.transfer == b.transfer and D.transfers[a.transfer].seconds or math.huge,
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
	local components
	local function linked(i,j)
		if not components then return true end
		local a,b = components[i],components[j]
		if not a or not b then return true end
		for c in pairs(a) do if b[c] then return true end end
	end
	local function walks(i, t)
		local a = places[i]
		local row = priced[i]
		if not row then row = {} priced[i] = row end
		for j, b in ipairs(places) do
			if h[j] and j ~= i and (not done[j] or leg[j] and leg[j].kind == "flight") and not done[j + N] and b.c == a.c and linked(i,j) then
				local edge = row[j]
				if not edge then
					edge = {kind="walk", from=i, dest=j, seconds=straight(a,b)}
					row[j] = edge
				end
				if edge.seconds then reach(j + N, t + edge.seconds, edge) end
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
		local a = places[i]
		if not a.transport then return end
		for j, p in ipairs(places) do
			local seconds = ride(a, p)
			if seconds then
				reach(j, t + seconds, { kind = "ride", from = s, transport = a.transport, seconds = seconds })
			end
		end
	end
	local function links(s, i, t)
		local a = places[i]
		if not (a.transfer or a.passage) then return end
		for j, p in ipairs(places) do
			if j ~= i and a.transfer and p.transfer == a.transfer then
				local link = D.transfers[a.transfer]
				reach(j, t + link.seconds, {kind=link.kind,from=s,transfer=a.transfer,name=p.name,seconds=link.seconds})
			elseif j ~= i and a.passage and p.passage == a.passage then
				local sec = math.sqrt((p.x-a.x)^2+(p.y-a.y)^2)/speeds.run
				reach(j,t+sec,{kind="passage",from=s,seconds=sec})
			end
		end
	end

	local pin = places[GOAL]
	local resolve = T.Approach(places, flightsOf, memo, policy)
	local checkMaps = from.c ~= pin.c
	local function name(i)
		local p = places[i]
		if i == 1 then return "start" end
		if p.node then return "n" .. p.node end
		if p.transport then return "t" .. p.transport .. "." .. p.stop end
		if p.transfer then return p.id end
		if p.passage then return p.id end
		if p.jump then return "j" .. p.jumpIndex end
		if not p.boundary then return inn and "entrance" or "goal" end
		return "near"
	end
	if trace then trace.passes = (trace.passes or 0) + 1 end
	local settleFrom -- the clock when the settling now under way began
	local function settled()
		if settleFrom then spend(trace, clock, "settle", settleFrom) settleFrom = nil end
	end
	function job.Step(more)
		if checkMaps then
			local t0 = clock and clock()
			if trace then trace.doing = "bound" end
			local ready = prepare(more)
			if clock then spend(trace, clock, "bound", t0) end
			if not ready then return false end
			if not h[1] then return true end
			checkMaps=false
			if not more() then return false end
		end
		if resolve then
			local t0 = clock and clock()
			if trace then trace.doing = "approach" end
			local done, goal, why, decks = resolve(more, tracing)
			if clock then spend(trace, clock, "approach", t0) end
			if not done then return false end
			if not goal then
				if why=="requires descent" then job.blocked=true else job.reason, job.decks = why, decks end
				return true
			end
			places[GOAL], resolve = goal, nil
			components = places.components
			if components and goal.boundary then components[GOAL] = nil end
			if used and used[GOAL] then
				if goal.x==pin.x and goal.y==pin.y then used=nil
				else h,used={[GOAL]=0},{} end
			end
			if not more() then return false end
		end
		if used then
			local t0 = clock and clock()
			if trace then trace.doing = "bound" end
			local ready = prepare(more)
			if clock then spend(trace, clock, "bound", t0) end
			if not ready then return false end
			used = nil
		end
		if clock then trace.doing, settleFrom = "settle", clock() end
		while more() do
			if probe then
				local w = probe
				if not w.walk then
					local a, b = places[w.from], places[w.dest]
					local was
					-- Carried transfers replan on landing. Passage exits need a forward corridor.
					local useGoal = T.WalkFrom and policy == "level" and w.dest == GOAL and w.from ~= 1
						and not a.passage and not b.boundary
					local function walkOf(boundOnly)
						if not T.WalkFrom then return T.Walk(a, b, speeds) end
						if useGoal then
							if not goalSrc then goalSrc = T.WalkFrom(b, speeds, closures, policy) end
							w.reversed = true
							return goalSrc.To(a, boundOnly, boundOnly and w.seconds)
						end
						local src = getFromSrc(w.from, a)
						return src.To(b, boundOnly, boundOnly and w.seconds)
					end
					if w.from ~= 1 then
						local key = policy .. a.key .. ">" .. b.key
						was = kept[key]
						if was and T.Dataset and (not was.endpoint or was.endpoint.dataset ~= T.Dataset(b.c)) then was = nil end
						w.key = key
					end
					if was then
						w.walk = was
						w.reversed = nil
					elseif T.WalkFrom and not w.bounded then
						w.bounding = true
						w.walk = walkOf(true)
					else
						w.walk = walkOf(false)
					end
					if trace and not w.bounding then
						w.rec = { from = name(w.from), to = name(w.dest), yards = math.floor(math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) + 0.5),
							cpu = 0, slices = 0, kept = was and was.done or nil }
						trace.walks[#trace.walks + 1] = w.rec
					end
				end
				local w0
				if clock then
					settled()
					trace.doing, w0 = "walks", clock()
				end
				local finished = w.walk.Step(more, tracing)
				if clock then
					local dt = clock() - w0
					if w.rec then w.rec.cpu, w.rec.slices = w.rec.cpu + dt, w.rec.slices + 1 end
					trace.stages.walks = (trace.stages.walks or 0) + dt
					trace.doing, settleFrom = "settle", clock()
				end
				if not finished then
					return false
				end
				local result = w.walk
				if result.reason == "unreadable" then
					job.reason = "walking map unreadable"
					closeSources()
					return true
				end
				if w.bounding then
					w.bounding, w.walk, w.bounded, w.reversed = nil, nil, not result.pending, nil
					if result.reason then
						w.priced, w.seconds = true, nil
						if policy == "level" then job.blocked = true end
					elseif result.bound and result.bound > w.seconds then
						w.seconds = result.bound
					end
				else
					if w.rec then w.rec.expanded, w.rec.seconds, w.rec.reason = result.expanded, result.seconds, result.reason end
					if w.reversed then
						w.reversed = nil
						if w.walk.seconds and w.walk.path then
							local p, rev = w.walk.path, {}
							for k = #p, 1, -1 do
								local v = p[k]
								rev[#rev+1] = {x=v.x, y=v.y, z=v.z, swim=p[k+1] and p[k+1].swim}
							end
							w.walk = { seconds = w.walk.seconds, path = rev, endpoint = w.walk.startpoint, drops = 0, done = true, Step = doneStep }
						end
					end
					w.priced, w.seconds, w.path = true, w.walk.seconds, w.walk.path
					if w.seconds and w.key then kept[w.key] = w.walk end
					if policy=="level" and (not w.seconds or (w.walk.drops or 0)>0) then
						job.blocked, w.seconds = true,nil
					end
				end
				-- A tighter bound, a price or a blocked walk can invalidate every cost settled through it.
				for i in pairs(cost) do cost[i], leg[i], done[i] = nil, nil, nil end
				cost[1], probe = 0, nil
			else
				local s, t, score
				for j, v in pairs(cost) do
					local remain = h[placeOf(j)]
					if remain and not done[j] then
						local bound = v + remain
						if not score or bound < score or (bound == score and j < s) then s, t, score = j, v, bound end
					end
				end
				if not s then closeSources() settled() return true end
				done[s] = true
				T.Worked()
				local i = placeOf(s)
				if i == GOAL then
					-- Check the prefix for impossible connections before pricing the suffix.
					local legs, j = {}, s
					local firstUnpriced, unbounded
					while j ~= 1 do
						local l = leg[j]
						if l.kind == "walk" and not l.priced then
							if not firstUnpriced then firstUnpriced = l end
							if T.WalkFrom and not l.bounded then
								unbounded = l
							end
						end
						table.insert(legs, 1, { kind = l.kind, to = places[placeOf(j)], node = l.node, name = l.name,
							hops = l.hops, seconds = l.seconds, transport = l.transport, transfer = l.transfer, path = l.path, walk = l.walk, wait = l.wait, icon = l.icon })
						j = l.from
					end
					probe = unbounded or firstUnpriced
					if not probe then
						if places[GOAL].boundary then legs[#legs+1] = {kind="bearing", to=pin}
						elseif inn then legs[#legs + 1] = { kind = "enter", to = to } end
						legs.drops = 0
						for _, l in ipairs(legs) do legs.drops = legs.drops + (l.walk and l.walk.drops or 0) end
						legs.seconds, legs.goal, legs.destination = t, places[GOAL].key, to
						job.legs, job.reason = legs, nil
						closeSources()
						settled()
						return true
					end
				elseif s == i or not done[i] or leg[i] and leg[i].kind == "flight" then
					if s == i and not (s==1 and from.castOnly) then walks(i, t) end
					if s == 1 then
						for j, p in ipairs(places) do
							if p.jump and h[j] then
								local wait = p.jump.ready or 0
								local cast = p.jump.cast or 10
								reach(j, t + wait + cast, { kind = "jump", from = 1, name = p.jump.name, icon = p.jump.icon, seconds = wait + cast, wait = wait > 0 and wait or nil })
							end
						end
					end
					if not (leg[s] and leg[s].kind == "flight") then flights(s, i, t) end
					if s == i or not done[i] then
						rides(s, i, t)
						links(s, i, t)
					end
				end
			end
		end
		settled()
		return false
	end
	return job
end

local function itinerary(from,to,knows,speeds,kept,side,jumps,trace,clock)
	kept = kept or {}
	if trace then trace.stages, trace.walks = trace.stages or {}, trace.walks or {} end
	clock = trace and clock
	local tracing = clock and { trace = trace, clock = clock }
	-- Solve the entire level graph first. If it fails, the unrestricted
	-- graph must also reconsider faster arrivals at intermediate stops.
	local policy = "level"
	local function pass(js) return search(from,to,knows,speeds,kept,side,js,trace,clock,policy,tracing) end
	local current = pass(jumps)
	local job = {}
	local rivalling -- current is the pass without jumps (below)
	function job.Step(more)
		if not current.Step(more) then return false end
		if not current.legs and current.blocked and policy=="level" and not rivalling then
			policy="fastest"
			current=pass(jumps)
			return false
		end
		if rivalling then
			local legs, rival = job.legs, current.legs
			if rival and rival.goal == legs.goal and ((rival.drops or 0)>0)==((legs.drops or 0)>0) then
				legs.rival = rival.seconds
			end
			return true
		end
		job.legs, job.decks = current.legs, current.decks
		if not job.legs then
			job.reason = from.castOnly and T.NO_FOOTING or current.reason or (from.c ~= (D.entrances[to.c] or to).c and "no verified crossing route" or nil)
			return true
		end
		-- a way that begins with a jump: the fastest way to the same place that does not, by the same pass (its score,
		-- rival, against the jump's: the room the player has to move before it may win)
		if job.legs[1].kind == "jump" then
			rivalling, current = true, pass(nil)
			return false
		end
		return true
	end
	return job
end

-- The better of two ways to places that are one destination (a deck's places, a service's surfaces): a level way
-- before one with a drop, then one that arrives before one ending on a bearing (not priced to its end), then the
-- faster, then by goal
local function better(legs, best)
	if not best then return true end
	local level, priorLevel = legs.drops == 0, best.drops == 0
	if level ~= priorLevel then return level end
	local arrives, priorArrives = legs[#legs].kind ~= "bearing", best[#best].kind ~= "bearing"
	if arrives ~= priorArrives then return arrives end
	return legs.seconds < best.seconds or legs.seconds == best.seconds and legs.goal < best.goal
end

-- A destination over decks (T.Approach's, lowest first; a deck is a storey, its places every point naming it) is
-- planned to every place, a deck's way the better of its places' (better). One deck is the destination. Over several,
-- no deck is chosen: the legs answered are the stretch all the decks' ways share, then a "split" leg at the place they
-- part, named with the decks that remain (those with a way). Where they part at once there are no legs, only those
-- words.
local function remaining(decks, routes)
	local n, names = #decks, {}
	for i in ipairs(decks) do
		if routes[i] then
			names[#names+1] = n == 2 and (i == 1 and "lower" or "upper") or i == 1 and "lowest" or i == n and "highest"
				or n == 3 and "middle" or ("level %d"):format(i)
		end
	end
	return T.UNKNOWN_FLOOR .. ": " .. table.concat(names, " or ")
end
local function shared(from,to,speeds,decks,routes)
	local list = {}
	for i in ipairs(decks) do if routes[i] then list[#list+1] = routes[i] end end
	local first, m = list[1], 1
	while first[m] do
		local l = first[m]
		for _, r in ipairs(list) do
			if not (r[m] and r[m].kind == l.kind and r[m].to.key == l.to.key) then return list, m end
		end
		m = m + 1
	end
	return list, m
end
local function decked(from,to,knows,speeds,kept,side,jumps,trace,clock)
	local function plan(p) return itinerary(from,p,knows,speeds,kept,side,jumps,trace,clock) end
	local current, job = plan(to), {}
	local decks, routes, i, k, list, m, split, reason
	local function assemble()
		local words = remaining(decks, routes)
		local legs, endAt = {}, m > 1 and list[1][m-1].to
		for j = 1, m - 1 do legs[j] = list[1][j] end
		local w = split and split.path and split
		if w then
			local e = w.endpoint
			endAt = {c=e.c,x=e.x,y=e.y,a=e.a,p=e.p,dataset=e.dataset,key=("split/%d/%d/%d/%.17g/%.17g"):format(e.c,e.a,e.p,e.x,e.y)}
			legs[m] = {kind="walk",to=endAt,walk=w,path=w.path,seconds=w.seconds}
		end
		if not endAt then job.reason = words return end
		legs[#legs+1] = {kind="split",to=endAt,name=words}
		legs.drops, legs.seconds = 0, 0
		for _, l in ipairs(legs) do
			legs.drops, legs.seconds = legs.drops + (l.walk and l.walk.drops or 0), legs.seconds + (l.seconds or 0)
		end
		legs.goal, legs.destination = endAt.key, to
		if legs[1].kind == "jump" then
			local slack
			for _, r in ipairs(list) do
				if not r.rival then slack = nil break end
				slack = math.min(slack or math.huge, r.rival - r.seconds)
			end
			legs.rival = slack and legs.seconds + slack
		end
		job.legs, job.reason = legs, nil
	end
	function job.Step(more)
		if not decks then
			if not current.Step(more) then return false end
			if not current.decks then job.legs, job.reason = current.legs, current.reason return true end
			decks, routes, i, k = current.decks, {}, 1, 1
			current = plan(decks[1][1])
		end
		while i <= #decks do
			if not current.Step(more) then return false end
			if current.legs and better(current.legs, routes[i]) then routes[i] = current.legs end
			reason = reason or current.reason
			k = k + 1
			if not decks[i][k] then i, k = i + 1, 1 end
			current = decks[i] and plan(decks[i][k])
			if not more() then return false end
		end
		if not decks[2] then
			job.legs, job.reason = routes[1], not routes[1] and reason or nil
			if job.legs then job.legs.destination = to end
			return true
		end
		if not list then
			if not next(routes) then job.reason = reason or T.UNKNOWN_FLOOR return true end
			list, m = shared(from,to,speeds,decks,routes)
			-- ways that part during a walk from one place share that walk up to where they part
			local tos, drops = {}, false
			for k, r in ipairs(list) do
				if not (r[m] and r[m].kind == "walk") then tos = nil break end
				tos[k], drops = r[m].to, drops or (r.drops or 0) > 0
			end
			if tos and #list > 1 then split = T.Split(m > 1 and list[1][m-1].to or from, tos, speeds, drops, {}) end
		end
		if split and not split.Step(more) then return false end
		assemble()
		return true
	end
	return job
end

-- Each surface is an independent observation in world yards. Never mix a
-- height from one observation with the coordinates of another.
function T.Plan(from,to,knows,speeds,kept,side,jumps,trace,clock)
	local surfaces = to.surfaces
	local function plan(p)
		return decked(from,p,knows,speeds,kept,side,jumps,trace,clock)
	end
	if not surfaces then return plan(to) end
	kept = kept or {}
	local job, i, current, best = {}, 1
	function job.Step(more)
		local s = surfaces[i]
		if s and (type(s)~="table" or type(s.c)~="number" or s.c~=to.c or type(s.x)~="number" or type(s.y)~="number"
			or not (type(s.z)=="number" or s.a and s.p and s.dataset)) then
			job.reason = job.reason or T.UNKNOWN_FLOOR
			i = i+1
			if surfaces[i] then return false end
		elseif s then
			if not current then
				current = plan({c=s.c, x=s.x, y=s.y, z=s.z, ze=s.ze,
					a=s.a, p=s.p, dataset=s.dataset, radius=s.radius, interaction=true, window=s.window})
			end
			if not current.Step(more) then return false end
			local legs = current.legs
			if legs and better(legs, best) then
				best = legs
				best.destination, best.surface = to, s
			end
			job.reason = current.reason or job.reason
			i, current = i+1, nil
			if surfaces[i] then return false end
		end
		if best then job.legs, job.reason = best, nil
		else job.reason = job.reason or T.UNKNOWN_FLOOR end
		return true
	end
	return job
end
