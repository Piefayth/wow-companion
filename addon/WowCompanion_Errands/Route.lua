-- Routing a plan of stops (WC.Errands.Route): the stops of a plan that may be
-- done in any order, ordered fastest by Polestar's travel times (nav.travel:
-- its route planner, flights, boats and passes) from where the player is now
-- to the questing guide's next place, so the list ends where questing goes on.
-- Jumps are ours to weigh, not Polestar's (its times count them only from the
-- player): every leg asked of Polestar starts at a point, so none includes
-- one, and the solve weighs each jump the character has (nav.jumps: the
-- Hearthstone, Teleport: Moonglade, a mage's cities, Astral Recall) on every
-- leg, as its cast plus the way from where it lands, as often as its cooldown
-- lets it, waiting for it where that is still faster. The order is exact
-- (every order weighed, Held-Karp, with when each jump is ready again kept),
-- never a guess. A routed plan is ordered again from where the player stands
-- each time one of its steps completes, and the arrow goes to the new first
-- stop. A step that must wait on another (`needs`: accept, then complete, then
-- turn in) is weighed only in orders that keep it after what it needs, so
-- several quest chains are routed together, interleaved where that is faster.
--   WC.Errands.Route(plan) -> true | nil, why   order it, then aim the first stop
--   WC.Errands.RouteText(plan) -> the last solve: each leg's minutes and jump, the total
local E = WC.Errands
local MAX = 4096 -- sets of stops done one solve may weigh (every set the needs allow)
local job -- the solve under way
local RETRIES = 3 -- askings again of a leg that came back empty

local function sameSpot(a, b) return a.map == b.map and a.x == b.x and a.y == b.y end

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

-- The fastest order through stops 1..n from the player (0), then to the
-- guide's place n+1 when toEnd, each stop after its pre (a mask of the stops
-- it needs). D[a][b] the legs; J the jumps, each with
-- T[b] (seconds from where it lands to b), cast, ready (seconds until
-- castable) and cooldown (nil: none). Each way to (stops done, stop) keeps its
-- time and when each cooldown jump is ready again; one is dropped only when
-- another is no later in all of them, so the answer stays exact.
-- -> legs { stop, jump = index | nil, seconds }, total seconds
local function solve(n, D, toEnd, J, pre, layers)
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
	local F = {} -- F[m][k]: the ways not beaten, stops m done, standing at k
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
					for k = 1, n do
						local b = shl(1, k - 1)
						if band(m, b) == 0 and band(m, pre[k]) == pre[k] then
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
			if toEnd then
				extend(l, n + 1, function(nl) if not best or nl.t < best.t then best = nl end end)
			elseif not best or l.t < best.t then
				best = l
			end
		end
	end
	local legs, l = {}, best
	while l.prev do
		table.insert(legs, 1, { stop = l.stop, jump = l.jump, seconds = l.t - l.prev.t })
		l = l.prev
	end
	return legs, best.t
end

