-- The Errands tab (player/research/window-information-design-2026-12-04.md, section 4): a route.
-- Errands are used with the window closed: the arrow carries the stop and its next step. The tab is
-- where a plan is read before setting out and checked off: an itinerary. Its front is the plans
-- (FOLLOWING, the one the arrow follows; WAITING, the other plans; STANDING, errands with no plan),
-- each saying its stops done of all and where the next one is; square follows a plan. A plan is its
-- stops down a vine, a joint and a number at each (ticked when done, the stop headed to lit), its
-- steps under each (a tick when done, an open ring while not), always open; beside them the route:
-- the stops on the chosen stop's map, a joint at each, the legs between them, the player's arrow. Every
-- errand is a state row (Style.StateRow) saying WC.Errands.State, the one state every view says: its
-- name and progress, its state's words in their tone and its distance, in fixed columns. An errand is
-- always a stop and never dim, done or waiting too (the player, 2026-12-09: "you always want to be able
-- to select it to manage it"): only its verb greys (cross, the press, with its one word why not), while
-- square (Guide here, WC.Errands.Aim) and its menu stay live. Selecting an errand is what reads the
-- house for it (WC.Errands.Select). Places on the tab's stack (WC.ToolPage): the trail says where and
-- circle says where it goes.
-- The route's map art is Harvest_Checklist's MapArt when it is loaded (OptionalDeps).
-- Tested by `python -I tools/test_errands_route.py`.
local E = WC.Errands
local S = WC.Style
local tool
local SPINE = 34 -- the rows' indent: room for the vine and its joints

-- an errand's distance, wherever it is said (its row's fixed column, a stop's label, the panel's Away
-- line, laid whether it is known yet or not: it came with the first measure and moved what was under
-- it, 2026-12-09): its yards; "…" until it is first measured; blank where it cannot be (no place,
-- another continent, an instance)
local function away(e)
	if not E.Where(e) then return "" end
	local m = E.Measured(e.id)
	if not m then return "…" end
	return m.yards and S.Yards(m.yards) or ""
end
-- a step's place, as a key: steps at one resolved spot (e.at, matching Route.lua) or place in a row are one stop
local function placeKey(e)
	local w = e.at
	if w and w.map and w.x and w.y then
		return ("at:%d:%.2f:%.2f"):format(w.map, w.x, w.y)
	end
	local p = e.place or {}
	if p.npc then return "npc:" .. p.npc end
	if p.object then return "object:" .. p.object end
	if p.sells then return "sells:" .. p.sells end
	if p.nearest then return "nearest:" .. p.nearest .. ":" .. tostring(p.line or "") end
	if p.map then return ("point:%s:%d:%d"):format(p.map, math.floor((p.x or 0) + 0.5), math.floor((p.y or 0) + 0.5)) end
	return "step:" .. e.id
