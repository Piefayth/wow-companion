-- The Companion window's pad, held only while the window has the controller's
-- focus. Combat-capable tabs (Chat, Compendium, Errands, Counter, Chat panel,
-- and ConvMenu) stay navigable in combat via a fixed secure focus-driven binding
-- table on FrameGlow; non-combat tabs (Settings) and combat-blocked actions dim
-- and drop out of selection. Circle is always Back in combat; Minus tap closes
-- the window on controller, and WCWindowMouseClose closes it on mouse.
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
--   pad.prompts()                  the legend's { { key, words, hold }, ... } for the page's own
--                                  keys; `cant` on one whose press cannot act now (its words
--                                  why, dim)
--   pad.circle                     circle, while the page sets it (a mode of the page's
--                                  to leave); unset, circle is Blizzard's close
--   pad.cross                      cross, while the page sets it (a page that is one stop for
--                                  Blizzard's cursor and walks its own: the Compendium's);
--                                  unset, cross is Blizzard's press of the button under its cursor
-- L1 and R1 also pick a conversation with the talk button, so a tab changes on
-- their release, and only when no other button (minus too) was down in the hold.
-- With the keyboard and mouse (WC.Mouse()) no key is bound and no pad key is said:
-- the tabs, the views and the rows are clicked, each page's own verbs are its
-- buttons (a tool page's: ToolMouse.lua), the chat scrolled with the wheel, a right
-- click on the chat is triangle (WC.Window.Menu). Tab stays the game's.

local SCROLL_SPEED, SCROLL_TAP = 700, 24 -- pixels a second held, and at the press
local MOVE_WAIT, MOVE_EVERY = 0.3, 0.05 -- a held move: seconds to its first repeat, then between
local K = WC.Kept("Agent/WindowKeys")
K.keys = K.keys or CreateFrame("Frame")
K.glyphs = K.glyphs or {}
local keys, glyphs = K.keys, K.glyphs
local held, spoiled, bound, scrolling
local moving, moveWait -- the held move's { dx, dy }, seconds to its next step
local hadFocus -- the window had the controller's focus at the last frame
local DIM = 0.35 -- a key's glyph while the window does not have the pad
local function window() return WC.Companion.window() end
local function built() return WC.Companion.built and WC.Companion.built() or nil end
local function glyphAlpha()
	local active = bound ~= nil
	if not active and WC.InCombat() then
		local w = built()
		active = w ~= nil and WC.IsFocused(w)
	end
	return WC.Mouse() and 0 or active and 1 or DIM
end
local function clearHeld()
	held, spoiled, scrolling, moving, moveWait = nil, nil, nil, nil, nil
end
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
	prompts = function() return { { "DIRPADHORIZONTAL", "Conversation" } } end,
	scroll = function(pixels)
		local s = window().messages.scroll
		s:SetVerticalScroll(math.max(0, math.min(s:GetVerticalScrollRange(), s:GetVerticalScroll() + pixels)))
	end,
	cross = function()
		if WC.Panel and WC.Panel.IsOpen() then WC.Panel.Enter() end
	end,
} }

local function page(w)
	local tab = w.currentTab or 1
	if tab == 1 then
		if WC.Panel and WC.Panel.Entered() then return WC.Panel.Page() end
		return w.chatWell, chat.pad, w.convWell
	end
	local frame = w.pages and w.pages[tab]
	if frame then return frame, frame.pad, frame.host and frame.host.head end
end

function WC.Window.RefreshPage(w)
	local anchor, _, header = page(w)
	local previous = w.activeHeader or w.convWell
	-- Only clear held navigation when the active page or header actually changes, never on
	-- same-page redraws (holding Down through Panel rows redraws the header each step).
	if w.activePage ~= anchor or previous ~= header then clearHeld() end
	w.activePage = anchor
	if previous ~= header and previous then previous:Hide() end
	if header then header:Show() end
	w.activeHeader = header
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
	local _, pad = page(w)
	-- Every combat-capable tab (Chat, Chat panel, Compendium, Errands, Counter) shares w.combatStop
	-- so SmartNavigation never needs a wrapped cursor transfer across combat tab switches.
	local target = pad and pad.first and pad.first() or (w.TabCombat and w.TabCombat(w.currentTab or 1) and w.combatStop) or w.Tabs[w.currentTab]
	WC.AimCursor(w, target)
	WC.FocusArt.Sync()
