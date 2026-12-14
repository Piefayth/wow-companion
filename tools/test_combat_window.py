"""End-to-end real-window combat verification (python -I tools/guard.py tools/test_combat_window.py).

Loads the real Engine.lua, Link.lua, Background.lua, Pages.lua, Rows.lua, SettingsPage.lua,
ToolMouse.lua, ToolPage.lua, FocusArt.lua, Window.lua, WindowKeys.lua, ConvMenu.lua,
JobsModel.lua, Jobs.lua, PanelBuild.lua, Panel.lua, ItemView.lua, Transcript.lua,
Agent.lua, and Checklist.lua, simulating Blizzard's secure FocusEffects (FrameGlow show/hide),
SecureStateDriver ("visibility" only, evaluated on update after regen),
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
  3. Fight exit preserves open ConvMenu drawer in BOTH update orders; synchronous
     Focus loss cancels holds and direction repeats with zero OnUpdate ticks.
  4. Single WCWinCross (no [combat] state driver), decoupled pad.crossDown/crossUp/cancelHold,
     door-down -> row-1-macro-up non-misfire, non-tail-call WCWinPress() inside WC.Press.
  5. Settings tab on p.pad: WCBindCapture pauses overrides, bronze pointer stays visible on
     fact rows (PointerIdle == false), controller dropdown opens ConvMenu, pad.prompts()
     includes DIRPADHORIZONTAL; standalone WowCompanionSettings uses protected WCRowKeyOwner.
  6. Unified Chat pad (Jobs.lua) + single always-shown secure WCWindowMouseClose; container-level
     WC.MarkIgnored enforces WCWindowStop as sole focusable descendant.
  7. Cold-combat reload gated on WC.AfterCursor (waits when Combat restriction outlasts
     PLAYER_REGEN_ENABLED) + live dev-load re-run safety (WindowKeys + SettingsPage + Rows).
  8. Late drag/resize StopMovingOrSizing recovery, WC.ChildFrame late tabs, ItemView pre-build,
     live Open in Settings / Copy last message, BookMap combat chooser, Background WC.SLICE,
     and visible cold Checklist.lua read.
"""
import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
LINK = os.path.join(ROOT, "addon", "WowCompanion_Link")
AGENT = os.path.join(ROOT, "addon", "WowCompanion_Agent")
CHECKLIST = os.path.join(ROOT, "addon", "Harvest_Checklist")


