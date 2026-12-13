-- Triangle or right click opens the current conversation's actions. Model opens
-- the same picker as the Chat badge and Settings. Circle or right click returns
-- to the parent drawer, or closes a drawer opened directly.

-- A drawer of the window: it slides out of the
-- window's right side, level with its row, and has its own rim on its three
-- outer sides, the window rim's own profile (tools/make_frame_art.py,
-- drawer(), Drawer-*): its top and bottom rims bend up and down into the
-- window's rim (drawer round 9's 6, its volutes taken off), so the
-- joints' pieces reach past the drawer, hold the window's rim beside them
-- and lie over it. Inside, the window's body slate, the options as compact
-- rows of the list's names (no dividers; the one under the cursor on the
-- replies' slate, its name lit), and, with the controller, under a rule of the
-- title rule's make, a band of its own for what cross and circle do.
local K = WC.Kept("Agent/ConvMenu")
local W, ROW, FOOT, PAD = 160, 28, 32, 6 -- a row; the legend's band (the drawer's art is drawn at it)
local RIM, RULE = 6, 3 -- the window's rim (Window.lua), the rule's width
local JOIN = 18 -- a joint's reach past the window's rim, out and up: RIM + JOIN at the edges' texel density (make_frame_art.py's)
local DRAWER = [[Interface\AddOns\WowCompanion_Agent\Art\Drawer-%s-26]] -- make_frame_art.py's DRAWER_VERSION
if not K.menu then
	K.menu = CreateFrame("Frame", "WCConvMenu", UIParent)
	K.menu:Hide()
	K.catcher = CreateFrame("Frame", nil, UIParent)
	K.catcher:SetAllPoints(UIParent)
	K.catcher:EnableMouse(true)
	K.catcher:Hide()
end
local menu, catcher = K.menu, K.catcher
-- The outer joints extend past the rim. Clip just the rows, keeping
-- their selection, chevrons and hits in the same moving coordinate space.
if not K.motion then
	K.clip = WC.ChildFrame("Frame", menu, true)
	K.clip:SetPoint("TOPLEFT", RIM, -RIM)
	K.page = WC.ChildFrame("Frame", K.clip, true)
	K.page:SetPoint("TOPLEFT", -RIM, RIM)
	K.motion = WC.Motion.Group(menu, { order = 30 })
	local travel = { mode = "ease", curve = "carry", duration = .15 }
	K.width, K.height = K.motion:Track(travel), K.motion:Track(travel)
	K.swap = K.motion:Swap({ travel = 10, place = function(f, x)
		f:SetPoint("TOPLEFT", x - RIM, RIM)
	end })
end
local page = K.page
K.motion:OnCommit(function(group)
	if not group:CanMove(menu) then return end
	menu:SetSize(K.width:Get(), K.height:Get())
	K.clip:SetClipsChildren(not (K.width:Settled() and K.height:Settled() and K.swap:Settled()))
end)
if not K.art then
local function piece(name, layer, sub)
	local t = menu:CreateTexture(nil, layer or "BORDER", nil, sub)
	t:SetTexture(DRAWER:format(name), "CLAMP", "CLAMP")
	return t
end
-- each joint is one picture laid as four quads cut along the rims' lines
-- (the window's rim, the drawer's rim, the elbow beyond), each sharing its
-- edges with the pieces it meets, so the game rounds them to the same pixels
-- and the rims run on without a step
local F = RIM / (RIM + JOIN) -- the rim's share of a joint picture
local function joint(name, v, s, rimRows, farRows)
	local corner, foot, side, bend = piece(name), piece(name), piece(name), piece(name)
	corner:SetTexCoord(0, F, rimRows[1], rimRows[2])
	foot:SetTexCoord(F, 1, rimRows[1], rimRows[2])
	side:SetTexCoord(0, F, farRows[1], farRows[2])
	bend:SetTexCoord(F, 1, farRows[1], farRows[2])
	local other = v == "TOP" and "BOTTOM" or "TOP"
	corner:SetPoint(v .. "LEFT", menu, v .. "LEFT")
	corner:SetPoint(other .. "RIGHT", menu, v .. "LEFT", RIM, -s * RIM)
	foot:SetPoint(v .. "LEFT", corner, v .. "RIGHT")
	foot:SetPoint(other .. "RIGHT", menu, v .. "LEFT", RIM + JOIN, -s * RIM)
	side:SetPoint(other .. "LEFT", corner, v .. "LEFT")
	side:SetPoint(v .. "RIGHT", menu, v .. "LEFT", RIM, s * JOIN)
	bend:SetPoint(other .. "LEFT", corner, v .. "RIGHT")
	bend:SetPoint(v .. "RIGHT", menu, v .. "LEFT", RIM + JOIN, s * JOIN)
	return foot, corner, side, bend
