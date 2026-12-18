function debugstack(co, start, top, bottom)
	local level
	if type(co) == "thread" then
		level = start or 0
	else
		co, start, top, bottom, level = nil, co, start, top, (co or 1) + 1
	end
	local lines = {}
	while true do
		local info
		if co then info = debug.getinfo(co, level, "Sl") else info = debug.getinfo(level, "Sl") end
		if not info then break end
		if info.what == "C" then lines[#lines + 1] = "[C]: ?"
		elseif info.what == "tail" then lines[#lines + 1] = "[tail call]: ?"
		else lines[#lines + 1] = ("[%s]:%d: in function"):format(info.source, info.currentline) end
		level = level + 1
	end
	top, bottom = top or 12, bottom or 10
	if #lines > top + bottom then
		local kept = {}
		for i = 1, top do kept[#kept + 1] = lines[i] end
		kept[#kept + 1] = "..."
		for i = #lines - bottom + 1, #lines do kept[#kept + 1] = lines[i] end
		lines = kept
	end
	return table.concat(lines, "\n")
end
