-- The one combat and taint model every simulated client runs (finding 12 of the 2026-12-15
-- review). Every rule here has its source beside it: measured in this game (docs/taint-model.md,
-- docs/game-code-rules.md, docs/history.md, the `ours` column of docs/api-surface.tsv) or read in
-- Blizzard's own code and documentation for this build (docs/wow-ui-source, the client's
-- IsProtectedFunction flag). A rule reported only elsewhere (the wiki) is not modelled. Where the
-- simulator and a measured rule disagree, the simulator is wrong.
--
-- As in the game, a refusal is never a Lua error in the caller: the call does nothing, and
--  * a protected call fires ADDON_ACTION_BLOCKED (addon, function) (measured: ReloadUI, history.md);
--  * a call SmartNavigation's SecureHelper wraps shows "Interface action failed" and fires
--    nothing (measured: game-code-rules.md, "with no ADDON_ACTION_BLOCKED");
--  * a protected action of a Lua Click simply does not run (measured 2026-11-14: PostClick runs,
--    the macro never).
-- Each refusal is also kept in SIM_REFUSED, so a test sees what the player's game would refuse.
--
-- A client loads it over its widget method table (with its own IsProtected), a function listing
-- the frames it made explicitly protected, its way to protect one, and the rows of
-- docs/api-surface.tsv in the protected and nocombat tiers; IsHardwareEvent is the client's. The returned `guard` wraps the Blizzard
-- stand-ins defined so far (call it once they all exist), `arm` takes the taint snapshot just
-- before the first addon, and `combat` re-evaluates the state drivers when a fight starts or
-- ends. Secure execution is SECURE_EXEC, set while the client (or this model) runs Blizzard's
-- side: a secure snippet, a state driver, the game's own screen.
local M, explicitFrames, protect, apiRows = ...

local function insecure() return SECURE_EXEC ~= true end
function issecure() return SECURE_EXEC == true end
local function fighting() return InCombatLockdown() and insecure() end
-- SecureHelper's test (Blizzard_GamepadSmartNavigation/SecureHelper.lua:26)
local function restricted()
	return insecure() and C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.Combat)
end

SIM_REFUSED = {}
-- the addon whose code made the call: the nearest addon chunk on the stack, as the client names
-- its files (`@<Addon>/<file>.lua`, `@Interface/AddOns/<Addon>/<file>.lua`)
local function caller()
	for level = 3, 30 do
		local info = debug.getinfo(level, "S")
		if not info then return end
		local addon = info.source:gsub("^@Interface/AddOns/", "@"):match("^@([%w_]+)/[^\n]+%.lua$")
		if addon then return addon end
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
-- Blizzard's game UI (not the login screen's)
-- (S: docs/wow-ui-source at 733304dd; tests/lua.rs `protected_templates_follow_blizzards_xml`
-- derives this list from it again).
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
-- the clients ask this as they make a frame from a template
function SIM_PROTECTED_TEMPLATE(template)
	for name in template:gmatch("[^,%s]+") do
		if PROTECTED_TEMPLATES[name] then return true end
	end
	return false
end

-- Protection spreads to a protected frame's parents and to the frames it anchors to, and those
-- are protected in turn (M 2026-11-28: the chat legend's anchor target turned protected; M
-- 2026-12-10: FrameGlow and NineSlice above WCWindowState). Worked out when asked, from the
-- client's tree, so it cannot go stale.
local explicit = M.IsProtected
local function protectedSet()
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

-- the windows the controller manages: marked focusable, or shown to the controls manager
local managed = setmetatable({}, { __mode = "k" })