end
-- w: the window, given by its own tab switch (asking window() there rebuilt the window while it was
-- being built, a loop the game ended by stopping the addon at every load, 2026-12-05)
function WC.Window.AimPage(w)
	w = w or window()
	if w and WC.IsFocused(w) then aim(w) end
end

local function shoulder(name, key, dir)
	local b = _G[name] or CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("OnClick", function(_, _, down)
		if down then
			local w = window()
			if not (w and w:IsShown() and WC.IsFocused(w) and not WC.Mouse()) then return end
			if WC.ConvMenu and WC.ConvMenu.Open() then return end
			held, spoiled = key, othersDown(key)
		elseif held == key then
			local tap = not spoiled and not othersDown(key)
			held = nil
			local w = window()
			if tap and w and w:IsShown() and WC.IsFocused(w) and not WC.Mouse() and not (WC.ConvMenu and WC.ConvMenu.Open()) then
				w.SelectTab(w.NextAvailableTab(w.currentTab or 1, dir))
			end
		end
	end)
end
shoulder("WCWindowTabPrev", "PADLSHOULDER", -1)
shoulder("WCWindowTabNext", "PADRSHOULDER", 1)

local function currentPad()
	local w = window()
	if w then
		local anchor, pad = page(w)
		return pad, anchor
	end
end

local function pagePress(name, fn)
	local b = _G[name] or CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown")
	b:SetScript("OnClick", function(_, _, down)
		local pad, anchor = currentPad()
		if pad and down then fn(pad, anchor) end
	end)