REAL_WINDOW_HARNESS = r"""
NOW = 1000.0
CPU_TIME = 100.0
LOCKDOWN = START_LOCKDOWN == true
MOUSE = false
SECURE_EXEC = false
RESTRICTED = LOCKDOWN and { [1] = true } or {}
EVENT_LOG = {}
BINDINGS = {}
DRIVERS = {}
MENU_UTIL_CALLS = 0
ANCHOR_CALLS = {}
IGNORED_FRAMES = {}
FOCUSABLE_FRAMES = {}
STOP_MOVING_CALLS = 0
STOP_MOVING_IN_COMBAT = 0
PARENTED_IN_COMBAT = 0
EVENT_FRAMES = {}
ALL_FRAMES = {}

local function log(msg) EVENT_LOG[#EVENT_LOG + 1] = msg end

local function checkProtected(f, op)
	if LOCKDOWN and not SECURE_EXEC and f and f.isProtected then
		error("Protected call " .. op .. " on " .. tostring(f.name or f.kind) .. " during combat lockdown", 2)
	end
end

function InCombatLockdown() return LOCKDOWN end
function UnitAffectingCombat() return LOCKDOWN end
function GetTime() return NOW end
function time() return math.floor(NOW) end
date = os.date
function debugprofilestop() return CPU_TIME end
function issecretvalue() return false end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function geterrorhandler() return function(e) error(tostring(e), 0) end end
function IsLoggedIn() return true end
function IsModifierKeyDown() return false end
function IsShiftKeyDown() return false end
function IsModifiedClick() return false end
function GetPhysicalScreenSize() return 1920, 1080 end
function GetCursorPosition() return 500, 500 end
function GetMouseFoci() return {} end
function GetCurrentKeyBoardFocus() return nil end
function BreakUpLargeNumbers(n) return tostring(n) end
function GetMoney() return 500000 end
function UnitFactionGroup() return "Horde" end
function UnitExists() return false end
function PlaySound() end
function CreateColor(r, g, b, a) return { r = r, g = g, b = b, a = a or 1 } end
function CreateAnchor(point, rel, relPoint, x, y) return { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 } end
function PanelTemplates_SetNumTabs(f, n) f.numTabs = n end
function PanelTemplates_SetTab() error("PanelTemplates_SetTab must not be called by Window.lua SelectTab", 2) end
UI_PANEL_LEFT = nil
function ShowUIPanel(f)
	if LOCKDOWN and not SECURE_EXEC then error("ShowUIPanel in combat lockdown", 2) end
	if f and f.name and UIPanelWindows[f.name] and UIPanelWindows[f.name].area == "left" then
		UI_PANEL_LEFT = f
	end
	f:Show()
end
function HideUIPanel(f)
	if not f then return end
	if LOCKDOWN and not SECURE_EXEC then error("HideUIPanel in combat lockdown", 2) end
	if UI_PANEL_LEFT == f then UI_PANEL_LEFT = nil end
	f:Hide()
end
function CloseAllWindows()
	if UI_PANEL_LEFT then HideUIPanel(UI_PANEL_LEFT) end
end
DropdownButtonMixin = { Event = { OnUpdate = "OnUpdate" } }
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = "OnValueChanged" } }

Enum = {
	AddOnRestrictionType = { Combat = 1, Chat = 2 },
	AddOnRestrictionState = { Inactive = 0, Activating = 1, Active = 2 },
	InputDeviceInterfaceType = { Mkb = 0, Gamepad = 1 },
	ItemClass = { Weapon = 2, Armor = 4 },
	TooltipDataLineType = { Blank = 1, SellPrice = 11, ItemName = 22, Separator = 23 },
}
C_InputInterfaceStyle = { GetCurrentStyle = function() return MOUSE and 0 or 1 end }
C_RestrictedActions = { IsAddOnRestrictionActive = function(t) return RESTRICTED[t] == true end }
InputUtil = { IsGamepadUIEnabled = function() return not MOUSE end }
C_Texture = { GetAtlasInfo = function() return { width = 16, height = 16 } end }
C_AddOns = {
	IsAddOnLoaded = function() return true end,
	GetNumAddOns = function() return 0 end,
	GetAddOnInfo = function() return nil end,
	LoadAddOn = function() return false end,
}
C_Timer = { After = function(_, fn) fn() end }
C_Item = { IsItemDataCachedByID = function() return true end, GetItemInfo = function() return "Rugged Leather", "|Hitem:8170|h[Rugged Leather]|h" end, GetItemIconByID = function() return 134400 end, GetItemCount = function() return 0 end }
C_Spell = { GetSpellLink = function(id) return "|Hspell:" .. tostring(id) .. "|h[Spell]|h" end }
C_TooltipInfo = { GetHyperlink = function() return nil end }
C_CurrencyInfo = { GetCoinTextureString = function(c) return tostring(c) .. "c" end }
C_Map = { GetBestMapForUnit = function() return 1411 end, GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end }
PixelUtil = { GetPixelToUIUnitFactor = function() return 1 end }
MenuUtil = {
	CreateContextMenu = function(owner, fn)
		MENU_UTIL_CALLS = MENU_UTIL_CALLS + 1
		if LOCKDOWN then error("MenuUtil.CreateContextMenu called during combat!", 2) end
		if fn then
			local m = {
				CreateTitle = function() end,
				CreateButton = function() return { SetEnabled = function() end } end,
				CreateRadio = function() return { SetEnabled = function() end } end,
			}
			fn(owner, m)
		end
	end,
}

function hooksecurefunc(tbl, name, hook)
	if type(tbl) == "table" and type(name) == "string" then
		local orig = tbl[name]
		tbl[name] = function(...)
			local r = orig and { orig(...) } or {}
			hook(...)
			return unpack(r)
		end
	end
end

BIND_SEQ = 0
function ClearOverrideBindings(owner)
	if LOCKDOWN and not SECURE_EXEC then
		error("ClearOverrideBindings called insecurely in combat on " .. tostring(owner and owner.name or owner), 2)
	end
	BINDINGS[owner] = {}
end
function SetOverrideBindingClick(owner, _, key, btn)
	if LOCKDOWN and not SECURE_EXEC then
		error("SetOverrideBindingClick called insecurely in combat on " .. tostring(owner and owner.name or owner), 2)
	end
	BIND_SEQ = BIND_SEQ + 1
	BINDINGS[owner] = BINDINGS[owner] or {}
	BINDINGS[owner][key] = { btn = btn, seq = BIND_SEQ }
end
function EFFECTIVE_BUTTON(key)
	local best, bestSeq
	for _, map in pairs(BINDINGS) do
		local e = map[key]
		if e and (not bestSeq or e.seq > bestSeq) then
			best, bestSeq = e.btn, e.seq
		end
	end
	return best
end
function COMPETING_OWNERS(key)
	local n = 0
	for _, map in pairs(BINDINGS) do
		if map[key] then n = n + 1 end
	end
	return n
end
BIND_READS = 0
function GetBindingAction(key)
	BIND_READS = BIND_READS + 1
	local btn = EFFECTIVE_BUTTON(key)
	return btn and ("CLICK " .. btn .. ":LeftButton") or ""
end
function COUNT_BINDINGS(owner)
	local n = 0
	for _ in pairs(BINDINGS[owner] or {}) do n = n + 1 end
	return n
end
function TOTAL_BINDINGS()
	local n = 0
	for _, map in pairs(BINDINGS) do
		for _ in pairs(map) do n = n + 1 end
	end
	return n
end
LAST_MACRO_RAN = nil
function PRESS_KEY(key, down)
	local btnName = EFFECTIVE_BUTTON(key)
	if not btnName then return false end
	local b = _G[btnName]
	assert(b, "bound button missing: " .. tostring(btnName))
	b:Click("LeftButton", down)
	return true
end

local function makeHandle(frame)
	return {
		GetFrameRef = function(_, name)
			local target = frame.frameRefs and frame.frameRefs[name]
			return target and makeHandle(target) or nil
		end,
		GetAttribute = function(_, k) return frame:GetAttribute(k) end,
		IsShown = function() return frame:IsShown() end,
		IsVisible = function() return frame:IsVisible() end,
		ClearBindings = function() BINDINGS[frame] = {} end,
		SetBindingClick = function(_, _, key, btn)
			BIND_SEQ = BIND_SEQ + 1
			BINDINGS[frame] = BINDINGS[frame] or {}
			BINDINGS[frame][key] = { btn = btn, seq = BIND_SEQ }
		end,
		GetParent = function() return frame.parent and makeHandle(frame.parent) or nil end,
		Hide = function()
			local prev = SECURE_EXEC
			SECURE_EXEC = true
			frame:Hide()
			SECURE_EXEC = prev
		end,
		Show = function()
			local prev = SECURE_EXEC
			SECURE_EXEC = true
			frame:Show()
			SECURE_EXEC = prev
		end,
		SetAttribute = function(_, k, v) frame.attrs[k] = v end,
	}
end

local function runSnippet(frame, code, extra)
	if not code or code == "" then return end
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	local env = {
		self = makeHandle(frame),
		PlayerInCombat = function() return LOCKDOWN or RESTRICTED[1] == true end,
		pairs = pairs, ipairs = ipairs, tostring = tostring,
	}
	if extra then for k, v in pairs(extra) do env[k] = v end end
	local fn = assert(loadstring(code, "secure-snippet"))
	setfenv(fn, env)
	local ok, err = pcall(fn)
	SECURE_EXEC = prev
	if not ok then error("Secure snippet failed: " .. tostring(err), 2) end
end

function SecureHandlerSetFrameRef(frame, label, target)
	if LOCKDOWN and not SECURE_EXEC then error("SecureHandlerSetFrameRef in combat", 2) end
	frame.frameRefs = frame.frameRefs or {}
	frame.frameRefs[label] = target
	frame.attrs = frame.attrs or {}
	frame.attrs["frameref-" .. label] = target
end

function SecureHandlerWrapScript(frame, handler, header, snippet)
	if LOCKDOWN and not SECURE_EXEC then error("SecureHandlerWrapScript in combat", 2) end
	frame.wrapped = frame.wrapped or {}
	frame.wrapped[handler] = { header = header, snippet = snippet }
end

function RegisterStateDriver(frame, state, expr)
	if LOCKDOWN and not SECURE_EXEC then error("RegisterStateDriver in combat", 2) end
	DRIVERS[#DRIVERS + 1] = { frame = frame, state = state, expr = expr }
	if state == "visibility" and expr == "[combat] show; hide" then
		local prev = SECURE_EXEC
		SECURE_EXEC = true
		frame:SetShown(LOCKDOWN)
		SECURE_EXEC = prev
	end
end

local Region = {}
local function makeRegion(parent, kind, name, template)
	local prot = template and template:find("Secure") ~= nil or false
	local r = setmetatable({
		parent = parent, kind = kind, name = name, template = template,
		isProtected = prot,
		w = 560, h = 340, x = 16, y = 400, text = "", shown = true, alpha = 1,
		enabled = true, level = 1, strata = "DIALOG",
		scripts = {}, hooks = {}, events = {}, attrs = {}, points = {},
		children = {}, frameRefs = {}, wrapped = {},
	}, Region)
	if parent and parent.children then parent.children[#parent.children + 1] = r end
	if name then _G[name] = r end
	ALL_FRAMES[#ALL_FRAMES + 1] = r
	return r
end

local function propagateVisibility(f, wasVis)
	local nowVis = f:IsVisible()
	if nowVis == wasVis then return end
	if nowVis then
		if f.template and f.template:find("SecureHandlerShowHideTemplate") and f.attrs._onshow then
			runSnippet(f, f.attrs._onshow)
		end
		if f.scripts.OnShow then f.scripts.OnShow(f) end
		for _, h in ipairs(f.hooks.OnShow or {}) do h(f) end
	else
		if f.wrapped and f.wrapped.OnHide then
			runSnippet(f, f.wrapped.OnHide.snippet)
		end
		if f.template and f.template:find("SecureHandlerShowHideTemplate") and f.attrs._onhide then
			runSnippet(f, f.attrs._onhide)
		end
		if f.scripts.OnHide then f.scripts.OnHide(f) end
		for _, h in ipairs(f.hooks.OnHide or {}) do h(f) end
	end
	for _, child in ipairs(f.children or {}) do
		if child.shown then propagateVisibility(child, wasVis) end
	end
end

local methods = {
	GetObjectType = function(s) return s.kind end,
	IsObjectType = function(s, k) return s.kind == k end,
	IsProtected = function(s) return s.isProtected == true end,
	IsForbidden = function() return false end,
	GetName = function(s) return s.name end,
	GetParent = function(s) return s.parent end,
	GetChildren = function(s) return unpack(s.children or {}) end,
	GetRegions = function() end,
	SetParent = function(s, p)
		checkProtected(s, "SetParent")
		if s.parent and s.parent.children then
			for i = #s.parent.children, 1, -1 do
				if s.parent.children[i] == s then table.remove(s.parent.children, i) end
			end
		end
		s.parent = p
		if p and p.children then p.children[#p.children + 1] = s end
	end,
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) checkProtected(s, "SetWidth") s.w = w end,
	SetHeight = function(s, h) checkProtected(s, "SetHeight") s.h = h end,
	SetSize = function(s, w, h) checkProtected(s, "SetSize") s.w, s.h = w, h end,
	GetLeft = function(s) return s.x end, GetTop = function(s) return s.y end,
	GetRight = function(s) return s.x + s.w end, GetBottom = function(s) return s.y - s.h end,
	GetCenter = function(s) return s.x + s.w / 2, s.y - s.h / 2 end,
	GetRect = function(s) return s.x, s.y - s.h, s.w, s.h end,
	GetScale = function(s) return s.scale or 1 end, SetScale = function(s, v) checkProtected(s, "SetScale") s.scale = v end,
	GetEffectiveScale = function(s) return s.scale or 1 end,
	GetFrameLevel = function(s) return s.level end, SetFrameLevel = function(s, l) s.level = l end,
	GetFrameStrata = function(s) return s.strata end, SetFrameStrata = function(s, st) s.strata = st end,
	GetAlpha = function(s) return s.alpha end, SetAlpha = function(s, a) s.alpha = a end,
	SetIgnoreParentAlpha = function(s, on) s.ignoreParentAlpha = on and true or false end,
	IsIgnoringParentAlpha = function(s) return s.ignoreParentAlpha == true end,
	GetText = function(s) return s.text end, SetText = function(s, t) s.text = t or "" end,
	GetStringWidth = function(s) return #tostring(s.text or "") * 6 end,
	GetUnboundedStringWidth = function(s) return #tostring(s.text or "") * 6 end,
	GetUnboundedStringWidthForText = function(_, t) return #tostring(t or "") * 6 end,
	GetStringHeight = function() return 14 end,
	GetFont = function() return "font", 12, "" end,
	SetFont = function() end, SetSpacing = function() end, SetIndentedWordWrap = function() end,
	SetShadowColor = function() end, SetShadowOffset = function() end,
	SetFontObject = function(s, f) s.font = f end, CopyFontObject = function() end,
	SetFontString = function(s, fs) s.fontString = fs end,
	GetFontString = function(s) s.fontString = s.fontString or makeRegion(s, "FontString") return s.fontString end,
	SetNormalFontObject = function() end, SetHighlightFontObject = function() end, SetDisabledFontObject = function() end,
	SetTextColor = function(s, r, g, b, a) s.textColor = { r, g, b, a or 1 } end,
	GetTextColor = function(s) local c = s.textColor or { 1, 1, 1, 1 } return c[1], c[2], c[3], c[4] end,
	SetVertexColor = function(s, r, g, b, a) s.vc = { r, g, b, a or 1 } end,
	GetVertexColor = function(s) local c = s.vc or { 1, 1, 1, 1 } return c[1], c[2], c[3], c[4] end,
	SetTexture = function(s, t) s.texture = t end, SetTexCoord = function() end,
	SetTexelSnappingBias = function() end, SetSnapToPixelGrid = function() end, SetBlendMode = function() end,
	SetGradient = function() end, SetRotation = function() end, AddMaskTexture = function() end,
	CreateMaskTexture = function(s) return makeRegion(s, "MaskTexture") end,
	SetOrientation = function() end, SetObeyStepOnDrag = function() end, SetValueStep = function() end,
	SetThumbTexture = function() end, GetThumbTexture = function(s) return makeRegion(s, "Texture") end,
	GetValue = function(s) return s.val or 0 end, GetMinMaxValues = function() return 0, 100 end,
	SetAtlas = function(s, a) s.atlas = a end, GetAtlas = function(s) return s.atlas end,
	SetColorTexture = function(s, r, g, b, a) s.colour = { r, g, b, a } end,
	SetNormalTexture = function() end, SetPushedTexture = function() end,
	SetDisabledTexture = function() end, SetHighlightTexture = function() end,
	SetNormalAtlas = function() end, SetPushedAtlas = function() end,
	SetHighlightAtlas = function() end, SetDisabledAtlas = function() end,
	GetNormalTexture = function(s) return makeRegion(s, "Texture") end,
	GetPushedTexture = function(s) return makeRegion(s, "Texture") end,
	GetHighlightTexture = function(s) return makeRegion(s, "Texture") end,
	GetDisabledTexture = function(s) return makeRegion(s, "Texture") end,
	SetDesaturated = function() end, SetHorizTile = function() end, SetVertTile = function() end,
	SetJustifyH = function() end, SetJustifyV = function() end,
	SetWordWrap = function() end, SetNonSpaceWrap = function() end, SetMaxLines = function() end, SetTextScale = function() end,
	SetThickness = function() end, SetStartPoint = function() end, SetEndPoint = function() end,
	SetBackdrop = function() end, SetBackdropColor = function() end, SetBackdropBorderColor = function() end,
	SetOwner = function() end, SetHyperlink = function() end,
	SetPoint = function(s, ...)
		checkProtected(s, "SetPoint")
		local a1, a2 = ...
		if s.isProtected and type(a2) == "table" and a2.kind == "Texture" then
			error("Protected frame " .. tostring(s.name or s.kind) .. " cannot anchor to a Texture!", 2)
		end
		s.points[#s.points + 1] = { ... }
	end,
	ClearAllPoints = function(s) checkProtected(s, "ClearAllPoints") s.points = {} end,
	SetAllPoints = function(s, to) checkProtected(s, "SetAllPoints") s.allPoints = to or true end,
	GetNumPoints = function(s) return #s.points end, GetPoint = function(s, i) return unpack(s.points[i] or {}) end,
	SetClampedToScreen = function(s, c) s.clamped = c end, IsClampedToScreen = function(s) return s.clamped end,
	SetClampRectInsets = function() end, SetClipsChildren = function(s, on) s.clips = on end,
	SetMovable = function() end, SetResizable = function() end, SetResizeBounds = function() end,
	StartMoving = function(s) checkProtected(s, "StartMoving") s.moving = true end,
	StartSizing = function(s) checkProtected(s, "StartSizing") s.sizing = true end,
	StopMovingOrSizing = function(s)
		STOP_MOVING_CALLS = STOP_MOVING_CALLS + 1
		if LOCKDOWN and not SECURE_EXEC then STOP_MOVING_IN_COMBAT = STOP_MOVING_IN_COMBAT + 1 end
		checkProtected(s, "StopMovingOrSizing")
		s.moving, s.sizing = false, false
	end,
	SetID = function(s, id) s.id = id end, GetID = function(s) return s.id or 0 end,
	SetButtonState = function() end,
	SetEnabled = function(s, on) s.enabled = on and true or false end, IsEnabled = function(s) return s.enabled end,
	Enable = function(s) s.enabled = true end, Disable = function(s) s.enabled = false end,
	EnableMouse = function(s, on) s.mouse = on end, EnableMouseWheel = function() end,
	SetMouseMotionEnabled = function() end, SetMouseClickEnabled = function() end,
	SetMotionScriptsWhileDisabled = function() end,
	RegisterForDrag = function() end, RegisterForClicks = function() end, SetHitRectInsets = function() end,
	SetAutoFocus = function() end, SetHistoryLines = function() end,
	SetMultiLine = function() end, SetMaxLetters = function() end, HighlightText = function() end, SetCursorPosition = function() end,
	SetFocus = function(s) s.hasFocus = true end, ClearFocus = function(s) s.hasFocus = false end,
	HasFocus = function(s) return s.hasFocus == true end, AddHistoryLine = function() end,
	IsHighlightLocked = function(s) return s.highlightLocked == true end,
	LockHighlight = function(s) s.highlightLocked = true end,
	UnlockHighlight = function(s) s.highlightLocked = false end,
	SetVerticalScroll = function(s, v) s.vscroll = v end, GetVerticalScroll = function(s) return s.vscroll or 0 end,
	GetVerticalScrollRange = function(s) return s.vrange or 200 end,
	SetScrollChild = function(s, c) s.scrollChild = c end, UpdateScrollChildRect = function() end,
	SetStatusBarTexture = function() end, SetStatusBarColor = function() end,
	GetStatusBarTexture = function(s) s._sbTex = s._sbTex or makeRegion(s, "Texture") return s._sbTex end,
	SetMinMaxValues = function() end, SetValue = function() end,
	EnableGamePadButton = function() end, EnableKeyboard = function() end, SetPropagateKeyboardInput = function() end,
	SetAttribute = function(s, k, v) s.attrs[k] = v end, GetAttribute = function(s, k) return s.attrs[k] end,
	SetupMenu = function() end, OverrideText = function() end, GenerateMenu = function() end,
	SetDefaultText = function() end, UpdateText = function() end, SetSelectionText = function() end,
	RegisterCallback = function() end, SetSteppersShown = function() end, Init = function() end,
	OnStepperClicked = function() end, SignalUpdate = function() end, MouseDown = function() end, MouseUp = function() end,
	IsShown = function(s) return s.shown == true end,
	IsVisible = function(s)
		local f = s
		while f do
			if not f.shown then return false end
			f = f.parent
		end
		return true
	end,
	Show = function(s)
		checkProtected(s, "Show")
		local was = s:IsVisible()
		s.shown = true
		propagateVisibility(s, was)
	end,
	Hide = function(s)
		checkProtected(s, "Hide")
		local was = s:IsVisible()
		s.shown = false
		if s.onHideLog then log(s.onHideLog) end
		propagateVisibility(s, was)
	end,
	SetShown = function(s, on)
		if on then s:Show() else s:Hide() end
	end,
	CreateTexture = function(s) return makeRegion(s, "Texture") end,
	CreateFontString = function(s, n, layer, tpl)
		if n ~= nil and type(n) ~= "string" then error("bad argument #1 to 'CreateFontString' (string expected, got " .. type(n) .. ")", 2) end
		if layer ~= nil and type(layer) ~= "string" then error("bad argument #2 to 'CreateFontString' (string expected, got " .. type(layer) .. ")", 2) end
		if tpl ~= nil and type(tpl) ~= "string" then error("bad argument #3 to 'CreateFontString' (string expected, got " .. type(tpl) .. ")", 2) end
		return makeRegion(s, "FontString")
	end,
	CreateLine = function(s) return makeRegion(s, "Line") end,
	SetScript = function(s, k, fn) s.scripts[k] = fn end,
	GetScript = function(s, k) return s.scripts[k] end,
	HookScript = function(s, k, fn) s.hooks[k] = s.hooks[k] or {} s.hooks[k][#s.hooks[k] + 1] = fn end,
	RegisterEvent = function(s, ev) s.events[ev] = true EVENT_FRAMES[s] = true end,
	UnregisterEvent = function(s, ev) s.events[ev] = nil end,
	UnregisterAllEvents = function(s) s.events = {} end,
	Click = function(s, btn, down)
		if down == nil then down = true end
		if s.template and s.template:find("SecureHandlerClickTemplate") and s.attrs._onclick then
			runSnippet(s, s.attrs._onclick, {
				button = btn or "LeftButton",
				down = down,
				PlayerInCombat = function() return LOCKDOWN end,
			})
			for _, h in ipairs(s.hooks.OnClick or {}) do h(s, btn or "LeftButton", down) end
			return
		end
		if s.wrapped and s.wrapped.PreClick then
			runSnippet(s, s.wrapped.PreClick.snippet, {
				owner = makeHandle(s.wrapped.PreClick.header),
				button = btn or "LeftButton",
				down = down,
				PlayerInCombat = function() return LOCKDOWN end,
			})
		end
		if s.scripts.PreClick then s.scripts.PreClick(s, btn or "LeftButton", down) end
		-- Faithful SecureActionButtonTemplate macro dispatch on useOnKeyDown edge
		if s.attrs.type == "macro" then
			local onDown = s.attrs.useOnKeyDown ~= false
			local text = s.attrs.macrotext
			if text and text ~= "" and down == onDown then
				LAST_MACRO_RAN = text
				local run = text:match("^/run (.+)$")
				if run then assert(loadstring(run))() end
			end
		end
		if s.scripts.OnClick then s.scripts.OnClick(s, btn or "LeftButton", down) end
		for _, h in ipairs(s.hooks.OnClick or {}) do h(s, btn or "LeftButton", down) end
		if s.scripts.PostClick then s.scripts.PostClick(s, btn or "LeftButton", down) end
	end,
}
Region.__index = function(s, k)
	if methods[k] then return methods[k] end
	return nil
end

UIParent = makeRegion(nil, "Frame", "UIParent")
-- Faithful Blizzard_UIParent/UIParent.lua:5-11 + Blizzard_Game/Shared/Game.lua:91-93:
-- UIParent:Show() triggers UI.TopLevelParentShown -> CloseAllWindows() -> HideUIPanel(left) securely!
UIParent:SetScript("OnShow", function()
	EventRegistry:TriggerEvent("UI.TopLevelParentShown")
end)
UIParent:SetScript("OnHide", function()
	EventRegistry:TriggerEvent("UI.TopLevelParentHidden")
end)
GameTooltip = makeRegion(UIParent, "Frame", "GameTooltip")
GameTooltip.SetOwner = function() end
GameTooltip.SetText = function() end
GameTooltip.AddLine = function() end
GameTooltip.IsOwned = function() return false end
GameTooltip.SetHyperlink = function() end
UIPanelWindows = {}
UISpecialFrames = {}
SlashCmdList = {}
PlaySoundFile = function() return false end
GetBindingKey = function() end
SetBinding = function() end
SetBindingClick = function() end
GetBindingName = function(a) return a end
SaveBindings = function() end
GetCurrentBindingSet = function() return 1 end
GetFramerate = function() return 60 end
GamepadReticle = makeRegion(UIParent, "Frame", "GamepadReticle")
GamepadReticle.shown = true
GamepadMainActionBarFrame = makeRegion(UIParent, "Frame", "GamepadMainActionBarFrame", "SecureFrameTemplate")
GamepadMainActionBarFrame.shown = true
EventRegistry = {
	cbs = {},
	RegisterCallback = function(s, ev, fn, owner)
		s.cbs[ev] = s.cbs[ev] or {}
		s.cbs[ev][#s.cbs[ev] + 1] = { fn = fn, owner = owner }
	end,
	UnregisterCallback = function(s, ev, owner)
		local list = s.cbs[ev]
		if not list then return end
		for i = #list, 1, -1 do
			if list[i].owner == owner then table.remove(list, i) end
		end
	end,
	TriggerEvent = function(s, ev, ...)
		for _, c in ipairs(s.cbs[ev] or {}) do c.fn(c.owner, ...) end
	end,
}
EventRegistry:RegisterCallback("UI.TopLevelParentShown", function()
	CloseAllWindows()
end, "Blizzard_Game")

function CreateFont(name) return makeRegion(nil, "Font", name) end
for _, fn in ipairs({
	"GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
	"GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2",
	"WowCompanionChatHead", "WowCompanionChatBody",
}) do CreateFont(fn) end
GRAY_FONT_COLOR = { r = 0.5, g = 0.5, b = 0.5 }

local function underBuiltWindow(p)
	local win = _G.WowCompanionLog
	while p do
		if p == win then return true end
		p = p.parent
	end
	return false
end
CHECK_LATE_TAB_PARENTED = false
function CreateFrame(kind, name, parent, template)
	if LOCKDOWN and not SECURE_EXEC then
		if template and template:find("Secure") then
			error("Protected CreateFrame(" .. tostring(name or template) .. ") during combat lockdown", 2)
		end
		if parent ~= nil and (CHECK_PARENTED or underBuiltWindow(parent)) then
			PARENTED_IN_COMBAT = PARENTED_IN_COMBAT + 1
			error("Parented CreateFrame(" .. tostring(name or kind) .. ") during combat lockdown!", 2)
		end
	elseif CHECK_LATE_TAB_PARENTED and parent ~= nil and underBuiltWindow(parent) and not (template and template:find("Secure")) then
		error("Parented CreateFrame(" .. tostring(name or kind) .. ") under built window (must use WC.ChildFrame)!", 2)
	end
	local f = makeRegion(parent, kind, name, template)
	if template and (template:find("FocusFramesInterfaceTemplate") or template:find("ButtonFrameTemplate")) then
		f.FrameGlow = makeRegion(f, "Frame")
		f.FrameGlow.GlowTexture = makeRegion(f.FrameGlow, "Texture")
		f.FrameGlow.shown = false
		f.LeftJumpHint = makeRegion(f, "Frame")
		f.LeftJumpHint.shown = false
		f.RightJumpHint = makeRegion(f, "Frame")
		f.RightJumpHint.shown = false
		f.FocusJumpHint = makeRegion(f, "Frame")
		f.FocusJumpHint.shown = false
		f.EndFocus = function() error("Insecure code must NEVER call EndFocus()!", 2) end
	end
	if template and template:find("GamepadBaseDialogTemplate") then
		f:HookScript("OnShow", function(self)
			if not MOUSE and not GamepadMode.FrameControlsManager._bypassBaseDialog then
				local prev = SECURE_EXEC
				SECURE_EXEC = true
				GamepadMode.FrameControlsManager:FrameShown(self)
				SECURE_EXEC = prev
			end
		end)
		f:HookScript("OnHide", function(self)
			if not self:IsShown() and not MOUSE then
				local prev = SECURE_EXEC
				SECURE_EXEC = true
				GamepadMode.FrameControlsManager:FrameHidden(self)
				SECURE_EXEC = prev
			end
		end)
	end
	if template and template:find("ButtonFrameTemplate") then
		f.NineSlice = makeRegion(f, "Frame")
		for _, n in ipairs({ "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
			"TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }) do
			f.NineSlice[n] = makeRegion(f.NineSlice, "Texture")
		end
		f.Bg = makeRegion(f, "Texture")
		f.Inset = makeRegion(f, "Frame")
		f.TitleContainer = makeRegion(f, "Frame")
		f.CloseButton = makeRegion(f, "Button")
		f.SetTitle = function() end
	end
	if template and parent == nil then
		-- WC.ChildFrame creates parentless before SetParent; any template whose OnLoad/OnShow
		-- indexes self:GetParent() (e.g. PanelTopTabButtonTemplate -> SharedUIPanelTemplates.lua:265)
		-- crashes in live WoW. Only templates verified parentless-safe in docs/wow-ui-source are allowed.
		local PARENTLESS_SAFE = {
			SecureFrameTemplate = true,
			SecureActionButtonTemplate = true,
			SecureHandlerStateTemplate = true,
			SecureHandlerClickTemplate = true,
			SecureHandlerShowHideTemplate = true,
			InputIconTextureFrameTemplate = true,
		}
		for part in template:gmatch("[^,%s]+") do
			if not PARENTLESS_SAFE[part] then
				error("parentless CreateFrame with unverified template: " .. tostring(part), 2)
			end
		end
	end
	if template and template:find("Metal2DropdownWithSteppersAndLabelTemplate") then
		f.Dropdown = makeRegion(f, "Button")
		f.Dropdown.Text = makeRegion(f.Dropdown, "FontString")
		f.DecrementButton = makeRegion(f, "Button")
		f.IncrementButton = makeRegion(f, "Button")
		f.Label = makeRegion(f, "FontString")
		f.Init = function() end
	end
	return f
end

GamepadMode = {
	FrameControlsManager = {
		isUIFocused = false,
		focusedFrame = nil,
		shownFrames = {},
		_focus = function(self, f)
			local prev = SECURE_EXEC
			SECURE_EXEC = true
			if self.focusedFrame and self.focusedFrame ~= f and self.focusedFrame.FrameGlow then
				self.focusedFrame.FrameGlow:Hide()
			end
			self.isUIFocused = f ~= nil
			self.focusedFrame = f
			if f and f.FrameGlow then f.FrameGlow:Show() end
			SECURE_EXEC = prev
			EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
		end,
		FrameHidden = function(self, f)
			if LOCKDOWN and not SECURE_EXEC then error("FrameHidden called in combat lockdown", 2) end
			for i = #self.shownFrames, 1, -1 do
				if self.shownFrames[i] == f then table.remove(self.shownFrames, i) end
			end
			if self.focusedFrame == f then
				local prev = SECURE_EXEC
				SECURE_EXEC = true
				if f.FrameGlow then f.FrameGlow:Hide() end
				SECURE_EXEC = prev
				if #self.shownFrames > 0 and self.isUIFocused then
					self:_focus(self.shownFrames[1])
				else
					self.focusedFrame = nil
					self.isUIFocused = false
					EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
				end
			elseif #self.shownFrames == 0 then
				self.focusedFrame = nil
				self.isUIFocused = false
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
		end,
		FrameShown = function(self, f, _, shouldFocus)
			if LOCKDOWN and not SECURE_EXEC then error("FrameShown called in combat lockdown", 2) end
			for _, cur in ipairs(self.shownFrames) do
				if cur == f then return false end
			end
			self.shownFrames[#self.shownFrames + 1] = f
			-- Sort left-to-right: WowCompanionLog before WowCompanionPanel
			table.sort(self.shownFrames, function(a, b)
				local ax = a.name == "WowCompanionPanel" and 590 or (a.x + a.w / 2)
				local bx = b.name == "WowCompanionPanel" and 590 or (b.x + b.w / 2)
				return ax < bx
			end)
			if shouldFocus == nil then shouldFocus = true end
			self.isUIFocused = true
			if shouldFocus then
				self:_focus(f)
			else
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
			return true
		end,
		FocusNextFrame = function(self)
			for i, f in ipairs(self.shownFrames) do
				if f == self.focusedFrame and i < #self.shownFrames then
					local nxt = self.shownFrames[i + 1]
					if nxt:IsShown() then self:_focus(nxt); return true end
					return false
				end
			end
			return false
		end,
		FocusPreviousFrame = function(self)
			for i, f in ipairs(self.shownFrames) do
				if f == self.focusedFrame and i > 1 then
					local prv = self.shownFrames[i - 1]
					if prv:IsShown() then self:_focus(prv); return true end
					return false
				end
			end
			return false
		end,
	},
}
SMART_NAV_INPUT_DIRECTION = { Up = 1, Down = 2, Left = 3, Right = 4 }
SmartNavigation = {
	currentButton = nil,
	Pointer = makeRegion(UIParent, "Frame"),
	UpdateParent = function()
		if LOCKDOWN or RESTRICTED[1] then error("SmartNavigation:UpdateParent called under combat restriction", 2) end
	end,
	SetTargetButtonForFrame = function(_, _, btn)
		if LOCKDOWN or RESTRICTED[1] then error("SmartNavigation:SetTargetButtonForFrame called under combat restriction", 2) end
		if btn then
			SmartNavigation.currentButton = btn
			log("aim:" .. tostring(btn.name or btn.kind))
		end
	end,
	SelectButton = function() end,
	ClearActiveFrames = function() end,
	UpdateCursorColor = function() end,
	SetOverrideIconAtlas = function() end,
	ClearOverrideIconAtlas = function() end,
}
SmartNavigation.Pointer.Icon = { Cursor = makeRegion(SmartNavigation.Pointer, "Texture") }
function SmartNavigation_MarkFrameFocusable(f)
	if LOCKDOWN or RESTRICTED[1] then error("MarkFrameFocusable under combat restriction", 2) end
	FOCUSABLE_FRAMES[f] = true
end
function SmartNavigation_MarkFrameIgnored(f)
	if LOCKDOWN or RESTRICTED[1] then error("MarkFrameIgnored under combat restriction", 2) end
	IGNORED_FRAMES[f] = true
end
function SmartNavigation_AddIgnoreInputNavigationOverride()
	if LOCKDOWN or RESTRICTED[1] then error("HoldCursor under combat restriction", 2) end
end
function SmartNavigation_MarkScrollFrameMaintainPreviousButtonOnScroll() end
function SmartNavigation_SetCustomCursorAnchorPointForFrame(f, anchor)
	if LOCKDOWN or RESTRICTED[1] then error("SetCursorAnchor under combat restriction", 2) end
	ANCHOR_CALLS[#ANCHOR_CALLS + 1] = { frame = f, x = anchor.x, to = anchor.rel }
end

function START_FOCUS(w)
	local m = GamepadMode.FrameControlsManager
	local found = false
	for _, f in ipairs(m.shownFrames) do if f == w then found = true break end end
	if not found then m.shownFrames[#m.shownFrames + 1] = w end
	m:_focus(w)
end
function END_FOCUS(w)
	local m = GamepadMode.FrameControlsManager
	m.isUIFocused = false
	m.focusedFrame = nil
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	if w and w.FrameGlow then w.FrameGlow:Hide() end
	SECURE_EXEC = prev
	EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
end
function SWITCH_TO_MOUSE_REAL()
	GamepadMode.FrameControlsManager.isUIFocused = false
	GamepadMode.FrameControlsManager.focusedFrame = nil
	GamepadMode.FrameControlsManager.shownFrames = {}
	MOUSE = true
	FIRE_EVENT("INPUT_DEVICE_INTERFACE_TRANSITION")
end
function SWITCH_TO_GAMEPAD_REAL()
	MOUSE = false
	FIRE_EVENT("INPUT_DEVICE_INTERFACE_TRANSITION")
end
function ENTER_COMBAT_LATE(withDriver)
	LOCKDOWN = true
	RESTRICTED[1] = true
	FIRE_EVENT("PLAYER_REGEN_DISABLED")
	if withDriver then SET_COMBAT_DRIVER(true) end
end
function FIRE_EVENT(ev, ...)
	for f in pairs(EVENT_FRAMES) do
		if f.events[ev] and f.scripts.OnEvent then f.scripts.OnEvent(f, ev, ...) end
	end
end
function SET_COMBAT_DRIVER(on)
	for _, d in ipairs(DRIVERS) do
		if d.state == "fight" and d.frame.attrs["_onstate-fight"] then
			runSnippet(d.frame, d.frame.attrs["_onstate-fight"], { newstate = on and "combat" or "free" })
		elseif d.state == "visibility" and d.expr == "[combat] show; hide" then
			local prev = SECURE_EXEC
			SECURE_EXEC = true
			d.frame:SetShown(on)
			SECURE_EXEC = prev
		end
	end
end
function ENTER_COMBAT()
	FIRE_EVENT("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Activating)
	LOCKDOWN = true
	RESTRICTED[1] = true
	FIRE_EVENT("PLAYER_REGEN_DISABLED")
	SET_COMBAT_DRIVER(true)
end
function LEAVE_COMBAT()
	LOCKDOWN = false
	RESTRICTED[1] = false
	SET_COMBAT_DRIVER(false)
	FIRE_EVENT("PLAYER_REGEN_ENABLED")
	FIRE_EVENT("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Inactive)
end

WowCompanionDB = {}
WowCompanionAgentDB = {}
WowCompanion_Glyph = function(k) return "[" .. k .. "]" end
VIEW_SLOT = ""
function WowCompanion_ViewSlot() return VIEW_SLOT end
function WowCompanion_SetConversation(slot)
	VIEW_SLOT = slot
	if WC and WC.Panel and WC.Panel.OnConversation then WC.Panel.OnConversation(slot) end
end
STRIP_CMDS = {}
WowCompanion_Strip = { Command = function(cmd) STRIP_CMDS[#STRIP_CMDS + 1] = cmd end }
"""

