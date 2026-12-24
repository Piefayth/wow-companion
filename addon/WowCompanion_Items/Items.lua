-- Every item a source names, as the game's answer would give it: written by `wow-companion items
-- pack` from the items' census (the client's shipped tables, the server's rows the client cached over
-- them, and what the server answered when asked), in the client's English. Our pages read it through
-- Core's WC.Item (ItemNames.lua: the game's own answer first, this next, the game asked last), the
-- Compendium through its Sources.lua: an item's name at once instead of asking the server for it
-- (Buying's catalogue: thousands of items, most not in the client's cache).
--   WowCompanionItems.Get(id)   name, quality, required level and icon file ID (nil when unknown),
--                               nil alone for an item no source names
--   WowCompanionItems.Named(name) every id whose name is exactly that ({} for none), in the client's
--                               English: a sale's invoice names its item and nothing else
-- The data is one long string (Data.lua), a line an item, "\n<id>\t<name>\t<quality>\t<level>\t<icon>", sorted
-- by id: a string constant loads in a few ms where 25,000 table assignments took 36 to 50, and an item
-- is found by halving the string's bytes, no index built.
WowCompanionItems = WowCompanionItems or { data = "" }

local find, sub, floor, min = string.find, string.sub, math.floor, math.min

local named, namedData = {}, nil
function WowCompanionItems.Named(name)
	if namedData ~= WowCompanionItems.data then named, namedData = {}, WowCompanionItems.data end
	if named[name] then return named[name] end
	local s, out, at = WowCompanionItems.data, {}, 1
	local field = "\t" .. name .. "\t"
	while true do
		local p = find(s, field, at, true)
		if not p then break end
		-- the name's field: an id alone between the line's start and it
		local nl = p
		while nl > 1 and sub(s, nl - 1, nl - 1) ~= "\n" do nl = nl - 1 end
		local id = tonumber(sub(s, nl, p - 1))
		if id and sub(s, nl, p - 1):match("^%d+$") then out[#out + 1] = id end
		at = p + 1
	end
	named[name] = out
	return out
end

-- the line the last lookup read: its data, ID and where the next begins
local readData, readID, readTo
local function lookup(s, id)
	-- the item's line, if any, starts within [lo, hi]
	local lo, hi = 1, #s
	local mid = floor((lo + hi) / 2)
	-- IDs asked in rising order (an auction house's whole read) are a few lines apart: the first cut
	-- falls a few lines past the last one read
	if s == readData and id > readID then lo, mid = readTo, min(readTo + 256, hi) end
	while lo <= hi do
		-- the first line starting at or after mid: the newline before it is at or after mid - 1
		local nl = find(s, "\n", mid - 1, true)
		local start = nl and nl + 1
		if not start or start > hi then
			hi = mid - 1
		else
			local tab = find(s, "\t", start, true)
			local key = tonumber(sub(s, start, tab - 1))
			if key == id then
				local stop = find(s, "\n", tab, true) or #s + 1
				readData, readID, readTo = s, id, stop + 1
				return sub(s, tab + 1, stop - 1)
			elseif key < id then
				lo = start + 1
			else
				hi = mid - 1
			end
		end
		mid = floor((lo + hi) / 2)
	end
	return nil
end

-- Streaming joins for the Compendium index; no catalog tables at addon load.
function WowCompanionItems.Names()
	return WowCompanionItems.data:gmatch("\n(%d+)\t([^\n\t]*)")
end
function WowCompanionItems.EvidenceRows()
	local rows = (WowCompanionItems.evidence or ""):gmatch("\n(%d+)\t[^\t\n]+([^\n]*)")
	return function()
		local id, facts = rows()
		if id then return tonumber(id), facts:find("\tobserved:", 1, true) ~= nil end
	end
end

function WowCompanionItems.Get(id)
	local row = lookup(WowCompanionItems.data, id)
	if row then
		local name, quality, level, icon = row:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t(%d+)$")
		return name, tonumber(quality), tonumber(level), icon ~= "0" and tonumber(icon) or nil
	end
end

-- Only materialize rows a page actually reads; replacing the pack retires its answers.
local evidenceData, reads
function WowCompanionItems.Availability(id)
	local data = WowCompanionItems.evidence
	if not data then return nil, nil, "Evidence not loaded" end
	if evidenceData ~= data then evidenceData, reads = data, {} end
	local hit = reads[id]
	if hit == nil then
		local row = lookup(data, id)
		if row then
			local summary, facts = row:match("^([^\t]+)(.+)$")
			local types = {}
			for key, value in facts:gmatch("\t([%w:-]+)=([^\t]*)") do
				types[#types + 1] = { key=key, text=value }
			end
			hit = {summary, facts:gsub("\t[%w:-]+=", "\t"):sub(2), types}
		else hit = false end
		reads[id] = hit
	end
	if hit then return hit[2], WowCompanionItems.baked, hit[1], hit[3] end
	return nil, WowCompanionItems.baked, "Unconfirmed"
end
