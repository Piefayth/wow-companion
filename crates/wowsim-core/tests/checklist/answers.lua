local Cl = HarvestChecklist.Claims
for _, name in ipairs(ANSWERS) do
	local fn = Cl[name]
	Cl[name] = function(a, b)
		QUIET = QUIET + 1
		local ok, r = pcall(fn, a, b)
		QUIET = QUIET - 1
		if not ok then error(r) end
		if QUIET > 0 then return r end
		local i = debug.getinfo(2, "Sn") or { source = "test" }
		local by = (i.source:match("^@(.*)$") or "test") .. ":" .. (i.name or "?")
		READ[name] = READ[name] or {}
		READ[name][by] = true
		if name == "Loot" then
			local form = "eglink:loot[" .. tostring(a):gsub("%d+", "N") .. "]"
			ASKED[form] = ASKED[form] or {}
			ASKED[form][by] = true
		end
		return WRAP(r, name, by)
	end
end
debugprofilestop = function() return 0 end
