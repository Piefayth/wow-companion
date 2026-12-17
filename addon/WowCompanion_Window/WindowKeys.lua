-- Single-owner controller input for the Companion window (WowCompanionLog) and an
-- optional sibling Blizzard-focusable panel root (registered via WC.WindowStore.RegisterPanel).
--
-- WowCompanionLog (w) and any registered sibling panel (p) share one 11-key table
-- and one WCWinCross button. Each binds KEYS securely via a SecureHandlerShowHideTemplate
-- child of its own FrameGlow (WCWindowState on w.FrameGlow, WCPanelState on p.FrameGlow)
-- and clears on secure OnHide. Blizzard's FrameControlsManager owns L2/R2 focus paging and
-- guarantees at most one FrameGlow is shown at a time. Zero binding transitions happen at
-- combat entry or exit, and every page shares one permanent focus stop per root.
--
-- A page's page.pad declares:
--   pad.step(dir)                  d-pad left/right
--   pad.stepCombat(w, dir)         optional combat-lockdown override for d-pad left/right
--   pad.scroll(pixels)             d-pad up/down, held
--   pad.move(dx, dy)               all four d-pad directions, repeating while held
--   pad.crossDown()                "plain" (handled on down) | "armed" (arm release) | nil
--   pad.crossUp()                  { macro = text } | { press = fn, label = s } | nil. Optional after() runs in PostClick.
--   pad.cancelHold()               synchronous hold/arm cancellation on focus/combat loss
--   pad.circle()                   back / pop one level (root: close out of combat, no-op in combat)
--   pad.square(), pad.squareLabel()
--   pad.squarePress(down)          optional hold-capable square handler (both down and up)
--   pad.openMenu()                 optional direct triangle menu opener
--   pad.menu()                     triangle drawer entries (or true when openMenu is used)
--   pad.prompts()                  legend entries { { key, words, hold }, ... }
--   pad.first()                    target stop (defaults to root's permanent stop)
--   pad.isSettings                 true on Settings so bronze SmartNav pointer stays visible

local SCROLL_SPEED, SCROLL_TAP = 700, 24 -- pixels/s held, and on tap
local MOVE_WAIT, MOVE_EVERY = 0.3, 0.05  -- held move initial delay, then repeat interval
local DIM = 0.35                         -- shoulder glyph alpha while unfocused
local FADED = 0.55

local K = WC.Kept("Window/Keys")
K.glyphs = K.glyphs or {}
local glyphs = K.glyphs
local WK = WC.WindowKeys or {}
WC.WindowKeys = WK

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
	k.action = "CLICK " .. k[2] .. ":LeftButton"
	BIND_SNIPPET = BIND_SNIPPET .. ("owner:SetBindingClick(true, %q, %q)\n"):format(k[1], k[2])
end

local function focusedRoot(w)
	if WC.Mouse() or K.capturePaused or (_G.WCBindCapture and _G.WCBindCapture:IsShown()) then return end
	local p = WC.WindowStore.Panel()
	if p and p:IsShown() and WC.IsFocused(p) then return p end
	if w and w:IsShown() and WC.IsFocused(w) then return w end
end
local function glyphAlpha(root)
	if WC.Mouse() then return 0 end
	if root == nil then root = focusedRoot(WC.WindowStore.Built()) end
	return root and 1 or DIM
end
local function paintGlyphs(root)
	local a = glyphAlpha(root)
	for _, g in ipairs(glyphs) do g:SetAlpha(a) end
end

local function applyBindings(owner)
	ClearOverrideBindings(owner)
	for _, k in ipairs(KEYS) do
		SetOverrideBindingClick(owner, true, k[1], k[2])
	end
end
local function validateBindings(root)
	if not root or InCombatLockdown() then return end
	for _, k in ipairs(KEYS) do
		if GetBindingAction(k[1], true) ~= k.action then return applyBindings(root) end
	end
end

local function tabPage(w)
	local frame = w.pages and w.pages[w:GetAttribute("tab")]
	if frame then return frame, frame.pad end
end

local function page(w, root)
	if root == nil then root = focusedRoot(w) end
	if root and root ~= w then
		local pp = WC.WindowStore.PanelProvider()
		if pp and pp.isOpen and pp.isOpen() and pp.page then
			return pp.page()
		end
	end
	return tabPage(w)
end

local repeatHeld
local function repeats()
	WC.RepeatInput(repeatHeld, K.scrolling or K.moving)
end

local function clearHeld(keepShoulder, w)
	if not keepShoulder then K.held, K.spoiled = nil, nil end
	K.scrolling, K.moving, K.moveWait = nil, nil, nil
	repeats()
	K.armed, K.pendingPress = nil, nil
	w = w or WC.WindowStore.Built()
	if w then
		local _, tpad = tabPage(w)
		if tpad and tpad.cancelHold then tpad.cancelHold() end
	end
	local pp = WC.WindowStore.PanelProvider()
	if pp and pp.cancelHold then pp.cancelHold() end
	if WC.Drawer and WC.Drawer.CancelHold then WC.Drawer.CancelHold() end
end

function WK.TabChanged()
	clearHeld()
	if K.refreshLegend then K.refreshLegend() end
end

-- any button but `key`; a stick's directions are movement, not presses
local function othersDown(key)
	if not (C_GamePad and C_GamePad.GetDeviceMappedState and C_GamePad.ButtonIndexToBinding) then
		return false
	end
	local ok, state = pcall(C_GamePad.GetDeviceMappedState)
	if not ok or type(state) ~= "table" or type(state.buttons) ~= "table" then
		return false
	end
	for index, down in pairs(state.buttons) do
		if down then
			local name = C_GamePad.ButtonIndexToBinding(index - 1)
			if name and name ~= key and not name:find("^PAD[LR]STICK%u") then return true end
		end
	end
	return false
end

local function aim(w, root)
	if root ~= w then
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
function WK.AimPage(w)
	w = w or WC.WindowStore.Built()
	if not w then return end
	local root = focusedRoot(w)
	if root then aim(w, root) end
end

-- Single-use WC.Press trampoline invoked by WCWinCross's /run WCWinPress() macro.
-- Calls WC.Press as a statement (never `return WC.Press(...)`, which Engine.lua rejects as a tail call).
function WCWinPress()
	local p = K.pendingPress
	K.pendingPress = nil
	if not p or WC.InCombat() or InCombatLockdown() then return end
	WC.Press(p.label, p.fn)
end

-- Both a conversation and a tab can change which panel belongs beside the window.
local PANEL = [[
	local panel = win:GetFrameRef("panel")
	if panel then
		if not want then
			if panel:IsShown() then panel:Hide() end
		elseif win:IsShown() and not panel:IsShown() then
			win:SetAttribute("refocusing", true)
			panel:Show()
			win:Hide()
			win:Show()
			win:SetAttribute("refocusing", false)
		end
	end
]]

local RELEASE_SHOULDERS = [[
	local p, n = win:GetFrameRef("prev"), win:GetFrameRef("next")
	if p then p:SetAttribute("down", false) end
	if n then n:SetAttribute("down", false) end
]]

-- Commit the tab name after the protected panel is ready for layout.
local CHANGE_TAB = [[
	if not win:GetAttribute("combat_" .. id) then return end
	local moved = id ~= win:GetAttribute("tab")
	if moved then
		win:SetAttribute("menuOpen", false)
]] .. RELEASE_SHOULDERS .. [[
	end
	local want = id == win:GetAttribute("panelTab") and win:GetAttribute("panelWant")
]] .. PANEL .. [[
	if moved then win:SetAttribute("tab", id) end
]]

local STEP_TAB = [[
	local cur = win:GetAttribute("tab")
	local id = cur and win:GetAttribute((dir < 0 and "prev_" or "next_") .. cur)
	if not id then return end
]] .. CHANGE_TAB

local TAB_CLICK = [[
	if not PlayerInCombat() then return end
	local win = self:GetParent()
	local id = self:GetAttribute("tab")
	if not id then return end
]] .. CHANGE_TAB

function WK.TabButton(window)
	local tab = WC.ChildFrame("Button", window, true, nil, "SecureHandlerClickTemplate")
	tab:SetAttribute("_onclick", TAB_CLICK)
	return tab
end

local SHOULDER_CLICK = [[
	if not PlayerInCombat() then
		self:SetAttribute("down", false)
		return
	end
	local win = self:GetFrameRef("window")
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
	local dir = self:GetAttribute("dir")
]] .. STEP_TAB

local FIGHT_STATE = [[
	local win = self
	if newstate ~= "combat" then
]] .. RELEASE_SHOULDERS .. [[
		return
	end
	local cur = win:GetAttribute("tab")
	if not cur or win:GetAttribute("combat_" .. cur) then return end
	local dir = 1
]] .. STEP_TAB

local CONV_COMBAT_SNIPPET = [[
	if not PlayerInCombat() or not down then return end
	local win = self:GetFrameRef("window")
	local winState = self:GetFrameRef("winState")
	if not (win and win:IsShown() and winState and winState:IsVisible()) then return end
	if win:GetAttribute("menuOpen") then
		win:SetAttribute("menuOpen", false)
		return
	end
	if win:GetAttribute("tab") ~= win:GetAttribute("panelTab") then return end
	local n = win:GetAttribute("convCount") or 0
	if n < 2 then return end
	local idx = win:GetAttribute("convIdx") or 1
	local dir = self:GetAttribute("dir") or 1
	idx = ((idx - 1 + dir) % n) + 1
	win:SetAttribute("convIdx", idx)
	local want = win:GetAttribute("convPanel" .. idx) and true or false
	win:SetAttribute("panelWant", want)
]] .. PANEL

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
	elseif winState and winState:IsVisible() and win:GetAttribute("tab") == win:GetAttribute("panelTab") then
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

-- In combat lockdown only the secure handler consumes either edge of the press.
local function shoulderClick(key, dir)
	return function(_, _, down)
		if InCombatLockdown() then return end
		local w = WC.WindowStore.Built()
		if down then
			if not focusedRoot(w) then return end
			WC.Input()
			K.held, K.spoiled = key, talkHeld or othersDown(key)
		elseif K.held == key then
			local tap = not K.spoiled and not othersDown(key)
			K.held = nil
			if tap and focusedRoot(w) then
				WC.Input()
				w.StepTab(dir)
			end
		end
	end
end

local function dirHandler(dx, dy)
	return function(_, _, down)
		local w = WC.WindowStore.Built()
		local root = focusedRoot(w)
		if not root then
			if not down then clearHeld(false, w) end
			return
		end
		-- A press can change the page or open a menu before its release.
		-- Retire the matching repeat independently of the new page's keys.
		if not down then
			if K.moving and K.moving[1] == dx and K.moving[2] == dy then K.moving = nil end
			if K.scrolling == dy then K.scrolling = nil end
			repeats()
			return
		end
		WC.Input()
		if WC.Drawer and WC.Drawer.Open() then
			if dy ~= 0 then WC.Drawer.Step(dy)
			elseif dx ~= 0 then WC.Drawer.Close() end
			return
		end
		local _, pad = page(w, root)
		if not pad then return end
		if pad.move then
			K.moving, K.moveWait = { dx, dy }, MOVE_WAIT
			repeats()
			pad.move(dx, dy)
			return
		end
		if dy ~= 0 and pad.scroll then
			K.scrolling = dy
			repeats()
			pad.scroll(dy * SCROLL_TAP)
			return
		end
		if dx ~= 0 and pad.step then
			if pad.stepCombat and InCombatLockdown() then
				pad.stepCombat(w, dx)
			else
				pad.step(dx)
			end
		end
	end
end

local function vertical(name, dy)
	local b = _G[name] or CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("OnClick", dirHandler(0, dy))
end
vertical("WCWinUp", -1)
vertical("WCWinDown", 1)

local function wireCombatButtons(w)
	w = w or WC.WindowStore.Built()
	if not w or InCombatLockdown() then return end
	for _, pair in ipairs({ { tabPrevBtn, tabNextBtn, -1 }, { tabNextBtn, tabPrevBtn, 1 } }) do
		local b, other, dir = pair[1], pair[2], pair[3]
		if b and b.SetAttribute then
			b:SetAttribute("dir", dir)
			pcall(SecureHandlerSetFrameRef, b, "window", w)
			pcall(SecureHandlerSetFrameRef, b, "other", other)
			if _G.WCTalkKey then pcall(SecureHandlerSetFrameRef, b, "talk", _G.WCTalkKey) end
			b:SetAttribute("_onclick", SHOULDER_CLICK)
		end
	end
	for _, pair in ipairs({ { dirLeftBtn, -1 }, { dirRightBtn, 1 } }) do
		local b, dir = pair[1], pair[2]
		if b and b.SetAttribute then
			b:SetAttribute("dir", dir)
			pcall(SecureHandlerSetFrameRef, b, "window", w)
			if w.windowState then pcall(SecureHandlerSetFrameRef, b, "winState", w.windowState) end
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
		local w = WC.WindowStore.Built()
		local root = focusedRoot(w)
		if not root then return end
		WC.Input()
		if WC.Drawer and WC.Drawer.Open() then return WC.Drawer.Back() end
		local _, pad = page(w, root)
		if pad and pad.circle then return pad.circle() end
		-- Standing term: Circle is always Back in combat; Minus tap closes the window.
		if not WC.InCombat() and not InCombatLockdown() then WC.HidePanel(w) end
	end)
	squareBtn = secureClickBtn("WCWinSquare", "both", function(_, _, down)
		local w = WC.WindowStore.Built()
		local root = focusedRoot(w)
		if not root then return clearHeld(false, w) end
		local menu = WC.Drawer and WC.Drawer.Open()
		local _, pad = page(w, root)
		if not menu and pad and pad.squarePress then
			WC.Input()
			return pad.squarePress(down)
		end
		local _, tpad = tabPage(w)
		if tpad and tpad.cancelHold then tpad.cancelHold() end
		if not down then return end
		WC.Input()
		if menu then return WC.Drawer.Close() end
		if pad and pad.square then pad.square() end
	end)
	triBtn = secureClickBtn("WCWinTriangle", "down", function(_, _, down)
		if not down then return end
		local w = WC.WindowStore.Built()
		local tframe, tpad
		if w then
			tframe, tpad = tabPage(w)
			if tpad and tpad.cancelHold then tpad.cancelHold() end
		end
		local root = focusedRoot(w)
		if not root then return end
		WC.Input()
		if WC.Drawer and WC.Drawer.Open() then return WC.Drawer.Close() end
		local anchor, pad = tframe, tpad
		if root ~= w then anchor, pad = page(w, root) end
		if pad and pad.openMenu then return pad.openMenu() end
		if pad and type(pad.menu) == "function" then
			local list = pad.menu()
			if list and #list > 0 then WC.Drawer.Show(list, anchor, root) end
		end
	end)
	wireCombatButtons()
