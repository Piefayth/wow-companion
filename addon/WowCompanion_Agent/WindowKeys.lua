-- The Companion window's pad, held only while the window has the controller's
-- focus. Out of a fight: L1 and R1 change tab, as Blizzard's tabbed windows do;
-- a page may set page.pad for the rest (the Chat tab's is here):
--   pad.step(dir)                  d-pad left and right
--   pad.scroll(pixels)             d-pad up and down, held
--   pad.move(dx, dy)               all four of the d-pad, one step a press, repeating
--                                  while held (a cursor of the page's own: the map's)
--   pad.square(), pad.squareLabel()
--   pad.squareButton()             a secure button's name for square to click instead
--                                  (a macro, which a protected call needs), or nil
--   pad.crossButton()              the same for cross (Auction's Selling posts with it)
--   pad.spot                       the page's details pane: square's action is also a
--                                  button at its bottom left, in either mode (below)
--   pad.first()                    the button the cursor goes to as the page comes up
--   pad.menu()                     triangle: { { name, fn }, ... } for the window's
--                                  drawer (ConvMenu.lua), level with the page's top
--   pad.triangle()                 triangle, while the page sets it: the page's own (the
--                                  Compendium's Map), never a drawer
--   pad.stick()                    R3, the right stick's click (the map's zoom mode)
--   pad.prompts()                  the legend's { { key, words }, ... } for the page's own keys

--   pad.circle                     circle, while the page sets it (a mode of the page's
--                                  to leave); unset, circle is Blizzard's close
--   pad.cross                      cross, while the page sets it (a page that is one stop for
--                                  Blizzard's cursor and walks its own: the Compendium's);
--                                  unset, cross is Blizzard's press of the button under its cursor
-- L1 and R1 also pick a conversation with the talk button, so a tab changes on
-- their release, and only when no other button (minus too) was down in the hold.
-- With the keyboard and mouse (WC.Mouse()) none of this is drawn: the tabs, the
-- views and the rows are clicked, the chat scrolled with the wheel, the menu
-- opened with a right click (WC.Window.Menu), and Tab (Shift+Tab back) is the
-- d-pad's left and right while the pointer is over the window (below).

local SCROLL_SPEED, SCROLL_TAP = 700, 24 -- pixels a second held, and at the press
local MOVE_WAIT, MOVE_EVERY = 0.3, 0.05 -- a held move: seconds to its first repeat, then between
local keys = CreateFrame("Frame")
local held, spoiled, bound, scrolling
local moving, moveWait -- the held move's { dx, dy }, seconds to its next step
local hadFocus -- the window had the controller's focus at the last frame
local DIM = 0.35 -- a key's glyph while the window does not have the pad
local glyphs = {}
local function glyphAlpha() return WC.Mouse() and 0 or bound and 1 or DIM end

local function window() return WC.Companion.window() end
local fade

-- the conversation dir (1 or -1) on from the one in view, round the ends: the
-- d-pad's, and Tab's in the request box (Window.lua)
function WC.Window.StepConversation(dir)
	local list, view = WC.Conversations.list, WowCompanion_ViewSlot()
	for i, slot in ipairs(list) do
		if slot == view then return WowCompanion_SetConversation(list[(i - 1 + dir) % #list + 1]) end
	end
end

local chat = { pad = {
	step = WC.Window.StepConversation,
	prompts = function() return { { "DIRPADHORIZONTAL", "Conversation" } } end,
	scroll = function(pixels)
		local s = window().messages.scroll
		s:SetVerticalScroll(math.max(0, math.min(s:GetVerticalScrollRange(), s:GetVerticalScroll() + pixels)))
	end,
} }

local function page(w)
	local tab = w.currentTab or 1
	if tab == 1 then return chat end
	return w.pages and w.pages[tab]
end

-- any button but `key`; a stick's directions are movement, not presses
local function othersDown(key)
	local modifiers, bases = WC.Pad.State()
	if not modifiers then return false end
	for _, name in ipairs(modifiers) do
		if name ~= key and not name:find("^PAD[LR]STICK%u") then return true end
	end
	return next(bases) ~= nil
end

local function aim(w)
	local p = page(w)
	WC.AimCursor(w, p and p.pad and p.pad.first and p.pad.first() or w.Tabs[w.currentTab])
	WC.FocusArt.Sync()
end
function WC.Window.AimPage()
	local w = window()
	if w and WC.IsFocused(w) then aim(w) end
end

local function shoulder(name, key, dir)
	local b = CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("OnClick", function(_, _, down)
		if down then
			held, spoiled = key, othersDown(key)
		elseif held == key then
			local tap = not spoiled and not othersDown(key)
			held = nil
			local w = window()
			if tap and w and WC.IsFocused(w) then
				w.SelectTab(w.currentTab + dir)
				aim(w)
			end
		end
	end)
end
shoulder("WCWindowTabPrev", "PADLSHOULDER", -1)
shoulder("WCWindowTabNext", "PADRSHOULDER", 1)

local function currentPad()
	local w = window()
	return w and page(w) and page(w).pad
end

local function pagePress(name, fn)
	local b = CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown")
	b:SetScript("OnClick", function()
		local pad = currentPad()
		if pad then fn(pad) end
	end)
end
pagePress("WCWindowViewPrev", function(pad) if pad.step then pad.step(-1) end end)
pagePress("WCWindowViewNext", function(pad) if pad.step then pad.step(1) end end)
pagePress("WCWindowSquare", function(pad) if pad.square then pad.square() end end)
pagePress("WCWindowStick", function(pad) if pad.stick then pad.stick() end end)
pagePress("WCWindowCircle", function(pad) if pad.circle then pad.circle() end end)
pagePress("WCWindowCross", function(pad) if pad.cross then pad.cross() end end)
-- the drawer at the page's top, one place whatever is chosen
pagePress("WCWindowTriangle", function(pad)
	if pad.triangle then return pad.triangle() end
	local list = pad.menu and pad.menu()
	if list and #list > 0 then WC.ConvMenu.Show(list, page(window())) end
end)
-- The menu of the page in view, as triangle opens it: the Chat tab's (ConvMenu.lua)
-- or the page's own. The mouse's way in: a right click on what it acts on (the
-- chat, a conversation, a list's row, Style.lua).
function WC.Window.Menu()
	local w = window()
	if not w or InCombatLockdown() then return end
	if (w.currentTab or 1) == 1 then return _G[WC.ConvMenu.BUTTON]:Click() end
	_G.WCWindowTriangle:Click()
end

local function scrollKey(name, dir)
	local b = CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("OnClick", function(_, _, down)
		scrolling = down and dir or nil
		local pad = currentPad()
		if down and pad and pad.scroll then pad.scroll(dir * SCROLL_TAP) end
	end)
end
scrollKey("WCWindowScrollUp", -1)
scrollKey("WCWindowScrollDown", 1)

local function moveKey(name, dx, dy)
	local b = CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("OnClick", function(_, _, down)
		local pad = currentPad()
		if not down then
			if moving and moving[1] == dx and moving[2] == dy then moving = nil end
			return
		end
		moving, moveWait = { dx, dy }, MOVE_WAIT
		if pad and pad.move then pad.move(dx, dy) end
	end)
end
moveKey("WCWindowMoveLeft", -1, 0)
moveKey("WCWindowMoveRight", 1, 0)
moveKey("WCWindowMoveUp", 0, -1)
moveKey("WCWindowMoveDown", 0, 1)

-- A key's glyph on the thing it changes (L1 and R1 on the end tabs, the d-pad on
-- a row of views): lit while the window holds the keys
function WC.Window.KeyGlyph(parent, key)
	local g = parent:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	g:SetText(WowCompanion_Glyph(key))
	g:SetAlpha(glyphAlpha())
	glyphs[#glyphs + 1] = g
	return g
end

-- A row of views along a page's top, stepped by the d-pad's left and right
-- (the page's pad.step), never by the cursor. WC.Window.Views(page, names, pick)
-- -> views: views.body, the page below the row; views:Paint(i, dim) lights view i
-- (dim[j] true: view j dimmed, nothing in it, so a step there is not spent finding
-- that out); a press on one calls pick(i).
local VIEW_STRIP, VIEW_KEY_ROOM = 36, 28 -- the d-pad's glyph, outside each end
function WC.Window.Views(p, names, pick)
	local views = { tabs = {} }
	local body = CreateFrame("Frame", nil, p)
	body:SetPoint("TOPLEFT", 0, -VIEW_STRIP - WC.Style.BLEED_Y)
	body:SetPoint("BOTTOMRIGHT")
	views.body = body
	local strip = CreateFrame("Frame", nil, p)
	strip:SetPoint("TOPLEFT")
	strip:SetPoint("TOPRIGHT")
	strip:SetHeight(VIEW_STRIP - 4)
	for i, name in ipairs(names) do
		local b = WC.Style.ChoiceRow(strip)
		b.text:SetPoint("LEFT", 2, 0)
		b.text:SetPoint("RIGHT", -2, 0)
		b.text:SetJustifyH("CENTER")
		b:SetText(name)
		b:SetScript("OnClick", function() pick(i) end)
		views.tabs[i] = b
	end
	WC.Window.KeyGlyph(strip, "PADDLEFT"):SetPoint("CENTER", strip, "LEFT", VIEW_KEY_ROOM / 2, 0)
	WC.Window.KeyGlyph(strip, "PADDRIGHT"):SetPoint("CENTER", strip, "RIGHT", -VIEW_KEY_ROOM / 2, 0)
	WC.MarkIgnored(strip)
	function views:Paint(chosen, dim)
		local w = (strip:GetWidth() - 2 * VIEW_KEY_ROOM) / #self.tabs
		for i, b in ipairs(self.tabs) do
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", VIEW_KEY_ROOM + (i - 1) * w, 0)
			b:SetSize(w, VIEW_STRIP - 4)
			b:SetChosen(i == chosen)
			b:SetAlpha(dim and dim[i] and i ~= chosen and 0.45 or 1)
		end
	end
	return views
end

-- The d-pad is all the page's: the cursor cannot move, so it is not drawn
-- (FocusArt.lua)
function WC.Window.PointerIdle()
	local flags = bound and bound:match("^[^|]*")
	return flags and (flags:find("d") or flags:find("s") and flags:find("v")) and true or false
end

-- what bind set: key -> the action GetBindingAction(key, true) gives while it is ours
local held_keys = {}
local function set(key, button)
	SetOverrideBindingClick(keys, true, key, button)
	held_keys[key] = "CLICK " .. button .. ":LeftButton"
end
-- Blizzard's binding stack sets its keys again at its every change (the cursor's moves, a
-- focus), over ours: circle and cross went back to Blizzard's close and press while the page
-- held them (2026-12-02). So the keys are set again whenever one is not ours.
local function ours()
	for key, action in pairs(held_keys) do
		if GetBindingAction(key, true) ~= action then return false end
	end
	return true
end

-- want: nil, or which of the page's keys to hold ("s" step, "v" scroll, "d" move, "q" square, "m" menu,
-- "r" R3, "c" circle, "x" cross),
-- then "|" and the secure button square clicks, then "|" and cross's, if the page names them
local function bind(want)
	if want == bound and (not want or ours()) then return end
	bound = want
	held_keys = {}
	held, scrolling, moving = nil, nil, nil
	for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
	ClearOverrideBindings(keys)
	WC.FocusArt.Sync()
	if not want then return end
	local flags, button, crossButton = want:match("^([^|]*)|([^|]*)|?(.*)$")
	want = flags
	-- L1 is the game's emulated Ctrl, so its press may arrive under either name
	set("PADLSHOULDER", "WCWindowTabPrev")
	set("CTRL-PADLSHOULDER", "WCWindowTabPrev")
	set("PADRSHOULDER", "WCWindowTabNext")
	if want:find("s") then
		set("PADDLEFT", "WCWindowViewPrev")
		set("PADDRIGHT", "WCWindowViewNext")
	end
	if want:find("v") then
		set("PADDUP", "WCWindowScrollUp")
		set("PADDDOWN", "WCWindowScrollDown")
	end
	if want:find("d") then
		set("PADDLEFT", "WCWindowMoveLeft")
		set("PADDRIGHT", "WCWindowMoveRight")
		set("PADDUP", "WCWindowMoveUp")
		set("PADDDOWN", "WCWindowMoveDown")
	end
	if button ~= "" then
		set("PAD3", button)
	elseif want:find("q") then
		set("PAD3", "WCWindowSquare")
	end
	if want:find("m") then set("PAD4", "WCWindowTriangle") end
	if want:find("r") then set("PADRSTICK", "WCWindowStick") end
	if want:find("c") then set("PAD2", "WCWindowCircle") end
	if crossButton ~= "" then
		set("PAD1", crossButton)
	elseif want:find("x") then
		set("PAD1", "WCWindowCross")
	end
end

-- The window sits back, partly see-through, while it does not have the controller's
-- focus (2026-12-04, the player's ask), and comes up full when focused, typed
-- into, its menu open, played by mouse and keyboard, or in a fight (where it is the Chat tab alone,
-- shown and hidden by minus). SetAlpha is not one of the calls a fight refuses.
local FADED, FADE_SPEED = 0.55, 4
local function owns(w, f)
	while f do
		if f == w then return true end
		f = f:GetParent()
	end
	return false
end
function fade(dt)
	local w = window()
	if not (w and w:IsShown()) then return end
	-- not under the mouse: the pointer, hidden on the pad, still sits where it was left,
	-- often on the window, so IsMouseOver held it full (2026-12-04). With the mouse and
	-- keyboard it never fades: a mouse user may not want it (the player's word).
	local full = WC.Mouse() or InCombatLockdown() or WC.IsFocused(w)
		or owns(w, GetCurrentKeyBoardFocus()) or (WC.ConvMenu and WC.ConvMenu.Open())
	local want, now = full and 1 or FADED, w:GetAlpha()
	if now == want then return end
	local step = FADE_SPEED * dt
	local alpha = now < want and math.min(want, now + step) or math.max(want, now - step)
	-- Faded, every stone stacked over the window's own backing (the wells' floors, the
	-- turns' bands) is lifted, so the window is one layer of stone throughout and evenly
	-- clear: where two stacked, faded it read near solid (2026-12-04, the player's word;
	-- a second backing under the thin parts went the other way, and SetIsFrameBuffer,
	-- the honest way, stripped the whole UI's textures).
	WC.WindowFlat(alpha < 1)
	w:SetAlpha(alpha)
end

keys:SetScript("OnUpdate", WC.Perf.Wrap("Window keys", function(_, dt)
	if held and othersDown(held) then spoiled = true end
	local pad = currentPad()
	if scrolling and pad and pad.scroll then pad.scroll(scrolling * SCROLL_SPEED * dt) end
	if moving and pad and pad.move then
		moveWait = moveWait - dt
		if moveWait <= 0 then
			moveWait = MOVE_EVERY
			pad.move(moving[1], moving[2])
		end
	end
	fade(dt)
	if InCombatLockdown() then return end
	local w = window()
	local focused = w and WC.IsFocused(w)
	-- the window come into the controller's focus: the cursor onto the page's first button
	-- (Blizzard's own pick is the last button or the top left, a tab: a page's own keys then
	-- answered while cross pressed the tab, 2026-12-02)
	if focused and not hadFocus and pad and pad.first then aim(w) end
	hadFocus = focused
	if not focused or (WC.ConvMenu and WC.ConvMenu.Open()) then return bind(nil) end
	bind("t" .. (pad and pad.step and "s" or "") .. (pad and pad.scroll and "v" or "") .. (pad and pad.move and "d" or "") .. (pad and pad.square and "q" or "")
		.. (pad and (pad.menu or pad.triangle) and "m" or "") .. (pad and pad.stick and "r" or "") .. (pad and pad.circle and "c" or "") .. (pad and pad.cross and "x" or "") .. "|" .. (pad and pad.squareButton and pad.squareButton() or "")
		.. "|" .. (pad and pad.crossButton and pad.crossButton() or ""))
	-- the pointer held as the page has it, every frame: Blizzard colours it again by itself (a
	-- spell cast changing), and it then stood lit at the page's left edge, pointing at nothing
	WC.FocusArt.Sync()
end))

-- In a fight the window is the Chat tab alone: minus shows and hides it
-- (Link.lua's talk button, through the fightTap frame ref), the other tabs are
-- dimmed and do nothing, and while the cursor is on one of its stops the d-pad
-- scrolls and changes conversation and circle closes. Override bindings are
-- refused to addon code then, so those keys are set by secure code: each stop is
-- protected and its OnEnter and OnLeave wrapped, the window owning the bindings
-- (measured 2026-11-27, docs/history.md: on unprotected stops nothing bound).
-- Every stop the cursor can reach in a fight is one of these: the tabs and the
-- corner grip; the close button (the template's, unprotected) is the mouse's alone.
-- Circle clicks a protected button of its own that hides the window: a wrapped
-- script runs in a fight only on a protected frame (SecureHandlers.lua,
-- IsWrapEligible), and the template's CloseButton is not one, so circle bound to it
-- did nothing in a fight (the player, 2026-12-05).
local FIGHT_KEYS = {
	{ "PADDUP", "WCWindowScrollUp" }, { "PADDDOWN", "WCWindowScrollDown" },
	{ "PADDLEFT", "WCWindowViewPrev" }, { "PADDRIGHT", "WCWindowViewNext" },
	{ "PAD2", "WCWindowFightClose" },
}
local FIGHT_BIND, DIM_TAB = "", 0.4
for _, k in ipairs(FIGHT_KEYS) do
	FIGHT_BIND = FIGHT_BIND .. ("control:SetBindingClick(true, %q, %q) "):format(k[1], k[2])
end
function WC.Window.FightReady(w)
	local close = CreateFrame("Button", "WCWindowFightClose", w, "SecureHandlerClickTemplate")
	close:RegisterForClicks("AnyDown")
	close:Hide()
	close:SetAttribute("_onclick", [[ if PlayerInCombat() then self:GetParent():Hide() end ]])
	if w.CloseButton then WC.MarkIgnored(w.CloseButton) end
	local stops = {}
	for _, tab in ipairs(w.Tabs) do stops[#stops + 1] = tab end
	if w.grip and w.grip:IsProtected() then stops[#stops + 1] = w.grip end
	for _, stop in ipairs(stops) do
		SecureHandlerWrapScript(stop, "OnEnter", w, "if PlayerInCombat() then " .. FIGHT_BIND .. "end")
		SecureHandlerWrapScript(stop, "OnLeave", w, [[ control:ClearBindings() ]])
	end
	SecureHandlerSetFrameRef(WCTalkKey, "fightTap", w)
end
-- the out-of-fight bindings go before the lockdown takes them out of reach,
-- and the fight's are set for a cursor already on the window, which no OnEnter
-- will announce
keys:RegisterEvent("PLAYER_REGEN_DISABLED")
keys:RegisterEvent("PLAYER_REGEN_ENABLED")
keys:SetScript("OnEvent", function(_, event)
	local w = window()
	if event == "PLAYER_REGEN_ENABLED" then
		if not w then return end
		ClearOverrideBindings(w)
		for _, tab in ipairs(w.Tabs) do tab:SetAlpha(1) end
		return
	end
	bind(nil)
	if not w then return end
	w.SelectTab(1)
	for i, tab in ipairs(w.Tabs) do tab:SetAlpha(i == 1 and 1 or DIM_TAB) end
	if not WC.IsFocused(w) then return end
	for _, k in ipairs(FIGHT_KEYS) do SetOverrideBindingClick(w, true, k[1], k[2]) end
	aim(w)
end)

-- The page's button: square's action as a button at the bottom left of the
-- page's details (pad.spot), clicked with the mouse and
-- wearing the square glyph with the controller, whose square presses it through
-- its binding. Protected, so a page whose action is a protected press
-- (pad.squareButton) has it clicked; a page's own action runs after the click.
-- On the page, so it hides with it; placed out of a fight only.
local pageButton = WC.Style.Button(UIParent, "WCPageButton", "SecureActionButtonTemplate")
pageButton:Hide()
pageButton:RegisterForClicks("AnyDown")
pageButton:SetAttribute("type", "click")
pageButton:SetScript("PostClick", function(self)
	if not self.target and self.pad and self.pad.square then self.pad.square() end
end)
WC.MarkIgnored(pageButton)
function WC.Window.PageButton(w)
	if InCombatLockdown() then return end
	local p = page(w)
	local pad = p and p.pad
	local label = pad and pad.spot and pad.squareLabel and pad.squareLabel()
	if not label then return pageButton:Hide() end
	local target = pad.squareButton and pad.squareButton()
	if target ~= pageButton.target then
		pageButton:SetAttribute("clickbutton", target and _G[target] or nil)
		pageButton.target = target
	end
	pageButton.pad = pad
	if pageButton:GetParent() ~= p then
		pageButton:SetParent(p)
		pageButton:ClearAllPoints()
	end
	-- a page may centre it on its foot (the Loot tab's, on its foot plate)
	if pageButton.centre ~= (pad.spotCentre or false) or pageButton:GetNumPoints() == 0 then
		pageButton.centre = pad.spotCentre or false
		pageButton:ClearAllPoints()
		if pageButton.centre then
			pageButton:SetPoint("BOTTOM", pad.spot, "BOTTOM", 0, 0)
		else
			pageButton:SetPoint("BOTTOMLEFT", pad.spot, "BOTTOMLEFT", -2, 0)
		end
	end
	pageButton:SetFrameLevel(pad.spot:GetFrameLevel() + 5)
	pageButton:SetLabel(WC.Mouse() and label or WowCompanion_Glyph("PAD3") .. " " .. label)
	pageButton:Show()
end

-- Tab over the window, with the keyboard and mouse: the page's next view (the
-- Chat tab's next conversation), Shift+Tab the one before, bound while the
-- pointer is over the window and out of a fight. Anywhere else, and in a fight,
-- Tab is the game's own (targeting). The request box takes Tab itself while it
-- has the keyboard (Window.lua).
local tabKeys = CreateFrame("Frame")
local tabBound, sinceCheck = false, 0
local function bindTab(on)
	if on == tabBound or InCombatLockdown() then return end
	tabBound = on
	ClearOverrideBindings(tabKeys)
	if on then
		SetOverrideBindingClick(tabKeys, true, "TAB", "WCWindowViewNext")
		SetOverrideBindingClick(tabKeys, true, "SHIFT-TAB", "WCWindowViewPrev")
	end
end
tabKeys:SetScript("OnUpdate", WC.Perf.Wrap("Window tab keys", function(_, elapsed)
	sinceCheck = sinceCheck + elapsed
	if sinceCheck < 0.1 then return end
	sinceCheck = 0
	local w = window()
	bindTab(WC.Mouse() and w and w:IsShown() and w:IsMouseOver() and true or false)
end))
tabKeys:RegisterEvent("PLAYER_REGEN_DISABLED")
tabKeys:SetScript("OnEvent", function()
	ClearOverrideBindings(tabKeys)
	tabBound = false
end)

WC.Module("WindowKeys"):On("INPUT_MODE", function()
	for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
end)

-- the legend's prompts ({ key, words }, Style.Legend) for what these keys do on the page in view
function WC.Window.KeyPrompts(w)
	local out = {}
	local pad = page(w) and page(w).pad
	if pad and pad.scroll then out[#out + 1] = { "DIRPADVERTICAL", "Scroll" } end
	-- square's own words are on the page's button (WC.Window.PageButton)
	if not (pad and pad.spot) then
		local label = pad and pad.squareLabel and pad.squareLabel()
		if label then out[#out + 1] = { "PAD3", label } end
	end
	local menu = pad and pad.menu and pad.menu()
	if menu and #menu > 0 then out[#out + 1] = { "PAD4", "Menu" } end
	for _, p in ipairs(pad and pad.prompts and pad.prompts() or {}) do out[#out + 1] = p end
	return out
end