end
pagePress("WCWindowViewPrev", function(pad) if pad.step then pad.step(-1) end end)
pagePress("WCWindowViewNext", function(pad) if pad.step then pad.step(1) end end)
pagePress("WCWindowSquare", function(pad) if pad.square then pad.square() end end)
pagePress("WCWindowCircle", function(pad) if pad.circle then pad.circle() end end)
pagePress("WCWindowCross", function(pad) if pad.cross then pad.cross() end end)
-- the drawer at the page's top, one place whatever is chosen
pagePress("WCWindowTriangle", function(pad, anchor)
	local list = pad.menu and pad.menu()
	if list and #list > 0 then WC.ConvMenu.Show(list, anchor) end
end)
-- The menu of the page in view, as triangle opens it: the Chat tab's (ConvMenu.lua)
-- or the page's own. The mouse's way in: a right click on what it acts on (the
-- chat, a conversation, a list's row, Style.lua). Works in combat too.
function WC.Window.Menu()
	local w = window()
	if not w then return end
	local anchor, pad = page(w)
	if pad == chat.pad then return _G[WC.ConvMenu.BUTTON]:Click("LeftButton", true) end
	if pad and pad.menu then
		local list = pad.menu()
		if list and #list > 0 then WC.ConvMenu.Show(list, anchor) end
	end
end

local function scrollKey(name, dir)
	local b = _G[name] or CreateFrame("Button", name, UIParent)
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
	local b = _G[name] or CreateFrame("Button", name, UIParent)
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
-- are made from: key -> a button's name, or for a d-pad
-- axis { the earlier way's, the later way's } (left, right; up, down)
local function keyMap(pad)
	local map = {}
	if not pad then return map end
	local crossBtn = pad.crossButton and pad.crossButton()
	if crossBtn then
		map.PAD1 = crossBtn
	elseif pad.cross and (pad ~= chat.pad or (WC.Panel and WC.Panel.IsOpen())) then
		map.PAD1 = "WCWindowCross"
	end
	map.PAD2 = pad.circle and "WCWindowCircle" or nil
	map.PAD3 = pad.square and (not pad.squareLabel or pad.squareLabel()) and "WCWindowSquare" or nil
	map.PAD4 = pad.menu and "WCWindowTriangle" or nil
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
-- (FocusArt.lua). In combat, our fixed combat bindings own the d-pad while focused.
function WC.Window.PointerIdle()
	if WC.InCombat() then
		local w = built()
		return w ~= nil and WC.IsFocused(w)
	end
	return boundMap ~= nil and boundMap.DIRPADHORIZONTAL ~= nil and boundMap.DIRPADVERTICAL ~= nil
end

-- what bind set: key -> the action GetBindingAction(key, true) gives while it is ours
local held_keys = {}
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
	clearHeld()
	for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
	WC.FocusArt.Sync()
	if not map then return WC.Keys("window", nil) end
	-- L1 is the game's emulated Ctrl, so its press may arrive under either name
	local out = {
		PADLSHOULDER = "WCWindowTabPrev",
		["CTRL-PADLSHOULDER"] = "WCWindowTabPrev",
		PADRSHOULDER = "WCWindowTabNext",
	}
	for key, target in pairs(map) do
		if type(target) == "table" then
			out[AXES[key][1]] = target[1]
			out[AXES[key][2]] = target[2]
		else
			out[key] = target
		end
	end
	for key, button in pairs(out) do
		held_keys[key] = "CLICK " .. button .. ":LeftButton"
	end
	WC.Keys("window", out)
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
	local full = WC.Mouse() or WC.InCombat() or WC.IsFocused(w)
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
	local w = window()
	local menuOpen = WC.ConvMenu and WC.ConvMenu.Open()
	local focused = w and w:IsShown() and WC.IsFocused(w) and not WC.Mouse()
	-- If controller focus left the window while the drawer is open (in combat too), close the
	-- drawer and cancel any pending hold immediately so returning later cannot complete it.
	if menuOpen and not WC.Mouse() and not focused then
		WC.ConvMenu.Close()
		menuOpen = false
	end
	local _, pad
	if w then _, pad = page(w) end
	if not focused or menuOpen then
		clearHeld()
	else
		if held and othersDown(held) then spoiled = true end
		if scrolling and pad and pad.scroll then pad.scroll(scrolling * SCROLL_SPEED * dt) end
		if moving and pad and pad.move then
			moveWait = moveWait - dt
			if moveWait <= 0 then
				moveWait = MOVE_EVERY
				pad.move(moving[1], moving[2])
			end
		end
	end
	fade(dt)
	if WC.InCombat() then
		if focused ~= hadFocus then
			hadFocus = focused
			for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
			WC.FocusArt.Sync()
		elseif focused then
			WC.FocusArt.Sync()
		end
		return
	end
	-- the window come into the controller's focus: the cursor onto the page's first button
	-- (Blizzard's own pick is the last button or the top left, a tab: a page's own keys then
	-- answered while cross pressed the tab, 2026-12-02)
	if focused and not hadFocus and pad and pad.first then aim(w) end
	hadFocus = focused
	if not focused or menuOpen then return bind(nil) end
	bind(keyMap(pad))
	-- the pointer held as the page has it, every frame: Blizzard colours it again by itself (a
	-- spell cast changing), and it then stood lit at the page's left edge, pointing at nothing
	WC.FocusArt.Sync()
end))

-- Combat input dispatch: a single fixed binding table installed strictly by Blizzard's secure
-- focus lifecycle (FrameGlow show/hide + [combat] state driver), never by hover wraps and never
-- by insecure SetOverrideBindingClick. Each button checks live controller focus and routes to
-- ConvMenu (when open) or the active combat-capable page's non-protected pad handlers. Circle is
-- always Back in combat; Minus tap closes the window (WCTalkKey fightTap).
local function fightActive()
	local w = window()
	if not (w and w:IsShown() and WC.IsFocused(w) and not WC.Mouse()) then return nil end
	return w
end
local function fightDir(name, dx, dy)
	local b = _G[name] or CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("OnClick", function(_, _, down)
		if not down then
			if dy ~= 0 and scrolling == dy then scrolling = nil end
			if moving and moving[1] == dx and moving[2] == dy then moving = nil end
			return
		end
		local w = fightActive()
		if not w then return clearHeld() end
		if WC.ConvMenu and WC.ConvMenu.Open() then
			clearHeld()
			if dy ~= 0 then WC.ConvMenu.Step(dy)
			else WC.ConvMenu.Close() end
			return
		end
		local _, pad = page(w)
		if not pad then return end
		if pad.move then
			moving, moveWait = { dx, dy }, MOVE_WAIT
			pad.move(dx, dy)
		elseif dy ~= 0 and pad.scroll then
			scrolling = dy
			pad.scroll(dy * SCROLL_TAP)
		elseif dx ~= 0 and pad.step then
			pad.step(dx)
		end
	end)