end)

-- Single Cross button for the entire Companion window (replaces per-page secure Cross buttons).
-- No [combat] state driver: macrotext is written only in PreClick(down == false) when unlocked
-- and cleared synchronously in PostClick of the same click.
WC.AfterCombat(function()
	local after
	local b = _G.WCWinCross or CreateFrame("Button", "WCWinCross", UIParent, "SecureActionButtonTemplate")
	b:Hide()
	b:SetAttribute("type", "macro")
	b:SetAttribute("useOnKeyDown", false)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("PreClick", function(self, _, down)
		if not InCombatLockdown() then self:SetAttribute("macrotext", nil) end
		K.pendingPress = nil
		local w = WC.WindowStore.Built()
		local root = focusedRoot(w)
		if not root then
			clearHeld(false, w)
			return
		end
		local owner, crossDown, crossUp
		if WC.Drawer and WC.Drawer.Open() then
			owner, crossDown, crossUp = "menu", WC.Drawer.CrossDown, WC.Drawer.CrossUp
		else
			local _, pad = page(w, root)
			owner, crossDown, crossUp = pad, pad and pad.crossDown, pad and pad.crossUp
		end
		if down then
			WC.Input()
			K.armed = nil
			if crossDown and crossDown() == "armed" then
				K.armed = owner
			end
			return
		end
		local was = K.armed
		K.armed = nil
		if was ~= owner or not crossUp then
			if type(was) == "table" and was.cancelHold then was.cancelHold() end
			return
		end
		WC.Input()
		local res = crossUp()
		if type(res) ~= "table" then return end
		after = res.after
		if WC.InCombat() or InCombatLockdown() then return end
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
		local done = after
		after = nil
		if done then done() end
	end)
	K.crossBtn = b
	wireCombatButtons()
end)