POST_ENGINE_STUBS = r"""
WC.Perf = {
	Wrap = function(_, fn) return fn end,
	Call = function(_, fn, ...) return pcall(fn, ...) end,
}
WC.Say = function() end
WC.Problem = function(msg) error("WC.Problem: " .. tostring(msg), 2) end
WC.Problems = function() return {} end
WC.ProviderProblems = function() return {} end
WC.Chat = { Line = function() end }
WC.Tap = { Fire = function() end }
WC.Pad = { State = function() return nil, {} end, Chord = function() return {} end }
WC.Companion = {
	LOG_KEEP = 300,
	modules = function() return {} end,
	clear = function() end,
	compacting = function() return false end,
	CanRename = function() return true end,
	Rename = function() RENAMED = (RENAMED or 0) + 1 end,
	ConvList = function() end,
	seen = function() end,
}
WC.CanType = function() return false end
"""

POST_LINK_STUBS = r"""
WC.Link.UNHEARD = "companion not heard from"
WC.Link.Unheard = function() return nil end
WC.Link.SetUnread = function() end
WC.Link.Settings = function() return { talk = "PADBACK", feedback = "beep", engines = { "whisper" }, mics = { "Mic" } } end
WowCompanion_Strip = { Command = function() end }
WowCompanionLinkDB = { loads = 1 }
"""

