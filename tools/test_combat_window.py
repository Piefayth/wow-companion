"""End-to-end real-window combat verification (python -I tools/guard.py tools/test_combat_window.py).

Loads the real Engine.lua, Link.lua, Background.lua, Pages.lua, Rows.lua, SettingsPage.lua,
ToolMouse.lua, ToolPage.lua, FocusArt.lua, Window.lua, WindowKeys.lua, ConvMenu.lua,
JobsModel.lua, Jobs.lua, PanelBuild.lua, Panel.lua, ItemView.lua, Transcript.lua,
Agent.lua, and Checklist.lua, simulating Blizzard's secure FocusEffects (FrameGlow show/hide),
SecureStateDriver (fight and visibility),
SecureHandlerShowHideTemplate / SecureHandlerStateTemplate / SecureHandlerClickTemplate /
SecureHandlerWrapScript, EventRegistry, ordered override-binding precedence, and strict
enforcement on protected calls and parented CreateFrame after build.

Verifies the Option A single-owner architecture (docs/proposals/combat-window.md, Check 0
measured clean) and all 8 findings from report-combat-design.md:
  1. Single binding owner (WowCompanionLog) + single 11-key table (WCWin*) across BOTH
     free play and combat via WCWindowState on w.FrameGlow + secure w OnHide; zero
     combat-boundary binding swaps; zero w:EndFocus() taint; /wc mousepreview clean.
  2. Alt-Z UIParent:Hide()/Show() rapid flicker burst in combat clears/restores bindings
     cleanly and preserves active tab & w.cursorAnchor.
  3. Fight exit preserves open WC.Drawer in BOTH update orders; synchronous
     Focus loss cancels holds and direction repeats with zero OnUpdate ticks.
  4. Single WCWinCross (no [combat] state driver), decoupled pad.crossDown/crossUp/cancelHold,
     door-down -> row-1-macro-up non-misfire, non-tail-call WCWinPress() inside WC.Press.
  5. Settings tab on p.pad: WCBindCapture pauses overrides, bronze pointer stays visible on
     fact rows (PointerIdle == false), controller dropdown opens WC.Drawer, pad.prompts()
     includes DIRPADHORIZONTAL; standalone WowCompanionSettings uses protected WCRowKeyOwner.
  6. Unified Chat pad (Jobs.lua) + single always-shown secure WCWindowMouseClose; container-level
     WC.MarkIgnored enforces WCWindowStop as sole focusable descendant.
  7. Cold-combat reload gated on WC.AfterCursor (waits when Combat restriction outlasts
     PLAYER_REGEN_ENABLED) + live dev-load re-run safety (WindowKeys + SettingsPage + Rows).
  8. Late drag/resize StopMovingOrSizing recovery, WC.ChildFrame late tabs, ItemView pre-build,
     live Open in Settings / retired CopyText assertions, BookMap combat chooser, Background WC.SLICE,
     and visible cold Checklist.lua read.
"""
import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

from wowsim.window import (AGENT, CORE, ROOT, CORE_AND_AGENT_FILES, COLD_LOCKDOWN_STARTUP_ASSERT,
                           REAL_WINDOW_HARNESS, combat_window)
from wowsim.client import spawn_base_vm
from wowsim.compendium import world

CHECKLIST = os.path.join(ROOT, "addon", "Harvest_Checklist")

WINDOW_SETUP = r"""
LOGIN()
local win
WC.AgentStore.SetConversationHandler(function(slot)
	local prev = WC.AgentStore.ViewSlot()
	WC.AgentStore.SetViewSlot(slot)
	if WC.Panel and WC.Panel.OnConversation then WC.Panel.OnConversation(WC.AgentStore.ViewSlot(), prev) end
end)

-- Two real ToolPage tabs (Errands + Counter) with a door->row-1-macro subplace, plus Compendium
local errandsTool, errandsPage, counterTool, counterPage
SECURE_ACT_COUNT = 0
WC.Window.AddTab("Errands", function(p)
	errandsPage = p
	local macroSub = {
		id = "macro_sub", title = "Target Place",
		items = function()
			return {
				{ key = "m1", kind = "command", name = "Target mob", action = { words = "Target", macro = "/targetexact Scorpid" } },
			}
		end,
	}
	local place = {
		id = "front", title = "Errands",
		items = function()
			return {
				{ key = "read", kind = "thing", name = "Inspect errand",
					action = { words = "Buy", secure = true, fn = function()
						assert(WC.Pressing(), "WCWinPress must run inside WC.Press!")
						SECURE_ACT_COUNT = SECURE_ACT_COUNT + 1
					end },
					menu = { { "Remove errand", function() REMOVED_ERRAND = (REMOVED_ERRAND or 0) + 1 end, hold = 0.8 } } },
				{ key = "door_to_macro", kind = "door", name = "Open target place", dest = { place = macroSub } },
				{ key = "cmd_fight", kind = "command", name = "Cast hearth", action = { words = "Cast", macro = "/use Hearthstone" } },
				{ key = "nonsec_hold", kind = "thing", name = "Clear note",
					action = { words = "Clear", hold = 0.6, fn = function() NONSEC_HOLD_RAN = (NONSEC_HOLD_RAN or 0) + 1 end } },
			}
		end,
	}
	errandsTool = WC.ToolPage(p, place, "Errands", { "INPUT_MODE" }, {})
end, { combat = true })

WC.Window.AddTab("Counter", function(p)
	counterPage = p
	local place = {
		id = "counter", title = "Counter",
		items = function()
			return {
				{ key = "posts", kind = "thing", name = "Your posts", action = { words = "Cancel", secure = true, fn = function() end } },
			}
		end,
	}
	counterTool = WC.ToolPage(p, place, "Counter", { "INPUT_MODE" }, {})
end, { combat = true })

local compMoves = 0
WC.Window.AddTab("Compendium", function(p)
	p.pad = {
		first = function() return p.host.stop end,
		move = function(_, dy) compMoves = compMoves + dy end,
		prompts = function() return {} end,
	}
end, { combat = true })

-- Add a fact row to Settings so we verify bronze pointer visibility on fact rows!
WC.SettingsPage.Add({ kind = "fact", section = "Status", order = 1, key = "test_fact", label = "State",
	value = function() return "connected" end, text = "Current companion status." })

win = WC.Window.Get()
assert(not errandsPage.failed, "Errands tab fill failed: " .. tostring(errandsPage.failed))
assert(not counterPage.failed, "Counter tab fill failed: " .. tostring(counterPage.failed))
win:Show()
local driver = WC.Kept("Background")
local rowsK = WC.Kept("Rows")
local function tickWindowKeys(dt)
	if driver.runner:IsVisible() then driver.runner.scripts.OnUpdate(driver.runner, dt or .05) end
	local n=math.ceil((dt or .05)/.05)
	for i=1,n do WC.Motion.Step((dt or .05)/n) end
end
local function tickRows(dt) rowsK.keys.scripts.OnUpdate(rowsK.keys, dt or 0.1) end
local function tabByName(name)
	for i, tab in ipairs(win.Tabs) do
		if tab.Text:GetText() == name then return i, tab end
	end
end
local chatIdx = tabByName("Chat")
local errIdx = tabByName("Errands")
local cntIdx = tabByName("Counter")
local setIdx = tabByName("Settings")
"""

