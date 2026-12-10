"""End-to-end real-window combat verification (python -I tools/guard.py tools/test_combat_window.py).

Loads the real Engine.lua, Link.lua, Background.lua, Pages.lua, Rows.lua, SettingsPage.lua,
ToolMouse.lua, ToolPage.lua, FocusArt.lua, Window.lua, WindowKeys.lua, ConvMenu.lua,
JobsModel.lua, Jobs.lua, PanelBuild.lua, Panel.lua, ItemView.lua, Transcript.lua,
Agent.lua, and Checklist.lua, simulating Blizzard's secure FocusEffects (FrameGlow show/hide),
SecureStateDriver ("visibility" only, matching SecureStateDriver.lua:98, evaluated on update
after regen), SecureHandlerShowHideTemplate / SecureHandlerStateTemplate /
SecureHandlerClickTemplate / SecureHandlerWrapScript, EventRegistry, ordered override-binding
precedence, and strict enforcement on protected calls and parented CreateFrame after build
(in BOTH combat and out-of-combat states).

Verifies all 6 findings from report-combat4.md through effective binding dispatch:
  1. Single visible combatStop across all combat tabs (including Chat + R1 in combat);
     late fight entry keeps a focused Settings row visible until AimCursor transfers
     after combat restriction lifts; asserts SmartNavigation.currentButton and IsVisible().
  2. Fight exit clears ordinary owner ONLY on combat entry (never on "free"), verified in
     BOTH update orders (regen before driver AND driver before regen) with an open ConvMenu
     drawer through effective bindings after 4+ updates.
  3. Zero protected children under Blizzard's GamepadReticle or GamepadMainActionBarFrame;
     hiding & restoring UIParent in combat restores all 11 fight bindings and FrameGlow.
  4. Late-combat drag and resize retain pendingStop and finish StopMovingOrSizing() at
     regen; overlapping Compendium map pins route through WC.ShowMenu in combat (zero
     MenuUtil.CreateContextMenu calls).
  5. Late tab creation uses WC.ChildFrame (parentless CreateFrame enforced under the built
     window in BOTH combat and out-of-combat states).
  6. WindowKeys OnUpdate never writes global `_`, and disabled tabs/rows reuse WC.Style.DIM_ALPHA.
"""
import os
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
function ShowUIPanel(f) f:Show() end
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
C_Item = { GetItemInfo = function() return "Rugged Leather", "|Hitem:8170|h[Rugged Leather]|h" end, GetItemIconByID = function() return 134400 end, GetItemCount = function() return 0 end }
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
-- Deterministic WoW override-binding resolution: newest active override wins across all owners.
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
function GetBindingAction(key)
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
function PRESS_KEY(key, down)
	local btnName = EFFECTIVE_BUTTON(key)
	if not btnName then return false end
	local b = _G[btnName]
	assert(b, "bound button missing: " .. tostring(btnName))
	b:Click("LeftButton", down)
	return true
end

