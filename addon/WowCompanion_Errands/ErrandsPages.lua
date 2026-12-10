-- Shared WC.Pages provider for Errands ("errands", "plan:<name>", "errand:<id>"):
-- draws the same plans, stops, route maps and live WC.Errands.State rows as ErrandsRoute.lua,
-- with onward links to plans, errands, items, NPCs and objects. Dev-load safe.
if not (WC.Pages and WC.Pages.Register and WC.Errands) then return end

local E = WC.Errands
local S = WC.Style

local function away(e)
	if not E.Where(e) then return "" end
	local m = E.Measured(e.id)
	if not m then return "…" end
	return m.yards and S.Yards(m.yards) or ""
end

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
	local cur = plan and E.CurrentStep(plan)
	if cur then
		for _, s in ipairs(stops) do
			for _, e in ipairs(s.steps) do if e == cur then return s end end
		end
	end
	for _, s in ipairs(stops) do if not s.done then return s end end
end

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

local function errandRow(e, distance, keyPrefix)
	local st = E.State(e)
	local w = E.Where(e)
	local row = {
		kind = "door",
		key = keyPrefix .. e.id,
		name = e.text or "A step",
		to = "errand:" .. e.id,
		icon = e.doneAt and "common-icon-checkmark" or "talents-node-circle-gray",
		atlas = true,
		iconSize = 14,
		tint = e.doneAt and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 },
		state = st and { words = st.words, tone = st.tone, count = st.count, away = distance } or nil,
		spot = w,
	}
	if not e.doneAt and w then
		row.square = { words = "Guide me", fn = function() E.Aim(e) end }
	end
	return row
end

