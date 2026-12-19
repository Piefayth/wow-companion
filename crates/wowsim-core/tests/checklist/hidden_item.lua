local problems = {}
local S = WC.Style
local info, tip = C_Item.GetItemInfo, C_TooltipInfo.GetHyperlink
RED_FONT_COLOR = RED_FONT_COLOR or { r = 1, g = 0.125, b = 0.125 }
-- the tooltip with colours, as the game's lines carry them (a requirement not met in its red)
local function coloured()
	local data = tip("item:159", nil, nil, true)
	for i, line in ipairs(data.lines) do
		line.leftColor = line.leftText:find("^Requires") and { r = RED_FONT_COLOR.r, g = RED_FONT_COLOR.g, b = RED_FONT_COLOR.b } or { r = 1, g = 1, b = 1 }
		-- a red that is not the game's own (a hair off it) is no requirement's
		if line.leftText:find("^%+5 Agility") then line.leftColor = { r = RED_FONT_COLOR.r, g = RED_FONT_COLOR.g + 0.005, b = RED_FONT_COLOR.b } end
		if line.rightText then line.rightColor = { r = 1, g = 1, b = 1 } end
	end
	return data
end
local function read(what)
	local ok, lines = pcall(S.ItemTip, "item:159")
	if not ok then
		problems[#problems + 1] = ("%s: the read threw (%s)"):format(what, tostring(lines))
		return {}
	end
	local function clean(v, at)
		if issecretvalue(v) then problems[#problems + 1] = ("%s: a secret in the lines (%s)"):format(what, at)
		elseif type(v) == "table" then for k, x in pairs(v) do clean(x, at .. "." .. tostring(k)) end end
	end
	clean(lines, "lines")
	local ok2, why = pcall(S.TipHeight, lines, 300)
	if not ok2 then problems[#problems + 1] = ("%s: its height threw (%s)"):format(what, tostring(why)) end
	return lines
end
local function has(lines, left)
	for _, l in ipairs(lines) do if l.left == left then return true end end
	return false
end
C_TooltipInfo.GetHyperlink = function() return coloured() end
local whole = read("nothing hidden")
if not (whole[1] and whole[1].left == "Claimed Cloth" and tostring(whole.kind):find("Item Level 25", 1, true) and has(whole, "Vendors for")
	and whole.icon ~= nil) then
	problems[#problems + 1] = "nothing hidden: the name, the level, the picture and the vendor's price are not all said"
end
local red = false
for _, l in ipairs(whole) do if l.left == "Requires Level 20" and l.red then red = true end end
if not red then problems[#problems + 1] = "nothing hidden: a requirement in the game's red is not marked" end
for _, l in ipairs(whole) do
	if l.left == "+5 Agility" and l.red then problems[#problems + 1] = "nothing hidden: a line a hair off the game's red is marked a requirement" end
end
-- C_Item.GetItemInfo's answers, each hidden in turn, then all
local NAMES = { [1] = "name", [4] = "level", [7] = "kind", [9] = "slot", [10] = "picture", [11] = "vendor price" }
for i = 1, 11 do
	C_Item.GetItemInfo = function(id)
		local r = { info(159) }
		r[i] = HIDDEN(r[i])
		return unpack(r, 1, 11)
	end
	local what = (NAMES[i] or ("answer " .. i)) .. " hidden"
	local lines = read(what)
	if i == 1 and #lines ~= 0 then problems[#problems + 1] = what .. ": an item with no name is shown" end
	-- a kind or a slot unknown: the tooltip's line saying them is no longer known to be the head's, and stays a line
	if i ~= 1 and #lines ~= #whole - (i == 11 and 1 or 0) + ((i == 7 or i == 9) and 1 or 0) then problems[#problems + 1] = what .. (": %d lines of %d"):format(#lines, #whole) end
	if i == 4 and tostring(lines.kind):find("Item Level", 1, true) then problems[#problems + 1] = what .. ": a level said" end
	if i == 11 and has(lines, "Vendors for") then problems[#problems + 1] = what .. ": a price said" end
	if i == 10 and lines.icon ~= nil then problems[#problems + 1] = what .. ": a picture given" end
end
C_Item.GetItemInfo = function(id) return HIDDEN("Claimed Cloth"), HIDDEN("link"), HIDDEN(2), HIDDEN(25), HIDDEN(20), HIDDEN("Armor"), HIDDEN("Leather"),
	HIDDEN(1), HIDDEN("INVTYPE_HEAD"), HIDDEN(1), HIDDEN(3129) end
local load, loads = C_Item.RequestLoadItemDataByID, 0
C_Item.RequestLoadItemDataByID = function(...) loads = loads + 1 return load(...) end
if #read("every answer hidden") ~= 0 then problems[#problems + 1] = "every answer hidden: an item is shown" end
if loads ~= 0 then problems[#problems + 1] = "a hidden name: the item asked for as if it had not come (a draw at each answer, each asking again)" end
C_Item.RequestLoadItemDataByID = load
C_Item.GetItemInfo = function() return info(159) end
-- the tooltip: whole, its lines, each line, and each part of each line
C_TooltipInfo.GetHyperlink = function() return HIDDEN(coloured()) end
-- the game names the item and withholds its tooltip: the head alone, its name the game's
local function headOnly(what)
	local lines = read(what)
	if not (lines[1] and lines[1].left == "Claimed Cloth") then problems[#problems + 1] = what .. ": the known name is not said" end
end
headOnly("the tooltip's every leaf hidden")
C_TooltipInfo.GetHyperlink = function() local d = coloured() d.lines = HIDDEN("lines") return d end
headOnly("the tooltip's lines hidden")
C_TooltipInfo.GetHyperlink = function() return HIDDEN("tooltip") end
headOnly("the tooltip hidden")
C_TooltipInfo.GetHyperlink = function() return nil end
headOnly("no tooltip given")
local n = #coloured().lines
for i = 1, n do
	for _, part in ipairs({ "leftText", "rightText", "type", "leftColor", "rightColor", "line", "r", "g", "b" }) do
		C_TooltipInfo.GetHyperlink = function()
			local d = coloured()
			local line = d.lines[i]
			if part == "line" then d.lines[i] = HIDDEN("line")
			elseif part == "r" or part == "g" or part == "b" then line.leftColor[part] = HIDDEN(1)
			elseif part == "leftColor" or part == "rightColor" then line[part] = line[part] and HIDDEN("colour")
			elseif line[part] ~= nil then line[part] = HIDDEN(line[part]) end
			return d
		end
		local what = ("line %d's %s hidden"):format(i, part)
		local lines = read(what)
		-- the head is the item's own name whatever line is hidden, the tooltip's first too (the next
		-- line was taken for the name)
		if not (lines[1] and lines[1].left == "Claimed Cloth") then
			problems[#problems + 1] = what .. ": the head says " .. tostring(lines[1] and lines[1].left)
		end
	end
end
C_TooltipInfo.GetHyperlink = function() return coloured() end
C_Item.GetItemInfo, C_TooltipInfo.GetHyperlink = info, tip
return problems
