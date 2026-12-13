-- Single-owner controller input for the Companion window (WowCompanionLog) and its
-- real-focus Agent side panel (WowCompanionPanel).
--
-- WowCompanionLog (w) and WowCompanionPanel (p) are two sibling Blizzard-focusable
-- frames (UIParent children) sharing one 11-key table and one WCWinCross button.
-- Each binds KEYS securely via a SecureHandlerShowHideTemplate child of its own
-- FrameGlow (WCWindowState on w.FrameGlow, WCPanelState on p.FrameGlow) and clears
-- on secure OnHide. Blizzard's FrameControlsManager owns L2/R2 focus paging and
-- guarantees at most one FrameGlow is shown at a time. Zero binding transitions
-- happen at combat entry or exit, and every page shares one permanent focus stop
-- per root (WCWindowStop on w, WCPanelStop on p).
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
--   pad.first()                    target stop (defaults to root's permanent stop)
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
local function panelFrame() return WC.Panel and WC.Panel.Frame and WC.Panel.Frame() or _G.WowCompanionPanel end
local function captureActive()
	return K.capturePaused == true or (_G.WCBindCapture ~= nil and _G.WCBindCapture:IsShown())
end
local function focusedRoot(w)
	if WC.Mouse() or captureActive() then return nil, nil end
	local p = panelFrame()
	if p and p:IsShown() and WC.IsFocused(p) then return p, "panel" end
	if w and w:IsShown() and WC.IsFocused(w) then return w, "log" end
	return nil, nil
end
local function activeFocus(w)
	return focusedRoot(w) ~= nil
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

local function applyBindings(owner)
	if not owner or InCombatLockdown() then return end
	ClearOverrideBindings(owner)
	for _, k in ipairs(KEYS) do
		SetOverrideBindingClick(owner, true, k[1], k[2])
	end
end
local function clearBindings(owner)
	if owner and not InCombatLockdown() then ClearOverrideBindings(owner) end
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

local chat = { pad = {
	step = WC.Window.StepConversation,
	scroll = function(pixels)
		local w = built()
		if not (w and w.messages) then return end
		local s = w.messages.scroll
		s:SetVerticalScroll(math.max(0, math.min(s:GetVerticalScrollRange(), s:GetVerticalScroll() + pixels)))
	end,
	menu = true,
	prompts = function()
		local prompts = { { "DIRPADHORIZONTAL", "Conversation" } }
		if WC.Jobs and WC.Jobs.CancelPrompt then prompts[2] = WC.Jobs.CancelPrompt() end
		return prompts
	end,
} }

local function tabPage(w)
	local tab = w.currentTab or 1
	if tab == 1 then
		return w.chatWell, chat.pad, w.convWell
	end
	local frame = w.pages and w.pages[tab]
	if frame then return frame, frame.pad, frame.host and frame.host.head end
end

local function page(w)
	local _, which = focusedRoot(w)
	if which == "panel" and WC.Panel and WC.Panel.IsOpen() then
		return WC.Panel.Page()
	end
	return tabPage(w)
end

local function clearHeld(keepShoulder)
	if WC.Jobs and WC.Jobs.ResetCancel then WC.Jobs.ResetCancel() end
	if not keepShoulder then K.held, K.spoiled = nil, nil end
	K.scrolling, K.moving, K.moveWait = nil, nil, nil
	K.armed, K.pendingPress = nil, nil
	local w = built()
	if w then
		local _, tpad = tabPage(w)
		if tpad and tpad.cancelHold then tpad.cancelHold() end
	end
	if WC.Panel and WC.Panel.CancelHold then WC.Panel.CancelHold() end
	if WC.ConvMenu and WC.ConvMenu.CancelHold then WC.ConvMenu.CancelHold() end
end

function WC.Window.RefreshPage(w)
	local anchor, _, header = tabPage(w)
	local previous = w.activeHeader or w.convWell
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

local function aim(w, root, which)
	if which == "panel" and root then
		local target = root.panelStop
		if target then WC.AimCursor(root, target) end
		WC.FocusArt.Sync()
		return
	end
	local _, pad = tabPage(w)
	local target = pad and pad.first and pad.first() or w.windowStop
	if target then WC.AimCursor(w, target) end
	WC.FocusArt.Sync()
end
-- w: the window, given by its own tab switch (asking window() there rebuilt the window while it was
-- being built, a loop the game ended by stopping the addon at every load, 2026-12-05)
function WC.Window.AimPage(w)
	w = w or built()
	if not w then return end
	local root, which = focusedRoot(w)
	if root then aim(w, root, which) end
end

-- Single-use WC.Press trampoline invoked by WCWinCross's /run WCWinPress() macro.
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

local TAB_COMBAT_SNIPPET = [[
	if not PlayerInCombat() then return end
	local win = self:GetFrameRef("window")
	if win and win:GetAttribute("menuOpen") then return end
	local other = self:GetFrameRef("other")
	local talk = self:GetFrameRef("talk")
	if down then
		self:SetAttribute("down", true)
		local spoiled = (other and other:GetAttribute("down")) or (talk and talk:GetAttribute("held"))
		self:SetAttribute("spoiled", spoiled and true or false)
		if spoiled and other then other:SetAttribute("spoiled", true) end
		return
	end
	if not self:GetAttribute("down") then return end
	self:SetAttribute("down", false)
	if self:GetAttribute("spoiled") or (talk and talk:GetAttribute("held")) then
		self:SetAttribute("spoiled", false)
		return
	end
	local n = win and (win:GetAttribute("combatTabs") or 1) or 1
	if n < 2 then return end
	local idx = win:GetAttribute("combatIdx") or 1
	local dir = self:GetAttribute("dir") or 1
	idx = ((idx - 1 + dir) % n) + 1
	win:SetAttribute("combatIdx", idx)
	local onChat = idx == 1
	win:SetAttribute("onChat", onChat)
	local panel = self:GetFrameRef("panel")
	if not panel then return end
	if not onChat then
		if panel:IsShown() then panel:Hide() end
	elseif win:GetAttribute("panelWant") and not panel:IsShown() then
		win:SetAttribute("refocusing", true)
		panel:Show()
		win:Hide()
		win:Show()
		win:SetAttribute("refocusing", false)
	end
]]

local CONV_COMBAT_SNIPPET = [[
	if not PlayerInCombat() or not down then return end
	local win = self:GetFrameRef("window")
	local winState = self:GetFrameRef("winState")
	if not (win and win:IsShown() and winState and winState:IsVisible()) then return end
	if win:GetAttribute("menuOpen") then
		win:SetAttribute("menuOpen", false)
		return
	end
	if not win:GetAttribute("onChat") then return end
	local n = win:GetAttribute("convCount") or 0
	if n < 2 then return end
	local idx = win:GetAttribute("convIdx") or 1
	local dir = self:GetAttribute("dir") or 1
	idx = ((idx - 1 + dir) % n) + 1
	win:SetAttribute("convIdx", idx)
	local want = win:GetAttribute("convPanel" .. idx) and true or false
	win:SetAttribute("panelWant", want)
	local panel = self:GetFrameRef("panel")
	if not panel then return end
	if want then
		if not panel:IsShown() then
			win:SetAttribute("refocusing", true)
			panel:Show()
			win:Hide()
			win:Show()
			win:SetAttribute("refocusing", false)
		end
	elseif panel:IsShown() then
		panel:Hide()
	end
]]

local MENU_CLOSE_SNIPPET = [[
	if not PlayerInCombat() or not down then return end
	local win = self:GetFrameRef("window")
	if win and win:GetAttribute("menuOpen") then
		win:SetAttribute("menuOpen", false)
	end
]]

local TRI_COMBAT_SNIPPET = [[
	if not PlayerInCombat() or not down then return end
	local win = self:GetFrameRef("window")
	local winState = self:GetFrameRef("winState")
	if not (win and win:IsShown()) then return end
	if win:GetAttribute("menuOpen") then
		win:SetAttribute("menuOpen", false)
	elseif winState and winState:IsVisible() and win:GetAttribute("onChat") then
		win:SetAttribute("menuOpen", true)
	end
]]

local function secureClickBtn(name, clicks, fn)
	local b = _G[name]
	if not b then
		local made, created = pcall(CreateFrame, "Button", name, UIParent, "SecureHandlerClickTemplate")
		b = made and created or CreateFrame("Button", name, UIParent)
	end
	if clicks == "both" then
		b:RegisterForClicks("AnyDown", "AnyUp")
	else
		b:RegisterForClicks("AnyDown")
	end
	WC.KeptHook(K, name .. "Click", b, "OnClick", fn)
	return b
end

local tabPrevBtn, tabNextBtn, dirLeftBtn, dirRightBtn, backBtn, squareBtn, triBtn

local talkHeld = false
local voice = WC.Module("WindowVoice")
voice:On("TALK_DOWN", function() talkHeld, K.spoiled = true, true end)
voice:On("TALK_UP", function() talkHeld = false end)

local function shoulderClick(key, dir)
	return function(_, _, down)
		local w = built()
		if down then
			if not activeFocus(w) then return end
			if WC.ConvMenu and WC.ConvMenu.Open() then return end
			K.held, K.spoiled = key, talkHeld or othersDown(key)
		elseif K.held == key then
			local tap = not K.spoiled and not othersDown(key)
			K.held = nil
			if tap and activeFocus(w) and not (WC.ConvMenu and WC.ConvMenu.Open()) then
				w.SelectTab(w.NextAvailableTab(w.currentTab or 1, dir))
			end
		end
	end
end

local function dirHandler(dx, dy)
	return function(_, _, down)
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
	end
end

plainBtn("WCWinUp", "both", dirHandler(0, -1))
plainBtn("WCWinDown", "both", dirHandler(0, 1))

local function wireCombatButtons(w, p)
	w = w or built()
	if not w or InCombatLockdown() then return end
	p = p or panelFrame()
	for _, pair in ipairs({ { tabPrevBtn, tabNextBtn, -1 }, { tabNextBtn, tabPrevBtn, 1 } }) do
		local b, other, dir = pair[1], pair[2], pair[3]
		if b and b.SetAttribute then
			b:SetAttribute("dir", dir)
			pcall(SecureHandlerSetFrameRef, b, "window", w)
			pcall(SecureHandlerSetFrameRef, b, "other", other)
			if p then pcall(SecureHandlerSetFrameRef, b, "panel", p) end
			if _G.WCTalkKey then pcall(SecureHandlerSetFrameRef, b, "talk", _G.WCTalkKey) end
			b:SetAttribute("_onclick", TAB_COMBAT_SNIPPET)
		end
	end
	for _, pair in ipairs({ { dirLeftBtn, -1 }, { dirRightBtn, 1 } }) do
		local b, dir = pair[1], pair[2]
		if b and b.SetAttribute then
			b:SetAttribute("dir", dir)
			pcall(SecureHandlerSetFrameRef, b, "window", w)
			if w.windowState then pcall(SecureHandlerSetFrameRef, b, "winState", w.windowState) end
			if p then pcall(SecureHandlerSetFrameRef, b, "panel", p) end
			b:SetAttribute("_onclick", CONV_COMBAT_SNIPPET)
		end
	end
	for _, b in ipairs({ backBtn, squareBtn }) do
		if b and b.SetAttribute then
			pcall(SecureHandlerSetFrameRef, b, "window", w)
			b:SetAttribute("_onclick", MENU_CLOSE_SNIPPET)
		end
	end
	if triBtn and triBtn.SetAttribute then
		pcall(SecureHandlerSetFrameRef, triBtn, "window", w)
		if w.windowState then pcall(SecureHandlerSetFrameRef, triBtn, "winState", w.windowState) end
		triBtn:SetAttribute("_onclick", TRI_COMBAT_SNIPPET)
	end
	if K.crossBtn and not K.crossBtn.wcMenuWrap then
		K.crossBtn.wcMenuWrap = true
		pcall(SecureHandlerWrapScript, K.crossBtn, "PreClick", w, [[
			if PlayerInCombat() and down and owner:GetAttribute("menuOpen") then
				owner:SetAttribute("menuOpen", false)
			end
		]])
	end
end

WC.AfterCombat(function()
	tabPrevBtn = secureClickBtn("WCWinTabPrev", "both", shoulderClick("PADLSHOULDER", -1))
	tabNextBtn = secureClickBtn("WCWinTabNext", "both", shoulderClick("PADRSHOULDER", 1))
	dirLeftBtn = secureClickBtn("WCWinLeft", "both", dirHandler(-1, 0))
	dirRightBtn = secureClickBtn("WCWinRight", "both", dirHandler(1, 0))
	backBtn = secureClickBtn("WCWinBack", "down", function(_, _, down)
		if not down then return end
		local w = built()
		if not activeFocus(w) then return end
		if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Back() end
		local _, pad = page(w)
		if pad and pad.circle then return pad.circle() end
		-- Standing term: Circle is always Back in combat; Minus tap closes the window.
		if not WC.InCombat() and not InCombatLockdown() then WC.HidePanel(w) end
	end)
	squareBtn = secureClickBtn("WCWinSquare", "both", function(_, _, down)
		local w = built()
		if not activeFocus(w) then return clearHeld() end
		local menu = WC.ConvMenu and WC.ConvMenu.Open()
		local _, pad = page(w)
		if pad == chat.pad and not menu and WC.Jobs and WC.Jobs.CancelPress then
			return WC.Jobs.CancelPress(down)
		end
		if WC.Jobs and WC.Jobs.ResetCancel then WC.Jobs.ResetCancel() end
		if not down then return end
		if menu then return WC.ConvMenu.Close() end
		if pad and pad.square then pad.square() end
	end)
	triBtn = secureClickBtn("WCWinTriangle", "down", function(_, _, down)
		if not down then return end
		if WC.Jobs and WC.Jobs.ResetCancel then WC.Jobs.ResetCancel() end
		local w = built()
		local root = focusedRoot(w)
		if not root then return end
		if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Close() end
		local anchor, pad = page(w)
		if pad == chat.pad then return WC.ConvMenu.More() end
		if pad and type(pad.menu) == "function" then
			local list = pad.menu()
			if list and #list > 0 then WC.ConvMenu.Show(list, anchor, root) end
		end
	end)
	wireCombatButtons()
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
	wireCombatButtons()
end)

-- The menu of the page in view, as triangle opens it: Chat's (ConvMenu.More) or the page's own.
-- Used by mouse right-click too.
function WC.Window.Menu()
	local w = window()
	if not w then return end
	local root = focusedRoot(w) or w
	local anchor, pad = page(w)
	if pad == chat.pad then return WC.ConvMenu.More() end
	if pad and type(pad.menu) == "function" then
		local list = pad.menu()
		if list and #list > 0 then WC.ConvMenu.Show(list, anchor, root) end
	end
end

-- A key's glyph on the end tabs (L1 and R1): lit while either Companion frame holds controller focus.
function WC.Window.KeyGlyph(parent, key)
	local g = parent:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	g:SetText(WowCompanion_Glyph(key))
	g:SetAlpha(glyphAlpha())
	glyphs[#glyphs + 1] = g
	return g
end

-- Only Settings needs Blizzard's pointer. focusedRoot excludes mouse and capture.
function WC.Window.PointerIdle()
	local w = built()
	local _, which = focusedRoot(w)
	if which ~= "log" or (WC.ConvMenu and WC.ConvMenu.Open()) then return true end
	local _, pad = tabPage(w)
	return not (pad and pad.isSettings)
end

local function owns(w, f)
	while f do
		if f == w then return true end
		f = f:GetParent()
	end
end
local function lit(w, p)
	return WC.Mouse()
		or WC.IsFocused(w)
		or (p ~= nil and p:IsShown() and WC.IsFocused(p))
		or (WC.ConvMenu and WC.ConvMenu.Open())
		or owns(w, GetCurrentKeyBoardFocus())
end

local function syncFocus(w)
	if not w or (w.GetAttribute and w:GetAttribute("refocusing")) then return end
	local root, which = focusedRoot(w)
	if which == K.focusedRoot then return end
	local prev = K.focusedRoot
	K.focusedRoot = which
	clearHeld(root ~= nil)
	if prev and WC.ConvMenu and WC.ConvMenu.Open() and not WC.Mouse() then
		WC.ConvMenu.Close()
	end
	if root then aim(w, root, which) end
	if WC.Panel and WC.Panel.OnFocusChanged then WC.Panel.OnFocusChanged() end
	paintGlyphs()
	WC.FocusArt.Sync()
end

local function onFocusLost()
	local w = built()
	if w and w.GetAttribute and w:GetAttribute("refocusing") then return end
	if w then
		syncFocus(w)
		if not activeFocus(w) then
			clearHeld()
			if WC.ConvMenu and WC.ConvMenu.Open() and not WC.Mouse() then
				WC.ConvMenu.Close()
			end
			paintGlyphs()
			WC.FocusArt.Sync()
		end
	end
end

local function stepFade(frame, key, bright, elapsed)
	if frame and frame:IsShown() then
		local goal = bright and 1 or FADED
		K[key] = K[key] or goal
		if K[key] ~= goal then
			local step = FADE_SPEED * elapsed
			K[key] = K[key] < goal and math.min(goal, K[key] + step) or math.max(goal, K[key] - step)
		end
		if frame:GetAlpha() ~= K[key] then frame:SetAlpha(K[key]) end
	else
		K[key] = nil
	end
end

keys:SetScript("OnUpdate", function(_, elapsed)
	local w = built()
	if not w then return end
	local p = panelFrame()
	local root, which = focusedRoot(w)
	if not InCombatLockdown() then
		if root == w then
			if p then clearBindings(p) end
			if not bindingsOurs() then applyBindings(w) end
		elseif root == p then
			clearBindings(w)
			if not bindingsOurs() then applyBindings(p) end
		elseif anyBindingOurs() then
			clearBindings(w)
			if p then clearBindings(p) end
		end
	end
	if which ~= K.focusedRoot then syncFocus(w) end
	if root and not (WC.ConvMenu and WC.ConvMenu.Open()) then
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
	local bright = lit(w, p)
	stepFade(w, "fade", bright, elapsed)
	stepFade(p, "panelFade", bright, elapsed)
end)

local function installGlowState(owner, stateName)
	local glow = owner.FrameGlow or owner
	local state = _G[stateName]
	if not state then
		local made, created = pcall(CreateFrame, "Frame", stateName, glow, "SecureHandlerShowHideTemplate")
		if made then state = created end
	end
	if state then
		SecureHandlerSetFrameRef(state, "owner", owner)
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
			if owner then
				owner:ClearBindings()
				if not owner:GetAttribute("refocusing") then
					owner:SetAttribute("menuOpen", false)
				end
			end
		]])
	end
	return state