-- The menu of the page in view, as triangle opens it. Used by mouse right-click too.
function WK.Menu()
	local w = WC.WindowStore.Window()
	if not w then return end
	local root = focusedRoot(w) or w
	local anchor, pad = page(w, root)
	if pad and pad.openMenu then return pad.openMenu() end
	if pad and type(pad.menu) == "function" then
		local list = pad.menu()
		if list and #list > 0 then WC.Drawer.Show(list, anchor, root) end
	end
end

-- A key's glyph on the end tabs (L1 and R1): lit while either Companion frame holds controller focus.
function WK.KeyGlyph(parent, key)
	local g = parent:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	g:SetText(WowCompanion_Glyph(key))
	g:SetAlpha(glyphAlpha())
	glyphs[#glyphs + 1] = g
	return g
end

-- Only Settings needs Blizzard's pointer. focusedRoot excludes mouse and capture.
function WK.PointerIdle()
	local w = WC.WindowStore.Built()
	if not w or focusedRoot(w) ~= w or (WC.Drawer and WC.Drawer.Open()) then return true end
	local _, pad = tabPage(w)
	return not (pad and pad.isSettings)
end

local function lit(w, p)
	return WC.Mouse()
		or WC.IsFocused(w)
		or (p ~= nil and p:IsShown() and WC.IsFocused(p))
		or (WC.Drawer and WC.Drawer.Open())
end

-- Only opacity changes here, including in combat. Keep both panes on
-- the same timeline, even when the panel opens halfway through a fade.
local function paintFade(group)
	local alpha = K.opacity:Get()
	group.owner:SetAlpha(alpha)
	local panel = WC.WindowStore.Panel()
	if panel and panel:IsShown() then panel:SetAlpha(alpha) end
end
local function updateFade(w)
	if not K.fade then
		K.fade = WC.Motion.Group(w, { arrived = function()
			return math.abs(K.opacity:Get()-K.opacity:Target()) < .001
		end })
		K.opacity = K.fade:Track({curve="spring", duration=.12, value=w:GetAlpha()})
	end
	K.fade:OnCommit(paintFade)
	K.opacity:To(lit(w, WC.WindowStore.Panel()) and 1 or FADED)
	K.fade:Flush()
end

local function syncFocus(w)
	if not w or (w.GetAttribute and w:GetAttribute("refocusing")) then return end
	local root, prev = focusedRoot(w), K.focusedRoot
	if root == prev then
		updateFade(w)
		if K.refreshLegend then K.refreshLegend() end
		return
	end
	K.focusedRoot = root
	WC.Input()
	if prev and not InCombatLockdown() then ClearOverrideBindings(prev) end
	validateBindings(root)
	clearHeld(root ~= nil, w)
	if prev and WC.Drawer and WC.Drawer.Open() and not WC.Mouse() then
		WC.Drawer.Close()
	end
	updateFade(w)
	if root then aim(w, root) end
	if w.placeRoom then w.placeRoom() end
	if K.refreshLegend then K.refreshLegend() end
	paintGlyphs(root or false)
	WC.FocusArt.Sync()
end

local function focusChanged()
	syncFocus(WC.WindowStore.Built())
end

-- Secure glow scripts own combat transitions. Outside combat a binding
-- change can displace an override without a change of focus.
if K.keys then
	if K.keys.UnregisterAllEvents then K.keys:UnregisterAllEvents() end
	K.keys:SetScript("OnEvent", nil)
	K.keys:SetScript("OnUpdate", nil)
	K.keys:Hide()
	K.keys = nil
end
WC.KeptEvents("Window/Keys", "UPDATE_BINDINGS", function() validateBindings(focusedRoot(WC.WindowStore.Built())) end)
WC.KeptEvents("Window/Mouse")
repeatHeld = function(elapsed)
	local w = WC.WindowStore.Built()
	if not w then return clearHeld() end
	local root = focusedRoot(w)
	if root ~= K.focusedRoot then syncFocus(w) end
	if root and not (WC.Drawer and WC.Drawer.Open()) then
		local _, pad = page(w, root)
		if K.scrolling and pad and pad.scroll then
			WC.Input()
			pad.scroll(K.scrolling * SCROLL_SPEED * elapsed)
		end
		if K.moving and pad and pad.move then
			K.moveWait = K.moveWait - elapsed
			if K.moveWait <= 0 then
				K.moveWait = MOVE_EVERY
				WC.Input()
				pad.move(K.moving[1], K.moving[2])
			end
		end
	else
		K.scrolling, K.moving, K.moveWait = nil, nil, nil
		repeats()
	end
end
repeats()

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
		state:SetAttribute("paused", (K.capturePaused or (_G.WCBindCapture and _G.WCBindCapture:IsShown())) and true or nil)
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
-- and w's secure OnHide wrap clears all 11 keys and hides any sibling panel when w hides.
function WK.FightReady(w)
	if WC.FocusArt and WC.FocusArt.WatchPointer then WC.FocusArt.WatchPointer(w, WK.PointerIdle) end
	WC.KeptHook(K, "winShow", w, "OnShow", focusChanged)
	WC.KeptHook(K, "winHide", w, "OnHide", focusChanged)
	if w.FrameGlow then WC.KeptHook(K, "glowHide", w.FrameGlow, "OnHide", focusChanged) end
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
		SecureHandlerSetFrameRef(w, "prev", tabPrevBtn)
		SecureHandlerSetFrameRef(w, "next", tabNextBtn)
		w:SetAttribute("_onstate-fight", FIGHT_STATE)
		RegisterStateDriver(w, "fight", "[combat] combat; free")
		local p = WC.WindowStore.Panel()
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
		if _G.WCTalkKey then
			SecureHandlerSetFrameRef(_G.WCTalkKey, "fightTap", w)
			if p then SecureHandlerSetFrameRef(_G.WCTalkKey, "panel", p) end
		end
		wireCombatButtons(w)
	end)
