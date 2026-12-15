-- Stats.Middle(at, total): the lower middle of { [value] = weight } whose
-- weights sum to total, nil with none (pure Lua, no game calls; tested by
-- python -I tools/guard.py tools/test_market_price.py).
local Stats = {}
WC.Stats = Stats

function Stats.Middle(at, total)
	local values, run = {}, 0
	for v in pairs(at) do values[#values + 1] = v end
	table.sort(values)
	for _, v in ipairs(values) do
		run = run + at[v]
		if run * 2 >= total then return v end
	end
end
