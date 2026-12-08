-- The Companion window's pad, held only while the window has the controller's
-- focus. In a fight the window is the Chat tab alone, its keys the Chat tab's (below).
-- Out of a fight: L1 and R1 change tab, as Blizzard's tabbed windows do;
-- a page may set page.pad for the rest (the Chat tab's is here):
--   pad.step(dir)                  d-pad left and right
--   pad.scroll(pixels)             d-pad up and down, held
--   pad.move(dx, dy)               all four of the d-pad, one step a press, repeating
--                                  while held (a cursor of the page's own: the map's)
--   pad.square(), pad.squareLabel()
--   pad.crossButton()              a secure button's name for cross to click instead
--                                  (a macro, which a protected call needs: Auction's
--                                  Sell posts with it), or nil
--   pad.first()                    the button the cursor goes to as the page comes up
--   pad.menu()                     triangle: { { name, fn }, ... } for the window's
--                                  drawer (ConvMenu.lua), level with the page's top
--   pad.triangle()                 triangle, while the page sets it: the page's own (the
--                                  Compendium's Map), never a drawer
--   pad.stick()                    R3, the right stick's click (the map's zoom mode)
--   pad.prompts()                  the legend's { { key, words, hold }, ... } for the page's own
--                                  keys; `shown` on one whose mouse form is on the page already;
--                                  `cant` on one whose press cannot act now (its words why, dim):
--                                  no key clicks it, the foot's button for it cannot be clicked