end
-- a plan's stops: { { n, key, name, steps = { e, ... }, done (every step done), where } } in step order
local function stopsOf(plan)
	local stops = {}
	for _, e in ipairs(E.Plan(plan)) do
		local key = placeKey(e)
		local last = stops[#stops]
		if not (last and last.key == key) then
			local w = E.Where(e)
			last = { n = #stops + 1, key = key, name = w and w.name or e.text, where = w, steps = {}, done = true }
			stops[#stops + 1] = last
		end
		last.steps[#last.steps + 1] = e
		if not e.doneAt then last.done = false end
	end
	return stops
end
local function headedTo(stops, plan)
	local cur = plan and E.CurrentStep and E.CurrentStep(plan)
	if cur then
		for _, s in ipairs(stops) do
			for _, e in ipairs(s.steps) do if e == cur then return s end end
		end
	end
	for _, s in ipairs(stops) do if not s.done then return s end end
end
local function following() return E.Store().following end
local function nextDestination(plan)
	if E.CurrentStep then return E.CurrentStep(plan, true) end
	for _, e in ipairs(E.Plan(plan)) do
		if not e.doneAt and E.Where(e) then return e end
	end
end
-- A plan is not an errand: only an individual row offers removal. The tracker is the page's (its
-- header button with the mouse, the page's verbs; in the controller's menu of every row).
local function trackerVerb()
	local hidden = E.Store().trackerHidden
	return { label = hidden and "Show tracker" or "Hide tracker", run = function() E.SetTracker(hidden and true or false) end }
end
local function menu(e)
	local hidden = E.Store().trackerHidden
	local actions = { { hidden and "Show the tracker" or "Hide the tracker", function() E.SetTracker(hidden and true or false) end, page = true } }
	if e and not e.doneAt then
		actions[#actions + 1] = { "Remove errand", function()
			if E.Get(e.id) == e and not e.doneAt then E.Remove(e.id) end
		end, hold = WC.HOLD }
	end
	return actions
end

-- a step's words: the errand's own text (an agent's words, never an ID of ours)
local function stepName(e)
	return e.text or "A step"
end

-- An errand's row: a thing, always a stop, its state as WC.Errands.State says it (distance: its fixed
-- column's words). Cross is its verb, greyed with its word when it cannot act; square guides there.
local function stateRow(row, e, distance)
	row.thing = true
	local st = E.State(e)
	row.state = { words = st.words, tone = st.tone, count = st.count, away = distance }
	row.wait, row.cant = st.wait, st.cant
	row.press = st.press or (st.cant and { words = st.verb }) or nil
	if not e.doneAt and E.Where(e) then row.square = { words = "Guide here", fn = function() E.Aim(e) end } end
end
-- an errand's state in the panel: its words in their tone, how far along
local function stateLines(lines, e)
	local st = E.State(e)
	lines[#lines + 1] = { text = S.StateRow.Coloured(st.words, st.tone), wrap = false }
	if st.count then lines[#lines + 1] = { text = "Progress", value = st.count } end
end

-- A stop's joint, on the vine and on the route alike: Style.lua's (S.Joint), the stop headed to lit
local JOINT = S.JOINT
-- lit: the stop headed to (on the vine); chosen: the cursor's stop on the route's map, lit whatever
-- its state (a done stop under the cursor shows its number lit, never only its tick)
local function setJoint(j, parent, x, y, s, lit, size, chosen)
	j:Set(parent, x, y, s.n, chosen and "next" or s.done and "done" or lit and "next" or nil, size)
end

-- The route beside a plan: its stops on the chosen stop's map (the Compendium's map art when it is
-- loaded), a joint at each, the legs between them, the player's arrow, in a thin bronze frame
local route = {}
local MAP_SHAPE = 120 / 190
local MANY, BEAD = 9, 9 -- more stops than MANY on one map are beads BEAD wide
local function routeFrame()
	if route.frame then return route.frame end
	local f = CreateFrame("Frame", nil, tool.detail)
	f:SetPoint("TOPLEFT", 0, 0)
	f:SetPoint("TOPRIGHT", -8, 0)
	f:SetHeight(120)
	f:SetClipsChildren(true)
	for i, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local r = f:CreateTexture(nil, "OVERLAY", nil, 3)
		r:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.8)
		r:SetPoint(edge[1])
		r:SetPoint(edge[2])
		if i <= 2 then r:SetHeight(1) else r:SetWidth(1) end
	end
	local A = HarvestChecklist and HarvestChecklist.MapArt
	route.art = A and A.New(f) or nil
	route.pins, route.legs, route.frame = {}, {}, f
	route.arrow = f:CreateTexture(nil, "OVERLAY", nil, 2)
	route.arrow:SetTexture([[Interface\Minimap\MinimapArrow]])
	route.arrow:SetSize(22, 22)
	return f
end
local function drawRoute(stops, chosen, to)
	local f = routeFrame()
	local map = chosen and chosen.where and chosen.where.map
	if not map then f:Hide() return false end
	f:Show()
	local w = math.max(40, tool.detailWidth - 8)
	f:SetHeight(math.floor(w * MAP_SHAPE + 0.5))
	local h = f:GetHeight()
	local layer = route.art and route.art:Draw(map)
	local aw, ah = layer and layer.layerWidth or 1002, layer and layer.layerHeight or 668
	-- the art covers its frame (cropped by the frame's clip, never letterboxed)
	local scale = math.max(w / aw, h / ah)
	if route.art then
		route.art:Layout(scale)
		route.art:Shade()
	end
	local ox, oy = (w - aw * scale) / 2, (h - ah * scale) / 2
	local function at(x, y) return ox + x / 100 * aw * scale, -(oy + y / 100 * ah * scale) end
	-- the lit pin is the cursor's stop (the stop headed to when the cursor is on none: the caller's
	-- chosen), following it step by step (it stayed on the stop headed to: the player, 2026-12-05);
	-- a route of many stops: beads, the cursor's stop alone a whole numbered joint
	local here = 0
	for _, s in ipairs(stops) do if s.where and s.where.map == map then here = here + 1 end end
	local beads = here > MANY
	local n, prev = 0, nil
	for _, s in ipairs(stops) do
		local p = s.where
		if p and p.map == map then
			n = n + 1
			route.pins[n] = route.pins[n] or S.Joint(f)
			local x, y = at(p.x, p.y)
			setJoint(route.pins[n], f, x, y, s, false, (beads and s ~= chosen) and BEAD or nil, s == chosen)
			if prev then
				local leg = route.legs[n - 1]
				if not leg then
					leg = f:CreateLine(nil, "ARTWORK")
					leg:SetThickness(2)
					route.legs[n - 1] = leg
				end
				leg:SetColorTexture(S.GOLD[1], S.GOLD[2], S.GOLD[3], 0.85)
				leg:SetStartPoint("TOPLEFT", f, prev[1], prev[2])
				leg:SetEndPoint("TOPLEFT", f, x, y)
				leg:Show()
			end
			prev = { x, y }
		end
	end
	for i = n + 1, #route.pins do route.pins[i]:Hide() end
	for i = math.max(n, 1), #route.legs do route.legs[i]:Hide() end
	local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
	if pos then
		local x, y = at(pos.x * 100, pos.y * 100)
		route.arrow:ClearAllPoints()
		route.arrow:SetPoint("CENTER", f, "TOPLEFT", x, y)
		route.arrow:SetRotation(GetPlayerFacing and GetPlayerFacing() or 0)
		route.arrow:Show()
	else
		route.arrow:Hide()
	end
	return true
end
local function stopsDone(stops)
	local done = 0
	for _, s in ipairs(stops) do if s.done then done = done + 1 end end
	return ("%d of %d stops"):format(done, #stops)
end

-- A plan --------------------------------------------------------------------------------------------
local spine = { joints = {}, runs = {} }
local function planPlace(plan)
	local place = { id = "plan:" .. plan, title = plan, planName = plan, indent = SPINE, empty = "All done" }
	-- going in: the controller's cursor on the step headed to (done steps are stops too); the mouse
	-- selects nothing until a click
	function place.enter(t)
		if WC.Mouse() then return end
		local cur = E.CurrentStep(plan)
		if cur then t.chosen = "step:" .. cur.id end
	end
	-- the mouse's page verbs: follow this plan, and the tracker
	function place.verbs()
		local dest = following() ~= plan and nextDestination(plan)
		local out = {}
		if dest then out[1] = { label = "Follow plan", run = function()
			local e = nextDestination(plan)
			if e then E.Aim(e) end
		end } end
		out[#out + 1] = trackerVerb()
		return out
	end
	function place.head() return stopsDone(stopsOf(plan)) end
	function place.items()
		local stops = stopsOf(plan)
		local to = headedTo(stops, plan)
		local out = {}
		for _, s in ipairs(stops) do
			for i, e in ipairs(s.steps) do
				-- a step unboxed: a tick when done, an open ring while not, both in the joints' bronze
				local row = { key = "step:" .. e.id, name = stepName(e), e = e, stop = s, menu = menu(e),
					icon = e.doneAt and "common-icon-checkmark" or "talents-node-circle-gray", atlas = true, iconSize = 14,
					tint = e.doneAt and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 } }
				if i == 1 then
					-- the stop: in the title face, larger than its steps, its distance at its line's end
					-- (its first step's: they stand at one place); its steps' rows leave theirs blank
					row.label = { text = s.name or "A stop", right = away(s.steps[1]), big = true }
				end
				stateRow(row, e, "")
				out[#out + 1] = row
			end
		end
		place.stops, place.to = stops, to
		return out
	end
	-- the vine down the rows: a joint at each stop's label, the vine running between them
	function place.decorate(t)
		local content = t.page.content
		local list = t.list
		local at = {}
		for i, it in ipairs(t.items) do
			local lt = list.labelTops[i]
			if lt and it.stop then at[#at + 1] = { y = lt.y - lt.h + 14, s = it.stop } end -- the stop name's middle
		end
		local x = 16
		for k, a in ipairs(at) do
			spine.joints[k] = spine.joints[k] or S.Joint(content)
			setJoint(spine.joints[k], content, x, a.y, a.s, a.s == place.to)
			-- the vine from under this joint to the next one's; from the last, down past its last step
			local nxt = at[k + 1]
			local last = list.tops[#t.items]
			local foot = nxt and (nxt.y + JOINT / 2 + 1) or (last and (last.y - last.h) or a.y - JOINT)
			local run = spine.runs[k]
			if not run then
				-- 2 px in the joints' bronze: wire has weight, never a hairline (visual critique r3)
				run = content:CreateTexture(nil, "ARTWORK")
				run:SetWidth(2)
				run:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 1)
				spine.runs[k] = run
			end
			run:ClearAllPoints()
			run:SetPoint("TOP", content, "TOPLEFT", x, a.y - JOINT / 2 - 1)
			run:SetPoint("BOTTOM", content, "TOPLEFT", x, math.min(foot, a.y - JOINT / 2 - 8))
			run:Show()
		end
		for k = #at + 1, #spine.joints do spine.joints[k]:Hide() end
		for k = #at + 1, #spine.runs do spine.runs[k]:Hide() end
	end
	function place.undecorate()
		for _, j in ipairs(spine.joints) do j:Hide() end
		for _, r in ipairs(spine.runs) do r:Hide() end
		if route.frame then route.frame:Hide() end
	end
	function place.panel(t, item)
		local stops = place.stops or stopsOf(plan)
		local s = item and item.stop or place.to
		local shown = drawRoute(stops, s, place.to)
		local lines = {}
		-- the lines start under the route's map
		t.linesTop = shown and -(route.frame:GetHeight() + 12) or nil
		E.Select(item and item.e)
		if item then stateLines(lines, item.e) end
		if s then
			lines[#lines + 1] = { text = s.name or "A stop", kind = "title" }
			local open = 0
			for _, e in ipairs(s.steps) do if not e.doneAt then open = open + 1 end end
			lines[#lines + 1] = { text = "Away", value = away(s.steps[1]) }
			lines[#lines + 1] = open == 0 and { text = "Done" } or { text = "To do", value = tostring(open) }
		end
		if WC.Mouse() and item and item.e.note then lines[#lines + 1] = { text = item.e.note, wrap = true } end
		t:Lines(lines)
	end
	return place
end

-- The plans: rows across the page, each its stops done of all and where the next is; what the row is
-- written under the rows ------------------------------------------------------------------------------
local front = { id = "plans", title = "Plans", empty = "No plans",
	icon = function() return "Waypoint-MapPin-Untracked", true end }
function front.verbs() return { trackerVerb() } end
local function plans()
	local order, seen = {}, {}
	for _, e in ipairs(E.List()) do
		if e.plan and not seen[e.plan] then
			seen[e.plan] = true
			order[#order + 1] = e.plan
		end
	end
	return order
end

function front.items()
	local out = {}
	local fol = following()
	local first = { following = true, waiting = true, standing = true }
	-- a plan: a slab (Style.lua's), its route small along its foot and what comes next
	local function planRow(plan)
		local stops = stopsOf(plan)
		local to = headedTo(stops, plan)
		local states, done = {}, 0
		for i, s in ipairs(stops) do
			states[i] = s.done and "done" or s == to and "next" or false
			if s.done then done = done + 1 end
		end
		return { key = "plan:" .. plan, name = plan, right = ("%d of %d"):format(done, #stops), plan = plan,
			slab = { stops = states, next = to and (to.name or "A stop") or "Done", away = to and away(to.steps[1]) or "" },
			go = planPlace(plan), menu = menu(), square = plan ~= fol and nextDestination(plan) and { words = "Follow", fn = function()
				local e = nextDestination(plan)
				if e then E.Aim(e) end
			end } or nil }
	end
	for _, plan in ipairs(plans()) do
		local row = planRow(plan)
		if plan == fol then
			row.label = "FOLLOWING"
			table.insert(out, 1, row)
		else
			if first.waiting then row.label, first.waiting = "WAITING", false end
			out[#out + 1] = row
		end
	end
	-- WAITING's label belongs to the first waiting plan, under the one followed
	for _, e in ipairs(E.List()) do
		if not e.plan then
			local row = { key = "errand:" .. e.id, name = stepName(e), e = e, menu = menu(e) }
			if first.standing then row.label, first.standing = "STANDING", false end
			stateRow(row, e, away(e))
			out[#out + 1] = row
		end
	end
	return out
end
-- beside the plans: the route of the plan under the cursor on its next stop's map, and that stop;
-- a standing errand, where it is; no plans, the map of where the player stands
function front.panel(t, item)
	local lines = {}
	E.Select(item and item.e)
	if item and item.plan then
		local stops = stopsOf(item.plan)
		local to = headedTo(stops, item.plan)
		local shown = drawRoute(stops, to, to)
		t.linesTop = shown and -(route.frame:GetHeight() + 12) or nil
		if to then
			lines[#lines + 1] = { text = to.name or "A stop", kind = "title" }
			lines[#lines + 1] = { text = "Away", value = away(to.steps[1]) }
			local open = 0
			for _, e in ipairs(to.steps) do if not e.doneAt then open = open + 1 end end
			lines[#lines + 1] = { text = "To do", value = tostring(open) }
		end
	else
		local e = item and item.e
		if e then stateLines(lines, e) end
		local w = e and E.Where(e)
		local map = w and w.map or C_Map.GetBestMapForUnit("player")
		local shown = map and drawRoute(w and { { where = w, n = 1, done = e.doneAt ~= nil } } or {}, { where = { map = map } }, nil)
		t.linesTop = shown and -(route.frame:GetHeight() + 12) or nil
		if e and e.note then lines[#lines + 1] = { text = e.note } end
		if w and w.name then lines[#lines + 1] = { text = w.name } end
	end
	t:Lines(lines)
end

WC.Companion.AddTab("Errands", function(p)
	-- the errands changed or were measured again, the house read: the place shown drawn again (the house
	-- and the mailbox opening and closing change which steps can be pressed; an item's key come, "Loading")
	tool = WC.ToolPage(p, front, "Errands", { "INPUT_MODE", "ERRANDS_CHANGED", "ERRANDS_MEASURED", "AH_BUY", "AH_LOOK", "AUCTION_POST", "AUCTION_POST_ENDED" },
		{ "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
			"ITEM_KEY_ITEM_INFO_RECEIVED" })
	routeFrame()
	route.frame:Hide()
end)
