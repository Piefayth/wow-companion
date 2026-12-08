-- The nav capability (see Engine.lua, Capabilities): aim(map, x, y, label), release(),
-- travel(fromMap, fromX, fromY, toMap, toX, toY), jumps(), world(map, x, y), here(); nearest and
-- find are the Compendium's (Harvest_Checklist/Provide.lua). x and y are the 0-100 map coordinates
-- players quote.

-- Built in: positions from the game alone (aiming is WowCompanion_Nav's arrow).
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

-- Polestar: the planner its arrow walks by (Nav/Travel.lua: travel times and the jumps), until our own
-- (WowCompanion_Travel's Plan.lua, which walks once the walking maps' step search is there); the arrow
-- and its waypoint are ours
-- (WowCompanion_Nav). GPL: called, never copied. Counts only while Polestar is loaded. No NPC, object
-- or quest of its Codex is read here. The planner's own data is not ours to vouch for: its lifts,
-- portals, class teleports and inns are placed from private servers' databases (Polestar's
-- THIRD_PARTY.md), the data the project bans (CLAUDE.md), so its times and jumps stand only until ours.
local function nav()
	local N = Polestar and Polestar.Nav
	return type(N) == "table" and N or nil
end
WC.Provide("nav", "Polestar", {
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
}, { addon = "Polestar", rank = 10, check = function()
	local N = nav()
	if not N then return false, "Polestar.Nav is gone" end
	if not N.EstimateTravel then return false, "no Nav.EstimateTravel" end
	return true
end })

-- Paired field measurements read the other HUD's last paint. Nav.Sample would advance
-- its planner. A hidden needle or a non-directional instruction has no angle.
WC.Provide("routeWitness", "Polestar", {
	open = function()
		local n = nav()
		local a, api = n and n.arrow, n and n.API
		if not (a and a.GetMode and a.GetAngle and api and api.Active and api.Navigate and api.Cancel) then return nil end
		local owner = "WowCompanion.FieldTrial"
		local function ours()
			local active, who = api.Active()
			return active and who == owner
		end
		return {
			frame = a.frame,
			available = function()
				if n.IsHeld() or (n.IsOverride() and not ours()) then return false, "Polestar already has a manual destination" end
				if not Polestar.Get("nav.arrow") or Polestar.ArrowHidden() or n.HiddenWithGuide() or
					(Polestar.Get("nav.arrowToFollower") and n.FollowerShows()) then return false, "Polestar's arrow is switched off or hidden" end
				return true
			end,
			aim = function(m,x,y,t) return api.Navigate(owner,m,x/100,y/100,t) end,
			cancel = function() return api.Cancel(owner) end,
			owns = ours,
			read = function()
				local mode = a.GetMode() or "hidden"
				if a.IsBusy() then return "busy" end
				if (mode == "travel" or mode == "routing") and a.dial:IsVisible() and a.dial:GetEffectiveAlpha() > 0
					and (a.body:IsShown() or a.sheet:IsShown() or a.dart:IsShown()) then return mode, a.GetAngle() end
				return mode
			end,
		}
	end,
}, { addon = "Polestar" })
