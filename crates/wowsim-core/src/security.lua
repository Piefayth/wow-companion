-- The one combat and taint model every simulated client runs (finding 12 of the 2026-12-15
-- review). Every rule here has its source beside it: measured in this game (M: docs/taint-model.md,
-- docs/game-code-rules.md, docs/history.md) or read in Blizzard's own code for this build (S:
-- docs/wow-ui-source). A rule reported only elsewhere (the wiki) is not modelled. Where the
-- simulator and a measured rule disagree, the simulator is wrong.
--
-- A taint refusal does nothing without raising a Lua error in the caller:
--  * a protected call fires ADDON_ACTION_BLOCKED (addon, function) (M: ReloadUI, history.md);
--  * a call SmartNavigation's SecureHelper wraps shows "Interface action failed" and fires
--    nothing (M: game-code-rules.md, "with no ADDON_ACTION_BLOCKED");
--  * a protected action of a Lua Click simply does not run (M 2026-11-14: PostClick runs, the
--    macro never).
-- Each refusal is also kept in SIM_REFUSED, so a test sees what the player's game would refuse.
--
-- Install on a client's widget methods, guard its Blizzard APIs once they exist, and arm
-- the snapshot before the first addon loads.
local M, explicitFrames, protect, allFrames = ...

local secure = false
local function insecure() return not secure end
function issecure() return secure end
local function fighting() return InCombatLockdown() and insecure() end
-- SecureHelper's test (Blizzard_GamepadSmartNavigation/SecureHelper.lua:26)
local function restricted()
	return insecure() and C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.Combat)
end
-- Run Blizzard's side as secure code. The keys it writes into the Blizzard table it runs on (its
-- first argument: the object of a method) are Blizzard's; every other key keeps its writer, as the
-- game keeps a writer per value (taint model, mechanism 1). `watch` is the taint snapshot's (`arm`):
-- the table's entries before the call, to tell after it which keys the call wrote.
local watch
local snaps = setmetatable({}, { __mode = "k" })
-- Native frames store Lua fields in their userdata environment.
local function fields(t) return type(t) == "userdata" and debug.getfenv(t) or t end
local function finish(was, on, before, ok, ...)
	secure = was
	if before then before(on) end
	if not ok then error((...), 0) end
	return ...
end
function SIM_SECURE(fn, on, ...)
	local was = secure
	secure = true
	return finish(was, on, not was and watch and watch(on), pcall(fn, on, ...))