-- A protected frame's layout, visibility and attributes, from insecure code in a fight (M: taint
-- model, "What fails"). Both clients route Show and Hide through SetShown and Enable and Disable
-- through SetEnabled. The originals stay the clients' and this model's secure path.
local original = {}
for _, k in ipairs({ "SetShown", "SetPoint", "SetAllPoints", "ClearAllPoints", "SetSize", "SetWidth",
	"SetHeight", "SetScale", "SetParent", "SetAttribute", "SetEnabled", "StartMoving", "StartSizing",
	"StopMovingOrSizing" }) do
	local fn = M[k]
	if fn then
		original[k] = fn
		M[k] = function(f, ...)
			if fighting() and protected(f) then
				return blocked(tostring(f:GetName() or f:GetObjectType()) .. ":" .. k .. "()")
			end
			return fn(f, ...)
		end
	end
end
-- M 2026-11-14: SmartNavigation hooks the hide of every window it has focused, a wrapped call:
-- in a fight the window closed, "Interface action failed", and the pad stayed on it
do
	local setShown = M.SetShown
	function M:SetShown(on, ...)
		if not on and managed[self] and restricted() then
			failed("SmartNavigation's hide of " .. tostring(self:GetName() or self:GetObjectType()))
		end
		return setShown(self, on, ...)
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