--   pad.circle                     circle, while the page sets it (a mode of the page's
--                                  to leave); unset, circle is Blizzard's close
--   pad.cross                      cross, while the page sets it (a page that is one stop for
--                                  Blizzard's cursor and walks its own: the Compendium's);
--                                  unset, cross is Blizzard's press of the button under its cursor
-- L1 and R1 also pick a conversation with the talk button, so a tab changes on
-- their release, and only when no other button (minus too) was down in the hold.
-- With the keyboard and mouse (WC.Mouse()) no key is bound: every key the legend
-- would say is a button in the window's foot clicking what the key clicks (the
-- foot, below), the tabs, the views and the rows are clicked, the chat scrolled
-- with the wheel, a right click is triangle (WC.Window.Menu), and Tab (Shift+Tab
-- back) is the d-pad's left and right while the pointer is over the window (below).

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
	-- the conversations are clicked in the band with the mouse
	prompts = function() return { { "DIRPADHORIZONTAL", "Conversation", shown = true } } end,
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
-- w: the window, given by its own tab switch (asking window() there rebuilt the window while it was
-- being built, a loop the game ended by stopping the addon at every load, 2026-12-05)
function WC.Window.AimPage(w)
	w = w or window()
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
	b:SetScript("OnClick", function(_, _, down)
		local pad = currentPad()
		if pad and down then fn(pad) end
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
	if (w.currentTab or 1) == 1 then return _G[WC.ConvMenu.BUTTON]:Click("LeftButton", true) end
	_G.WCWindowTriangle:Click("LeftButton", true)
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

-- A key's glyph on the thing it changes (L1 and R1 on the end tabs): lit while the window holds
-- the keys
function WC.Window.KeyGlyph(parent, key)
	local g = parent:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	g:SetText(WowCompanion_Glyph(key))
	g:SetAlpha(glyphAlpha())
	glyphs[#glyphs + 1] = g
	return g
end

-- The button each key clicks on the page in view, the one map the pad's bindings
-- and the foot's buttons are made from: key -> a button's name, or for a d-pad
-- axis { the earlier way's, the later way's } (left, right; up, down)
local function keyMap(pad)
	local map = {}
	if not pad then return map end
	map.PAD1 = pad.crossButton and pad.crossButton() or pad.cross and "WCWindowCross" or nil
	map.PAD2 = pad.circle and "WCWindowCircle" or nil
	map.PAD3 = pad.square and "WCWindowSquare" or nil
	map.PAD4 = (pad.menu or pad.triangle) and "WCWindowTriangle" or nil
	map.PADRSTICK = pad.stick and "WCWindowStick" or nil
	if pad.move then
		map.DIRPADHORIZONTAL = { "WCWindowMoveLeft", "WCWindowMoveRight" }
		map.DIRPADVERTICAL = { "WCWindowMoveUp", "WCWindowMoveDown" }
	else
		map.DIRPADHORIZONTAL = pad.step and { "WCWindowViewPrev", "WCWindowViewNext" } or nil
		map.DIRPADVERTICAL = pad.scroll and { "WCWindowScrollUp", "WCWindowScrollDown" } or nil
	end
	return map
end
local AXES = { DIRPADHORIZONTAL = { "PADDLEFT", "PADDRIGHT" }, DIRPADVERTICAL = { "PADDUP", "PADDDOWN" } }
local boundMap

-- The d-pad is all the page's: the cursor cannot move, so it is not drawn
-- (FocusArt.lua)
function WC.Window.PointerIdle()
	return boundMap ~= nil and boundMap.DIRPADHORIZONTAL ~= nil and boundMap.DIRPADVERTICAL ~= nil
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

-- map: nil (nothing held), or keyMap's for the page in view; the shoulders change tab whatever it holds
local function bind(map)
	local want
	if map then
		local parts = {}
		for key, target in pairs(map) do
			parts[#parts + 1] = key .. "=" .. (type(target) == "table" and table.concat(target, ",") or target)
		end
		table.sort(parts)
		want = table.concat(parts, "|")
	end
	if want == bound and (not want or ours()) then return end
	bound, boundMap = want, map
	held_keys = {}
	held, scrolling, moving = nil, nil, nil
	for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
	ClearOverrideBindings(keys)
	WC.FocusArt.Sync()
	if not map then return end
	-- L1 is the game's emulated Ctrl, so its press may arrive under either name
	set("PADLSHOULDER", "WCWindowTabPrev")
	set("CTRL-PADLSHOULDER", "WCWindowTabPrev")
	set("PADRSHOULDER", "WCWindowTabNext")
	for key, target in pairs(map) do
		if type(target) == "table" then
			set(AXES[key][1], target[1])
			set(AXES[key][2], target[2])
		else
			set(key, target)
		end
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
	bind(keyMap(pad))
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
		w.inCombat = false
		ClearOverrideBindings(w)
		for _, tab in ipairs(w.Tabs) do tab:SetAlpha(1) end
		return
	end
	bind(nil)
	if not w then return end
	w.inCombat = true
	w.SelectTab(1)
	for i, tab in ipairs(w.Tabs) do tab:SetAlpha(i == 1 and 1 or DIM_TAB) end
	if not WC.IsFocused(w) then return end
	for _, k in ipairs(FIGHT_KEYS) do SetOverrideBindingClick(w, true, k[1], k[2]) end
end)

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
	local pad = currentPad()
	bindTab(WC.Mouse() and w and w:IsShown() and w:IsMouseOver() and pad and pad.step and true or false)
end))
tabKeys:RegisterEvent("PLAYER_REGEN_DISABLED")
tabKeys:SetScript("OnEvent", function()
	ClearOverrideBindings(tabKeys)
	tabBound = false
end)

WC.Module("WindowKeys"):On("INPUT_MODE", function()
	for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
	-- Tab given back at once as the mouse goes (a mouse preview ending, Engine.lua: the controller's
	-- hidden pointer may still rest on the window), not at the next check; in a fight
	-- PLAYER_REGEN_DISABLED has already cleared it
	if not WC.Mouse() then bindTab(false) end
end)