end
fightDir("WCWindowFightUp", 0, -1)
fightDir("WCWindowFightDown", 0, 1)
fightDir("WCWindowFightLeft", -1, 0)
fightDir("WCWindowFightRight", 1, 0)

do
	local cross = _G.WCWindowFightCross or CreateFrame("Button", "WCWindowFightCross", UIParent)
	cross:RegisterForClicks("AnyDown", "AnyUp")
	cross:SetScript("OnClick", function(_, _, down)
		local w = fightActive()
		if not w then return end
		if WC.ConvMenu and WC.ConvMenu.Open() then
			WC.ConvMenu.PickCombat(down)
			return
		end
		if not down then return end
		local _, pad = page(w)
		if not pad then return end
		if pad.crossButton and pad.crossButton() then return end
		if pad.cross and (pad ~= chat.pad or (WC.Panel and WC.Panel.IsOpen())) then pad.cross() end
	end)
	local back = _G.WCWindowFightBack or CreateFrame("Button", "WCWindowFightBack", UIParent)
	back:RegisterForClicks("AnyDown")
	back:SetScript("OnClick", function()
		local w = fightActive()
		if not w then return end
		if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Close() end
		local _, pad = page(w)
		if pad and pad.circle then pad.circle() end
	end)
	local sq = _G.WCWindowFightSquare or CreateFrame("Button", "WCWindowFightSquare", UIParent)
	sq:RegisterForClicks("AnyDown")
	sq:SetScript("OnClick", function()
		local w = fightActive()
		if not w then return end
		if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Close() end
		local _, pad = page(w)
		if pad == chat.pad then
			if WC.Jobs and WC.Jobs.CancelNewest then WC.Jobs.CancelNewest() end
			return
		end
		if pad and pad.square and (not pad.squareLabel or pad.squareLabel()) then pad.square() end
	end)
	local tri = _G.WCWindowFightTriangle or CreateFrame("Button", "WCWindowFightTriangle", UIParent)
	tri:RegisterForClicks("AnyDown")
	tri:SetScript("OnClick", function()
		local w = fightActive()
		if not w then return end
		if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Close() end
		local anchor, pad = page(w)
		if pad == chat.pad then return _G[WC.ConvMenu.BUTTON]:Click("LeftButton", true) end
		if pad and pad.menu then
			local list = pad.menu()
			if list and #list > 0 then WC.ConvMenu.Show(list, anchor) end
		end
	end)
end

local FIGHT_KEYS = {
	{ "PADDUP", "WCWindowFightUp" }, { "PADDDOWN", "WCWindowFightDown" },
	{ "PADDLEFT", "WCWindowFightLeft" }, { "PADDRIGHT", "WCWindowFightRight" },
	{ "PADLSHOULDER", "WCWindowTabPrev" }, { "CTRL-PADLSHOULDER", "WCWindowTabPrev" },
	{ "PADRSHOULDER", "WCWindowTabNext" },
	{ "PAD1", "WCWindowFightCross" }, { "PAD2", "WCWindowFightBack" },
	{ "PAD3", "WCWindowFightSquare" }, { "PAD4", "WCWindowFightTriangle" },
}
local FIGHT_BIND = ""
for _, k in ipairs(FIGHT_KEYS) do
	FIGHT_BIND = FIGHT_BIND .. ("owner:SetBindingClick(true, %q, %q) "):format(k[1], k[2])