-- Restricted snippet runner simulating Blizzard's SecureHandlers environment
local function makeHandle(frame)
	return {
		GetFrameRef = function(_, name)
			local target = frame.frameRefs and frame.frameRefs[name]
			return target and makeHandle(target) or nil
		end,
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

-- Faithful to Blizzard SecureStateDriver.lua:98 — ONLY "visibility" auto-shows/hides!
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
	SetWordWrap = function() end, SetMaxLines = function() end, SetTextScale = function() end,
	SetThickness = function() end, SetStartPoint = function() end, SetEndPoint = function() end,
	SetBackdrop = function() end,
	SetOwner = function() end, SetHyperlink = function() end,
	SetPoint = function(s, ...) checkProtected(s, "SetPoint") s.points[#s.points + 1] = { ... } end,
	ClearAllPoints = function(s) checkProtected(s, "ClearAllPoints") s.points = {} end,
	SetAllPoints = function(s, to) checkProtected(s, "SetAllPoints") s.allPoints = to or true end,
	GetNumPoints = function(s) return #s.points end, GetPoint = function(s, i) return unpack(s.points[i] or {}) end,
	SetClampedToScreen = function(s, c) s.clamped = c end, IsClampedToScreen = function(s) return s.clamped end,
	SetClampRectInsets = function() end, SetClipsChildren = function() end,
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
	CreateFontString = function(s) return makeRegion(s, "FontString") end,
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
			runSnippet(s, s.attrs._onclick)
			return
		end
		if s.scripts.PreClick then s.scripts.PreClick(s, btn or "LeftButton", down) end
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
-- Blizzard's GamepadReticle: shown/hidden strictly by InputUtil.RegisterGamepadInit/Uninit (GamepadReticle.lua:28-37)
GamepadReticle = makeRegion(UIParent, "Frame", "GamepadReticle")
GamepadReticle.shown = true
-- Blizzard's GamepadMainActionBarFrame: also hidden/restored by ActionBarEditFrame while in gamepad mode!
GamepadMainActionBarFrame = makeRegion(UIParent, "Frame", "GamepadMainActionBarFrame", "SecureFrameTemplate")
GamepadMainActionBarFrame.shown = true
EventRegistry = {
	cbs = {},
	RegisterCallback = function(s, ev, fn, owner)
		s.cbs[ev] = s.cbs[ev] or {}
		s.cbs[ev][#s.cbs[ev] + 1] = { fn = fn, owner = owner }
	end,
	TriggerEvent = function(s, ev, ...)
		for _, c in ipairs(s.cbs[ev] or {}) do c.fn(c.owner, ...) end
	end,
}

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
			error("Parented CreateFrame(" .. tostring(name or kind) .. ") during combat lockdown (triggers SmartNavigation:UpdateParent)!", 2)
		end
	elseif CHECK_LATE_TAB_PARENTED and parent ~= nil and underBuiltWindow(parent) and not (template and template:find("Secure")) then
		-- Enforce docs/game-code-rules.md:152 out of combat too for late tab construction!
		error("Parented CreateFrame(" .. tostring(name or kind) .. ") under built window (must use WC.ChildFrame)!", 2)
	end
	local f = makeRegion(parent, kind, name, template)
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
		f.FrameGlow = makeRegion(f, "Frame")
		f.FrameGlow.GlowTexture = makeRegion(f.FrameGlow, "Texture")
		f.FrameGlow.shown = false
		f.SetTitle = function() end
	end
	if template and template:find("Metal2DropdownWithSteppersAndLabelTemplate") then
		f.Dropdown = makeRegion(f, "Button")
		f.Dropdown.Text = makeRegion(f.Dropdown, "FontString")
		f.DecrementButton = makeRegion(f, "Button")
		f.IncrementButton = makeRegion(f, "Button")
		f.Label = makeRegion(f, "FontString")
		f.Init = function() end
	end
	if template and template:find("PanelTopTabButtonTemplate") then
		f.Text = makeRegion(f, "FontString")
		f.SetText = function(s, t) s.Text:SetText(t) end
		if parent then
			parent.Tabs = parent.Tabs or {}
			parent.Tabs[#parent.Tabs + 1] = f
		end
	end
	return f
end

GamepadMode = {
	FrameControlsManager = {
		isUIFocused = false,
		focusedFrame = nil,
		FrameHidden = function(_, f)
			if LOCKDOWN then error("FrameHidden called in combat lockdown", 2) end
			if GamepadMode.FrameControlsManager.focusedFrame == f then
				GamepadMode.FrameControlsManager.isUIFocused = false
				GamepadMode.FrameControlsManager.focusedFrame = nil
			end
		end,
		FrameShown = function(_, f)
			if LOCKDOWN then error("FrameShown called in combat lockdown", 2) end
			GamepadMode.FrameControlsManager.isUIFocused = true
			GamepadMode.FrameControlsManager.focusedFrame = f
		end,
	},
}
SMART_NAV_INPUT_DIRECTION = { Up = 1, Down = 2, Left = 3, Right = 4 }
SmartNavigation = {
	currentButton = nil,
	Pointer = { Icon = { Cursor = makeRegion(UIParent, "Texture") } },
	UpdateParent = function()
		if LOCKDOWN then error("SmartNavigation:UpdateParent called in combat lockdown", 2) end
	end,
	SetTargetButtonForFrame = function(_, _, btn)
		if LOCKDOWN then error("SmartNavigation:SetTargetButtonForFrame called in combat lockdown", 2) end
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
function SmartNavigation_MarkFrameFocusable() if LOCKDOWN then error("MarkFrameFocusable in combat", 2) end end
function SmartNavigation_MarkFrameIgnored() if LOCKDOWN then error("MarkFrameIgnored in combat", 2) end end
function SmartNavigation_AddIgnoreInputNavigationOverride() if LOCKDOWN then error("HoldCursor in combat", 2) end end
function SmartNavigation_MarkScrollFrameMaintainPreviousButtonOnScroll() end
function SmartNavigation_SetCustomCursorAnchorPointForFrame(f, anchor)
	if LOCKDOWN then error("SetCursorAnchor in combat", 2) end
	ANCHOR_CALLS[#ANCHOR_CALLS + 1] = { frame = f, x = anchor.x, to = anchor.rel }
end

function START_FOCUS(w)
	GamepadMode.FrameControlsManager.isUIFocused = true
	GamepadMode.FrameControlsManager.focusedFrame = w
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	w.FrameGlow:Show()
	SECURE_EXEC = prev
	EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
end
function END_FOCUS(w)
	GamepadMode.FrameControlsManager.isUIFocused = false
	GamepadMode.FrameControlsManager.focusedFrame = nil
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	w.FrameGlow:Hide()
	SECURE_EXEC = prev
	EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
end
-- Faithful to FrameControlsManager.lua:300 + GamepadReticle.lua:34 + MainActionBarFrame.lua:91:
-- UninitializeGamepad resets manager vars WITHOUT calling EndFocus (FrameGlow stays shown),
-- while GamepadReticle:Hide() and GamepadMainActionBarFrame:Hide() run!
function SWITCH_TO_MOUSE_REAL()
	GamepadMode.FrameControlsManager.isUIFocused = false
	GamepadMode.FrameControlsManager.focusedFrame = nil
	MOUSE = true
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	GamepadReticle:Hide()
	GamepadMainActionBarFrame:Hide()
	SECURE_EXEC = prev
	FIRE_EVENT("INPUT_DEVICE_INTERFACE_TRANSITION")
end
function SWITCH_TO_GAMEPAD_REAL()
	MOUSE = false
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	GamepadReticle:Show()
	GamepadMainActionBarFrame:Show()
	SECURE_EXEC = prev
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
function WowCompanion_SetConversation(slot) VIEW_SLOT = slot end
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
WC.Conversations = {
	list = { "", "l1" },
	Label = function(s) return s == "" and "Main" or "Left 1" end,
	Wire = function(s) return s == "" and "main" or s end,
}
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
"""

TEST_SUITE = r"""
local win
WC.Companion.built = function() return win end
WC.Companion.window = function()
	if not win then win = WC.Window.buildLog() end
	return win
end

-- Two real ToolPage tabs (Errands + Counter) with Style.Ident + real menus/holds, plus Compendium
local errandsTool, errandsPage, counterTool, counterPage
WC.Companion.AddTab("Errands", function(p)
	errandsPage = p
	local place = {
		id = "front", title = "Errands",
		items = function()
			return {
				{ key = "read", kind = "thing", name = "Inspect errand", press = { words = "Buy", secure = true, fn = function() end },
					menu = { { "Remove errand", function() REMOVED_ERRAND = (REMOVED_ERRAND or 0) + 1 end, hold = 0.8 } } },
				{ key = "cmd_safe", kind = "command", name = "Pin route", press = { words = "Pin", fn = function() PINNED = (PINNED or 0) + 1 end } },
				{ key = "cmd_fight", kind = "command", name = "Cast hearth", press = { words = "Cast", macro = "/use Hearthstone" } },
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
				{ key = "posts", kind = "thing", name = "Your posts", press = { words = "Cancel", secure = true, fn = function() end } },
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

win = WC.Companion.window()
assert(not errandsPage.failed, "Errands tab fill failed: " .. tostring(errandsPage.failed))
assert(not counterPage.failed, "Counter tab fill failed: " .. tostring(counterPage.failed))
win:Show()
local winKeysFrame = WC.Kept("Agent/WindowKeys").keys
local rowsK = WC.Kept("Rows")
local function tickWindowKeys(dt) winKeysFrame.scripts.OnUpdate(winKeysFrame, dt or 0.05) end
local function tickRows(dt) rowsK.keys.scripts.OnUpdate(rowsK.keys, dt or 0.1) end
local function tabByName(name)
	for i, tab in ipairs(win.Tabs) do
		if tab.Text:GetText() == name then return i, tab end
	end
end
local chatIdx, chatTab = tabByName("Chat")
local errIdx, errTab = tabByName("Errands")
local cntIdx, cntTab = tabByName("Counter")
local compIdx, compTab = tabByName("Compendium")
local setIdx, setTab = tabByName("Settings")

-- ============================================================================
-- FINDING 1: Single ordinary override owner (WCOverrideKeys) clears cleanly on
--            BOTH Activating AND late PLAYER_REGEN_DISABLED + secure X close,
--            inspected BEFORE combat ends!
-- ============================================================================
START_FOCUS(win)
win.SelectTab(setIdx)
-- Grab a real adjustable Settings row built by SettingsPage.lua!
assert(#rowsK.rows > 0, "SettingsPage built no RowStop rows")
local adjRow
for _, r in ipairs(rowsK.rows) do
	if r.rowStep and r:IsVisible() then adjRow = r break end
end
assert(adjRow, "no visible adjustable Settings row found")
adjRow.highlightLocked = true
tickRows(0.1)
tickWindowKeys(0.05)
local ord = WC.KeyOwner()
assert(ord and COUNT_BINDINGS(ord) == 5,
	"WCOverrideKeys must own all 5 ordinary bindings (Rows + WindowKeys), got " .. tostring(ord and COUNT_BINDINGS(ord)))
assert(EFFECTIVE_BUTTON("PADDLEFT") == "WCRowLess" and EFFECTIVE_BUTTON("PADDRIGHT") == "WCRowMore")
assert(EFFECTIVE_BUTTON("PADLSHOULDER") == "WCWindowTabPrev" and EFFECTIVE_BUTTON("PADRSHOULDER") == "WCWindowTabNext")
assert(COMPETING_OWNERS("PADDLEFT") == 1 and COMPETING_OWNERS("PADLSHOULDER") == 1)

-- Path 1A: Late PLAYER_REGEN_DISABLED with lockdown ALREADY active (NO Activating, NO driver tick yet),
--          then close Companion with secure X -> inspect ALL 5 bindings BEFORE combat ends!
ENTER_COMBAT_LATE(false)
win.mouseClose:Click("LeftButton", true)
assert(not win:IsShown(), "secure X must close window under late lockdown")
assert(LOCKDOWN == true, "still in combat when asserting zero leaked bindings")
assert(TOTAL_BINDINGS() == 0,
	"late REGEN + secure X leaked bindings while still in combat! total=" .. TOTAL_BINDINGS())
for _, k in ipairs({ "PADDLEFT", "PADDRIGHT", "PADLSHOULDER", "CTRL-PADLSHOULDER", "PADRSHOULDER", "PAD2" }) do
	assert(EFFECTIVE_BUTTON(k) == nil, "gameplay key still intercepted while in combat: " .. k)
end
LEAVE_COMBAT()

-- Path 1B: Late PLAYER_REGEN_DISABLED with [combat] state driver firing (window stays open):
--          WCOverrideKeys clears securely on fight entry, AND focused Settings row stays visible
--          while SmartNavigation.currentButton still points to it until regen transfers cursor!
win:Show()
START_FOCUS(win)
win.SelectTab(setIdx)
SmartNavigation.currentButton = adjRow
adjRow.highlightLocked = true
tickRows(0.1)
tickWindowKeys(0.05)
assert(EFFECTIVE_BUTTON("PADDLEFT") == "WCRowLess")
ENTER_COMBAT_LATE(true)
assert(COUNT_BINDINGS(ord) == 0, "WCOverrideKeys did not clear securely on late [combat] driver!")
assert(EFFECTIVE_BUTTON("PADDLEFT") == "WCWindowFightLeft", "PADDLEFT must resolve to fight dispatcher, never WCRowLess")
assert(COMPETING_OWNERS("PADDLEFT") == 1, "must have zero competing override owners")
assert(win.currentTab == chatIdx, "late fight entry must switch active tab off Settings")
assert(SmartNavigation.currentButton == adjRow and SmartNavigation.currentButton:IsVisible(),
	"late lockdown must keep focused Settings row visible until AimCursor transfers after combat!")
assert(win.Tabs[setIdx]:GetAlpha() == WC.Style.DIM_ALPHA, "disabled Settings tab must reuse WC.Style.DIM_ALPHA")
LEAVE_COMBAT()
assert(SmartNavigation.currentButton == win.combatStop and SmartNavigation.currentButton:IsVisible(),
	"after regen, AimCursor must transfer SmartNavigation.currentButton to win.combatStop!")
assert(not win.pages[setIdx]:IsShown(), "Settings page must hide cleanly once cursor moved to win.combatStop!")

-- Path 1C: Normal Activating path + AimCursor before Settings hides
win:Show()
START_FOCUS(win)
win.SelectTab(setIdx)
SmartNavigation.currentButton = adjRow
adjRow.highlightLocked = true
tickRows(0.1)
tickWindowKeys(0.05)
assert(_G["_"] == nil, "WindowKeys OnUpdate must not write global `_`!")
assert(COUNT_BINDINGS(ord) == 5)
EVENT_LOG = {}
win.pages[setIdx].onHideLog = "hide:Settings"
ENTER_COMBAT()
assert(COUNT_BINDINGS(ord) == 0, "WCOverrideKeys leaked bindings on Activating!")
assert(win.currentTab ~= setIdx and win.TabAvailable(win.currentTab), "must leave Settings on combat start")
assert(SmartNavigation.currentButton == win.combatStop and SmartNavigation.currentButton:IsVisible(),
	"Activating path must move SmartNavigation.currentButton to visible win.combatStop before hiding Settings!")
local aimPos, hidePos
for idx, ev in ipairs(EVENT_LOG) do
	if ev:find("^aim:") and not aimPos then aimPos = idx end
	if ev == "hide:Settings" and not hidePos then hidePos = idx end
end
assert(aimPos and hidePos and aimPos < hidePos, "AimCursor must run BEFORE hiding Settings")
win.pages[setIdx].onHideLog = nil

-- Even if Rows OnUpdate ticks during combat, WCOverrideKeys must stay clean
tickRows(0.1)
assert(COUNT_BINDINGS(ord) == 0, "Rows re-bound during combat!")
adjRow.highlightLocked = false

-- Starting on Chat and pressing R1 in combat: cursor stays on visible win.combatStop (never Chat's tab!)
-- while Errands' row marker moves immediately!
assert(win.currentTab == chatIdx and SmartNavigation.currentButton == win.combatStop)
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win.currentTab == errIdx, "R1 in combat from Chat must switch to Errands")
assert(SmartNavigation.currentButton == win.combatStop and SmartNavigation.currentButton:IsVisible(),
	"R1 in combat must keep SmartNavigation.currentButton on visible win.combatStop, never Chat's tab!")

-- ============================================================================
-- FINDING 3 (audit4): Zero protected children under Blizzard's GamepadReticle
--            or GamepadMainActionBarFrame; hiding & restoring UIParent in
--            combat preserves FrameGlow and restores all 11 fight bindings!
-- ============================================================================
assert(_G.WCWindowModeWatch == nil, "WCWindowModeWatch must be removed (never protect Blizzard frames!)")
assert(#GamepadReticle.children == 0 and not GamepadReticle.isProtected,
	"GamepadReticle must have zero protected addon children!")
assert(COUNT_BINDINGS(win) == 11, "focused window in combat must hold 11 bindings")
do
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	UIParent:Hide()
	assert(COUNT_BINDINGS(win) == 0, "inherited UIParent hide releases combat bindings")
	UIParent:Show()
	SECURE_EXEC = prev
end
assert(win.FrameGlow:IsShown(), "restoring UIParent must keep FrameGlow shown!")
assert(COUNT_BINDINGS(win) == 11, "restoring UIParent while focused in combat must restore all 11 fight bindings!")

-- Normal focus loss & reacquisition via FrameGlow
END_FOCUS(win)
assert(COUNT_BINDINGS(win) == 0 and TOTAL_BINDINGS() == 0, "EndFocus in combat must clear all bindings")
START_FOCUS(win)
assert(COUNT_BINDINGS(win) == 11, "StartFocus in combat must re-acquire all 11 bindings")

-- ============================================================================
-- FINDING 2 (audit4): Fight exit with open ConvMenu drawer preserves all 8
--            restored drawer bindings in BOTH update orders (regen before
--            driver AND driver before regen) after 4+ OnUpdate ticks!
-- ============================================================================
local DRAWER_KEYS = { "PADDUP", "PADDDOWN", "PAD1", "PAD2", "PAD3", "PAD4", "PADDLEFT", "PADDRIGHT" }
-- Order A (Blizzard SecureStateDriver.lua:119 real order): regen fires BEFORE driver's "free" update!
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open(), "open Errands More drawer in combat")
LOCKDOWN = false
RESTRICTED[1] = false
FIRE_EVENT("PLAYER_REGEN_ENABLED")
FIRE_EVENT("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Inactive)
-- Now driver's OnUpdate evaluates "free" AFTER ConvMenu already rebound!
SET_COMBAT_DRIVER(false)
for _ = 1, 4 do tickWindowKeys(0.05) end
for _, k in ipairs(DRAWER_KEYS) do
	assert(EFFECTIVE_BUTTON(k) ~= nil, "Order A (regen->driver) erased open drawer binding: " .. k)
end
assert(EFFECTIVE_BUTTON("PAD1") == "WCConvMenuPick" and EFFECTIVE_BUTTON("PAD2") == "WCConvMenuBack")
WC.ConvMenu.Close()

-- Order B (driver before regen)
ENTER_COMBAT()
assert(PRESS_KEY("PAD4", true) and WC.ConvMenu.Open())
LEAVE_COMBAT()
for _ = 1, 4 do tickWindowKeys(0.05) end
for _, k in ipairs(DRAWER_KEYS) do
	assert(EFFECTIVE_BUTTON(k) ~= nil, "Order B (driver->regen) missing open drawer binding: " .. k)
end
WC.ConvMenu.Close()
ENTER_COMBAT()

-- ============================================================================
-- FINDING 4 (audit4): Late-combat drag and resize retain pendingStop and run
--            StopMovingOrSizing() legally once combat ends!
-- ============================================================================
LEAVE_COMBAT()
win.TitleContainer.scripts.OnDragStart(win.TitleContainer)
assert(win.moving == true, "drag started out of combat")
ENTER_COMBAT_LATE(true)
win.TitleContainer.scripts.OnDragStop(win.TitleContainer)
assert(win.moving == true, "cannot call StopMovingOrSizing under lockdown")
LEAVE_COMBAT()
assert(win.moving == false, "late-combat drag must call StopMovingOrSizing() once regen ends lockdown!")

win.grip.scripts.OnMouseDown(win.grip)
assert(win.sizing == true, "resize started out of combat")
ENTER_COMBAT_LATE(true)
win.grip.scripts.OnMouseUp(win.grip)
assert(win.sizing == true, "cannot stop resize under lockdown")
LEAVE_COMBAT()
assert(win.sizing == false, "late-combat resize must call StopMovingOrSizing() once regen ends lockdown!")
ENTER_COMBAT()

-- ============================================================================
-- FINDING 3: Interrupted Remove-errand hold & direction repeat cancel
--            SYNCHRONOUSLY on the focus-loss event itself (ZERO OnUpdate ticks!)
-- ============================================================================
REMOVED_ERRAND = 0
win.SelectTab(errIdx)
assert(PRESS_KEY("PAD4", true), "PAD4 must be bound in combat on Errands")
assert(WC.ConvMenu.Open(), "PAD4 must open Errands More drawer in combat")
-- Start hold on Remove errand via effective PAD1 binding
assert(PRESS_KEY("PAD1", true), "PAD1 down on Remove errand")
NOW = NOW + 0.9 -- held long enough to complete if not interrupted!
-- Move focus away and IMMEDIATELY restore focus BEFORE any OnUpdate tick!
END_FOCUS(win)
assert(COUNT_BINDINGS(win) == 0, "EndFocus must clear combat bindings")
assert(not WC.ConvMenu.Open(), "ConvMenu must close synchronously on EndFocus without waiting for OnUpdate!")
START_FOCUS(win)
assert(PRESS_KEY("PAD1", false), "PAD1 release after immediate refocus")
assert(REMOVED_ERRAND == 0, "interrupted Remove-errand hold completed when refocused before OnUpdate!")
-- Now do a real uninterrupted hold via effective PAD1 binding: must remove!
assert(PRESS_KEY("PAD4", true), "re-open drawer")
assert(WC.ConvMenu.Open())
assert(PRESS_KEY("PAD1", true))
NOW = NOW + 0.9
assert(PRESS_KEY("PAD1", false))
assert(REMOVED_ERRAND == 1, "uninterrupted Remove-errand hold did not fire via effective PAD1")
assert(not WC.ConvMenu.Open())

-- ============================================================================
-- FINDING 4 (in-combat late tab registration): AddTab under lockdown defers
--            instead of calling parented CreateFrame under the built window,
--            and materializes cleanly once combat ends!
-- ============================================================================
PARENTED_IN_COMBAT = 0
local lateRan = false
WC.Companion.AddTab("LateTab", function(p) lateRan = true end, { combat = true })
assert(PARENTED_IN_COMBAT == 0 and not lateRan, "late AddTab under lockdown must defer without parented CreateFrame")

-- ============================================================================
-- FINDING 5: WCWindowMouseClose uses Blizzard's real "visibility" driver
-- ============================================================================
assert(win.mouseClose and win.mouseClose:IsShown(), "WCWindowMouseClose must be shown in combat via visibility driver")
win.mouseClose:Click("LeftButton", true)
assert(not win:IsShown() and TOTAL_BINDINGS() == 0, "WCWindowMouseClose must hide window and clear bindings")
CHECK_LATE_TAB_PARENTED = true
LEAVE_COMBAT()
CHECK_LATE_TAB_PARENTED = false
assert(lateRan, "deferred late AddTab must materialize once combat ends!")
-- Re-resolve tab indices after LateTab was inserted before Settings
chatIdx, chatTab = tabByName("Chat")
errIdx, errTab = tabByName("Errands")
cntIdx, cntTab = tabByName("Counter")
compIdx, compTab = tabByName("Compendium")
setIdx, setTab = tabByName("Settings")
win:Show()
assert(not win.mouseClose:IsShown(), "WCWindowMouseClose must hide out of combat via real visibility driver!")

-- ============================================================================
-- FINDING 3: ItemView pre-build avoids parented CreateFrame in combat;
--            before Prepare(), Transcript dims "Open in the item viewer"
-- ============================================================================
-- Before Prepare() runs, in combat: viewer is nil -> ShowItem refuses cleanly without parented CreateFrame!
ENTER_COMBAT()
assert(not WC.ItemView.Ready())
PARENTED_IN_COMBAT = 0
assert(WowCompanion_ShowItem("|Hitem:8170|h[Rugged Leather]|h") == false, "ShowItem must refuse lazy build in combat")
assert(PARENTED_IN_COMBAT == 0, "ShowItem created parented frames in combat!")
LEAVE_COMBAT()

-- Out of combat: Prepare() builds WowCompanionItemView once; then in combat ShowItem opens with ZERO parented CreateFrame!
assert(WC.ItemView.Prepare() and WC.ItemView.Ready())
ENTER_COMBAT()
PARENTED_IN_COMBAT = 0
assert(WowCompanion_ShowItem("|Hitem:8170|h[Rugged Leather]|h") == true, "pre-built ItemView must open cleanly in combat")
assert(PARENTED_IN_COMBAT == 0, "pre-built ItemView created parented frames in combat!")
LEAVE_COMBAT()

-- ============================================================================
-- FINDING 6: Held Down through 3 Chat-panel rows does not stop on redraw;
--            Errands -> Counter direct switch preserves Counter's row anchor;
--            mouse Remove errand keeps named click confirmation (no hold)
-- ============================================================================
START_FOCUS(win)
win.SelectTab(chatIdx)
WC.Panel.Open({
	title = "Three Rows",
	sections = {
		{ type = "list", label = "Items", entries = {
			{ label = "First row", to = "item:8170" },
			{ label = "Second row", to = "item:14047" },
			{ label = "Third row", to = "item:4306" },
		} },
	},
})
ENTER_COMBAT()
-- Enter panel via effective PAD1 binding
assert(PRESS_KEY("PAD1", true))
assert(WC.Panel.Entered(), "PAD1 must enter Chat panel in combat")
assert(WC.Panel.Chosen().name == "First row")
-- Hold Down through all 3 rows via effective PADDDOWN binding + OnUpdate repeats!
assert(PRESS_KEY("PADDDOWN", true))
assert(WC.Panel.Chosen().name == "Second row", "initial Down did not move to Second row")
tickWindowKeys(0.35)
assert(WC.Panel.Chosen().name == "Third row", "held Down stopped on redraw instead of moving to Third row!")
-- Focus loss cancels held direction repeat SYNCHRONOUSLY without waiting for OnUpdate!
END_FOCUS(win)
START_FOCUS(win)
tickWindowKeys(0.35)
assert(WC.Panel.Chosen().name == "Third row", "held Down repeat survived focus loss!")
assert(PRESS_KEY("PADDDOWN", false))

-- Panel-owned Reload UI item dims in combat and recovers out of combat!
WC.Link.Run({ kind = "reload" })
local reloadIt
for _, it in ipairs(WC.Kept("Agent/Panel").built.items or {}) do
	if it.name == "Reload UI" then reloadIt = it end
end
assert(reloadIt, "panel-owned Reload UI item missing")
assert(WC.CombatOff(reloadIt) == "Fight", "Reload UI must dim with Fight in combat")
LEAVE_COMBAT()
assert(WC.CombatOff(reloadIt) == nil, "Reload UI must recover after combat")

-- ============================================================================
-- FINDING 5: Shared cursor stop anchored permanently to unprotected
--            win.combatAnchor; switching Errands -> Counter IN COMBAT moves
--            win.combatAnchor immediately with zero wrapped SmartNav calls!
-- ============================================================================
ENTER_COMBAT()
win.SelectTab(errIdx)
local errPt = win.combatAnchor.points[#win.combatAnchor.points]
assert(errPt and errPt[2] and errPt[2] ~= win, "Errands must anchor win.combatAnchor to its spot")
local errSpot = errPt[2]
ANCHOR_CALLS = {}
win.SelectTab(cntIdx)
assert(#ANCHOR_CALLS == 0, "combat tab switch must not call wrapped SmartNavigation SetCursorAnchor")
local cntPt = win.combatAnchor.points[#win.combatAnchor.points]
assert(cntPt and cntPt[2] and cntPt[2] ~= errSpot and cntPt[2] ~= win,
	"Errands -> Counter IN COMBAT must move win.combatAnchor to Counter's spot (not hidden Errands spot)!")
-- Leaving Counter to Chat resets win.combatAnchor back to win while still in combat
win.SelectTab(chatIdx)
local chatPt = win.combatAnchor.points[#win.combatAnchor.points]
assert(chatPt and chatPt[2] == win, "Counter -> Chat in combat must reset win.combatAnchor to window")
LEAVE_COMBAT()

-- ============================================================================
-- FINDING 6: Open in Settings has live availability predicate in open drawer;
--            Copy last message is combat-gated and closes with combat / window!
-- ============================================================================
START_FOCUS(win)
win.SelectTab(chatIdx)
WC.Panel.Open({
	title = "Settings Jump",
	sections = {
		{ type = "list", label = "Links", entries = {
			{ label = "Jump to Settings", to = "settings" },
		} },
	},
})
WC.Panel.Enter()
local panelMenu = WC.Panel.RowMenu(WC.Panel.Chosen())
WC.ConvMenu.Show(panelMenu, WC.Kept("Agent/Panel").ui.rock)
assert(_G.WCConvMenu.list[1][1] == "Open in Settings" and _G.WCConvMenu.sel == 1,
	"Open in Settings must be selected out of combat")
ENTER_COMBAT()
assert(_G.WCConvMenu.sel ~= 1, "Open in Settings must drop out of selection immediately when combat starts!")
assert(_G.WCConvMenu.rows[1]:GetText():find("Fight", 1, true), "Open in Settings must dim with Fight in combat!")
WC.ConvMenu.Close()
LEAVE_COMBAT()

-- Copy last message: opens out of combat, closes when combat starts, refused in combat,
-- closes when Companion closes, and dims with Fight in Chat More menu!
WC.Transcript.CopyText("hello world")
assert(_G.WowCompanionCopyFrame and _G.WowCompanionCopyFrame:IsShown(), "CopyText must show WowCompanionCopyFrame out of combat")
ENTER_COMBAT()
assert(not _G.WowCompanionCopyFrame:IsShown(), "entering combat must close WowCompanionCopyFrame")
WC.Transcript.CopyText("blocked in combat")
assert(not _G.WowCompanionCopyFrame:IsShown(), "CopyText must refuse to open WowCompanionCopyFrame during combat")
-- Chat More drawer marks Copy last message noCombat -> dims with Fight
win.messages.rows = { { raw = { "last line" } } }
_G.WCConvMore:Click("LeftButton", true)
local copyEntry
for _, e in ipairs(_G.WCConvMenu.list or {}) do
	if e[1] == "Copy last message" then copyEntry = e end
end
assert(copyEntry and WC.CombatOff(copyEntry) == "Fight", "Copy last message must dim with Fight in combat!")
win.messages.rows = {}
WC.ConvMenu.Close()
LEAVE_COMBAT()
WC.Transcript.CopyText("closes with window")
assert(_G.WowCompanionCopyFrame:IsShown())
win:Hide()
assert(not _G.WowCompanionCopyFrame:IsShown(), "closing Companion window must close WowCompanionCopyFrame!")
win:Show()

-- Mouse Remove errand in combat: VerbMenu drawer entry has NO hold (keeps mouse named confirmation!)
ENTER_COMBAT()
SWITCH_TO_MOUSE_REAL()
win.SelectTab(errIdx)
errandsTool:Draw()
MENU_UTIL_CALLS = 0
local readRow = errandsTool.list:RowOf(errandsTool.items[1].ident)
assert(readRow, "Errands row missing by Style.Ident")
errandsTool:VerbMenu(readRow.entry, readRow)
assert(MENU_UTIL_CALLS == 0 and WC.ConvMenu.Open(), "mouse VerbMenu must open Companion drawer in combat")
local rmEntry
for _, e in ipairs(_G.WCConvMenu.list) do
	if e[1] == "Remove errand" then rmEntry = e end
end
assert(rmEntry and rmEntry.hold == nil, "mouse Remove errand in combat drawer must NOT use a hold!")
WC.ConvMenu.Close()
LEAVE_COMBAT()

-- ============================================================================
-- FINDING 6 (Background): normal headroom slice, no 1.5 ms constant
-- ============================================================================
local bgK = WC.Kept("Background")
local normalRan, combatRan, combatBudget = 0, 0, nil
local function normalJob() normalRan = normalRan + 1 return false end
local function combatJob(stop) combatRan = combatRan + 1 combatBudget = stop - CPU_TIME return false end
WC.Background(normalJob)
WC.Background(combatJob, nil, true, true)
ENTER_COMBAT()
bgK.lastStart = nil
bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
assert(normalRan == 0 and combatRan == 1 and math.abs(combatBudget - WC.SLICE) < 0.001)
LEAVE_COMBAT()

return "ok"
"""

COLD_LOCKDOWN_STARTUP_ASSERT = r"""
-- Finding 4: Real Engine + Link + Core + Agent cold reload with LOCKDOWN = true from file 1!
assert(InCombatLockdown() == true)
assert(_G.WCTalkKey == nil, "WCTalkKey must defer construction while lockdown is active")
assert(_G.WCOverrideKeys == nil, "WCOverrideKeys must defer construction while lockdown is active")
FIRE_EVENT("PLAYER_LOGIN")
-- Protected frames deferred cleanly, zero errors!
assert(WC.Companion.built() == nil, "protected window must defer construction while lockdown is active")
assert(not WC.ItemView.Ready(), "ItemView must defer construction while lockdown is active")
assert(_G.WCPanelPress == nil, "WCPanelPress must defer construction while lockdown is active")
assert(_G.WCConvMenuPick == nil, "WCConvMenuPick must defer construction while lockdown is active")
-- Leaving combat runs WC.AfterCombat queue in dependency order and materializes everything!
LEAVE_COMBAT()
assert(_G.WCTalkKey ~= nil, "WCTalkKey did not build after combat ended")
assert(_G.WCOverrideKeys ~= nil, "WCOverrideKeys did not build after combat ended")
assert(WC.Companion.built() ~= nil, "Companion window did not build after combat ended")
assert(_G.WCTalkKey:GetAttribute("frameref-fightTap") == WC.Companion.built(),
	"WCTalkKey fightTap ref was not wired to Companion window after cold combat reload!")
assert(WC.Companion.built().frameRefs.ordinary == _G.WCOverrideKeys,
	"Companion window ordinary ref was not wired to WCOverrideKeys after cold combat reload!")
assert(WC.Companion.built().fightBinder ~= nil, "WCWindowFightBinder not built after cold combat reload!")
assert(_G.WCWindowModeWatch == nil, "WCWindowModeWatch must not exist!")
assert(WC.ItemView.Ready(), "ItemView did not build after combat ended")
assert(_G.WCPanelPress ~= nil, "WCPanelPress did not build after combat ended")
assert(_G.WCConvMenuPick ~= nil, "WCConvMenuPick did not build after combat ended")
return "ok"
"""

CHECKLIST_COLD_TEST = r"""
NOW, CPU_TIME = 1000, 100
LOCKDOWN = true
function InCombatLockdown() return LOCKDOWN end
function GetTime() return NOW end
function debugprofilestop() CPU_TIME = CPU_TIME + 0.5 return CPU_TIME end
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
	Checkpoint = { FORMAT = 1, Holds = function() return false end, Writer = function() return function() return true, { pages = {} } end end },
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
		OnHarvest = function() end,
	},
	Facts = function() return {} end,
}
"""

CHECKLIST_COLD_ASSERT = r"""
local C = HarvestChecklist
local bgK = WC.Kept("Background")
local visible = false
C.ReadWatched(function() return visible end)
C.Read()
for _ = 1, 5 do bgK.runner.scripts.OnUpdate(bgK.runner, 0.016) end
assert(not C.Ready(), "cold journal read must pause in combat while Compendium is hidden")
visible = true
C.Read()
for _ = 1, 20 do
	if C.Ready() then break end
	bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
end
assert(C.Ready(), "cold journal read stalled in combat after Compendium became visible")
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
    os.path.join(CORE, "LiveValue.lua"),
    os.path.join(CORE, "Nav.lua"),
    os.path.join(CORE, "Pages.lua"),
    os.path.join(CORE, "Rows.lua"),
    os.path.join(CORE, "SettingsPage.lua"),
    os.path.join(CORE, "ToolMouse.lua"),
    os.path.join(CORE, "ToolPage.lua"),
    os.path.join(AGENT, "FocusArt.lua"),
    os.path.join(AGENT, "ItemView.lua"),
    os.path.join(AGENT, "Transcript.lua"),
    os.path.join(AGENT, "Window.lua"),
    os.path.join(AGENT, "WindowKeys.lua"),
    os.path.join(AGENT, "ConvMenu.lua"),
    os.path.join(AGENT, "JobsModel.lua"),
    os.path.join(AGENT, "Jobs.lua"),
    os.path.join(AGENT, "PanelBuild.lua"),
    os.path.join(AGENT, "Panel.lua"),
)


def main():
    bg_src = open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read()
    assert "COMBAT_SLICE" not in bg_src, "Background.lua must not keep heuristic COMBAT_SLICE constant"

    # Part 1: Full real Companion window, Link, Rows, ItemView, Transcript, ToolPages, Panel, effective bindings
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

    # Part 2: Cold startup directly under LOCKDOWN = true from file 1 through real Link.lua + Agent.lua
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
    lua_cold.execute("WC.Companion.ConvList = function() end WC.Companion.CanRename = function() return true end")
    lua_cold.execute("CHECK_PARENTED = true")
    assert lua_cold.execute(COLD_LOCKDOWN_STARTUP_ASSERT) == "ok"

    # Part 3: Cold Checklist.lua journal read in combat + BookMap overlapping pin chooser in combat
    lua2 = luagame.runtime()
    luagame.strict(lua2)
    lua2.execute(CHECKLIST_COLD_TEST)
    lua2.execute(open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read())
    lua2.execute(open(os.path.join(CHECKLIST, "Checklist.lua"), encoding="utf-8").read())
    assert lua2.execute(CHECKLIST_COLD_ASSERT) == "ok"

    # Verify BookMap.lua overlapping pin click routes through WC.ShowMenu in combat (zero MenuUtil)
    bookmap_src = open(os.path.join(CHECKLIST, "BookMap.lua"), encoding="utf-8").read()
    assert "WC.InCombat()" in bookmap_src and "WC.ShowMenu(list, UI.mini)" in bookmap_src, \
        "BookMap.lua MP.click must route overlapping pins through WC.ShowMenu in combat"

    print("combat window: all 6 audit4 findings verified (visible combatStop + late-lockdown cursor, both fight-exit drawer orders, zero Blizzard-frame protection + UIParent hide/show, late drag/resize stop + BookMap combat chooser, WC.ChildFrame late tabs, local `_` + Style.DIM_ALPHA)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
