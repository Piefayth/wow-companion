-- The Errands tab, an itinerary (the window design, section 4, player/research/window-information-
-- design-2026-12-04.md): its front the plans, FOLLOWING (the one the arrow follows), WAITING (the
-- other plans, in the order they wait on each other), and the errands of no plan, a plan's row its
-- stops done of all at its right; cross on a plan goes into it, circle comes back. A plan is its
-- route: the vine down the rows' left, a joint on it at each stop (its number in Blizzard's minimap
-- ring; ticked and dim when its steps are done, larger with a gold number for the stop the player is
-- headed to), the stop's label (its place, how far) beside its joint, its steps under it right of
-- the vine, done ones dim. Beside them, over the chosen step's details, the route's map: the stops on
-- the chosen one's map as numbered pins, the legs between them, the player's arrow, the camera
-- framing the chosen stop and the next and easing from one framing to the next; its art is the
-- Compendium's (Harvest_Checklist's MapArt) when that is loaded. Steps the game can see done are
-- ticked by the game (every errand completes itself, Errands.lua). The pad (WindowKeys.lua): cross
-- is a step's one thing, its press (a secure button, changed only out of a fight); square does it
-- too, or points the arrow at it (a plan's step: the arrow then follows the plan, Errands.lua's
-- Aim); triangle opens its menu (arrow, pin, remove); circle out of a plan. Made of our other
-- pages' parts (WC.Style: a list page, its rows a list's items, the details' facts on the dark
-- stone between two vines grown out of the page's spine).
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
-- a thing's name as the game gives it, never its ID: one the game has not sent yet is asked for
-- and the page drawn again when it comes (below: ITEM_ and QUEST_DATA_LOAD_RESULT)
local asked = {}
local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	if name then return name end
	asked["i" .. id] = true
	if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
	return "an item not loaded yet"
end
local function questName(id)
	local title = C_QuestLog.GetTitleForQuestID(id)
	if title and title ~= "" then return title end
	asked["q" .. id] = true
	if C_QuestLog.RequestLoadQuestByID then C_QuestLog.RequestLoadQuestByID(id) end
	return "a quest not loaded yet"
end
local function npcName(id)
	local C = HarvestChecklist
	return C and C.NpcNamed and C.NpcNamed(id) and C.NpcName(id) or "its NPC"
