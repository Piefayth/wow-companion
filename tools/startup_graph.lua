-- Compile an observation graph to CBOR-sized trees with explicit alias edges. Mark
-- shared nodes, table keys, their owners, and large containers before emitting pages.
return function(root, emit, edge)
	local counts, visited, ids, nodes = {}, {}, {[root]=1}, {root}
	local function count(t)
		if counts[t] then counts[t] = counts[t]+1; return end
		counts[t] = 1
		for k,v in pairs(t) do
			if type(k) == "table" then count(k); counts[k]=counts[k]+1 end
			if type(v) == "table" then count(v) end
		end
	end
	count(root)
	local external, sizes = {}, {}
	local function size(t)
		if visited[t] then return sizes[t] or 0 end
		visited[t] = true
		local n = 1
		local ext = counts[t] > 1
		for k,v in pairs(t) do
			n = n+1
			if type(k) == "table" then size(k); ext = true end
			if type(v) == "table" then
				n = n+size(v)
				if external[v] or not sizes[v] then ext = true end
			end
		end
		external[t] = ext or n > 256
		sizes[t] = external[t] and 1 or n
		return sizes[t]
	end
	size(root)
	local function id(t)
		if not ids[t] then nodes[#nodes+1] = t; ids[t]=#nodes end
		return ids[t]
	end
	local i=1
	while nodes[i] do
		local fields, n, emitted = {}, 0, false
		for k,v in pairs(nodes[i]) do
			local kr, vr = type(k) == "table", type(v) == "table" and external[v]
			if kr or vr then
				edge(i,(kr and 1 or 0)+(vr and 2 or 0),kr and id(k) or k,vr and id(v) or v)
			else
				fields[k] = v
				n = n + (sizes[v] or 1)
				if n >= 512 then emit(i,fields); fields,n,emitted={},0,true end
			end
		end
		if not emitted or next(fields) ~= nil then emit(i,fields) end
		i=i+1
	end
	return i-1
end
