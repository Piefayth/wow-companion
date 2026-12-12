-- Shared WC.Pages provider for Errands ("errands", "plan:<name>", "errand:<id>"):
-- draws the same plans, stops and route maps as ErrandsRoute.lua, every errand its row there (E.Row,
-- and an errand's address drawn as a row: the provider's row), with onward links to plans, errands,
-- items, NPCs and objects. Dev-load safe.
if not (WC.Pages and WC.Pages.Register and WC.Errands) then return end

local E = WC.Errands
local S = WC.Style

local away = E.Away

local function buildFront()
	local items = {}
	local fol = E.Following()
	local first = { following = true, waiting = true, standing = true }
	local mapData, placeSpot
	local function planRow(plan)
		local stops = E.Stops(plan)
		local to = E.HeadedTo(stops, plan)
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
			dest = WC.Row.To("plan:" .. plan),
			slab = { stops = states, next = to and (to.name or "A stop") or "Done", away = to and away(to.steps[1]) or "" },
			spot = w,
			secondary = E.CurrentStep(plan, true) and { words = "Guide me", fn = function()
				local e = E.CurrentStep(plan, true)
				if e then E.Aim(e) end
			end } or nil,
		}
	end
	for _, plan in ipairs(E.Plans()) do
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
			local row = E.Row(e, away(e), "errand:")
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
	local stops = E.Stops(planName)
	local to = E.HeadedTo(stops, planName)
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
			local row = E.Row(e, i == 1 and away(e) or "", "step:")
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
	for _, f in ipairs(st and st.facts or {}) do lines[#lines + 1] = { text = f.text, value = f.value } end
	if e.note and e.note ~= "" then lines[#lines + 1] = { text = e.note, kind = "dim" } end

	local items = {}
	local firstAct = true
	if st and st.press and not st.cant and not st.wait then
		local row = {
			kind = "command",
			key = "errand:press:" .. e.id,
			name = st.press.words or st.verb or "Act",
			action = st.press,
		}
		if firstAct then row.label, firstAct = "ACTIONS", false end
		items[#items + 1] = row
	elseif st and st.cant then
		local row = {
			kind = "command",
			key = "errand:press:" .. e.id,
			name = st.verb or "Act",
			action = { cant = st.cant },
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
			action = { words = "Guide me", fn = function() E.Aim(e) end },
		}
		if firstAct then row.label, firstAct = "ACTIONS", false end
		items[#items + 1] = row
	end

	-- Onward links to the errand's plan and subject item / NPC / object / quest
	local firstLink = true
	local function addLink(key, name, to, detail)
		local row = { kind = "door", key = key, name = name, detail = detail, dest = WC.Row.To(to) }
		if firstLink then row.label, firstLink = "RELATED", false end
		items[#items + 1] = row
	end
	if e.plan then addLink("er:plan:" .. e.plan, e.plan, "plan:" .. e.plan, "Plan") end
	local d, p = e.done, e.place or {}
	local subjects, ids = {}, {}
	for _, kind in ipairs({ "have", "bought", "bid", "posted", "cancelled" }) do
		local c = d[kind]
		if c then
			if c.item then subjects[c.item] = true end
			for _, id in ipairs(c.items or {}) do subjects[id] = true end
		end
	end
	for id in pairs(d.sent and d.sent.items or {}) do subjects[id] = true end
	if p.sells then subjects[p.sells] = true end
	for id in pairs(subjects) do ids[#ids + 1] = id end
	table.sort(ids)
	for _, id in ipairs(ids) do addLink("er:item:" .. id, WC.ItemName(id), "item:" .. id, "Item") end
	if tonumber(p.npc) then
		addLink("er:npc:" .. p.npc, (w and w.name) or ("NPC " .. p.npc), "npc:" .. p.npc, "Creature")
	elseif tonumber(p.object) then
		addLink("er:obj:" .. p.object, (w and w.name) or ("Object " .. p.object), "object:" .. p.object, "Object")
	end
	if d.visit and d.visit.npc ~= p.npc then
		local npc = d.visit.npc
		addLink("er:npc:" .. npc, "NPC " .. npc, "npc:" .. npc, "Creature")
	end
	if d.quest then
		local id = d.quest.id
		addLink("er:quest:" .. id, "Quest " .. id, "quest:" .. id, "Quest")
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
	-- an errand's address as a row: the Errands tab's own (E.Row)
	row = function(parsed, key)
		local e = parsed.kind == "errand" and E.Get(parsed.arg)
		return e and E.Row(e, away(e), key) or nil
	end,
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
