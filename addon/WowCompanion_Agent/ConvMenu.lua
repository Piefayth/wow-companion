-- WowCompanion_Agent: the window's menu (WC.ConvMenu.Show). Triangle on the Chat
-- tab (Jobs.lua binds it) opens it for the conversation in view: Send queued
-- now when there is one, the links in view, Clear chat (its lines out of the
-- window; the agent remembers them), Rename (Rename.lua), Compact (a /compact request: the
-- companion's `compact` command) and Start over (its chat emptied and the agent forgets the
-- conversation: the companion's `fresh` command, src/requests.rs). While it is
-- open it has the pad (WC.ConvMenu.Open()). With the keyboard and mouse it has
-- no legend and stands level with the pointer: a click picks a row, Close (the
-- last row) or a right click closes it.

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
local W, ROW, FOOT, PAD = 160, 28, 32, 6 -- a row; the legend's band (the drawer's art is drawn at it)
local RIM, RULE = 6, 3 -- the window's rim (Window.lua), the rule's width
local JOIN = 18 -- a joint's reach past the window's rim, out and up: RIM + JOIN at the edges' texel density (make_frame_art.py's)
local DRAWER = [[Interface\AddOns\WowCompanion_Agent\Art\Drawer-%s-26]] -- make_frame_art.py's DRAWER_VERSION
local menu = CreateFrame("Frame", "WCConvMenu", UIParent)
menu:Hide()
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
	return foot
end
local topFoot = joint("TopJoin", "TOP", 1, { 1 - F, 1 }, { 0, 1 - F })
local bottomFoot = joint("BottomJoin", "BOTTOM", -1, { 0, F }, { F, 1 })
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
local lit = menu:CreateTexture(nil, "BACKGROUND", nil, 2)
WC.Style.Stone(lit, "claude")
-- every page's legend (WC.Style.Legend), at the band's right
local legendFoot = CreateFrame("Frame", nil, menu)
legendFoot:SetHeight(WC.Style.LEGEND.box)
legendFoot:SetPoint("RIGHT", menu, "BOTTOMRIGHT", -RIM - PAD - 2, RIM + (FOOT - RULE) / 2)
local legend = WC.Style.Legend(legendFoot, 0, 0)
-- the legend's band under its rule, with the controller only; its height
local function foot(on)
	for _, t in ipairs({ ruleRight, rightLow, rule, band, legendFoot }) do t:SetShown(on) end
	right:ClearAllPoints()
	right:SetPoint("TOPLEFT", tr, "BOTTOMLEFT")
	right:SetPoint("BOTTOMRIGHT", on and ruleRight or br, "TOPRIGHT")
	body:ClearAllPoints()
	body:SetPoint("TOPLEFT", RIM, -1) -- under the top rim: the elbow's inner edge rises
	if on then body:SetPoint("BOTTOMRIGHT", rule, "TOPRIGHT") else body:SetPoint("BOTTOMRIGHT", -RIM, RIM) end
	return on and FOOT or 0
end
menu.rows = {}
local keys = CreateFrame("Frame", "WCConvMenuKeys", UIParent)

local function close()
	menu:Hide()
	if not InCombatLockdown() then ClearOverrideBindings(keys) end
end
menu:RegisterEvent("PLAYER_REGEN_DISABLED")
menu:SetScript("OnEvent", close)

local function paint()
	for i, row in ipairs(menu.rows) do
		local entry = menu.list[i]
		row:SetText(entry and entry[1] or "")
		row:SetShown(entry ~= nil)
		row:SetTextColor(unpack(i == menu.sel and WC.Style.NAME_LIT or WC.Style.NAME))
	end
	lit:ClearAllPoints()
	lit:SetPoint("TOPLEFT", menu.rows[menu.sel], "TOPLEFT", -10 - PAD, 0)
	lit:SetPoint("BOTTOMRIGHT", menu.rows[menu.sel], "BOTTOMRIGHT", PAD, 0)
end

local function plainButton(name, fn)
	local b = CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown")
	b:SetScript("OnClick", fn)