end

-- Matching secure focus-binding state machine on a sibling panel root (UIParent sibling).
function WK.PanelFightReady(p, w)
	if not p then return end
	WC.KeptHook(K, "panelShow", p, "OnShow", focusChanged)
	WC.KeptHook(K, "panelHide", p, "OnHide", focusChanged)
	if p.FrameGlow then WC.KeptHook(K, "panelGlowHide", p.FrameGlow, "OnHide", focusChanged) end
	WC.AfterCombat(function()
		p.panelState = installGlowState(p, "WCPanelState")
		if not p.wcSecureOnHide then
			p.wcSecureOnHide = true
			SecureHandlerWrapScript(p, "OnHide", p, [[ self:ClearBindings() ]])
		end
		local win = w or WC.WindowStore.Built()
		if win then pcall(SecureHandlerSetFrameRef, win, "panel", p) end
		if _G.WCTalkKey then SecureHandlerSetFrameRef(_G.WCTalkKey, "panel", p) end
		wireCombatButtons(win)
	end)
end

local function inputState()
	local w, p = WC.WindowStore.Built(), WC.WindowStore.Panel()
	local mouse, paused = WC.Mouse() or nil, (K.capturePaused or (_G.WCBindCapture and _G.WCBindCapture:IsShown())) and true or nil
	local function set(owner, state)
		if not state then return end
		state:SetAttribute("mouse", mouse)
		state:SetAttribute("paused", paused)
		if mouse or paused then ClearOverrideBindings(owner) end
		-- ResetVars leaves a stale glow in mouse mode. Hide it so StartFocus can fire again.
		if mouse and not WC.mousePreview and owner.FrameGlow then owner.FrameGlow:Hide() end
	end
	set(w, w and w.windowState)
	set(p, p and p.panelState)
