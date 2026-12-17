-- The one combat and taint model every simulated client runs (finding 12 of the 2026-12-15
-- review): only what was measured in the game, each rule with its source in docs/taint-model.md
-- or docs/game-code-rules.md and a case in tests/lua.rs and tools/test_wowsim.py. Where the
-- simulator and a measured rule disagree, the simulator is wrong; nothing here is a guess at
-- what the game might also refuse.
--
-- A client loads it once its Blizzard stand-ins exist and calls the returned `arm` just before
-- the first addon. It is given the client's widget method table and a function listing the
-- frames the client made protected itself (a secure template, a state driver). Secure execution
-- is the client's: SECURE_EXEC while it runs a snippet or a driver, or its own unguarded methods.
local M, explicitFrames = ...

local function insecure() return SECURE_EXEC ~= true end
local function fighting() return InCombatLockdown() and insecure() end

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

-- A protected frame's layout, visibility and attributes, from insecure code in a fight (M: taint
-- model, "What fails"). The client's own methods route Show and Hide through SetShown and Enable
-- and Disable through SetEnabled where it guards them.
for _, k in ipairs({ "SetShown", "SetPoint", "SetAllPoints", "ClearAllPoints", "SetSize", "SetWidth",
	"SetHeight", "SetScale", "SetParent", "SetAttribute", "SetEnabled", "StartMoving", "StartSizing",
	"StopMovingOrSizing" }) do
	local fn = M[k]
	if fn then
		M[k] = function(f, ...)
			if fighting() and protected(f) then
				error("ADDON_ACTION_BLOCKED: " .. k .. " on " .. (f:GetName() or f:GetObjectType()), 2)
			end
			return fn(f, ...)
		end
	end
end

-- Calls the game refuses to insecure code in a fight, guarded where the client defines them.
local function refuse(t, k, why, when)
	local fn = t and rawget(t, k)
	if type(fn) ~= "function" then return end
	t[k] = function(...)
		if when() then error(why .. ": " .. k, 2) end
		return fn(...)
	end
end
local blocked = "ADDON_ACTION_BLOCKED"
-- M 2026-11-24: an override binding set again only works out of a fight
for _, k in ipairs({ "SetOverrideBinding", "SetOverrideBindingClick", "SetOverrideBindingSpell",
	"SetOverrideBindingMacro", "SetOverrideBindingItem", "ClearOverrideBindings" }) do
	refuse(_G, k, blocked, fighting)
end
-- M 2026-11-24: PickupAction and spellbook pickups in a fight
refuse(_G, "PickupAction", blocked, fighting)
refuse(rawget(_G, "C_SpellBook"), "PickupSpellBookItem", blocked, fighting)
-- M 2026-11-14: the panel manager hides through SmartNavigation's hook, a wrapped call
refuse(_G, "HideUIPanel", "Interface action failed", fighting)
refuse(_G, "ShowUIPanel", "Interface action failed", fighting)
-- M (game-code-rules.md): SecureHelper wraps FrameHidden and MarkFrame*; in a fight an addon's
-- call is "Interface action failed" with no ADDON_ACTION_BLOCKED
local gamepad = rawget(_G, "GamepadMode")
refuse(gamepad and gamepad.FrameControlsManager, "FrameHidden", "Interface action failed", fighting)
refuse(_G, "SmartNavigation_MarkFrameFocusable", "Interface action failed", fighting)
refuse(_G, "SmartNavigation_MarkFrameIgnored", "Interface action failed", fighting)
-- game-code-rules.md: ReloadUI() is protected, a press only
refuse(_G, "ReloadUI", "ADDON_ACTION_FORBIDDEN", function() return insecure() and not IsHardwareEvent() end)

-- M 2026-12-01: CreateFrame given a parent runs SmartNavigation's hook, which re-reads the window
-- holding it, refused in a fight once the controller manages that window
local managed = {}
local function remember(t, k)
	local fn = t and rawget(t, k)
	if type(fn) ~= "function" then return end
	t[k] = function(a, b, ...)
		if a == t then managed[b] = true else managed[a] = true end
		return fn(a, b, ...)
	end
end
remember(_G, "SmartNavigation_MarkFrameFocusable")
remember(gamepad and gamepad.FrameControlsManager, "FrameShown")
local create = CreateFrame
function CreateFrame(kind, name, parent, ...)
	if parent and fighting() then
		local p = type(parent) == "string" and _G[parent] or parent
		while p do
			if managed[p] then
				error("Interface action failed: CreateFrame(" .. tostring(name or kind) .. ") under a managed window", 2)
			end
			p = p:GetParent()
		end
	end
	return create(kind, name, parent, ...)
end

-- The taint audit's view: a global is Blizzard's when it existed before the first addon, and so is
-- every value in a table those globals reached, as it was then (taint model: "every value
-- remembers who wrote it"). Anything else an addon wrote.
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
local function arm()
	for name, v in next, _G do
		roots[name] = v
		snapshot(v)
	end
end
function issecurevariable(t, k)
	if k == nil then t, k = _G, t end
	local base = t == _G and roots or snaps[t]
	if not base then return true end
	local v = base[k]
	if v ~= nil and v == rawget(t, k) then return true end
	return false, "Addon"
end
return arm
