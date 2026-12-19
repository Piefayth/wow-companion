NOW, CPU_TIME, LOCKDOWN, MOUSE, SECURE_EXEC = 1000.0, 100.0, START_LOCKDOWN == true, false, false
local COMBAT_RESTRICTION = Enum.AddOnRestrictionType.Combat
RESTRICTED = LOCKDOWN and { [COMBAT_RESTRICTION] = true } or {}
BINDINGS, DRIVERS, MENU_UTIL_CALLS, ANCHOR_CALLS, IGNORED_FRAMES, FOCUSABLE_FRAMES = {}, {}, 0, {}, {}, {}
STOP_MOVING_CALLS, STOP_MOVING_IN_COMBAT, PARENTED_IN_COMBAT = 0, 0, 0
function GetTime() return NOW end
function time() return math.floor(NOW) end
function debugprofilestop() return CPU_TIME end
function geterrorhandler() return function(e) error(tostring(e), 0) end end
local loggedIn = false
function IsLoggedIn() return loggedIn end
function LOGIN()
	for _, name in ipairs({"WowCompanion", "WowCompanion_Window", "WowCompanion_Link", "WowCompanion_Panels", "WowCompanion_Agent"}) do FIRE("ADDON_LOADED", name) end
	RUN_TIMERS()
	loggedIn = true
	FIRE("PLAYER_LOGIN")
	RUN_TIMERS()
end
GetPhysicalScreenSize, GetCursorPosition = function() return 1920, 1080 end, function() return 500, 500 end
GetMoney, UnitExists = function() return 500000 end, function() return false end
function PanelTemplates_SetTab() error("PanelTemplates_SetTab must not be called by Window.lua SelectTab", 2) end
UI_PANEL_LEFT = nil
function ShowUIPanel(f)
	if LOCKDOWN and not SECURE_EXEC then error("ShowUIPanel in combat lockdown", 2) end
	if f and f.name and UIPanelWindows[f.name] and UIPanelWindows[f.name].area == "left" then UI_PANEL_LEFT = f end
	f:Show()
end
function HideUIPanel(f)
	if not f then return end
	if LOCKDOWN and not SECURE_EXEC then error("HideUIPanel in combat lockdown", 2) end
	if UI_PANEL_LEFT == f then UI_PANEL_LEFT = nil end
	f:Hide()
end
function CloseAllWindows() if UI_PANEL_LEFT then HideUIPanel(UI_PANEL_LEFT) end end
Enum.TooltipDataLineType = { Blank = 1, SellPrice = 11, ItemName = 22, Separator = 23 }
C_InputInterfaceStyle.GetCurrentStyle = function() return MOUSE and 0 or 1 end
C_RestrictedActions.IsAddOnRestrictionActive = function(t) return RESTRICTED[t] == true end
InputUtil.IsGamepadUIEnabled = function() return not MOUSE end
C_Texture.GetAtlasInfo = function() return { width = 16, height = 16 } end
C_AddOns.IsAddOnLoaded = function() return true end
C_Item.IsItemDataCachedByID = function() return true end
C_Item.GetItemInfo = function() return "Rugged Leather", "|Hitem:8170|h[Rugged Leather]|h" end
C_Spell.GetSpellLink = function(id) return "|Hspell:" .. tostring(id) .. "|h[Spell]|h" end
C_Map.GetBestMapForUnit = function() return 1411 end
PixelUtil.GetPixelToUIUnitFactor = function() return 1 end
MenuUtil = {
	CreateContextMenu = function(owner, fn)
		MENU_UTIL_CALLS = MENU_UTIL_CALLS + 1
		if LOCKDOWN then error("MenuUtil.CreateContextMenu called during combat!", 2) end
		if fn then
			local m = { CreateTitle = function() end, CreateButton = function() return { SetEnabled = function() end } end, CreateRadio = function() return { SetEnabled = function() end } end }
			fn(owner, m)
		end
	end,
}

BIND_SEQ, BIND_READS, LAST_MACRO_RAN = 0, 0, nil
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
		if e and (not bestSeq or e.seq > bestSeq) then best, bestSeq = e.btn, e.seq end
	end
	return best
end
function COMPETING_OWNERS(key)
	local n = 0
	for _, map in pairs(BINDINGS) do if map[key] then n = n + 1 end end
	return n
