-- ============================================================================
-- 1. REMOVED LEGACY SURFACE + CONTAINER-LEVEL MarkIgnored INVARIANT (F5, F6)
-- ============================================================================
for _, dead in ipairs({ "WCOverrideKeys", "WCWindowFightBinder", "WCWindowModeWatch",
	"WCPanelPress", "WCConvMenuPick", "WCToolCrossErrands", "WCToolHoldErrands",
	"WCJobsCancelKey", "WCWindowCross", "WCWindowFightCross" }) do
	assert(_G[dead] == nil, "legacy global must be deleted: " .. dead)
end
assert(#GamepadReticle.children == 0 and not GamepadReticle.isProtected, "zero Blizzard frame children")
assert(win.windowStop and FOCUSABLE_FRAMES[win.windowStop], "WCWindowStop must be MarkFocusable")
assert(win.cursorAnchor and not win.cursorAnchor:IsProtected(), "w.cursorAnchor must be unprotected")
for i, tab in ipairs(win.Tabs) do
	assert(IGNORED_FRAMES[tab] and not FOCUSABLE_FRAMES[tab], "tab " .. i .. " must be MarkIgnored, never MarkFocusable")
end
for _, child in ipairs({ win:GetChildren() }) do
	if child ~= win.windowStop and child ~= win.FrameGlow then
		assert(IGNORED_FRAMES[child], "direct child of WowCompanionLog must be MarkIgnored: " .. tostring(child.name or child.kind))
	end
end
-- Single always-shown WCWindowMouseClose (no [combat] visibility driver!)
assert(win.mouseClose and win.mouseClose:IsShown(), "WCWindowMouseClose must be shown out of combat too")
assert(not SIM_SECURITY.driven(win.mouseClose), "WCWindowMouseClose must not need a [combat] visibility state driver")
assert(not SIM_SECURITY.driven(_G.WCWinCross), "WCWinCross must not carry a redundant [combat] state driver")

-- ============================================================================
-- 2. SINGLE BINDING OWNER (w) + WCWindowState ON w.FrameGlow + /wc mousepreview (F1)
-- ============================================================================
assert(win.windowState == _G.WCWindowState and win.windowState:GetParent() == win.FrameGlow)
START_FOCUS(win)
tickWindowKeys(0.05)
assert(_G["_"] == nil, "WindowKeys OnUpdate must never write global `_`")
assert(COUNT_BINDINGS(win) == 11 and TOTAL_BINDINGS() == 11, "w must be the sole owner of all 11 keys")
assert(EFFECTIVE_BUTTON("PAD1") == "WCWinCross" and EFFECTIVE_BUTTON("PAD2") == "WCWinBack")
assert(COMPETING_OWNERS("PAD1") == 1 and COMPETING_OWNERS("PADDLEFT") == 1)

do
	tickWindowKeys(1)
	assert(not driver.repeatInput, "idle input driver still active")
	local timer=assert(WC.Kept("Window/Keys").legendTimer)
	local prompts, reads, calls = WC.WindowKeys.KeyPrompts, BIND_READS, 0
	WC.WindowKeys.KeyPrompts = function(w) calls = calls + 1 return prompts(w) end
	for i = 1, 600 do
		tickWindowKeys(1/60)
		if i%12==0 then timer:fire() end
	end
	WC.WindowKeys.KeyPrompts = prompts
	assert(BIND_READS == reads and calls > 1 and calls <= 50, "idle binding reads or prompt churn")
	ClearOverrideBindings(win)
	FIRE("UPDATE_BINDINGS")
	assert(COUNT_BINDINGS(win) == 11 and BIND_READS > reads)
	assert(PRESS_KEY("PADDDOWN", true) and driver.repeatInput and driver.runner:IsShown())
	tickWindowKeys(.05)
	assert(PRESS_KEY("PADDDOWN", false))
	tickWindowKeys(.05)
	assert(not driver.repeatInput)
end

-- /wc mousepreview ON -> clears overrides without calling w:EndFocus(); combat entry (Activating -> locked)
-- ends mousepreview BEFORE lockdown and restores all 11 bindings!
assert(WC.MousePreview(true))
assert(win.FrameGlow:IsShown(), "mousepreview must NOT hide FrameGlow / call EndFocus")
assert(COUNT_BINDINGS(win) == 0, "mousepreview ON must clear w overrides out of combat")
assert(win.windowState:GetAttribute("mouse") == true, "WCWindowState mouse attr must track mousepreview")
ENTER_COMBAT()
assert(WC.mousePreview == nil, "COMBAT_CHANGED(true) at Activating must turn mousepreview off")
assert(win.windowState:GetAttribute("mouse") == nil, "WCWindowState mouse attr must clear when mousepreview ends")
assert(COUNT_BINDINGS(win) == 11, "focused window must have all 11 bindings in combat after mousepreview ended at Activating!")
LEAVE_COMBAT()

-- Mouse mode out of combat -> Alt-Z twice in combat must NOT install bindings (WCWindowState mouse attr)!
SWITCH_TO_MOUSE_REAL()
assert(COUNT_BINDINGS(win) == 0 and win.windowState:GetAttribute("mouse") == true)
ENTER_COMBAT()
SIM_SECURE(function()
	for _ = 1, 2 do UIParent:Hide() UIParent:Show() end
end)
assert(COUNT_BINDINGS(win) == 0, "Mouse-mode Alt-Z in combat must keep 0 bindings via WCWindowState mouse attr!")
LEAVE_COMBAT()
SWITCH_TO_GAMEPAD_REAL()
assert(win.windowState:GetAttribute("mouse") == nil and COUNT_BINDINGS(win) == 0,
	"returning to gamepad while unfocused must clear mouse attr and keep 0 bindings until StartFocus")
START_FOCUS(win)
assert(COUNT_BINDINGS(win) == 11, "StartFocus after Mouse -> Gamepad must fire WCWindowState._onshow and bind all 11 keys")

-- Late PLAYER_REGEN_DISABLED + secure X close -> 0 bindings BEFORE combat ends!
ENTER_COMBAT_LATE(false)
assert(COUNT_BINDINGS(win) == 11, "zero binding swaps on combat entry!")
win.mouseClose:Click("LeftButton", true)
assert(not win:IsShown() and LOCKDOWN == true and TOTAL_BINDINGS() == 0,
	"secure X under late lockdown must clear all 11 bindings before combat ends!")
LEAVE_COMBAT()

-- ============================================================================
-- 3. WCWinCross: DOOR-DOWN -> ROW-1-MACRO-UP NON-MISFIRE + WCWinPress STACK (F3)
-- ============================================================================
win:Show()
START_FOCUS(win)
win.SelectTab("Errands")
tickWindowKeys(0.05)
-- Secure non-hold row runs inside WC.Press via /run WCWinPress() on release edge
errandsTool.chosen = "read"
errandsTool:Draw()
SECURE_ACT_COUNT = 0
LAST_MACRO_RAN = nil
assert(PRESS_KEY("PAD1", true))
assert(SECURE_ACT_COUNT == 0, "secure tap arms on down, executes on up")
assert(PRESS_KEY("PAD1", false))
assert(SECURE_ACT_COUNT == 1 and LAST_MACRO_RAN == "/run WCWinPress()", "WCWinPress must invoke WC.Press on up edge")
assert(_G.WCWinCross:GetAttribute("macrotext") == nil, "PostClick must clear macrotext")

-- Door-tap down opens macroSub whose row 1 is Target mob; matching up edge must NOT fire row 1's macro!
errandsTool.chosen = "door_to_macro"
errandsTool:Draw()
LAST_MACRO_RAN = nil
assert(PRESS_KEY("PAD1", true))
assert(errandsTool:Top().id == "macro_sub", "door opens immediately on down")
assert(PRESS_KEY("PAD1", false))
assert(LAST_MACRO_RAN == nil and _G.WCWinCross:GetAttribute("macrotext") == nil,
	"door-tap up edge misfired row 1 macro on newly opened page!")
-- Now a deliberate press+release on row 1 DOES fire the macro!
assert(PRESS_KEY("PAD1", true) and PRESS_KEY("PAD1", false))
assert(LAST_MACRO_RAN == "/targetexact Scorpid", "deliberate tap on macro row must fire macro")
errandsTool:Pop()

-- ============================================================================
-- 4. SETTINGS TAB ON p.pad + WCBindCapture + fact POINTER + STANDALONE Rows.lua (F4)
-- ============================================================================
assert(WC.RowPrompt == nil, "dead WC.RowPrompt must be removed")
assert(setIdx > 2, "Settings tab must sit after AddTab-inserted tabs (so pages[2] ~= settingsPage)")
win.SelectTab("Settings")
tickWindowKeys(0.05)
assert(WC.WindowKeys.PointerIdle() == false, "Settings tab must keep bronze pointer visible (for fact rows too)!")
assert(SmartNavigation.currentButton == win.windowStop, "Settings tab keeps SmartNavigation on WCWindowStop")
do
	local mouse, focused, pointer = WC.Mouse, WC.IsFocused, SmartNavigation.Pointer
	local tex = pointer.Icon.Cursor
	local function repaint(label, alpha)
		pointer:Show()
		assert(select(4, tex:GetVertexColor()) == alpha, label)
		pointer:SetPoint("CENTER")
		pointer:SetAlpha(1)
		tex:SetAlpha(1)
		assert(select(4, tex:GetVertexColor()) == alpha, label)
		tex:SetVertexColor(1, 1, 1, 1)
		assert(select(4, tex:GetVertexColor()) == alpha, label)
	end
	repaint("Settings", 1)
	WC.Mouse = function() return true end
	repaint("mouse", 0)
	WC.Mouse = mouse
	WC.IsFocused = function() return false end
	repaint("focus lost on Settings", 0)
	WC.IsFocused = focused
	repaint("focus restored", 1)
	WC.ConvMenu.Show({ { "Close", function() end } }, win)
	assert(select(4, tex:GetVertexColor()) == 0)
	repaint("More", 0)
	WC.ConvMenu.Close()
	assert(select(4, tex:GetVertexColor()) == 1)
	win.SelectTab("Chat")
	repaint("Chat", 0)
	win.SelectTab("Compendium")
	repaint("Compendium: Thrall", 0)
	win.SelectTab("Settings")
	repaint("back to Settings", 1)
end
-- Companion Rows.lua must ignore rows inside WowCompanionLog!
tickRows(0.1)
assert(COUNT_BINDINGS(_G.WCRowKeyOwner) == 0, "Rows.lua must never bind keys for Companion-hosted Settings")
-- Step through Settings rows with d-pad down -> moves win.cursorAnchor to each row AND keeps settingsPage.host (never stale pages[2].host!)
local prevPt = win.cursorAnchor.points[#win.cursorAnchor.points]
assert(PRESS_KEY("PADDDOWN", true) and PRESS_KEY("PADDDOWN", false))
assert(WC.Kept("SettingsPage").padHost == win.pages.Settings.host and win.pages.Settings.host ~= win.pages.Errands.host,
	"Settings pad.move must pass settingsPage.host, never stale pages[2].host!")
local nextPt = win.cursorAnchor.points[#win.cursorAnchor.points]
assert(nextPt and nextPt[2] ~= (prevPt and prevPt[2]), "PADDDOWN on Settings must move w.cursorAnchor to next row")
-- Verify DIRPADHORIZONTAL prompt and ConvMenu dropdown opening on adjustable Settings row
local sawHoriz, sawDropdown = false, false
for _ = 1, 20 do
	local prompts = win.pages.Settings.pad.prompts()
	for _, pr in ipairs(prompts) do
		if pr[1] == "DIRPADHORIZONTAL" then sawHoriz = true end
		if pr[1] == "PAD1" and pr[2] == "Open" and not sawDropdown then
			assert(PRESS_KEY("PAD1", true) and WC.ConvMenu.Open(), "Settings dropdown Cross must open ConvMenu")
			WC.ConvMenu.Close()
			sawDropdown = true
		end
	end
	if sawHoriz and sawDropdown then break end
	PRESS_KEY("PADDDOWN", true) PRESS_KEY("PADDDOWN", false)
end
assert(sawHoriz and sawDropdown, "Settings pad must supply DIRPADHORIZONTAL and open dropdown via ConvMenu!")

-- Switching Settings -> Chat out of combat must clear w.cursorAnchor back to win!
win.SelectTab("Chat")
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == win,
	"switching off Settings must clear w.cursorAnchor back to win!")
win.SelectTab("Settings")
tickWindowKeys(0.05)

-- Real WCBindCapture (CompanionSettings.lua) clears w overrides out of combat AND ends on COMBAT_CHANGED(true)
-- at Activating (before lockdown) so focused combat entry restores all 11 bindings!
local talkBtn
for _, r in ipairs(WC.Kept("SettingsPage").rows or {}) do
	if r.row and r.row.key == "talk" and r.row.onClick then talkBtn = r.row break end
end
assert(talkBtn, "CompanionSettings talk bind row must exist")
talkBtn.onClick()
assert(_G.WCBindCapture:IsShown() and COUNT_BINDINGS(win) == 0,
	"WCBindCapture must clear w overrides so L1/R1/PAD1-4/D-pad capture cleanly")
assert(win.windowState:GetAttribute("paused") == true, "WCWindowState paused attr must track WCBindCapture")
ENTER_COMBAT()
assert(not _G.WCBindCapture:IsShown(), "COMBAT_CHANGED(true) at Activating must cancel WCBindCapture")
assert(win.windowState:GetAttribute("paused") == nil, "WCWindowState paused attr must clear when capture ends")
assert(COUNT_BINDINGS(win) == 11, "cancelling WCBindCapture at Activating must restore all 11 bindings in combat!")
assert(win:GetAttribute("tab") == "Chat", "combat entry must switch off Settings to Chat")
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == win,
	"combat entry off Settings must clear w.cursorAnchor back to win!")
LEAVE_COMBAT()
win.SelectTab("Settings")
tickWindowKeys(0.05)

-- Standalone WowCompanionSettings: Rows.lua binds WCRowKeyOwner and clears securely on late combat!
WC.SettingsPage.Toggle(true)
local standalone = _G.WowCompanionSettings
assert(standalone and standalone:IsShown())
local sRow
assert(rowsK.mounted == WC.Kept("SettingsPage").rows)
for _, entry in ipairs(rowsK.mounted) do
	local r = entry.frame
	if r and r.rowStep and r:IsVisible() then sRow = r break end
end
assert(sRow, "standalone Settings must have visible RowStop row")
sRow.highlightLocked = true
tickRows(0.1)
assert(_G.WCRowKeyOwner and COUNT_BINDINGS(_G.WCRowKeyOwner) == 2, "standalone Settings must bind PADDLEFT/PADDRIGHT on WCRowKeyOwner")
ENTER_COMBAT_LATE(true)
assert(COUNT_BINDINGS(_G.WCRowKeyOwner) == 0, "WCRowKeyOwner must clear securely on late [combat] driver!")
sRow.highlightLocked = false
LEAVE_COMBAT()
WC.SettingsPage.Toggle(false)

-- Re-attach SettingsPage to Companion and verify late combat entry off Settings keeps WCWindowStop clean!
win.SelectTab("Settings")
tickWindowKeys(0.05)
ENTER_COMBAT_LATE(true)
assert(win:GetAttribute("tab") == "Chat", "late combat entry must switch off Settings to Chat")
assert(SmartNavigation.currentButton == win.windowStop and win.windowStop:IsVisible(),
	"SmartNavigation.currentButton stays on visible WCWindowStop across late combat entry!")
assert(win.Tabs[setIdx]:GetAlpha() == WC.Style.DIM_ALPHA, "disabled Settings tab reuses WC.Style.DIM_ALPHA")
assert(WC.WindowKeys.PointerIdle() == true, "Chat tab hides bronze pointer")
do
	local focused = WC.IsFocused
	WC.IsFocused = function() return false end
	WC.FocusArt.Sync()
	assert(WC.WindowKeys.PointerIdle() and select(4,SmartNavigation.Pointer.Icon.Cursor:GetVertexColor()) == 0)
	WC.IsFocused = focused
end
-- R1 from Chat in combat -> Errands, still on WCWindowStop
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win:GetAttribute("tab") == "Errands" and SmartNavigation.currentButton == win.windowStop)