end
plainButton("WCConvMenuUp", function() menu.sel = menu.sel > 1 and menu.sel - 1 or #menu.list paint() end)
plainButton("WCConvMenuDown", function() menu.sel = menu.sel < #menu.list and menu.sel + 1 or 1 paint() end)
plainButton("WCConvMenuPick", function()
	local entry = menu.list[menu.sel]
	close()
	if entry then entry[2]() end
end)
plainButton("WCConvMenuBack", close)

-- a row under the mouse is the one chosen; a click picks it, a right click
-- closes. Taken by the mouse only with the keyboard and mouse: the pointer the
-- controller hides would choose the row it rests on.
menu.hits = {}
-- made as a list first needs it, in a fight too: WC.ChildFrame
local function hit(i)
	local b = WC.ChildFrame("Button", menu, true)
	menu.hits[i] = b
	b:SetAllPoints(menu.rows[i])
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:SetScript("OnEnter", function()
		menu.sel = i
		paint()
	end)
	b:SetScript("OnClick", function(_, button)
		if button == "RightButton" then return close() end
		menu.sel = i
		_G.WCConvMenuPick:Click()
	end)
end

-- list: { { name, fn }, ... }; the drawer level with `row`, the pad its own
-- until a pick or back
local function show(list, row)
	if InCombatLockdown() then return end
	local mouse = WC.Mouse()
	if mouse then
		list = { unpack(list) }
		list[#list + 1] = { "Close", function() end }
	end
	menu.list = list
	menu.sel = 1
	for i = #menu.rows + 1, #menu.list do
		local text = menu:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
		text:SetHeight(ROW)
		text:SetPoint("TOPLEFT", RIM + PAD + 10, -RIM - PAD - (i - 1) * ROW)
		text:SetPoint("TOPRIGHT", -RIM - PAD, -RIM - PAD - (i - 1) * ROW)
		text:SetJustifyH("LEFT")
		menu.rows[i] = text
		hit(i)
	end
	for i, b in ipairs(menu.hits) do
		b:SetShown(i <= #menu.list)
		b:EnableMouse(mouse)
	end
	local footH = foot(not mouse)
	local legendW = legend:Set({ { "PAD1", "Select" }, { "PAD2", "Back" } })
	legendFoot:SetWidth(math.max(1, legendW))
	local window = WC.Companion.built()
	local wide = mouse and 0 or legendW + 2 * (RIM + PAD) + 16
	for i, entry in ipairs(menu.list) do
		menu.rows[i]:SetText(entry[1])
		wide = math.max(wide, menu.rows[i]:GetUnboundedStringWidth() + 2 * (RIM + PAD) + 10)
	end
	menu:SetSize(math.max(W, wide), RIM + PAD + #menu.list * ROW + PAD + footH + RIM)
	menu:SetScale(window:GetEffectiveScale() / UIParent:GetEffectiveScale())
	-- over the window: its joints lie over the window's rim
	menu:SetFrameStrata(window:GetFrameStrata())
	menu:SetFrameLevel(window:GetFrameLevel() + 30)
	menu:ClearAllPoints()
	if mouse then
		-- with the mouse, on the window's rim level with the pointer (where the right click was),
		-- held within the window's height so its joints stay on the rim (the menu's scale is the
		-- window's: one unit for both)
		local y = (select(2, GetCursorPosition()) - window:GetTop() * window:GetEffectiveScale()) / menu:GetEffectiveScale()
		y = math.max(menu:GetHeight() - window:GetHeight(), math.min(0, y + RIM + PAD))
		menu:SetPoint("TOPLEFT", window, "TOPRIGHT", -RIM, y)
	else
		menu:SetPoint("LEFT", window, "RIGHT", -RIM, 0)
		menu:SetPoint("TOP", row, "TOP", 0, RIM + PAD)
	end
	paint()
	menu:Show()
	SetOverrideBindingClick(keys, true, "PADDUP", "WCConvMenuUp")
	SetOverrideBindingClick(keys, true, "PADDDOWN", "WCConvMenuDown")
	SetOverrideBindingClick(keys, true, "PAD1", "WCConvMenuPick")
	for _, key in ipairs({ "PAD2", "PAD3", "PAD4", "PADDLEFT", "PADDRIGHT" }) do
		SetOverrideBindingClick(keys, true, key, "WCConvMenuBack")
	end
end

-- the window closing takes the menu with it
local function follow()
	local frame = WC.Companion.built()
	if frame and not frame.convMenuFollows then
		frame.convMenuFollows = true
		frame:HookScript("OnHide", close)
	end
end

plainButton("WCConvMore", function()
	local frame = WC.Companion.window()
	if not frame then return end
	local slot = WowCompanion_ViewSlot()
	local name = WC.Conversations.Label(slot)
	local list = {}
	if WC.Jobs.Sendable() then list[1] = { "Send queued now", WC.Jobs.SendNow } end
	for _, entry in ipairs(WC.Transcript.LinksInView(frame.messages.scroll)) do list[#list + 1] = entry end
	list[#list + 1] = { "Clear chat", function()
		WC.Companion.clear(slot)
		WC.Say(("%s: chat cleared"):format(name))
	end }
	if WC.Companion.CanRename() then list[#list + 1] = { "Rename", function() WC.Companion.Rename(slot) end } end
	list[#list + 1] = { "Compact", function()
		WowCompanion_Strip.Command("compact " .. WC.Conversations.Wire(slot))
		WC.Say(("%s compacts: its answer says the new size"):format(name))
	end }
	list[#list + 1] = { "Start over", function()
		WowCompanion_Strip.Command("fresh " .. WC.Conversations.Wire(slot))
		WC.Say(("%s starts over: chat cleared, the conversation forgotten"):format(name))
	end }
	follow()
	show(list, frame.chatWell)
end)

WC.ConvMenu = {
	BUTTON = "WCConvMore",
	Open = function() return menu:IsShown() end,
	Close = close,
	Show = function(list, row) follow() show(list, row) end,
}