TEST_SUITE = WINDOW_SETUP + r"""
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
for _, d in ipairs(DRIVERS) do
	assert(d.frame ~= win.mouseClose, "WCWindowMouseClose must not need a [combat] visibility state driver")
	assert(d.frame ~= _G.WCWinCross, "WCWinCross must not carry a redundant [combat] state driver")
end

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
do
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	for _ = 1, 2 do UIParent:Hide() UIParent:Show() end
	SECURE_EXEC = prev
end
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
do
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	UIParent:Hide()
	assert(COUNT_BINDINGS(win) == 0, "Alt-Z #1 UIParent:Hide must clear all 11 bindings")
	UIParent:Show() -- fires UI.TopLevelParentShown -> CloseAllWindows() -> HideUIPanel(win)
	SECURE_EXEC = prev
end
assert(not win:IsShown() and UI_PANEL_LEFT == nil and COUNT_BINDINGS(win) == 0,
	"Alt-Z #2 on ShowUIPanel-opened window closes cleanly via Blizzard CloseAllWindows with 0 bindings!")
assert(win:GetAttribute("tab") == "Errands" and win.cursorAnchor.points[#win.cursorAnchor.points][2] == errSpotBefore,
	"CloseAllWindows on Alt-Z #2 must preserve active tab and cursorAnchor for reopen!")
-- Reopen in combat via WCTalkKey (Minus tap: ticks < 2 -> window:Show(), bypassing ShowUIPanel)
do
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	_G.WCTalkKey:Click("LeftButton", true)
	_G.WCTalkKey:Click("LeftButton", false)
	SECURE_EXEC = prev
end
assert(win:IsShown() and UI_PANEL_LEFT == nil, "WCTalkKey Minus tap must reopen win in combat")
START_FOCUS(win) -- Blizzard GamepadBaseDialog_OnShow -> FrameShown -> StartFocus
assert(COUNT_BINDINGS(win) == 11 and win:GetAttribute("tab") == "Errands",
	"reopened win must restore all 11 bindings on the same Errands tab!")
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == errSpotBefore,
	"reopened win must keep cursorAnchor on Errands spot!")

-- Path B: Window opened via WCTalkKey in combat (UI_PANEL_LEFT == nil, as in Check 0) -> 5x Alt-Z rapid flicker.
-- CloseAllWindows has no left panel to hide, so win stays shown and recovers all 11 bindings cleanly!
do
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	for _ = 1, 5 do
		UIParent:Hide()
		assert(COUNT_BINDINGS(win) == 0, "Alt-Z UIParent:Hide must clear bindings")
		UIParent:Show()
	end
	SECURE_EXEC = prev
end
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
SET_COMBAT_DRIVER(false)
for _ = 1, 4 do tickWindowKeys(0.05) end
assert(COUNT_BINDINGS(win) == 11 and EFFECTIVE_BUTTON("PAD1") == "WCWinCross" and EFFECTIVE_BUTTON("PAD2") == "WCWinBack")
WC.ConvMenu.Close()

-- Order B: driver before regen
ENTER_COMBAT()
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
LEAVE_COMBAT()
for _ = 1, 4 do tickWindowKeys(0.05) end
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
PARENTED_IN_COMBAT = 0
local lateRan = false
WC.Window.AddTab("LateTab", function() lateRan = true end, { combat = true })
assert(PARENTED_IN_COMBAT == 0 and not lateRan)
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
do
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	UIParent:Hide()
	UIParent:Show()
	SECURE_EXEC = prev
end
assert(not win:IsShown() and not pRoot:IsShown() and #GamepadMode.FrameControlsManager.shownFrames == 0 and TOTAL_BINDINGS() == 0,
	"Alt-Z Path A CloseAllWindows in combat must hide BOTH Log and Panel with 0 ghost frames and 0 bindings")
-- Alt-Z Path B (opened via WCTalkKey in combat -> UIParent:Hide() flicker) keeps BOTH open and restores bindings!
WCTalkKey:Click("LeftButton", true) WCTalkKey:Click("LeftButton", false)
assert(win:IsShown() and pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win and COUNT_BINDINGS(win) == 11)
do
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	UIParent:Hide()
	assert(win:IsShown() and pRoot:IsShown(), "UIParent:Hide flicker must NOT permanently hide Panel")
	assert(TOTAL_BINDINGS() == 0)
	UIParent:Show()
	SECURE_EXEC = prev
end
assert(win:IsShown() and pRoot:IsShown() and COUNT_BINDINGS(win) == 11,
	"Alt-Z Path B flicker must preserve BOTH Log and Panel and restore bindings")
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
"""