end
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
	for _, map in pairs(BINDINGS) do for _ in pairs(map) do n = n + 1 end end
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
		Hide = function() local prev = SECURE_EXEC SECURE_EXEC = true frame:Hide() SECURE_EXEC = prev end,
		Show = function() local prev = SECURE_EXEC SECURE_EXEC = true frame:Show() SECURE_EXEC = prev end,
		SetAttribute = function(_, k, v)
			frame.attrs[k] = v
			local prev = SECURE_EXEC
			SECURE_EXEC = false
			TRIGGER(frame, "OnAttributeChanged", k, v)
			SECURE_EXEC = prev
		end,
	}
end
local function runSnippet(frame, code, extra)
	if not code or code == "" then return end
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	local env = {
		self = makeHandle(frame),
		PlayerInCombat = function() return LOCKDOWN or RESTRICTED[COMBAT_RESTRICTION] == true end,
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
		local prev = SECURE_EXEC SECURE_EXEC = true frame:SetShown(LOCKDOWN) SECURE_EXEC = prev
	end
end
function OnVisibility(f, showing)
	if not showing and f.wrapped and f.wrapped.OnHide then runSnippet(f, f.wrapped.OnHide.snippet) end
	local key = showing and "_onshow" or "_onhide"
	if f.template and f.template:find("SecureHandlerShowHideTemplate") and f.attrs[key] then
		runSnippet(f, f.attrs[key])
	end
end
local function secureClick(s, btn, down)
	if down == nil then down = true end
	if s.template and s.template:find("SecureHandlerClickTemplate") and s.attrs._onclick then
		runSnippet(s, s.attrs._onclick, { button = btn or "LeftButton", down = down, PlayerInCombat = function() return LOCKDOWN end })
		for _, h in ipairs(s.hooks.OnClick or {}) do h(s, btn or "LeftButton", down) end
		return
	end
	if s.wrapped and s.wrapped.PreClick then
		runSnippet(s, s.wrapped.PreClick.snippet, {
			owner = makeHandle(s.wrapped.PreClick.header), button = btn or "LeftButton", down = down,
			PlayerInCombat = function() return LOCKDOWN end,
		})
	end
	if s.scripts.PreClick then s.scripts.PreClick(s, btn or "LeftButton", down) end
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
end
UIParent:SetScript("OnShow", function() EventRegistry:TriggerEvent("UI.TopLevelParentShown") end)
UIParent:SetScript("OnHide", function() EventRegistry:TriggerEvent("UI.TopLevelParentHidden") end)
PlaySoundFile = function() return false end
SetBinding, SetBindingClick, SaveBindings = function() end, function() end, function() end
GetBindingName = function(a) return a end
GetCurrentBindingSet = function() return 1 end
GamepadReticle = CreateFrame("Frame", "GamepadReticle", UIParent)
GamepadReticle.shown = true
GamepadMainActionBarFrame = CreateFrame("Frame", "GamepadMainActionBarFrame", UIParent, "SecureFrameTemplate")
GamepadMainActionBarFrame.shown = true
EventRegistry:RegisterCallback("UI.TopLevelParentShown", function() CloseAllWindows() end, "Blizzard_Game")
CreateFont("WowCompanionChatHead")
CreateFont("WowCompanionChatBody")

local function underBuiltWindow(p)
	local win = _G.WowCompanionLog
	while p do
		if p == win then return true end
		p = p.parent
	end
	return false
end
CHECK_LATE_TAB_PARENTED = false
function BeforeFrame(kind, name, parent, template)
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
	if template and parent == nil then
		local PARENTLESS_SAFE = {
			SecureFrameTemplate = true, SecureActionButtonTemplate = true, SecureHandlerStateTemplate = true,
			SecureHandlerClickTemplate = true, SecureHandlerShowHideTemplate = true, InputIconTextureFrameTemplate = true,
		}
		for part in template:gmatch("[^,%s]+") do
			if not PARENTLESS_SAFE[part] then error("parentless CreateFrame with unverified template: " .. tostring(part), 2) end
		end
	end
end
function FrameCreated(f, template)
	if f.kind == 'GameTooltip' then f.SetOwner, f.SetHyperlink = GameTooltip.SetOwner, GameTooltip.SetHyperlink end
	f.Click = secureClick
	if template and (template:find("FocusFramesInterfaceTemplate") or template:find("ButtonFrameTemplate")) then
		f.FrameGlow = CreateFrame("Frame", nil, f)
		f.FrameGlow.GlowTexture = f.FrameGlow:CreateTexture()
		f.FrameGlow.shown = false
		f.LeftJumpHint = CreateFrame("Frame", nil, f); f.LeftJumpHint.shown = false
		f.RightJumpHint = CreateFrame("Frame", nil, f); f.RightJumpHint.shown = false
		f.FocusJumpHint = CreateFrame("Frame", nil, f); f.FocusJumpHint.shown = false
		f.EndFocus = function() error("Insecure code must NEVER call EndFocus()!", 2) end
	end
	if template and template:find("GamepadBaseDialogTemplate") then
		f:HookScript("OnShow", function(self)
			if not MOUSE and not GamepadMode.FrameControlsManager._bypassBaseDialog then
				local prev = SECURE_EXEC SECURE_EXEC = true GamepadMode.FrameControlsManager:FrameShown(self) SECURE_EXEC = prev
			end
		end)
		f:HookScript("OnHide", function(self)
			if not self:IsShown() and not MOUSE then
				local prev = SECURE_EXEC SECURE_EXEC = true GamepadMode.FrameControlsManager:FrameHidden(self) SECURE_EXEC = prev
			end
		end)
	end
	if template and template:find("ButtonFrameTemplate") then
		f.Inset = CreateFrame("Frame", nil, f)
		f.SetTitle = function() end
	end
	if template and template:find("Metal2DropdownWithSteppersAndLabelTemplate") then
		f.Dropdown = CreateFrame("Button", nil, f)
		f.Dropdown.Text = f.Dropdown:CreateFontString()
		f.DecrementButton = CreateFrame("Button", nil, f)
		f.IncrementButton = CreateFrame("Button", nil, f)
		f.Label = f:CreateFontString()
		f.Init = function() end
	end
end

GamepadMode = {
	FrameControlsManager = {
		isUIFocused = false, focusedFrame = nil, shownFrames = {},
		_focus = function(self, f)
			local prev = SECURE_EXEC SECURE_EXEC = true
			if self.focusedFrame and self.focusedFrame ~= f and self.focusedFrame.FrameGlow then self.focusedFrame.FrameGlow:Hide() end
			self.isUIFocused, self.focusedFrame = f ~= nil, f
			if f and f.FrameGlow then f.FrameGlow:Show() end
			SECURE_EXEC = prev
			EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
		end,
		FrameHidden = function(self, f)
			if LOCKDOWN and not SECURE_EXEC then error("FrameHidden called in combat lockdown", 2) end
			for i = #self.shownFrames, 1, -1 do if self.shownFrames[i] == f then table.remove(self.shownFrames, i) end end
			if self.focusedFrame == f then
				local prev = SECURE_EXEC SECURE_EXEC = true
				if f.FrameGlow then f.FrameGlow:Hide() end
				SECURE_EXEC = prev
				if #self.shownFrames > 0 and self.isUIFocused then self:_focus(self.shownFrames[1])
				else self.focusedFrame, self.isUIFocused = nil, false EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus") end
			elseif #self.shownFrames == 0 then
				self.focusedFrame, self.isUIFocused = nil, false
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
		end,
		FrameShown = function(self, f, _, shouldFocus)
			if LOCKDOWN and not SECURE_EXEC then error("FrameShown called in combat lockdown", 2) end
			for _, cur in ipairs(self.shownFrames) do if cur == f then return false end end
			self.shownFrames[#self.shownFrames + 1] = f
			table.sort(self.shownFrames, function(a, b)
				return (a.name == "WowCompanionPanel" and 590 or a:GetCenter()) < (b.name == "WowCompanionPanel" and 590 or b:GetCenter())
			end)
			if shouldFocus == nil then shouldFocus = true end
			self.isUIFocused = true
			if shouldFocus then self:_focus(f) else EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus") end
			return true
		end,
		FocusNextFrame = function(self)
			for i, f in ipairs(self.shownFrames) do
				if f == self.focusedFrame and i < #self.shownFrames then
					local nxt = self.shownFrames[i + 1]
					if nxt:IsShown() then self:_focus(nxt) return true end
					return false
				end
			end
			return false
		end,
		FocusPreviousFrame = function(self)
			for i, f in ipairs(self.shownFrames) do
				if f == self.focusedFrame and i > 1 then
					local prv = self.shownFrames[i - 1]
					if prv:IsShown() then self:_focus(prv) return true end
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
	IsForbidden = function() return false end,
	GetCurrentButton = function(self) return self.currentButton end,
	Pointer = CreateFrame("Frame", nil, UIParent),
	UpdateParent = function() if LOCKDOWN or RESTRICTED[COMBAT_RESTRICTION] then error("SmartNavigation:UpdateParent called under combat restriction", 2) end end,
	SetTargetButtonForFrame = function(_, _, btn)
		if LOCKDOWN or RESTRICTED[COMBAT_RESTRICTION] then error("SmartNavigation:SetTargetButtonForFrame called under combat restriction", 2) end
		if btn then SmartNavigation.currentButton = btn end
	end,
	SelectButton = function() end, ClearActiveFrames = function() end, UpdateCursorColor = function() end,
	SetOverrideIconAtlas = function() end, ClearOverrideIconAtlas = function() end,
}
SmartNavigation.Pointer.Icon = { Cursor = SmartNavigation.Pointer:CreateTexture() }
function SmartNavigation_MarkFrameFocusable(f)
	if LOCKDOWN or RESTRICTED[COMBAT_RESTRICTION] then error("MarkFrameFocusable under combat restriction", 2) end
	FOCUSABLE_FRAMES[f] = true
end
function SmartNavigation_MarkFrameIgnored(f)
	if LOCKDOWN or RESTRICTED[COMBAT_RESTRICTION] then error("MarkFrameIgnored under combat restriction", 2) end
	IGNORED_FRAMES[f] = true
end
function SmartNavigation_AddIgnoreInputNavigationOverride()
	if LOCKDOWN or RESTRICTED[COMBAT_RESTRICTION] then error("HoldCursor under combat restriction", 2) end
end
function SmartNavigation_MarkScrollFrameMaintainPreviousButtonOnScroll() end
function SmartNavigation_SetCustomCursorAnchorPointForFrame(f, anchor)
	if LOCKDOWN or RESTRICTED[COMBAT_RESTRICTION] then error("SetCursorAnchor under combat restriction", 2) end
	ANCHOR_CALLS[#ANCHOR_CALLS + 1] = { frame = f, x = anchor.offsetX or anchor.x, to = anchor.relativeTo or anchor.rel }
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
	m.isUIFocused, m.focusedFrame = false, nil
	local prev = SECURE_EXEC SECURE_EXEC = true
	if w and w.FrameGlow then w.FrameGlow:Hide() end
	SECURE_EXEC = prev
	EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
end
function SWITCH_TO_MOUSE_REAL()
	GamepadMode.FrameControlsManager.isUIFocused, GamepadMode.FrameControlsManager.focusedFrame, GamepadMode.FrameControlsManager.shownFrames = false, nil, {}
	MOUSE = true
	FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
end
function SWITCH_TO_GAMEPAD_REAL()
	MOUSE = false
	FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
end
function ENTER_COMBAT_LATE(withDriver)
	LOCKDOWN, RESTRICTED[COMBAT_RESTRICTION] = true, true
	FIRE("PLAYER_REGEN_DISABLED")
	if withDriver then SET_COMBAT_DRIVER(true) end
end
function SET_COMBAT_DRIVER(on)
	for _, d in ipairs(DRIVERS) do
		if d.state == "fight" and d.frame.attrs["_onstate-fight"] then
			runSnippet(d.frame, d.frame.attrs["_onstate-fight"], { newstate = on and "combat" or "free" })
		elseif d.state == "visibility" and d.expr == "[combat] show; hide" then
			local prev = SECURE_EXEC SECURE_EXEC = true d.frame:SetShown(on) SECURE_EXEC = prev
		end
	end
end
function ENTER_COMBAT()
	FIRE("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Activating)
	LOCKDOWN, RESTRICTED[COMBAT_RESTRICTION] = true, true
	FIRE("PLAYER_REGEN_DISABLED")
	SET_COMBAT_DRIVER(true)
end
function LEAVE_COMBAT()
	LOCKDOWN, RESTRICTED[COMBAT_RESTRICTION] = false, false
	SET_COMBAT_DRIVER(false)
	FIRE("PLAYER_REGEN_ENABLED")
	FIRE("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Inactive)
end

WowCompanionDB, WowCompanionAgentDB, WowCompanionPanelsDB, STRIP_CMDS, VIEW_SLOT = {}, {}, {}, {}, ""
WowCompanion_Glyph = function(k) return "[" .. k .. "]" end
function WowCompanion_ViewSlot() return VIEW_SLOT end
function WowCompanion_SetConversation(slot)
	VIEW_SLOT = slot
	if WC and WC.Panel and WC.Panel.OnConversation then WC.Panel.OnConversation(slot) end
end
