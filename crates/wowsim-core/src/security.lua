-- The one combat and taint model every simulated client runs (finding 12 of the 2026-12-15
-- review): only what was measured in the game, each rule with its source in docs/taint-model.md
-- or docs/game-code-rules.md and a case in tests/lua.rs and tools/test_wowsim.py. Where the
-- simulator and a measured rule disagree, the simulator is wrong; nothing here is a guess at
-- what the game might also refuse.
--
-- A client loads it over its widget method table, with a function listing the frames it made
-- protected itself (a secure template, a state driver). The returned `guard` wraps the
-- Blizzard stand-ins defined so far (call it once they all exist); `arm` takes the taint
-- snapshot just before the first addon. Secure execution is the client's: SECURE_EXEC while it
-- runs a snippet or a driver, or its own methods taken before these were wrapped. Every refusal
-- is kept in SIM_REFUSED, so one an addon's pcall swallowed is still seen.
local M, explicitFrames = ...

SIM_REFUSED = {}
local function refused(why, level)
	SIM_REFUSED[#SIM_REFUSED + 1] = why
	error(why, level + 1)
end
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
-- model, "What fails"). Both clients route Show and Hide through SetShown.
for _, k in ipairs({ "SetShown", "SetPoint", "SetAllPoints", "ClearAllPoints", "SetSize", "SetWidth",
	"SetHeight", "SetScale", "SetParent", "SetAttribute", "SetEnabled", "StartMoving", "StartSizing",
	"StopMovingOrSizing" }) do
	local fn = M[k]
	if fn then
		M[k] = function(f, ...)
			if fighting() and protected(f) then
				refused("ADDON_ACTION_BLOCKED: " .. k .. " on " .. tostring(f:GetName() or f:GetObjectType()), 2)
			end
			return fn(f, ...)
		end
	end
end

-- M 2026-12-01: CreateFrame given a parent runs SmartNavigation's hook, which re-reads the window
-- holding it, refused in a fight once the controller manages that window (marked focusable, or
-- shown to the controls manager)
local managed = setmetatable({}, { __mode = "k" })
local create = CreateFrame
function CreateFrame(kind, name, parent, ...)
	if parent and fighting() then
		local p = type(parent) == "string" and _G[parent] or parent
		while p do
			if managed[p] then
				refused("Interface action failed: CreateFrame(" .. tostring(name or kind) .. ") under a managed window", 2)
			end
			p = p:GetParent()
		end
	end
	return create(kind, name, parent, ...)
end

local wrapped = setmetatable({}, { __mode = "k" })
local function wrap(t, k, make)
	local fn = type(t) == "table" and rawget(t, k)
	if type(fn) ~= "function" or wrapped[fn] then return end
	local new = make(fn)
	wrapped[new] = true
	t[k] = new
end
-- Calls the game refuses to insecure code in a fight
local function refuse(t, k, why, when)
	wrap(t, k, function(fn)
		return function(...)
			if when() then refused(why .. ": " .. k, 2) end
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
local function guard()
	local gamepad = rawget(_G, "GamepadMode")
	local controls = type(gamepad) == "table" and gamepad.FrameControlsManager
	remember(_G, "SmartNavigation_MarkFrameFocusable")
	remember(controls, "FrameShown")
	local blocked, failed = "ADDON_ACTION_BLOCKED", "Interface action failed"
	-- M 2026-11-24: an override binding set again only works out of a fight
	for _, k in ipairs({ "SetOverrideBinding", "SetOverrideBindingClick", "SetOverrideBindingSpell",
		"SetOverrideBindingMacro", "SetOverrideBindingItem", "ClearOverrideBindings" }) do
		refuse(_G, k, blocked, fighting)
	end
	-- M 2026-11-24: PickupAction and spellbook pickups in a fight
	refuse(_G, "PickupAction", blocked, fighting)
	refuse(rawget(_G, "C_SpellBook"), "PickupSpellBookItem", blocked, fighting)
	-- M 2026-11-14: the panel manager shows and hides through SmartNavigation's wrapped hooks
	refuse(_G, "HideUIPanel", failed, fighting)
	refuse(_G, "ShowUIPanel", failed, fighting)
	-- M (game-code-rules.md): SecureHelper wraps FrameHidden and MarkFrame*, and FrameShown the same
	-- way (S: FrameControlsManager.lua); in a fight an addon's call is "Interface action failed"
	refuse(controls, "FrameHidden", failed, fighting)
	refuse(controls, "FrameShown", failed, fighting)
	refuse(_G, "SmartNavigation_MarkFrameFocusable", failed, fighting)
	refuse(_G, "SmartNavigation_MarkFrameIgnored", failed, fighting)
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
return { guard = guard, arm = arm }
