-- Held-Karp over resolved destinations, precedence constraints and jump
-- cooldowns. Times are provider estimates. The selected destination (including
-- its floor evidence) stays with each leg, the errand and the aim.
local E = WC.Errands
local MAX = 4096 -- sets of stops done one solve may weigh (every set the needs allow)
local state = WC.Kept("Errands/Route") -- the active solve and its polling frame
-- Identity includes the service and its owner, then the exact spatial
-- constraints. A map coordinate alone cannot identify a stop.
local function keyPart(v)
	if type(v) == "number" then return ("%.17g"):format(v) end
	return tostring(v)
end
local function contact(p)
	local w = p.window
	return table.concat({keyPart(p.c), keyPart(p.x), keyPart(p.y), keyPart(p.z), keyPart(p.ze),
		keyPart(p.dataset), keyPart(p.a), keyPart(p.p), keyPart(p.radius),
		keyPart(w and w.x), keyPart(w and w.y), keyPart(w and w.span),
		keyPart(w and w.entryX), keyPart(w and w.entryY), keyPart(w and w.node)}, "/")
end
local function destination(e, p, kind, id, name)
	local place, node = e.place, {}
	for k, v in pairs(p) do node[k] = v end
	node.npc, node.object = p.npc or place.npc, p.object or place.object
	if kind then node[kind], node.name = id, name end
	node.service = p.service or place.service or place.nearest or (place.sells and "vendor")
	local contacts = {}
	for i, surface in ipairs(p.surfaces or {}) do contacts[i] = contact(surface) end
	table.sort(contacts)
	node.stop = table.concat({keyPart(p.key), keyPart(p.entity), keyPart(node.npc), keyPart(node.object),
		keyPart(node.service), keyPart(p.locationKind), keyPart(p.source), keyPart(place.line), keyPart(p.map),
		contact(p), p.world and contact(p.world) or "", table.concat(contacts, ",")}, ":")
	return node
end

