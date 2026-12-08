-- The Errands tab (player/research/window-information-design-2026-12-04.md, section 4): a route.
-- Errands are used with the window closed: the arrow carries the stop and its next step. The tab is
-- where a plan is read before setting out and checked off: an itinerary. Its front is the plans
-- (FOLLOWING, the one the arrow follows; WAITING, the other plans; STANDING, errands with no plan),
-- each saying its stops done of all and where the next one is; square follows a plan. A plan is its
-- stops down a vine, a joint and a number at each (ticked and dim when done, the stop headed to lit),
-- its steps under each (a tick when done, an open ring while not), always open; beside them the route:
-- the stops on the chosen stop's map, a joint at each, the legs between them, the player's arrow. Done
-- steps are dim and skipped; open steps are usable stops (route map and square Guide here, WC.Errands.Aim),
-- with cross pressing their macro while WC.Errands.CanPress allows. Places on the tab's
-- stack (WC.ToolPage): the trail says where and circle says where it goes.
-- The route's map art is Harvest_Checklist's MapArt when it is loaded (OptionalDeps).
-- Tested by `python -I tools/test_errands_route.py`.
local E = WC.Errands
local S = WC.Style
local tool
local SPINE = 34 -- the rows' indent: room for the vine and its joints

local function yards(e)
	local m = E.Measured(e.id)
	return m and m.yards and S.Yards(m.yards) or nil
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
-- A plan is not an errand: only an individual row offers removal.
local function menu(e)
	local hidden = E.Store().trackerHidden
	local actions = { { hidden and "Show the tracker" or "Hide the tracker", function() E.SetTracker(hidden and true or false) end } }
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

-- A mouse click inspects even an errand that cannot currently be performed.
-- The controller still gets its original step press and skip/guide rules.
local function stepActions(row, e)
	if e.doneAt then return end
	local pr = E.Progress and E.Progress(e)
	if pr and pr.got and pr.got > 0 and pr.of and pr.of > 0 then
		row.right = ("%d/%d"):format(pr.got, pr.of)
	end
	if E.Where(e) then
		row.square = { words = "Guide here", fn = function() E.Aim(e) end }
		row.keep = true
	end
	if WC.Mouse() then
		row.keep = true
		return
	end
	local can, why, press = E.CanPress(e, true) -- true: a row whose read went stale (a failed buy drops it) asks the house again, or it stays grey
	if can then row.press = press or E.PressOf(e) elseif why then row.cant = why end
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
-- Inline commands belong to the errand clicked, never the last row hovered.
local selected, selectedPlace, paintCommand
local function panelSubject(t, item)
	local it = t:Chosen()
	if WC.Mouse() and selected and t:Top() == selectedPlace and it and it.e == selected
		and E.Get(selected.id) == selected and not selected.doneAt then return it end
	selected, selectedPlace = nil, nil
	return item
