local function location(p, name)
	local zone = C_Map.GetMapInfo(p.map)
	if not zone then error("Unknown map " .. p.map, 0) end
	return { map=p.map, x=p.x, y=p.y, name=name or p.name, zone=zone.name,
		locationKind=p.locationKind or "spot", source=p.source, precision=p.precision, role=p.role,
		units="map percent", radiusYards=p.radiusYards, support=p.support,
		measured_motion=p.measured_motion, conflict=p.conflict, yards=p.yards or WC.YardsTo(p.map,p.x,p.y) }
end

local function resolve(to)
	if not to then return a, location(a) end
	local kind, id = to:match("^(%a+):(%d+)$")
	local comp = WC.Use("compendium")
	local info = comp and comp.thing and comp.thing(kind, tonumber(id))
	if not info then return nil, {locationKind="absent",name=to} end
	local role = kind=="quest" and (a.role or (info.inLog and "ends" or "starts"))
	local choice = role and info[role] or info
	local p = choice.spots and choice.spots[1]
	local result = p and location(p,p.name or info.name) or {name=info.name,locationKind=choice.locationKind}
	result.role, result.instances = role or nil, choice.instances
	result.baseline_unverified = choice.baseline_unverified or info.baseline_unverified
	return p, result
end