TEST_SUITE = r"""
local win
WC.Companion.built = function() return win end
WC.Companion.window = function()
	if not win then win = WC.Window.buildLog() end
	return win
end

-- Two real ToolPage tabs (Errands + Counter) with a door->row-1-macro subplace, plus Compendium
local errandsTool, errandsPage, counterTool, counterPage
SECURE_ACT_COUNT = 0
WC.Companion.AddTab("Errands", function(p)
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

WC.Companion.AddTab("Counter", function(p)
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
WC.Companion.AddTab("Compendium", function(p)
	p.pad = {
		first = function() return p.host.stop end,
		move = function(_, dy) compMoves = compMoves + dy end,
		prompts = function() return {} end,
	}
end, { combat = true })

-- Add a fact row to Settings so we verify bronze pointer visibility on fact rows!
WC.SettingsPage.Add({ kind = "fact", section = "Status", order = 1, key = "test_fact", label = "State",
	value = function() return "connected" end, text = "Current companion status." })

win = WC.Companion.window()
assert(not errandsPage.failed, "Errands tab fill failed: " .. tostring(errandsPage.failed))
assert(not counterPage.failed, "Counter tab fill failed: " .. tostring(counterPage.failed))
win:Show()
local winKeysFrame = WC.Kept("Agent/WindowKeys").keys
local rowsK = WC.Kept("Rows")
local function tickWindowKeys(dt)
	if winKeysFrame:IsVisible() then winKeysFrame.scripts.OnUpdate(winKeysFrame, dt or 0.05) end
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
	assert(not winKeysFrame:IsShown(), "idle input driver still active")
	local prompts, reads, calls = WC.Window.KeyPrompts, BIND_READS, 0
	WC.Window.KeyPrompts = function(w) calls = calls + 1 return prompts(w) end
	for i = 1, 600 do
		tickWindowKeys(1/60)
		WCJobsKeys.scripts.OnUpdate(WCJobsKeys, 1/60)
	end
	WC.Window.KeyPrompts = prompts
	assert(BIND_READS == reads and calls > 1 and calls <= 50, "idle binding reads or prompt churn")
	ClearOverrideBindings(win)
	FIRE_EVENT("UPDATE_BINDINGS")
	assert(COUNT_BINDINGS(win) == 11 and BIND_READS > reads)
	assert(PRESS_KEY("PADDDOWN", true) and winKeysFrame:IsShown())
	tickWindowKeys(.05)
	assert(PRESS_KEY("PADDDOWN", false))
	tickWindowKeys(.05)
	assert(not winKeysFrame:IsShown())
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
win.SelectTab(errIdx)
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
win.SelectTab(setIdx)
tickWindowKeys(0.05)
assert(WC.Window.PointerIdle() == false, "Settings tab must keep bronze pointer visible (for fact rows too)!")
assert(SmartNavigation.currentButton == win.windowStop, "Settings tab keeps SmartNavigation on WCWindowStop")
do
	local mouse, focused, pointer = WC.Mouse, WC.IsFocused, SmartNavigation.Pointer
	local tex = pointer.Icon.Cursor
	local function repaint(label, alpha)
		pointer:Show()
		assert(select(4, tex:GetVertexColor()) == alpha, label)
		pointer:SetPoint()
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
	win.SelectTab(chatIdx)
	repaint("Chat", 0)
	win.SelectTab(tabByName("Compendium"))
	repaint("Compendium: Thrall", 0)
	win.SelectTab(setIdx)
	repaint("back to Settings", 1)
end
-- Companion Rows.lua must ignore rows inside WowCompanionLog!
tickRows(0.1)
assert(COUNT_BINDINGS(_G.WCRowKeyOwner) == 0, "Rows.lua must never bind keys for Companion-hosted Settings")
-- Step through Settings rows with d-pad down -> moves win.cursorAnchor to each row AND keeps settingsPage.host (never stale pages[2].host!)
local prevPt = win.cursorAnchor.points[#win.cursorAnchor.points]
assert(PRESS_KEY("PADDDOWN", true) and PRESS_KEY("PADDDOWN", false))
assert(WC.Kept("SettingsPage").padHost == win.pages[setIdx].host and win.pages[setIdx].host ~= win.pages[2].host,
	"Settings pad.move must pass settingsPage.host, never stale pages[2].host!")
local nextPt = win.cursorAnchor.points[#win.cursorAnchor.points]
assert(nextPt and nextPt[2] ~= (prevPt and prevPt[2]), "PADDDOWN on Settings must move w.cursorAnchor to next row")
-- Verify DIRPADHORIZONTAL prompt and ConvMenu dropdown opening on adjustable Settings row
local sawHoriz, sawDropdown = false, false
for _ = 1, 20 do
	local prompts = win.pages[setIdx].pad.prompts()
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
win.SelectTab(chatIdx)
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == win,
	"switching off Settings must clear w.cursorAnchor back to win!")
win.SelectTab(setIdx)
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
assert(win.currentTab == chatIdx, "combat entry must switch off Settings to Chat")
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == win,
	"combat entry off Settings must clear w.cursorAnchor back to win!")
LEAVE_COMBAT()
win.SelectTab(setIdx)
tickWindowKeys(0.05)

-- Standalone WowCompanionSettings: Rows.lua binds WCRowKeyOwner and clears securely on late combat!
WC.SettingsPage.Toggle(true)
local standalone = _G.WowCompanionSettings
assert(standalone and standalone:IsShown())
local sRow
for _, r in ipairs(rowsK.rows) do
	if r.rowStep and r:IsVisible() then sRow = r break end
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
win.SelectTab(setIdx)
tickWindowKeys(0.05)
ENTER_COMBAT_LATE(true)
assert(win.currentTab == chatIdx, "late combat entry must switch off Settings to Chat")
assert(SmartNavigation.currentButton == win.windowStop and win.windowStop:IsVisible(),
	"SmartNavigation.currentButton stays on visible WCWindowStop across late combat entry!")
assert(win.Tabs[setIdx]:GetAlpha() == WC.Style.DIM_ALPHA, "disabled Settings tab reuses WC.Style.DIM_ALPHA")
assert(WC.Window.PointerIdle() == true, "Chat tab hides bronze pointer")
do
	local focused = WC.IsFocused
	WC.IsFocused = function() return false end
	WC.FocusArt.Sync()
	assert(WC.Window.PointerIdle() and select(4,SmartNavigation.Pointer.Icon.Cursor:GetVertexColor()) == 0)
	WC.IsFocused = focused
end
-- R1 from Chat in combat -> Errands, still on WCWindowStop
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win.currentTab == errIdx and SmartNavigation.currentButton == win.windowStop)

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
win.SelectTab(errIdx)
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
assert(win.currentTab == errIdx and win.cursorAnchor.points[#win.cursorAnchor.points][2] == errSpotBefore,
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
assert(COUNT_BINDINGS(win) == 11 and win.currentTab == errIdx,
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
assert(win.currentTab == errIdx, "Alt-Z flicker must preserve active tab")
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
RESTRICTED[1] = false
FIRE_EVENT("PLAYER_REGEN_ENABLED")
FIRE_EVENT("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Inactive)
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
win.SelectTab(cntIdx)
assert(#ANCHOR_CALLS == 0, "combat tab switch must not call wrapped SmartNavigation SetCursorAnchor")
local cntSpot = win.cursorAnchor.points[#win.cursorAnchor.points][2]
assert(cntSpot and cntSpot ~= errSpotBefore and cntSpot ~= win, "Errands -> Counter must move win.cursorAnchor to Counter")
win.SelectTab(chatIdx)
assert(win.cursorAnchor.points[#win.cursorAnchor.points][2] == win, "Counter -> Chat resets win.cursorAnchor to win")

-- Late AddTab under lockdown defers and materializes parentless after regen
PARENTED_IN_COMBAT = 0
local lateRan = false
WC.Companion.AddTab("LateTab", function() lateRan = true end, { combat = true })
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
win.SelectTab(chatIdx)
WC.Panel.Open({
	title = "Three Rows",
	sections = {
		{ kind = "list", label = "Items", entries = {
			{ label = "First row", to = "settings" },
			{ label = "Second row", to = "item:14047" },
			{ label = "Third row", to = "item:4306" },
		} },
	},
})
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
-- L1/R1 Chat -> Compendium -> Chat in combat hides and restores Panel cleanly!
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win.currentTab ~= chatIdx and not pRoot:IsShown(), "Switching to Compendium in combat must hide Panel cleanly")
assert(GamepadMode.FrameControlsManager.focusedFrame == win and #GamepadMode.FrameControlsManager.shownFrames == 1)
assert(PRESS_KEY("PADLSHOULDER", true) and PRESS_KEY("PADLSHOULDER", false))
assert(win.currentTab == chatIdx and pRoot:IsShown() and GamepadMode.FrameControlsManager.focusedFrame == win and win.FrameGlow:IsShown(),
	"Returning to Chat in combat must restore Panel passively while Chat keeps focus")
-- D-pad Left/Right conversation switch in combat hides Panel on a slot without one and re-shows passively on a slot with one!
local panelUI = WC.Kept("Agent/Panel").ui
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
-- Triangle on Chat opens Chat More drawer with Copy last message dimmed
win.messages.rows = { { raw = { "last line" } } }
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
local copyEntry, closePanelEntry
for _, e in ipairs(_G.WCConvMenu.list or {}) do
	if e[1] == "Copy last message" then copyEntry = e end
	if e[1] == "Close panel" then closePanelEntry = e end
end
assert(copyEntry and WC.CombatOff(copyEntry) == "Fight", "Copy last message must dim with Fight")
assert(closePanelEntry and WC.CombatOff(closePanelEntry) == "Fight", "Close panel must dim with Fight in combat")
assert(PRESS_KEY("PAD2", true) and not WC.ConvMenu.Open())
win.messages.rows = {}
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
-- Out of combat: Circle at Panel root closes the Companion window (both panes hide cleanly) while keeping the panel open!
assert(GamepadMode.FrameControlsManager:FocusNextFrame() and WC.Panel.Focused())
assert(PRESS_KEY("PAD2", true) and not win:IsShown() and not pRoot:IsShown())
assert(WC.Panel.IsOpen() and #GamepadMode.FrameControlsManager.shownFrames == 0 and TOTAL_BINDINGS() == 0,
	"Circle at Panel root out of combat must close the Companion window cleanly while keeping the panel open")
-- Let the native dialog show callbacks choose focus. Forcing START_FOCUS(win)
-- here would hide a takeover by the restored side panel.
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
WC.Panel.Open({ title = "Quiet Arrival", sections = { { kind = "facts", rows = { { kind = "count", label = "N", n = 1 } } } } })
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
-- Closed panel with saved history: Chat More groups Panel (N) cleanly, holding Open panel + Earlier panels (N)!
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
local panelMenu
for _, e in ipairs(_G.WCConvMenu.list or {}) do
	if e[1] == "Panel (2)" then panelMenu = e end
end
assert(panelMenu, "Chat More must offer Panel (2) submenu when panel is closed with history")
panelMenu[2]()
local openEntry, histEntry
for _, e in ipairs(_G.WCConvMenu.list or {}) do
	if e[1] == "Open panel: Quiet Arrival" then openEntry = e end
	if e[1] == "Earlier panels (2)" then histEntry = e end
end
assert(openEntry and openEntry.noCombat == true, "Panel submenu must offer Open panel: <title> when panel is closed")
assert(histEntry and histEntry.noCombat == true, "Panel submenu must offer Earlier panels (N) when panel is closed")
WC.ConvMenu.Close()
openEntry[2]()
assert(WC.Panel.IsOpen() and pRoot:IsShown() and WC.Panel.Focused(), "Open panel from Chat More must reopen and focus panel")
WC.Panel.Close()
assert(not pRoot:IsShown())
histEntry[2]()
assert(WC.Panel.IsOpen() and pRoot:IsShown() and WC.Panel.Focused(), "Earlier panels from Chat More must reopen into history picker")
WC.Panel.Close()
assert(not pRoot:IsShown())

-- CopyText closes on combat and window hide
WC.Transcript.CopyText("hello")
assert(_G.WowCompanionCopyFrame:IsShown())
ENTER_COMBAT()
assert(not _G.WowCompanionCopyFrame:IsShown())
LEAVE_COMBAT()

-- ToolPage non-secure hold row AND door navigation both work in combat (ToolPage:PadActive allows combat)!
ENTER_COMBAT()
win.SelectTab(errIdx)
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
win.SelectTab(errIdx)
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
	for _, down in ipairs(b.hooks.OnMouseDown) do down(b, "LeftButton") end
	assert(b.down)
	local concat = table.concat
	table.concat = error
	for i=1,600 do b:Position() end
	table.concat = concat
	assert(b.down)
	marker.x = marker.x + 1
	b:Position()
	assert(not b.down)
	assert(WC.MousePreview(false))
end

-- Background normal headroom slice (WC.SLICE)
local bgK = WC.Kept("Background")
local normalRan, combatRan, combatBudget = 0, 0, nil
WC.Background(function() normalRan = normalRan + 1 return false end)
WC.Background(function(stop) combatRan = combatRan + 1 combatBudget = stop - CPU_TIME return false end, nil, true, true)
local runs, queue = 0, bgK.deferred
WC.Schedule({step=function() runs = runs + 1 return true end}, 1)
ENTER_COMBAT()
bgK.lastStart = nil
bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
assert(normalRan == 0 and combatRan == 1 and math.abs(combatBudget - WC.SLICE) < 0.001)
assert(runs == 0 and queue.head and queue == bgK.deferred)
LEAVE_COMBAT()
bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
assert(runs == 1 and not queue.head and queue == bgK.deferred)

-- Capture pre-dev-load hook identities so DEV_LOAD_RERUN_ASSERT proves closures were replaced!
local preHooks = WC.Kept("Agent/WindowKeys").hooks
PRE_DEVLOAD_GLOW_FN = preHooks and preHooks.glowHide
PRE_DEVLOAD_WIN_FN = preHooks and preHooks.winHide
PRE_DEVLOAD_REFRESH_FN = EventRegistry.cbs["Gamepad.RefreshFrameFocus"] and EventRegistry.cbs["Gamepad.RefreshFrameFocus"][1] and EventRegistry.cbs["Gamepad.RefreshFrameFocus"][1].fn
assert(PRE_DEVLOAD_GLOW_FN and PRE_DEVLOAD_WIN_FN and PRE_DEVLOAD_REFRESH_FN)

return "ok"
"""

