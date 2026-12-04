-- The Errands tab, an itinerary (the window design, section 4, player/research/window-information-
-- design-2026-12-04.md): its front the plans, FOLLOWING (the one the arrow follows), WAITING (the
-- other plans, in the order they wait on each other), and the errands of no plan; cross on a plan goes
-- into it, circle comes back. A plan is its stops in order: a stop a label (its number, its place,
-- ticked when its steps are done), never a stop of the cursor; under it its steps, done ones dim, the
-- route's whole length in the details. Steps the game can see done are ticked by the game (every
-- errand completes itself, Errands.lua). Cross is a step's one thing: its press (a secure button),
-- square points the arrow at it (a plan's step: the arrow then follows the plan).
-- Made of our other pages' parts (WC.Style), so it changes
-- with them: a list page (WC.Style.ListPage), its rows a list's items
-- (WC.Style.List: the name over its distance); the chosen errand's details
-- on the light stone, headings as Settings' sections, the facts on the dark stone
-- as Settings' sections, between two of the chat's vines grown out of the spine
-- (plain joints: the scroll bar stands close on the spine's other side). The
-- details follow the
-- cursor; every colour names a kind of fact. The pad (WindowKeys.lua): Square does
-- the chosen errand, its button (press) or else pointing the arrow at it (a
-- plan's step: the arrow then follows the plan, Errands.lua's Aim); Triangle
-- opens its menu (arrow, pin, remove). The press is a secure button, so it is
-- changed only out of a fight.
local E = WC.Errands
local S = WC.Style
local page
local DO = "WCErrandDo"
local doButton = CreateFrame("Button", DO, UIParent, "SecureActionButtonTemplate")
doButton:SetAttribute("type", "macro")
doButton:RegisterForClicks("AnyDown")
local shown
-- the errand whose press this is: its purchase counts toward it first (Errands.lua)
doButton:HookScript("PreClick", function() WC.Errands.pressing = shown and shown.id end)
local function setPress(e)
	shown = e
	WC.AfterCombat(function() doButton:SetAttribute("macrotext", e and e.press and e.press.macro or nil) end)
end

-- where the item comes from, in words, not "object 100%; object 100%"
local SOURCE_WORDS = { vendor = "Sold by", drop = "Drops from", object = "Found in a container",
	quest = "Quest reward", gift = "Given by", craft = "Crafted", rep = "Reputation vendor",
	pvp = "PvP vendor", container = "Inside another item", world = "World drop" }
local function sourcesOf(e)
	if not e.item then return nil end
	local src = WC.Use("itemSource")
	local ok, list = pcall(function() return src and src.sources(e.item) end)
	if not (ok and type(list) == "table" and #list > 0) then return nil end
	local parts, seen = {}, {}
	for _, s in ipairs(list) do
		if #parts >= 2 then break end
		if type(s) == "table" then
			local who = s.npc and src.npcName and src.npcName(s.npc)
			local what = SOURCE_WORDS[s.type] or tostring(s.type or "?")
			if who then what = what .. " " .. who end
			if s.chance and s.chance < 100 then what = ("%s (%.0f%%)"):format(what, s.chance) end
			if not seen[what] then seen[what] = true parts[#parts + 1] = what end
		end
	end
	return table.concat(parts, "; ")
end
local function valueOf(e)
	if not e.item then return nil end
	local price = WC.Use("price")
	local ok, v = pcall(function() return price and price.auction(e.item) end)
	if ok and type(v) == "number" and v > 0 then return GetMoneyString(v) end
end
local function describeDone(done)
	local parts = {}
	if done.have and done.have.items then
		local n, nx = E.HaveOf(done.have)
		parts[#parts + 1] = ("%d of %d in your bags%s"):format(n, #done.have.items,
			nx and (", next " .. (C_Item.GetItemNameByID(nx) or ("item " .. nx))) or "")
	elseif done.have then parts[#parts + 1] = ("%d x %s in your bags"):format(done.have.count,
		C_Item.GetItemNameByID(done.have.item) or ("item " .. done.have.item)) end
	if done.bought and done.bought.items then
		local n, nx = WC.Errands.BoughtOf(done.bought)
		parts[#parts + 1] = ("bought %d of %d%s"):format(n, #done.bought.items,
			nx and (", next " .. (C_Item.GetItemNameByID(nx) or ("item " .. nx))) or "")
	elseif done.bought then parts[#parts + 1] = ("buy %s: %d/%d"):format(C_Item.GetItemNameByID(done.bought.item) or ("item " .. done.bought.item),
		math.min(done.bought.got or 0, done.bought.count), done.bought.count) end
	if done.visit then parts[#parts + 1] = ("open %s with NPC %d"):format(done.visit.kind == "any" and "any window" or done.visit.kind, done.visit.npc) end
	if done.reach then parts[#parts + 1] = done.reach.zone and ("reach " .. E.ZoneName(done.reach.zone))
		or ("reach %.0f, %.0f"):format(done.reach.x, done.reach.y) end
	if done.quest then parts[#parts + 1] = ("quest %d %s"):format(done.quest.id, done.quest.state) end
	if done.level then parts[#parts + 1] = "level " .. done.level end
	if done.skill then parts[#parts + 1] = ("%s %d"):format(done.skill.name, done.skill.rank) end
	return table.concat(parts, ", ")
end
-- the list well's right edge from the page's left; its heading's band
local LIST, HEAD = 214, 30
-- the details' left edge from the spine's middle
local INDENT = 12 + S.SEAM / 2
local list, content, detail, items, selectedId, chosenRow = nil, nil, nil, nil, nil, nil
local inPlan -- the plan shown, nil on the front
-- a section's vine across the details, grown out of the spine through a plain
-- joint; in the seam's frame, over the spine, so the joint lies on it
local function joinedDivider(seam)
	local f = CreateFrame("Frame", nil, seam)
	f:SetHeight(16)
	f:SetFrameLevel(seam:GetFrameLevel() + 1)
	S.VineLine(f, "", false, false, true)
	S.VineJoin(f, "Thick", "TRightFromMediumPlain", "LEFT")
	return f
end
local function distText(m)
	local parts = {}
	if m and m.yards then parts[#parts + 1] = E.YardsText(m.yards) end
	if m and m.eta then parts[#parts + 1] = E.MinutesText(m.eta) .. " away" end
	return table.concat(parts, ", ")
end
local function rowLine2(e)
	local m = E.Measured(e.id)
	if m and m.step then return S.GOOD .. ("On route, step %d"):format(m.step) .. "|r" end
	local d = distText(m)
	if d ~= "" then return E.C_PLACE .. d .. "|r" end
	local h = e.done.have
	if h and h.item and h.count > 1 then return S.WHITE .. ("%d/%d"):format(math.min(C_Item.GetItemCount(h.item) or 0, h.count), h.count) .. "|r" end
	local p = E.Where(e)
	if p then
		local info = C_Map.GetMapInfo(p.map)
		return S.GREY .. (info and info.name or "") .. "|r"
	end
	return ""
end
local drawPage
local function choose(id) if selectedId ~= id then selectedId = id drawPage() end end
-- one row per errand: its name, whole, over its detail ("19 min away"),
-- the pin at the detail's end
local function rowFor(i)
	local b = items:Row(i)
	if not b.pinMark and WC.HasAtlas("Waypoint-MapPin-Tracked") then
		b.pinMark = b.face:CreateTexture(nil, "OVERLAY")
		b.pinMark:SetAtlas("Waypoint-MapPin-Tracked")
		b.pinMark:SetSize(14, 14)
		b.pinMark:SetPoint("TOPRIGHT", b.detail, "TOPRIGHT", 0, 1)
	end
	return b
end
local function build(p)
	local parts = S.ListPage(p, LIST, HEAD, function() drawPage() end)
	list, content, detail = parts.list, parts.content, parts.detail
	local seam = parts.seam
	items = S.List(content, function(entry) choose(entry.id) end, function(entry) -- the details follow the cursor
		if entry.planRow then
			inPlan, selectedId = entry.planRow, nil
			drawPage()
		else
			choose(entry.id)
		end
	end)
	detail.added = S.Font(detail, "GameFontHighlightSmall", S.DIM)
	detail.added:SetPoint("TOPRIGHT", 0, -7)
	detail.added:SetJustifyH("RIGHT")
	S.DetailTitle(detail)
	detail.title:SetPoint("RIGHT", detail.added, "LEFT", -8, 0)
	-- sections the way the quest log has them: a heading, then its text
	detail.whenLabel = S.Heading(detail)
	detail.whenLabel:SetText("Objective")
	detail.when = S.Font(detail, "GameFontHighlight")
	detail.noteLabel = S.Heading(detail)
	detail.noteLabel:SetText("Notes")
	-- the notes scroll in what room is left under them, with the chat's bar
	-- beside them while they overflow (its arrows are the controller's way)
	local notes = CreateFrame("ScrollFrame", nil, detail)
	local body = CreateFrame("Frame", nil, notes)
	body:SetSize(1, 1)
	notes:SetScrollChild(body)
	notes:EnableMouseWheel(true)
	notes:SetScript("OnMouseWheel", function(self, delta)
		self:SetVerticalScroll(math.min(self:GetVerticalScrollRange(), math.max(0, self:GetVerticalScroll() - delta * 30)))
	end)
	notes:SetScript("OnSizeChanged", function() if detail.fitNote then detail.fitNote() end end)
	detail.notes = notes
	detail.note = S.Font(body, "GameFontHighlight")
	detail.note:SetPoint("TOPLEFT")
	detail.note:SetJustifyH("LEFT")
	detail.note:SetSpacing(2)
	detail.note:SetTextColor(0.8, 0.8, 0.8)
	local barWell = CreateFrame("Frame", nil, detail)
	barWell:SetPoint("TOPRIGHT", notes, "TOPRIGHT", 0, 6)
	barWell:SetPoint("BOTTOMRIGHT", notes, "BOTTOMRIGHT", 0, -6)
	barWell:SetWidth(WC.ScrollBar.ROOM)
	detail.noteBar = WC.ScrollBar.Build(barWell, notes, 0, detail:GetFrameLevel())
	-- the text's width, then whether it needs the bar, then the height it scrolls
	function detail.fitNote()
		local w = notes:GetWidth() or 0
		if w < 10 then return end
		detail.note:SetWidth(w)
		local over = detail.note:GetStringHeight() > (notes:GetHeight() or 0)
		if over then detail.note:SetWidth(w - WC.ScrollBar.ROOM) end
		body:SetSize(w, detail.note:GetStringHeight())
		detail.noteBar:SetShown(over and notes:IsShown())
		if not over then notes:SetVerticalScroll(0) end
	end
	detail.rule = joinedDivider(seam)
	detail.rule2 = joinedDivider(seam)
	-- the facts' band, on the dark stone as Settings' sections, from vine to vine:
	-- its edges under their middles, so the vines hide where the stone changes
	detail.band = p:CreateTexture(nil, "BACKGROUND", nil, 0)
	S.Stone(detail.band, "you")
	detail.band:SetPoint("TOPLEFT", detail.rule, "LEFT", S.SEAM / 2, 0)
	detail.band:SetPoint("BOTTOMRIGHT", detail.rule2, "RIGHT")
	-- facts: their names right-aligned in one column, in bronze, values in the next
	detail.facts = {}
	for i = 1, 6 do
		local label = S.Font(detail, "GameFontNormal", S.LABEL)
		label:SetWidth(72)
		label:SetJustifyH("RIGHT")
		detail.facts[i] = { label = label, value = S.Font(detail, "GameFontHighlight") }
	end
	detail.empty = S.Font(detail, "GameFontNormalLarge", S.NAME_LIT)
	detail.empty:SetPoint("CENTER", 0, 20)
	detail.empty:SetText("No errands")
	detail.emptyHint = S.Font(detail, "GameFontHighlight", S.DIM)
	detail.emptyHint:SetWidth(300)
	detail.emptyHint:SetPoint("CENTER", 0, -14)
	detail.emptyHint:SetJustifyH("CENTER")
	detail.emptyHint:SetText("Ask the companion to add one, for example: remind me to sell my cloth at the auction house.")
end
-- the same place, so the same stop: its spot's name, else its map and point
local function placeKey(e)
	local p = E.Where(e)
	if not p then return "none:" .. e.id end
	return ("%s|%d|%.0f|%.0f"):format(p.name or "", p.map or 0, p.x or 0, p.y or 0)
end
-- the front's rows: { entry, line, label (over it) }: the plan followed, the plans waiting, then
-- the errands of no plan
local function frontRows()
	local out, seen = {}, {}
	local following = E.Store().following
	local plans = {}
	local singles = {}
	for _, e in ipairs(E.List()) do
		if e.plan then
			if not seen[e.plan] then
				seen[e.plan] = true
				plans[#plans + 1] = e.plan
			end
		else
			singles[#singles + 1] = e
		end
	end
	local function planRow(name, label)
		local all, left, nextOpen = E.Plan(name), 0, nil
		for _, x in ipairs(all) do
			if not x.doneAt then
				left = left + 1
				nextOpen = nextOpen or x
			end
		end
		local where = nextOpen and E.Where(nextOpen)
		local d = nextOpen and E.Measured(nextOpen.id)
		out[#out + 1] = { entry = { id = "plan:" .. name, planRow = name, text = name },
			line = S.GREY .. ("%d of %d done%s"):format(#all - left, #all, nextOpen and ("   next: %s%s"):format(where and where.name or nextOpen.text,
				d and d.yards and (", " .. E.YardsText(d.yards)) or "") or "") .. "|r", label = label }
	end
	if following and seen[following] then planRow(following, "Following") end
	local first = true
	for _, name in ipairs(plans) do
		if name ~= following then
			planRow(name, first and "Waiting" or nil)
			first = false
		end
	end
	for i, e in ipairs(singles) do out[#out + 1] = { entry = e, line = rowLine2(e), label = i == 1 and "Without a plan" or nil } end
	return out
end
-- a plan's rows: each step under its stop's label (the stop's number, its place, ticked when done)
local function planRows(name)
	local out = {}
	local stop, lastKey, stopDone = 0, nil, {}
	local steps = E.Plan(name)
	local keys = {}
	for i, e in ipairs(steps) do
		keys[i] = placeKey(e)
		stopDone[keys[i]] = (stopDone[keys[i]] == nil and true or stopDone[keys[i]]) and e.doneAt ~= nil
	end
	for i, e in ipairs(steps) do
		local label
		if keys[i] ~= lastKey then
			stop, lastKey = stop + 1, keys[i]
			local where = E.Where(e)
			local d = E.Measured(e.id)
			label = ("%d   %s%s"):format(stop, where and where.name or e.text,
				stopDone[keys[i]] and "   done" or (d and d.yards and ("   " .. E.YardsText(d.yards)) or ""))
		end
		out[#out + 1] = { entry = e, line = e.doneAt and (S.GREY .. "done|r") or rowLine2(e), label = label, dim = e.doneAt ~= nil }
	end
	return out
end

drawPage = function()
	if not (page and page:IsVisible()) then return end
	if inPlan and #E.Plan(inPlan) == 0 then inPlan = nil end
	local rowsShown = inPlan and planRows(inPlan) or frontRows()
	list.header:SetText(inPlan and ("Plans  >  %s"):format(inPlan) or ("Plans  %s%d|r"):format(S.GREY, #E.List()))
	local found = false
	for _, r in ipairs(rowsShown) do if r.entry.id == selectedId then found = true end end
	if not found then
		selectedId = nil
		for _, r in ipairs(rowsShown) do
			if not r.dim then selectedId = r.entry.id break end
		end
		selectedId = selectedId or (rowsShown[1] and rowsShown[1].entry.id)
	end
	-- the rows across the cut, flush with its sides, 2 apart
	chosenRow = nil
	for i, r in ipairs(rowsShown) do
		local e = r.entry
		local b = rowFor(i)
		b.entry = e
		b:SetLines(r.dim and (S.GREY .. e.text .. "|r") or e.text, r.line)
		b:SetChosen(e.id == selectedId)
		if e.id == selectedId then chosenRow = b end
		if b.pinMark then b.pinMark:SetShown(not e.planRow and E.Where(e) ~= nil and e.pinned ~= false) end
		if r.label then items:Label(i, r.label) end
	end
	content:SetHeight(math.max(1, -items:Lay(#rowsShown, 0, 2)))
	-- the chosen errand (a plan's row: its next open step's)
	local e
	for _, r in ipairs(rowsShown) do if r.entry.id == selectedId then e = r.entry end end
	if e and e.planRow then
		for _, x in ipairs(E.Plan(e.planRow)) do
			if not x.doneAt then e = x break end
		end
		if e.planRow then e = nil end
	end
	local showing = e ~= nil
	setPress(e)
	for _, r in ipairs({ detail.title, detail.added, detail.whenLabel, detail.when, detail.notes, detail.noteLabel, detail.rule, detail.rule2, detail.band }) do r:SetShown(showing) end
	for _, f in ipairs(detail.facts) do f.label:Hide() f.value:Hide() end
	detail.empty:SetShown(not showing)
	detail.emptyHint:SetShown(not showing)
	if not showing then detail.noteBar:Hide() return end
	detail.title:SetText(e.text)
	detail.added:SetText("Added " .. date("%b %d", e.added))
	-- Objective
	detail.whenLabel:ClearAllPoints()
	detail.whenLabel:SetPoint("TOPLEFT", detail.title, "BOTTOMLEFT", 0, -12)
	detail.when:ClearAllPoints()
	detail.when:SetPoint("TOPLEFT", detail.whenLabel, "BOTTOMLEFT", 10, -5)
	detail.when:SetPoint("RIGHT", detail, "RIGHT", -4, 0)
	local h = e.done.have
	local when = describeDone(e.done)
	if h and h.item then
		local name = C_Item.GetItemNameByID(h.item) or "the item"
		when = h.count > 1 and ("Collect %s: %d/%d"):format(name, math.min(C_Item.GetItemCount(h.item) or 0, h.count), h.count)
			or ("Get %s into your bags"):format(name)
	end
	detail.when:SetText("- " .. S.WHITE .. when .. "|r")
	-- a section's vine from the spine's middle to the well's floor
	local function ruleUnder(r, anchor)
		r:ClearAllPoints()
		r:SetPoint("TOP", anchor, "BOTTOM", 0, -4)
		r:SetPoint("LEFT", detail, "LEFT", -INDENT, 0)
		r:SetPoint("RIGHT", detail, "RIGHT", S.BLEED_X, 0)
	end
	ruleUnder(detail.rule, detail.when)
	-- facts: one fact per row, the same spacing throughout
	local facts = {}
	local m = E.Measured(e.id)
	local p = E.Where(e)
	if p then
		local info = C_Map.GetMapInfo(p.map)
		facts[#facts + 1] = { "Location", S.WHITE .. (p.name and (p.name .. ", ") or "") .. (info and info.name or "?") .. "|r  "
			.. S.GREY .. ("%.1f, %.1f"):format(p.x, p.y) .. "|r" }
		local d = distText(m)
		if d ~= "" then facts[#facts + 1] = { "Travel", E.C_PLACE .. d .. "|r" } end
		if m and m.step then
			facts[#facts + 1] = { "Route", S.GOOD .. ("Near step %d%s"):format(m.step, m.stepTitle and (", " .. m.stepTitle) or "") .. "|r" }
		end
	end
	local src = sourcesOf(e)
	if src then facts[#facts + 1] = { "Source", S.WHITE .. src .. "|r" } end
	if inPlan then
		local whole = 0
		for _, x in ipairs(E.Plan(inPlan)) do
			local mx = not x.doneAt and E.Measured(x.id)
			if mx and mx.yards then whole = math.max(whole, mx.yards) end
		end
		if whole > 0 then facts[#facts + 1] = { "Route", S.WHITE .. ("the farthest stop %s away"):format(E.YardsText(whole)) .. "|r" } end
	end
	local worth = valueOf(e)
	if worth then facts[#facts + 1] = { "Value", worth } end
	local y2 = -4
	local last = detail.rule
	for i, f in ipairs(facts) do
		local slot = detail.facts[i]
		if not slot then break end
		slot.label:SetText(f[1])
		slot.value:SetText(f[2])
		slot.label:ClearAllPoints()
		slot.value:ClearAllPoints()
		slot.label:SetPoint("TOPLEFT", detail.rule, "BOTTOMLEFT", INDENT, y2 - 1)
		slot.value:SetPoint("TOPLEFT", detail.rule, "BOTTOMLEFT", INDENT + 84, y2)
		slot.value:SetPoint("RIGHT", detail, "RIGHT", -4, 0)
		slot.label:Show()
		slot.value:Show()
		y2 = y2 - math.max(slot.value:GetStringHeight(), 14) - 7
		last = slot.value
	end
	-- the facts on their band between two vines; Notes last, under the
	-- second, or under the first when there are no facts
	local hasFacts = #facts > 0
	detail.rule2:SetShown(hasFacts)
	detail.band:SetShown(hasFacts)
	detail.rule:SetShown(hasFacts or e.note ~= nil)
	if hasFacts then ruleUnder(detail.rule2, last) end
	if e.note then
		local over = hasFacts and detail.rule2 or detail.rule
		detail.noteLabel:ClearAllPoints()
		detail.noteLabel:SetPoint("TOPLEFT", over, "BOTTOMLEFT", INDENT, -4)
		detail.notes:ClearAllPoints()
		detail.notes:SetPoint("TOPLEFT", detail.noteLabel, "BOTTOMLEFT", 10, -5)
		detail.notes:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", -4, 8)
		if detail.noteOf ~= e.id then detail.noteOf = e.id detail.notes:SetVerticalScroll(0) end
		detail.note:SetText(e.note)
		detail.fitNote()
	else
		detail.noteLabel:Hide() detail.notes:Hide() detail.noteBar:Hide()
	end
end
-- the chosen errand, for the pad
local function chosen()
	for _, e in ipairs(inPlan and E.Plan(inPlan) or E.List()) do if e.id == selectedId then return e end end
end
-- its tab in the Companion window, added at load: no Errands, no tab
WC.Companion.AddTab("Errands", function(p)
	page = p
	build(p) -- while hidden, where making frames costs the cursor nothing
	local function aimable(e) return e and E.Where(e) and WC.Has("nav", "aim") ~= nil end
	local function arrow(e) E.Aim(e) end
	local function arrowLabel(e) return e.plan and "Follow plan from here" or "Point arrow" end
	p.pad = {
		spot = detail,
		square = function()
			local e = chosen()
			if aimable(e) then arrow(e) end
		end,
		squareButton = function()
			local e = chosen()
			return e and e.press and DO or nil
		end,
		squareLabel = function()
			local e = chosen()
			if e and e.press then
				-- a buy the house has priced: the next press buys, at this price
				local b = e.done.bought
				local total = b and b.item and WC.Trade.Quote(b.item, b.count)
				for _, id in ipairs(b and b.items or {}) do total = total or WC.Trade.Quote(id, 1) end
				if total then return ("Confirm: %s for %s"):format(e.press.label, GetMoneyString(total)) end
				return e.press.label
			end
			return aimable(e) and arrowLabel(e) or nil
		end,
		menu = function()
			local e = chosen()
			if not e then return nil end
			local list = {}
			if e.press and aimable(e) then list[#list + 1] = { arrowLabel(e), function() arrow(e) end } end
			if e.place then
				list[#list + 1] = { e.pinned == false and "Pin on the map" or "Unpin from the map", function()
					e.pinned = e.pinned == false
					E.Show()
				end }
			end
			list[#list + 1] = { "Remove", function() E.Remove(e.id) end }
			local hidden = E.Store().trackerHidden
			list[#list + 1] = { hidden and "Show the tracker" or "Hide the tracker", function() E.SetTracker(hidden) end }
			return list
		end,
		first = function() return chosenRow end,
		-- cross: a step's press (a secure button, the same as square's)
		crossButton = function()
			local e = chosen()
			return e and e.press and not e.doneAt and DO or nil
		end,
		prompts = function()
			if WC.Mouse() then return {} end
			local out = {}
			local e = chosen()
			if e and e.press and not e.doneAt then out[#out + 1] = { "PAD1", e.press.label } end
			if inPlan then out[#out + 1] = { "PAD2", "Plans" } end
			return out
		end,
	}
	-- circle: out of a plan to the front
	p:HookScript("OnUpdate", function()
		p.pad.circle = inPlan and function()
			inPlan, selectedId = nil, nil
			drawPage()
		end or nil
	end)
	p:HookScript("OnShow", drawPage)
end)
E.Views[#E.Views + 1] = drawPage