# Mouse and shoulders share the secure tab in combat. Links wait for combat to end.
COMBAT_TAB_OWNER = WINDOW_SETUP + r"""
local legend = false
for owner in pairs(WC.Kept("Engine").listeners.COMBAT_CHANGED) do
	legend = legend or owner.name == "WindowLegend"
end
assert(legend, "WindowLegend must hear COMBAT_CHANGED")
local function agree(tag)
	assert(win.currentTab == nil and win.selectedTab == nil and win.activePage == nil, tag .. ": cached tab")
	assert(win:GetAttribute("combatIdx") == nil and win:GetAttribute("onChat") == nil, tag .. ": second secure index")
	local id = win:GetAttribute("tab")
	assert(win:GetAttribute("panelTab") == "Chat", tag .. ": Chat target")
	for _, tab in ipairs(win.Tabs) do
		local name = tab.Text:GetText()
		local page = win.pages[name]
		assert(page:IsShown() == (name == id), tag .. ": page " .. name)
		assert(page.host.head:IsVisible() == (name == id), tag .. ": header " .. name)
		assert(tab.plaque:IsShown() == (name ~= id), tag .. ": tab " .. name)
	end
end
START_FOCUS(win)
win.SelectTab("Chat")
ENTER_COMBAT()
for _, menu in ipairs({ true, false }) do
	win.Tabs[errIdx]:Click("LeftButton", false)
	assert(win:GetAttribute("tab") == "Errands")
	agree("clicked Errands")
	if menu then assert(PRESS_KEY("PAD4", true)) end
	assert(WC.Drawer.Open() == menu)
	assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
	assert(win:GetAttribute("tab") == "Counter" and not WC.Drawer.Open() and not win:GetAttribute("menuOpen"))
	agree("R1 after click")
	win.Tabs[chatIdx]:Click("LeftButton", false)
	assert(win:GetAttribute("tab") == "Chat")
	agree("clicked Chat")
end
assert(PRESS_KEY("PAD4", true) and WC.Drawer.Open() and win:GetAttribute("menuOpen"))
win.Tabs[chatIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Chat" and WC.Drawer.Open() and win:GetAttribute("menuOpen"))
win.Tabs[setIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Chat" and WC.Drawer.Open() and win:GetAttribute("menuOpen"))
win.Tabs[cntIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Counter" and not WC.Drawer.Open() and not win:GetAttribute("menuOpen"))
agree("clicked out of Chat's drawer")
assert(WC.Pages.ShowTab("Chat"))
assert(WC.Pages.ShowTab("Errands"))
assert(win:GetAttribute("tab") == "Counter", "the link must wait for combat to end")
agree("link in combat")
LEAVE_COMBAT()
assert(win:GetAttribute("tab") == "Errands")
agree("deferred link")
win.SelectTab("Errands")
agree("out of a fight")
ENTER_COMBAT()
agree("a fight entered on Errands")
assert(PRESS_KEY("PAD4", true) and WC.Drawer.Open(), "triangle opens Errands' menu in a fight")
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win:GetAttribute("tab") == "Counter" and not WC.Drawer.Open(), "R1 must close the Errands menu and select Counter")
agree("R1 with a menu open")
LEAVE_COMBAT()
assert(win:GetAttribute("tab") == "Counter")
agree("Counter after combat")
ENTER_COMBAT()
for _, key in ipairs({ "PADRSHOULDER", "PADRSHOULDER", "PADLSHOULDER" }) do
	assert(PRESS_KEY(key, true) and PRESS_KEY(key, false))
	agree(key)
end
local before = win:GetAttribute("tab")
win.SelectTab("Counter")
assert(before ~= "Counter" and win:GetAttribute("tab") == before)
agree("code in combat")
LEAVE_COMBAT()
assert(win:GetAttribute("tab") == "Counter")
agree("the fight's end")
-- the combat driver moves off Settings even after lockdown
win.SelectTab("Settings")
ENTER_COMBAT_LATE(true)
assert(win:GetAttribute("tab") == "Chat")
agree("a late fight from Settings")
assert(PRESS_KEY("PADRSHOULDER", true))
LEAVE_COMBAT()
assert(WC.Pages.ShowTab("Settings"))
assert(PRESS_KEY("PADRSHOULDER", false))
assert(win:GetAttribute("tab") == "Settings", "a combat release must not undo a later Settings selection")
-- Walk each input from every available page, including while a link is queued.
-- The expected strip comes from the fixture, independently of the secure attributes.
local free = { "Chat", "Errands", "Counter", "Compendium", "Settings" }
local fight = { "Chat", "Errands", "Counter", "Compendium" }
local function errandsLink()
	for _, entry in ipairs(WC.Panel.RowMenu({ dest = WC.Row.To("errands") })) do
		if entry[1] == "Open in Errands" then
			assert(not entry.off())
			return entry[2]()
		end
	end
	error("missing panel link to Errands")
end
win.SelectTab("Chat")
WC.Link.Dispatch({kind="panel", slot="", rev=4, page=4, job=0, writer=0, body={ title = "Tab test", sections = { { kind = "list", entries = { { text = "Open" } } } } }}, "Mail.state", "panel")
local panel = assert(WowCompanionPanel)
local function expect(name, input)
	assert(win:GetAttribute("tab") == name, input .. " expected " .. name .. ", got " .. tostring(win:GetAttribute("tab")))
	agree(input)
	assert(win:GetAttribute("panelWant") and panel:IsShown() == (name == "Chat"), input .. ": panel on " .. name)
	assert(GamepadMode.FrameControlsManager.focusedFrame == win and win.FrameGlow:IsShown(), input .. ": focus")
end
local function click(name)
	local i = tabByName(name)
	win.Tabs[i]:Click("LeftButton", false)
end
for _, strip in ipairs({ free, fight }) do
	local locked = strip == fight
	for i, from in ipairs(strip) do
		assert(WC.Pages.ShowTab(from))
		if locked then ENTER_COMBAT() end
		expect(from, "entry")
		for _, to in ipairs(free) do
			local allowed = not locked or to ~= "Settings"
			assert(WC.Pages.ShowTab(to) == allowed)
			expect(locked and from or to, "ShowTab")
			assert(WC.Pages.ShowTab(from))
			expect(from, "ShowTab")
			click(to)
			expect(allowed and to or from, "click")
			click(from)
			expect(from, "return")
		end
		for _,dir in ipairs({-1,1}) do
			local key = dir == 1 and "PADRSHOULDER" or "PADLSHOULDER"
			assert(PRESS_KEY(key,true))
			expect(from, "press")
			assert(PRESS_KEY(key,false))
			expect(strip[(i-1+dir)%#strip+1], "release")
			click(from)
			expect(from, "click after shoulder")
			assert(PRESS_KEY(key,true))
			local nextName = strip[i%#strip+1]
			click(nextName)
			assert(PRESS_KEY(key,false))
			expect(nextName,"click during shoulder")
			click(from)
		end
		click("Chat")
		errandsLink()
		expect(locked and "Chat" or "Errands", "panel link")
		if locked then
			click("Counter")
			expect("Counter","click before regen")
			LEAVE_COMBAT()
			expect("Errands","deferred link")
		end
	end
end
for _,key in ipairs({"PADLSHOULDER","PADRSHOULDER"}) do
	assert(PRESS_KEY(key,true))
	ENTER_COMBAT_LATE(true)
	click("Chat")
	assert(PRESS_KEY(key,false))
	expect("Chat","free press released in combat")
	assert(PRESS_KEY(key,true))
	assert(WC.Pages.ShowTab("Counter"))
	LEAVE_COMBAT()
	expect("Counter","queued during press")
	click("Settings")
	assert(PRESS_KEY(key,false))
	expect("Settings","combat press released after click")
end
-- Registration may shift the index of both the current and requested tabs.
ENTER_COMBAT()
WC.Window.AddTab("Before Chat", function() end, { first = true })
assert(WC.Pages.ShowTab("Counter"))
LEAVE_COMBAT()
chatIdx = tabByName("Chat")
expect("Counter","insertion before deferred ShowTab")
ENTER_COMBAT()
click("Chat")
expect("Chat","reindexed panel")
assert(PRESS_KEY("PADLSHOULDER",true) and PRESS_KEY("PADLSHOULDER",false))
expect("Compendium","skip unavailable tabs on wrap")
LEAVE_COMBAT()
-- Showing WCBindCapture directly (without BIND_CAPTURE) still pauses WindowKeys out of combat.
assert(WC.Tap.SetKey == nil and WC.Tap.SetWindow == nil, "Tap.lua must stay untouched (Finding 21 is out of scope)")
click("Chat")
local beforeCap = win:GetAttribute("tab")
_G.WCBindCapture:Show()
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win:GetAttribute("tab") == beforeCap, "direct WCBindCapture:Show() must block shoulder switching")
_G.WCBindCapture:Hide()
-- Activating (WC.InCombat() true, InCombatLockdown() false): Settings switches off at once,
-- and both tab clicks and L1/R1 keep working across combat tabs.
click("Settings")
expect("Settings", "before Activating")
FIRE("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Activating)
assert(WC.InCombat() and not InCombatLockdown(), "Activating must set WC.InCombat before lockdown")
expect("Chat", "Activating switches off Settings")
click("Errands")
expect("Errands", "click during Activating")
click("Settings")
expect("Errands", "unavailable click during Activating")
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
expect("Counter", "R1 during Activating")
click("Compendium")
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
expect("Chat", "R1 skips Settings during Activating")
assert(PRESS_KEY("PADLSHOULDER", true) and PRESS_KEY("PADLSHOULDER", false))
expect("Compendium", "L1 skips Settings during Activating")
ENTER_COMBAT_LATE(true)
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
expect("Chat", "R1 continues cleanly into lockdown")
LEAVE_COMBAT()
-- A layout that does not change the tab must not touch any tab header.
do
	local touches, saved = 0, {}
	for _, p in pairs(win.pages) do
		local h = p.host.head
		saved[h] = { h.SetShown, h.Show, h.Hide }
		h.SetShown = function(self, ...) touches = touches + 1 return saved[h][1](self, ...) end
		h.Show = function(self, ...) touches = touches + 1 return saved[h][2](self, ...) end
		h.Hide = function(self, ...) touches = touches + 1 return saved[h][3](self, ...) end
	end
	win.placeRoom()
	WC.Window.LayoutRoom(win)
	for h, fns in pairs(saved) do
		h.SetShown, h.Show, h.Hide = fns[1], fns[2], fns[3]
	end
	assert(touches == 0, "non-tab-change layout touched tab headers " .. touches .. " times")
end
-- Adding a tab before the current tab keeps the current tab's own identity,
-- leaves an open drawer and any active hold untouched, and renders once.
do
	click("Errands")
	assert(PRESS_KEY("PAD4", true) and WC.Drawer.Open(), "open Errands drawer before AddTab")
	local beforeTab = win:GetAttribute("tab")
	local renders, cancels = 0, 0
	local origDress, origCancel = WC.FocusArt.Dress, WC.Drawer.CancelHold
	WC.FocusArt.Dress = function(...) renders = renders + 1 return origDress(...) end
	WC.Drawer.CancelHold = function(...) cancels = cancels + 1 return origCancel(...) end
	WC.Window.AddTab("EarlierTab", function() end, { first = true, combat = true })
	WC.FocusArt.Dress, WC.Drawer.CancelHold = origDress, origCancel
	assert(win:GetAttribute("tab") == beforeTab, "adding a tab must not shift the current tab identifier")
	assert(WC.Drawer.Open(), "adding a tab must not close an open drawer")
	assert(cancels == 0, "adding a tab must not cancel a hold (" .. cancels .. ")")
	assert(renders == 1, "adding a tab must render once, got " .. renders)
	WC.Drawer.Close()
end
return "ok"
"""