-- A protected action of a secure button (its macro) runs only in the player's own press: a key
-- bound to the button, a click of the mouse. A Lua Click runs PostClick but never the macro
-- (M 2026-11-14, game-code-rules.md). The clients ask this before running a button's macro.
function SIM_PRESS(button)
	if not explicit(button) or not insecure() or IsHardwareEvent() then return true end
	SIM_REFUSED[#SIM_REFUSED + 1] = "press: " .. tostring(button:GetName() or button:GetObjectType()) .. " macro"
	return false
end

-- State drivers: Blizzard's secure code sets a frame's state (or shows it) as the macro
-- conditions change, in a fight too (M: taint model, "Secure snippets ... state drivers").
-- Only the conditions the clients can know are true: [combat] and [nocombat]; a unit or target
-- condition is false, as with no unit.
local drivers = setmetatable({}, { __mode = "k" })
local function conditional(expr)
	local combat = InCombatLockdown()
	for part in expr:gmatch("[^;]+") do
		local groups, value = part:match("^%s*(%[.*%])%s*(.-)%s*$")
		if not groups then return (part:match("^%s*(.-)%s*$")) end
		for group in groups:gmatch("%[(.-)%]") do
			local match = true
			for token in group:gmatch("[^,]+") do
				local k = token:match("^%s*(.-)%s*$"):lower()
				if k == "combat" and not combat or k == "nocombat" and combat or k ~= "combat" and k ~= "nocombat" then
					match = false
					break
				end
			end
			if match then return value end
		end
	end
end
local function update(f, state, expr)
	local value = conditional(expr)
	value = tonumber(value) or value
	local was = SECURE_EXEC
	SECURE_EXEC = true
	local ok, err = pcall(function()
		if state == "visibility" then
			if value == "show" or value == "hide" then original.SetShown(f, value == "show") end
		elseif f:GetAttribute("state-" .. state) ~= value then
			original.SetAttribute(f, "state-" .. state, value)
		end
	end)
	SECURE_EXEC = was
	if not ok then error(err, 0) end
end
function RegisterStateDriver(f, state, expr)
	if not f:CanChangeProtectedState() then return blocked("RegisterStateDriver()") end
	protect(f)
	drivers[f] = drivers[f] or {}
	drivers[f][state] = expr
	update(f, state, expr)
end
function UnregisterStateDriver(f, state)
	if not f:CanChangeProtectedState() then return blocked("UnregisterStateDriver()") end
	if not state then drivers[f] = nil elseif drivers[f] then drivers[f][state] = nil end
end
local function combat()
	for f, states in pairs(drivers) do
		for state, expr in pairs(states) do update(f, state, expr) end
	end
end

-- Calls the game refuses to insecure code, wrapped where the client defines them
local wrapped = setmetatable({}, { __mode = "k" })
local function wrap(t, k, make)
	local fn = type(t) == "table" and rawget(t, k)
	if type(fn) ~= "function" or wrapped[fn] then return end
	local new = make(fn)
	wrapped[new] = true
	t[k] = new
end
local function refuse(t, k, when, report)
	wrap(t, k, function(fn)
		return function(...)
			if when() then return report(k .. "()") end
			return fn(...)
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
	if name:match("^[%w_]+$") then return _G, name end
end
local function guard()
	-- docs/api-surface.tsv: a protected function by the client's own IsProtectedFunction flag, or
	-- measured protected, is refused to addon code at all (ReloadUI: ADDON_ACTION_BLOCKED ... Reload());
	-- one measured out-of-combat only is refused in a fight
	for _, row in ipairs(apiRows) do
		local t, k = lookup(row.name)
		local measured = row.ours:find("^measured") ~= nil
		if t and row.tier == "protected" and (measured or row.conditions:find("IsProtectedFunction", 1, true)) then
			refuse(t, k, insecure, k == "ReloadUI" and function() return blocked("Reload()") end or blocked)
		elseif t and row.tier == "nocombat" and measured then
			refuse(t, k, fighting, blocked)
		end
	end
	-- M 2026-11-24 (taint model): PickupAction and spellbook pickups are refused to an addon in a fight
	refuse(_G, "PickupAction", fighting, blocked)
	refuse(rawget(_G, "C_SpellBook"), "PickupSpellBookItem", fighting, blocked)
	-- the calls SmartNavigation's SecureHelper:WrapFunction wraps (S: FrameControlsManager.lua,
	-- SmartNavigation.lua): refused to insecure code under the combat restriction, "Interface action
	-- failed" with no event (M: FrameHidden and MarkFrame*, game-code-rules.md)
	local gamepad = rawget(_G, "GamepadMode")
	local controls = type(gamepad) == "table" and gamepad.FrameControlsManager
	remember(_G, "SmartNavigation_MarkFrameFocusable")
	remember(controls, "FrameShown")
	for _, k in ipairs({ "FrameShown", "FrameHidden", "HandlePopupShown", "HandlePopupHide" }) do
		refuse(controls, k, restricted, failed)
	end
	for _, k in ipairs({ "OnDropDownShown", "SetRightStickScrollingEnabled", "ShowCursor", "HideCursor",
		"RemovePanelInfo", "SelectFirstButton", "SelectTopLeftButton", "SetTargetButtonForFrame",
		"SetScrollFrameForFrame", "SetWrapping", "SetGridHeightCompensation", "SetUseGridNavigation",
		"HandlePanelOpen", "RefreshButtonGroups" }) do
		refuse(rawget(_G, "SmartNavigation"), k, restricted, failed)
	end
	refuse(_G, "SmartNavigation_MarkFrameFocusable", restricted, failed)
	refuse(_G, "SmartNavigation_MarkFrameIgnored", restricted, failed)
end

-- The taint audit's view: a global is Blizzard's when it existed before the first addon, and so is
-- every value in a table those globals reached, as it was then (taint model: "every value
-- remembers who wrote it"); anything else an addon wrote.
local function arm()
	local roots, snaps = {}, setmetatable({}, { __mode = "k" })
	local function snapshot(t)
		if type(t) ~= "table" or snaps[t] then return end
		local s = {}
		snaps[t] = s
		for k, v in next, t do
			s[k] = v
			snapshot(v)
		end
	end
	for name, v in next, _G do
		roots[name] = v
		snapshot(v)
	end
	function issecurevariable(t, k)
		if k == nil then t, k = _G, t end
		local base = t == _G and roots or snaps[t]
		if not base then return true end
		local v = base[k]
		if v ~= nil and v == rawget(t, k) then return true end
		return false, "Addon"
	end
end
-- `driven(frame)`: the frame's state drivers, for a test
return { guard = guard, arm = arm, combat = combat, driven = function(f) return drivers[f] end }