end
local topFoot, topCorner, topSide, topBend = joint("TopJoin", "TOP", 1, { 1 - F, 1 }, { 0, 1 - F })
local bottomFoot, bottomCorner, bottomSide, bottomBend = joint("BottomJoin", "BOTTOM", -1, { 0, F }, { F, 1 })
local tl, bl = piece("TopRightCorner"), piece("BottomRightCorner")
tl:SetTexCoord(1, 0, 0, 1)
tl:SetSize(RIM, RIM)
tl:SetPoint("TOPLEFT")
bl:SetTexCoord(1, 0, 0, 1)
bl:SetSize(RIM, RIM)
bl:SetPoint("BOTTOMLEFT")
local leftEdge = piece("RightEdge")
leftEdge:SetTexCoord(1, 0, 0, 1)
leftEdge:SetPoint("TOPLEFT", tl, "BOTTOMLEFT")
leftEdge:SetPoint("BOTTOMRIGHT", bl, "TOPRIGHT")
for _, t in ipairs({ tl, bl, leftEdge }) do t:Hide() end
local tr, br = piece("TopRightCorner"), piece("BottomRightCorner")
tr:SetSize(RIM, RIM)
tr:SetPoint("TOPRIGHT")
br:SetSize(RIM, RIM)
br:SetPoint("BOTTOMRIGHT")
local top, bottom = piece("TopEdge"), piece("BottomEdge")
top:SetPoint("TOPLEFT", topFoot, "TOPRIGHT")
top:SetPoint("BOTTOMRIGHT", tr, "BOTTOMLEFT")
bottom:SetPoint("BOTTOMLEFT", bottomFoot, "BOTTOMRIGHT")
bottom:SetPoint("TOPRIGHT", br, "TOPLEFT")
-- the right rim, the rule's end tucked under it, the right rim again
local ruleRight = piece("RightRule")
ruleRight:SetSize(RIM, RULE)
ruleRight:SetPoint("BOTTOMRIGHT", 0, RIM + FOOT - RULE)
local right, rightLow = piece("RightEdge"), piece("RightEdge")
rightLow:SetPoint("TOPLEFT", ruleRight, "BOTTOMLEFT")
rightLow:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT")
local rule, band = piece("Rule"), piece("Band", "BACKGROUND", 1)
rule:SetPoint("BOTTOMLEFT", RIM, RIM + FOOT - RULE)
rule:SetPoint("TOPRIGHT", ruleRight, "TOPLEFT")
band:SetPoint("TOPLEFT", rule, "BOTTOMLEFT")
band:SetPoint("BOTTOMRIGHT", -RIM, RIM)
local body = menu:CreateTexture(nil, "BACKGROUND")
WC.Style.Stone(body, "you", 0.72)
local lit = page:CreateTexture(nil, "BACKGROUND", nil, 2)
WC.Style.Stone(lit, "claude")
-- every page's legend (WC.Style.Legend), at the band's right
local legendFoot = CreateFrame("Frame", nil, menu)
legendFoot:SetHeight(WC.Style.LEGEND.box)
legendFoot:SetPoint("RIGHT", menu, "BOTTOMRIGHT", -RIM - PAD - 2, RIM + (FOOT - RULE) / 2)
local legend = WC.Style.Legend(legendFoot, 0, 0)
K.art = { topFoot = topFoot, topCorner = topCorner, topSide = topSide, topBend = topBend,
	bottomFoot = bottomFoot, bottomCorner = bottomCorner, bottomSide = bottomSide, bottomBend = bottomBend,
	tl = tl, bl = bl, leftEdge = leftEdge, tr = tr, br = br, top = top, bottom = bottom,
	ruleRight = ruleRight, right = right, rightLow = rightLow, rule = rule, band = band,
	body = body, lit = lit, legendFoot = legendFoot, legend = legend }
