-- Plan over standable shores, known flight masters (knows nil: none, e.g. as a ghost) and directed walks (Walk.lua).
-- Prefer the closest reachable endpoint, then a drop-free itinerary.
-- Untimed crossings carry a ranking cost but no arrival time at that stop
-- or any later one. A measured ride uses its timetable. Only docks supported
-- by observed service for this faction participate.
-- Unknown walks cost straight distance at the fastest speed, a lower bound. Validate the last
-- unknown on the best complete itinerary, then settle again (a different ride may now win).
-- Each round fixes one directed edge. With FIFO departures, a fully priced winner attains
-- the optimistic bound. Reuse fixed walks across passes, not provisional arrival labels.
-- A plan answers legs, with their score (legs.seconds) and the place they end at (legs.goal, its key); legs that begin
-- with a jump are given, once known, legs.rival: the score of the fastest way to the same place that does not (nil:
-- none), and legs.rivalTimed when that way holds a timed ride.
-- A trace, when the caller gives one (a table, and the clock it is timed by: ms), is filled as the plan goes: stages (ms of each:
-- "bound" the places' lower bounds, "approach" T.Approach, "walks" the walks' searches, "settle" the rest),
-- doing (the stage now), passes (the searches: a second over unmeasured crossings, one without
-- jumps for the rival), walks ({ from, to (the
-- places' names: start, goal, entrance, near (the approach's point), n<node>, t<transport>.<stop>, j<jump>),
-- yards (straight), cpu, slices, expanded, seconds or reason, kept (walked by an earlier plan) }) and, while the plan steps
-- (T.Tracing), the walking maps' reads (Walk.lua: loads, inflates, their ms, decodeMs).
local T = WC.Travel
local D = T.Data
local function doneStep() return true end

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
	return { c=e.c, x=e.x, y=e.y, z=e.z, ze=e.ze, a=e.a, p=e.p, dataset=e.dataset, id=id,
		interaction=e.interaction, radius=e.radius, window=e.window, visits=e.visits,
		key=table.concat({id, e.c, number(e.x), number(e.y), number(e.z), number(e.ze),
			e.a or "-", e.p or "-", tostring(e.dataset), tostring(e.interaction),evidence(e)}, "/") }
end

function T.RideArrival(from, to, time)
	local tr = D.transports[from.transport]
	local w, k = tr.times, from.stop
	local base = w.phase + w.leave[k]
	local leaves = base + math.ceil((time - base) / w.period) * w.period
	return leaves + (w.leave[to.stop] - tr.stops[to.stop].wait - w.leave[k]) % w.period
end

local function spend(trace, clock, stage, t0)
	local s = trace.stages
	s[stage] = (s[stage] or 0) + clock() - t0
end