DEV_LOAD_RERUN_ASSERT = r"""
-- Finding 7 + audit5 Finding 4: After re-running WindowKeys.lua, SettingsPage.lua, Rows.lua, and Transcript.lua,
-- singletons are reused, KeptHooks route to the NEW run's closures without stacking, and Settings p.pad still works!
local win = WC.Window.Built()
START_FOCUS(win)
local setIdx
for i, tab in ipairs(win.Tabs) do
	if tab.Text:GetText() == "Settings" then setIdx = i end
end
win.SelectTab("Settings")
assert(WC.WindowKeys.PointerIdle() == false, "Settings pointer visibility must survive dev-load")
assert(PRESS_KEY("PADDDOWN", true) and PRESS_KEY("PADDDOWN", false), "Settings pad must survive dev-load")
assert(COUNT_BINDINGS(win) == 11, "single owner bindings must survive dev-load")
-- Verify WindowKeys.lua re-run re-bound FrameGlow OnHide, win OnHide, and Gamepad.RefreshFrameFocus to NEW closures!
local wkK = WC.Kept("Window/Keys")
assert(wkK.hooks.glowHide ~= PRE_DEVLOAD_GLOW_FN and wkK.hooks.winHide ~= PRE_DEVLOAD_WIN_FN,
	"WindowKeys.lua dev-load must re-bind KeptHook targets to the new run's focus handler")
local rCbs = {}
for cbType = 1, 2 do
	local tbl = EventRegistry:GetCallbacksByEvent(cbType, "Gamepad.RefreshFrameFocus")
	if tbl then for _, fn in pairs(tbl) do rCbs[#rCbs + 1] = fn end end
end
assert(#rCbs == 1 and rCbs[1] ~= PRE_DEVLOAD_REFRESH_FN,
	"WindowKeys.lua dev-load must replace Gamepad.RefreshFrameFocus callback without duplicating")
WC.ConvMenu.Show({ { "Close", function() end } }, win)
assert(WC.ConvMenu.Open())
END_FOCUS(win)
assert(COUNT_BINDINGS(win) == 0, "WCWindowState must still clear cleanly after dev-load")
assert(not WC.ConvMenu.Open(), "re-run WindowKeys FrameGlow OnHide must close ConvMenu via NEW run closure")
START_FOCUS(win)
WC.ConvMenu.Show({ { "Close", function() end } }, win)
assert(WC.ConvMenu.Open())
GamepadMode.FrameControlsManager.isUIFocused = false
GamepadMode.FrameControlsManager.focusedFrame = nil
win.isFocused = false
EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
assert(not WC.ConvMenu.Open(), "re-run WindowKeys RefreshFrameFocus must close ConvMenu via NEW run closure")
assert(WC.Transcript.CopyText == nil and WC.Transcript.LastMessage == nil and WC.Transcript.LinksInView == nil and _G.WowCompanionCopyFrame == nil,
	"Retired CopyText / LastMessage / LinksInView exports and WowCompanionCopyFrame must stay deleted")
win:Hide()
local reads = BIND_READS
FIRE("UPDATE_BINDINGS")
assert(not WC.Kept("Background").repeatInput and not wkK.legendTimer and BIND_READS == reads)
return "ok"
"""


