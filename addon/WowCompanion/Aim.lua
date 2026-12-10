-- The one aim: what the nav provider's arrow and the pins provider's "aim" layer point at, and
-- which page set it (the Compendium's critique, 2026-12-04: the Compendium and Loot each
-- kept their own "I hold the arrow" over the one arrow, so aiming in one left another's button
-- saying "Stop aiming" and its let-go dropped the other's aim; three pairs of words for one act).
--   WC.Aim.Set(owner, key, points, label)   points { { map, x, y, label?, color? }, ... } (x, y
--       0-100): the arrow at the first (the caller puts the nearest first), every point pinned
--   WC.Aim.Holds(owner, key)                whether owner's key is aimed at now (key nil: anything of owner's)
--   WC.Aim.Hold(owner, key)                 owner holds the aim with no point: the arrow and pins give way
--                                           (a guide standing inside the area it led to)
--   WC.Aim.Release(owner)                   lets go when owner holds the aim (nil: whoever does)
--   WC.Aim.Crown(owner, key, ways, centre)  the ring round the arrow while owner's key is aimed at (the nav
--                                           capability's crown: Places.lua's T.Crown ways, centre "done" or nil);
--                                           each new aim, hold or release clears it
--   WC.Aim.OnChange(fn)                     fn(owner, key) whenever the aim changes (nil, nil: none)
--   WC.Aim.Can()                            whether an arrow or pins addon can aim at all
local LAYER = "aim"
local held -- { owner, key }
local told = {}

WC.Aim = {}

local function tell()
	for _, fn in ipairs(told) do WC.Safely("aim changed", fn, held and held.owner, held and held.key) end
end

function WC.Aim.Can() return WC.Has("nav", "aim") or WC.Has("pins", "set") end

-- A page can offer Guide only when this coordinate can be drawn.
function WC.Aim.Guide(owner, spot, words)
	if not (spot and spot.map and spot.x and spot.y and WC.Aim.Can()) then return end
	return { words = words or "Guide me", fn = function()
		WC.Aim.Set(owner, table.concat({ spot.map, spot.x, spot.y }, ":"), { spot }, spot.name)
	end }
end

function WC.Aim.Holds(owner, key)
	return held ~= nil and held.owner == owner and (key == nil or held.key == key)
end

function WC.Aim.Set(owner, key, points, label)
	if not (points and points[1]) then return end
	local first = points[1]
	if WC.Has("nav", "aim") then WC.Use("nav").aim(first.map, first.x, first.y, first.label or label) end
	if WC.Has("pins", "set") then
		local pins = {}
		for i, p in ipairs(points) do pins[i] = { map = p.map, x = p.x, y = p.y, color = p.color, label = p.label or label } end
		WC.Use("pins").set(LAYER, pins)
	end
	held = { owner = owner, key = key }
	tell()
end

function WC.Aim.Hold(owner, key)
	if WC.Has("nav", "release") then WC.Use("nav").release() end
	if WC.Has("pins", "clear") then WC.Use("pins").clear(LAYER) end
	local was = held
	held = { owner = owner, key = key }
	if not (was and was.owner == owner and was.key == key) then tell() end
end

function WC.Aim.Release(owner)
	if not held or (owner and held.owner ~= owner) then return end
	held = nil
	if WC.Has("nav", "release") then WC.Use("nav").release() end
	if WC.Has("pins", "clear") then WC.Use("pins").clear(LAYER) end
	tell()
end

function WC.Aim.Crown(owner, key, ways, centre)
	if WC.Aim.Holds(owner, key) and WC.Has("nav", "crown") then WC.Use("nav").crown(ways, centre) end
end

function WC.Aim.OnChange(fn) told[#told + 1] = fn end