end
local A = K.art
local lit, legendFoot, legend = A.lit, A.legendFoot, A.legend
-- the legend's band under its rule, with the controller only; its height
local function foot(on)
	for _, t in ipairs({ A.ruleRight, A.rightLow, A.rule, A.band, legendFoot, A.topFoot, A.topCorner, A.topSide, A.topBend, A.bottomFoot, A.bottomCorner, A.bottomSide, A.bottomBend }) do t:SetShown(on) end
	for _, t in ipairs({ A.tl, A.bl, A.leftEdge }) do t:SetShown(not on) end
	A.top:ClearAllPoints()
	A.top:SetPoint("TOPLEFT", on and A.topFoot or A.tl, "TOPRIGHT")
	A.top:SetPoint("BOTTOMRIGHT", A.tr, "BOTTOMLEFT")
	A.bottom:ClearAllPoints()
	A.bottom:SetPoint("BOTTOMLEFT", on and A.bottomFoot or A.bl, "BOTTOMRIGHT")
	A.bottom:SetPoint("TOPRIGHT", A.br, "TOPLEFT")
	A.right:ClearAllPoints()
	A.right:SetPoint("TOPLEFT", A.tr, "BOTTOMLEFT")
	A.right:SetPoint("BOTTOMRIGHT", on and A.ruleRight or A.br, "TOPRIGHT")
	A.body:ClearAllPoints()
	A.body:SetPoint("TOPLEFT", RIM, on and -1 or -RIM) -- under the top rim: the elbow's inner edge rises when docked
	if on then A.body:SetPoint("BOTTOMRIGHT", A.rule, "TOPRIGHT") else A.body:SetPoint("BOTTOMRIGHT", -RIM, RIM) end
	return on and FOOT or 0
end
menu.rows = menu.rows or {}
menu.subs = menu.subs or {}
local SUB_W = 16
local held, source
local function stopHold()
	if held then held.charge:Set(nil) end
	legend:Hold(nil)
	held, source = nil, nil
end

local function close()
	stopHold()
	K.owner, K.back, K.refresh = nil, nil, nil
	catcher:Hide()
	menu:Hide()
	WC.FocusArt.Sync()
	local w = WC.Companion and WC.Companion.built and WC.Companion.built()
	if w and not InCombatLockdown() and w.SetAttribute then
		w:SetAttribute("menuOpen", false)
	end
end
local direction
local function navigate(fn, dir)
	stopHold()
	direction = dir
	local ok, err = pcall(fn)
	direction = nil
	if not ok then error(err, 0) end
end
local function back()
	if K.back then navigate(K.back, -1) else close() end
end
local function choose(entry)
	if entry[2] == back then return back() end
	if entry.sub then return navigate(entry[2], 1) end
	close()
	if not entry.secure then entry[2]() end
end
catcher:SetScript("OnMouseDown", function(_, button)
	if button == "RightButton" then back() else close() end
end)

-- an entry's `off()`: why it cannot be picked now (nil: it can), said greyed after its name
local function offOf(entry)
	if not entry then return nil end
	local fight = WC.CombatOff(entry)
	if fight then return fight end
	return entry.off and entry.off() or nil
end
local function firstUsable()
	for i, entry in ipairs(menu.list or {}) do
		if not offOf(entry) then return i end
	end
	return nil
end
local function nameOf(entry)
	local why = offOf(entry)
	return why and ("|cff9d9d9d%s  %s|r"):format(entry[1], why) or entry[1]
end
local function paint()
	stopHold()
	if menu.sel and offOf(menu.list[menu.sel]) then menu.sel = firstUsable() end
	local entry = menu.sel and menu.list[menu.sel]
	local parts = { { "PAD2", "Back" } }
	if entry and not offOf(entry) then
		table.insert(parts, 1, { "PAD1", entry.hold and entry[1] or "Select", entry.hold ~= nil })
	end
	legendFoot:SetWidth(math.max(1, legend:Set(parts)))
	for i, row in ipairs(menu.rows) do
		local item = menu.list[i]
		row:SetText(item and nameOf(item) or "")
		row:SetShown(item ~= nil)
		row:SetTextColor(unpack(i == menu.sel and WC.Style.NAME_LIT or WC.Style.NAME))
		local sub = menu.subs[i]
		if sub then
			local expand = item and item.sub == true
			sub:SetShown(expand)
			if expand then
				local disabled = offOf(item) ~= nil
				if disabled then
					sub:SetTextColor(0.62, 0.62, 0.62)
				else
					sub:SetTextColor(unpack(i == menu.sel and WC.Style.NAME_LIT or WC.Style.BRONZE))
				end
			end
		end
	end
	if menu.sel and menu.rows[menu.sel] then
		lit:ClearAllPoints()
		lit:SetPoint("TOPLEFT", menu.rows[menu.sel], "TOPLEFT", -10 - PAD, 0)
		lit:SetPoint("BOTTOMRIGHT", menu.subs[menu.sel] or menu.rows[menu.sel], "BOTTOMRIGHT", PAD, 0)
		lit:Show()
	else
		lit:Hide()
	end
