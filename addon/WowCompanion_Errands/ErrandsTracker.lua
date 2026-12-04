-- The Errands tracker: a fixed place under the board, drawn the way Blizzard's
-- objective tracker draws a quest. Display only.
local E = WC.Errands

local tracker, liveTick
local function trackerFonts()
	return _G.ObjectiveTrackerHeaderFont and "ObjectiveTrackerHeaderFont" or "GameFontNormal",
		_G.ObjectiveTrackerLineFont and "ObjectiveTrackerLineFont" or "GameFontHighlightSmall"
end
-- the board's tallest (Board.lua: 2*10 pad + 20 header + 6 rows * 16) and a gap
local TRACKER_TOP = -(4 + 136 + 10)
local function buildTracker()
	local head, line = trackerFonts()
	local f = CreateFrame("Frame", "WowCompanionErrands", UIParent)
	f:SetSize(266, 30)
	f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, TRACKER_TOP)
	f:SetFrameStrata("LOW")
	-- the header as Blizzard's module header is built (Blizzard_ObjectiveTrackerModule.xml):
	-- a 260x26 strip, the art centred on it, the text 7 in from the left
	f.headerFrame = CreateFrame("Frame", nil, f)
	f.headerFrame:SetSize(260, 26)
	f.headerFrame:SetPoint("TOPLEFT", 6, 0)
	f.header = f.headerFrame:CreateTexture(nil, "BACKGROUND")
	f.header:SetAtlas("UI-QuestTracker-Secondary-Objective-Header", true)
	f.header:SetPoint("CENTER")
	f.title = f.headerFrame:CreateFontString(nil, "ARTWORK", head)
	f.title:SetPoint("LEFT", 7, 0)
	f.title:SetText("Errands")
	f.lineFont = line
	-- a soft dark backing that fades out to the right, so the lines read on
	-- bright ground (grey on sand is unreadable)
	f.back = f:CreateTexture(nil, "BACKGROUND", nil, -1)
	f.back:SetTexture("Interface/Tooltips/UI-Tooltip-Background")
	f.back:SetPoint("TOP", 0, -22)
	f.back:SetPoint("LEFT", UIParent, "LEFT", 0, 0)
	f.back:SetPoint("BOTTOMRIGHT", 20, -2)
	if f.back.SetGradient and CreateColor then
		f.back:SetGradient("HORIZONTAL", CreateColor(0, 0, 0, 0.6), CreateColor(0, 0, 0, 0))
	else
		f.back:SetVertexColor(0, 0, 0, 0.45)
	end
	f.lines = {}
	f:Hide()
	-- the arrows and yards live, 20 times a second while it shows
	local at = 0
	f:SetScript("OnUpdate", function(_, dt)
		at = at + dt
		if at >= 0.05 then at = 0 WC.Safely("errands tracker", liveTick) end
	end)
	return f
end
local function here(e)
	local p = E.Where(e)
	if not p then return false end
	local info = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	return info == p.map
