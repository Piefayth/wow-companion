local function location(p, name)
	local zone = C_Map.GetMapInfo(p.map)
	if not zone then error("Unknown map " .. p.map, 0) end
	return { map=p.map, x=p.x, y=p.y, name=name or p.name, zone=zone.name, yards=WC.YardsTo(p.map,p.x,p.y) }
end

local function resolve(to)
	if not to then return a, location(a) end
	local kind, id = to:match("^(%a+):(%d+)$")
	local comp = WC.Use("compendium")
	local info = comp and comp.thing and comp.thing(kind, tonumber(id))
	local best, distance
	for _, p in ipairs(info and info.spots or {}) do
		local yards = WC.YardsTo(p.map,p.x,p.y)
		if not best or yards and (not distance or yards < distance) then best, distance = p, yards end
	end
	if not best then error("No known place for " .. to, 0) end
	return best, location(best, best.name or info.name or to)
end