end
-- run an addon's handler from Blizzard's side, insecure as the game runs it (a frame's own script)
function SIM_INSECURE(fn, ...)
	if not secure then return fn(...) end
	secure = false
	return finish(true, nil, nil, pcall(fn, ...))
end

-- The original and its entry stay secure. The addon's post-hook runs as addon code.
function SIM_HOOK(t, k, orig, fn)
	local function hooked(...)
		local args, n = { ... }, select("#", ...)
		local function after(...)
			SIM_INSECURE(fn, unpack(args, 1, n))
			return ...
		end
		return after(orig(...))
	end
	t = fields(t)
	rawset(t, k, hooked)
	local base = snaps[t]
	if base then base[k] = hooked end
end

-- BaseDialog.lua's template handlers keep the caller's context. Addon hooks never inherit it.
local hook = M.HookScript
local function dialog(f)
	hook(f, "OnShow", function(self) GamepadMode.FrameControlsManager:FrameShown(self) end)
	hook(f, "OnHide", function(self) GamepadMode.FrameControlsManager:FrameHidden(self) end)
end
function M:HookScript(key, fn)
	hook(self, key, function(...) return SIM_INSECURE(fn, ...) end)
end

SIM_REFUSED = {}
-- the addon whose code made the call: the nearest addon chunk on the stack, as the client names
-- its files (`@<Addon>/<file>.lua`, `@Interface/AddOns/<Addon>/<file>.lua`)
local function caller()
	local level = 3
	while true do
		local info = debug.getinfo(level, "S")
		if not info then return end
		local addon = info.source:gsub("^@Interface/AddOns/", "@"):match("^@([%w_]+)/[^\n]+%.lua$")
		if addon then return addon end
		level = level + 1
	end
end
local function blocked(what)
	SIM_REFUSED[#SIM_REFUSED + 1] = "ADDON_ACTION_BLOCKED: " .. what
	FIRE("ADDON_ACTION_BLOCKED", caller(), what)
end
local function failed(what)
	SIM_REFUSED[#SIM_REFUSED + 1] = "Interface action failed: " .. what
end

-- A template is protected when it or one it inherits is marked protected="true" in the XML of
-- Blizzard's game UI, not the login screen's (S: docs/wow-ui-source at 733304dd;
-- tests/lua.rs `protected_templates_follow_blizzards_xml` derives this list from it again).
local PROTECTED_TEMPLATES = {}
for name in ([[
ActionBarButtonCodeTemplate ActionBarButtonTemplate ArenaEnemyMatchFrameTemplate
ArenaEnemyPetFrameTemplate ArenaEnemyPrepFrameTemplate BossTargetFrameTemplate
CollectionsSpellButtonTemplate CompactPartyPetUnitFrameTemplate CompactRaidGroupUnitFrameTemplate
CompactUnitFrameTemplate ContainedCompactUnitFrameTemplate ExtraActionButtonTemplate
GamepadActionBarButtonTemplate GamepadActionBarPetButtonTemplate GamepadClassActionButtonTemplate
GamepadFlyoutPopupButtonBaseTemplate GamepadFlyoutPopupButtonTemplate GamepadFlyoutTemplate
GamepadPetActionFlyoutButtonTemplate GamepadSpellFlyoutPopupButtonTemplate HeirloomSpellButtonTemplate
MainBarActionBarButtonTemplate MultiBar1ButtonTemplate MultiBar2ButtonTemplate MultiBar3ButtonTemplate
MultiBar4ButtonTemplate MultiBar5ButtonTemplate MultiBar6ButtonTemplate MultiBar7ButtonTemplate
MultiCastActionButtonTemplate MultiCastSpellButton OverrideActionBarButtonTemplate
PartyMemberFrameTemplate PartyMemberPetFrameTemplate PetActionButtonTemplate PossessButtonTemplate
ProfessionButtonTemplate QuickKeybindFrameTemplate RaidFrameSocialPlayerTemplate RaidGroupButtonTemplate
SecureActionButtonTemplate SecureAuraButtonTemplate SecureAuraHeaderTemplate
SecureFrameParentPropagationTemplate SecureFrameTemplate SecureGroupHeaderTemplate
SecureGroupPetHeaderTemplate SecureHandlerAttributeTemplate SecureHandlerBaseTemplate
SecureHandlerClickTemplate SecureHandlerDoubleClickTemplate SecureHandlerDragTemplate
SecureHandlerEnterLeaveTemplate SecureHandlerMouseUpDownTemplate SecureHandlerMouseWheelTemplate
SecureHandlerShowHideTemplate SecureHandlerStateTemplate SecurePartyHeaderTemplate
SecurePartyPetHeaderTemplate SecureRaidGroupHeaderTemplate SecureRaidPetHeaderTemplate
SecureUnitButtonTemplate SpellButtonTemplate SpellFlyoutPopupButtonTemplate StanceButtonTemplate
TargetFrameTemplate TargetofTargetFrameTemplate ToySpellButtonTemplate
]]):gmatch("%S+") do PROTECTED_TEMPLATES[name] = true end
local protectedFrames
function SIM_PROTECTED_TEMPLATE(template)
	for name in template:gmatch("[^,%s]+") do
		if PROTECTED_TEMPLATES[name] then protectedFrames = nil return true end
	end
	return false
end

-- Protection spreads to a protected frame's parents and to the frames it anchors to (M
-- 2026-11-28: the chat legend's anchor target turned protected), and on from a frame protected
-- that way (M 2026-12-10, CombatProbe 1A: WCWindowState's parent FrameGlow turned protected, and so
-- did NineSlice, which FrameGlow anchors to, S: FocusEffects.lua FrameGlowMixin).
-- Only adding a protected root or changing an outgoing edge of a reachable frame
-- can change this set. Ordinary layout must not walk the protected tree per anchor.
local explicit = M.IsProtected
local function protectedSet()
	if protectedFrames then return protectedFrames end
	local set, work = {}, explicitFrames()
	for i = 1, #work do set[work[i]] = true end
	local i = 1
	while work[i] do
		local f = work[i]
		i = i + 1
		local up = f:GetParent()
		if up and not set[up] then set[up] = true work[#work + 1] = up end
		for n = 1, f:GetNumPoints() do
			local _, to = f:GetPoint(n)
			if type(to) == "string" then to = _G[to] end
			if to and not set[to] then set[to] = true work[#work + 1] = to end
		end
	end
	protectedFrames = set
	return set
end
local function protected(f)
	return explicit(f) or protectedSet()[f] == true
end
function M:IsProtected()
	if explicit(self) then return true, true end
	return protectedSet()[self] == true, false
end
function M:CanChangeProtectedState()
	return not (fighting() and protected(self))
end
-- S (SimpleFrameAPIDocumentation): whether this code may set the frame's attributes now; the
-- same test as the attribute refusal below
M.CanChangeAttribute = M.CanChangeProtectedState

-- M 2026-11-28 (FloatingChatFrame): invalid even for a secure caller, before layout changes.
local function anchor(f, to)
	if protectedFrames and not protectedFrames[f] then return to end
	if to and not M.IsObjectType(to, "Frame") and M.IsObjectType(to, "Region")
		and M.IsObjectType(f, "Frame") and protected(f) then
		local reason = "Cannot anchor protected frames to regions"
		SIM_REFUSED[#SIM_REFUSED + 1] = reason
		error(reason, 3)
	end
	if protectedFrames and protectedFrames[f] then protectedFrames = nil end
	return to
end
-- The argument whose parent or anchors the method changes.
for name, moved in pairs({ SetParent=1, ClearAllPoints=1, ClearPoint=1, SetScrollChild=2, FillRaw=2 }) do
	local fn = M[name]
	if fn then
		M[name] = function(...)
			if protectedFrames and protectedFrames[select(moved, ...)] then protectedFrames = nil end
			return fn(...)
		end
	end
end

-- SecureStateDriver.lua writes both driver and watch results through the secure manager.
local watches = {}
local function assign(f, name, value)
	if M.GetAttribute(f, name) ~= value then SIM_SECURE(M.SetAttribute, f, name, value) end
end
local function visibility(f, shown)
	SIM_SECURE(M.SetShown, f, shown)
	assign(f, "statehidden", not shown or nil)
end
local function updateWatch(f)
	local unit = M.GetAttribute(f, "unit")
	local exists = unit and UnitExists(unit) or false
	if watches[f] then assign(f, "state-unitexists", exists) else visibility(f, exists) end
end
local setAttribute = M.SetAttribute
function M:SetAttribute(name, value)
	setAttribute(self, name, value)
	if name == "unit" and watches[self] ~= nil then updateWatch(self) end
end

-- M 2026-11-14: SmartNavigation hooks the hide of every window it has focused, a wrapped call:
-- in a fight the window closed, "Interface action failed", and the pad stayed on it
local managed = setmetatable({}, { __mode = "k" })
do
	local setShown = M.SetShown
	function M:SetShown(on, ...)
		if not on and self:IsShown() and managed[self] and restricted() then
			failed("SmartNavigation's hide of " .. tostring(self:GetName() or self:GetObjectType()))
		end
		return setShown(self, on, ...)
	end
end
-- A protected frame's layout, visibility and attributes, from insecure code in a fight (M: taint
-- model, "What fails": SetPoint/SetSize/Show on protected frames). Both clients route Show and
-- Hide through SetShown and Enable and Disable through SetEnabled.
for _, k in ipairs({ "SetShown", "SetPoint", "SetAllPoints", "ClearAllPoints", "SetSize", "SetWidth",
	"SetHeight", "SetScale", "SetParent", "SetAttribute", "SetEnabled", "StartMoving", "StartSizing",
	"StopMovingOrSizing" }) do
	local fn = M[k]
	if fn then
		M[k] = function(f, ...)
			if fighting() and protected(f) then
				return blocked(tostring(f:GetName() or f:GetObjectType()) .. ":" .. k .. "()")
			end
			return fn(f, ...)
		end
	end
end
-- M 2026-12-01: CreateFrame given a parent runs SmartNavigation's hook, which re-reads the window
-- holding it, refused in a fight; the frame is still made
local create = CreateFrame
function CreateFrame(kind, name, parent, ...)
	local f = create(kind, name, parent, ...)
	if parent and next(managed) and restricted() then
		local p = type(parent) == "string" and _G[parent] or parent
		while p do
			if managed[p] then
				failed("SmartNavigation's hook for CreateFrame(" .. tostring(name or kind) .. ")")
				break
			end
			p = p:GetParent()
		end
	end
	return f
end

-- M 2026-11-14: a Lua Click runs PostClick without the protected action.
function SIM_PRESS(button, action)
	if not explicit(button) or not insecure() or IsHardwareEvent() then return true end
	SIM_REFUSED[#SIM_REFUSED + 1] = "press: " .. tostring(button:GetName() or button:GetObjectType()) .. " " .. action
	return false
end

local function matches(k)
	local negate = k:sub(1, 2) == "no"
	if negate then k = k:sub(3) end
	local yes
	if k == "combat" then yes = InCombatLockdown()
	elseif k == "group" then yes = IsInGroup()
	elseif k == "group:party" then yes = IsInGroup() and not IsInRaid()
	elseif k == "group:raid" then yes = IsInRaid()
	else return false end
	return (not yes) == negate
end
function SecureCmdOptionParse(expr)
	for part in expr:gmatch("[^;]+") do
		local groups, value = part:match("^%s*(%[.*%])%s*(.-)%s*$")
		if not groups then return (part:match("^%s*(.-)%s*$")) end
		for group in groups:gmatch("%[(.-)%]") do
			local match = true
			for token in group:gmatch("[^,]+") do
				if not matches(token:match("^%s*(.-)%s*$"):lower()) then
					match = false
					break
				end
			end
			if match then return value end
		end
	end
end
local drivers = {}
local function update(f, state, expr)
	local value = SecureCmdOptionParse(expr)
	if state == "visibility" then
		if value == "show" or value == "hide" then visibility(f, value == "show") end
	elseif value then
		if value == "nil" then value = nil end
		assign(f, "state-" .. state, tonumber(value) or value)
	end
end
function RegisterStateDriver(f, state, expr)
	if not f:CanChangeProtectedState() then return blocked("RegisterStateDriver()") end
	protect(f)
	protectedFrames = nil
	drivers[f] = drivers[f] or {}
	drivers[f][state] = expr
	update(f, state, expr)
end
function UnregisterStateDriver(f, state)
	if not f:CanChangeProtectedState() then return blocked("UnregisterStateDriver()") end
	if not state then drivers[f] = nil elseif drivers[f] then drivers[f][state] = nil end
end
function RegisterUnitWatch(f, asState)
	if fighting() then return blocked("RegisterUnitWatch()") end
	watches[f] = not not asState
	updateWatch(f)
end
function UnitWatchRegistered(f) return watches[f] ~= nil end
function UnregisterUnitWatch(f)
	if fighting() then return blocked("UnregisterUnitWatch()") end
	watches[f] = nil
end
local function refresh()
	for f, states in pairs(drivers) do
		for state, expr in pairs(states) do update(f, state, expr) end
	end
	for f in pairs(watches) do updateWatch(f) end
end

-- Install the management hooks first so refused calls never reach them.
local function wrap(t, k, make)
	local fn = type(t) == "table" and rawget(t, k)
	if type(fn) == "function" then t[k] = make(fn) end
end
local function refuse(t, k, when, report)
	wrap(t, k, function(fn)
		return function(...)
			if when() then return report(k .. "()") end
			return fn(...)
		end
	end)
end
-- SecureHelper:WrapFunction: an insecure caller outside the combat restriction is let through,
-- and the function then runs securely through the helper's attribute handler (S: SecureHelper.lua
-- InvokeFunction); in the restriction it is refused with "Interface action failed" and no event
-- (M: FrameHidden and MarkFrame*, game-code-rules.md)
local function secureHelper(t, k)
	wrap(t, k, function(fn)
		return function(...)
			if restricted() then return failed(k .. "()") end
			return SIM_SECURE(fn, ...)
		end
	end)
end
local function remember(t, k)
	wrap(t, k, function(fn)
		return function(a, b, ...)
			managed[a == t and b or a] = true
			return fn(a, b, ...)
		end
	end)
end
local function lookup(name)
	local space, member = name:match("^([%w_]+)%.([%w_]+)$")
	if space then return rawget(_G, space), member end
	return _G, name
end
local function guard()
	-- refused to addon code at all: ReloadUI (M: `ADDON_ACTION_BLOCKED: WowCompanion called Reload()`,
	-- history.md)
	local function reload() return blocked("Reload()") end
	refuse(_G, "ReloadUI", insecure, reload)
	refuse(rawget(_G, "C_UI"), "Reload", insecure, reload)
	-- refused to addon code in a fight (M: taint model, "What fails": UseAction, SetBindingClick,
	-- SetPreferredGamepadInteractTarget; the binding stack row: an override binding set again only
	-- works out of a fight; PickupAction and spellbook pickups, 2026-11-24)
	for _, name in ipairs({ "UseAction", "SetBindingClick", "SetPreferredGamepadInteractTarget",
		"SetOverrideBinding", "SetOverrideBindingClick", "SetOverrideBindingSpell", "SetOverrideBindingMacro",
		"SetOverrideBindingItem", "ClearOverrideBindings", "PickupAction", "C_SpellBook.PickupSpellBookItem" }) do
		local t, k = lookup(name)
		refuse(t, k, fighting, blocked)
	end
	-- SecureHandlerSetFrameRef and SecureHandlerWrapScript set attributes of Blizzard's protected
	-- LOCAL_API_Frame (S: SecureHandlers.lua), refused in a fight like any protected frame's
	refuse(_G, "SecureHandlerSetFrameRef", fighting, function() return blocked("SecureHandlerSetFrameRef()") end)
	refuse(_G, "SecureHandlerWrapScript", fighting, function() return blocked("SecureHandlerWrapScript()") end)
	-- the windows the controller manages, as the calls that make them so go through (inside the
	-- refusal, so a refused call manages nothing)
	local gamepad = rawget(_G, "GamepadMode")
	local controls = type(gamepad) == "table" and gamepad.FrameControlsManager
	remember(_G, "SmartNavigation_MarkFrameFocusable")
	remember(controls, "FrameShown")
	-- the calls SmartNavigation's SecureHelper:WrapFunction wraps (S: FrameControlsManager.lua,
	-- SmartNavigation.lua), and MarkFrame* (M, game-code-rules.md)
	for _, k in ipairs({ "FrameShown", "FrameHidden", "HandlePopupShown", "HandlePopupHide" }) do
		secureHelper(controls, k)
	end
	for _, k in ipairs({ "OnDropDownShown", "SetRightStickScrollingEnabled", "ShowCursor", "HideCursor",
		"RemovePanelInfo", "SelectFirstButton", "SelectTopLeftButton", "SetTargetButtonForFrame",
		"SetScrollFrameForFrame", "SetWrapping", "SetGridHeightCompensation", "SetUseGridNavigation",
		"HandlePanelOpen", "RefreshButtonGroups" }) do
		secureHelper(rawget(_G, "SmartNavigation"), k)
	end
	secureHelper(_G, "SmartNavigation_MarkFrameFocusable")
	secureHelper(_G, "SmartNavigation_MarkFrameIgnored")
end

-- The taint audit's view: a global is Blizzard's when it existed before the first addon, and so is
-- every value in a table those globals reached, as it was then (taint model: "every value
-- remembers who wrote it"); anything else an addon wrote. Tables the client lists as its own
-- machinery (`engine`) are no game's and are left out.
local function arm(engine)
	local roots = {}
	-- A reload can seed SavedVariables before boot. Their TOCs identify the addon-owned roots.
	local saved = {}
	for i = 1, C_AddOns.GetNumAddOns() do
		for _, key in ipairs({ "SavedVariables", "SavedVariablesPerCharacter" }) do
			for name in (C_AddOns.GetAddOnMetadata(i, key) or ""):gmatch("[^,%s]+") do
				saved[name] = true
			end
		end
	end
	snaps[_G] = roots
	local function snapshot(t)
		if type(t) ~= "table" or snaps[t] or t == SIM_REFUSED or engine and engine[t] then return end
		local s = {}
		snaps[t] = s
		for k, v in next, t do
			s[k] = v
			snapshot(v)
		end
	end
	for name, v in next, _G do
		if not saved[name] then
			roots[name] = v
			snapshot(v)
		end
	end
	local blizzard = allFrames and allFrames() or {}
	for _, f in ipairs(blizzard) do snapshot(fields(f)) end
	-- the audit walks tables only, and these frames are userdata: the Lua fields written on
	-- Blizzard's frames since, as the audit prints a line (M: game-code-rules.md's first rule)
	function SIM_FRAME_WRITES()
		local out = {}
		for _, f in ipairs(blizzard) do
			local t = fields(f)
			local base = snaps[t]
			for k, v in next, t do
				if base[k] ~= v then
					out[#out + 1] = "Addon\t" .. tostring(f:GetName() or f:GetObjectType()) .. "." .. tostring(k)
				end
			end
		end
		table.sort(out)
		return out
	end
	-- the table's entries now; the returned function marks the keys changed since as Blizzard's
	function watch(t)
		t = fields(t)
		local base = snaps[t]
		if not base then return end
		local before = {}
		for k, v in next, t do before[k] = v end
		return function()
			for k, v in next, t do
				if before[k] ~= v then base[k] = v end
			end
			for k in next, before do
				if rawget(t, k) == nil then base[k] = nil end
			end
		end
	end
	function issecurevariable(t, k)
		if k == nil then t, k = _G, t end
		t = fields(t)
		local base = snaps[t]
		if not base then return true end
		local v = base[k]
		if v ~= nil and v == rawget(t, k) then return true end
		return false, "Addon"
	end
end
return { guard = guard, arm = arm, refresh = refresh, anchor = anchor, dialog = dialog,
	driven = function(f) return drivers[f] ~= nil end }
