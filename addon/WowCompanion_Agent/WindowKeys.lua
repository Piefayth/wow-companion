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
local FADED = 0.55

local K = WC.Kept("Agent/WindowKeys")
K.keys = K.keys or CreateFrame("Frame")
K.glyphs = K.glyphs or {}
local keys, glyphs = K.keys, K.glyphs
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

local function window() return WC.AgentStore.Window() end
local function built() return WC.AgentStore.Built() end
local function panelFrame() return WC.Panel and WC.Panel.Frame and WC.Panel.Frame() or nil end
local function captureActive()
	return K.capturePaused == true or (_G.WCBindCapture ~= nil and _G.WCBindCapture:IsShown())
end
local function focusedRoot(w)
	if WC.Mouse() or captureActive() then return end
	local p = panelFrame()
	if p and p:IsShown() and WC.IsFocused(p) then return p end
	if w and w:IsShown() and WC.IsFocused(w) then return w end
end
local function glyphAlpha()
	if WC.Mouse() then return 0 end
	local w = built()
	return focusedRoot(w) and 1 or DIM
end
local function paintGlyphs()
	local a = glyphAlpha()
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

-- The secure button and the ordinary handler step through the same publication.
-- Conversations.Apply replaces its array, so the snapshot stays fixed in combat.
function WK.PublishSlots(w)
	if not w or InCombatLockdown() then return end
	local slots, view = WC.Conversations.list, WowCompanion_ViewSlot()
	local selected = 1
	for i, slot in ipairs(slots) do
		if slot == view then selected = i end
		w:SetAttribute("convPanel" .. i, WC.Panel.IsOpen(slot))
	end
	w:SetAttribute("convCount", #slots)
	w:SetAttribute("convIdx", selected)
	w:SetAttribute("panelWant", WC.Panel.IsOpen(view))
	K.slots = slots
end

function WK.StepConversation(dir)
	local list = InCombatLockdown() and K.slots or WC.Conversations.list
	local view = WowCompanion_ViewSlot()
	for i, slot in ipairs(list) do
		if slot == view then
			local target = list[(i - 1 + dir) % #list + 1]
			if WC.Conversations.Index(target) then WowCompanion_SetConversation(target) end
			return
		end
	end
end

local chat = { pad = {
	step = WK.StepConversation,
	scroll = function(pixels)
		local messages = WC.Transcript and WC.Transcript.Current and WC.Transcript.Current()
		if not messages then return end
		local s = messages.scroll
		local range = messages.scroller and messages.scroller:Range() or s:GetVerticalScrollRange()
		s:SetVerticalScroll(math.max(0, math.min(range, s:GetVerticalScroll() + pixels)))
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
	local root = focusedRoot(w)
	if root and root ~= w and WC.Panel and WC.Panel.IsOpen() then
		return WC.Panel.Page()
	end
	return tabPage(w)
end

local repeatHeld
local function repeats()
	local active = K.scrolling or K.moving
	keys:SetScript("OnUpdate", active and repeatHeld or nil)
	keys:SetShown(not not active)
end

local function clearHeld(keepShoulder)
	if WC.Jobs and WC.Jobs.ResetCancel then WC.Jobs.ResetCancel() end
	if not keepShoulder then K.held, K.spoiled = nil, nil end
	K.scrolling, K.moving, K.moveWait = nil, nil, nil
	repeats()
	K.armed, K.pendingPress = nil, nil
	local w = built()
	if w then
		local _, tpad = tabPage(w)
		if tpad and tpad.cancelHold then tpad.cancelHold() end
	end
	if WC.Panel and WC.Panel.CancelHold then WC.Panel.CancelHold() end
	if WC.ConvMenu and WC.ConvMenu.CancelHold then WC.ConvMenu.CancelHold() end
end

function WK.RefreshPage(w)
	local anchor, _, header = tabPage(w)
	local previous = w.activeHeader or w.convWell
	local changed = w.activePage ~= anchor or previous ~= header
	if changed then clearHeld() end
	w.activePage = anchor
	if previous ~= header and previous then previous:Hide() end
	if header then header:Show() end
	w.activeHeader = header
	if changed and K.refreshLegend then K.refreshLegend() end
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
	w = w or built()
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
			if not focusedRoot(w) then return end
			if WC.ConvMenu and WC.ConvMenu.Open() then return end
			K.held, K.spoiled = key, talkHeld or othersDown(key)
		elseif K.held == key then
			local tap = not K.spoiled and not othersDown(key)
			K.held = nil
			if tap and focusedRoot(w) and not (WC.ConvMenu and WC.ConvMenu.Open()) then
				w.SelectTab(w.NextAvailableTab(w.currentTab or 1, dir))
			end
		end
	end
end

local function dirHandler(dx, dy)
	return function(_, _, down)
		local w = built()
		if not focusedRoot(w) then
			if not down then clearHeld() end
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
		if WC.ConvMenu and WC.ConvMenu.Open() then
			if dy ~= 0 then WC.ConvMenu.Step(dy)
			elseif dx ~= 0 then WC.ConvMenu.Close() end
			return
		end
		local _, pad = page(w)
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
			if pad == chat.pad and InCombatLockdown() then
				-- The secure click already advanced the index and applied its panel bit.
				local slot = K.slots[w:GetAttribute("convIdx")]
				if slot and WC.Conversations.Index(slot) then WowCompanion_SetConversation(slot) end
			else
				pad.step(dx)
			end
		end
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
		if not focusedRoot(w) then return end
		if WC.ConvMenu and WC.ConvMenu.Open() then return WC.ConvMenu.Back() end
		local _, pad = page(w)
		if pad and pad.circle then return pad.circle() end
		-- Standing term: Circle is always Back in combat; Minus tap closes the window.
		if not WC.InCombat() and not InCombatLockdown() then WC.HidePanel(w) end
	end)
	squareBtn = secureClickBtn("WCWinSquare", "both", function(_, _, down)
		local w = built()
		if not focusedRoot(w) then return clearHeld() end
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
		if not focusedRoot(w) then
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
function WK.Menu()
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
function WK.KeyGlyph(parent, key)
	local g = parent:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	g:SetText(WowCompanion_Glyph(key))
	g:SetAlpha(glyphAlpha())
	glyphs[#glyphs + 1] = g
	return g
end

-- Only Settings needs Blizzard's pointer. focusedRoot excludes mouse and capture.
function WK.PointerIdle()
	local w = built()
	if not w or focusedRoot(w) ~= w or (WC.ConvMenu and WC.ConvMenu.Open()) then return true end
	local _, pad = tabPage(w)
	return not (pad and pad.isSettings)
end

local function lit(w, p)
	return WC.Mouse()
		or WC.IsFocused(w)
		or (p ~= nil and p:IsShown() and WC.IsFocused(p))
		or (WC.ConvMenu and WC.ConvMenu.Open())
end

-- Only opacity changes here, including in combat. Keep both panes on
-- the same timeline, even when the panel opens halfway through a fade.
local function paintFade(group)
	local alpha = K.opacity:Get()
	group.owner:SetAlpha(alpha)
	local panel = panelFrame()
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
	K.opacity:To(lit(w, panelFrame()) and 1 or FADED)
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
	if prev and not InCombatLockdown() then ClearOverrideBindings(prev) end
	validateBindings(root)
	clearHeld(root ~= nil)
	if prev and WC.ConvMenu and WC.ConvMenu.Open() and not WC.Mouse() then
		WC.ConvMenu.Close()
	end
	updateFade(w)
	if root then aim(w, root) end
	if w.placeRoom then w.placeRoom() end
	if K.refreshLegend then K.refreshLegend() end
	paintGlyphs()
	WC.FocusArt.Sync()
end

local function focusChanged()
	syncFocus(built())
end

-- Secure glow scripts own combat transitions. Outside combat a binding
-- change can displace an override without a change of focus.
keys:RegisterEvent("UPDATE_BINDINGS")
keys:SetScript("OnEvent", function() validateBindings(focusedRoot(built())) end)
repeatHeld = function(_, elapsed)
	local w = built()
	if not w then return clearHeld() end
	local root = focusedRoot(w)
	if root ~= K.focusedRoot then syncFocus(w) end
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
		local win = w or built()
		if win then pcall(SecureHandlerSetFrameRef, win, "panel", p) end
		if WCTalkKey then SecureHandlerSetFrameRef(WCTalkKey, "panel", p) end
		wireCombatButtons(win, p)
	end)
end

local function inputState()
	local w, p = built(), panelFrame()
	local mouse, paused = WC.Mouse() or nil, captureActive() or nil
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
	if WC.ConvMenu and WC.ConvMenu.Open() then WC.ConvMenu.Close() end
	inputChanged()
end)
winKeysMod:On("BIND_CAPTURE", function(active)
	K.capturePaused = active and true or nil
	inputChanged()
end)
winKeysMod:On("COMBAT_CHANGED", function(inCombat)
	clearHeld()
	local w = built()
	if not w then return end
	if not inCombat then validateBindings(focusedRoot(w)) end
	if inCombat and not w.TabAvailable(w.currentTab or 1) then
		w.SelectTab(w.NextAvailableTab(w.currentTab or 1, 1))
	else
		w.UpdateTabCombat()
	end
	paintGlyphs()
	WC.FocusArt.Sync()
end)
winKeysMod:On("PANEL_READY", WK.PanelFightReady)
winKeysMod:On("PANEL_SLOTS_CHANGED", WK.PublishSlots)

-- The legend's prompts ({ key, words, hold }, Style.Legend) for whichever root is focused; empty in mouse mode.
function WK.KeyPrompts(w)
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
WC.Module("WindowMenu"):On("PAGE_MENU", function() WK.Menu() end)

-- Re-bind focus-loss hooks, EventRegistry callback, and glow states on live dev-load re-runs.
local existing = built()
if existing then WK.FightReady(existing) end
local existingPanel = panelFrame()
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
local legendTimed = WC.Perf.Wrap("Window legend", function(window, focused, menuOpen)
	if menuOpen and not focused then WC.ConvMenu.Close() end
	if not window.jobsLegend then
		local foot = WC.ChildFrame("Frame", window, true)
		foot:SetHeight(WC.Style.LEGEND.box)
		foot:SetPoint("RIGHT", window, "BOTTOMRIGHT", -37, K.footMid or 22)
		WC.MarkIgnored(foot)
		window.jobsLegend = { foot = foot, legend = WC.Style.Legend(foot, 0, 0) }
	end
	local parts = focused and not WC.Mouse() and not menuOpen and inOrder(WK.KeyPrompts(window)) or {}
	local legend = window.jobsLegend
	local meters = window.usageMeters
	local taken = meters and meters:IsShown() and ((K.footPad or 12) + meters:GetWidth() + 4) or WC.Style.HEAD_PAD + 6
	local room = window:GetWidth() - 37 - taken
	legend.foot:SetWidth(math.max(1, legend.legend:Set(parts, room)))
	legend.foot:SetShown(#parts > 0)
end)

-- Geometry and focus are events. Only the visible controller legend
-- needs a clock, for prompts whose words change while a key is held.
local function refreshLegend()
	local w = K.legendWindow
	local visible = w and w:IsVisible() and WC.PanelShown(w)
	local p = visible and panelFrame()
	local focus = visible and (WC.Mouse() and "mouse" or p and p:IsShown() and WC.IsFocused(p) and "panel" or WC.IsFocused(w) and "log")
	local menu = visible and WC.ConvMenu and WC.ConvMenu.Open()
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
	if w.usageMeters then WC.KeptHook(K, "meterSize", w.usageMeters, "OnSizeChanged", refreshLegend) end
	local menu = WC.ConvMenu and WC.ConvMenu.Frame and WC.ConvMenu.Frame()
	if menu then
		WC.KeptHook(K, "menuShow", menu, "OnShow", refreshLegend)
		WC.KeptHook(K, "menuHide", menu, "OnHide", refreshLegend)
	end
	refreshLegend()
end
if K.legendTimer then K.legendTimer:Cancel(); K.legendTimer = nil end
K.refreshLegend = refreshLegend
if K.legendWindow then WK.MountLegend(K.legendWindow, K.footMid, K.footPad) end
WC.Module("WindowLegend"):On("COMBAT_CHANGED", refreshLegend)
WC.Module("WindowLegend"):On("LEGEND_REFRESH", refreshLegend)

-- The focused page sends its hold duration, then nil on release or interruption.
WC.Module("LegendHold"):On("LEGEND_HOLD", function(seconds)
	local frame = built()
	local legend = frame and frame.jobsLegend
	if legend then legend.legend:Hold(seconds) end
end)