DEV_LOAD_RERUN_ASSERT = r"""
-- Finding 7 + audit5 Finding 4: After re-running WindowKeys.lua, SettingsPage.lua, Rows.lua, and Transcript.lua,
-- singletons are reused, KeptHooks route to the NEW run's closures without stacking, and Settings p.pad still works!
local win = WC.Companion.built()
START_FOCUS(win)
local setIdx
for i, tab in ipairs(win.Tabs) do
	if tab.Text:GetText() == "Settings" then setIdx = i end
end
win.SelectTab(setIdx)
assert(WC.Window.PointerIdle() == false, "Settings pointer visibility must survive dev-load")
assert(PRESS_KEY("PADDDOWN", true) and PRESS_KEY("PADDDOWN", false), "Settings pad must survive dev-load")
assert(COUNT_BINDINGS(win) == 11, "single owner bindings must survive dev-load")
-- Verify WindowKeys.lua re-run re-bound FrameGlow OnHide, win OnHide, and Gamepad.RefreshFrameFocus to NEW closures!
local wkK = WC.Kept("Agent/WindowKeys")
assert(wkK.hooks.glowHide ~= PRE_DEVLOAD_GLOW_FN and wkK.hooks.winHide ~= PRE_DEVLOAD_WIN_FN,
	"WindowKeys.lua dev-load must re-bind KeptHook targets to the new run's focus handler")
local rCbs = EventRegistry.cbs["Gamepad.RefreshFrameFocus"] or {}
assert(#rCbs == 1 and rCbs[1].fn ~= PRE_DEVLOAD_REFRESH_FN,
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
-- Verify Transcript.lua re-run uses WC.KeptHook (no stacked raw HookScript on win OnHide!)
local hooksBefore = #(win.hooks.OnHide or {})
WC.Transcript.CopyText("after dev-load")
assert(_G.WowCompanionCopyFrame:IsShown())
assert(#(win.hooks.OnHide or {}) == hooksBefore, "Transcript.lua dev-load must NOT stack raw OnHide hooks")
win:Hide()
assert(not _G.WowCompanionCopyFrame:IsShown(), "Transcript KeptHook must still close CopyFrame on window hide")
local reads = BIND_READS
FIRE_EVENT("UPDATE_BINDINGS")
assert(not wkK.keys:IsVisible() and not WCJobsKeys:IsVisible() and BIND_READS == reads)
return "ok"
"""