end

local winKeysMod = WC.Module("WindowKeys")
local function inputChanged()
	clearHeld()
	WC.AfterCombat(inputState)
	focusChanged()
	paintGlyphs()
	WC.FocusArt.Sync()
end
winKeysMod:On("INPUT_MODE", function()
	if WC.Drawer and WC.Drawer.Open() then WC.Drawer.Close() end
	inputChanged()
end)
winKeysMod:On("BIND_CAPTURE", function(active)
	K.capturePaused = active and true or nil
	inputChanged()
end)
winKeysMod:On("COMBAT_CHANGED", function(inCombat)
	clearHeld()
	local w = WC.WindowStore.Built()
	if not w then return end
	if not inCombat then validateBindings(focusedRoot(w)) end
	local cur = w:GetAttribute("tab")
	if inCombat and not InCombatLockdown() and cur and not w:GetAttribute("combat_" .. cur) then
		w.StepTab(1)
	else
		w.UpdateTabCombat()
	end
	paintGlyphs()
	WC.FocusArt.Sync()
end)
winKeysMod:On("PANEL_READY", WK.PanelFightReady)

-- The legend's prompts ({ key, words, hold }, Style.Legend) for whichever root is focused; empty in mouse mode.
function WK.KeyPrompts(w, pad)
	local out = {}
	if not pad then
		if WC.Mouse() or not w then return out end
		_, pad = page(w)
		if not pad then return out end
	end
	if pad.scroll then out[#out + 1] = { "DIRPADVERTICAL", "Scroll" } end
	local label = pad.squareLabel and pad.squareLabel()
	if label then out[#out + 1] = { "PAD3", label } end
	if pad.openMenu or pad.menu == true then
		out[#out + 1] = { "PAD4", "More" }
	elseif type(pad.menu) == "function" then
		local menu = pad.menu()
		if menu and #menu > 0 then out[#out + 1] = { "PAD4", "More" } end
	end
	for _, p in ipairs(pad.prompts and pad.prompts() or {}) do out[#out + 1] = p end
	return out
end

-- A page's right-click (Style.List's onMenu): triangle, as the window opens it.
WC.Module("WindowMenu"):On("PAGE_MENU", function() WK.Menu() end)

-- Re-bind focus-loss hooks, EventRegistry callback, and glow states on live dev-load re-runs.
local existing = WC.WindowStore.Built()
if existing then WK.FightReady(existing) end
local existingPanel = WC.WindowStore.Panel()
if existingPanel then WK.PanelFightReady(existingPanel) end
syncFocus(existing)

-- the legend's one order, whatever page gives the keys: cross, circle, square, triangle, the
-- sticks, the d-pad
local LEGEND_ORDER = { PAD1 = 1, PAD2 = 2, PAD3 = 3, PAD4 = 4, PADLSTICK = 5, PADRSTICK = 6,
	DIRPADVERTICAL = 7, DIRPADHORIZONTAL = 8 }
local function inOrder(parts)
	for i, pr in ipairs(parts) do pr.at = i end
	table.sort(parts, function(a, b)
		local x, y = LEGEND_ORDER[a[1]] or 9, LEGEND_ORDER[b[1]] or 9
		if x ~= y then return x < y end
		return a.at < b.at
	end)
	return parts
end
local EMPTY = {}
local legendTimed = WC.Perf.Wrap("Window legend", function(window, focused, menuOpen)
	if menuOpen and not focused then WC.Drawer.Close() end
	if not window.jobsLegend then
		local foot = WC.ChildFrame("Frame", window, true)
		foot:SetHeight(WC.Style.LEGEND.box)
		foot:SetPoint("RIGHT", window, "BOTTOMRIGHT", -37, K.footMid or 22)
		WC.MarkIgnored(foot)
		window.jobsLegend = { foot = foot, legend = WC.Style.Legend(foot, 0, 0) }
	end
	local legend = window.jobsLegend
	if not focused or focused == "mouse" or menuOpen then
		legend.foot:SetWidth(math.max(1, legend.legend:Set(EMPTY, 0)))
		legend.foot:SetShown(false)
		return
	end
	local cur = window.pages and window.pages[window:GetAttribute("tab")]
	local pad
	if focused == "panel" then
		local pp = WC.WindowStore.PanelProvider()
		if pp and pp.isOpen and pp.isOpen() and pp.page then _, pad = pp.page() end
	else
		pad = cur and cur.pad
	end
	local parts = inOrder(WK.KeyPrompts(window, pad))
	local footLeft = (cur and cur.footLeft) or window.footLeft
	local taken = footLeft and footLeft:IsShown() and ((K.footPad or 12) + footLeft:GetWidth() + 4) or WC.Style.HEAD_PAD + 6
	local room = window:GetWidth() - 37 - taken
	legend.foot:SetWidth(math.max(1, legend.legend:Set(parts, room)))
	legend.foot:SetShown(#parts > 0)
end)

-- Geometry and focus are events. Only the visible controller legend
-- needs a clock, for prompts whose words change while a key is held.
local function refreshLegend()
	local w = K.legendWindow
	local visible = w and w:IsVisible() and WC.PanelShown(w)
	local p = visible and WC.WindowStore.Panel()
	local focus = visible and (WC.Mouse() and "mouse" or p and p:IsShown() and WC.IsFocused(p) and "panel" or WC.IsFocused(w) and "log")
	local menu = visible and WC.Drawer and WC.Drawer.Open()
	if focus and focus ~= "mouse" and not menu then
		if not K.legendTimer then K.legendTimer = C_Timer.NewTicker(.2, refreshLegend) end
	elseif K.legendTimer then
		K.legendTimer:Cancel()
		K.legendTimer = nil
	end
	if visible then legendTimed(w, focus, menu) end
end
function WK.MountLegend(w, footMid, footPad)
	K.legendWindow = w
	if footMid then K.footMid = footMid end
	if footPad then K.footPad = footPad end
	WC.KeptHook(K, "legendSize", w, "OnSizeChanged", refreshLegend)
	local menu = WC.Drawer and WC.Drawer.Frame and WC.Drawer.Frame()
	if menu then
		WC.KeptHook(K, "menuShow", menu, "OnShow", refreshLegend)
		WC.KeptHook(K, "menuHide", menu, "OnHide", refreshLegend)
	end
	refreshLegend()
end
if K.legendTimer then K.legendTimer:Cancel(); K.legendTimer = nil end
K.refreshLegend = refreshLegend
if K.legendWindow then WK.MountLegend(K.legendWindow, K.footMid, K.footPad) end
local legendMod = WC.Module("WindowLegend")
legendMod:On("COMBAT_CHANGED", refreshLegend)
legendMod:On("LEGEND_REFRESH", refreshLegend)

-- The focused page sends its hold duration, then nil on release or interruption.
WC.Module("LegendHold"):On("LEGEND_HOLD", function(seconds)
	local frame = WC.WindowStore.Built()
	local legend = frame and frame.jobsLegend
	if legend then legend.legend:Hold(seconds) end
end)