end

-- Secure focus-binding state machine on WowCompanionLog:
-- WCWindowState (child of w.FrameGlow) binds all 11 keys on _onshow and clears on _onhide,
-- and w's secure OnHide wrap clears all 11 keys and hides WowCompanionPanel when w itself hides.
function WC.Window.FightReady(w)
	WC.KeptHook(K, "winHide", w, "OnHide", onFocusLost)
	if w.FrameGlow then WC.KeptHook(K, "glowHide", w.FrameGlow, "OnHide", onFocusLost) end
	if EventRegistry and EventRegistry.RegisterCallback then
		if K.refreshOwner and EventRegistry.UnregisterCallback then
			EventRegistry:UnregisterCallback("Gamepad.RefreshFrameFocus", K.refreshOwner)
		end
		K.refreshOwner = K
		EventRegistry:RegisterCallback("Gamepad.RefreshFrameFocus", function()
			syncFocus(w)
		end, K.refreshOwner)
	end
	WC.AfterCombat(function()
		w.windowState = installGlowState(w, "WCWindowState")
		local p = panelFrame()
		if p then pcall(SecureHandlerSetFrameRef, w, "panel", p) end
		if not w.wcSecureOnHide then
			w.wcSecureOnHide = true
			SecureHandlerWrapScript(w, "OnHide", w, [[
				if self:GetAttribute("refocusing") then return end
				self:ClearBindings()
				self:SetAttribute("menuOpen", false)
				if not self:IsShown() then
					local panel = self:GetFrameRef("panel")
					if panel and panel:IsShown() then panel:Hide() end
				end
			]])
		end
		if WCTalkKey then
			SecureHandlerSetFrameRef(WCTalkKey, "fightTap", w)
			if p then SecureHandlerSetFrameRef(WCTalkKey, "panel", p) end
		end
		wireCombatButtons(w, p)
	end)