COLD_LOCKDOWN_STARTUP_ASSERT = r"""
-- Finding 7: Cold reload under LOCKDOWN = true AND Combat restriction outlasting PLAYER_REGEN_ENABLED!
assert(InCombatLockdown() == true and RESTRICTED[1] == true)
assert(_G.WCTalkKey == nil, "WCTalkKey must defer under lockdown")
assert(_G.WCRowKeyOwner == nil, "WCRowKeyOwner must defer under lockdown")
assert(_G.WCWinCross == nil, "WCWinCross must defer under lockdown")
FIRE_EVENT("PLAYER_LOGIN")
assert(WC.Companion.built() == nil, "Companion window must defer under lockdown")
assert(not WC.ItemView.Ready(), "ItemView must defer under lockdown")

-- PLAYER_REGEN_ENABLED fires while Combat restriction STILL active!
-- WC.AfterCursor must keep initWindow & ItemView.Prepare queued AND Jobs.lua OnUpdate / Refresh / window()
-- must NEVER build WowCompanionLog prematurely while Combat restriction is still active!
LOCKDOWN = false
FIRE_EVENT("PLAYER_REGEN_ENABLED")
_G.WCJobsKeys.scripts.OnUpdate(_G.WCJobsKeys, 0.3)
WC.Jobs.Refresh()
WC.Send("LEGEND_HOLD", 0.5)
assert(WC.Companion.window() == nil, "logFrame() must guard WC.CursorLocked() while Combat restriction is still active!")
assert(WC.Companion.built() == nil, "Jobs.lua OnUpdate must NOT bypass WC.AfterCursor while Combat restriction is still active!")
assert(not WC.ItemView.Ready(), "ItemView.Prepare must wait on WC.AfterCursor while Combat restriction is still active!")

-- Now Combat restriction lifts -> everything builds synchronously with zero errors!
RESTRICTED[1] = false
FIRE_EVENT("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Inactive)
assert(_G.WCTalkKey ~= nil, "WCTalkKey did not build")
assert(_G.WCRowKeyOwner ~= nil, "WCRowKeyOwner did not build")
assert(_G.WCWinCross ~= nil, "WCWinCross did not build")
assert(WC.Companion.built() ~= nil, "Companion window did not build after Combat restriction cleared")
assert(_G.WCTalkKey:GetAttribute("frameref-fightTap") == WC.Companion.built(), "WCTalkKey fightTap not wired")
assert(WC.Companion.built().windowState == _G.WCWindowState, "WCWindowState not built")
assert(WC.Companion.built().windowStop ~= nil and FOCUSABLE_FRAMES[WC.Companion.built().windowStop], "WCWindowStop not marked focusable")
assert(WC.ItemView.Ready(), "ItemView did not build")
return "ok"
"""

