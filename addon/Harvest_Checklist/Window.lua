-- The checklist's window (plan.md 6.2): the current map's cells nobody has walked, nearest
-- first, down the left, the chosen one's details beside them. Opened by its key in WoW's
-- Keybindings screen (Bindings.xml). The cursor on a row chooses it (with the mouse, a
-- click); cross or the click aims at it: Polestar's arrow and map pin when Polestar is
-- loaded, WoW Companion: Pins' minimap mark when that is. A cell walked turns seen at once
-- and leaves the list, and an aim at it is let go.
local C = HarvestChecklist
local G = C.Grid
local S = WC.Style

local LIST, HEAD = 250, 30
local SHOWN = 12            -- rows listed
local PIN_LAYER = "checklist"
local window, page, list, content, detail, rows
local entries, chosen, aimed = {}, nil, nil -- aimed: { map, cell }
local listedAt -- { map, col, row } the list was made from

local DIRECTIONS = { "east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east" }
-- the compass word for a step east and south (the map's y runs south)
local function direction(east, south)
	local turn = math.atan2(south, east) / (2 * math.pi) * 8
	return DIRECTIONS[(math.floor(turn + 0.5) % 8) + 1]
end
local function away(e) return ("%d yd %s"):format(math.floor(e.d + 0.5), direction(e.east, e.south)) end

-- a cell's centre in the 0-100 map coordinates players quote
local function spot(map, e)
	local tasks, s = C.Tasks(), G.Cell(C.Tasks())
	local m = tasks.maps[map]
	return (e.col + 0.5) * s / m.w * 100, (e.row + 0.5) * s / m.h * 100
end

-- WoW Companion: Pins keeps one list, the agents' too: ours is the one marked ours
local function minimapPin(pin)
	if not (WCPins and WCPins.List and WCPins.Set) then return end
	local keep = {}
	for _, p in ipairs(WCPins.List()) do
		if not p.checklist then keep[#keep + 1] = p end
	end
	keep[#keep + 1] = pin
	WCPins.Set(keep)
end

local function letGo()
	if not aimed then return end
	aimed = nil
	if WC.Has("nav", "release") then WC.Use("nav").release() end
	if WC.Has("pins", "clear") then WC.Use("pins").clear(PIN_LAYER) end
	minimapPin(nil)
end

local function aim(e)
	local map = e.map
	local x, y = spot(map, e)
	local label = "Walk here (checklist)"
	aimed = { map = map, cell = e.cell }
	if WC.Has("nav", "aim") then WC.Use("nav").aim(map, x, y, label) end
	if WC.Has("pins", "set") then WC.Use("pins").set(PIN_LAYER, { { map = map, x = x, y = y, label = label } }) end
	minimapPin({ map = map, x = x, y = y, r = G.Cell(C.Tasks()) / 2, label = label, checklist = true })
end

local function aimWords()
	local how = WC.Mouse() and "Click" or WowCompanion_Glyph("PAD1")
	if WC.Has("nav", "aim") then return how .. " aims Polestar's arrow here." end
	if WC.Has("pins", "set") or WCPins then return how .. " pins it on the map." end
	return "Polestar's arrow or WoW Companion: Pins would point the way here."
end

local function drawDetail()
	local e = chosen
	detail:HideFacts()
	if not e then
		detail:ShowHead(false)
		return
	end
	detail:ShowHead(true)
	local tasks = C.Tasks()
	local set, n = C.Seen(e.map)
	local m = tasks.maps[e.map]
	local x, y = spot(e.map, e)
	local walked = set[e.cell]
	detail.title:SetText(walked and "Walked" or "Walk here")
	detail.state:SetText(walked and "Seen: you have been within reach of all of it." or away(e))
	detail:Fact(1, "Where", ("%.1f, %.1f"):format(x, y))
	detail:Fact(2, "Why", ("No path of yours has passed within %.0f yd of all of it."):format(tasks.radius))
	detail:Fact(3, "This map", ("%d of %d cells seen"):format(n, m.cols * m.rows))
	detail:Fact(4, "Cells", ("%.0f yd a side, so all of one is within %.0f yd of anywhere in it: the server sends what stands that near at least (measured by nameplates)."):format(G.Cell(tasks), tasks.radius))
	detail:Fact(5, "Aim", aimed and aimed.cell == e.cell and aimed.map == e.map and "Aimed at." or aimWords())
end

local function choose(e)
	chosen = e
	for _, b in ipairs(rows.rows) do
		if b:IsShown() then b:SetChosen(b.entry == e) end
	end
	drawDetail()
end

-- the list made again from where the player stands
local function relist()
	if not page then return end
	local tasks = C.Tasks()
	entries, listedAt = {}, nil
	local note
	local map, px, py = C.Here()
	if not tasks then
		note = "No checklist yet. On the PC: python -I tools/harvest.py checklist, then /reload."
	elseif not (map and tasks.maps[map]) then
		note = "No ground to walk on this map: instances and continents have no grid."
	elseif not px then
		note = "The game gives no place here."
	else
		local set, n = C.Seen(map)
		local m = tasks.maps[map]
		for _, e in ipairs(G.Nearest(tasks, m, set, px, py, SHOWN)) do
			e.map = map
			entries[#entries + 1] = e
		end
		local s = G.Cell(tasks)
		listedAt = { map = map, col = math.floor(px / s), row = math.floor(py / s) }
		local info = C_Map.GetMapInfo(map)
		list.header:SetText(("%s  %s%d of %d seen|r"):format(info and info.name or "", S.GREY, n, m.cols * m.rows))
		if #entries == 0 then note = "Every cell of this map is seen." end
	end
	if not listedAt then list.header:SetText("Checklist") end
	detail.foot:SetShown(HarvestDB and HarvestDB.on == false)
	detail.empty:SetText(note or "")
	local keep
	for i, e in ipairs(entries) do
		local b = rows:Row(i)
		b.entry = e
		b:SetLines(away(e), ("%.1f, %.1f"):format(spot(e.map, e)))
		if chosen and chosen.map == e.map and chosen.cell == e.cell then keep = e end
	end
	content:SetHeight(math.max(1, -rows:Lay(#entries, 0, 2)))
	if #entries == 0 then
		chosen = nil
		detail:HideFacts()
		detail:ShowHead(false)
		detail.empty:Show()
		return
	end
	choose(keep or entries[1])
end

-- the walked cell left the list; an aim at it is let go
C.OnSeen(function()
	if aimed then
		local set = C.Seen(aimed.map)
		if set[aimed.cell] then letGo() end
	end
	if window and WC.PanelShown(window) then relist() end
end)

local function build()
	local made, f = pcall(CreateFrame, "Frame", "HarvestChecklistWindow", UIParent, "ButtonFrameTemplate")
	if not made or not f then f = CreateFrame("Frame", "HarvestChecklistWindow", UIParent) end
	f:SetSize(620, 400)
	f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
	f:SetFrameStrata("DIALOG")
	f:SetClampedToScreen(true)
	f:Hide()
	S.NoPortrait(f)
	if f.SetTitle then f:SetTitle("Checklist") end
	if f.CloseButton then f.CloseButton:SetScript("OnClick", function() WC.HidePanel(f) end) end
	local inset = f.Inset or f
	local back = inset:CreateTexture(nil, "BACKGROUND", nil, 1)
	S.Stone(back, "claude")
	back:SetPoint("TOPLEFT", S.FLOOR, -S.FLOOR)
	back:SetPoint("BOTTOMRIGHT", -S.FLOOR, S.FLOOR)
	page = CreateFrame("Frame", nil, inset)
	page:SetPoint("TOPLEFT", S.PAGE_X, -S.PAGE_Y)
	page:SetPoint("BOTTOMRIGHT", -S.PAGE_X, S.PAGE_Y)
	local parts = S.ListPage(page, LIST, HEAD, function() if WC.PanelShown(f) then relist() end end)
	list, content, detail = parts.list, parts.content, parts.detail
	rows = S.List(content, choose, function(e)
		aim(e)
		drawDetail()
	end)
	S.DetailHead(detail)
	-- each fact under the one before, as many lines as its words take
	local above
	S.DetailFacts(detail, 5, function(label, _, value)
		label:SetPoint("LEFT", detail, "LEFT")
		if above then label:SetPoint("TOP", above, "BOTTOM", 0, -8) else label:SetPoint("TOP", detail.state, "BOTTOM", 0, -14) end
		above = value
	end)
	detail.foot = S.Font(detail, "GameFontHighlightSmall", S.DIM)
	detail.foot:SetPoint("BOTTOMLEFT", 0, 4)
	detail.foot:SetPoint("RIGHT", -4, 0)
	detail.foot:SetText("Harvest's Record is off (Options > AddOns > Harvest): what is walked now counts until the next reload only.")
	WC.MarkFocusable(f)
	if UIPanelWindows then
		UIPanelWindows["HarvestChecklistWindow"] = { area = "left", pushable = 1, whileDead = 1, allowOtherPanels = 1 }
	end
	f:SetScript("OnHide", function(self) WC.FrameHidden(self) end)
	-- while open: the distances as the player moves, the list again once they have
	-- left the cell it was made from
	local since = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		since = since + elapsed
		if since < 0.5 then return end
		since = 0
		local map, px, py = C.Here()
		local s = C.Tasks() and G.Cell(C.Tasks())
		if not listedAt or not px or map ~= listedAt.map
			or math.floor(px / s) ~= listedAt.col or math.floor(py / s) ~= listedAt.row then
			if listedAt or px then relist() end
			return
		end
		for _, b in ipairs(rows.rows) do
			local e = b:IsShown() and b.entry
			if e then
				e.east, e.south = (e.col + 0.5) * s - px, (e.row + 0.5) * s - py
				e.d = math.sqrt(e.east * e.east + e.south * e.south)
				b:SetLines(away(e), ("%.1f, %.1f"):format(spot(e.map, e)))
			end
		end
		if chosen then drawDetail() end
	end)
	return f
end

function C.Toggle()
	if window and WC.PanelShown(window) then return WC.HidePanel(window) end
	window = window or build()
	WC.ShowPanel(window)
	relist()
end

BINDING_NAME_HARVEST_CHECKLIST = "Open the checklist"
