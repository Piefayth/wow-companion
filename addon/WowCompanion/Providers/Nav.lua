-- The nav capability (see Engine.lua, Capabilities): aim(map, x, y, label),
-- release(), nearest(kind, line), find{...}, travel(fromMap, fromX, fromY, toMap, toX, toY), jumps(), live(map, x, y, f), clear(). x and y are the 0-100 map coordinates players quote.

-- Built in: positions from the game alone (aiming is a pins addon's or
-- Polestar's).
WC.Provide("nav", "builtin", {
	-- world(map, x, y, f) -> continent, north, west in yards; here() -> the
	-- player's the same way. A frame f is Polestar's: no answer here, never a
	-- point placed by the wrong frame.
	world = function(map, x, y, f)
		if f then return nil end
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

-- Polestar: its arrow and its NPC database (Polestar/Nav/Nav.lua, Nearby.lua).
-- GPL: called, never copied. Counts only while Polestar is loaded.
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
	-- kinds: innkeeper, repair, vendor, food, reagents, trainer, class, weapon,
	-- bank, mailbox, auction, flight, stable; line, a trainer's profession skill
	-- line (165 Leatherworking). Finds; does not aim. The point is a live map
	-- point, as every other place is (Polestar's own era frame turned into the
	-- map's), so travel times and routes take it.
	nearest = function(kind, line)
		local N = nav()
		local near = N and N.nearby
		if not (near and near.Find) then return nil end
		local ok, place, seconds = pcall(near.Find, kind, line)
		if not (ok and type(place) == "table") then return nil end
		local x, y = place.x, place.y
		if place.f then
			local C = Polestar and Polestar.Compat
			local okW, c, a, b = pcall(C.MapToWorld, place.map, x, y, place.f)
			local okM, mx, my = pcall(C.WorldToMap, c, a, b, place.map)
			if not (okW and okM and mx) then return nil end
			x, y = mx, my
		end
		return { name = place.name, npc = place.id, map = place.map, x = x, y = y }, seconds
	end,
	-- seconds of travel between two points by Polestar's planner (fromMap nil: from the player, the
	-- Hearthstone included), or nil, "busy" (Polestar's planning budget for this frame is spent: ask
	-- next frame) | "unreachable" (the planner found no way) | "unknown". Never its public
	-- Nav.API.Estimate: when the planner finds no way, that returns the straight line at running speed
	-- as if it were a time (Journey.Estimate), and a route ordered on it sent the player up Jintha'Alor
	-- twice (2026-11-26). Nav.EstimateTravel is the planner itself, nil when there is no way.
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
	-- find{ kind = "npc"|"object"|"quest", name =, title =, role =, zone =, any =, max = }
	-- -> places, nearest first; each { kind, id, name, title, map, zone, x, y, yards, seconds }.
	-- Every field given must hold, as a plain case-insensitive part of the NPC's
	-- name, its title ("Wolf Riding Instructor"), one of its roles ("trainer",
	-- "banker", "trainer:165", "class:DRUID") or the spawn's zone name. A quest's
	-- places are where it starts. The other faction's NPCs are left out unless
	-- `any`. Polestar.Codex, decoded on first use: a title or role search with no
	-- name decodes every NPC once (about a third of a second).
	find = function(q)
		local C = Polestar and Polestar.Codex
		if not (C and C.Load and C.Each and C.Npc) then return nil, "no Polestar.Codex" end
		local ok, places = pcall(function()
			C.Load()
			local function has(text, part) return part == nil or (text or ""):lower():find(part:lower(), 1, true) ~= nil end
			local other = UnitFactionGroup("player") == "Horde" and "A" or "H"
			local zones, out = {}, {}
			local function zoneName(map)
				if zones[map] == nil then
					local info = C_Map.GetMapInfo(map)
					zones[map] = info and info.name or tostring(map)
				end
				return zones[map]
			end
			local function add(kind, id, name, title, rec)
				if not rec or (rec.faction == other and not q.any) then return end
				for _, s in ipairs(rec.spawns or {}) do
					if s.map and has(zoneName(s.map), q.zone) then
						out[#out + 1] = { kind = kind, id = id, name = name, title = title, map = s.map,
							zone = zoneName(s.map), x = s.x, y = s.y, f = s.f }
					end
				end
			end
			local kind = q.kind or "npc"
			if kind == "quest" then
				C.Each("quest", function(id, name)
					if has(name, q.name) then
						local rec = C.Quest(id)
						local start = rec and rec.start or {}
						for _, npc in ipairs(start.npc or {}) do
							local r = C.Npc(npc)
							if r then add("npc", npc, r.name, "starts " .. name, r) end
						end
						for _, object in ipairs(start.object or {}) do
							local r = C.Object(object)
							if r then add("object", object, r.name, "starts " .. name, r) end
						end
						-- an item that starts it has no place of its own: its sources are .Item(id)'s
						for _, item in ipairs(start.item or {}) do
							out[#out + 1] = { kind = "item", id = item, name = C.Name("item", item), title = "starts " .. name }
						end
					end
				end)
			else
				local decode = kind == "object" and C.Object or C.Npc
				C.Each(kind, function(id, name)
					if not has(name, q.name) then return end
					local rec = decode(id)
					if not (rec and has(rec.subName, q.title)) then return end
					if q.role then
						local held = false
						for _, role in ipairs(rec.roles or {}) do held = held or has(role, q.role) end
						if not held then return end
					end
					add(kind, id, name, rec.subName, rec)
				end)
			end
			-- nearest first: in a straight line from here, on this continent before
			-- any other (the route planner answers only a few a frame); each NPC or
			-- object once, at its nearest spawn; travel seconds for those shown, where
			-- the planner answers this frame
			local P = Polestar.Compat
			local hc, hx, hy
			if P and P.GetPlayerWorldPosition then hc, hx, hy = P.GetPlayerWorldPosition() end
			for _, place in ipairs(out) do
				local c, a, b
				if place.map and P and P.MapToWorld then c, a, b = P.MapToWorld(place.map, place.x, place.y, place.f) end
				place.yards = c and hc and c == hc and math.sqrt((a - hx) ^ 2 + (b - hy) ^ 2) or nil
				place.far = place.yards == nil and (c and 1 or 2) or 0
				place.f = nil
			end
			table.sort(out, function(a, b)
				if a.far ~= b.far then return a.far < b.far end
				return (a.yards or 0) < (b.yards or 0)
			end)
			local nav, seen, places = WC.Use("nav"), {}, {}
			for _, place in ipairs(out) do
				local key = place.kind .. place.id .. (place.title or "")
				if not seen[key] and #places < (q.max or 8) then
					seen[key] = true
					place.far = nil
					place.seconds = place.map and nav and nav.travel and nav.travel(nil, nil, nil, place.map, place.x, place.y)
					places[#places + 1] = place
				end
			end
			return places
		end)
		if ok then return places end
		return nil, tostring(places)
	end,
	-- a point of Polestar's own frame (its Era maps, f = "e") in the live map's,
	-- which the travel times take -> x, y (0-100) | nil
	live = function(map, x, y, f)
		local C = Polestar and Polestar.Compat
		if not (C and C.MapToWorld and C.WorldToMap) then return nil end
		local ok, c, a, b = pcall(C.MapToWorld, map, x, y, f)
		if not (ok and c) then return nil end
		local ok2, lx, ly = pcall(C.WorldToMap, c, a, b, map)
		if ok2 and lx then return lx, ly end
	end,
	-- Polestar's own frames (its Era maps, f = "e") for points from its data
	world = function(map, x, y, f)
		local C = Polestar and Polestar.Compat
		if not (C and C.MapToWorld) then return nil end
		local c, a, b = C.MapToWorld(map, x, y, f)
		if c then return c, a, b end
	end,
	here = function()
		local C = Polestar and Polestar.Compat
		if not (C and C.GetPlayerWorldPosition) then return nil end
		local c, a, b = C.GetPlayerWorldPosition()
		if c then return c, a, b end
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