-- the legend's prompts ({ key, words, hold }, Style.Legend) for what these keys do on the page in
-- view, each with the button its key clicks (keyMap's: `button`, what the foot clicks with the mouse)
function WC.Window.KeyPrompts(w)
	local out = {}
	local shown = page(w)
	-- A page with direct mouse rows supplies its own commands, not cloned pad keys.
	if shown and shown.mouseRows and WC.Mouse() then return out end
	local pad = shown and shown.pad
	-- the chat's scroll is the mouse wheel's
	if pad and pad.scroll then out[#out + 1] = { "DIRPADVERTICAL", "Scroll", shown = true } end
	local label = pad and pad.squareLabel and pad.squareLabel()
	if label then out[#out + 1] = { "PAD3", label } end
	local menu = pad and pad.menu and pad.menu()
	if menu and #menu > 0 then out[#out + 1] = { "PAD4", "Menu" } end
	for _, p in ipairs(pad and pad.prompts and pad.prompts() or {}) do out[#out + 1] = p end
	local map = keyMap(pad)
	for _, p in ipairs(out) do
		if not p.cant then p.button = p.button or map[p[1]] end
	end
	return out
end

-- a page's right click (a list's row, Style.List's onMenu): triangle, as the window opens it
WC.Module("WindowMenu"):On("PAGE_MENU", function() WC.Window.Menu() end)

-- The foot: with the keyboard and mouse the legend's keys are buttons hanging under the window
-- (Window.lua's Foot), each clicking what its key clicks: every prompt with a button and no mouse
-- form on the page already (`shown`), in the legend's order from the right. A press is a secure
-- button of ours, so what the game takes only from a hardware press (posting, buying, the offer's
-- macro) is the click itself: its macro is /click of the key's button on the edge that button acts
-- on (a secure one's SecureActionButton_ShouldUseOnKeyDown; ours that are not secure act on the
-- down edge, AnyDown, whatever the CVar), run as the left mouse button comes up, as Blizzard's
-- buttons act. A press that must be held is held on its button: the key's button goes down with the
-- mouse button (the hold's clock) and is let go with it, the foot button drawing the hold as its row
-- does (Style.Charge, from LEGEND_HOLD's record). A press that cannot act now (`cant`) keeps its
-- place as a button that cannot be clicked, dim, its word why. A d-pad axis (a value to step) is its words between two arrows, each the
-- key's way, held while the mouse button is (a held move repeats as the key's does). Made at load (a
-- secure frame, and never a frame made with a parent once the window is built); set out of a fight.
local FOOT_MOST = 6
local CANT = 0.45 -- a foot button whose press cannot act now
local presses, steppers = {}, {}
for i = 1, FOOT_MOST do
	local b = CreateFrame("Button", "WCFootPress" .. i, UIParent, "SecureActionButtonTemplate")
	b:Hide()
	b:SetAttribute("type", "macro")
	b:SetAttribute("useOnKeyDown", false)
	b:RegisterForClicks("LeftButtonUp")
	-- A key's button that is itself a macro's (a tool page's press and its hold button) is not clicked by
	-- this one's macro: a macro's /click of a macro button ran nothing (measured 2026-12-06: the hold
	-- began, the mouse came up on this button, its click ran, and the hold button's release never did:
	-- "the button just hangs on release"). This button runs that macro itself: as its own click begins
	-- it runs the key's button's PreClick (what sets its macro for the row) and takes its text, and its
	-- PostClick after. Out of a fight (a macro's text is set only then), as the key's button's own is.
	b:HookScript("PreClick", function(self, _, down)
		local t = self.target and _G[self.target]
		if not t then return end
		if down then
			if self.hold then t:Click("LeftButton", true) end
			return
		end
		if not self.own or InCombatLockdown() then return end
		local pre = t:GetScript("PreClick")
		if pre then pre(t, "LeftButton", self.edge) end
		self:SetAttribute("macrotext", t:GetAttribute("macrotext") or "")
	end)
	b:HookScript("PostClick", function(self, _, down)
		local t = self.target and _G[self.target]
		if down or not (t and self.own) or InCombatLockdown() then return end
		local post = t:GetScript("PostClick")
		if post then post(t, "LeftButton", self.edge) end
	end)
	b.charge = WC.Style.Charge(b, nil, true)
	-- let go off the button no click comes: the hold is let go early (its row's light unwinds too)
	b:HookScript("OnMouseUp", function(self)
		local h = self.holding
		if not h or h.upAt or self:IsMouseOver() then return end
		h.upAt, h.done = GetTime(), false
		self.charge:Set(h)
	end)
	presses[i] = b
	local s = CreateFrame("Button", nil, UIParent)
	s:Hide()
	s.words = s:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	s:SetFontString(s.words)
	s.words:SetTextColor(unpack(WC.Style.NAME))
	s.ways = {}
	for k = 1, 2 do
		local a = CreateFrame("Button", nil, s)
		a:SetSize(18, 18)
		a.art = a:CreateTexture(nil, "ARTWORK")
		a.art:SetAllPoints()
		a.art:SetAtlas("uitools-icon-chevron-right")
		a.art:SetVertexColor(unpack(WC.Style.BRONZE))
		WC.Style.Hover(a)
		a:SetPoint(k == 1 and "LEFT" or "RIGHT")
		a:SetScript("OnMouseDown", function(self, button)
			if button ~= "LeftButton" or not self.target then return end
			self.down = self.target
			_G[self.target]:Click("LeftButton", true)
		end)
		a:SetScript("OnMouseUp", function(self)
			if not self.down then return end
			_G[self.down]:Click("LeftButton", false)
			self.down = nil
		end)
		a:SetScript("OnHide", a:GetScript("OnMouseUp"))
		s.ways[k] = a
	end
	steppers[i] = s
end
-- the one hold's record (LEGEND_HOLD's, at its press and its release) drawn on the foot button held
WC.Module("FootHold"):On("LEGEND_HOLD", function(_, hold)
	for _, b in ipairs(presses) do
		if b.hold and b:IsShown() then
			b.holding = hold
			b.charge:Set(hold)
		end
	end
end)
local function placed(f, window)
	if f:GetParent() ~= window then f:SetParent(window) end
	f:Show()
	return f
end
-- WC.Window.FootFor(window, parts) -> the foot's buttons for the legend's parts (Jobs.lua's, in its
-- order), the rest hidden. Out of a fight only.
function WC.Window.FootFor(window, parts)
	local out, np, ns = {}, 0, 0
	for _, part in ipairs(parts) do
		local target = not part.shown and part.button
		if part.cant and np < FOOT_MOST then
			np = np + 1
			local b = presses[np]
			if not b.footed then
				WC.Style.ButtonLook(b)
				b.footed = true
			end
			if b:GetAttribute("macrotext") ~= "" then b:SetAttribute("macrotext", "") end
			if b.hold then
				b:RegisterForClicks("LeftButtonUp")
				b.hold = false
			end
			b.target = nil
			b:EnableMouse(false)
			b:SetAlpha(CANT)
			b:SetLabel(part[2])
			out[#out + 1] = placed(b, window)
		elseif type(target) == "string" and _G[target] and np < FOOT_MOST then
			np = np + 1
			local b = presses[np]
			if not b.footed then
				WC.Style.ButtonLook(b)
				b.footed = true
			end
			local hold = part[3] and true or false
			local down = not _G[target]:IsProtected() or SecureActionButton_ShouldUseOnKeyDown(_G[target])
			-- a macro's button: its macro is this button's, taken as the click begins (PreClick, above)
			b.own, b.edge = _G[target]:IsProtected() and _G[target]:GetAttribute("type") == "macro", down and true or false
			if b.own then
				if b:GetAttribute("macrotext") ~= "" then b:SetAttribute("macrotext", "") end
			else
				local macro = ("/click %s LeftButton %s"):format(target, down and "true" or "")
				if b:GetAttribute("macrotext") ~= macro then b:SetAttribute("macrotext", macro) end
			end
			if b.hold ~= hold then
				if hold then b:RegisterForClicks("LeftButtonDown", "LeftButtonUp") else b:RegisterForClicks("LeftButtonUp") end
				b.hold = hold
			end
			b.target = target
			b:EnableMouse(true)
			b:SetAlpha(1)
			-- one width whatever it says: a held one says Release at full
			b:SetLabel(part[2], hold and (part.rest or WC.Style.RELEASE) or nil)
			out[#out + 1] = placed(b, window)
		elseif type(target) == "table" and ns < FOOT_MOST then
			ns = ns + 1
			local s = steppers[ns]
			-- the arrows point the axis's ways: left and right, or up and down
			local vertical = part[1] == "DIRPADVERTICAL"
			for k, a in ipairs(s.ways) do
				a.target = target[k]
				a.art:SetRotation(vertical and (k == 1 and math.pi / 2 or -math.pi / 2) or (k == 1 and math.pi or 0))
			end
			s:SetText(part[2])
			s:SetSize(s.words:GetStringWidth() + 2 * 24, 18)
			out[#out + 1] = placed(s, window)
		end
	end
	for i = np + 1, FOOT_MOST do
		presses[i]:Hide()
		presses[i].target = nil
	end
	for i = ns + 1, FOOT_MOST do steppers[i]:Hide() end
	return out
end