end
-- The tracker as Blizzard's objective tracker lays out a quest: an icon, the title in the tracker's
-- title colour, then short indented "- " lines in its objective grey, one fact
-- each and never wrapped: what is left, where and how far, the route flag.
local T_TITLE, T_OBJ = { 1, 0.82, 0 }, { 0.8, 0.8, 0.8 }
-- what is left, always saying of what ("3/20 Wrathtail Head"), as a quest does
local function objectiveLine(e)
	local d = e.done
	if d.have and d.have.items then
		local n, nx = E.HaveOf(d.have)
		return ("In bags %d/%d%s"):format(n, #d.have.items, nx and (", next " .. (C_Item.GetItemNameByID(nx) or "item")) or "")
	end
	if d.have then
		-- one of a thing is the title itself; "0/1 <its name>" only repeated and wrapped
		if d.have.count <= 1 then return "" end
		local name = C_Item.GetItemNameByID(d.have.item) or "item"
		return ("%d/%d %s"):format(math.min(C_Item.GetItemCount(d.have.item) or 0, d.have.count), d.have.count, name)
	end
	if d.posted then
		local name = C_Item.GetItemNameByID(d.posted.item) or "item"
		return ("Posted %d/%d %s"):format(math.min(d.posted.got or 0, d.posted.count), d.posted.count, name)
	end
	if d.bought and d.bought.items then
		local n, nx = E.BoughtOf(d.bought)
		return ("Bought %d/%d%s"):format(n, #d.bought.items, nx and (", next " .. (C_Item.GetItemNameByID(nx) or "item")) or "")
	end
	if d.bought then
		local name = C_Item.GetItemNameByID(d.bought.item) or "item"
		return ("Bought %d/%d %s"):format(math.min(d.bought.got or 0, d.bought.count), d.bought.count, name)
	end
	if d.level then return ("Level %d/%d"):format(UnitLevel("player"), d.level) end
	if d.skill then return ("%s %d/%d"):format(d.skill.name, E.SkillRank(d.skill.name) or 0, d.skill.rank) end
	if d.quest then return ("Quest %d: %s"):format(d.quest.id, d.quest.state) end
	if d.reach then return d.reach.zone and ("Reach " .. E.ZoneName(d.reach.zone)) or "Reach the spot" end
	if d.visit then return "Talk to them" end
	return ""
end
-- the facts about getting there, as categories (not a list item, no commas):
-- one row of fixed columns under the objective, each a small flat glyph of
-- Blizzard's own and its value in its colour, so the same fact sits in the same
-- place in every errand. Glyphs are separate textures centred on the text, not
-- inline markup (which sat off the baseline).
local FACT_GLYPHS = {
	where = "Waypoint-MapPin-Untracked", -- the title pin's quiet twin: same family, full size (the minimap one drew half as big as the clock)
	time = "auctionhouse-icon-clock",
	route = "QuestNormal",
}
local FACT_KEYS = { "where", "time", "route" }
-- the arrow: the minimap's own player arrow (Interface/Minimap/MinimapArrow)
local ARROW, ARROW_SIZE, ARROW_TURN = "Interface/Minimap/MinimapArrow", 20, 0
-- the tracker's measures, Blizzard's own (Blizzard_ObjectiveTracker: module header
-- 26 tall, text at 7; blocks at x=20 from the module, 10 below the header; lines 4
-- apart, blocks 10 after; the POI hangs left of the title)
local MX = 6                          -- module origin; room for the hanging icon
local T, RIGHT = MX + 20, MX + 260    -- title edge; module width
local LINE_SPACING, BLOCK_SPACING, FIRST_BLOCK = 4, 10, 26 + 10
local GLYPH, GLYPH_GAP, FACT_GAP = 14, 3, 12
local FACT_COL = { time = 52, route = 120 } -- glyph lefts, from the value column
local function facts(e)
	local p = E.Where(e)
	if not p then return nil end
	local m = E.Measured(e.id)
	local out = {}
	if m and m.yards then
		out.where = E.C_PLACE .. WC.Style.Yards(m.yards) .. "|r"
	else
		local info = C_Map.GetMapInfo(p.map)
		out.where = E.C_PLACE .. (info and info.name or "") .. "|r"
	end
	if m and m.eta then out.time = E.C_TIME .. E.MinutesText(m.eta) .. "|r" end
	if m and m.step then out.route = ("|cff6ee06eStep %d|r"):format(m.step) end
	return out
end
-- a deadline (e.due) as Blizzard's objective tracker draws a quest's timer
-- (ObjectiveTrackerTimerBarTemplate: the skill bar's border, a navy well, the
-- blue fill), draining as the time runs out, and the clock time it ends at:
-- never minutes left, which would read as the travel time beside it
local BAR_H, BAR_BORDER = 10, "Interface/PaperDollInfoFrame/UI-Character-Skills-BarBorder"
local function makeBar(label)
	local b = CreateFrame("StatusBar", nil, tracker)
	b:SetHeight(BAR_H)
	b:SetStatusBarTexture("Interface/TargetingFrame/UI-StatusBar")
	b:SetStatusBarColor(0.26, 0.42, 1)
	b:SetMinMaxValues(0, 1)
	local well = b:CreateTexture(nil, "BACKGROUND", nil, -1)
	well:SetAllPoints()
	well:SetColorTexture(0.04, 0.07, 0.18)
	local l = b:CreateTexture(nil, "ARTWORK")
	l:SetTexture(BAR_BORDER) l:SetTexCoord(0.007843, 0.043137, 0.193548, 0.774193)
	l:SetSize(9, 14) l:SetPoint("LEFT", -3, 0)
	local r = b:CreateTexture(nil, "ARTWORK")
	r:SetTexture(BAR_BORDER) r:SetTexCoord(0.043137, 0.007843, 0.193548, 0.774193)
	r:SetSize(9, 14) r:SetPoint("RIGHT", 3, 0)
	local m = b:CreateTexture(nil, "ARTWORK")
	m:SetTexture(BAR_BORDER) m:SetTexCoord(0.113726, 0.1490196, 0.193548, 0.774193)
	m:SetPoint("TOPLEFT", l, "TOPRIGHT") m:SetPoint("BOTTOMRIGHT", r, "BOTTOMLEFT")
	label:SetWidth(0)
	label:SetPoint("LEFT", b, "RIGHT", 8, 0)
	b.label = label
	return b
end
local function fillBar(b)
	local d = b.due
	b:SetValue(math.max(0, d.to - time()) / (d.to - d.from))
end
local function trackerIcon()
	return WC.HasAtlas("Waypoint-MapPin-Tracked") and "Waypoint-MapPin-Tracked"
		or WC.HasAtlas("QuestNormal") and "QuestNormal"
end
local function drawTracker()
	tracker = tracker or buildTracker()
	if E.Store().trackerHidden then tracker:Hide() return end
	-- a plan is one entry, its step to do now (the first open one, E.List's order);
	-- plans first, then this zone's errands, then newest
	local list, at, planShown = {}, {}, {}
	for _, e in ipairs(E.List()) do
		if not e.plan or not planShown[e.plan] then
			if e.plan then planShown[e.plan] = true end
			list[#list + 1] = e
			at[e] = #list
		end
	end
	table.sort(list, function(a, b)
		if a.plan or b.plan then return at[a] < at[b] end
		local ha, hb = here(a), here(b)
		if ha ~= hb then return ha end
		return a.added > b.added
	end)
	tracker.blocks = tracker.blocks or {}
	for _, l in ipairs(tracker.lines) do l:Hide() end
	for _, bk in ipairs(tracker.blocks) do bk.icon:Hide() bk.title:Hide() bk.dash:Hide() for _, o in ipairs(bk.objs) do o:Hide() end for _, c in pairs(bk.cells) do c.glyph:Hide() c.text:Hide() end if bk.bar then bk.bar:Hide() bk.bar.label:Hide() end end
	if #list == 0 then tracker:Hide() return end
	local function fs(color)
		local f = tracker:CreateFontString(nil, "OVERLAY", tracker.lineFont)
		f:SetJustifyH("LEFT")
		f:SetWordWrap(false)
		f:SetWidth(232)
		f:SetShadowColor(0, 0, 0, 1)
		f:SetShadowOffset(1, -1)
		f:SetTextColor(color[1], color[2], color[3])
		return f
	end
	local y = -FIRST_BLOCK
	for i, e in ipairs(list) do
		if i > 6 then break end
		local bk = tracker.blocks[i]
		if not bk then
			bk = { icon = tracker:CreateTexture(nil, "ARTWORK"), title = fs(T_TITLE), dash = fs(T_OBJ), objs = {}, cells = {} }
			bk.icon:SetSize(18, 18)
			bk.dash:SetWidth(0)
			bk.dash:SetText(QUEST_DASH or "- ")
			tracker.blocks[i] = bk
		end
		bk.eid = e.id
		local title = bk.title
		title:SetWidth(RIGHT - T) title:SetWordWrap(true) title:SetMaxLines(2)
		title:SetText(e.plan or e.text)
		title:ClearAllPoints()
		title:SetPoint("TOPLEFT", tracker, "TOPLEFT", T, y)
		title:Show()
		local icon = trackerIcon()
		if icon then
			bk.icon:SetAtlas(icon)
			bk.icon:ClearAllPoints()
			-- Blizzard's POI: a 20x20 TOPRIGHT at (-7,+5) of the title = centre (-17,-5)
			bk.icon:SetPoint("CENTER", title, "TOPLEFT", -17, -5)
			bk.icon:Show()
		end
		y = y - title:GetStringHeight()
		local V = T + bk.dash:GetStringWidth() -- every value's left edge
		local lines = false
		-- the objective: the dash its own string at the title's edge, as Blizzard's
		-- line template has it, so a wrapped objective hangs under its text
		local text = objectiveLine(e)
		if e.plan then
			local count = text:match("^%a* ?(%d+/%d+)")
			text = ("%s: %s%s"):format(E.StepText(e), e.text, count and ("  " .. count) or "")
		end
		if text ~= "" then
			local o = bk.objs[1]
			if not o then o = fs(T_OBJ) bk.objs[1] = o end
			y = y - LINE_SPACING
			o:SetWidth(RIGHT - V) o:SetWordWrap(true) o:SetMaxLines(2)
			o:SetText(text)
			o:ClearAllPoints()
			o:SetPoint("TOPLEFT", tracker, "TOPLEFT", V, y)
			o:Show()
			bk.dash:ClearAllPoints()
			bk.dash:SetPoint("TOPLEFT", tracker, "TOPLEFT", T, y + 1)
			bk.dash:Show()
			y = y - o:GetStringHeight()
			lines = true
		end
		-- the travel facts: the first glyph takes the dash's place, as Blizzard's
		-- check does; the rest keep their columns unless a long value pushes them on
		local fx = facts(e)
		if fx then
			y = y - LINE_SPACING
			local rowH, cursor = 0, 0
			for _, key in ipairs(FACT_KEYS) do
				if fx[key] then
					local c = bk.cells[key]
					if not c then
						c = { glyph = tracker:CreateTexture(nil, "ARTWORK"), text = fs(T_OBJ) }
						c.glyph:SetSize(GLYPH, GLYPH)
						c.glyph:SetAlpha(0.9)
						c.text:SetWidth(0)
						bk.cells[key] = c
					end
					local tx = key == "where" and V
						or math.max(V + FACT_COL[key], cursor + FACT_GAP) + GLYPH + GLYPH_GAP
					c.text:SetText(fx[key])
					c.yd = nil
					c.text:ClearAllPoints()
					c.text:SetPoint("TOPLEFT", tracker, "TOPLEFT", tx, y)
					c.text:Show()
					local live = key == "where" and E.Measured(e.id) and E.Measured(e.id).yards
					c.live = live
					if live then
						-- the live arrow takes the pin's place (sized to the atlas's shape)
						c.glyph:SetTexture(ARROW)
						c.glyph:SetTexCoord(0, 1, 0, 1)
						c.glyph:SetSize(ARROW_SIZE, ARROW_SIZE)
						-- the distance's blue, so arrow and yards read as one fact
						c.glyph:SetDesaturated(true)
						c.glyph:SetVertexColor(0.56, 0.78, 1)
						c.glyph:ClearAllPoints()
						c.glyph:SetPoint("CENTER", c.text, "LEFT", -GLYPH_GAP - GLYPH / 2, 0)
						c.glyph:Show()
					elseif WC.HasAtlas(FACT_GLYPHS[key]) then
						c.glyph:SetSize(GLYPH, GLYPH)
						c.glyph:SetRotation(0)
						c.glyph:SetDesaturated(false)
						c.glyph:SetVertexColor(1, 1, 1)
						c.glyph:SetAtlas(FACT_GLYPHS[key])
						c.glyph:ClearAllPoints()
						c.glyph:SetPoint("RIGHT", c.text, "LEFT", -GLYPH_GAP, 0)
						c.glyph:Show()
					end
					rowH = math.max(rowH, c.text:GetStringHeight())
					cursor = tx + c.text:GetStringWidth()
				end
			end
			y = y - rowH
			lines = true
		end
		if e.due then
			bk.bar = bk.bar or makeBar(fs(T_OBJ))
			local b = bk.bar
			y = y - LINE_SPACING - 2
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", tracker, "TOPLEFT", V + 3, y)
			b:SetWidth(RIGHT - V - 70)
			b.due = e.due
			fillBar(b)
			b.label:SetText(date("by %H:%M", e.due.to))
			b:Show()
			b.label:Show()
			y = y - BAR_H - 2
			lines = true
		end
		y = y - (lines and LINE_SPACING or 0) - BLOCK_SPACING
	end
	tracker:SetHeight(-y)
	tracker:Show()
end

-- The live arrow and yards beside each distance. Positions come from the nav
-- capability, which honours a place's frame f; facing is 0 at north and grows
-- counter-clockwise, as SetRotation does.
local targets = {} -- errand id -> { c, n, w, map, x, y, f }
local function targetOf(e, nav)
	local p, t = E.Where(e), targets[e.id]
	if t and t.map == p.map and t.x == p.x and t.y == p.y and t.f == p.f then return t end
	t = { map = p.map, x = p.x, y = p.y, f = p.f }
	local ok, c, n, w = pcall(nav.world, p.map, p.x, p.y, p.f)
	if ok and c then t.c, t.n, t.w = c, n, w end
	targets[e.id] = t
	return t
end
local byId = {}
liveTick = function()
	if not tracker.blocks then return end
	local nav = WC.Use("nav")
	if not (nav and nav.here and nav.world) then return end
	local ok, inst, pn, pw = pcall(nav.here)
	local facing = GetPlayerFacing and GetPlayerFacing()
	if not (ok and pn) then return end
	wipe(byId)
	for _, e in ipairs(E.List()) do byId[e.id] = e end
	for _, bk in ipairs(tracker.blocks) do
		if bk.bar and bk.bar:IsShown() then fillBar(bk.bar) end
		local c = bk.cells and bk.cells.where
		local e = bk.eid and byId[bk.eid]
		if c and c.live and c.text:IsShown() and e and E.Where(e) then
			local t = targetOf(e, nav)
			if t.n and t.c == inst then
				local dn, dw = t.n - pn, t.w - pw
				if facing then
					c.rot = math.atan2(dw, dn) - facing
					c.glyph:SetRotation(c.rot + ARROW_TURN)
					c.glyph:SetAlpha(0.9)
				else
					c.glyph:SetAlpha(0) -- no facing (an instance): no direction to give
				end
				local yd = math.floor(math.sqrt(dn * dn + dw * dw) + 0.5)
				if yd ~= c.yd then
					c.yd = yd
					c.text:SetText(E.C_PLACE .. WC.Style.Yards(yd) .. "|r")
				end
			else
				c.glyph:SetAlpha(0) -- this map has no world position here: no false direction
			end
		end
	end
end
E.Views[#E.Views + 1] = drawTracker