end
local function drawRoute(stops, chosen, to)
	local f = routeFrame()
	local map = chosen and chosen.where and chosen.where.map
	if not map then f:Hide() return false end
	f:Show()
	local w = math.max(40, tool.detailWidth - 8)
	local height = math.floor(w * MAP_SHAPE + 0.5)
	if selected and (selected.press or selected.done.bought) then height = math.min(height, math.max(1, tool.detail:GetHeight()/2)) end
	f:SetHeight(height)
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
	local place = { id = "plan:" .. plan, title = plan, planName = plan, indent = SPINE, empty = "All done",
		mouseSelected = function(it) return selected and it.e == selected end }
	function place.head() return stopsDone(stopsOf(plan)) end
	function place.items()
		local stops = stopsOf(plan)
		local to = headedTo(stops, plan)
		local out = {}
		for _, s in ipairs(stops) do
			for i, e in ipairs(s.steps) do
				-- a step unboxed: a tick when done, an open ring while not, both in the joints' bronze
				local row = { key = "step:" .. e.id, name = stepName(e), detail = E.FailedWords(e), e = e, stop = s, dim = e.doneAt ~= nil, menu = menu(e),
					icon = e.doneAt and "common-icon-checkmark" or "talents-node-circle-gray", atlas = true, iconSize = 14,
					tint = e.doneAt and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 } }
				if i == 1 then
					-- the stop: in the title face, larger than its steps, its distance at its line's end
					-- (any of its steps' measure: they stand at one place)
					local d
					for _, x in ipairs(s.steps) do d = d or yards(x) end
					row.label = { text = s.name or "A stop", right = d or (s.where and "" or "place not read yet"), big = true }
				end
				stepActions(row, e)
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
		item = panelSubject(t, item)
		local stops = place.stops or stopsOf(plan)
		local s = item and item.stop or place.to
		local shown = drawRoute(stops, s, place.to)
		local lines = {}
		-- the lines start under the route's map
		t.linesTop = shown and -(route.frame:GetHeight() + 12) or nil
		if not selected and item and (item.e.done.posted or item.e.done.bought) and not item.e.doneAt then
			local _, terms = E.PressOf(item.e, true)
			lines[#lines + 1] = { text = terms }
		end
		if s then
			lines[#lines + 1] = { text = s.name or "A stop", kind = "title" }
			local open = 0
			for _, e in ipairs(s.steps) do if not e.doneAt then open = open + 1 end end
			local d = yards(s.steps[1])
			if d then lines[#lines + 1] = { text = "Away", value = d } end
			lines[#lines + 1] = open == 0 and { text = "Done" } or { text = "To do", value = tostring(open) }
		end
		if selected and selected.note then lines[#lines+1] = {text=selected.note, wrap=true} end
		if not paintCommand(t) then t:Lines(lines) end
	end
	return place
end

-- The plans: rows across the page, each its stops done of all and where the next is; what the row is
-- written under the rows ------------------------------------------------------------------------------
local front = { id = "plans", title = "Plans", empty = "No plans",
	icon = function() return "Waypoint-MapPin-Untracked", true end,
	mouseSelected = function(it) return selected and it.e == selected end }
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
		local d = to and yards(to.steps[1])
		local states, done = {}, 0
		for i, s in ipairs(stops) do
			states[i] = s.done and "done" or s == to and "next" or false
			if s.done then done = done + 1 end
		end
		return { key = "plan:" .. plan, name = plan, right = ("%d of %d"):format(done, #stops), plan = plan,
			slab = { stops = states, next = to and ("%s%s"):format(to.name or "A stop", d and ("   " .. d) or "") or "Done" },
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
			local row = { key = "errand:" .. e.id, name = stepName(e), detail = E.FailedWords(e), e = e, right = yards(e), menu = menu(e) }
			if first.standing then row.label, first.standing = "STANDING", false end
			stepActions(row, e)
			out[#out + 1] = row
		end
	end
	return out
end
-- beside the plans: the route of the plan under the cursor on its next stop's map, and that stop;
-- a standing errand, where it is; no plans, the map of where the player stands
function front.panel(t, item)
	item = panelSubject(t, item)
	local lines = {}
	if item and item.plan then
		local stops = stopsOf(item.plan)
		local to = headedTo(stops, item.plan)
		local shown = drawRoute(stops, to, to)
		t.linesTop = shown and -(route.frame:GetHeight() + 12) or nil
		if to then
			lines[#lines + 1] = { text = to.name or "A stop", kind = "title" }
			local d = yards(to.steps[1])
			if d then lines[#lines + 1] = { text = "Away", value = d } end
			local open = 0
			for _, e in ipairs(to.steps) do if not e.doneAt then open = open + 1 end end
			lines[#lines + 1] = { text = "To do", value = tostring(open) }
		end
	else
		local e = item and item.e
		if not selected and e and (e.done.posted or e.done.bought) and not e.doneAt then
			local _, terms = E.PressOf(e, true)
			lines[#lines + 1] = { text = terms }
		end
		local w = e and E.Where(e)
		local map = w and w.map or C_Map.GetBestMapForUnit("player")
		local shown = map and drawRoute(w and { { where = w, n = 1, done = e.doneAt ~= nil } } or {}, { where = { map = map } }, nil)
		t.linesTop = shown and -(route.frame:GetHeight() + 12) or nil
		if e and e.note then lines[#lines + 1] = { text = e.note } end
		if w and w.name then lines[#lines + 1] = { text = w.name } end
	end
	if not paintCommand(t) then t:Lines(lines) end
end
local accept, playerPress = nil, WC.Press
function WCErrandAccept()
	local confirm = accept
	accept = nil
	if confirm then playerPress("errand", confirm) end
end
local function mouseControls(p)
	local tracker = S.Button(tool.head)
	tracker:SetPoint("RIGHT", tool.head, "RIGHT", -S.HEAD_END, 0)
	WC.MarkIgnored(tracker)
	tracker:SetScript("OnClick", function() E.SetTracker(not not E.Store().trackerHidden); tool:Draw() end)
	local guide = S.Button(tool.head)
	WC.MarkIgnored(guide)
	guide:SetLabel("Guide here")
	guide:SetScript("OnClick", function()
		if selected and E.Get(selected.id) == selected and not selected.doneAt and E.Where(selected) then
			E.Aim(selected)
			tool:Draw()
		end
	end)
	guide:Hide()
	local follow = S.Button(tool.head)
	WC.MarkIgnored(follow)
	follow:SetLabel("Follow plan")
	follow:SetScript("OnClick", function()
		local plan = tool:Top().planName
		local dest = plan and nextDestination(plan)
		if dest then
			E.Aim(dest)
			tool:Draw()
		end
	end)
	follow:Hide()

	-- The scroll content stays unprotected. Its marker locates a separate, clipped
	-- hardware surface in screen coordinates; neither secure parent nor anchor touches the page.
	local scroll = CreateFrame("ScrollFrame", nil, tool.detail)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(1,1)
	scroll:SetScrollChild(content)
	scroll:Hide()
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self,delta)
		self:SetVerticalScroll(math.max(0,math.min(self:GetVerticalScrollRange(),self:GetVerticalScroll()-delta*32)))
	end)
	local words = S.Font(content, S.FONT.row)
	words:SetPoint("TOPLEFT", 0, 0)
	words:SetJustifyH("LEFT")
	words:SetWordWrap(true)
	local marker = CreateFrame("Frame", nil, content)
	marker:SetSize(1,1)
	marker:Hide()
	local clip = CreateFrame("Frame", nil, UIParent)
	clip:SetClipsChildren(true)
	clip:EnableMouse(false)
	local action = CreateFrame("Button", nil, clip, "SecureActionButtonTemplate,SecureHandlerStateTemplate")
	S.ButtonLook(action)
	WC.MarkIgnored(action)
	action:SetAttribute("type1", "macro")
	action:SetAttribute("useOnKeyDown", false)
	action:RegisterForClicks("LeftButtonUp")
	action:SetAttribute("_onstate-fight", [[if newstate == "combat" then self:SetAttribute("macrotext1", nil); self:Hide() end]])
	RegisterStateDriver(action, "fight", "[combat] combat; free")
	action:Hide()
	local down, downAt
	local function record()
		local e = selected
		if not (e and tool:Top()==selectedPlace and E.Get(e.id) == e and not e.doneAt and p:IsVisible() and WC.Mouse()
			and not InCombatLockdown()) then return end
		local can, _, press = E.CanPress(e)
		if not can then return end
		press = press or E.PressOf(e)
		if press and (not press.ready or press.ready()) then return e, press end
	end
	local function matches(e, press)
		return e and e == action.errand and press.words == action.words
			and press.macro == action.cmd and press.expect == action.expect
	end
	action:HookScript("OnMouseDown", function(_, btn)
		local e, press = record()
		down = btn == "LeftButton" and matches(e, press) and e or nil
		downAt = down and GetTime() or nil
	end)
	local function disarm() down, downAt, accept = nil, nil, nil end
	action:HookScript("OnLeave", disarm)
	action:HookScript("OnHide", disarm)
	action:HookScript("PreClick", function(self, btn)
		local start, at = down, downAt
		down, downAt = nil, nil
		if InCombatLockdown() then return end
		self:SetAttribute("macrotext1", nil)
		local e, press = record()
		if not (btn == "LeftButton" and start and start == e and matches(e, press)) then return end
		if press.hold and press.hold > 0 and (not at or GetTime() - at < press.hold) then return end
		if press.before then press.before() end
		if press.macro then self:SetAttribute("macrotext1", press.macro)
		elseif press.secure then
			accept = function()
				local current, now = record()
				if current == e and matches(current, now) and now.expect == press.expect then now.fn() end
			end
			self:SetAttribute("macrotext1", "/run WCErrandAccept()")
		elseif press.fn then press.fn() end
	end)
	action:HookScript("PostClick", function(self)
		accept = nil
		if not InCombatLockdown() then self:SetAttribute("macrotext1", nil) end
		tool:Later()
	end)
	local lx, ly, lw, lh, ax, ay, scale, level, strata
	local function position()
		if InCombatLockdown() then return end
		local x,y,w,h = scroll:GetRect()
		local left,bottom = marker:GetRect()
		if not (x and left and p:IsVisible() and WC.Mouse() and action.errand == selected and selectedPlace == tool:Top()) then action:Hide(); return end
		local k = scroll:GetEffectiveScale()/UIParent:GetEffectiveScale()
		local z, layer = content:GetFrameLevel()+12, scroll:GetFrameStrata()
		if x~=lx or y~=ly or w~=lw or h~=lh or left~=ax or bottom~=ay or k~=scale or level~=z or strata~=layer then
			disarm()
			lx,ly,lw,lh,ax,ay,scale,level,strata=x,y,w,h,left,bottom,k,z,layer
			clip:SetScale(k)
			clip:SetFrameStrata(layer)
			clip:SetFrameLevel(z)
			clip:ClearAllPoints()
			clip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
			clip:SetSize(w,h)
			action:ClearAllPoints()
			action:SetPoint("LEFT",clip,"BOTTOMLEFT",left-x,bottom-y)
		end
		action:SetShown(bottom-y+action:GetHeight()/2 > 0 and bottom-y-action:GetHeight()/2 < h)
	end
	marker:SetScript("OnUpdate", position)
	marker:SetScript("OnHide", function() disarm(); if not InCombatLockdown() then action:Hide() end end)
	paintCommand = function(t)
		local e = selected
		if not (e and (e.press or e.done.bought) and WC.Mouse()) then
			down, action.errand = nil, nil
			scroll:Hide()
			if not InCombatLockdown() then action:Hide() end
			return false
		end
		local can, why, press, terms = E.CanPress(e, true)
		if can and not press then press, terms = E.PressOf(e, true) end
		if can and press and press.ready and not press.ready() then can, why = false, "Waiting for the auction house" end
		local label = press and press.words or (e.press and e.press.label) or "Buy"
		local parts = {stepName(e)}
		local where = E.Where(e)
		for _, v in ipairs({where and where.name or "", e.note or "", terms or "", E.FailedWords(e) or "", not can and why or ""}) do
			if v ~= "" then parts[#parts+1] = v end
		end
		t:Lines({})
		local width = math.max(1,t.detailWidth-8)
		scroll:ClearAllPoints()
		scroll:SetPoint("TOPLEFT", t.detail, "TOPLEFT", 0, t.linesTop or 0)
		scroll:SetPoint("BOTTOMRIGHT", t.detail, "BOTTOMRIGHT", -8, 0)
		words:SetWidth(width); words:SetText(table.concat(parts,"\n"))
		local y = words:GetStringHeight()+8
		content:SetSize(width,y+44)
		if action.errand ~= e then scroll:SetVerticalScroll(0) end
		if not matches(e, press or {}) or not can then down = nil end
		action.errand, action.words = e, label
		action.cmd, action.expect = press and press.macro, press and press.expect
		scroll:Show()
		if not InCombatLockdown() then
			action:SetLabel(label)
			action:SetWidth(math.min(action:GetWidth(), math.max(1,width-32)))
			action:SetEnabled(not not (can and press))
			marker:ClearAllPoints()
			marker:SetPoint("BOTTOMLEFT",content,"TOPLEFT",16,-y-action:GetHeight()/2)
			marker:Show()
			position()
		end
		return true
	end
	p.mouseRows = {
		header = function()
			if not WC.Mouse() then
				tracker:Hide(); guide:Hide(); follow:Hide()
				return 0
			end
			tracker:Show()
			tracker:SetLabel(E.Store().trackerHidden and "Show tracker" or "Hide tracker")
			local used = tracker:GetWidth() + 12
			local anchor = tracker
			local showGuide = selected and selectedPlace == tool:Top() and E.Get(selected.id) == selected and not selected.doneAt and E.Where(selected)
			guide:SetShown(not not showGuide)
			if showGuide then
				guide:ClearAllPoints()
				guide:SetPoint("RIGHT", anchor, "LEFT", -6, 0)
				used = used + guide:GetWidth() + 6
				anchor = guide
			end
			local plan = tool:Top().planName
			local showFollow = plan and following() ~= plan and nextDestination(plan)
			follow:SetShown(not not showFollow)
			if showFollow then
				follow:ClearAllPoints()
				follow:SetPoint("RIGHT", anchor, "LEFT", -6, 0)
				used = used + follow:GetWidth() + 6
			end
			return used
		end,
		open = function(it)
			if it.go then tool:Push(it.go)
			elseif it.e and E.Get(it.e.id) == it.e and not it.e.doneAt then
				-- a click selects, and clicking it again keeps it selected: no Blizzard list
				-- deselects on a second click (the player, 2026-12-08)
				selected, selectedPlace = it.e, tool:Top()
				tool:Draw()
			end
		end,
		menu = function(it, owner)
			if not owner or not (it.plan or it.e) then return end
			local page, e = tool:Top(), it.e
			local function current()
				return p:IsVisible() and WC.Mouse() and tool:Top() == page and owner:IsVisible()
					and owner.entry and owner.entry.key == it.key and (not e or E.Get(e.id) == e and not e.doneAt)
			end
			MenuUtil.CreateContextMenu(owner, function(_, m)
				m:CreateTitle(it.name)
				if it.plan then
					m:CreateButton("Open plan", function() if current() then tool:Push(it.go) end end)
					if it.square then m:CreateButton("Follow plan", function() if current() and following() ~= it.plan then it.square.fn() end end) end
				elseif e then
					if E.Where(e) then m:CreateButton("Guide here", function() if current() and E.Where(e) then E.Aim(e) end end) end
					local remove = m:CreateButton("Remove errand")
					remove:CreateTitle(stepName(e))
					remove:CreateButton("Confirm removal", function() if current() then E.Remove(e.id) end end)
				end
			end)
		end,
	}
	tracker:Hide()
	p:HookScript("OnHide", function() selected, selectedPlace, down = nil, nil, nil end)
end

WC.Companion.AddTab("Errands", function(p)
	-- the errands changed or were measured again: the place shown drawn again
	-- (the house and the mailbox opening and closing change which steps can be pressed)
	tool = WC.ToolPage(p, front, "Errands", { "INPUT_MODE", "ERRANDS_CHANGED", "ERRANDS_MEASURED", "AH_BUY", "AH_LOOK", "AUCTION_POST", "AUCTION_POST_ENDED" },
		{ "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" })
	mouseControls(p)
	routeFrame()
	route.frame:Hide()
end)