MODEL_PICKER = r"""
local win = WC.Companion.window()
local badge, meters = win.modelBadge, win.usageMeters
local settings = {
	catalog = {
		{ cli="one", label="First", models={{id="",short="Default"}, {id="bright",short="Bright"}},
		  efforts={"low","high"} },
		{ cli="two", label="Second", models={{id="green",short="Green"}}, efforts={} },
	},
	agents = {
		{ slot="main", cli="one", label="First", model="bright", full="bright", short="Bright", effort="high", rank=2, icon="Sun" },
		{ slot="l1", cli="two", label="Second", model="custom-id", full="custom-id", short="custom-id", rank=0, icon="Leaf" },
	},
}
WC.Link.Settings = function() return settings end
WowCompanion_Strip.Command = function(cmd) table.insert(STRIP_CMDS, cmd) end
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
local drawer = WC.Kept("Agent/ConvMenu")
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
		local x = page.points[#page.points][2]+6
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
local at = row("Model · Bright (High)")
assert(menu.list[at].sub == true and menu.subs[at]:IsShown(), "expanding rows must show submenu indicator")
for _ = 1, #menu.list do if menu.sel == at then break end pad("PADDDOWN") end
assert(menu.sel == at)
local rootH = menu:GetHeight()
pad("PAD1")
local modelH = checkDrawer(rootH, 1)
assert(menu.sel == row("Bright") and menu.list[menu.sel][1]:find("checkmark") and menu.list[menu.sel].sub == true)
-- Step 2: drill into Bright's efforts, verify High is marked, Circle returns cleanly to Step 1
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
assert(not menu:IsShown() and STRIP_CMDS[1] == "set agent_cli_main two green")
for _, width in ipairs({980, 760, 560, 320}) do
	win:SetWidth(width)
	meters:Paint(1, 2, 3, nil, nil, nil, nil, nil, settings.agents[1])
	WCJobsKeys.scripts.OnUpdate(WCJobsKeys, 0.016)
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
assert(STRIP_CMDS[2] == "set agent_cli_l1 two green")
WowCompanion_SetConversation("")
WC.ConvMenu.More()
rootH = menu:GetHeight()
menu.hits[row("Model ·")]:Click()
modelH = checkDrawer(rootH, 1)
menu.hits[1]:Click("RightButton")
checkDrawer(modelH, -1)
assert(menu:IsShown() and row("Model ·") and #STRIP_CMDS == 2)
menu.hits[row("Model ·")]:Click()
menu.hits[row("First · Bright")]:Click()
menu.hits[row("Low")]:Click()
assert(STRIP_CMDS[3] == "set agent_cli_main one bright low")
assert(badge.agent.effort == "high", "unconfirmed edit changed the badge")
settings.agents[1] = { slot="main", cli="one", label="First", model="bright", full="bright",
	short="Bright", effort="low", rank=1, icon="Sun" }
WC.Send("COMPANION_STATUS", { settings=settings })
assert(badge.agent.effort == "low" and not badge.children[4]:IsShown())
win.SelectTab(#win.Tabs)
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
assert(STRIP_CMDS[4] == "set agent_cli_l1 one bright high" and WowCompanion_ViewSlot() == "")
return "ok"
"""