-- ============================================================================
-- 5. ALT-Z IN COMBAT: BOTH UIPanel (ShowUIPanel -> CloseAllWindows) & WCTalkKey PATHS
-- ============================================================================
local errSpotBefore = win.cursorAnchor.points[#win.cursorAnchor.points][2]
assert(errSpotBefore and errSpotBefore ~= win, "Errands must anchor win.cursorAnchor to its spot")

-- Path A: Window opened out of combat via ShowUIPanel (GetUIPanel("left") == win) -> combat -> Alt-Z twice.
-- Blizzard_Game/Shared/Game.lua:91-93 calls CloseAllWindows() on UI.TopLevelParentShown securely in combat,
-- hiding win cleanly with 0 trapped bindings while preserving active tab & cursorAnchor; WCTalkKey reopens it!
LEAVE_COMBAT()
WC.ShowPanel(win)
START_FOCUS(win)
win.SelectTab("Errands")
assert(UI_PANEL_LEFT == win and COUNT_BINDINGS(win) == 11)
ENTER_COMBAT()
SIM_SECURE(function()
	UIParent:Hide()
	assert(COUNT_BINDINGS(win) == 0, "Alt-Z #1 UIParent:Hide must clear all 11 bindings")
	UIParent:Show() -- fires UI.TopLevelParentShown -> CloseAllWindows() -> HideUIPanel(win)
end)
assert(not win:IsShown() and UI_PANEL_LEFT == nil and COUNT_BINDINGS(win) == 0,
	"Alt-Z #2 on ShowUIPanel-opened window closes cleanly via Blizzard CloseAllWindows with 0 bindings!")
assert(win:GetAttribute("tab") == "Errands" and win.cursorAnchor.points[#win.cursorAnchor.points][2] == errSpotBefore,
	"CloseAllWindows on Alt-Z #2 must preserve active tab and cursorAnchor for reopen!")
-- Reopen in combat via WCTalkKey (Minus tap: ticks < 2 -> window:Show(), bypassing ShowUIPanel)
SIM_SECURE(function()
	_G.WCTalkKey:Click("LeftButton", true)
	_G.WCTalkKey:Click("LeftButton", false)
end)
assert(win:IsShown() and UI_PANEL_LEFT == nil, "WCTalkKey Minus tap must reopen win in combat")
START_FOCUS(win) -- Blizzard GamepadBaseDialog_OnShow -> FrameShown -> StartFocus
assert(COUNT_BINDINGS(win) == 11 and win:GetAttribute("tab") == "Errands",
	"reopened win must restore all 11 bindings on the same Errands tab!")
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == errSpotBefore,
	"reopened win must keep cursorAnchor on Errands spot!")

-- Path B: Window opened via WCTalkKey in combat (UI_PANEL_LEFT == nil, as in Check 0) -> 5x Alt-Z rapid flicker.
-- CloseAllWindows has no left panel to hide, so win stays shown and recovers all 11 bindings cleanly!
SIM_SECURE(function()
	for _ = 1, 5 do
		UIParent:Hide()
		assert(COUNT_BINDINGS(win) == 0, "Alt-Z UIParent:Hide must clear bindings")
		UIParent:Show()
	end
end)
assert(win:IsShown() and COUNT_BINDINGS(win) == 11, "Alt-Z flicker recovery must restore all 11 bindings")
assert(win:GetAttribute("tab") == "Errands", "Alt-Z flicker must preserve active tab")
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == errSpotBefore,
	"Alt-Z flicker must not clobber win.cursorAnchor!")