local function buildFront()
	local items = {}
	local fol = E.Following()
	local first = { following = true, waiting = true, standing = true }
	local mapData, placeSpot
	local function planRow(plan)
		local stops = stopsOf(plan)
		local to = headedTo(stops, plan)
		local states, done = {}, 0
		for i, s in ipairs(stops) do
			states[i] = s.done and "done" or s == to and "next" or false
			if s.done then done = done + 1 end
		end
		local w = to and to.where
		if plan == fol and w and w.map and not mapData then
			local pts = {}
			for _, s in ipairs(stops) do
				if s.where and s.where.map == w.map then
					pts[#pts + 1] = { n = s.n, x = s.where.x, y = s.where.y, done = s.done, chosen = s == to }
				end
			end
			mapData = { map = w.map, stops = pts }
			placeSpot = w
		end
		return {
			kind = "door",
			key = "plan:" .. plan,
			name = plan,
			right = ("%d of %d"):format(done, #stops),
			to = "plan:" .. plan,
			slab = { stops = states, next = to and (to.name or "A stop") or "Done", away = to and away(to.steps[1]) or "" },
			spot = w,
			square = E.CurrentStep(plan, true) and { words = "Guide me", fn = function()
				local e = E.CurrentStep(plan, true)
				if e then E.Aim(e) end
			end } or nil,
		}
	end
	for _, plan in ipairs(plans()) do
		local row = planRow(plan)
		if plan == fol then
			row.label = "FOLLOWING"
			table.insert(items, 1, row)
		else
			if first.waiting then row.label, first.waiting = "WAITING", false end
			items[#items + 1] = row
		end
	end
	for _, e in ipairs(E.List()) do
		if not e.plan then
			local row = errandRow(e, away(e), "errand:")
			if first.standing then row.label, first.standing = "STANDING", false end
			items[#items + 1] = row
		end
	end
	local lines = {}
	if #items == 0 then
		lines[1] = { kind = "head", text = "ERRANDS" }
		lines[2] = { text = "No errands", kind = "dim" }
	end
	return {
		address = "errands",
		title = "Errands",
		tab = "Errands",
		map = mapData,
		placeSpot = placeSpot,
		lines = lines,
		items = items,
		hasLive = true,
	}
end

local function buildPlan(planName)
	local stops = stopsOf(planName)
	local to = headedTo(stops, planName)
	local mapID = to and to.where and to.where.map
	if not mapID then
		for _, s in ipairs(stops) do
			if s.where and s.where.map then mapID = s.where.map break end
		end
	end
	local pts, items, placeSpot = {}, {}, to and to.where or nil
	for _, s in ipairs(stops) do
		if s.where and s.where.map == mapID then
			pts[#pts + 1] = {
				n = s.n, x = s.where.x, y = s.where.y, done = s.done, chosen = s == to,
				key = s.steps[1] and ("step:" .. s.steps[1].id) or nil,
				label = s.name,
			}
			placeSpot = placeSpot or s.where
		end
		for i, e in ipairs(s.steps) do
			local row = errandRow(e, i == 1 and away(e) or "", "step:")
			if i == 1 then row.label = (s.name or ("STOP " .. s.n)):upper() end
			items[#items + 1] = row
		end
	end
	local done = 0
	for _, s in ipairs(stops) do if s.done then done = done + 1 end end
	local lines = {
		{ kind = "head", text = "PLAN", value = ("%d of %d stops"):format(done, #stops) },
	}
	if #items == 0 then lines[#lines + 1] = { text = "All done", kind = "dim" } end
	return {
		address = "plan:" .. planName,
		title = planName,
		tab = "Errands",
		map = mapID and { map = mapID, stops = pts } or nil,
		placeSpot = placeSpot,
		lines = lines,
		items = items,
		hasLive = true,
	}
end

local function buildErrand(id)
	local e = E.Get(id)
	if not e then
		return {
			address = "errand:" .. id,
			title = "Errand " .. id,
			tab = "Errands",
			lines = { { kind = "head", text = "ERRAND" }, { text = "Not found", kind = "dim" } },
			items = {},
			hasLive = false,
		}
	end
	E.Select(e)
	local st = E.State(e)
	local w = E.Where(e)
	local lines = { { kind = "head", text = "ERRAND" } }
	if st then
		lines[#lines + 1] = { text = S.StateRow.Coloured(st.words, st.tone), wrap = false }
		if st.count and st.count ~= "" then lines[#lines + 1] = { text = "Progress", value = st.count } end
	end
	if w then
		lines[#lines + 1] = { text = "Where", value = w.name or "" }
		local dist = away(e)
		if dist ~= "" then lines[#lines + 1] = { text = "Away", value = dist } end
	end
	if e.note and e.note ~= "" then lines[#lines + 1] = { text = e.note, kind = "dim" } end

	local items = {}
	local firstAct = true
	if st and st.press and not st.cant and not st.wait then
		local row = {
			kind = "command",
			key = "errand:press:" .. e.id,
			name = st.press.words or st.verb or "Act",
			press = st.press,
		}
		if firstAct then row.label, firstAct = "ACTIONS", false end
		items[#items + 1] = row
	elseif st and st.cant then
		local row = {
			kind = "command",
			key = "errand:press:" .. e.id,
			name = st.verb or "Act",
			cant = st.cant,
		}
		if firstAct then row.label, firstAct = "ACTIONS", false end
		items[#items + 1] = row
	end
	if not e.doneAt and w then
		local row = {
			kind = "command",
			key = "errand:guide:" .. e.id,
			name = "Guide me",
			detail = w.name,
			spot = w,
			press = { words = "Guide me", fn = function() E.Aim(e) end },
		}
		if firstAct then row.label, firstAct = "ACTIONS", false end
		items[#items + 1] = row
	end

	-- Onward links to the errand's plan and subject item / NPC / object / quest
	local firstLink = true
	local function addLink(key, name, to, detail)
		local row = { kind = "door", key = key, name = name, detail = detail, to = to }
		if firstLink then row.label, firstLink = "RELATED", false end
		items[#items + 1] = row
	end
	if e.plan then addLink("er:plan:" .. e.plan, e.plan, "plan:" .. e.plan, "Plan") end
	local itemID = tonumber(e.item or (e.buy and e.buy.item) or (e.post and e.post.item) or (e.have and e.have.item))
	if itemID then addLink("er:item:" .. itemID, WC.ItemName(itemID) or ("Item " .. itemID), "item:" .. itemID, "Item") end
	local p = e.place or {}
	if tonumber(p.npc) then
		addLink("er:npc:" .. p.npc, (w and w.name) or ("NPC " .. p.npc), "npc:" .. p.npc, "Creature")
	elseif tonumber(p.object) then
		addLink("er:obj:" .. p.object, (w and w.name) or ("Object " .. p.object), "object:" .. p.object, "Object")
	end
	if tonumber(e.quest) then
		addLink("er:quest:" .. e.quest, "Quest " .. e.quest, "quest:" .. e.quest, "Quest")
	end

	return {
		address = "errand:" .. e.id,
		title = e.text or ("Errand " .. e.id),
		tab = "Errands",
		map = w and w.map and { map = w.map, stops = { { n = 1, x = w.x, y = w.y, done = e.doneAt ~= nil, chosen = true } } } or nil,
		placeSpot = w,
		lines = lines,
		items = items,
		hasLive = true,
	}
end

WC.Pages.Register("errands", {
	tab = "Errands",
	build = function(parsed)
		if parsed.kind == "front" then return buildFront() end
		if parsed.kind == "plan" then return buildPlan(parsed.arg) end
		if parsed.kind == "errand" then return buildErrand(parsed.arg) end
		return nil
	end,
	canTab = function()
		return WC.Companion ~= nil and (WC.Companion.CanOpen and WC.Companion.CanOpen("errands") or WC.Companion.ShowTab ~= nil)
	end,
	openTab = function(parsed, from)
		if WC.Companion and WC.Companion.CanOpen and WC.Companion.CanOpen("errands", parsed) then
			WC.Companion.Open("errands", parsed, from)
			return true
		end
		if WC.Companion and WC.Companion.ShowTab then
			WC.Companion.ShowTab("Errands")
			return true
		end
		return false
	end,
})