MODEL_PICKER = r"""
local win = WC.Window.Get()
local badge, meters = win.modelBadge, win.usageMeters
local settings = {
	catalog = {
		{ cli="one", label="First", models={{id="",short="Default"}, {id="bright",short="Bright"}},
		  efforts={"low","high"} },
		{ cli="two", label="Second", models={{id="green",short="Green"}, {id="blue",short="Blue"}}, efforts={} },
	},
	agents = {
		{ slot="main", cli="one", label="First", model="bright", full="bright", short="Bright", effort="high", rank=2, icon="Sun" },
		{ slot="l1", cli="two", label="Second", model="custom-id", full="custom-id", short="custom-id", rank=0, icon="Leaf" },
	},
}
WC.Link.Settings = function() return settings end
WC.Strip.Post = function(cmd) table.insert(STRIP_CMDS, cmd) end
local tip = GameTooltip
function tip:SetOwner(b, anchor) self.owner, self.anchor = b, anchor end
function tip:IsOwned(b) return self.owner == b end
function tip:SetText(s) self.lines = {s} end
function tip:AddLine(s) table.insert(self.lines, s) end
win:Show()
START_FOCUS(win)
WC.Send("COMPANION_STATUS", { settings = settings })
assert(IGNORED_FRAMES[badge] and not FOCUSABLE_FRAMES[badge] and not badge.mouse)
assert(badge:IsVisible() and badge.children[1].texture == [[Interface\Icons\Sun]])
local function pad(key)
	assert(PRESS_KEY(key, true) and PRESS_KEY(key, false), key)
end
local menu = WCConvMenu
local drawer = WC.Kept("Window/Drawer")
local function checkDrawer(from, dir)
	local page = drawer.page
	assert(drawer.motion:IsActive() and drawer.clip.clips)
	assert(page:GetAlpha() >= .65 and page:GetAlpha() < 1)
	assert(menu:GetHeight()==from and drawer.height:Target()~=from)
	assert(menu.rows[1]:GetParent()==page and menu.hits[1]:GetParent()==page)
	for i=1,18 do
		WC.Motion.Step(1/120)
		local u = i/18
		local expected = from+(drawer.height:Target()-from)*u*u*(3-2*u)
		assert(math.abs(menu:GetHeight()-expected)<1e-6, "submenu height diverged from curve")
		local _, _, _, ox = page:GetPoint(page:GetNumPoints())
		local x = ox + 6
		assert(math.abs(x-dir*10*(1-u)^3)<1e-6, "submenu nudge diverged from curve")
	end
	assert(not drawer.motion:IsActive() and not drawer.clip.clips and page:GetAlpha()==1)
	return menu:GetHeight()
end
local function row(name)
	for i, entry in ipairs(menu.list) do if entry[1]:find(name, 1, true) then return i end end
	error("missing menu entry " .. name)
end
pad("PAD4")
-- Model lives inside Conversation submenu (not on Chat More front page)
for _, entry in ipairs(menu.list) do
	assert(not entry[1]:find("Model ·", 1, true), "Model must live inside Conversation submenu, not Chat More front page")
end
local convAt = row("Conversation")
assert(menu.list[convAt].sub == true and menu.subs[convAt]:IsShown())
for _ = 1, #menu.list do if menu.sel == convAt then break end pad("PADDDOWN") end
assert(menu.sel == convAt)
pad("PAD1")
WC.Motion.Step(1)
local at = row("Model · Bright (High)")
assert(menu.list[at].sub == true and menu.subs[at]:IsShown(), "expanding rows must show submenu indicator")
for _ = 1, #menu.list do if menu.sel == at then break end pad("PADDDOWN") end
assert(menu.sel == at)
local convH = menu:GetHeight()
pad("PAD1")
local modelH = checkDrawer(convH, 1)
assert(menu.sel == row("Bright") and menu.list[menu.sel][1]:find("checkmark") and menu.list[menu.sel].sub == true)
-- Step 2: drill into Bright's efforts, verify High is marked, Circle returns cleanly to Step 1, then Conversation, then More
pad("PAD1")
assert(menu.list[row("High")][1]:find("checkmark") and menu.list[row("Low")])
WC.Motion.Step(.03)
local interrupted = menu:GetHeight()
pad("PAD2")
assert(menu:GetHeight()==interrupted and drawer.height:Target()==modelH)
assert(menu:IsShown() and menu.sel == row("Bright") and #STRIP_CMDS == 0)
pad("PAD2")
assert(menu:IsShown() and menu.sel == at and #STRIP_CMDS == 0)
pad("PAD1")
pad("PADDDOWN")
pad("PAD1")
assert(not menu:IsShown() and STRIP_CMDS[1].kind == "set" and STRIP_CMDS[1].field == "agent_cli_main" and STRIP_CMDS[1].value == "two green")
for _, width in ipairs({980, 760, 560, 320}) do
	win:SetWidth(width)
	meters:Paint(1, 2, 3, nil, nil, nil, nil, nil, settings.agents[1])
	TRIGGER(win,"OnSizeChanged",width,win:GetHeight())
	local foot = win.jobsLegend.foot
	local edge = width + foot.points[1][4] - foot:GetWidth()
	assert(meters.points[1][4] + meters:GetWidth() + 4 <= edge, "legend overlap at " .. width)
	assert(badge:GetHeight() <= 32 and badge:GetWidth() + 3 * 80 == meters:GetWidth())
end
assert(WC.MousePreview(true))
assert(badge.mouse)
badge.scripts.OnEnter(badge)
assert(tip.owner == badge and tip.anchor == "ANCHOR_TOPRIGHT")
assert(table.concat(tip.lines, "/") == "First · bright/Effort: High/Click to change model")
WowCompanion_SetConversation("l1")
assert(badge.children[1].texture == [[Interface\Icons\Leaf]])
assert(table.concat(tip.lines, "/") == "Second · custom-id/Click to change model")
badge:Click()
assert(menu:IsShown() and menu.list[menu.sel][1]:find("custom%-id"))
menu.hits[row("Green")]:Click()
assert(STRIP_CMDS[2].kind == "set" and STRIP_CMDS[2].field == "agent_cli_l1" and STRIP_CMDS[2].value == "two green")
WowCompanion_SetConversation("")
WC.ConvMenu.More()
menu.hits[row("Conversation")]:Click()
WC.Motion.Step(1)
convH = menu:GetHeight()
menu.hits[row("Model ·")]:Click()
modelH = checkDrawer(convH, 1)
menu.hits[1]:Click("RightButton")
checkDrawer(modelH, -1)
assert(menu:IsShown() and row("Model ·") and #STRIP_CMDS == 2)
menu.hits[row("Model ·")]:Click()
menu.hits[row("First · Bright")]:Click()
menu.hits[row("Low")]:Click()
assert(STRIP_CMDS[3].kind == "set" and STRIP_CMDS[3].field == "agent_cli_main" and STRIP_CMDS[3].value == "one bright low")
assert(badge.agent.effort == "high", "unconfirmed edit changed the badge")
settings.agents[1] = { slot="main", cli="one", label="First", model="bright", full="bright",
	short="Bright", effort="low", rank=1, icon="Sun" }
WC.Send("COMPANION_STATUS", { settings=settings })
assert(badge.agent.effort == "low" and not badge.children[4]:IsShown())
win.SelectTab("Settings")
assert(not badge:IsVisible(), "the Chat badge must stay off Settings")
local main, other
for _, entry in ipairs(WC.Kept("SettingsPage").rows) do
	local r = entry.row
	if r.key == "agent_model_main" then main = r end
	if r.key == "agent_model_l1" then other = r end
end
assert(main.button() == "Bright (Low)" and other.button() == "custom-id")
assert(other.text():find("Second · custom-id", 1, true))
other.onClick()
assert(menu:IsShown() and menu.list[menu.sel][1]:find("custom%-id"))
menu.hits[row("First · Bright")]:Click()
menu.hits[row("High")]:Click()
assert(STRIP_CMDS[4].kind == "set" and STRIP_CMDS[4].field == "agent_cli_l1" and STRIP_CMDS[4].value == "one bright high" and WowCompanion_ViewSlot() == "")
return "ok"
"""