end

-- Matching secure focus-binding state machine on WowCompanionPanel (UIParent sibling).
function WC.Window.PanelFightReady(p, w)
	if not p then return end
	WC.KeptHook(K, "panelHide", p, "OnHide", onFocusLost)
	if p.FrameGlow then WC.KeptHook(K, "panelGlowHide", p.FrameGlow, "OnHide", onFocusLost) end
	WC.AfterCombat(function()
		p.panelState = installGlowState(p, "WCPanelState")
		if not p.wcSecureOnHide then
			p.wcSecureOnHide = true
			SecureHandlerWrapScript(p, "OnHide", p, [[ self:ClearBindings() ]])
		end
		local win = w or built()
		if win then pcall(SecureHandlerSetFrameRef, win, "panel", p) end
		if WCTalkKey then SecureHandlerSetFrameRef(WCTalkKey, "panel", p) end
		wireCombatButtons(win, p)
	end)
end

local winKeysMod = WC.Module("WindowKeys")
winKeysMod:On("INPUT_MODE", function()
	clearHeld()
	if WC.ConvMenu and WC.ConvMenu.Open() then WC.ConvMenu.Close() end
	local w, p = built(), panelFrame()
	if not InCombatLockdown() then
		if w and w.windowState then w.windowState:SetAttribute("mouse", WC.Mouse() and true or nil) end
		if p and p.panelState then p.panelState:SetAttribute("mouse", WC.Mouse() and true or nil) end
		if WC.Mouse() then
			-- Never call EndFocus() from insecure Lua (taints isFocused and breaks /wc mousepreview).
			-- In real Mkb mode Blizzard's ResetVars() leaves FrameGlow shown while unfocused; hide the
			-- stale glow directly (writes no Lua field) so a later StartFocus() fires _onshow.
			clearBindings(w)
			clearBindings(p)
			if not WC.mousePreview then
				if w and w.FrameGlow then w.FrameGlow:Hide() end
				if p and p.FrameGlow then p.FrameGlow:Hide() end
			end
		else
			local root = focusedRoot(w)
			if root then applyBindings(root) end
		end
	end
	if w then syncFocus(w) end
	paintGlyphs()
	WC.FocusArt.Sync()
end)
winKeysMod:On("BIND_CAPTURE", function(active)
	K.capturePaused = active and true or nil
	clearHeld()
	local w, p = built(), panelFrame()
	if not InCombatLockdown() then
		local paused = captureActive() and true or nil
		if w and w.windowState then w.windowState:SetAttribute("paused", paused) end
		if p and p.panelState then p.panelState:SetAttribute("paused", paused) end
		if captureActive() then
			clearBindings(w)
			clearBindings(p)
		else
			local root = focusedRoot(w)
			if root then applyBindings(root) end
		end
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

-- The legend's prompts ({ key, words, hold }, Style.Legend) for whichever root is focused; empty in mouse mode.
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

-- Re-bind focus-loss hooks, EventRegistry callback, and glow states on live dev-load re-runs.
local existing = built()
if existing then WC.Window.FightReady(existing) end
local existingPanel = panelFrame()
if existingPanel then WC.Window.PanelFightReady(existingPanel) end
