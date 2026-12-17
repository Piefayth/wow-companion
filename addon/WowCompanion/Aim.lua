-- The one aim: what the nav provider's arrow and the pins provider's "aim" layer point at, and
-- which page set it (the Compendium's critique, 2026-12-04: the Compendium and Loot each
-- kept their own "I hold the arrow" over the one arrow, so aiming in one left another's button
-- saying "Stop aiming" and its let-go dropped the other's aim; three pairs of words for one act).
--   WC.Aim.Set(owner, key, points, label)   points { { map, x, y, label?, color? }, ... } (x, y
--       0-100): the arrow at the first (the caller puts the nearest first), only standing spots and explicit coordinates pinned
--       Returns accepted, deferred, pins-only or rejected. Only a successful provider owns a new target.
--       A point may carry world={c,x,y}, z, ze (yards), a dataset-bound polygon
--       (dataset,a,p), or surfaces (alternative world observations), and radius
--       (verified arrival distance on that surface, yards). Only pins use map percentages.
--   WC.Aim.Arrived(owner, key)             whether this aim reached its final walking surface
--   WC.Aim.Holds(owner, key)                whether owner's key is aimed at now (key nil: anything of owner's)
--   WC.Aim.Hold(owner, key)                 owner holds the aim with no point: the arrow and pins give way
--                                           returns a check for whether this same hold still owns it
--   WC.Aim.Release(owner)                   lets go when owner holds the aim (nil: whoever does)
--   WC.Aim.Crown(owner, key, ways, centre)  the ring round the arrow while owner's key is aimed at (the nav
--                                           capability's crown: Places.lua's T.Crown ways, centre "done" or nil);
--                                           each new aim, hold or release clears it
--   WC.Aim.OnChange(fn)                     fn(owner, key, previousOwner) whenever the aim changes (nil, nil: none)
--   WC.Aim.Can()                            whether an arrow or pins addon can aim at all
-- The character saves one destination. An owner with a live model restores its key;
-- a coordinate destination restores its points. The session keeps the subscribers.
WC.Saved("WowCompanion", "WowCompanionAimDB")
local LAYER = "aim"
local told, restore = WC.Kept("Aim/listeners"), WC.Kept("Aim/restore")
WC.Aim = WC.Aim or {}

local pending
local intent = WC.Kept("Aim/intent")
local function commit(target)
	local was = WowCompanionAimDB.target
	intent.latest = pending or target or {}
	WowCompanionAimDB.target = target
	local owner,key = target and target.owner,target and target.key
	for _,fn in ipairs(told) do WC.Safely("aim changed",fn,owner,key,was and was.owner) end
	return target
end

local function clear()
	local nav,pins = WC.Use("nav"),WC.Use("pins")
	if nav and nav.release then nav.release() end
	if pins and pins.clear then pins.clear(LAYER) end
end

local function draw(target,points)
	local first = points[1]
	local entity = first.npc and "npc:"..first.npc or first.object and "object:"..first.object
	local named = entity and target.key==entity
	local function direct()
		if pending~=target then return true end
		local nav,pins=WC.Use("nav"),WC.Use("pins")
		local arrow=nav and nav.aim
		if arrow and entity and not first.stop and nav.spotApproach
			and (not first.locationKind or first.locationKind=="spot")
			and (named and target==WowCompanionAimDB.target or not (first.surfaces or first.world or first.z or first.p or first.observation)) then
			local surfaces,visits,centre = nav.spotApproach(first,named)
			if surfaces==false then return false,visits end
			if named and not (centre or surfaces or visits) then surfaces={} end
			first.surfaces,first.visits = surfaces,visits
			if centre then
				first.x,first.y = centre.x,centre.y
				first.locationKind = "spot"
			end
		end
		pending = nil
		local outcome = arrow and arrow(first.map,first.x,first.y,first.label,first)
		if arrow and outcome~="accepted" and outcome~="deferred" then return true,"rejected" end
		local marks = {}
		for _,p in ipairs(points) do
			if not p.locationKind or p.locationKind=="spot" then marks[#marks+1]=p end
		end
		local marked = pins and pins.set and #marks>0 and pins.set(LAYER,marks)
		if not arrow and not marked then return true,"rejected" end
		if not marked and pins and pins.clear then pins.clear(LAYER) end
		commit(target)
		return true,outcome or "pins-only"
	end
	intent.latest = target
	pending = target
	local done,status = direct()
	if done then return status end
	WC.Background(direct, "Aim", true)
	return "deferred"
end

function WC.Aim.RestoreWith(owner, fn) restore[owner] = fn end
local login = WC.Module("Aim")
function login:Enable()
	self:Event("PLAYER_LOGIN", function()
		local t = WowCompanionAimDB.target
		if not t then return end
		if restore[t.owner] then restore[t.owner](t.key)
		elseif t.points then
			draw(t,t.points)
		else WC.Aim.Release() end
	end)
end

function WC.Aim.Can() return WC.Has("nav", "aim") or WC.Has("pins", "set") end

-- A page can offer Guide only when this coordinate can be drawn.
function WC.Aim.Guide(owner, spot, words)
	if not (spot and spot.map and spot.x and spot.y and WC.Aim.Can()) then return end
	if spot.locationKind and spot.locationKind~="spot" and not WC.Has("nav","aim") then return end
	return { words = words or "Guide me", fn = function()
		local key = spot.stop or table.concat({ spot.map, spot.x, spot.y, spot.entity or "", spot.npc or "",
			spot.object or "", spot.service or "" }, ":")
		WC.Aim.Set(owner, key, { spot }, spot.name)
	end }
end

function WC.Aim.Key(owner)
	local t = WowCompanionAimDB and WowCompanionAimDB.target
	return t and t.owner == owner and t.key or nil
end

function WC.Aim.Holds(owner, key)
	local current = WC.Aim.Key(owner)
	return current ~= nil and (key == nil or current == key)
end

function WC.Aim.Arrived(owner, key)
	local nav = WC.Use("nav")
	return WC.Aim.Holds(owner, key) and nav and nav.arrived and nav.arrived() or false
end

function WC.Aim.Set(owner, key, points, label)
	if not (points and points[1]) then return "rejected" end
	local pins = {}
	for i, p in ipairs(points) do
		local point = {}
		for k,v in pairs(p) do point[k] = v end
		point.label = point.label or (point.locationKind=="area" and "Search area · " .. (label or "")
			or point.locationKind=="reference" and "Reference baseline (unverified) · " .. (label or "") or label)
		pins[i] = point
	end
	return draw({owner=owner,key=key,points=not restore[owner] and pins or nil},pins)
end

-- A replacement followed by release can leave both target and request nil.
function WC.Aim.Watch()
	local token,request = intent.latest,pending
	return function() return intent.latest==token and pending==request end
end

function WC.Aim.Hold(owner, key)
	pending = nil
	clear()
	local target = commit({owner=owner,key=key})
	return function() return WowCompanionAimDB.target == target end
end

function WC.Aim.Release(owner)
	local t = WowCompanionAimDB and WowCompanionAimDB.target
	if pending and (not owner or pending.owner==owner) then pending=nil end
	if t and (not owner or t.owner == owner) then clear(); commit(nil) end
end

function WC.Aim.Crown(owner, key, ways, centre)
	if WC.Aim.Holds(owner, key) and WC.Has("nav", "crown") then WC.Use("nav").crown(ways, centre) end
end

function WC.Aim.OnChange(fn) told[#told + 1] = fn end
