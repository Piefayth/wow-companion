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
	if not (comp and comp.thing) then return nil,{name=to,locationKind="unavailable"} end
	local info = comp.thing(kind,tonumber(id))
	if not info then return nil,{name=to,locationKind="absent"} end
	local role
	if kind=="quest" then
		role = a.role
		if not role then
			if info.inLog==nil then return nil,{name=info.name,locationKind="role_unknown",starts=info.starts,ends=info.ends} end
			role = info.inLog and "ends" or "starts"
		end
	end
	local choice = role and info[role] or info
	if choice.pending then return nil,{name=info.name,locationKind="pending",pending=true,role=role} end
	local p = choice.spots and choice.spots[1]
	local result = p and location(p,p.name or info.name) or {name=info.name,locationKind=choice.locationKind}
	result.role, result.instances = role or nil, choice.instances
	result.baseline_unverified = choice.baseline_unverified or info.baseline_unverified
	return p, result
end
