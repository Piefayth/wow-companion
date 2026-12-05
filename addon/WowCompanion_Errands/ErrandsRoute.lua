-- The Errands tab (player/research/window-information-design-2026-12-04.md, section 4): a route.
-- Errands are used with the window closed: the arrow carries the stop and its next step. The tab is
-- where a plan is read before setting out and checked off: an itinerary. Its front is the plans
-- (FOLLOWING, the one the arrow follows; WAITING, the other plans; STANDING, errands with no plan),
-- each saying its stops done of all and where the next one is; square follows a plan. A plan is its
-- stops down a vine, a joint and a number at each (ticked and dim when done, the stop headed to lit),
-- its steps under each, always open; beside them the route: the stops on the chosen stop's map as
-- numbered pins, the legs between them, the player's arrow. Cross is the step's one thing (its own
-- button's macro, the errand's press); square is Guide here (WC.Errands.Aim). Places on the tab's
-- stack (WC.ToolPage): the trail says where, circle says where it goes, one cursor every press reads.
local E = WC.Errands
local S = WC.Style
local tool
local SPINE = 34 -- the rows' indent: room for the vine and the stop numbers

local function yards(e)
	local m = E.Measured(e.id)
	return m and m.yards and S.Yards(m.yards) or nil
end
-- a step's place, as a key: steps at one place in a row are one stop
local function placeKey(e)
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
local function headedTo(stops)
	for _, s in ipairs(stops) do if not s.done then return s end end
end
local function following() return E.Store().following end
-- triangle on any row: the tracker under the board hidden or shown again (per character)
local function menu()
	local hidden = E.Store().trackerHidden
	return { { hidden and "Show the tracker" or "Hide the tracker", function() E.SetTracker(hidden and true or false) end } }
end

-- a step's words: the errand's own text (an agent's words, never an ID of ours)
local function stepName(e)
	return e.text or "A step"
end

-- The route beside a plan: its stops on the chosen stop's map (the Compendium's map art when it is
-- loaded), numbered, the legs between them, the player's arrow
local route = {}
local function routeFrame()
	if route.frame then return route.frame end
	local f = CreateFrame("Frame", nil, tool.detail)
	f:SetPoint("TOPLEFT", 0, -34)
	f:SetPoint("TOPRIGHT", -8, -34)
	f:SetHeight(150)
	f:SetClipsChildren(true)
	local A = HarvestChecklist and HarvestChecklist.MapArt
	route.art = A and A.New(f) or nil
	route.pins, route.legs, route.frame = {}, {}, f
	route.arrow = f:CreateTexture(nil, "OVERLAY", nil, 2)
	route.arrow:SetTexture([[Interface\Minimap\MinimapArrow]])
	route.arrow:SetSize(22, 22)
	return f
end
local function drawRoute(stops, chosen)
	local f = routeFrame()
	local map = chosen and chosen.where and chosen.where.map
	if not map then f:Hide() return false end
	f:Show()
	local w, h = f:GetWidth(), f:GetHeight()
	local layer = route.art and route.art:Draw(map)
	local aw, ah = layer and layer.layerWidth or 1002, layer and layer.layerHeight or 668
	local scale = math.min(w / aw, h / ah)
	if route.art then
		route.art:Layout(scale)
		route.art:Shade()
	end
	local ox, oy = (w - aw * scale) / 2, (h - ah * scale) / 2
	local function at(x, y) return ox + x / 100 * aw * scale, -(oy + y / 100 * ah * scale) end
	local n, prev = 0, nil
	for _, s in ipairs(stops) do
		local p = s.where
		if p and p.map == map then
			n = n + 1
			local pin = route.pins[n]
			if not pin then
				pin = { num = S.Font(f, "GameFontNormalLarge"), tick = f:CreateTexture(nil, "OVERLAY", nil, 1) }
				pin.tick:SetTexture([[Interface\RaidFrame\ReadyCheck-Ready]])
				pin.tick:SetSize(16, 16)
				route.pins[n] = pin
			end
			local x, y = at(p.x, p.y)
			pin.num:ClearAllPoints()
			pin.num:SetPoint("CENTER", f, "TOPLEFT", x, y)
			pin.num:SetText(s.done and "" or tostring(s.n))
			local lit = s == chosen
			pin.num:SetTextColor(lit and 1 or 0.95, lit and 0.82 or 0.85, lit and 0 or 0.6)
			pin.num:Show()
			pin.tick:ClearAllPoints()
			pin.tick:SetPoint("CENTER", f, "TOPLEFT", x, y)
			pin.tick:SetShown(s.done)
			if prev then
				local leg = route.legs[n - 1]
				if not leg then
					leg = f:CreateLine(nil, "ARTWORK")
					leg:SetThickness(2)
					route.legs[n - 1] = leg
				end
				leg:SetColorTexture(0.95, 0.8, 0.5, 0.8)
				leg:SetStartPoint("TOPLEFT", f, prev[1], prev[2])
				leg:SetEndPoint("TOPLEFT", f, x, y)
				leg:Show()
			end
			prev = { x, y }
		end
	end
	for i = n + 1, #route.pins do route.pins[i].num:Hide() route.pins[i].tick:Hide() end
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

