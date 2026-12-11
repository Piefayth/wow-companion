-- Single-owner controller input for the Companion window (WowCompanionLog).
--
-- WowCompanionLog (w) is the sole override-binding owner for the entire window in
-- BOTH free play and combat, binding the same fixed 11-key table whenever w holds
-- controller focus (WCWindowState on w.FrameGlow + secure w OnHide). Zero binding
-- transitions happen at combat entry or exit, and every tab (Chat, Panel, Compendium,
-- Errands, Counter, Settings) shares the one permanent stop WCWindowStop.
--
-- A page's page.pad declares:
--   pad.step(dir)                  d-pad left/right
--   pad.scroll(pixels)             d-pad up/down, held
--   pad.move(dx, dy)               all four d-pad directions, repeating while held
--   pad.crossDown()                "plain" (handled on down) | "armed" (arm release) | nil
--   pad.crossUp()                  { macro = text } | { press = fn, label = s } | nil
--   pad.cancelHold()               synchronous hold/arm cancellation on focus/combat loss
--   pad.circle()                   back / pop one level (root: close out of combat, no-op in combat)
--   pad.square(), pad.squareLabel()
--   pad.menu()                     triangle drawer entries (or true for Chat's ConvMenu.More)
--   pad.prompts()                  legend entries { { key, words, hold }, ... }
--   pad.first()                    target stop (defaults to w.windowStop)
--   pad.isSettings                 true on Settings so bronze SmartNav pointer stays visible

local SCROLL_SPEED, SCROLL_TAP = 700, 24 -- pixels/s held, and on tap
local MOVE_WAIT, MOVE_EVERY = 0.3, 0.05  -- held move initial delay, then repeat interval
local DIM = 0.35                         -- shoulder glyph alpha while unfocused
local FADED, FADE_SPEED = 0.55, 4

local K = WC.Kept("Agent/WindowKeys")
K.keys = K.keys or CreateFrame("Frame")
K.glyphs = K.glyphs or {}
local keys, glyphs = K.keys, K.glyphs

local KEYS = {
	{ "PADDUP", "WCWinUp" },
	{ "PADDDOWN", "WCWinDown" },
	{ "PADDLEFT", "WCWinLeft" },
	{ "PADDRIGHT", "WCWinRight" },
	{ "PADLSHOULDER", "WCWinTabPrev" },
	{ "CTRL-PADLSHOULDER", "WCWinTabPrev" },
	{ "PADRSHOULDER", "WCWinTabNext" },
	{ "PAD1", "WCWinCross" },
	{ "PAD2", "WCWinBack" },
	{ "PAD3", "WCWinSquare" },
	{ "PAD4", "WCWinTriangle" },
}
local BIND_SNIPPET = ""
for _, k in ipairs(KEYS) do
	BIND_SNIPPET = BIND_SNIPPET .. ("owner:SetBindingClick(true, %q, %q)\n"):format(k[1], k[2])
end

local function window() return WC.Companion.window() end
local function built() return WC.Companion.built and WC.Companion.built() or nil end
local function captureActive()
	return K.capturePaused == true or (_G.WCBindCapture ~= nil and _G.WCBindCapture:IsShown())
end
local function activeFocus(w)
	return w ~= nil and w:IsShown() and WC.IsFocused(w) and not WC.Mouse() and not captureActive()
end
local function glyphAlpha()
	if WC.Mouse() then return 0 end
	local w = built()
	return activeFocus(w) and 1 or DIM
end
local function paintGlyphs()
	local a = glyphAlpha()
	for _, g in ipairs(glyphs) do g:SetAlpha(a) end
end

local function applyBindings(w)
	if not w or InCombatLockdown() then return end
	ClearOverrideBindings(w)
	for _, k in ipairs(KEYS) do
		SetOverrideBindingClick(w, true, k[1], k[2])
	end
end
local function clearBindings(w)
	if w and not InCombatLockdown() then ClearOverrideBindings(w) end
end
local function bindingsOurs()
	for _, k in ipairs(KEYS) do
		if GetBindingAction(k[1], true) ~= ("CLICK " .. k[2] .. ":LeftButton") then return false end
	end
	return true
end
local function anyBindingOurs()
	for _, k in ipairs(KEYS) do
		if GetBindingAction(k[1], true) == ("CLICK " .. k[2] .. ":LeftButton") then return true end
	end
	return false
end

-- the conversation dir (1 or -1) on from the one in view, round the ends: the
-- d-pad's, and Tab's in the request box (Window.lua)
function WC.Window.StepConversation(dir)
	local list, view = WC.Conversations.list, WowCompanion_ViewSlot()
	for i, slot in ipairs(list) do
		if slot == view then return WowCompanion_SetConversation(list[(i - 1 + dir) % #list + 1]) end
	end
end

-- What cross does on Chat and the words the legend says for it: one decision, read by both. With a panel
-- open beside the conversation, cross goes into it, named by its title as a door is by where it goes.
local function chatCross()
	if WC.Panel and WC.Panel.IsOpen() then return { words = WC.Panel.Title(), act = WC.Panel.Enter } end
end

local chat = { pad = {
	step = WC.Window.StepConversation,
	scroll = function(pixels)
		local w = built()
		if not (w and w.messages) then return end
		local s = w.messages.scroll
		s:SetVerticalScroll(math.max(0, math.min(s:GetVerticalScrollRange(), s:GetVerticalScroll() + pixels)))
	end,
	crossDown = function()
		local c = chatCross()
		if not c then return nil end
		c.act()
		return "plain"
	end,
	square = function()
		if WC.Jobs and WC.Jobs.CancelNewest then WC.Jobs.CancelNewest() end
	end,
	squareLabel = function()
		return WC.Jobs and WC.Jobs.CancelLabel and WC.Jobs.CancelLabel() or nil
	end,
	menu = true,
	prompts = function()
		local out = { { "DIRPADHORIZONTAL", "Conversation" } }
		local c = chatCross()
		if c then out[#out + 1] = { "PAD1", c.words } end
		return out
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

local function clearHeld()
	K.held, K.spoiled, K.scrolling, K.moving, K.moveWait = nil, nil, nil, nil, nil
	K.armed, K.pendingPress = nil, nil
	local w = built()
	if w then
		local _, pad = page(w)
		if pad and pad.cancelHold then pad.cancelHold() end
	end
	if WC.ConvMenu and WC.ConvMenu.CancelHold then WC.ConvMenu.CancelHold() end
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
	local target = pad and pad.first and pad.first() or w.windowStop
	if target then WC.AimCursor(w, target) end
	WC.FocusArt.Sync()
end
-- w: the window, given by its own tab switch (asking window() there rebuilt the window while it was
-- being built, a loop the game ended by stopping the addon at every load, 2026-12-05)
function WC.Window.AimPage(w)
	w = w or built()
	if w and WC.IsFocused(w) then aim(w) end
end

-- The press the next /run WCWinPress() runs inside WC.Press: set by WCWinCross's up edge (below), or by
-- the panel's mouse surface as its click begins (Panel.lua); nil fn clears it.
function WC.Window.Pend(label, fn)
	K.pendingPress = fn and { label = label, fn = fn } or nil
end
-- Single-use WC.Press trampoline invoked by the /run WCWinPress() macro (WCWinCross's, a panel surface's).
-- Calls WC.Press as a statement (never `return WC.Press(...)`, which Engine.lua rejects as a tail call).
function WCWinPress()
	local p = K.pendingPress
	K.pendingPress = nil
	if not p or WC.InCombat() or InCombatLockdown() then return end
	WC.Press(p.label, p.fn)
end

local function plainBtn(name, clicks, fn)
	local b = _G[name] or CreateFrame("Button", name, UIParent)
	if clicks == "both" then
		b:RegisterForClicks("AnyDown", "AnyUp")
	else
		b:RegisterForClicks("AnyDown")
	end
	b:SetScript("OnClick", fn)
	return b
end

local function shoulder(name, key, dir)
	plainBtn(name, "both", function(_, _, down)
		local w = built()
		if down then
			if not activeFocus(w) then return end
			if WC.ConvMenu and WC.ConvMenu.Open() then return end
			K.held, K.spoiled = key, othersDown(key)
		elseif K.held == key then
			local tap = not K.spoiled and not othersDown(key)
			K.held = nil
			if tap and activeFocus(w) and not (WC.ConvMenu and WC.ConvMenu.Open()) then
				w.SelectTab(w.NextAvailableTab(w.currentTab or 1, dir))
			end
		end
	end)
end
shoulder("WCWinTabPrev", "PADLSHOULDER", -1)
shoulder("WCWinTabNext", "PADRSHOULDER", 1)

local function dirBtn(name, dx, dy)
	plainBtn(name, "both", function(_, _, down)
		local w = built()
		if not activeFocus(w) then
			if not down then clearHeld() end
			return
		end
		if WC.ConvMenu and WC.ConvMenu.Open() then
			if down then
				if dy ~= 0 then WC.ConvMenu.Step(dy)
				elseif dx ~= 0 then WC.ConvMenu.Close() end
			end
			return
		end
		local _, pad = page(w)
		if not pad then return end
		if pad.move then
			if not down then
				if K.moving and K.moving[1] == dx and K.moving[2] == dy then K.moving = nil end
				return
			end
			K.moving, K.moveWait = { dx, dy }, MOVE_WAIT
			pad.move(dx, dy)
			return
		end
		if dy ~= 0 and pad.scroll then
			if down then
				K.scrolling = dy
				pad.scroll(dy * SCROLL_TAP)
			elseif K.scrolling == dy then
				K.scrolling = nil
			end
			return
		end
		if down and dx ~= 0 and pad.step then pad.step(dx) end
	end)
end
dirBtn("WCWinUp", 0, -1)
dirBtn("WCWinDown", 0, 1)
dirBtn("WCWinLeft", -1, 0)
dirBtn("WCWinRight", 1, 0)

plainBtn("WCWinBack", "down", function(_, _, down)
	if not down then return end
	local w = built()
	if not activeFocus(w) then return end
	if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Close() end
	local _, pad = page(w)
	if pad and pad.circle then return pad.circle() end
	-- Standing term: Circle is always Back in combat; Minus tap closes the window.
	if not WC.InCombat() and not InCombatLockdown() then WC.HidePanel(w) end
end)

plainBtn("WCWinSquare", "down", function(_, _, down)
	if not down then return end
	local w = built()
	if not activeFocus(w) then return end
	if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Close() end
	local _, pad = page(w)
	if pad and pad.square then pad.square() end
end)

plainBtn("WCWinTriangle", "down", function(_, _, down)
	if not down then return end
	local w = built()
	if not activeFocus(w) then return end
	if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Close() end
	local anchor, pad = page(w)
	if pad == chat.pad then return WC.ConvMenu.More() end
	if pad and type(pad.menu) == "function" then
		local list = pad.menu()
		if list and #list > 0 then WC.ConvMenu.Show(list, anchor) end
	end
end)

-- Single Cross button for the entire Companion window (replaces per-page secure Cross buttons).
-- No [combat] state driver: macrotext is written only in PreClick(down == false) when unlocked
-- and cleared synchronously in PostClick of the same click.
WC.AfterCombat(function()
	local b = _G.WCWinCross or CreateFrame("Button", "WCWinCross", UIParent, "SecureActionButtonTemplate")
	b:Hide()
	b:SetAttribute("type", "macro")
	b:SetAttribute("useOnKeyDown", false)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("PreClick", function(self, _, down)
		if not InCombatLockdown() then self:SetAttribute("macrotext", nil) end
		K.pendingPress = nil
		local w = built()
		if not activeFocus(w) then
			clearHeld()
			return
		end
		local owner, crossDown, crossUp
		if WC.ConvMenu and WC.ConvMenu.Open() then
			owner, crossDown, crossUp = "menu", WC.ConvMenu.CrossDown, WC.ConvMenu.CrossUp
		else
			local _, pad = page(w)
			owner, crossDown, crossUp = pad, pad and pad.crossDown, pad and pad.crossUp
		end
		if down then
			K.armed = nil
			if crossDown and crossDown() == "armed" then
				K.armed = owner
			end
			return
		end
		local was = K.armed
		K.armed = nil
		if was ~= owner or not crossUp then return end
		local res = crossUp()
		if type(res) ~= "table" or WC.InCombat() or InCombatLockdown() then return end
		if res.macro then
			self:SetAttribute("macrotext", res.macro)
		elseif res.press then
			K.pendingPress = { fn = res.press, label = res.label or "a press" }
			self:SetAttribute("macrotext", "/run WCWinPress()")
		end
	end)
	b:SetScript("PostClick", function(self)
		K.pendingPress = nil
		if not InCombatLockdown() then self:SetAttribute("macrotext", nil) end
	end)
	K.crossBtn = b
end)

-- The menu of the page in view, as triangle opens it: Chat's (ConvMenu.More) or the page's own.
-- Used by mouse right-click too.
function WC.Window.Menu()
	local w = window()
	if not w then return end
	local anchor, pad = page(w)
	if pad == chat.pad then return WC.ConvMenu.More() end
	if pad and type(pad.menu) == "function" then
		local list = pad.menu()
		if list and #list > 0 then WC.ConvMenu.Show(list, anchor) end
	end
end

-- A key's glyph on the end tabs (L1 and R1): lit while the window holds controller focus.
function WC.Window.KeyGlyph(parent, key)
	local g = parent:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	g:SetText(WowCompanion_Glyph(key))
	g:SetAlpha(glyphAlpha())
	glyphs[#glyphs + 1] = g
	return g
end

-- Hide the SmartNavigation bronze pointer on custom-cursor pages (Chat, Panel, Compendium,
-- Errands, Counter, ConvMenu), but keep it visible on Settings so fact rows stay indicated.
function WC.Window.PointerIdle()
	local w = built()
	if not (w and w:IsShown() and WC.IsFocused(w) and not WC.Mouse()) then return false end
	if WC.ConvMenu and WC.ConvMenu.Open() then return true end
	local _, pad = page(w)
	if pad and pad.isSettings then return false end
	return true
end

local function owns(w, f)
	while f do
		if f == w then return true end
		f = f:GetParent()
	end
end
local function lit(w)
	return WC.Mouse() or WC.IsFocused(w) or (WC.ConvMenu and WC.ConvMenu.Open()) or owns(w, GetCurrentKeyBoardFocus())
end

local function onFocusLost()
	clearHeld()
	if WC.ConvMenu and WC.ConvMenu.Open() and not WC.Mouse() then
		WC.ConvMenu.Close()
	end
	paintGlyphs()
	WC.FocusArt.Sync()
end

keys:SetScript("OnUpdate", function(_, elapsed)
	local w = built()
	if not w then return end
	local focused = activeFocus(w)
	if not InCombatLockdown() then
		if focused then
			if not bindingsOurs() then applyBindings(w) end
		elseif anyBindingOurs() then
			clearBindings(w)
		end
	end
	if focused ~= K.hadFocus then
		K.hadFocus = focused
		if focused then
			aim(w)
		else
			onFocusLost()
		end
		paintGlyphs()
	end
	if focused and not (WC.ConvMenu and WC.ConvMenu.Open()) then
		local _, pad = page(w)
		if K.scrolling and pad and pad.scroll then
			pad.scroll(K.scrolling * SCROLL_SPEED * elapsed)
		end
		if K.moving and pad and pad.move then
			K.moveWait = K.moveWait - elapsed
			if K.moveWait <= 0 then
				K.moveWait = MOVE_EVERY
				pad.move(K.moving[1], K.moving[2])
			end
		end
	elseif K.scrolling or K.moving then
		K.scrolling, K.moving, K.moveWait = nil, nil, nil
	end
	if w:IsShown() then
		local goal = lit(w) and 1 or FADED
		K.fade = K.fade or goal
		if K.fade ~= goal then
			local step = FADE_SPEED * elapsed
			K.fade = K.fade < goal and math.min(goal, K.fade + step) or math.max(goal, K.fade - step)
		end
		if w:GetAlpha() ~= K.fade then w:SetAlpha(K.fade) end
	else
		K.fade = nil
	end
end)

-- Single secure focus-binding state machine (Option A, measured clean in Check 0):
-- WCWindowState (child of w.FrameGlow) binds all 11 keys on _onshow and clears on _onhide,
-- and w's secure OnHide wrap clears all 11 keys on window hide (and Alt-Z UIParent:Hide).
function WC.Window.FightReady(w)
	WC.KeptHook(K, "winHide", w, "OnHide", onFocusLost)
	if w.FrameGlow then WC.KeptHook(K, "glowHide", w.FrameGlow, "OnHide", onFocusLost) end
	if EventRegistry and EventRegistry.RegisterCallback then
		if K.refreshOwner and EventRegistry.UnregisterCallback then
			EventRegistry:UnregisterCallback("Gamepad.RefreshFrameFocus", K.refreshOwner)
		end
		K.refreshOwner = K
		EventRegistry:RegisterCallback("Gamepad.RefreshFrameFocus", function()
			if not activeFocus(w) then onFocusLost() end
		end, K.refreshOwner)
	end
	WC.AfterCombat(function()
		local glow = w.FrameGlow or w
		local state = _G.WCWindowState
		if not state then
			local made, created = pcall(CreateFrame, "Frame", "WCWindowState", glow, "SecureHandlerShowHideTemplate")
			if made then state = created end
		end
		if state then
			SecureHandlerSetFrameRef(state, "owner", w)
			state:SetAttribute("mouse", WC.Mouse() and true or nil)
			state:SetAttribute("paused", captureActive() and true or nil)
			state:SetAttribute("_onshow", [[
				if self:GetAttribute("mouse") or self:GetAttribute("paused") then return end
				local owner = self:GetFrameRef("owner")
				if owner then
					owner:ClearBindings()
					]] .. BIND_SNIPPET .. [[
				end
			]])
			state:SetAttribute("_onhide", [[
				local owner = self:GetFrameRef("owner")
				if owner then owner:ClearBindings() end
			]])
			w.windowState = state
		end
		if not w.wcSecureOnHide then
			w.wcSecureOnHide = true
			SecureHandlerWrapScript(w, "OnHide", w, [[ self:ClearBindings() ]])
		end
		if WCTalkKey then SecureHandlerSetFrameRef(WCTalkKey, "fightTap", w) end
	end)
end

local winKeysMod = WC.Module("WindowKeys")
winKeysMod:On("INPUT_MODE", function()
	clearHeld()
	if WC.ConvMenu and WC.ConvMenu.Open() then WC.ConvMenu.Close() end
	local w = built()
	if w and not InCombatLockdown() then
		if w.windowState then w.windowState:SetAttribute("mouse", WC.Mouse() and true or nil) end
		if WC.Mouse() then
			-- Never call w:EndFocus() from insecure Lua (taints w.isFocused and breaks /wc mousepreview).
			-- In real Mkb mode Blizzard's ResetVars() leaves FrameGlow shown while unfocused; hide the
			-- stale glow directly (writes no Lua field on w) so a later StartFocus() fires _onshow.
			clearBindings(w)
			if not WC.mousePreview and w.FrameGlow then w.FrameGlow:Hide() end
		elseif activeFocus(w) then
			applyBindings(w)
		end
	end
	paintGlyphs()
	WC.FocusArt.Sync()
end)
winKeysMod:On("BIND_CAPTURE", function(active)
	K.capturePaused = active and true or nil
	clearHeld()
	local w = built()
	if w and not InCombatLockdown() then
		if w.windowState then w.windowState:SetAttribute("paused", captureActive() and true or nil) end
		if captureActive() then clearBindings(w)
		elseif activeFocus(w) then applyBindings(w) end
	end
	paintGlyphs()
end)
winKeysMod:On("COMBAT_CHANGED", function(inCombat)
	clearHeld()
	local w = built()
	if not w then return end
	w.inCombat = inCombat
	if inCombat and not w.TabAvailable(w.currentTab or 1) then
		w.SelectTab(w.NextAvailableTab(w.currentTab or 1, 1))
	else
		w.UpdateTabCombat()
	end
	paintGlyphs()
	WC.FocusArt.Sync()
end)

-- The legend's prompts ({ key, words, hold }, Style.Legend) for the active page; empty in mouse mode.
function WC.Window.KeyPrompts(w)
	local out = {}
	if WC.Mouse() or not w then return out end
	local _, pad = page(w)
	if not pad then return out end
	if pad.scroll then out[#out + 1] = { "DIRPADVERTICAL", "Scroll" } end
	local label = pad.squareLabel and pad.squareLabel()
	if label then out[#out + 1] = { "PAD3", label } end
	if pad.menu == true then
		out[#out + 1] = { "PAD4", "More" }
	elseif type(pad.menu) == "function" then
		local menu = pad.menu()
		if menu and #menu > 0 then out[#out + 1] = { "PAD4", "More" } end
	end
	for _, p in ipairs(pad.prompts and pad.prompts() or {}) do out[#out + 1] = p end
	return out
end

-- A page's right-click (Style.List's onMenu): triangle, as the window opens it.
WC.Module("WindowMenu"):On("PAGE_MENU", function() WC.Window.Menu() end)

-- Re-bind focus-loss hooks, EventRegistry callback, and WCWindowState on live dev-load re-runs.
local existing = built()
if existing then WC.Window.FightReady(existing) end
