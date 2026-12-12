-- The pins capability from our own pins (Pins.lua), minimap and world map, each pin
-- tagged with its layer so other pins stay; and the arrow's way (Route.lua).
local GOLD = { 1, 0.82, 0 }
local function builtinSet(layer, points)
	local keep = {}
	for _, p in ipairs(WCPins.List()) do
		if p.layer ~= layer then keep[#keep + 1] = p end
	end
	for _, pt in ipairs(points or {}) do
		local pin = {}
		for k, v in pairs(pt) do pin[k] = v end
		pin.color, pin.layer, pin.r = pt.color or GOLD, layer, pt.r or pt.radius
		keep[#keep + 1] = pin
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