local function finish()
	local j = job
	job = nil
	local n = #j.nodes - (j.toEnd and 1 or 0)
	local order, total = solve(n, j.D, j.toEnd, j.J, j.pre, j.layers)
	local legs, seq, isLoose = {}, {}, {}
	for _, o in ipairs(order) do
		local node = j.nodes[o.stop]
		for _, e in ipairs(node.errands or {}) do seq[#seq + 1] = e end
		local text = node.errands and node.errands[1].text or node.title
		if node.errands and #node.errands > 1 then text = ("%s (and %d more there)"):format(text, #node.errands - 1) end
		legs[#legs + 1] = { text = text, guide = node.errands == nil,
			jump = o.jump and j.J[o.jump].name, seconds = o.seconds }
	end
	-- each step with no place goes after the last thing it needs, behind the
	-- placeless ones already there, so they keep the plan's order
	for _, e in ipairs(j.loose) do
		local at = 0
		for i, x in ipairs(seq) do
			for _, id in ipairs(e.needs or {}) do if x.id == id then at = math.max(at, i) end end
		end
		at = at + 1
		while seq[at] and isLoose[seq[at].id] do at = at + 1 end
		table.insert(seq, at, e)
		isLoose[e.id] = true
	end
	for i, e in ipairs(seq) do e.step = i end
	-- every leg the solve was given is kept with it, so an order that looks wrong
	-- is checked against the times it came from (none were kept when the
	-- Hinterlands route put Hexx before Torntusk's accept, 2026-11-26)
	local given = {}
	for a = 0, #j.D do
		for k, v in pairs(j.D[a]) do
			if v ~= math.huge then given[#given + 1] = ("%d>%d %d"):format(a, k, v) end
		end
	end
	local at = {}
	for k, node in ipairs(j.nodes) do at[k] = ("%d %.1f,%.1f %s"):format(node.map, node.x, node.y,
		node.errands and node.errands[1].text or node.title or "") end
	E.Store().routes = E.Store().routes or {}
	E.Store().routes[j.plan] = { at = time(), legs = legs, total = total, given = given, stops = at,
		from = ("%d %.1f,%.1f"):format(j.here.map, j.here.x, j.here.y) }
	E.Show()
	E.Aim(j.nodes[order[1].stop].errands[1])
	if j.say then WC.Say(("%s: %d stops, about %s, ending at the guide's %s."):format(j.plan, n,
		E.MinutesText(total), j.toEnd and j.nodes[n + 1].title or "(no guide)")) end
end


-- the travel times, one a frame: several plans in one frame can come back
-- empty (measured 2026-11-25: after about ten in a frame every leg after
-- failed, all were found one a frame). One a frame still came back empty now
-- and then (Elder Torntusk, 2026-11-26: every leg to him answered when asked
-- again), so an empty leg goes to the back and is asked again once Polestar's
-- 5 s hold on an empty answer is over, RETRIES times before it is no way
local asker = CreateFrame("Frame")
asker:Hide()
asker:SetScript("OnUpdate", function()
	local j = job
	if not j then asker:Hide() return end
	local nav = WC.Use("nav")
	if j.ask <= #j.asks then
		local q = j.asks[j.ask]
		local to = j.nodes[q.to]
		if q.at and GetTime() < q.at then
			-- only legs waiting out the hold are left: wait with them
			for k = j.ask + 1, #j.asks do if not j.asks[k].at then
				j.asks[j.ask], j.asks[k] = j.asks[k], q
				return
			end end
			return
		end
		local s, why = nav.travel(q.from.map, q.from.x, q.from.y, to.map, to.x, to.y)
		if why == "busy" then return end
		if not s and (q.tries or 0) < RETRIES then
			q.tries, q.at = (q.tries or 0) + 1, GetTime() + 6
			table.remove(j.asks, j.ask)
			j.asks[#j.asks + 1] = q
			return
		end
		if not s then
			job = nil
			asker:Hide()
			WC.Say(("%s: Polestar finds no way to %s."):format(j.plan, to.errands and to.errands[1].text or to.title))
			return
		end
		q.into[q.to] = s
		j.ask = j.ask + 1
		return
	end
	asker:Hide()
	local ok, err = pcall(finish)
	if not ok then WC.Say("Routing failed: " .. tostring(err)) end
end)

function E.Route(plan, quiet)
	local nav = WC.Use("nav")
	if not (nav and nav.travel) then return nil, "routing needs Polestar's travel times (nav.travel)" end
	-- the steps at one spot are one stop (every buy at the auction house in one
	-- visit); a step with no place (learn, craft) is done wherever, right after
	-- what it needs
	local nodes, of, loose = {}, {}, {}
	for _, e in ipairs(E.Plan(plan)) do
		if not e.doneAt then
			local p = E.Where(e)
			if not e.place then
				loose[#loose + 1] = e
			elseif not p then
				return nil, e.text .. ": no place found for it yet"
			elseif p.f then
				return nil, e.text .. ": its place is in Polestar's own frame, which the travel times do not take"
			else
				local k
				for i, node in ipairs(nodes) do if sameSpot(node, p) then k = i break end end
				if not k then
					nodes[#nodes + 1] = { map = p.map, x = p.x, y = p.y, errands = {} }
					k = #nodes
				end
				table.insert(nodes[k].errands, e)
				of[e.id] = k
			end
		end
	end
	if #nodes == 0 then return nil, "no open step with a place" end
	local isLoose = {}
	for _, e in ipairs(loose) do isLoose[e.id] = true end
	local band, bor, shl = bit.band, bit.bor, bit.lshift
	local pre = {}
	for k, node in ipairs(nodes) do
		pre[k] = 0
		for _, e in ipairs(node.errands) do
			for _, id in ipairs(e.needs or {}) do
				local open = E.Get(id)
				if open and not open.doneAt then
					if isLoose[id] then return nil, ("%s waits on %s, which has no place"):format(e.text, open.text) end
					if not of[id] then return nil, ("%s needs errand %d, which is not in %s"):format(e.text, id, plan) end
					if of[id] ~= k then pre[k] = bor(pre[k], shl(1, of[id] - 1)) end
				end
			end
		end
	end
	local layers = sets(#nodes, pre)
	if not layers then return nil, ("%d stops leave more than %d ways to weigh"):format(#nodes, MAX) end
	if #layers[#nodes] == 0 then return nil, "the steps' needs go round in a circle" end
	-- before[k]: every stop that must come before k, so legs that can never be
	-- taken are not asked
	local before = {}
	local function closure(k)
		if before[k] then return before[k] end
		before[k] = pre[k]
		for x = 1, #nodes do
			if band(pre[k], shl(1, x - 1)) ~= 0 then before[k] = bor(before[k], closure(x)) end
		end
		return before[k]
	end
	for k = 1, #nodes do closure(k) end
	local guide = WC.Use("guide")
	local toEnd = false
	for _, p in ipairs(guide and guide.places and guide.places(3) or {}) do
		if not p.f then
			nodes[#nodes + 1] = { map = p.map, x = p.x, y = p.y, title = p.title }
			toEnd = true
			break
		end
	end
	local map = C_Map.GetBestMapForUnit("player")
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	if not pos then return nil, "the game does not place you on a map here" end
	local here = { map = map, x = pos.x * 100, y = pos.y * 100 }
	E.Store().routed = E.Store().routed or {}
	E.Store().routed[plan] = true
	local stops = #nodes - (toEnd and 1 or 0)
	local asks, D = {}, {}
	for a = 0, stops do
		D[a] = {}
		for b = 1, #nodes do
			local from = a == 0 and here or nodes[a]
			local can = a ~= b and (b > stops or (a == 0 and before[b] == 0)
				or (a > 0 and band(before[a], shl(1, b - 1)) == 0))
			if can and sameSpot(from, nodes[b]) then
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
	job = { plan = plan, here = here, nodes = nodes, D = D, J = J, asks = asks, ask = 1, toEnd = toEnd, say = not quiet,
		pre = pre, layers = layers, loose = loose }
	asker:Show()
	return true
end

function E.Routed(plan) return plan and E.Store().routed and E.Store().routed[plan] or nil end

function E.RouteText(plan)
	local r = E.Store().routes and E.Store().routes[plan]
	if not r then return plan .. ": not routed" end
	local out = { ("%s, solved %s ago: about %s"):format(plan, E.MinutesText(time() - r.at), E.MinutesText(r.total)) }
	for i, l in ipairs(r.legs) do
		out[#out + 1] = ("%d. %s%s%s  %s"):format(i, l.jump and (l.jump .. ", then ") or "",
			l.guide and "the guide: " or "", l.text, E.MinutesText(l.seconds))
	end
	return table.concat(out, "\n")
end