local function search(from, to, now, knows, speeds, kept, side, untimed, incumbent, jumps, trace, clock, policy)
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
		if not speeds.ghost and tr.docks and (tr.side and tr.side == side or tr.side == "Both" and (side == "Horde" or side == "Alliance")) then
			if tr.times then job.scheduled = true elseif not untimed then job.unmeasured = true end
			for k, s in ipairs((tr.times or untimed) and tr.docks or {}) do
				local p = place(s, "t" .. id .. "." .. k)
				p.transport, p.stop, p.name = id, k, s.name
				places[#places + 1] = p
			end
		end
	end
	for id, lf in pairs(D.liftLinks or {}) do
		local okSide = not lf.side or lf.side == side or (lf.side == "Both" and (side == "Horde" or side == "Alliance"))
		if okSide and not (speeds.ghost and lf.tram) then
			for k, s in ipairs(lf.stops or {}) do
				local p = place(s, "l" .. id .. "." .. k)
				p.lift, p.stop, p.name = id, k, s.name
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
		if a.lift and b.lift then
			if a.lift ~= b.lift then return a.lift < b.lift end
			return a.stop < b.stop
		end
		if a.lift or b.lift then return a.lift ~= nil end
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
		src = T.WalkFrom(a, speeds, closures, policy)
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
			local b = places[j]
			for i, a in ipairs(places) do
				if not used[i] then
					local fl = b.node and flightsOf(i)
					local f = fl and fl[b.node]
					local walkEst = a.c == b.c and straight(a, b) or math.huge
					local rideEst = math.huge
					if a.transport and a.transport == b.transport and a.stop ~= b.stop then
						local tr = D.transports[a.transport]
						if tr and tr.times then
							local w = tr.times
							local wait = tr.stops and tr.stops[b.stop] and tr.stops[b.stop].wait or 0
							rideEst = (w.leave[b.stop] - wait - w.leave[a.stop]) % w.period
						else
							rideEst = T.TransportEstimate and T.TransportEstimate(a.transport, a.stop, b.stop) or 0
						end
					end
					local t = math.min(walkEst,
						f and f.seconds or math.huge, rideEst,
						a.lift and a.lift == b.lift and D.liftLinks[a.lift].seconds or math.huge,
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
	local function walks(i, t)
		local a = places[i]
		local row = priced[i]
		if not row then row = {} priced[i] = row end
		for j, b in ipairs(places) do
			if h[j] and j ~= i and (not done[j] or leg[j] and leg[j].kind == "flight") and not done[j + N] and b.c == a.c then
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
		local id = a.transport
		if not id then return end
		local tr = D.transports[id]
		for j, p in ipairs(places) do
			if p.transport == id and j ~= i then
				-- Skip degenerate same-dock rides on multi-stop loops (e.g. Feathermoon t303 stop 1 == stop 3).
				if not (a.c == p.c and (a.x - p.x) ^ 2 + (a.y - p.y) ^ 2 < 1) then
					local score
					if tr.times then
						score = T.RideArrival(a, p, now + t) - now
					else
						score = t + (T.TransportEstimate and T.TransportEstimate(id, a.stop, p.stop) or 0)
					end
					reach(j, score, { kind = "ride", from = s, transport = id })
				end
			end
		end
	end
	local function links(s, i, t)
		local a = places[i]
		if not (a.lift or a.passage) then return end
		for j, p in ipairs(places) do
			if j ~= i and a.lift and p.lift == a.lift then
				local sec = D.liftLinks[a.lift].seconds
				reach(j, t + sec, {kind="lift",from=s,lift=a.lift,name=p.name,seconds=sec})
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
		if p.lift then return "l" .. p.lift .. "." .. p.stop end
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
		end
		if resolve then
			local t0 = clock and clock()
			if trace then trace.doing = "approach" end
			local done, goal, why = resolve(more)
			if clock then spend(trace, clock, "approach", t0) end
			if not done then return false end
			if not goal then
				if why=="requires descent" then job.blocked=true else job.reason=why end
				return true
			end
			if incumbent and (goal.x-pin.x)^2+(goal.y-pin.y)^2 >= incumbent then return true end
			places[GOAL], resolve = goal, nil
			if used and used[GOAL] then
				if goal.x==pin.x and goal.y==pin.y then used=nil
				else h,used={[GOAL]=0},{} end
			end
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
					-- Under drop-free ("level") policy, the mesh is strictly symmetric: share one
					-- reverse WalkFrom(GOAL) closed tree across all non-start places walking into GOAL.
					local useGoal = T.WalkFrom and policy == "level" and w.dest == GOAL and w.from ~= 1 and not b.boundary
					local function walkOf(boundOnly, limit)
						if not T.WalkFrom then return T.Walk(a, b, speeds) end
						if useGoal then
							if not goalSrc then goalSrc = T.WalkFrom(b, speeds, closures, policy) end
							w.reversed = true
							return goalSrc.To(a, boundOnly, limit)
						end
						local src = getFromSrc(w.from, a)
						return src.To(b, boundOnly, limit)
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
					elseif T.WalkFrom and not w.bounded and (w.forceBound or (w.seconds and w.seconds > 30)) then
						w.bounding = true
						w.forceBound = nil
						w.walk = walkOf(true)
					else
						local lim = (w.cutCount or 0) < 2 and w.limit or nil
						w.walk = walkOf(false, lim)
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
				local finished = w.walk.Step(more)
				if clock then
					local dt = clock() - w0
					if w.rec then w.rec.cpu, w.rec.slices = w.rec.cpu + dt, w.rec.slices + 1 end
					trace.stages.walks = (trace.stages.walks or 0) + dt
					trace.doing, settleFrom = "settle", clock()
				end
				if not finished then
					return false
				end
				if w.bounding then
					local bw = w.walk
					w.bounding, w.walk, w.bounded, w.reversed = nil, nil, true, nil
					if bw.reason == "unreadable" then
						job.reason = "walking map unreadable"
						closeSources()
						return true
					end
					if bw.reason then
						w.priced, w.seconds = true, nil
						if policy == "level" then job.blocked = true end
						for i in pairs(cost) do cost[i], leg[i], done[i] = nil, nil, nil end
						cost[1], probe = 0, nil
					elseif bw.bound then
						local safe = bw.bound * 0.98 - 8 / fastest
						if safe > w.seconds + 1e-6 then
							w.seconds = safe
							for i in pairs(cost) do cost[i], leg[i], done[i] = nil, nil, nil end
							cost[1], probe = 0, nil
						end
					end
				elseif w.walk.cutoff then
					-- A* proved searched seconds >= cutoff without reaching goal: tighten lower bound
					-- conservatively (cutoff - 4s) / 1.5 and let cheaper rivals (e.g. lifts) price first.
					local cut = w.walk.cutoff
					if w.rec then w.rec.expanded, w.rec.reason = w.walk.expanded, "cutoff" end
					w.walk, w.reversed, w.limit = nil, nil, nil
					w.cutCount = (w.cutCount or 0) + 1
					local lb = (cut - 4.0) / 1.5
					if lb > w.seconds + 1e-6 then w.seconds = lb end
					for i in pairs(cost) do cost[i], leg[i], done[i] = nil, nil, nil end
					cost[1], probe = 0, nil
				else
					if w.rec then w.rec.expanded, w.rec.seconds, w.rec.reason = w.walk.expanded, w.walk.seconds, w.walk.reason end
					if w.walk.reason == "unreadable" then
						job.reason = "walking map unreadable"
						closeSources()
						return true
					end
					if w.reversed then
						w.reversed = nil
						if w.walk.seconds and w.walk.path then
							local p, rev = w.walk.path, {}
							for k = #p, 1, -1 do rev[#rev + 1] = p[k] end
							w.walk = { seconds = w.walk.seconds, path = rev, endpoint = w.walk.startpoint, drops = 0, done = true, Step = doneStep }
						end
					end
					w.priced, w.seconds, w.path, w.limit = true, w.walk.seconds, w.walk.path, nil
					if w.seconds and w.key then kept[w.key] = w.walk end
					if policy=="level" and (not w.seconds or (w.walk.drops or 0)>0) then
						job.blocked, w.seconds = true,nil
					end
					-- A raised price or missing edge may change even the first leg, or
					-- the departure caught on a later ride. Reuse prices, not labels.
					for i in pairs(cost) do cost[i], leg[i], done[i] = nil, nil, nil end
					cost[1], probe = 0, nil
				end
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
				local i = placeOf(s)
				if i == GOAL then
					-- Check the suffix first, but when a candidate has multiple unpriced walks,
					-- verify connectivity & ALT bounds (boundOnly) on any unbounded walk first so
					-- an impossible prefix (e.g. a dead-end pier) is rejected in <1ms before running A* on a long suffix.
					local legs, j = {}, s
					local firstUnpriced, unbounded
					local unpricedCount = 0
					while j ~= 1 do
						local l = leg[j]
						if l.kind == "walk" and not l.priced then
							unpricedCount = unpricedCount + 1
							if not firstUnpriced then firstUnpriced = l end
							if T.WalkFrom and not l.bounded and (l.seconds > 30 or places[l.from].passage or places[l.dest].passage) then
								unbounded = l
							end
						end
						table.insert(legs, 1, { kind = l.kind, to = places[placeOf(j)], node = l.node, name = l.name,
							hops = l.hops, seconds = l.seconds, transport = l.transport, lift = l.lift, path = l.path, walk = l.walk, wait = l.wait, icon = l.icon })
						j = l.from
					end
					if firstUnpriced then
						if unpricedCount > 1 and unbounded then
							unbounded.forceBound = true
							probe = unbounded
						else
							probe = firstUnpriced
						end
						-- Compute next-best open rival score so A* can cut off early when a lift/flight is faster.
						local nextScore
						for k, v in pairs(cost) do
							local rem = h[placeOf(k)]
							if rem and not done[k] then
								local b = v + rem
								if not nextScore or b < nextScore then nextScore = b end
							end
						end
						if nextScore then
							probe.limit = (probe.seconds + math.max(0, nextScore - t)) * 1.5 + 4.0
						else
							probe.limit = nil
						end
					end
					if not probe then
						if places[GOAL].boundary then legs[#legs+1] = {kind="bearing", to=pin}
						elseif inn then legs[#legs + 1] = { kind = "enter", to = to } end
						local elapsed = 0
						legs.drops = 0
						for k,l in ipairs(legs) do
							legs.drops = legs.drops + (l.walk and l.walk.drops or 0)
							if l.kind == "ride" then
								if elapsed and D.transports[l.transport].times then
									elapsed = T.RideArrival(legs[k-1].to,l.to,now+elapsed)-now
								else elapsed = nil end
							elseif l.kind == "bearing" then elapsed = nil
							elseif elapsed then elapsed = elapsed + (l.seconds or 0) end
							l.at = elapsed
						end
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

local function itinerary(from,to,now,knows,speeds,kept,side,jumps,trace,clock)
	kept = kept or {}
	if trace then trace.stages, trace.walks = trace.stages or {}, trace.walks or {} end
	clock = trace and clock
	local tracing = clock and { trace = trace, clock = clock }
	-- Solve the entire level graph first. If it fails, the unrestricted
	-- graph must also reconsider faster arrivals at intermediate stops.
	local policy = "level"
	local function pass(all,gap,js) return search(from,to,now,knows,speeds,kept,side,all,gap,js,trace,clock,policy) end
	local all, gap = false, nil -- the pass under way's
	local current = pass(all, gap, jumps)
	local job = {scheduled=current.scheduled}
	local rivalling, scoredAll, scoredGap -- current is the pass without jumps (below); the pass job.legs came from
	local function step(more)
		local was = T.Tracing
		T.Tracing = tracing
		local ok, done = pcall(current.Step, more)
		T.Tracing = was
		if not ok then error(done, 0) end
		return done
	end
	function job.Step(more)
		if not step(more) then return false end
		if not current.legs and current.blocked and policy=="level" and not current.unmeasured and not rivalling then
			policy,all,gap="fastest",false,nil
			current=pass(all,gap,jumps)
			return false
		end
		if rivalling then
			local legs, rival = job.legs, current.legs
			if rival and rival.goal == legs.goal and ((rival.drops or 0)>0)==((legs.drops or 0)>0) then
				legs.rival = rival.seconds
				for _, l in ipairs(rival) do
					if l.kind == "ride" and l.at then legs.rivalTimed = true end
				end
			end
			return true
		end
		local legs = current.legs
		if legs then job.legs, scoredAll, scoredGap = legs, all, gap end
		if current.unmeasured and (not current.reason or current.reason=="no route to destination surface") then
			local last = legs and legs[#legs]
			if not last or last.kind == "bearing" and not legs[#legs-1].to.closest then
				local edge = last and legs[#legs-1].to
				all, gap = true, edge and (edge.x-last.to.x)^2+(edge.y-last.to.y)^2
				current = pass(all,gap,jumps)
				return false
			end
		end
		if not job.legs then
			job.reason = from.castOnly and T.NO_FOOTING or current.reason or (from.c ~= (D.entrances[to.c] or to).c and "no verified crossing route" or nil)
			return true
		end
		-- a way that begins with a jump: the fastest way to the same place that does not, by the pass it came from (its
		-- score, rival, against the jump's: the room the player has to move before it may win)
		if job.legs[1].kind == "jump" then
			rivalling, current = true, pass(scoredAll,scoredGap,nil)
			return false
		end
		return true
	end
	return job
end

-- Each surface is an independent observation in world yards. Never mix a
-- height from one observation with the coordinates of another.
function T.Plan(from,to,now,knows,speeds,kept,side,jumps,trace,clock)
	local surfaces = to.surfaces
	local function plan(p)
		return itinerary(from,p,now,knows,speeds,kept,side,jumps,trace,clock)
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
				job.scheduled = job.scheduled or current.scheduled
			end
			if not current.Step(more) then return false end
			local legs = current.legs
			if legs then
				local timed = legs[#legs].at ~= nil
				local priorTimed = best and best[#best].at ~= nil
				local level, priorLevel = legs.drops==0,best and best.drops==0
				if not best or level and not priorLevel or level==priorLevel and (timed and not priorTimed
					or timed==priorTimed and (legs.seconds<best.seconds or legs.seconds==best.seconds and legs.goal<best.goal)) then
					best = legs
					best.destination, best.surface = to, s
				end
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
