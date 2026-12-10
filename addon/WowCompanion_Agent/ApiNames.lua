-- The client's own list of its API, for the developers: every global function and every function
-- of a C_ namespace that the game's own code set (issecurevariable: an addon's are left out).
-- python -I tools/guard.py tools/api_names.py reads it through the strip into docs/api-1.60.1.txt; agent code
-- cannot walk _G, its sandbox's _G being its own.
--   WowCompanion_ApiNames.Dump()        makes the list; its length in bytes and its number of names
--   WowCompanion_ApiNames.Page(i, size) the list's i-th page of size bytes
-- The list: the build's line ("1.60.1 71309"), then the names sorted, each a line of one character
-- (48 + how many leading characters it shares with the name before) and the rest of the name.
WowCompanion_ApiNames = {}
local text = ""

function WowCompanion_ApiNames.Dump()
	local names = {}
	for key, value in next, _G do
		if type(key) == "string" and issecurevariable(key) then
			if type(value) == "function" then
				names[#names + 1] = key
			elseif type(value) == "table" and key:match("^C_%w+$") then
				for name, member in next, value do
					if type(name) == "string" and type(member) == "function" and issecurevariable(value, name) then
						names[#names + 1] = key .. "." .. name
					end
				end
			end
		end
	end
	table.sort(names)
	local version, build = GetBuildInfo()
	local lines, before = { version .. " " .. build }, ""
	for i, name in ipairs(names) do
		local shared, most = 0, math.min(#name, #before, 74)
		while shared < most and name:byte(shared + 1) == before:byte(shared + 1) do
			shared = shared + 1
		end
		lines[i + 1] = string.char(48 + shared) .. name:sub(shared + 1)
		before = name
	end
	text = table.concat(lines, "\n")
	return #text, #names
end

function WowCompanion_ApiNames.Page(i, size)
	return text:sub((i - 1) * size + 1, i * size)
end