-- A plan --------------------------------------------------------------------------------------------
local spine = {}
local function planPlace(plan)
	local place = { id = "plan:" .. plan, title = plan, indent = SPINE, empty = "Every step of this plan is done." }
	function place.head()
		local stops = stopsOf(plan)
		local done = 0
		for _, s in ipairs(stops) do if s.done then done = done + 1 end end
		return ("%d of %d stops"):format(done, #stops)
	end
	function place.items()
		local stops = stopsOf(plan)
		local to = headedTo(stops)
		local out = {}
		for _, s in ipairs(stops) do
			for i, e in ipairs(s.steps) do
				local row = { key = "step:" .. e.id, name = stepName(e), e = e, stop = s, dim = e.doneAt ~= nil,
					detail = e.doneAt and "done" or nil, menu = menu() }
				if i == 1 then
					local d = s.where and E.Measured(e.id) and yards(e)
					row.label = ("%s%s"):format(s.name or "A stop", d and ("   " .. d) or (s.where and "" or "   place not read yet"))
				end
				if not e.doneAt and e.press and e.press.macro then
					row.press = { words = e.press.label or "Do it", secure = true, macro = e.press.macro }
				end
				if not e.doneAt and E.Where(e) then
					row.square = { words = "Guide here", fn = function() E.Aim(e) end }
				end
				out[#out + 1] = row
			end
		end
		place.stops, place.to = stops, to
		return out
	end
	-- the vine down the rows, a stop's number on it at each stop's label
	function place.decorate(t)
		local content = t.page.content
		if not spine.line then
			spine.frame = CreateFrame("Frame", nil, content)
			spine.frame:SetWidth(16)
			spine.line = S.VineLine(spine.frame, "", true, true, true)
			spine.marks = {}
		end
		local list = t.list
		local first, last
		for i, top in pairs(list.tops) do
			first = first and math.max(first, top.y) or top.y
			last = last and math.min(last, top.y - top.h) or (top.y - top.h)
		end
		if not first then spine.frame:Hide() return end
		spine.frame:ClearAllPoints()
		spine.frame:SetPoint("TOPLEFT", content, "TOPLEFT", 8, first + 18)
		spine.frame:SetHeight(math.max(16, first - last + 18))
		spine.frame:Show()
		local n = 0
		for i, it in ipairs(t.items) do
			local lt = list.labelTops[i]
			if lt and it.stop then
				n = n + 1
				local m = spine.marks[n]
				if not m then
					m = { num = S.Font(content, "GameFontNormalLarge"), tick = content:CreateTexture(nil, "OVERLAY") }
					m.tick:SetTexture([[Interface\RaidFrame\ReadyCheck-Ready]])
					spine.marks[n] = m
				end
				local s = it.stop
				local big = s == place.to
				m.num:ClearAllPoints()
				m.num:SetPoint("CENTER", content, "TOPLEFT", 16, lt.y - lt.h / 2)
				m.num:SetFontObject(big and "GameFontNormalHuge" or "GameFontNormalLarge")
				m.num:SetText(s.done and "" or tostring(s.n))
				m.num:SetTextColor(big and 1 or 0.85, big and 0.82 or 0.75, big and 0 or 0.55)
				m.num:Show()
				m.tick:ClearAllPoints()
				m.tick:SetPoint("CENTER", content, "TOPLEFT", 16, lt.y - lt.h / 2)
				m.tick:SetSize(18, 18)
				m.tick:SetShown(s.done)
			end
		end
		for i = n + 1, #spine.marks do spine.marks[i].num:Hide() spine.marks[i].tick:Hide() end
	end
	function place.undecorate()
		if spine.frame then spine.frame:Hide() end
		for _, m in ipairs(spine.marks or {}) do m.num:Hide() m.tick:Hide() end
		if route.frame then route.frame:Hide() end
	end
	function place.panel(t, item)
		local stops = place.stops or stopsOf(plan)
		local s = item and item.stop or place.to
		local shown = drawRoute(stops, s)
		local lines = {}
		-- the lines start under the route's map
		t.linesTop = shown and -(34 + route.frame:GetHeight() + 10) or nil
		if s then
			lines[#lines + 1] = { text = s.name or "A stop", kind = "head" }
			local open = 0
			for _, e in ipairs(s.steps) do if not e.doneAt then open = open + 1 end end
			local d = yards(s.steps[1])
			if d then lines[#lines + 1] = { text = d .. " away" } end
			lines[#lines + 1] = { text = open == 0 and "Done here" or (open == 1 and "1 thing to do here" or ("%d things to do here"):format(open)) }
		end
		local text = E.RouteText and E.RouteText(plan)
		if text then lines[#lines + 1] = { text = text, kind = "dim" } end
		t:Lines(lines)
	end
	return place
end

-- The plans ----------------------------------------------------------------------------------------
local front = { id = "plans", title = "Errands", empty = "No errands: ask a conversation for a plan, or add one." }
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
function front.head()
	local n = #plans()
	return n == 1 and "1 plan" or ("%d plans"):format(n)
end
function front.items()
	local out = {}
	local fol = following()
	local first = { following = true, waiting = true, standing = true }
	local function planRow(plan)
		local stops = stopsOf(plan)
		local done = 0
		for _, s in ipairs(stops) do if s.done then done = done + 1 end end
		local to = headedTo(stops)
		local d = to and yards(to.steps[1])
		return { key = "plan:" .. plan, name = plan, right = ("%d/%d"):format(done, #stops),
			detail = to and ("next: %s%s"):format(to.name or "a stop", d and (", " .. d) or "") or "every stop done",
			go = planPlace(plan), menu = menu(), square = plan ~= fol and { words = "Follow", fn = function()
				for _, e in ipairs(E.Plan(plan)) do
					if not e.doneAt and E.Where(e) then return E.Aim(e) end
				end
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
			local row = { key = "errand:" .. e.id, name = stepName(e), e = e, detail = yards(e), menu = menu() }
			if first.standing then row.label, first.standing = "STANDING", false end
			if e.press and e.press.macro then row.press = { words = e.press.label or "Do it", secure = true, macro = e.press.macro } end
			if E.Where(e) then row.square = { words = "Guide here", fn = function() E.Aim(e) end } end
			out[#out + 1] = row
		end
	end
	return out
end
function front.panel(t, item)
	local lines = {}
	if item and item.go then
		lines[#lines + 1] = { text = item.name, kind = "head" }
		lines[#lines + 1] = { text = item.detail or "" }
		lines[#lines + 1] = { text = item.key == "plan:" .. tostring(following()) and "The arrow follows this plan." or "Square follows this plan instead.", kind = "dim" }
	elseif item and item.e then
		local e = item.e
		lines[#lines + 1] = { text = stepName(e), kind = "head" }
		if e.note then lines[#lines + 1] = { text = e.note } end
		local w = E.Where(e)
		if w and w.name then lines[#lines + 1] = { text = w.name } end
	end
	t:Lines(lines)
end

WC.Companion.AddTab("Errands", function(p)
	tool = WC.ToolPage(p, front, "Errands")
	routeFrame()
	route.frame:Hide()
end)
-- the list changed: the page in view drawn again
E.Views[#E.Views + 1] = function() if tool then tool:Draw() end end
