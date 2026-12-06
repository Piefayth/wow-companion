-- The pins capability from our own pins (Pins.lua), minimap and world map, each pin
-- tagged with its layer so other pins stay; and the arrow's way (Route.lua).
local GOLD = { 1, 0.82, 0 }
local function builtinSet(layer, points)
	local keep = {}
	for _, p in ipairs(WCPins.List()) do
		if p.layer ~= layer then keep[#keep + 1] = p end
	end
	for _, pt in ipairs(points or {}) do
		keep[#keep + 1] = { map = pt.map, x = pt.x, y = pt.y, f = pt.f, r = pt.r or 25, label = pt.label,
			color = pt.color or GOLD, layer = layer }
	end
	WCPins.Set(keep)
	return true
end
WC.Provide("pins", "builtin", {
	set = builtinSet,
	clear = function(layer) return builtinSet(layer, {}) end,
	-- the arrow's way (Route.lua): route(lines, marks), route(nil) none
	route = function(lines, marks) return WCPins.Route(lines, marks) end,
}, { rank = 0 })