end
local QUEST_STATE = { accepted = "taken", complete = "complete", turnedin = "handed in" }
local function describeDone(done)
	local parts = {}
	if done.have and done.have.items then
		local n, nx = E.HaveOf(done.have)
		parts[#parts + 1] = ("%d of %d in your bags%s"):format(n, #done.have.items,
			nx and (", next " .. itemName(nx)) or "")
	elseif done.have then parts[#parts + 1] = ("%d x %s in your bags"):format(done.have.count,
		itemName(done.have.item)) end
	if done.bought and done.bought.items then
		local n, nx = WC.Errands.BoughtOf(done.bought)
		parts[#parts + 1] = ("bought %d of %d%s"):format(n, #done.bought.items,
			nx and (", next " .. itemName(nx)) or "")
	elseif done.bought then parts[#parts + 1] = ("buy %s: %d/%d"):format(itemName(done.bought.item),
		math.min(done.bought.got or 0, done.bought.count), done.bought.count) end
	if done.visit then parts[#parts + 1] = ("open %s with %s"):format(done.visit.kind == "any" and "any window" or done.visit.kind, npcName(done.visit.npc)) end
	if done.reach then parts[#parts + 1] = done.reach.zone and ("reach " .. E.ZoneName(done.reach.zone))
		or ("reach %.0f, %.0f"):format(done.reach.x, done.reach.y) end
	if done.quest then parts[#parts + 1] = ("%s %s"):format(questName(done.quest.id), QUEST_STATE[done.quest.state] or done.quest.state) end
	if done.level then parts[#parts + 1] = "level " .. done.level end
	if done.skill then parts[#parts + 1] = ("%s %d"):format(done.skill.name, done.skill.rank) end
	return table.concat(parts, ", ")
end
-- the list well's right edge from the page's left; its heading's band
local LIST, HEAD = 214, 30
-- the details' left edge from the spine's middle
local INDENT = 12 + S.SEAM / 2
-- a plan's route down the list: the vine's middle from the rows' left, the steps' indent right of
-- it, each stop's joint (a ring round its number: Blizzard's minimap ring over its dark disc, the
-- art's ring centred 12/64 right and 13/64 down of the texture's middle), larger for the stop the
-- player is headed to
local ROUTE_X, ROUTE_INDENT, JOINT, JOINT_NOW = 15, 30, 40, 52
local RING, DISC, TICK = [[Interface\Minimap\MiniMap-TrackingBorder]], [[Interface\Minimap\UI-Minimap-Background]],
	[[Interface\RaidFrame\ReadyCheck-Ready]]
-- the route map over the details: its height, a pin's ring, how fast the camera eases (per second)
local MAP_H, PIN, PIN_NOW, EASE = 132, 30, 40, 10
local list, content, detail, items, selectedId, chosenRow = nil, nil, nil, nil, nil, nil
local inPlan -- the plan shown, nil on the front
local route -- the route's drawing: the vine, the joints, the map (build)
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
	if m and m.yards then parts[#parts + 1] = WC.Style.Yards(m.yards) end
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
local names = CreateFrame("Frame")
names:RegisterEvent("ITEM_DATA_LOAD_RESULT")
names:RegisterEvent("QUEST_DATA_LOAD_RESULT")
names:SetScript("OnEvent", function(_, event, id)
	local key = (event == "QUEST_DATA_LOAD_RESULT" and "q" or "i") .. tostring(id)
	if asked[key] then
		asked[key] = nil
		drawPage()
	end
end)
local function choose(id) if selectedId ~= id then selectedId = id drawPage() end end

-- A joint: a number in Blizzard's minimap ring over its dark disc, on layer (textures and words
-- only, so drawing makes no frame). badge:Place(x, y, size, n, state): its middle at x, y down from
-- the layer's top left; state "now" (the stop headed to: larger, the number gold), "done" (ticked,
-- dim) or nil.
local function badge(layer)
	local b = { ring = layer:CreateTexture(nil, "OVERLAY", nil, 2), disc = layer:CreateTexture(nil, "OVERLAY", nil, 0),
		tick = layer:CreateTexture(nil, "OVERLAY", nil, 3), num = layer:CreateFontString(nil, "OVERLAY", "GameFontNormal") }
	b.ring:SetTexture(RING)
	b.disc:SetTexture(DISC)
	b.tick:SetTexture(TICK)
	b.num:SetJustifyH("CENTER")
	function b:Place(x, y, size, n, state)
		local d = size * 20 / 52 -- the disc inside the ring, as on a minimap button
		self.ring:SetSize(size, size)
		self.ring:ClearAllPoints()
		self.ring:SetPoint("CENTER", layer, "TOPLEFT", x + size * 12 / 64, -y - size * 13 / 64)
		self.disc:SetSize(d, d)
		self.disc:ClearAllPoints()
		self.disc:SetPoint("CENTER", layer, "TOPLEFT", x, -y)
		self.tick:SetSize(d * 0.8, d * 0.8)
		self.tick:ClearAllPoints()
		self.tick:SetPoint("CENTER", layer, "TOPLEFT", x, -y)
		self.num:ClearAllPoints()
		self.num:SetPoint("CENTER", layer, "TOPLEFT", x, -y)
		self.num:SetText(n)
		self.num:SetTextColor(unpack(state == "now" and S.BRONZE_LIT or S.NAME_LIT))
		local done = state == "done"
		local a = done and 0.55 or 1
		for _, r in ipairs({ self.ring, self.disc, self.tick, self.num }) do r:SetAlpha(a) end
		self.ring:Show()
		self.disc:Show()
		self.tick:SetShown(done)
		self.num:SetShown(not done)
	end
	function b:Hide() for _, r in ipairs({ self.ring, self.disc, self.tick, self.num }) do r:Hide() end end
	return b
end
local function badgeOf(pool, layer, i)
	pool[i] = pool[i] or badge(layer)
	return pool[i]
end

-- the same place, so the same stop: its spot's name, else its map and point
local function placeKey(e)
	local p = E.Where(e)
	if not p then return "none:" .. e.id end
	return ("%s|%d|%.0f|%.0f"):format(p.name or "", p.map or 0, p.x or 0, p.y or 0)
end
-- a plan's stops in order: { { key, e (its first step), p (its place, or nil), done (every step
-- done), n (its number) } }, and the stop of each step's id
local function stopsOf(name)
	local stops, byKey, ofStep = {}, {}, {}
	for _, e in ipairs(E.Plan(name)) do
		local k = placeKey(e)
		local s = byKey[k]
		if not s or stops[#stops] ~= s then
			s = { key = k, e = e, p = E.Where(e), done = true, n = #stops + 1 }
			stops[#stops + 1], byKey[k] = s, s
		end
		s.done = s.done and e.doneAt ~= nil
		ofStep[e.id] = s
	end
	return stops, ofStep
end
-- the stop the player is headed to: the first not done
local function headed(stops)
	for _, s in ipairs(stops) do if not s.done then return s end end
end
-- straight-line yards between two places on one continent (the nav provider's world points), nil
-- across continents or without it
local function legYards(a, b)
	local nav = WC.Use("nav")
	if not (nav and nav.world and a and b) then return nil end
	local c1, x1, y1 = nav.world(a.map, a.x, a.y, a.f)
	local c2, x2, y2 = nav.world(b.map, b.x, b.y, b.f)
	if not (c1 and c2) or c1 ~= c2 then return nil end
	return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
end

-- The route down the list: the vine from the first stop's joint to the last row, a joint at each
-- stop's label (list.labelTops), the stop headed to larger
local function layRoute(stops, firstRowOf)
	local layer = route.layer
	local top, bottom
	for i, s in ipairs(stops) do
		local at = items.labelTops[firstRowOf[s]]
		local j = badgeOf(route.joints, layer, i)
		if at then
			local y = -at.y + at.h / 2
			top = top or y
			j:Place(ROUTE_X, y, s == headed(stops) and JOINT_NOW or JOINT, s.n, s.done and "done" or (s == headed(stops) and "now" or nil))
		else
			j:Hide()
		end
	end
	for i = #stops + 1, #route.joints do route.joints[i]:Hide() end
	local last = items.tops[#items.tops]
	if last then bottom = -last.y + last.h end
	route.vine:ClearAllPoints()
	if top and bottom and bottom > top then
		route.vine:SetPoint("TOP", layer, "TOPLEFT", ROUTE_X, -top)
		route.vine:SetHeight(bottom - top)
		route.vine:Show()
	else
		route.vine:Hide()
	end
	layer:Show()
end
local function hideRoute()
	route.layer:Hide()
end

-- The route map: the stops on the focus stop's map as numbered pins, the legs between them, the
-- player's arrow on it; the camera frames the focus stop and the next, easing from its last framing
-- (a target and a current, the current moved only by the easing). Its art is the Compendium's
-- (Harvest_Checklist's MapArt) when that addon is loaded; without it the pins stand on the stone.
local cam = { x = nil, y = nil, s = nil, tx = 0.5, ty = 0.5, ts = 1, map = nil }
local function mapSize()
	local L = route.layerInfo
	if L then return L.layerWidth, L.layerHeight end
	return 1002, 668
end
local function placeMap()
	local W, H = route.clip:GetWidth() or 1, route.clip:GetHeight() or 1
	local lw, lh = mapSize()
	local s = cam.s
	route.canvas:SetSize(lw * s, lh * s)
	route.canvas:ClearAllPoints()
	route.canvas:SetPoint("TOPLEFT", route.clip, "TOPLEFT", W / 2 - cam.x * lw * s, -(H / 2 - cam.y * lh * s))
	if route.art and route.layerInfo then route.art:Layout(s) end
	-- the pins and legs in the clip's own units
	local function at(p) return W / 2 + (p.x / 100 - cam.x) * lw * s, H / 2 - (p.y / 100 - cam.y) * lh * s end
	local n = 0
	local prev
	for _, st in ipairs(route.onMap) do
		local x, y = at(st.p)
		n = n + 1
		local now = st == route.focus
		badgeOf(route.pins, route.marks, n):Place(x, H - y, now and PIN_NOW or PIN, st.n, st.done and "done" or (now and "now" or nil))
		if prev then
			local li = route.legs[n - 1] or route.marks:CreateLine(nil, "ARTWORK")
			route.legs[n - 1] = li
			li:SetThickness(2)
			local px, py = at(prev.p)
			li:SetStartPoint("BOTTOMLEFT", route.clip, px, py)
			li:SetEndPoint("BOTTOMLEFT", route.clip, x, y)
			local r, g, b = unpack(S.BRONZE)
			li:SetColorTexture(r, g, b, (prev.done and st.done) and 0.45 or 0.95)
			li:Show()
		end
		prev = st
	end
	for i = n + 1, #route.pins do route.pins[i]:Hide() end
	for i = math.max(n, 1), #route.legs do route.legs[i]:Hide() end
	-- the player's arrow, when on this map
	local here = C_Map.GetBestMapForUnit("player")
	local pos = here == cam.map and C_Map.GetPlayerMapPosition(here, "player")
	local px, py = pos and pos.x, pos and pos.y
	if px and not (issecretvalue and (issecretvalue(px) or issecretvalue(py))) then
		local x, y = at({ x = px * 100, y = py * 100 })
		route.arrow:ClearAllPoints()
		route.arrow:SetPoint("CENTER", route.clip, "BOTTOMLEFT", x, y)
		local facing = GetPlayerFacing()
		if facing and not (issecretvalue and issecretvalue(facing)) then route.arrow:SetRotation(facing) end
		route.arrow:Show()
	else
		route.arrow:Hide()
	end
end
-- the camera's target: the focus stop and the next on this map, at a scale that holds both with
-- room round them, never enlarged past the art's own pixels nor out past the whole map
local function frameRoute()
	local W, H = route.clip:GetWidth() or 1, route.clip:GetHeight() or 1
	local lw, lh = mapSize()
	local pts = { route.focus.p }
	for i, st in ipairs(route.onMap) do
		if st == route.focus and route.onMap[i + 1] then pts[2] = route.onMap[i + 1].p end
	end
	local x0, y0, x1, y1 = 1, 1, 0, 0
	for _, p in ipairs(pts) do
		x0, y0 = math.min(x0, p.x / 100), math.min(y0, p.y / 100)
		x1, y1 = math.max(x1, p.x / 100), math.max(y1, p.y / 100)
	end
	local wide, tall = (x1 - x0) * lw + 60, (y1 - y0) * lh + 60
	cam.tx, cam.ty = (x0 + x1) / 2, (y0 + y1) / 2
	cam.ts = math.max(math.min(W / lw, H / lh), math.min(1, W / wide, H / tall))
end
local function ease(_, dt)
	if not cam.s then return end
	local k = 1 - math.exp(-EASE * (dt or 0))
	local settled = true
	for _, f in ipairs({ { "x", "tx", 1e-4 }, { "y", "ty", 1e-4 }, { "s", "ts", 1e-4 } }) do
		local cur, want, eps = cam[f[1]], cam[f[2]], f[3]
		if math.abs(want - cur) > eps then
			cam[f[1]] = cur + (want - cur) * k
			settled = false
		else
			cam[f[1]] = want
		end
	end
	placeMap()
	route.settled = settled
end
-- the route map for the plan of step e (nil hides it); returns whether it shows
local function drawMap(e)
	if not (e and e.plan) then route.clip:Hide() return false end
	local stops, ofStep = stopsOf(e.plan)
	local focus = ofStep[e.id]
	if focus and not focus.p then focus = headed(stops) end
	if not (focus and focus.p) then route.clip:Hide() return false end
	route.focus = focus
	route.onMap = {}
	for _, st in ipairs(stops) do
		if st.p and st.p.map == focus.p.map then route.onMap[#route.onMap + 1] = st end
	end
	if cam.map ~= focus.p.map then
		cam.map = focus.p.map
		route.layerInfo = route.art and route.art:Draw(cam.map) or nil
		if route.art and route.layerInfo then route.art:Shade() end
		cam.s = nil -- a new map: no easing from the old one's framing
	end
	route.clip:Show()
	frameRoute()
	if not cam.s then cam.x, cam.y, cam.s = cam.tx, cam.ty, cam.ts end
	route.settled = false
	placeMap()
	return true
end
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
	end, function() WC.Window.Menu() end)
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

	-- the route: the vine and the joints over the rows (no mouse, so the rows keep their clicks),
	-- and the map over the details
	route = { joints = {}, pins = {}, legs = {} }
	route.layer = CreateFrame("Frame", nil, content)
	route.layer:SetPoint("TOPLEFT")
	route.layer:SetSize(1, 1)
	route.layer:SetFrameLevel(content:GetFrameLevel() + 6)
	route.vine = CreateFrame("Frame", nil, route.layer)
	route.vine:SetWidth(16)
	S.VineLine(route.vine, "", true, false, true)
	local clip = CreateFrame("Frame", nil, detail)
	clip:SetPoint("TOPLEFT", 0, -4)
	clip:SetPoint("RIGHT", -4, 0)
	clip:SetHeight(MAP_H)
	clip:SetClipsChildren(true)
	route.clip = clip
	local ground = clip:CreateTexture(nil, "BACKGROUND", nil, -8)
	S.Stone(ground, "you", 0.6)
	ground:SetAllPoints()
	route.canvas = CreateFrame("Frame", nil, clip)
	local MA = HarvestChecklist and HarvestChecklist.MapArt
	route.art = MA and MA.New(route.canvas) or nil
	route.marks = CreateFrame("Frame", nil, clip)
	route.marks:SetAllPoints()
	route.marks:SetFrameLevel(route.canvas:GetFrameLevel() + 4)
	route.arrow = route.marks:CreateTexture(nil, "OVERLAY", nil, 4)
	if WC.HasAtlas("UI-WorldMapArrow") then route.arrow:SetAtlas("UI-WorldMapArrow") else route.arrow:SetTexture([[Interface\Minimap\MinimapArrow]]) end
	route.arrow:SetSize(22, 22)
	local rim = CreateFrame("Frame", nil, detail)
	rim:SetAllPoints(clip)
	rim:SetFrameLevel(route.marks:GetFrameLevel() + 2)
	S.BarkRim(rim, -3, -3, -3, -3)
	clip:SetScript("OnShow", function() rim:Show() end)
	clip:SetScript("OnHide", function() rim:Hide() end)
	-- the camera eases while it moves; the arrow follows the player a few times a second
	local tick = 0
	clip:SetScript("OnUpdate", function(_, dt)
		tick = tick + dt
		if not route.settled then ease(nil, dt) elseif tick > 0.2 then tick = 0 placeMap() end
	end)
	clip:Hide()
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
		-- its stops done of all at the row's right, the next stop under its name
		local stops, done = stopsOf(name), 0
		for _, st in ipairs(stops) do if st.done then done = done + 1 end end
		out[#out + 1] = { entry = { id = "plan:" .. name, planRow = name, text = name }, right = ("%d/%d"):format(done, #stops),
			line = S.GREY .. (nextOpen and ("next: %s%s"):format(where and where.name or nextOpen.text,
				d and d.yards and (", " .. WC.Style.Yards(d.yards)) or "") or "every stop done") .. "|r", label = label }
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
	local out, firstRowOf = {}, {}
	local stops, ofStep = stopsOf(name)
	for _, e in ipairs(E.Plan(name)) do
		local st = ofStep[e.id]
		local label
		if not firstRowOf[st] then
			firstRowOf[st] = #out + 1
			local d = E.Measured(st.e.id)
			-- its number is its joint on the vine; the label its place and how far, or that it is done
			label = (st.p and st.p.name or st.e.text) .. (st.done and (S.GREY .. "   done|r")
				or (d and d.yards and ("   " .. E.C_PLACE .. WC.Style.Yards(d.yards) .. "|r") or ""))
		end
		out[#out + 1] = { entry = e, line = e.doneAt and (S.GREY .. "done|r") or rowLine2(e), label = label, dim = e.doneAt ~= nil }
	end
	return out, stops, firstRowOf
end

drawPage = function()
	if not (page and page:IsVisible()) then return end
	if inPlan and #E.Plan(inPlan) == 0 then inPlan = nil end
	local rowsShown, stops, firstRowOf
	if inPlan then rowsShown, stops, firstRowOf = planRows(inPlan) else rowsShown = frontRows() end
	list.header:SetText(inPlan and ("Plans  >  %s"):format(inPlan) or ("Plans  %s%d|r"):format(S.GREY, #rowsShown))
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
		b:SetRight(r.right)
		if r.label then items:Label(i, r.label) end
	end
	-- a plan's steps stand right of its route's vine, each stop's joint on the vine by its label
	content:SetHeight(math.max(1, -items:Lay(#rowsShown, 0, 2, inPlan and ROUTE_INDENT or 0)))
	if inPlan then layRoute(stops, firstRowOf) else hideRoute() end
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
	if not showing then detail.noteBar:Hide() route.clip:Hide() return end
	-- a plan's step: its route's map over the details, the title under it
	local mapped = drawMap(e)
	detail.added:ClearAllPoints()
	detail.added:SetPoint("TOPRIGHT", detail, "TOPRIGHT", 0, mapped and -(MAP_H + 15) or -7)
	detail.title:ClearAllPoints()
	detail.title:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, mapped and -(MAP_H + 12) or -4)
	detail.title:SetPoint("RIGHT", detail.added, "LEFT", -8, 0)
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
	if e.plan then
		-- the route: its stops, how many done, and its legs' length laid end to end (straight lines)
		local all = stopsOf(e.plan)
		local done, whole, prev = 0, 0, nil
		for _, st in ipairs(all) do
			if st.done then done = done + 1 end
			local leg = prev and st.p and legYards(prev, st.p)
			if leg then whole = whole + leg end
			prev = st.p or prev
		end
		facts[#facts + 1] = { "Route", S.WHITE .. ("%d of %d stops done%s"):format(done, #all,
			whole > 0 and (", " .. WC.Style.Yards(math.floor(whole + 0.5)) .. " end to end") or "") .. "|r" }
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