CHECKLIST_COLD_ASSERT = r"""
local C = HarvestChecklist
LOCKDOWN = true
function InCombatLockdown() return LOCKDOWN end
local interactive = 0
WC.Schedule({ key = "combat_p0", combat = true, step = function() interactive = interactive + 1 return true end }, 0)
C.Read()
for _ = 1, 5 do TICK(0.016, true) end
assert(interactive == 1, "combat-opted P0 work must run during combat lockdown")
assert(not C.Ready(), "cold P3 journal read must pause in combat")
LOCKDOWN = false
for _ = 1, 20 do
	if C.Ready() then break end
	TICK(0.016, true)
end
assert(C.Ready(), "cold P3 journal read must resume and finish after combat ends")
finish()
assert(HarvestChecklistDB.checkpoint.format == C.Checkpoint.FORMAT)
compare(HarvestChecklistDB.checkpoint)
return "ok"
"""


def check_replays(lua):
    def source(path):
        with open(os.path.join(ROOT, "addon", path), encoding="utf-8") as f:
            return f.read()

    lua.execute("""
        local p = { map=1411, x=12, y=14 }
        local m = { p=p, yards=5, continent=1, north=3, west=4 }
        local nav = { here=function() return 1, 0, 0 end }
        WC.Use = function(cap) if cap=="nav" then return nav end end
        function GetPlayerFacing() return 0 end
        LISTS = 0
        WC.Errands = {
            List=function() LISTS=LISTS+1 return {{id=1,text="Travel"}} end,
            Where=function() return p end, Measured=function() return m end,
            TrackerHidden=function() return false end, State=function() return {words="Go"} end,
            C_PLACE="",
        }
        WC.Tap.handler, WC.Trade = error, { As=error }
    """)
    tracker = source("WowCompanion_Errands/ErrandsTracker.lua")
    lua.execute(tracker)
    lua.execute('WC.Send("ERRANDS_CHANGED")')
    lua.execute("""
        TRACKER, COUNT = WowCompanionErrands, #FRAMES
        assert(TRACKER:IsShown() and LISTS==1)
    """)
    for _ in range(3):
        lua.execute('PREV = TRACKER:GetScript("OnUpdate")')
        for name in ("WowCompanion/Tap.lua", "WowCompanion_Market/Coins.lua", "WowCompanion_Agent/Transcript.lua"):
            lua.execute(source(name))
        lua.execute(tracker)
        lua.execute("""
            local before = LISTS
            WC.Send("ERRANDS_CHANGED")
            local update = TRACKER:GetScript("OnUpdate")
            assert(WowCompanionErrands==TRACKER and update~=PREV)
            for i=1,200 do update(TRACKER, .05) end
            assert(LISTS==before+1 and TRACKER.blocks[1].cells.where.yd==5)
            assert(#FRAMES==COUNT and WC.Tap.handler==error and WC.Trade.As==error)
        """)

    lua.execute("""
        WC.Link.Handle = function(kind, fn) if kind=="act" then act=fn end end
        WC.Sandbox = {Busy=function() return false end, Record=function(_, outcome) recorded=outcome end}
        WC.Problem = function(text) problem=text end
        function GetMacroIndexByName(name) return name=="Taken" and 7 or 0 end
        function CreateMacro(name) assert(name=="New") return 9 end
        EditMacro = error
    """)
    lua.execute(source("WowCompanion_Agent/Steps.lua"))
    lua.execute("""
        act({steps={{kind="macro",name="Taken",body="/wave"},{kind="macro",name="New",body="/wave"}}})
        assert(problem:match("^macro step refused: .*already exists at 7"))
        assert(recorded=="created macro New at 9")
    """)

    lua.execute("""
        Enum.AddOnProfilerMetric = {LastTime=1}
        C_AddOnProfiler = {IsEnabled=function() return PROFILE end, GetTopKAddOnsForMetric=function()
            assert(PROFILE)
            return {{metricValue=PEAK, addOnName="Test"}}
        end}
        function GetRealZoneText() return "" end
    """)
    lua.execute(source("WowCompanion/Perf.lua"))
    lua.execute("""
        local k = WC.Kept("Perf")
        local tick = k.watcher:GetScript("OnUpdate")
        local function work() CPU_TIME = CPU_TIME + 1 end
        WC.Perf.Call("off", work)
        tick()
        assert(WC.Perf.Used()==1 and not next(k.frame) and not next(k.last))
        PROFILE, PEAK = true, 0
        tick()
        WC.Perf.Call("on", work)
        tick()
        PEAK = 6
        WC.Perf.Call("on", work)
        tick()
        assert(WowCompanionDB.perf.spikes[1].spans=="on 2.0")
        PROFILE = false
        tick()
        assert(not next(k.frame) and not next(k.last))
    """)

    # Controller addons receive their own private table only on the initial load.
    lua = spawn_base_vm()
    lua.execute(REAL_WINDOW_HARNESS)
    lua.execute("""
        assert(WC == nil)
        GAMEPAD_FACE_BOTTOM, GAMEPAD_FACE_RIGHT = "PAD1", "PAD2"
        WCWheel, WCWheelRing = {}, CreateFrame("Frame")
        local button = {slot=1, icon={}, Count={}}
        SimpleController = {EachActionButton=function(fn) fn(button) end}
        HOOKS, LOOKUPS = 0, 0
        hooksecurefunc = function(t, k, fn) HOOKS=HOOKS+1 end
        button.icon.SetTexture = function(_, icon) assert(icon==22) end
        button.Count.SetText = function() end
        function IsInInstance() return false end
        InputFunctionBindingButton_PAD1, InputFunctionBindingButton_PAD2 = {}, {}
        ChatFrameUtil = {GetActiveWindow=function() return {HasFocus=function() return true end} end}
        WHEELS = {WheelOn=function(slot) LOOKUPS=LOOKUPS+1 return slot end, WheelShown=function() return 22 end}
        PRIVATE = setmetatable({}, {__index=error, __newindex=error})
    """)
    controllers = [source("SimpleController_" + file) for file in ("Spin/Spin.lua", "Keyboard/ChatSend.lua", "Wheels/Icons.lua")]
    for i in range(4):
        for chunk in controllers:
            lua.execute(chunk, "controller", lua.globals().PRIVATE if i else lua.globals().WHEELS)
        lua.execute("""
            local n = LOOKUPS
            FIRE("UPDATE_MACROS")
            RUN_TIMERS()
            COUNT_SC = COUNT_SC or #FRAMES
            assert(#FRAMES==COUNT_SC and LOOKUPS==n+1)
            assert(#WCWheelRing.hooks.OnAttributeChanged==1 and HOOKS==3)
            local watcher = SimpleControllerChatWatcher
            assert(SimpleControllerSpinDriver.events.PLAYER_LOGIN and watcher.scripts.OnUpdate)
            watcher.scripts.OnUpdate(watcher)
            assert(COUNT_BINDINGS(watcher)==1)
        """)
    lua.execute('FIRE("PLAYER_REGEN_DISABLED"); assert(COUNT_BINDINGS(SimpleControllerChatWatcher)==0)')


