ROW_PROBLEMS = {}
local List = WC.Style.List
WC.Style.List = function(...)
	local list = List(...)
	for _, name in ipairs({ "Lay", "View" }) do
		local was = list[name]
		list[name] = function(self, ...)
			local out = was(self, ...)
			local bad = ROWS_LIST(self, "the panel's " .. name)
			if bad then ROW_PROBLEMS[#ROW_PROBLEMS + 1] = bad end
			return out
		end
	end
	return list
end
