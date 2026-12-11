-- Settled fused creature habitat maps from Compendium_Places (shipped) and Compendium_PlacesLocal (mine).
-- Pure data/provenance module (no game frames, WC.Kept-safe, property-testable in luagame.py).
-- Reads CompendiumPlaces exclusively through HarvestChecklist.Sources.Places() so addon separation holds.
-- Personal settled pack (source = "mine") takes precedence over shipped (source = "shipped"); provenance
-- is never merged. Shapes are stored as compact 4-yard RLE strings and lazily hydrated into exact
-- Grid.lua shape tables ({ step, rows, j0, j1, n }) on first access and cached per pack table.
local C = HarvestChecklist or {}
HarvestChecklist = C
local F = C.Fused or {}
C.Fused = F

-- Hydration cache keyed by raw pack table (weak keys so replaced packs are collected automatically)
local cache = setmetatable({}, { __mode = "k" })

local function packs()
	local src = C.Sources and C.Sources.Places and C.Sources.Places()
	if type(src) ~= "table" then return nil, nil end
	local mine = type(src.mine) == "table" and type(src.mine.entries) == "table" and src.mine or nil
	local shipped = type(src.shipped) == "table" and type(src.shipped.entries) == "table" and src.shipped or nil
	return mine, shipped
end

-- Hydrate compact RLE string "j:a1-b1,a2;j2:a-b" into an exact Grid.lua shape table.
function F.ParseShape(str, step)
	if type(str) ~= "string" or str == "" then return nil end
	local rows, lo, hi, count = {}, nil, nil, 0
	for part in str:gmatch("[^;]+") do
		local jStr, rest = part:match("^(%-?%d+):(.+)$")
		local j = jStr and tonumber(jStr)
		if j and rest then
			local r = {}
			for seg in rest:gmatch("[^,]+") do
				local aStr, bStr = seg:match("^(%-?%d+)%-(%-?%d+)$")
				local a, b
				if aStr then
					a, b = tonumber(aStr), tonumber(bStr)
				else
					a = tonumber(seg)
					b = a
				end
				if a and b then
					r[#r + 1], r[#r + 2] = a, b
					count = count + b - a + 1
				end
			end
			if #r > 0 then
				rows[j] = r
				if not lo or j < lo then lo = j end
				if not hi or j > hi then hi = j end
			end
		end
	end
	if count == 0 then return nil end
	return { step = step or 4, rows = rows, j0 = lo, j1 = hi, n = count }
end

local function parsePins(str)
	local out = {}
	if type(str) ~= "string" or str == "" then return out end
	for part in str:gmatch("[^;]+") do
		local xStr, yStr = part:match("^([^,]+),([^,]+)$")
		local x, y = tonumber(xStr), tonumber(yStr)
		if x and y then out[#out + 1] = { x = x, y = y } end
	end
	return out
end

local function parseMeta(str)
	if type(str) ~= "string" or str == "" then
		return { lives = 0, log = 0, harvest = 0, kind = "calm" }
	end
	local lives, logN, harvN, kind = str:match("^(%d+),(%d+),(%d+),([%a]+)$")
	return {
		lives = tonumber(lives) or 0,
		log = tonumber(logN) or 0,
		harvest = tonumber(harvN) or 0,
		kind = kind or "calm",
	}
end

local function splitTabs(raw)
	local f1, f2, f3, f4 = "", "", "", ""
	local a = raw:find("\t", 1, true)
	if not a then return raw, f2, f3, f4 end
	f1 = raw:sub(1, a - 1)
	local b = raw:find("\t", a + 1, true)
	if not b then return f1, raw:sub(a + 1), f3, f4 end
	f2 = raw:sub(a + 1, b - 1)
	local c = raw:find("\t", b + 1, true)
	if not c then return f1, f2, raw:sub(b + 1), f4 end
	f3 = raw:sub(b + 1, c - 1)
	f4 = raw:sub(c + 1)
	return f1, f2, f3, f4
end

local function hydrate(pack, key, source)
	local per = cache[pack]
	if not per then
		per = {}
		cache[pack] = per
	end
	local hit = per[key]
	if hit ~= nil then return hit or nil end
	local raw = pack.entries[key]
	if type(raw) ~= "string" or raw == "" then
		per[key] = false
		return nil
	end
	local metaStr, pinsStr, coreStr, bodyStr = splitTabs(raw)
	local step = pack.step or 4
	local entry = {
		core = F.ParseShape(coreStr, step),
		body = F.ParseShape(bodyStr, step),
		pins = parsePins(pinsStr),
		cutoff = pack.cutoff or 0,
		source = source,
		meta = parseMeta(metaStr),
	}
	per[key] = entry
	return entry
end

-- True when either the personal settled pack or the shipped pack holds at least one entry.
function F.HasAny()
	local mine, shipped = packs()
	if mine and next(mine.entries) ~= nil then return true end
	if shipped and next(shipped.entries) ~= nil then return true end
	return false
end

-- Settled fused entry for (npc, map): personal pack ("mine") wins over shipped ("shipped").
-- Returns { core, body, pins, cutoff, source, meta } or nil.
function F.Get(npc, map)
	if not (npc and map) then return nil end
	local mine, shipped = packs()
	local key = npc .. ":" .. map
	if mine and mine.entries[key] ~= nil then
		return hydrate(mine, key, "mine")
	end
	if shipped and shipped.entries[key] ~= nil then
		return hydrate(shipped, key, "shipped")
	end
	return nil
end

-- Convert an entry's pins (map thousandths) into map yards for BookMap framing and marks.
function F.PinsInYards(entry, m)
	local out = {}
	if not (entry and entry.pins and m) then return out end
	local mw, mh = m.w / 1000, m.h / 1000
	for i, p in ipairs(entry.pins) do
		out[i] = { x = p.x * mw, y = p.y * mh }
	end
	return out
end

-- True when Places.lua holds live local observations recorded after the pack's cutoff epoch.
-- Optional lastSeen accepts an entry's own Harvest e.maps[map] timestamp (for restored checkpoints).
function F.HasNewerLive(placed, cutoff, lastSeen)
	if not cutoff then return false end
	if placed and placed.claimed then return false end
	if placed then
		if placed.last and placed.last > cutoff then return true end
		if placed.movers then
			for _, l in ipairs(placed.movers) do
				if l.last and l.last > cutoff then return true end
			end
		end
	end
	if lastSeen and lastSeen > cutoff then return true end
	return false
end

return F
