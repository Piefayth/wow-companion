-- The nav capability (see Engine.lua, Capabilities): aim(map, x, y, label), release(), clear(),
-- travel(fromMap, fromX, fromY, toMap, toX, toY), jumps(), world(map, x, y), here(); nearest and
-- find are the Compendium's (Harvest_Checklist/Provide.lua). x and y are the 0-100 map coordinates
-- players quote.

-- Built in: positions from the game alone (aiming is a pins addon's or Polestar's arrow).
WC.Provide("nav", "builtin", {
	-- world(map, x, y) -> continent, north, west in yards; here() -> the player's the same way
	world = function(map, x, y)
		local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x / 100, y / 100))
		if not (ok and pos) then return nil end
		local a, b = pos:GetXY()
		return cont, a, b
	end,
	here = function()
		local a, b, _, inst = UnitPosition("player")
		if not a then return nil end
		return inst, a, b
	end,
}, { rank = 0 })

-- Polestar: its arrow (Polestar/Nav/Nav.lua) and the planner the arrow walks by (Nav/Travel.lua:
-- travel times and the jumps). GPL: called, never copied. Counts only while Polestar is loaded. No
-- NPC, object or quest of its Codex is read here. The planner's own data is not ours to vouch for:
-- its lifts, portals and class teleports are placed from CMaNGOS classic-db and its inns from pfQuest
-- (Polestar's THIRD_PARTY.md), the private-server data the project bans (CLAUDE.md), so its times
-- and jumps stand until the player rules on the arrow (docs/PLAN.md).
local function nav()
	local N = Polestar and Polestar.Nav
	return type(N) == "table" and N or nil
end
local OWNER = "WowCompanion"
local function guideStep()
	local G = Polestar and Polestar.Engine
	local ok, step = pcall(function() return G and G.GetStepIndex and G.GetStepIndex() end)
	return ok and step or nil
end
-- What aim() pointed at, and the guide's step then. Polestar tells its followers
-- (Nav.API.Follow) the frame after the target changes: ours gone with the guide on
-- a new step and the arrow back on it is Polestar's step-change release, so it is
-- aimed again; gone any other way (Back to the guide, a point picked, the player's
-- clear) it is let go. Under the death helper's hold it waits underneath.
local held, following
local function keep()
	local N = nav()
	if not (held and N and N.API) then return end
	local ok, active, owner = pcall(N.API.Active)
	if not ok or owner == OWNER or (N.IsHeld and N.IsHeld()) then return end
	local step = guideStep()
	if step ~= held.step and not (N.IsOverride and N.IsOverride()) then
		local h = held
		WC.Safely("nav Navigate", N.API.Navigate, OWNER, h.map, h.x / 100, h.y / 100, h.label)
		h.step = step
	else
		held = nil
	end
end
WC.Provide("nav", "Polestar", {
	-- its documented public API (Nav.API.Navigate, x and y as 0-1 fractions).
	-- The aim stays through arriving: Polestar lets a picked point go only when
	-- the guide's step changes, and then it is aimed again (held, below), until
	-- release() or the player lets it go (Back to the guide, a point of theirs).
	aim = function(map, x, y, label)
		local N = nav()
		if not (N and N.API and N.API.Navigate) then return nil end
		local ok, set = pcall(N.API.Navigate, OWNER, map, x / 100, y / 100, label)
		if not (ok and set) then return nil end
		held = { map = map, x = x, y = y, label = label, step = guideStep() }
		if not following and N.API.Follow then
			local okF, did = pcall(N.API.Follow, OWNER, keep)
			following = okF and did
		end
		return true
	end,
	-- the aim lets go; the arrow is the guide's again
	release = function()
		held = nil
		local N = nav()
		if N and N.API and N.API.Cancel then WC.Safely("nav Cancel", N.API.Cancel, OWNER) end
		return true
	end,
	-- seconds of travel between two points by Polestar's planner (fromMap nil: from the player, the
	-- Hearthstone included), or nil, "busy" (Polestar's planning budget for this frame is spent: ask
	-- next frame) | "unreachable" (the planner found no way) | "unknown". Never its public
	-- Nav.API.Estimate: when the planner finds no way, that returns the straight line at running speed
	-- as if it were a time (Journey.Estimate), so a route ordered on it can cross what has no way.
	-- Nav.EstimateTravel is the planner itself, nil when there is no way.
	travel = function(fromMap, fromX, fromY, toMap, toX, toY)
		local N = nav()
		if not (N and N.EstimateTravel) then return nil, "unknown" end
		local from = fromMap and { map = fromMap, x = fromX, y = fromY } or nil
		local ok, seconds, why = pcall(N.EstimateTravel, from, { map = toMap, x = toX, y = toY }, true)
		if not ok then return nil, "unknown" end
		if seconds then return seconds end
		return nil, why == "busy" and "busy" or "unreachable"
	end,
	-- every way this character can jump across the world: the Hearthstone and
	-- the class teleports Polestar knows they can cast (Transit.Teleports:
	-- known, reagents in the bags; Teleport: Moonglade, a mage's cities, Astral
	-- Recall to the inn). -> { { name, map, x, y, cast, ready = seconds until
	-- castable, cooldown = its full cooldown (nil: none) }, ... }; points live
	-- map points (Polestar's are in its era frame, turned into the map's)
	jumps = function()
		local N = nav()
		local P = Polestar
		local C = P and P.Compat
		if not (N and C and C.WorldToMap) then return {} end
		local out = {}
		local function add(name, at, cast, ready, cooldown)
			if type(at) ~= "table" or not (at.c and at.wx and at.wy and at.map) then return end
			local ok, x, y = pcall(C.WorldToMap, at.c, at.wx, at.wy, at.map)
			if ok and x then
				out[#out + 1] = { name = name, map = at.map, x = x, y = y, cast = cast or 10, ready = ready or 0, cooldown = cooldown }
			end
		end
		local okI, inn = pcall(N.BoundInn)
		inn = okI and inn or nil
		if inn and C_Item.GetItemCount(6948) > 0 then
			local start, duration = C_Container.GetItemCooldown(6948)
			local okB, base = pcall(function() return C.GetItemBaseCooldown and C.GetItemBaseCooldown(6948) end)
			add("Hearthstone to " .. (inn.name or "the inn"), inn, 10,
				start > 0 and duration > 2 and math.max(0, start + duration - GetTime()) or 0, okB and base or 3600)
		end
		local X = P.Transit
		local okT, list = pcall(function() return X and X.Teleports and X.Teleports(GetServerTime()) end)
		for _, t in ipairs(okT and type(list) == "table" and list or {}) do
			add(t.name, t.bind and inn or t.to, t.cast, t.ready, t.length and t.length > 0 and t.length or nil)
		end
		return out
	end,
	-- drops our aim only (API.Cancel): the arrow goes back to the questing guide
	clear = function()
		local N = nav()
		if not (N and N.API and N.API.Cancel) then return nil end
		local ok, done = pcall(N.API.Cancel, OWNER)
		if ok and done then return true end
	end,
}, { addon = "Polestar", rank = 10, check = function()
	local N = nav()
	if not N then return false, "Polestar.Nav is gone" end
	if not (N.API and N.API.Navigate) then return false, "no Nav.API.Navigate" end
	return true
end })
