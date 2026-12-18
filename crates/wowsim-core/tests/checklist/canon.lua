local function canon(v, seen)
	local t = type(v)
	if t == "number" then return ("%.17g"):format(v) end
	if t == "string" then return ("%q"):format(v) end
	if t ~= "table" then return tostring(v) end
	if seen[v] then return "<again>" end
	seen[v] = true
	local parts, n, keys = {}, #v, 0
	local each = HarvestChecklist.Checkpoint and HarvestChecklist.Checkpoint.Each or pairs
	for _ in each(v) do keys = keys + 1 end
	if n > 0 and keys == n then
		for i = 1, n do parts[i] = canon(v[i], seen) end
	else
		for k, x in each(v) do parts[#parts + 1] = canon(k, seen) .. "=" .. canon(x, seen) end
	end
	seen[v] = nil
	table.sort(parts)
	return "{" .. table.concat(parts, ",") .. "}"
end
function CANON(v) return canon(v, {}) end
function FRAME()
	STAGE_TIME = STAGE_TIME + 0.01
	for f in pairs(FRAMES_) do
		local fn = f.scripts.OnUpdate
		if fn and f.shown then fn(f, 0.01) end
	end
end