CHECKLIST_COLD_TEST = r"""
NOW, CPU_TIME = 1000, 100
LOCKDOWN = true
function InCombatLockdown() return LOCKDOWN end
function GetTime() return NOW end
function debugprofilestop() CPU_TIME = CPU_TIME + 0.05 return CPU_TIME end
function issecretvalue() return false end
function geterrorhandler() return function(e) error(tostring(e), 0) end end
function debugstack() return "ChecklistTest:1" end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end

local Frame = {}
Frame.__index = Frame
function Frame:Show() self.shown = true end
function Frame:Hide() self.shown = false end
function Frame:IsShown() return self.shown end
function Frame:SetScript(k, fn) self.scripts[k] = fn end
function Frame:RegisterEvent(e) self.events[e] = true end
function Frame:UnregisterAllEvents() self.events = {} end
function CreateFrame()
	return setmetatable({ shown = true, scripts = {}, events = {} }, Frame)
end
local KEPT = {}
WC = {
	Kept = function(k) KEPT[k] = KEPT[k] or {} return KEPT[k] end,
	Saved = function(_, g) _G[g] = _G[g] or {} end,
	Problem = function(msg) error(msg, 2) end,
	InCombat = function() return LOCKDOWN end,
}
HarvestDB = {
	seq = 2,
	chunks = {
		[1] = "s\t100\tlogin\tc1\t1\t1\t1\t1\t41\n",
		[2] = "s\t200\treload\tc1\t1\t1\t1\t1\t41\n",
	},
}
HarvestChecklist = {
	Grid = {
		Plates = function() return { reach = 41 } end,
		Path = function() return { add = function() end, flush = function() end, held = function() return 0 end, dropped = 0, seen = 0, due = math.huge } end,
	},
	Game = { Build = function() return "1.60.1" end, PlayerMap = function() return nil end, CVar = function() return "1" end, MapSize = function() return nil end },
	Checkpoint = {
		FORMAT = 16,
		Source = function(before, chunks)
			local bytes = 0
			for i = 1, before do bytes = bytes + #(chunks[i] or "") end
			return { bytes = bytes, roots = {}, generation = 1 }, nil, nil
		end,
		Open = function() return {} end,
		Freeze = function() return function() return { format = 16, generation = 1 } end end,
	},
	Records = {
		Reader = function(text)
			local done = false
			return function(each)
				if done then return true end
				done = true
				each({ kind = "session", time = 100, start = "login", character = "c1" }, 100)
				return true
			end, function() return done and #text or 0 end
		end,
		Line = function() end,
	},
	Sources = {
		HasGround = function() return false end,
		HarvestChunks = function() return 2, HarvestDB.chunks, "test-install" end,
		OpenLines = function() return {} end,
		OnHarvest = function() end,
	},
	Facts = function() return {} end,
}
"""

CHECKLIST_COLD_ASSERT = r"""
local C = HarvestChecklist
local bgK = WC.Kept("Background")
local interactive = 0
WC.Schedule({ key = "combat_p0", combat = true, step = function() interactive = interactive + 1 return true end }, 0)
C.Read()
for _ = 1, 5 do bgK.runner.scripts.OnUpdate(bgK.runner, 0.016) end
assert(interactive == 1, "combat-opted P0 work must run during combat lockdown")
assert(not C.Ready(), "cold P3 journal read must pause in combat")
LOCKDOWN = false
for _ = 1, 20 do
	if C.Ready() then break end
	bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
end
assert(C.Ready(), "cold P3 journal read must resume and finish after combat ends")
return "ok"
"""

CORE_AND_AGENT_FILES = (
    os.path.join(CORE, "Aim.lua"),
    os.path.join(CORE, "Background.lua"),
    os.path.join(CORE, "Style.lua"),
    os.path.join(CORE, "ScrollBar.lua"),
    os.path.join(CORE, "Chart.lua"),
    os.path.join(CORE, "Lines.lua"),
    os.path.join(CORE, "MapView.lua"),
    os.path.join(CORE, "ItemNames.lua"),
    os.path.join(CORE, "LiveValue.lua"),
    os.path.join(CORE, "Nav.lua"),
    os.path.join(CORE, "Pages.lua"),
    os.path.join(CORE, "Rows.lua"),
    os.path.join(CORE, "SettingsPage.lua"),
    os.path.join(LINK, "Conversations.lua"),
    os.path.join(LINK, "CompanionSettings.lua"),
    os.path.join(CORE, "ToolMouse.lua"),
    os.path.join(CORE, "Row.lua"), os.path.join(CORE, "PageChrome.lua"), os.path.join(CORE, "ToolPage.lua"),
    os.path.join(AGENT, "FocusArt.lua"),
    os.path.join(AGENT, "ItemView.lua"),
    os.path.join(CORE, "Motion.lua"),
    os.path.join(AGENT, "Transcript.lua"),
    os.path.join(AGENT, "Window.lua"),
    os.path.join(AGENT, "WindowKeys.lua"),
    os.path.join(AGENT, "ConvMenu.lua"),
    os.path.join(AGENT, "JobsModel.lua"),
    os.path.join(AGENT, "Jobs.lua"),
    os.path.join(AGENT, "PanelBuild.lua"),
    os.path.join(AGENT, "Panel.lua"),
)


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
        TRACKER, COUNT = WowCompanionErrands, #ALL_FRAMES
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
            assert(#ALL_FRAMES==COUNT and WC.Tap.handler==error and WC.Trade.As==error)
        """)

    lua.execute("""
        WC.Link.Handle = function(kind, fn) if kind=="macro" then macro=fn end end
        function GetMacroIndexByName(name) return name=="Taken" and 7 or 0 end
        function CreateMacro(name) assert(name=="New") return 9 end
        EditMacro = error
    """)
    lua.execute(source("WowCompanion_Agent/Steps.lua"))
    lua.execute("""
        assert(macro({name="Taken"}):match("^refused: .*already exists at 7"))
        assert(macro({name="New"})=="created macro New at 9")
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
    lua = luagame.runtime()
    luagame.strict(lua)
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
            FIRE_EVENT("UPDATE_MACROS")
            COUNT_SC = COUNT_SC or #ALL_FRAMES
            assert(#ALL_FRAMES==COUNT_SC and LOOKUPS==n+1)
            assert(#WCWheelRing.hooks.OnAttributeChanged==1 and HOOKS==3)
            local watcher = SimpleControllerChatWatcher
            assert(SimpleControllerSpinDriver.events.PLAYER_LOGIN and watcher.scripts.OnUpdate)
            watcher.scripts.OnUpdate(watcher)
            assert(COUNT_BINDINGS(watcher)==1)
        """)
    lua.execute('FIRE_EVENT("PLAYER_REGEN_DISABLED"); assert(COUNT_BINDINGS(SimpleControllerChatWatcher)==0)')


def main():
    bg_src = open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read()
    assert "COMBAT_SLICE" not in bg_src, "Background.lua must not keep heuristic COMBAT_SLICE constant"

    # Part 1: Full real Companion window, Option A single-owner architecture + dev-load re-run
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(luagame.DEBUGSTACK)
    lua.execute("START_LOCKDOWN = false\n" + REAL_WINDOW_HARNESS)
    lua.execute(open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read())
    lua.execute(POST_ENGINE_STUBS)
    lua.execute(open(os.path.join(LINK, "Link.lua"), encoding="utf-8").read())
    lua.execute(POST_LINK_STUBS)
    for path in CORE_AND_AGENT_FILES:
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("CHECK_PARENTED = true")
    assert lua.execute(TEST_SUITE) == "ok"
    # Simulate live dev-load re-run of Rows.lua, SettingsPage.lua, Transcript.lua, WindowKeys.lua
    for path in (
        os.path.join(CORE, "Rows.lua"),
        os.path.join(CORE, "SettingsPage.lua"),
        os.path.join(CORE, "Motion.lua"),
        os.path.join(AGENT, "Transcript.lua"),
        os.path.join(AGENT, "WindowKeys.lua"),
    ):
        lua.execute(open(path, encoding="utf-8").read())
    assert lua.execute(DEV_LOAD_RERUN_ASSERT) == "ok"
    check_replays(lua)

    # Part 2: Cold startup directly under LOCKDOWN = true + Combat restriction outlasting regen
    lua_cold = luagame.runtime()
    luagame.strict(lua_cold)
    lua_cold.execute(luagame.DEBUGSTACK)
    lua_cold.execute("START_LOCKDOWN = true\n" + REAL_WINDOW_HARNESS)
    lua_cold.execute(open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read())
    lua_cold.execute(POST_ENGINE_STUBS)
    lua_cold.execute(open(os.path.join(LINK, "Link.lua"), encoding="utf-8").read())
    lua_cold.execute(POST_LINK_STUBS)
    lua_cold.execute("WC.Board = { toastBoard = function() end, SetPoster = function() end } WC.Export = { Context = function() end, NoteForms = function() end } WC.Sandbox = { loadModules = function() end }")
    cold_files = list(CORE_AND_AGENT_FILES)
    cold_files.insert(cold_files.index(os.path.join(AGENT, "Window.lua")), os.path.join(AGENT, "Agent.lua"))
    for path in cold_files:
        lua_cold.execute(open(path, encoding="utf-8").read())
    lua_cold.execute(open(os.path.join(AGENT, "ConvList.lua"), encoding="utf-8").read())
    lua_cold.execute("CHECK_PARENTED = true")
    assert lua_cold.execute(COLD_LOCKDOWN_STARTUP_ASSERT) == "ok"
    assert lua_cold.execute(MODEL_PICKER) == "ok"

    # Part 3: Cold Checklist.lua journal read in combat + BookMap overlapping pin chooser in combat
    lua2 = luagame.runtime()
    luagame.strict(lua2)
    lua2.execute(CHECKLIST_COLD_TEST)
    lua2.execute(open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read())
    lua2.execute(open(os.path.join(CHECKLIST, "Checklist.lua"), encoding="utf-8").read())
    assert lua2.execute(CHECKLIST_COLD_ASSERT) == "ok"

    bookmap_src = open(os.path.join(CHECKLIST, "BookMap.lua"), encoding="utf-8").read()
    assert "WC.InCombat()" in bookmap_src and "WC.ShowMenu(list, UI.mini)" in bookmap_src, \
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
    win_src = open(os.path.join(AGENT, "Window.lua"), encoding="utf-8").read()
    assert "PanelTopTabButtonTemplate" not in win_src, "Window.lua must use plain WC.ChildFrame buttons, not PanelTopTabButtonTemplate"

    print("combat window (Option A single-owner): all audit5 fixes, parentless-safe ChildFrame templates, Alt-Z/mouse attr, WCBindCapture, Settings host/anchor, WC.AfterCursor cold reload, model picker, badge, footer and dev-load re-run verified")
    return 0


if __name__ == "__main__":
    sys.exit(main())