end
local function step(dir)
	if not (menu:IsShown() and menu.list and #menu.list > 0) then return end
	local n = #menu.list
	local start = menu.sel or (dir > 0 and 0 or n + 1)
	for offset = 1, n do
		local idx = ((start - 1 + offset * dir) % n) + 1
		if not offOf(menu.list[idx]) then
			menu.sel = idx
			paint()
			return
		end
	end
	menu.sel = nil
	paint()
end

local function padCrossDown()
	local entry = menu.sel and menu.list[menu.sel]
	if not entry or offOf(entry) then return nil end
	if entry.hold then
		local b = menu.hits[menu.sel]
		if held then return nil end
		held, source = b, "pad"
		b.charge = b.charge or WC.Style.Charge(b)
		b.charge:Set({ at = GetTime(), need = entry.hold })
		legend:Hold(entry.hold)
		return "armed"
	end
	if entry.secure then
		if WC.InCombat() or InCombatLockdown() then return nil end
		K.armedEntry = entry
		return "armed"
	end
	choose(entry)
	return "plain"
end
local function padCrossUp()
	local entry = menu.sel and menu.list[menu.sel]
	if held and source == "pad" then
		local b = menu.hits[menu.sel]
		local full = held == b and entry and not offOf(entry) and WC.Style.Held(b.charge.hold, GetTime())
		stopHold()
		if not full then return nil end
		close()
		if entry.secure then
			if WC.InCombat() or InCombatLockdown() then return nil end
			return { label = entry[1], press = entry[2] }
		end
		entry[2]()
		return nil
	end
	local armed = K.armedEntry
	K.armedEntry = nil
	if not armed or armed ~= entry or offOf(entry) or WC.InCombat() or InCombatLockdown() then return nil end
	close()
	return { label = entry[1], press = entry[2] }
end
local function pickMouse(down)
	local entry = menu.sel and menu.list[menu.sel]
	if not entry or offOf(entry) then return end
	if entry.hold then
		local b = menu.hits[menu.sel]
		if down then
			if held then return end
			held, source = b, "mouse"
			b.charge = b.charge or WC.Style.Charge(b)
			b.charge:Set({ at = GetTime(), need = entry.hold })
			legend:Hold(entry.hold)
			return
		end
		if held ~= b or source ~= "mouse" then return end
		local full = WC.Style.Held(b.charge.hold, GetTime())
		stopHold()
		if not full then return end
	elseif not down then return end
	choose(entry)
end

-- a row under the mouse is the one chosen; a click picks it, a right click
-- goes back. Taken by the mouse only with the keyboard and mouse: the pointer the
-- controller hides would choose the row it rests on.
menu.hits = menu.hits or {}
-- made as a list first needs it, in a fight too: WC.ChildFrame
local function hit(i)
	local b = WC.ChildFrame("Button", page, true)
	menu.hits[i] = b
	b:SetPoint("TOPLEFT", menu.rows[i], "TOPLEFT")
	b:SetPoint("BOTTOMRIGHT", menu.subs[i], "BOTTOMRIGHT")
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:SetScript("OnEnter", function()
		if menu.list[i] and not offOf(menu.list[i]) then
			menu.sel = i
			paint()
		end
	end)
	b:SetScript("OnMouseDown", function(_, button)
		if button == "LeftButton" and menu.list[i] and not offOf(menu.list[i]) and menu.list[i].hold then
			menu.sel = i
			paint()
			pickMouse(true)
		end
	end)
	b:SetScript("OnLeave", function() if held == b and source == "mouse" then stopHold() end end)
	b:SetScript("OnClick", function(_, button)
		if button == "RightButton" then return back() end
		if not menu.list[i] or offOf(menu.list[i]) then return end
		menu.sel = i
		pickMouse(not menu.list[i].hold)
	end)
end

-- list: { { name, fn, off = why() }, ... }; the drawer level with `row`, the pad its own
-- until a pick or back. Works in combat too: combat-blocked entries dim and drop out of selection.
local function show(list, row, owner, parent, selected)
	local opening = not menu:IsShown()
	local mouse = WC.Mouse()
	if mouse then
		list = { unpack(list) }
		list[#list + 1] = { parent and "Back" or "Close", back }
	end
	local window = WC.Companion.built()
	local panel = _G.WowCompanionPanel
	K.owner = owner or (panel and panel:IsShown() and WC.IsFocused(panel) and panel or window)
	K.back, K.refresh = parent, nil
	menu.list = list
	menu.sel = selected or firstUsable()
	local hasSub = false
	for _, entry in ipairs(menu.list) do
		if entry.sub then hasSub = true break end
	end
	local rightPad = -RIM - PAD - (hasSub and SUB_W or 0)
	for i = #menu.rows + 1, #menu.list do
		local text = page:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
		text:SetHeight(ROW)
		text:SetJustifyH("LEFT")
		menu.rows[i] = text
		local sub = page:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
		sub:SetHeight(ROW)
		sub:SetWidth(SUB_W)
		sub:SetPoint("TOPRIGHT", -RIM - PAD, -RIM - PAD - (i - 1) * ROW)
		sub:SetJustifyH("RIGHT")
		sub:SetText("›")
		sub:Hide()
		menu.subs[i] = sub
		hit(i)
	end
	for i = 1, #menu.list do
		local text = menu.rows[i]
		text:ClearAllPoints()
		text:SetPoint("TOPLEFT", RIM + PAD + 10, -RIM - PAD - (i - 1) * ROW)
		text:SetPoint("TOPRIGHT", rightPad, -RIM - PAD - (i - 1) * ROW)
	end
	for i, b in ipairs(menu.hits) do
		b:SetShown(i <= #menu.list)
		b:EnableMouse(mouse)
	end
	local footH = foot(not mouse)
	local legendW = legend:Set({ { "PAD1", "Select" }, { "PAD2", "Back" } })
	legendFoot:SetWidth(math.max(1, legendW))
	local wide = mouse and 0 or legendW + 2 * (RIM + PAD) + 16
	for i, entry in ipairs(menu.list) do
		menu.rows[i]:SetText(nameOf(entry))
		wide = math.max(wide, menu.rows[i]:GetUnboundedStringWidth() + 2 * (RIM + PAD) + 10 + (hasSub and SUB_W or 0))
	end
	local width, height = math.max(W, wide), 2 * (RIM + PAD) + #menu.list * ROW + footH
	page:SetSize(width, height)
	K.clip:SetPoint("BOTTOMRIGHT", -RIM, footH + RIM)
	K.width:To(width, opening)
	K.height:To(height, opening)
	if not opening and direction then
		K.motion:Bind(page, list)
		K.swap:Nudge(page, direction)
	end
	K.motion:Flush()
	menu:SetScale(window:GetEffectiveScale() / UIParent:GetEffectiveScale())
	-- over both Companion windows (their NineSlice/FrameGlow sit at 500+); in mouse mode float above everything
	if mouse then
		catcher:SetFrameStrata("FULLSCREEN_DIALOG")
		catcher:SetFrameLevel(10)
		catcher:Show()
		menu:SetFrameStrata("FULLSCREEN_DIALOG")
		menu:SetFrameLevel(20)
	else
		catcher:Hide()
		local topLevel = math.max(
			window:GetFrameLevel(),
			window.NineSlice and window.NineSlice:GetFrameLevel() or 0,
			panel and panel:GetFrameLevel() or 0,
			panel and panel.FrameGlow and panel.FrameGlow:GetFrameLevel() or 0
		)
		menu:SetFrameStrata(window:GetFrameStrata())
		menu:SetFrameLevel(topLevel + 30)
	end
	menu:SetClampedToScreen(true)
	if opening then menu:ClearAllPoints() end
	if mouse and opening then
		local cx, cy = GetCursorPosition()
		local scale = menu:GetEffectiveScale()
		menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cx / scale, cy / scale)
	elseif not mouse then
		menu:SetPoint("LEFT", window, "RIGHT", -RIM, 0)
		menu:SetPoint("TOP", row, "TOP", 0, RIM + PAD)
	end
	paint()
	menu:Show()
	WC.FocusArt.Sync()
	if window and not InCombatLockdown() and window.SetAttribute then
		window:SetAttribute("menuOpen", true)
	end
end
local bus = WC.Module("ConvMenu")
bus:On("INPUT_MODE", function() if menu:IsShown() then close() end end)
-- the companion heard or lost (Link's Status.lua): its entries greyed or not, in place
bus:On("COMPANION_STATUS", function() if K.refresh then K.refresh(menu.sel) end end)
bus:On("COMPANION_HEARD", function() if menu:IsShown() then paint() end end)
bus:On("COMBAT_CHANGED", function()
	stopHold()
	K.armedEntry = nil
	if menu:IsShown() then paint() end
end)

-- either window closing takes a menu owned by it away (kept hooks for dev-load safety)
local function follow()
	local frame = WC.Companion.built()
	if frame then
		WC.KeptHook(K, "winHide", frame, "OnHide", function()
			if frame.GetAttribute and frame:GetAttribute("refocusing") then return end
			close()
		end)
	end
	local panel = _G.WowCompanionPanel
	if panel then
		WC.KeptHook(K, "panelHide", panel, "OnHide", function()
			if K.owner == panel then close() end
		end)
	end
end

local EFFORT_SUFFIX = { Low = "low", Medium = "medium", High = "high" }

local function atomicAgent(slot, cli, model, effort)
	local parts = { cli }
	if model ~= "" or effort ~= nil then
		parts[#parts + 1] = model ~= "" and model or "-"
	end
	if effort ~= nil then
		parts[#parts + 1] = effort ~= "" and effort or "-"
	end
	WC.Conversations.SetAgent(slot, "cli", table.concat(parts, " "))
end

local function models(slot, parent)
	local frame = WC.Companion.window()
	if not frame then return end
	local function openEfforts(choices, backFn)
		local list, chosen = {}, nil
		for i, c in ipairs(choices) do
			local mark = c.marked and "|A:common-icon-checkmark:14:14|a " or ""
			list[i] = { mark .. c.label, function()
				if not c.marked then c.apply() end
			end, off = WC.Link.Unheard }
			if c.marked then chosen = i end
		end
		if not chosen then
			for i, c in ipairs(choices) do
				if c.preferred then chosen = i break end
			end
		end
		show(list, frame.chatWell, frame, backFn, chosen)
	end
	local function draw(selected)
		local active = WC.Conversations.Agent(slot)
		if not active then return close() end
		local list, chosen = {}, nil
		local function addRow(label, marked, fn, isSub)
			local mark = marked and "|A:common-icon-checkmark:14:14|a " or ""
			list[#list + 1] = { mark .. label, fn, off = WC.Link.Unheard, sub = isSub }
			if marked then chosen = #list end
		end
		for _, e in ipairs(WC.Link.Settings().catalog) do
			local sameCli = e.cli == active.cli
			local hasEfforts = e.efforts and #e.efforts > 0
			if hasEfforts then
				for _, model in ipairs(e.models) do
					local marked = sameCli and model.id == active.model
					if model.id ~= "" or marked then
						local idx = #list + 1
						local efforts = {}
						for _, val in ipairs(e.efforts) do
							efforts[#efforts + 1] = {
								label = WC.Conversations.Effort(val),
								marked = marked and val == (active.effort or ""),
								preferred = val == "medium" or val == "high",
								apply = function() atomicAgent(slot, e.cli, model.id, val) end,
							}
						end
						addRow(e.label .. " · " .. model.short, marked, function()
							openEfforts(efforts, function() draw(idx) end)
						end, true)
					end
				end
			else
				-- Group suffix-encoded effort variants (e.g. "Neon Low" / "Neon High")
				-- into one model row so every CLI shares the same 2-step Model -> Effort flow.
				local groups, order = {}, {}
				for _, model in ipairs(e.models) do
					local marked = sameCli and model.id == active.model
					if model.id ~= "" or marked then
						local base, suf = model.short:match("^(.-)%s+(%a+)$")
						if base and EFFORT_SUFFIX[suf] then
							local g = groups[base]
							if not g then
								g = { base = base, variants = {} }
								groups[base] = g
								order[#order + 1] = g
							end
							g.variants[#g.variants + 1] = { model = model, label = suf, marked = marked }
						else
							order[#order + 1] = { single = model, marked = marked }
						end
					end
				end
				for _, item in ipairs(order) do
					if item.variants and #item.variants > 1 then
						local idx = #list + 1
						local anyMarked, choices = false, {}
						for _, v in ipairs(item.variants) do
							if v.marked then anyMarked = true end
							choices[#choices + 1] = {
								label = v.label,
								marked = v.marked,
								preferred = v.label == "High",
								apply = function() atomicAgent(slot, e.cli, v.model.id) end,
							}
						end
						addRow(e.label .. " · " .. item.base, anyMarked, function()
							openEfforts(choices, function() draw(idx) end)
						end, true)
					else
						local m = item.single or item.variants[1].model
						local marked = item.marked or (item.variants and item.variants[1].marked)
						addRow(e.label .. " · " .. m.short, marked, function()
							if not marked then atomicAgent(slot, e.cli, m.id) end
						end, false)
					end
				end
			end
		end
		if not chosen then
			addRow(WC.Conversations.ModelName(active), true, function() end, false)
		end
		show(list, frame.chatWell, frame, parent, selected and list[selected] and selected or chosen)
		K.refresh = draw
	end
	follow()
	draw()
end

local function shortcuts(frame, slot, parent)
	local list = {}
	local c = WC.Conversations
	for _, key in ipairs({ "l1", "l2", "r1", "r2", "quick" }) do
		local glyphs = {}
		for i, button in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(button) end
		local target = c.pins[key]
		local label = glyphs[1] and table.concat(glyphs, " + ") or key:upper()
		local current = target and c.Label(target) or "Free"
		list[#list + 1] = { label .. " · " .. current, function()
			c.Edit("pin", slot, key)
		end, off = WC.Link.Unheard }
	end
	list[#list + 1] = { "Unpin", function() c.Edit("pin", slot, "off") end, off = WC.Link.Unheard }
	show(list, frame.chatWell, frame, parent)
end

local function restore(frame, parent, start)
	local list, archived = {}, WC.Conversations.archived
	local function page(at)
		return { at < start and "Previous" or "Next", function() restore(frame, parent, at) end }
	end
	if start > 1 then list[1] = page(start - 10) end
	for i = start, math.min(start + 9, #archived) do
		local a = archived[i]
		list[#list + 1] = { a.name, function() WC.Conversations.Edit("restore", a.slot) end, off = WC.Link.Unheard }
	end
	if start + 10 <= #archived then list[#list + 1] = page(start + 10) end
	show(list, frame.chatWell, frame, parent)
end

local function organize(frame, slot, parent)
	local list, c = {}, WC.Conversations
	local function backHere() organize(frame, slot, parent) end
	if WC.Companion.CanRename() then
		list[#list + 1] = { "Rename", function() WC.Companion.Rename(slot) end, noCombat = true, off = WC.Link.Unheard }
	end
	if slot ~= "" then
		list[#list + 1] = { "Voice shortcut", function() shortcuts(frame, slot, backHere) end, off = WC.Link.Unheard, sub = true }
	end
	for i, key in ipairs(c.list) do
		if key == slot then
			if i > 1 then list[#list + 1] = { "Move left", function() c.Edit("left", slot) end, off = WC.Link.Unheard } end
			if i < #c.list then list[#list + 1] = { "Move right", function() c.Edit("right", slot) end, off = WC.Link.Unheard } end
		end
	end
	if #c.archived > 0 then
		list[#list + 1] = { "Restore archived", function() restore(frame, backHere, 1) end, off = WC.Link.Unheard, sub = true }
	end
	if slot ~= "" then
		list[#list + 1] = { "Hold to archive", function() c.Edit("archive", slot) end, hold = WC.HOLD, off = WC.Link.Unheard }
	end
	show(list, frame.chatWell, frame, parent)
end

local function conversationActions(frame, slot, name, parent)
	local list = {
		{ "Compact", function()
			WowCompanion_Strip.Command("compact " .. WC.Conversations.Wire(slot))
			WC.Say(("%s compacts: its answer says the new size"):format(name))
		end, off = WC.Link.Unheard },
		{ "Hold to start over", function()
			WowCompanion_Strip.Command("fresh " .. WC.Conversations.Wire(slot))
			WC.Say(("%s starts over: chat cleared, the conversation forgotten"):format(name))
		end, off = WC.Link.Unheard, hold = WC.HOLD },
	}
	show(list, frame.chatWell, frame, parent)
end

local function panelActions(frame, slot, parent)
	local list = {}
	local open = WC.Panel.IsOpen(slot)
	local hist = WC.Panel.HistoryCount(slot)
	if open then
		list[#list + 1] = { "Close panel", function() WC.Panel.Close(slot) end, noCombat = true }
	elseif hist >= 1 then
		local title = WC.Panel.LastTitle and WC.Panel.LastTitle(slot)
		list[#list + 1] = { title and ("Open panel: " .. title) or "Open panel", function() WC.Panel.Reopen(slot) end, noCombat = true }
	end
	local onlyReload = open and WC.Panel.IsReloadOnly and WC.Panel.IsReloadOnly(slot)
	if hist > 1 or (onlyReload and hist >= 1) then
		list[#list + 1] = { ("Earlier panels (%d)"):format(hist), WC.Panel.OpenHistory, noCombat = not open }
	end
	show(list, frame.chatWell, frame, parent)
end

local function personalize(list, slot, parent)
	local active = WC.Conversations.Agent(slot)
	if active then
		local at = #list + 1
		list[at] = { "Model · " .. WC.Conversations.ModelName(active),
			function() models(slot, function() parent(at) end) end, off = WC.Link.Unheard, sub = true }
	end
	if WC.Companion.CanRename() then
		list[#list + 1] = { "Rename", function() WC.Companion.Rename(slot) end, noCombat = true, off = WC.Link.Unheard }
	end
	return active
end

local function setup(selected)
	local frame = WC.Companion.built()
	if not frame or not frame.chatWell:IsVisible() or (not WC.Mouse() and not WC.IsFocused(frame)) then return end
	local slot = WowCompanion_ViewSlot()
	local list = { { "Use " .. WC.Conversations.Label(slot), function() end } }
	personalize(list, slot, setup)
	follow()
	show(list, frame.chatWell, frame, nil, selected)
end

local function openMore(selected)
	local frame = WC.Companion.window()
	if not frame then return end
	local slot = WowCompanion_ViewSlot()
	local name = WC.Conversations.Label(slot)
	local list = {}
	-- 1. Live turn actions (only when active)
	if WC.Jobs.Sendable() then list[#list + 1] = { "Send queued now", WC.Jobs.SendNow } end
	local live = frame.messages.live
	if live and live.slot == slot and live.toggle then
		list[#list + 1] = { live.expanded and "Hide activity details" or "Show activity details",
			function() frame.messages:ToggleDetails(live) end, noCombat = true }
	end
	-- 2. Model selection
	local active = WC.Conversations.Agent(slot)
	if active then
		local at = #list + 1
		list[at] = { "Model · " .. WC.Conversations.ModelName(active),
			function() models(slot, function() openMore(at) end) end, off = WC.Link.Unheard, sub = true }
	end
	-- 3. Panel (single row; submenu only when multiple panel actions apply)
	if WC.Panel then
		local open = WC.Panel.IsOpen(slot)
		local hist = WC.Panel.HistoryCount(slot)
		local onlyReload = open and WC.Panel.IsReloadOnly and WC.Panel.IsReloadOnly(slot)
		local hasHistory = hist > 1 or (onlyReload and hist >= 1)
		if (open and hasHistory) or (not open and hist > 1) then
			local at = #list + 1
			list[at] = { ("Panel (%d)"):format(hist), function() panelActions(frame, slot, function() openMore(at) end) end, sub = true }
		elseif open then
			list[#list + 1] = { "Close panel", function() WC.Panel.Close(slot) end, noCombat = true }
		elseif hist >= 1 then
			local title = WC.Panel.LastTitle and WC.Panel.LastTitle(slot)
			list[#list + 1] = { title and ("Open panel: " .. title) or "Open panel", function() WC.Panel.Reopen(slot) end, noCombat = true }
		end
	end
	-- 4. Message & visible links
	local last = WC.Transcript.LastMessage and WC.Transcript.LastMessage(frame.messages)
	if last then list[#list + 1] = { "Copy last message", function() WC.Transcript.CopyText(last) end, noCombat = true } end
	local links = WC.Transcript.LinksInView(frame.messages.scroll)
	if #links == 1 then
		list[#list + 1] = links[1]
	elseif #links > 1 then
		local at = #list + 1
		list[at] = { ("Links (%d)"):format(#links), function() show(links, frame.chatWell, frame, function() openMore(at) end) end, sub = true }
	end
	-- 5. Tab creation & organization
	list[#list + 1] = { "New conversation", WC.Conversations.New, off = WC.Link.Unheard }
	if active or WC.Companion.CanRename() then
		local at = #list + 1
		list[at] = { "Manage tabs", function() organize(frame, slot, function() openMore(at) end) end, off = WC.Link.Unheard, sub = true }
	end
	-- 6. Conversation maintenance (Compact / Start over)
	do
		local at = #list + 1
		list[at] = { "Conversation", function() conversationActions(frame, slot, name, function() openMore(at) end) end, off = WC.Link.Unheard, sub = true }
	end
	follow()
	show(list, frame.chatWell, frame, nil, selected and list[selected] and selected)
	K.refresh = openMore
end

WC.ConvMenu = {
	Open = function() return menu:IsShown() end,
	Owner = function() return K.owner end,
	Close = close,
	Back = back,
	Models = models,
	Setup = setup,
	Show = function(list, row, owner, parent) follow() show(list, row, owner, parent) end,
	More = function() openMore() end,
	Step = step,
	CrossDown = function()
		if menu:IsShown() and not WC.Mouse() then return padCrossDown() end
	end,
	CrossUp = function()
		if menu:IsShown() and not WC.Mouse() then return padCrossUp() end
		stopHold()
		K.armedEntry = nil
	end,
	CancelHold = function()
		stopHold()
		K.armedEntry = nil
	end,
}
if WC.SetMenu then WC.SetMenu(WC.ConvMenu.Show) end