-- ============================================================================
-- 6. FIGHT EXIT WITH OPEN ConvMenu IN BOTH ORDERS + SYNCHRONOUS FOCUS LOSS (F2)
-- ============================================================================
-- Order A: regen fires BEFORE driver's "free" update
errandsTool.chosen = "read"
errandsTool:Draw()
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
LOCKDOWN = false
RESTRICTED[Enum.AddOnRestrictionType.Combat] = false
FIRE("PLAYER_REGEN_ENABLED")
FIRE("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Inactive)
SIM_SECURITY.combat()
local function settleWindowKeys()
    local prev
    for _ = 1, 60 do
        tickWindowKeys(0.05)
        local sig = table.concat({ COUNT_BINDINGS(win), tostring(EFFECTIVE_BUTTON("PAD1")), tostring(EFFECTIVE_BUTTON("PAD2")), tostring(WC.ConvMenu.Open()) }, ":")
        if sig == prev then return end
        prev = sig
    end
    error("window keys did not settle within 60 frames")
end
settleWindowKeys()
assert(COUNT_BINDINGS(win) == 11 and EFFECTIVE_BUTTON("PAD1") == "WCWinCross" and EFFECTIVE_BUTTON("PAD2") == "WCWinBack")
WC.ConvMenu.Close()

-- Order B: driver before regen
ENTER_COMBAT()
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
LEAVE_COMBAT()
settleWindowKeys()
assert(COUNT_BINDINGS(win) == 11 and EFFECTIVE_BUTTON("PAD1") == "WCWinCross")
WC.ConvMenu.Close()

-- Synchronous focus loss cancels Remove-errand hold in combat with ZERO OnUpdate ticks!
ENTER_COMBAT()
REMOVED_ERRAND = 0
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
assert(PRESS_KEY("PAD1", true))
NOW = NOW + 0.9
END_FOCUS(win)
assert(COUNT_BINDINGS(win) == 0 and not WC.ConvMenu.Open(), "EndFocus must clear bindings and close ConvMenu synchronously")
START_FOCUS(win)
assert(PRESS_KEY("PAD1", false))
assert(REMOVED_ERRAND == 0, "interrupted Remove-errand hold completed after immediate refocus!")
-- Uninterrupted Remove-errand hold works in combat via WCWinCross!
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
assert(PRESS_KEY("PAD1", true))
NOW = NOW + 0.9
assert(PRESS_KEY("PAD1", false))
assert(REMOVED_ERRAND == 1 and not WC.ConvMenu.Open(), "uninterrupted Remove-errand hold must work in combat")

-- ============================================================================
-- 7. ANCHOR OWNERSHIP, LATE DRAG/RESIZE, LATE AddTab, ItemView, Panel, Copy, Mouse
-- ============================================================================
ANCHOR_CALLS = {}
win.Tabs[cntIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Counter")
assert(#ANCHOR_CALLS == 0, "combat tab switch must not call wrapped SmartNavigation SetCursorAnchor")
local cntSpot = win.cursorAnchor.points[#win.cursorAnchor.points][2]
assert(cntSpot and cntSpot ~= errSpotBefore and cntSpot ~= win, "Errands -> Counter must move win.cursorAnchor to Counter")
win.Tabs[chatIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Chat")
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == win, "Counter -> Chat resets win.cursorAnchor to win")

-- Late AddTab under lockdown defers and materializes parentless after regen
local refusedBefore = #SIM_REFUSED
local lateRan = false
WC.Window.AddTab("LateTab", function() lateRan = true end, { combat = true })
assert(#SIM_REFUSED == refusedBefore and not lateRan)
CHECK_LATE_TAB_PARENTED = true
LEAVE_COMBAT()
CHECK_LATE_TAB_PARENTED = false
assert(lateRan, "deferred late AddTab must materialize after combat")
chatIdx = tabByName("Chat")
errIdx = tabByName("Errands")

-- Late drag & resize recovery
win.TitleContainer.scripts.OnDragStart(win.TitleContainer)
assert(win.moving == true)
ENTER_COMBAT_LATE(true)
win.TitleContainer.scripts.OnDragStop(win.TitleContainer)
assert(win.moving == true)
LEAVE_COMBAT()
assert(win.moving == false, "late drag must finish StopMovingOrSizing at regen")

win.grip.scripts.OnMouseDown(win.grip)
assert(win.sizing == true)
ENTER_COMBAT_LATE(true)
win.grip.scripts.OnMouseUp(win.grip)
assert(win.sizing == true)
LEAVE_COMBAT()
assert(win.sizing == false, "late resize must finish StopMovingOrSizing at regen")

-- ItemView pre-build
ENTER_COMBAT()
assert(not WC.ItemView.Ready() and WowCompanion_ShowItem("|Hitem:8170|h[Rugged Leather]|h") == false)
LEAVE_COMBAT()
assert(WC.ItemView.Prepare() and WC.ItemView.Ready())
ENTER_COMBAT()
assert(WowCompanion_ShowItem("|Hitem:8170|h[Rugged Leather]|h") == true)
LEAVE_COMBAT()

-- Panel real Blizzard two-pane focus (WowCompanionLog + WowCompanionPanel, L2/R2, passive arrival,
-- combat hold-cancel across L2/R2, WCTalkKey toggling both, L1/R1 Chat <-> Compendium in combat, Alt-Z)
START_FOCUS(win)
win.SelectTab("Chat")
WC.Link.Dispatch({kind="panel", slot="", rev=1, page=1, job=0, writer=0, body={
	title = "Three Rows",
	sections = {
		{ kind = "list", label = "Items", entries = {
			{ label = "First row", to = "settings" },
			{ label = "Second row", to = "item:14047" },
			{ label = "Third row", to = "item:4306" },
		} },
	},
}}, "Mail.state", "panel")
do
	local layouts, draws = 0, 0
	local layout, build = WC.Window.LayoutRoom, WC.PanelBuild.Build
	WC.Window.LayoutRoom = function(...) layouts = layouts+1 return layout(...) end
	WC.PanelBuild.Build = function(...) draws = draws+1 return build(...) end
	win.SelectTab("Chat")
	assert(layouts==1 and draws==1, ("Chat selection laid out %d times and built %d documents"):format(layouts,draws))
	WC.Window.LayoutRoom, WC.PanelBuild.Build = layout, build
end
local pRoot = _G.WowCompanionPanel
assert(pRoot and pRoot:GetParent() == UIParent and pRoot:IsProtected(), "WowCompanionPanel must be a protected UIParent sibling")
assert(pRoot.panelStop and FOCUSABLE_FRAMES[pRoot.panelStop], "WCPanelStop must be MarkFocusable")
assert(pRoot.panelState == _G.WCPanelState and pRoot.panelState:GetParent() == pRoot.FrameGlow)
-- Passive arrival: new panel stays on Chat!
assert(pRoot:IsShown(), "WowCompanionPanel must show beside focused Chat")
assert(win.LeftJumpHint.points[1][5] == WC.Window.FOOT_MID and WC.Window.FOOT_MID >= 16)
assert(GamepadMode.FrameControlsManager.focusedFrame == win, "New panel must keep focus on Chat (passive arrival)")
assert(win.FrameGlow:IsShown() and not pRoot.FrameGlow:IsShown(), "Chat glows, Panel does not on passive arrival")
assert(not WC.Panel.Focused() and not WC.Panel.Chosen(), "No row lit in Panel while Chat holds focus")
assert(WC.Pages.ShowTab("Settings"))
assert(not pRoot:IsShown() and win:GetAttribute("panelWant"))
ENTER_COMBAT_LATE(true)
assert(win:GetAttribute("tab") == "Chat" and pRoot:IsShown() and WC.Kept("Panels/Panel").ui.panel:IsVisible())
assert(GamepadMode.FrameControlsManager.focusedFrame == win and win.FrameGlow:IsShown())
win.Tabs[chatIdx]:Click("LeftButton", false)
assert(pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win and win.FrameGlow:IsShown(),
	"late entry from Settings must restore the requested panel beside focused Chat")
LEAVE_COMBAT()
-- Chat Cross is freed (does NOT enter panel!)
assert(PRESS_KEY("PAD1", true) and GamepadMode.FrameControlsManager.focusedFrame == win and not WC.Panel.Focused())
assert(PRESS_KEY("PAD1", false))
-- Enter combat with BOTH Log and Panel registered & shown; R2 jumps focus to Panel in combat!
ENTER_COMBAT()
assert(GamepadMode.FrameControlsManager:FocusNextFrame(), "R2 must move focus from Log to Panel in combat")
assert(GamepadMode.FrameControlsManager.focusedFrame == pRoot and pRoot.FrameGlow:IsShown() and not win.FrameGlow:IsShown())
assert(COUNT_BINDINGS(pRoot) == 11 and COUNT_BINDINGS(win) == 0, "WCPanelState binds 11 keys on Panel, WCWindowState clears Log")
assert(WC.Panel.Focused() and WC.Panel.Chosen().name == "First row")
assert(PRESS_KEY("PADDDOWN", true) and WC.Panel.Chosen().name == "Second row")
tickWindowKeys(0.35)
assert(WC.Panel.Chosen().name == "Third row", "held Down must repeat smoothly across redraws")
-- L2 back to Log mid-hold must cancel held Down repeat synchronously!
assert(GamepadMode.FrameControlsManager:FocusPreviousFrame(), "L2 must return focus from Panel to Log in combat")
assert(GamepadMode.FrameControlsManager.focusedFrame == win and win.FrameGlow:IsShown() and not pRoot.FrameGlow:IsShown())
assert(COUNT_BINDINGS(win) == 11 and COUNT_BINDINGS(pRoot) == 0)
tickWindowKeys(0.35)
assert(not WC.Panel.Focused(), "Panel must lose focus on L2")
assert(PRESS_KEY("PADDDOWN", false))
-- R2 back to Panel: Circle at Panel root in combat must NOT close Panel or Companion!
assert(GamepadMode.FrameControlsManager:FocusNextFrame() and WC.Panel.Focused())
assert(PRESS_KEY("PAD2", true) and pRoot:IsShown() and win:IsShown(), "Circle at Panel root in combat must be a no-op")
-- Both shoulders and tab clicks hide and restore the same protected panel.
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win:GetAttribute("tab") ~= "Chat" and not pRoot:IsShown(), "Leaving Chat in combat must hide Panel cleanly")
assert(GamepadMode.FrameControlsManager.focusedFrame == win and #GamepadMode.FrameControlsManager.shownFrames == 1)
assert(PRESS_KEY("PADLSHOULDER", true) and PRESS_KEY("PADLSHOULDER", false))
assert(win:GetAttribute("tab") == "Chat" and pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win and win.FrameGlow:IsShown(),
	"Returning to Chat in combat must restore Panel passively while Chat keeps focus")
win.Tabs[errIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Errands" and not pRoot:IsShown())
win.Tabs[chatIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Chat" and pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win)
-- D-pad Left/Right conversation switch in combat hides Panel on a slot without one and re-shows passively on a slot with one!
local panelUI = WC.Kept("Panels/Panel").ui
assert(WowCompanion_ViewSlot() == "" and pRoot:IsShown() and panelUI.spineHost:IsShown())
assert(PRESS_KEY("PADDRIGHT", true) and PRESS_KEY("PADDRIGHT", false))
assert(WowCompanion_ViewSlot() == "l1" and not pRoot:IsShown() and not panelUI.spineHost:IsShown(),
	"D-pad Right in combat to conversation without panel must immediately hide WowCompanionPanel and spine")
assert(#GamepadMode.FrameControlsManager.shownFrames == 1 and GamepadMode.FrameControlsManager.focusedFrame == win,
	"Hiding Panel on conversation switch in combat must keep Log focused with 0 ghost frames")
-- Minus tap after switching to a no-panel conversation in combat must NOT reopen the old conversation's Panel!
WCTalkKey:Click("LeftButton", true) WCTalkKey:Click("LeftButton", false)
assert(not win:IsShown() and not pRoot:IsShown())
WCTalkKey:Click("LeftButton", true) WCTalkKey:Click("LeftButton", false)
assert(win:IsShown() and not pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win,
	"Minus reopen in combat on no-panel conversation must keep Panel hidden")
-- D-pad Left back to Main ("") re-shows Panel passively while Chat keeps focus (so another D-pad would keep stepping conversations)!
assert(PRESS_KEY("PADDLEFT", true) and PRESS_KEY("PADDLEFT", false))
assert(WowCompanion_ViewSlot() == "" and pRoot:IsShown() and panelUI.spineHost:IsShown(),
	"D-pad Left in combat back to conversation with panel must immediately re-show WowCompanionPanel and spine")
assert(GamepadMode.FrameControlsManager.focusedFrame == win and win.FrameGlow:IsShown() and not pRoot.FrameGlow:IsShown(),
	"Re-showing Panel on conversation switch in combat must keep focus on Chat, not steal it")
-- ConvMenu open on Chat in combat: D-pad Right closes ConvMenu without hiding Panel or drifting convIdx!
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
assert(PRESS_KEY("PADDRIGHT", true) and PRESS_KEY("PADDRIGHT", false))
assert(not WC.ConvMenu.Open() and WowCompanion_ViewSlot() == "" and pRoot:IsShown(),
	"D-pad Right while ConvMenu is open in combat must close ConvMenu without switching conversations or hiding Panel")
-- Minus tap (WCTalkKey) in combat closes BOTH Log and Panel (#shownFrames == 0, 0 bindings) and reopens Log focused!
WCTalkKey:Click("LeftButton", true) WCTalkKey:Click("LeftButton", false)
assert(not win:IsShown() and not pRoot:IsShown() and #GamepadMode.FrameControlsManager.shownFrames == 0 and TOTAL_BINDINGS() == 0,
	"Minus tap in combat must close both Log and Panel cleanly with 0 ghost frames and 0 bindings")
WCTalkKey:Click("LeftButton", true) WCTalkKey:Click("LeftButton", false)
assert(win:IsShown() and pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win,
	"Minus reopen in combat must show Panel then Log so Chat gets focus")
-- Triangle on Chat opens Chat More drawer: Panels works in combat while panel is open, and
-- no Copy last message / Links / Close panel clutter lives on Chat More!
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
local panelsEntry, convEntry, tabsEntry, startOverEntry
for _, e in ipairs(_G.WCConvMenu.list or {}) do
	assert(e[1] ~= "Copy last message" and e[1] ~= "Close panel" and e[1] ~= "New conversation",
		"Unexpected retired entry on Chat More: " .. tostring(e[1]))
	if e[1] == "Panels" then panelsEntry = e end
	if e[1] == "Conversation" then convEntry = e end
	if e[1] == "Tabs" then tabsEntry = e end
	if e[1] == "Hold to start over" then startOverEntry = e end
end
assert(panelsEntry and WC.CombatOff(panelsEntry) == nil, "Panels must remain available in combat while panel is already open")
assert(convEntry and convEntry.sub == true, "Conversation submenu must be on Chat More")
assert(tabsEntry and tabsEntry.sub == true, "Tabs submenu must be on Chat More")
assert(startOverEntry and startOverEntry.hold == WC.HOLD, "Hold to start over must live on Chat More front page")
assert(PRESS_KEY("PAD2", true) and not WC.ConvMenu.Open())
-- Mouse mode in combat: clicking another conversation hides ui.panel + spine immediately!
SWITCH_TO_MOUSE_REAL()
WowCompanion_SetConversation("l1")
assert(not panelUI.panel:IsShown() and not panelUI.spineHost:IsShown(),
	"Mouse conversation switch in combat must hide panel content and spine immediately")
WowCompanion_SetConversation("")
assert(panelUI.panel:IsShown() and panelUI.spineHost:IsShown(),
	"Mouse conversation switch back in combat must re-show panel content and spine")
SWITCH_TO_GAMEPAD_REAL()
GamepadMode.FrameControlsManager.shownFrames = { win, pRoot }
START_FOCUS(win)
LEAVE_COMBAT()
-- Out of combat: Circle at Panel root shows "Close panel" legend, closes the panel (NOT the Companion window),
-- and returns focus cleanly to Chat! Then Circle on Chat closes the Companion window!
assert(GamepadMode.FrameControlsManager:FocusNextFrame() and WC.Panel.Focused())
local rootPrompts, pad2Label = WC.WindowKeys.KeyPrompts(win), nil
for _, pr in ipairs(rootPrompts) do
	if pr[1] == "PAD2" then pad2Label = pr[2] end
end
assert(pad2Label == "Close panel", "Circle legend at panel root must say 'Close panel', got " .. tostring(pad2Label))
assert(PRESS_KEY("PAD2", true) and win:IsShown() and not pRoot:IsShown())
assert(not WC.Panel.IsOpen() and WC.IsFocused(win) and GamepadMode.FrameControlsManager.focusedFrame == win
	and #GamepadMode.FrameControlsManager.shownFrames == 1,
	"Circle at Panel root out of combat must close the panel and return focus to Chat")
-- Circle on Chat still closes the Companion window!
assert(PRESS_KEY("PAD2", true) and not win:IsShown() and not pRoot:IsShown()
	and #GamepadMode.FrameControlsManager.shownFrames == 0 and TOTAL_BINDINGS() == 0,
	"Circle on Chat out of combat must close the Companion window cleanly")
-- Reopen with an open panel: let the native dialog show callbacks choose focus. Forcing START_FOCUS(win)
-- here would hide a takeover by the restored side panel.
WC.ShowPanel(win)
WC.Link.Dispatch({kind="panel", slot="", rev=2, page=2, job=0, writer=0, body={ title = "Restored", sections = { { kind = "facts", rows = { { kind = "count", label = "R", n = 1 } } } } }}, "Mail.state", "panel")
assert(pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win)
assert(GamepadMode.FrameControlsManager:FocusNextFrame() and WC.Panel.Focused())
WC.HidePanel(win)
for _, closedFrom in ipairs({ pRoot, win }) do
	local m, watch = GamepadMode.FrameControlsManager, {}
	EventRegistry:RegisterCallback("Gamepad.RefreshFrameFocus", function()
		if m.focusedFrame == pRoot then watch.tookFocus = true end
	end, watch)
	WC.ShowPanel(win)
	tickWindowKeys(1.0)
	EventRegistry:UnregisterCallback("Gamepad.RefreshFrameFocus", watch)
	assert(not watch.tookFocus, "Restored panel took focus when reopening from " .. closedFrom.name)
	assert(win:IsShown() and pRoot:IsShown() and m.focusedFrame == win,
		"Reopening from " .. closedFrom.name .. " must restore the panel passively beside Chat")
	assert(#m.shownFrames == 2 and m:FocusNextFrame() and WC.Panel.Focused())
	assert(m:FocusPreviousFrame() and WC.IsFocused(win))
	if closedFrom == pRoot then WC.HidePanel(win) end
end
WC.Panel.Close()
assert(not pRoot:IsShown() and not WC.Panel.IsOpen())
-- Passive arrival when world/gameplay owns focus (isUIFocused == false) must NEVER steal focus!
END_FOCUS(win)
GamepadMode.FrameControlsManager.shownFrames = { win }
WC.Link.Dispatch({kind="panel", slot="", rev=3, page=3, job=0, writer=0, body={ title = "Quiet Arrival", sections = { { kind = "facts", rows = { { kind = "count", label = "N", n = 1 } } } } }}, "Mail.state", "panel")
assert(WC.Panel.IsOpen() and not pRoot:IsShown() and not GamepadMode.FrameControlsManager.isUIFocused,
	"New panel while world has focus must NOT show or steal UI focus from gameplay")
-- Focusing Log then shows Panel beside it while keeping Log focused!
START_FOCUS(win)
assert(pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win,
	"Focusing Log must show waiting Panel passively while keeping Log focused")
-- Shared Companion fade: BOTH panes stay at 1.0 whenever either holds focus, and fade together to 0.55 only when neither does!
tickWindowKeys(1.0)
assert(math.abs(win:GetAlpha() - 1.0) < 0.02 and math.abs(pRoot:GetAlpha() - 1.0) < 0.02,
	("Chat focused must keep BOTH panes at 1.0: win=%.2f panel=%.2f"):format(win:GetAlpha(), pRoot:GetAlpha()))
assert(GamepadMode.FrameControlsManager:FocusNextFrame() and WC.Panel.Focused())
tickWindowKeys(1.0)
assert(math.abs(win:GetAlpha() - 1.0) < 0.02 and math.abs(pRoot:GetAlpha() - 1.0) < 0.02,
	("Panel focused must keep BOTH panes at 1.0: win=%.2f panel=%.2f"):format(win:GetAlpha(), pRoot:GetAlpha()))
END_FOCUS(pRoot)
for i=1,12 do
	tickWindowKeys(1/120)
	local k=5.83/.12*i/120
	local want=.55+.45*(1+k)*math.exp(-k)
	assert(math.abs(win:GetAlpha()-want)<1e-6 and win:GetAlpha()==pRoot:GetAlpha())
	assert(not driver.repeatInput and not WC.Kept("Window/Keys").legendTimer)
end
tickWindowKeys(1.0)
assert(math.abs(win:GetAlpha() - 0.55) < 0.02 and math.abs(pRoot:GetAlpha() - 0.55) < 0.02,
	("Unfocused Companion must fade BOTH panes to 0.55: win=%.2f panel=%.2f"):format(win:GetAlpha(), pRoot:GetAlpha()))
-- Alt-Z Path A (opened via ShowUIPanel out of combat -> combat -> Alt-Z twice) hides BOTH Log and Panel!
ShowUIPanel(win)
START_FOCUS(win)
assert(pRoot:IsShown())
ENTER_COMBAT()
SIM_SECURE(function()
	UIParent:Hide()
	UIParent:Show()
end)
assert(not win:IsShown() and not pRoot:IsShown() and #GamepadMode.FrameControlsManager.shownFrames == 0 and TOTAL_BINDINGS() == 0,
	"Alt-Z Path A CloseAllWindows in combat must hide BOTH Log and Panel with 0 ghost frames and 0 bindings")
-- The key opens the siblings outside the panel manager. Both dialogs report OnShow again
-- when UIParent returns. The last one shown gets the bindings.
WCTalkKey:Click("LeftButton", true) WCTalkKey:Click("LeftButton", false)
assert(win:IsShown() and pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win and COUNT_BINDINGS(win) == 11)
SIM_SECURE(function()
	UIParent:Hide()
	assert(win:IsShown() and pRoot:IsShown(), "UIParent:Hide flicker must NOT permanently hide Panel")
	assert(TOTAL_BINDINGS() == 0)
	UIParent:Show()
end)
assert(win:IsShown() and pRoot:IsShown() and WC.Panel.Focused())
assert(COUNT_BINDINGS(pRoot) == 11 and TOTAL_BINDINGS() == 11)
assert(GamepadMode.FrameControlsManager:FocusPreviousFrame() and WC.IsFocused(win))
assert(COUNT_BINDINGS(win) == 11 and TOTAL_BINDINGS() == 11)
LEAVE_COMBAT()
WC.Panel.Close()
assert(not pRoot:IsShown())
-- Closed panel with saved history: Chat More offers ONE flat "Panels" entry (dimmed in combat when closed)!
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
local flatPanels
for _, e in ipairs(_G.WCConvMenu.list or {}) do
	assert(not e[1]:find("^Panel %(") and not e[1]:find("^Open panel") and e[1] ~= "Close panel",
		"Chat More must not show legacy shape-shifting panel entries: " .. tostring(e[1]))
	if e[1] == "Panels" then flatPanels = e end
end
assert(flatPanels and not flatPanels.sub and flatPanels.noCombat == true,
	"Chat More must offer one flat Panels item with noCombat=true when panel is closed")
ENTER_COMBAT()
assert(WC.CombatOff(flatPanels) == "Fight", "Flat Panels must dim with Fight in combat when panel is closed")
LEAVE_COMBAT()
WC.ConvMenu.Close()
flatPanels[2]()
assert(WC.Panel.IsOpen() and pRoot:IsShown() and WC.Panel.Focused(),
	"Panels from Chat More when closed must open and focus the Panels picker")
-- Opened from closed: Panels is at root depth 1, NO row is tagged Current, and Circle closes straight back to Chat!
local panelK = WC.Kept("Panels/Panel")
assert(panelK.nav:Depth() == 1 and panelK.built.title == "Panels")
for _, it in ipairs(panelK.built.items) do
	assert(it.detail ~= "Current", "Closed panel must not tag any Panels row as Current")
end
assert(PRESS_KEY("PAD2", true) and not pRoot:IsShown() and not WC.Panel.IsOpen() and WC.IsFocused(win),
	"Circle at Panels picker root must close back to Chat")
-- Pick a panel from Panels, then open Panels while open: depth 2 with active row tagged Current, Circle pops back!
flatPanels[2]()
assert(PRESS_KEY("PAD1", true) and PRESS_KEY("PAD1", false))
assert(WC.Panel.IsOpen() and panelK.nav:Depth() == 1 and panelK.built.title == "Quiet Arrival")
WC.Panel.OpenHistory()
assert(panelK.nav:Depth() == 2 and panelK.built.title == "Panels")
local currentCount = 0
for _, it in ipairs(panelK.built.items) do
	if it.detail == "Current" then currentCount = currentCount + 1 end
end
assert(currentCount == 1, "Panels opened while a panel is open must tag the active panel as Current")
assert(PRESS_KEY("PAD2", true) and panelK.nav:Depth() == 1 and panelK.built.title == "Quiet Arrival",
	"Circle in Panels pushed over an open panel must pop back to the open panel")
WC.Panel.Close()
assert(not pRoot:IsShown())

-- ToolPage non-secure hold row AND door navigation both work in combat (ToolPage:PadActive allows combat)!
ENTER_COMBAT()
win.Tabs[errIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Errands")
errandsTool.chosen = "door_to_macro"
errandsTool:Draw()
LAST_MACRO_RAN = nil
assert(PRESS_KEY("PAD1", true) and errandsTool:Top().id == "macro_sub", "ToolPage door must open on PAD1 in combat")
assert(PRESS_KEY("PAD1", false) and LAST_MACRO_RAN == nil)
assert(PRESS_KEY("PAD2", true) and errandsTool:Top().id == "front", "ToolPage Circle must pop back in combat")
errandsTool.chosen = "nonsec_hold"
errandsTool:Draw()
NONSEC_HOLD_RAN = 0
assert(PRESS_KEY("PAD1", true))
NOW = NOW + 0.7
assert(PRESS_KEY("PAD1", false))
assert(NONSEC_HOLD_RAN == 1, "non-secure ToolPage hold row must execute on completed hold in combat")
errandsTool.chosen = errandsTool.items[1].ident
LEAVE_COMBAT()

-- Mouse Remove errand in combat drawer has NO hold; Controller -> Mouse -> Controller in combat
-- clears all 11 bindings when closing w via secure X while still in combat (Option A contract).
ENTER_COMBAT()
SWITCH_TO_MOUSE_REAL()
win.Tabs[errIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Errands")
errandsTool:Draw()
MENU_UTIL_CALLS = 0
local readRow = errandsTool.list:RowOf(errandsTool.items[1].ident)
errandsTool:VerbMenu(readRow.entry, readRow)
assert(MENU_UTIL_CALLS == 0 and WC.ConvMenu.Open())
local rmEntry
for _, e in ipairs(_G.WCConvMenu.list) do
	if e[1] == "Remove errand" then rmEntry = e end
end
assert(rmEntry and rmEntry.hold == nil, "mouse Remove errand in combat drawer must NOT use a hold")
WC.ConvMenu.Close()
SWITCH_TO_GAMEPAD_REAL()
win.mouseClose:Click("LeftButton", true)
assert(not win:IsShown() and COUNT_BINDINGS(win) == 0, "secure X after mid-fight Mkb->Gamepad must clear all bindings in combat")
LEAVE_COMBAT()
win:Show()
START_FOCUS(win)

-- Stationary secure buttons keep a press. A move invalidates it before release.
do
	assert(WC.MousePreview(true))
	local v, marker = CreateFrame("Frame"), CreateFrame("Button")
	local page = {}
	local tool = {Top=function() return page end}
	WC.RowPressSurface(tool, marker, {secure=true, label="Go"}, v)
	local b = marker.surface
	local function press() for _, down in ipairs(b.hooks.OnMouseDown) do down(b, "LeftButton") end end
	-- the surface keeps its press privately: Disarm says what was armed
	press()
	local concat = table.concat
	table.concat = error
	for i=1,600 do b:Position() end
	table.concat = concat
	assert(b:Disarm())
	press()
	marker.left = marker.left + 1
	b:Position()
	assert(not b:Disarm())
	assert(WC.MousePreview(false))
end

-- The last input still owns this frame, even when combat starts before the update.
LOCKDOWN = true
function InCombatLockdown() return LOCKDOWN end
local normalRan, combatRan, combatBudget = 0, 0, nil
WC.Background(function() normalRan = normalRan + 1 return false end)
WC.Background(function(stop) combatRan = combatRan + 1 combatBudget = stop - CPU_TIME return false end, nil, true, true)
local bgK = WC.Kept("Background")
local runs = 0
local nonCombat = {step=function() runs = runs + 1 return true end}
WC.Schedule(nonCombat, 1)
WC.Input()
ENTER_COMBAT()
bgK.lastStart = nil
TICK(0.016, true)
assert(normalRan == 0 and combatRan == 0 and runs == 0 and WC.Scheduled(nonCombat, 1))
TICK(0.016, true)
assert(normalRan == 0 and combatRan == 1 and math.abs(combatBudget - WC.SLICE) < 0.001)
assert(runs == 0 and WC.Scheduled(nonCombat, 1) and not bgK.deferred.head)
LEAVE_COMBAT()
TICK(0.016, true)
assert(runs == 1 and not WC.Scheduled(nonCombat) and not bgK.deferred.head)

-- Capture pre-dev-load hook identities so DEV_LOAD_RERUN_ASSERT proves closures were replaced!
local preHooks = WC.Kept("Window/Keys").hooks
PRE_DEVLOAD_GLOW_FN = preHooks and preHooks.glowHide
PRE_DEVLOAD_WIN_FN = preHooks and preHooks.winHide
local function getRefreshCallbacks()
	local out = {}
	for cbType = 1, 2 do
		local tbl = EventRegistry:GetCallbacksByEvent(cbType, "Gamepad.RefreshFrameFocus")
		if tbl then for _, fn in pairs(tbl) do out[#out + 1] = fn end end
	end
	return out
end
PRE_DEVLOAD_REFRESH_FN = getRefreshCallbacks()[1]
assert(PRE_DEVLOAD_GLOW_FN and PRE_DEVLOAD_WIN_FN and PRE_DEVLOAD_REFRESH_FN)

return "ok"
