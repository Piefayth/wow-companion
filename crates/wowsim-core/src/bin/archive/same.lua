local function same(a,b)
	if a == b then return end
	assert(type(a) == "table" and type(b) == "table", "checkpoint value differs")
	for k,v in pairs(a) do same(v,b[k]) end
	for k in pairs(b) do assert(a[k] ~= nil, "unexpected checkpoint entry") end
end
return same