def main():
    bg_src = open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read()
    assert "COMBAT_SLICE" not in bg_src, "Background.lua must not keep heuristic COMBAT_SLICE constant"

    # Part 1: Full real Companion window, Option A single-owner architecture + dev-load re-run
    lua = combat_window(False)
    for path in CORE_AND_AGENT_FILES:
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("CHECK_PARENTED = true")
    assert lua.execute(TEST_SUITE) == "ok"
    # Simulate live dev-load re-run of Rows.lua, SettingsPage.lua, Transcript.lua, WindowKeys.lua
    for path in (
        os.path.join(ROOT, "addon", "WowCompanion_Settings", "Rows.lua"),
        os.path.join(ROOT, "addon", "WowCompanion_Settings", "SettingsPage.lua"),
        os.path.join(CORE, "Motion.lua"),
        os.path.join(AGENT, "Transcript.lua"),
        os.path.join(ROOT, "addon", "WowCompanion_Window", "WindowKeys.lua"),
    ):
        lua.execute(open(path, encoding="utf-8").read())
    assert lua.execute(DEV_LOAD_RERUN_ASSERT) == "ok"
    check_replays(lua)

    lua = combat_window(False)
    for path in CORE_AND_AGENT_FILES:
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("WC.Errands = {}")
    with open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "ErrandsPages.lua"), encoding="utf-8") as f:
        lua.execute(f.read())
    assert lua.execute(COMBAT_TAB_OWNER) == "ok"

    # Part 2: Cold startup directly under LOCKDOWN = true + Combat restriction outlasting regen
    lua_cold = combat_window(True)
    lua_cold.execute("WC.Board = { toastBoard = function() end, SetPoster = function() end } WC.Export = { Context = function() end, NoteForms = function() end } WC.Sandbox = { loadModules = function() end }")
    cold_files = list(CORE_AND_AGENT_FILES) + [os.path.join(AGENT, "Agent.lua")]
    for path in cold_files:
        lua_cold.execute(open(path, encoding="utf-8").read())
    lua_cold.execute("CHECK_PARENTED = true")
    assert lua_cold.execute(COLD_LOCKDOWN_STARTUP_ASSERT) == "ok"
    assert lua_cold.execute(MODEL_PICKER) == "ok"

    # Part 3: Cold Checklist.lua journal read in combat + BookMap overlapping pin chooser in combat
    lua2 = world(71346, ["s\t100\tlogin\tc1\t1\t1\t1\t1\t41\n",
                         "s\t200\treload\tc1\t1\t1\t1\t1\t41\n"], start=False)
    assert lua2.execute(CHECKLIST_COLD_ASSERT) == "ok"

    bookmap_src = open(os.path.join(ROOT, "addon", "WowCompanion_Compendium", "BookMap.lua"), encoding="utf-8").read()
    assert "WC.InCombat()" in bookmap_src and "WC.ShowMenu(list, Map.mini)" in bookmap_src, \
        "BookMap.lua MP.click must route overlapping pins through WC.ShowMenu in combat"

    chrome = open(os.path.join(CORE, "PageChrome.lua"), encoding="utf-8").read()
    assert "WC.Mouse() and not WC.InCombat() and not InCombatLockdown()" in chrome, \
        "Shared row surfaces must disarm during Activating, before lockdown"

    # Part 4: Verify every template passed to WC.ChildFrame across addon/ is parentless-safe
    # (never inherits PanelTabButtonTemplate or indexes self:GetParent() in OnLoad/OnShow).
    parentless_safe = {
        "SecureFrameTemplate",
        "SecureActionButtonTemplate",
        "SecureHandlerStateTemplate",
        "SecureHandlerClickTemplate",
        "SecureHandlerShowHideTemplate",
        "InputIconTextureFrameTemplate",
    }
    child_tpl_re = re.compile(
        r"""(?:WC\.ChildFrame\s*\(|pcall\s*\(\s*WC\.ChildFrame\s*,)"""
        r"""[^;)]*?"([^"]+)"\s*\)""",
        re.S,
    )
    for lua_path in sorted(glob.glob(os.path.join(ROOT, "addon", "*", "*.lua"))):
        src = open(lua_path, encoding="utf-8").read()
        for m in child_tpl_re.finditer(src):
            # Only the 5th argument (template) is checked: count top-level commas before the matched string.
            prefix = src[m.start():m.start(1)]
            is_pcall = prefix.startswith("pcall")
            need_commas = 5 if is_pcall else 4
            if prefix.count(",") >= need_commas:
                for tpl in (p.strip() for p in m.group(1).split(",") if p.strip()):
                    assert tpl in parentless_safe, \
                        f"{os.path.relpath(lua_path, ROOT)}: WC.ChildFrame passes parentless-unsafe template {tpl!r}"
    win_src = open(os.path.join(ROOT, "addon", "WowCompanion_Window", "Window.lua"), encoding="utf-8").read()
    assert "PanelTopTabButtonTemplate" not in win_src, "Window.lua must use plain WC.ChildFrame buttons, not PanelTopTabButtonTemplate"

    print("combat window (Option A single-owner): all audit5 fixes, parentless-safe ChildFrame templates, Alt-Z/mouse attr, WCBindCapture, Settings host/anchor, WC.AfterCursor cold reload, model picker, badge, footer and dev-load re-run verified")
    return 0


if __name__ == "__main__":
    sys.exit(main())