-- Keep the provider's spawn intact. In particular, a vendor's contact
-- belongs to that vendor, even at the same pin as another vendor.
function E.Spots(e)
	local p, out, pending, reason = e.place, {}, false, nil
	if not p then return out end
	local function take(point,kind,id,name)
		if not (point.map and point.x and point.y) then reason = "unresolved destination"
		elseif point.surfaces and not next(point.surfaces) then reason = "Destination floor unknown"
		elseif point.locationKind ~= "reference" then
			out[#out+1] = destination(e,point,kind,id,name)
		end
	end
	if p.map then
		take(p)
		return out,false,reason
	end
	if p.nearest then
		local nav = WC.Use("nav")
		if nav and nav.nearest then
			local point, choices, waiting = nav.nearest(p.nearest,p.line)
			for _,s in ipairs(choices or {point}) do take(s) end
			pending = waiting
		end
		return pending and {} or out,pending,reason
	end
	local src = WC.Use("itemSource")
	local function add(kind, id, side)
		local rec = src and src[kind] and src[kind](id,p.service or (p.sells and "vendor"))
		if not rec or side and rec.faction and not rec.faction:find(side,1,true) then return end
		pending = pending or rec.pending or p.sells and rec.incomplete
		for _,spawn in ipairs(rec.spawns or {}) do take(spawn,kind,id,rec.name) end
	end
	if p.sells then
		local faction = UnitFactionGroup("player")
		local side = faction == "Horde" and "H" or faction == "Alliance" and "A"
		if not side then return out end
		local seen = {}
		if not (src and src.sources) then return out,false,"Item sources unavailable" end
		local sources,ready = src.sources(p.sells)
		if ready==false then return out,true end
		for _, row in ipairs(sources or {}) do
			if row.type == "vendor" and row.npc and not seen[row.npc] then
				seen[row.npc] = true
				add("npc", row.npc, side)
			end
		end
	elseif p.npc then add("npc", p.npc)
	elseif p.object then add("object", p.object) end
	return pending and {} or out,pending,reason
end

-- A prerequisite without a location still blocks the next destination.
local function applicable(e)
	if not e or e.doneAt or E.Get(e.id) ~= e then return false end
	for _, id in ipairs(e.needs or {}) do
		local need = E.Get(id)
		if not (need and need.doneAt) then return false end
	end
	return true
end

function E.CurrentStep(plan, withWhere)
	for _, e in ipairs(E.Plan(plan)) do
		if applicable(e) and (not withWhere or E.Where(e)) then return e end
	end
end

function E.Aim(e, quiet)
	if not applicable(e) then
		local why = "This step is not ready."
		if not quiet then WC.Problem(why) end
		return nil, why
	end
	local p,pending = E.Where(e)
	if pending then return nil,"Finding location" end
	local unknown = p and p.surfaces and not next(p.surfaces)
	if unknown or not (p and p.map and p.x and p.y and WC.Aim.Can()) then
		if WC.Aim.Holds("errands", e.id) then WC.Aim.Release("errands") end
		local why = e.text .. (unknown and ": Destination floor unknown" or ": Navigation unavailable")
		if not quiet then WC.Problem(why) end
		return nil, why
	end
	local pins, last = {}, nil
	local function pin(step, point)
		if not point or point.stop and last == point.stop then return end
		local copy = {}
		for k, v in pairs(point) do copy[k] = v end
		copy.label = point.locationKind=="area" and ("Search area · " .. step.text) or step.text
		pins[#pins + 1], last = copy, point.stop
	end
	pin(e, p)
	for _, other in ipairs(e.plan and E.Plan(e.plan) or {}) do
		if other ~= e and not other.doneAt then pin(other, E.Where(other)) end
	end
	local outcome = WC.Aim.Set("errands", e.id, pins, e.text)
	if outcome=="rejected" then
		local why=e.text..": Navigation unavailable"
		if not quiet then WC.Problem(why) end
		return nil,why
	end
	if not quiet then
		if outcome=="accepted" then WC.Say("Arrow: "..e.text)
		elseif outcome=="pins-only" then WC.Say("Pinned: "..e.text) end
	end
	return true,outcome
end

-- the sets of stops 1..n that can be done first (every stop's pre within the
-- set), by size; nil when there are more than MAX
local function sets(n, pre)
	local band, bor, shl = bit.band, bit.bor, bit.lshift
	local layers, seen, count = { [0] = { 0 } }, { [0] = true }, 1
	for c = 1, n do
		layers[c] = {}
		for _, m in ipairs(layers[c - 1]) do
			for k = 1, n do
				local b, nm = shl(1, k - 1), bor(m, shl(1, k - 1))
				if band(m, b) == 0 and band(m, pre[k]) == pre[k] and not seen[nm] then
					seen[nm] = true
					count = count + 1
					if count > MAX then return nil end
					layers[c][#layers[c] + 1] = nm
				end
			end
		end
	end
	return layers
end

-- The fastest order through stops 1..n from the player (node 0), each stop after its pre (a mask of
-- the stops it needs), each stop done at one of its spots: G[k] the stop node
-- k is a spot of, nodes 1..#G. D[a][b] the legs between nodes; J the jumps, each with
-- T[b] (seconds from where it lands to b), cast, ready (seconds until
-- castable) and cooldown (nil: none). Each way to (stops done, stop) keeps its
-- time and when each cooldown jump is ready again; one is dropped only when
-- another is no later in all of them, so the answer stays exact.
-- -> legs { stop (a node), jump = index | nil, seconds }, total seconds | nil: no way
local function solve(n, G, D, J, pre, layers)
	local band, bor, shl = bit.band, bit.bor, bit.lshift
	local free, cd = {}, {}
	for i, jp in ipairs(J) do
		if jp.cooldown then cd[#cd + 1] = i else free[#free + 1] = i end
	end
	-- each way to take the leg from label l to k: fn(new label)
	local function extend(l, k, fn)
		local best, via = D[l.stop][k], nil
		for _, i in ipairs(free) do
			local v = J[i].cast + J[i].T[k]
			if v < best then best, via = v, i end
		end
		fn({ t = l.t + best, r = l.r, prev = l, stop = k, jump = via })
		for o, i in ipairs(cd) do
			local start = math.max(l.t, l.r[o])
			local r = {}
			for x = 1, #cd do r[x] = l.r[x] end
			r[o] = start + J[i].cooldown
			fn({ t = start + J[i].cast + J[i].T[k], r = r, prev = l, stop = k, jump = i })
		end
	end
	local function noLater(a, b)
		if a.t > b.t then return false end
		for x = 1, #cd do if a.r[x] > b.r[x] then return false end end
		return true
	end
	local F = {} -- F[m][k]: the ways not beaten, stops m done, standing at node k
	local function insert(m, k, l)
		F[m] = F[m] or {}
		local list = F[m][k] or {}
		F[m][k] = list
		for _, o in ipairs(list) do if noLater(o, l) then return end end
		for x = #list, 1, -1 do if noLater(l, list[x]) then table.remove(list, x) end end
		list[#list + 1] = l
	end
	local start = { t = 0, r = {}, stop = 0 }
	for o, i in ipairs(cd) do start.r[o] = J[i].ready end
	F[0] = { [0] = { start } }
	for c = 0, n - 1 do
		for _, m in ipairs(layers[c]) do
			for _, list in pairs(F[m] or {}) do
				for _, l in ipairs(list) do
					for k = 1, #G do
						local g = G[k]
						local b = shl(1, g - 1)
						if band(m, b) == 0 and band(m, pre[g]) == pre[g] then
							extend(l, k, function(nl) insert(bor(m, b), k, nl) end)
						end
					end
				end
			end
		end
	end
	local full = shl(1, n) - 1
	local best
	for _, list in pairs(F[full] or {}) do
		for _, l in ipairs(list) do
			if not best or l.t < best.t then best = l end
		end
	end
	if not best or best.t == math.huge then return nil end
	local legs, l = {}, best
	while l.prev do
		table.insert(legs, 1, { stop = l.stop, jump = l.jump, seconds = l.t - l.prev.t })
		l = l.prev
	end
	return legs, best.t
end

local function finish(j)
	local n = #j.groups
	local order, total = solve(n, j.G, j.D, j.J, j.pre, j.layers)
	if not order then
		local why = ("%s: No route through its stops%s."):format(j.plan,
			#j.noway > 0 and (" (none to " .. table.concat(j.noway, ", ") .. ")") or "")
		if j.floor then
			why = j.plan .. ": " .. j.floor
			WC.Problem(why)
		else WC.Say(why) end
		return why
	end
	local function live(e) return E.Get(e.id) == e and not e.doneAt end
	local legs, seq, isLoose, firstOpen = {}, {}, {}, nil
	for _, o in ipairs(order) do
		local node = j.nodes[o.stop]
		local errands = j.groups[j.G[o.stop]]
		local open = {}
		for _, e in ipairs(errands) do
			if live(e) then
				open[#open + 1] = e
				seq[#seq + 1] = e
				e.at = node
			end
		end
		if #open > 0 then
			for _, e in ipairs(open) do if not firstOpen and applicable(e) then firstOpen = e end end
			local text = open[1].text
			if #open > 1 then text = ("%s (and %d more there)"):format(text, #open - 1) end
			legs[#legs + 1] = { text = text, where = node.name, destination = node,
				jump = o.jump and j.J[o.jump].name, seconds = o.seconds }
		end
	end
	-- each step with no place goes after the last thing it needs, behind the
	-- placeless ones already there, so they keep the plan's order
	for _, e in ipairs(j.loose) do
		if live(e) then
			local at = 0
			for i, x in ipairs(seq) do
				for _, id in ipairs(e.needs or {}) do if x.id == id then at = math.max(at, i) end end
			end
			at = at + 1
			while seq[at] and isLoose[seq[at].id] do at = at + 1 end
			table.insert(seq, at, e)
			isLoose[e.id] = true
		end
	end
	if #seq == 0 then return "No open stops" end
	for i, e in ipairs(seq) do e.step = i end
	-- every leg the solve was given is kept with it, so an order that looks wrong
	-- is checked against the times it came from
	local given = {}
	for a = 0, #j.D do
		for k, v in pairs(j.D[a]) do
			if v ~= math.huge then given[#given + 1] = ("%d>%d %d"):format(a, k, v) end
		end
	end
	local at = {}
	for k, node in ipairs(j.nodes) do at[k] = ("%d %.1f,%.1f %s%s"):format(node.map, node.x, node.y,
		j.groups[j.G[k]][1].text, node.name and (" at " .. node.name) or "") end
	E.SaveRoute(j.plan, { at = time(), legs = legs, total = total, given = given, stops = at,
		from = ("%d %.1f,%.1f"):format(j.here.map, j.here.x, j.here.y) })
	if firstOpen then E.Aim(firstOpen) end
	E.Changed()
	if j.say then WC.Say(("%s: %d stops, about %s."):format(j.plan, #legs, E.MinutesText(total))) end
end

-- Poll pending work. Missing estimates cannot be priced as unreachable legs.
local asker = state.frame or CreateFrame("Frame")
state.frame = asker
if not state.job then asker:Hide() end
-- A turn waiting for the solve owns one completion, even if another aim replaces it.
local function stop(why)
	local j = state.job
	state.job = nil
	asker:Hide()
	if not j then return end

	if j.request then j.request.finish(why) end
end
asker:SetScript("OnUpdate", function()
	local j = state.job
	if not j or not j.owns() then return stop("Route cancelled") end
	local refusal = j.request and j.request.refusal()
	if refusal then return stop(refusal) end
	if j.pending then
		state.job = nil
		asker:Hide()
		local ok,why = E.Route(j.plan,j.quiet,j.request)
		if not ok then

			if j.request then j.request.finish(why) else WC.Problem(why) end
		end
		return
	end
	local nav = WC.Use("nav")
	if j.ask <= #j.asks then
		local q = j.asks[j.ask]
		local to = j.nodes[q.to]
		local s, why
		if nav and nav.travel then
			local from = q.from
			s, why = nav.travel(from.map, from.x, from.y, to.map, to.x, to.y, from, to)
		end
		if state.job ~= j or not j.owns() then return end
		if why == "busy" or why == "loading" then return end
		if not s and why == "Destination floor unknown" then j.floor = why
		elseif not s and why ~= "unreachable" then
			local problem = ("%s: %s"):format(j.plan, why or "Travel estimate unavailable")
			stop(problem)
			WC.Problem(problem)
			return
		end
		if not s then j.noway[#j.noway + 1] = to.name or "?" end
		q.into[q.to] = s or math.huge
		j.ask = j.ask + 1
		return
	end
	state.job = nil
	asker:Hide()
	local ok, why = pcall(finish, j)
	if not ok then
		why = "Routing failed: " .. tostring(why)

		WC.Problem(why)
	end
	if j.request then j.request.finish(why) end
end)

function E.Route(plan, quiet, request)
	if state.job then stop("Route replaced") end
	E.SaveRoute(plan, nil)
	local nav = WC.Use("nav")
	if not (nav and nav.travel) then return nil, "Travel estimates unavailable" end
	-- each open step and the spots it can be done at; a step with no place
	-- (learn, craft) is done wherever, right after what it needs
	local placed, loose, spotsOf, byId = {}, {}, {}, {}
	for _, e in ipairs(E.Plan(plan)) do
		if not e.doneAt then
			byId[e.id] = e
			if not e.place then
				loose[#loose + 1] = e
			else
				local list, seen = {}, {}
				local choices,pending,reason = E.Spots(e)
				if pending then
					state.job = {owns=WC.Aim.Watch(), plan=plan, request=request, pending=true, quiet=quiet}
					asker:Show()
					return true
				end
				for _,node in ipairs(choices) do
					if not seen[node.stop] then list[#list+1],seen[node.stop] = node,true end
				end
				if #list==0 then return nil,e.text .. ": " .. (reason or "no place found for it yet") end
				placed[#placed + 1] = e
				spotsOf[e.id] = list
			end
		end
	end
	if #placed == 0 then return nil, "no open step with a place" end
	-- every open step each one waits on, through the steps between
	local after = {}
	local function waits(e)
		if after[e.id] then return after[e.id] end
		after[e.id] = {}
		for _, id in ipairs(e.needs or {}) do
			local x = byId[id]
			if x then
				after[e.id][id] = true
				local more, why = waits(x)
				if not more then return nil, why end
				for k in pairs(more) do after[e.id][k] = true end
			elseif not (E.Get(id) or {}).doneAt then
				return nil, ("%s needs errand %d, which is not in %s"):format(e.text, id, plan)
			end
		end
		return after[e.id]
	end
	for _, e in pairs(byId) do
		local ok, why = waits(e)
		if not ok then return nil, why end
	end
	-- the steps that can be done at exactly the same spots are one stop (every buy
	-- at the auction house in one visit), unless a step elsewhere must come
	-- between two of them (an accept and a turn-in at one NPC)
	local function key(list)
		local t = {}
		for _, p in ipairs(list) do t[#t + 1] = p.stop end
		table.sort(t)
		return table.concat(t, ";")
	end
	local byKey, keys = {}, {}
	for _, e in ipairs(placed) do
		local k = key(spotsOf[e.id])
		if not byKey[k] then byKey[k] = {} keys[#keys + 1] = k end
		table.insert(byKey[k], e)
	end
	local groups, of = {}, {}
	for _, k in ipairs(keys) do
		local list, between = byKey[k], false
		local inList = {}
		for _, e in ipairs(list) do inList[e.id] = true end
		for _, x in ipairs(placed) do
			if not inList[x.id] then
				local needsX, xNeeds = false, false
				for _, e in ipairs(list) do
					if after[e.id][x.id] then needsX = true end
					if after[x.id][e.id] then xNeeds = true end
				end
				if needsX and xNeeds then between = true break end
			end
		end
		if between then
			for _, e in ipairs(list) do groups[#groups + 1] = { e } of[e.id] = #groups end
		else
			groups[#groups + 1] = list
			for _, e in ipairs(list) do of[e.id] = #groups end
		end
	end
	local band, bor, shl = bit.band, bit.bor, bit.lshift
	-- a step waits on every placed step before it, a placeless one between included (filling the
	-- crates, done anywhere, between buying them and handing them in)
	local pre = {}
	for g, list in ipairs(groups) do
		pre[g] = 0
		for _, e in ipairs(list) do
			for id in pairs(after[e.id]) do
				if of[id] and of[id] ~= g then pre[g] = bor(pre[g], shl(1, of[id] - 1)) end
			end
		end
	end
	local layers = sets(#groups, pre)
	if not layers then return nil, ("%d stops leave more than %d ways to weigh"):format(#groups, MAX) end
	if #layers[#groups] == 0 then return nil, "the steps' needs go round in a circle" end
	-- before[g]: every stop that must come before g, so legs that can never be
	-- taken are not asked
	local before = {}
	local function closure(g)
		if before[g] then return before[g] end
		before[g] = pre[g]
		for x = 1, #groups do
			if band(pre[g], shl(1, x - 1)) ~= 0 then before[g] = bor(before[g], closure(x)) end
		end
		return before[g]
	end
	for g = 1, #groups do closure(g) end
	-- the nodes: every spot of every stop, G[k] its stop
	local nodes, G = {}, {}
	for g, list in ipairs(groups) do
		for _, p in ipairs(spotsOf[list[1].id]) do
			nodes[#nodes + 1] = p
			G[#nodes] = g
		end
	end
	local map = C_Map.GetBestMapForUnit("player")
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	if not pos then return nil, "the game does not place you on a map here" end
	local here = { map = map, x = pos.x * 100, y = pos.y * 100 }
	E.MarkRouted(plan)
	local asks, D = {}, {}
	for a = 0, #nodes do
		D[a] = {}
		for b = 1, #nodes do
			local from = a == 0 and here or nodes[a]
			local ga, gb = G[a], G[b]
			local can = (a == 0 and before[gb] == 0)
				or (a > 0 and ga ~= gb and band(before[ga], shl(1, gb - 1)) == 0)
			if can and from.stop == nodes[b].stop then
				D[a][b] = 0
			elseif can then
				asks[#asks + 1] = { from = from, to = b, into = D[a] }
			else
				D[a][b] = math.huge
			end
		end
	end
	local J = {}
	for _, jp in ipairs(nav.jumps and nav.jumps() or {}) do
		local entry = { name = jp.name, cast = jp.cast, ready = jp.ready, cooldown = jp.cooldown, T = {} }
		J[#J + 1] = entry
		for b = 1, #nodes do asks[#asks + 1] = { from = jp, to = b, into = entry.T } end
	end
	state.job = { owns = WC.Aim.Watch(), plan = plan, here = here, nodes = nodes, G = G, groups = groups, D = D, J = J, asks = asks, ask = 1,
		request = request, say = not quiet, pre = pre, layers = layers, loose = loose, noway = {} }
	asker:Show()
	return true
end

function E.ResumeRoute(plan)
	local ok, why = E.Route(plan, true)
	if ok then return end
	if E.CurrentStep(plan) then WC.Problem(plan .. ": " .. why) end
end

-- Install guidance with the route's live providers. An updated flight chart
-- invalidates every leg, including those already polled during this solve.
local routing = WC.Module("ErrandsRouting")
function routing:Enable()
	self:Event("TAXIMAP_OPENED", function()
		local plan = E.Following()
		if plan and E.Routed(plan) then E.ResumeRoute(plan) end
	end)
end

function E.RouteText(plan)
	local r = E.RouteRecord(plan)
	if not r then return plan .. ": not routed" end
	local out = { ("%s, solved %s ago: about %s"):format(plan, E.MinutesText(time() - r.at), E.MinutesText(r.total)) }
	for i, l in ipairs(r.legs) do
		out[#out + 1] = ("%d. %s%s%s  %s"):format(i, l.jump and (l.jump .. ", then ") or "",
			l.text, l.where and (" (" .. l.where .. ")") or "", E.MinutesText(l.seconds))
	end
	return table.concat(out, "\n")
end