end
function WC.Window.FightReady(w)
	if w.CloseButton then WC.MarkIgnored(w.CloseButton) end
	-- Cancel held direction repeat and any open controller drawer synchronously on the focus-loss
	-- event itself (FrameGlow OnHide, window OnHide, or Gamepad.RefreshFrameFocus), never a frame later.
	local function onFocusLost()
		clearHeld()
		if WC.ConvMenu and WC.ConvMenu.Open() and not WC.Mouse() then
			WC.ConvMenu.Close()
		end
	end
	w:HookScript("OnHide", onFocusLost)
	if w.FrameGlow then w.FrameGlow:HookScript("OnHide", onFocusLost) end
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("Gamepad.RefreshFrameFocus", function()
			if not (w:IsShown() and WC.IsFocused(w) and not WC.Mouse()) then onFocusLost() end
		end, w)
	end
	WC.AfterCombat(function()
		local glow = w.FrameGlow or w
		local ordinary = WC.KeyOwner and WC.KeyOwner()
		local made, binder = pcall(CreateFrame, "Frame", "WCWindowFightBinder", glow,
			"SecureHandlerShowHideTemplate, SecureHandlerStateTemplate")
		if made and binder then
			SecureHandlerSetFrameRef(binder, "owner", w)
			if ordinary then SecureHandlerSetFrameRef(binder, "ordinary", ordinary) end
			binder:SetAttribute("_onshow", [[
				local owner = self:GetFrameRef("owner")
				local ordinary = self:GetFrameRef("ordinary")
				if not owner then return end
				if PlayerInCombat() then
					if ordinary then ordinary:ClearBindings() end
					owner:ClearBindings()
					]] .. FIGHT_BIND .. [[
				end
			]])
			binder:SetAttribute("_onhide", [[
				local owner = self:GetFrameRef("owner")
				local ordinary = self:GetFrameRef("ordinary")
				if owner then owner:ClearBindings() end
				if ordinary then ordinary:ClearBindings() end
			]])
			-- Clear the ordinary owner only on combat entry (never on "free", where an open
			-- drawer or page may already have restored its out-of-combat bindings at regen).
			binder:SetAttribute("_onstate-fight", [[
				local owner = self:GetFrameRef("owner")
				local ordinary = self:GetFrameRef("ordinary")
				if not owner then return end
				owner:ClearBindings()
				if newstate == "combat" then
					if ordinary then ordinary:ClearBindings() end
					if self:IsVisible() then
						]] .. FIGHT_BIND .. [[
					end
				end
			]])
			RegisterStateDriver(binder, "fight", "[combat] combat; free")
			w.fightBinder = binder
		end
		if ordinary then SecureHandlerSetFrameRef(w, "ordinary", ordinary) end
		SecureHandlerWrapScript(w, "OnHide", w, [[
			local ordinary = self:GetFrameRef("ordinary")
			if ordinary then ordinary:ClearBindings() end
			self:ClearBindings()
		]])
		if WCTalkKey then SecureHandlerSetFrameRef(WCTalkKey, "fightTap", w) end
	end)
end

local winKeysMod = WC.Module("WindowKeys")
winKeysMod:On("INPUT_MODE", function()
	clearHeld()
	if WC.Mouse() and not InCombatLockdown() then
		local w = built()
		if w then ClearOverrideBindings(w) end
	end
	for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
end)
winKeysMod:On("COMBAT_CHANGED", function(inCombat)
	clearHeld()
	local w = built()
	if not inCombat then
		if not w then return end
		w.inCombat = false
		if not InCombatLockdown() then ClearOverrideBindings(w) end
		w.UpdateTabCombat()
		for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
		WC.FocusArt.Sync()
		return
	end
	bound, boundMap, held_keys = nil, nil, {}
	WC.Keys("window", nil)
	if not w then return end
	w.inCombat = true
	if not w.TabAvailable(w.currentTab or 1) then
		w.SelectTab(w.NextAvailableTab(w.currentTab or 1, 1))
	else
		w.UpdateTabCombat()
	end
	for _, g in ipairs(glyphs) do g:SetAlpha(glyphAlpha()) end
	WC.FocusArt.Sync()
end)

-- the legend's prompts ({ key, words, hold }, Style.Legend) for what these keys do on the page in
-- view; none with the mouse, whose pages are clicked (no pad key is turned into a button)
function WC.Window.KeyPrompts(w)
	local out = {}
	if WC.Mouse() then return out end
	local _, pad = page(w)
	-- the chat's scroll is the mouse wheel's
	if pad and pad.scroll then out[#out + 1] = { "DIRPADVERTICAL", "Scroll" } end
	local label = pad and pad.squareLabel and pad.squareLabel()
	if label then out[#out + 1] = { "PAD3", label } end
	local menu = pad and pad.menu and pad.menu()
	if menu and #menu > 0 then out[#out + 1] = { "PAD4", "More" } end
	for _, p in ipairs(pad and pad.prompts and pad.prompts() or {}) do out[#out + 1] = p end
	return out
end

-- a page's right click (a list's row, Style.List's onMenu): triangle, as the window opens it
WC.Module("WindowMenu"):On("PAGE_MENU", function() WC.Window.Menu() end)
