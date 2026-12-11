-- Settled fused creature density maps from Compendium_Places (shipped) and Compendium_PlacesLocal (mine).
-- Pure data/merge module (no game frames, WC.Kept-safe, property-testable in luagame.py).
-- Reads CompendiumPlaces exclusively through HarvestChecklist.Sources.Places() so addon separation holds.
-- Personal settled pack (source = "mine") takes precedence over shipped (source = "shipped").
-- Schema 2 stores compact quantized 4-yard RLE density grids (levels 1..15 in hex 1..f) plus peak cell
-- life-mass and stationary home pins, hydrated lazily into quantized render runs and a native Grid.lua
-- shape table ({ step, rows, j0, j1, n }). Post-cutoff live Harvest sightings merge mathematically into
-- the same 4-yard density grid via F.MergeLive so baked and live data render in one unified view.
local C = HarvestChecklist or {}
HarvestChecklist = C
local F = C.Fused or {}
C.Fused = F

F.SCHEMA = 2
F.MAX_Q = 15

-- Hydration and live-merge caches (weak keys so replaced packs/entries are collected automatically)
local cache = setmetatable({}, { __mode = "k" })
local mergeCache = setmetatable({}, { __mode = "k" })

local function validPack(p)
	return type(p) == "table" and p.schema == F.SCHEMA and type(p.entries) == "table" and p or nil
end

local function packs()
	local src = C.Sources and C.Sources.Places and C.Sources.Places()
	if type(src) ~= "table" then return nil, nil end
	return validPack(src.mine), validPack(src.shipped)
end

-- Hydrate compact quantized RLE string "j:a1-b1=q,a2=q;j2:a-b=q" (hex q in 1..f) into:
--   rows:  { [j] = { i0, i1, q, ... } } (quantized runs for direct rendering)
--   shape: { step, rows = { [j] = { a, b, ... } }, j0, j1, n } (exact Grid.lua shape for Outline/ShapeBox)
function F.ParseGrid(str, step)
	if type(str) ~= "string" or str == "" then return nil, nil end
	local qRows, binRows, lo, hi, count = {}, {}, nil, nil, 0
	for part in str:gmatch("[^;]+") do
		local jStr, rest = part:match("^(%-?%d+):(.+)$")
		local j = jStr and tonumber(jStr)
		if j and rest then
			local qr, br = {}, {}
			for seg in rest:gmatch("[^,]+") do
				local span, qStr = seg:match("^([^=]+)=([0-9a-fA-F]+)$")
				local q = qStr and tonumber(qStr, 16)
				if span and q and q > 0 then
					local aStr, bStr = span:match("^(%-?%d+)%-(%-?%d+)$")
					local a, b
					if aStr then
						a, b = tonumber(aStr), tonumber(bStr)
					else
						a = tonumber(span)
						b = a
					end
					if a and b and b >= a then
						if q > F.MAX_Q then q = F.MAX_Q end
						qr[#qr + 1], qr[#qr + 2], qr[#qr + 3] = a, b, q
						local bn = #br
						if bn > 0 and a <= br[bn] + 1 then
							if b > br[bn] then br[bn] = b end
						else
							br[bn + 1], br[bn + 2] = a, b
						end
						count = count + b - a + 1
					end
				end
			end
			if #qr > 0 then
				qRows[j] = qr
				binRows[j] = br
				if not lo or j < lo then lo = j end
				if not hi or j > hi then hi = j end
			end
		end
	end
	if count == 0 then return nil, nil end
	return qRows, { step = step or 4, rows = binRows, j0 = lo, j1 = hi, n = count }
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
		return { lives = 0, log = 0, harvest = 0, kind = "calm" }, false, 0
	end
	local lives, logN, harvN, kind, stat, peakStr = str:match("^(%d+),(%d+),(%d+),([%a]+),([01]),([^,]+)$")
	return {
		lives = tonumber(lives) or 0,
		log = tonumber(logN) or 0,
		harvest = tonumber(harvN) or 0,
		kind = kind or "calm",
	}, stat == "1", tonumber(peakStr) or 0
end

local function splitTabs3(raw)
	local a = raw:find("\t", 1, true)
	if not a then return raw, "", "" end
	local f1 = raw:sub(1, a - 1)
	local b = raw:find("\t", a + 1, true)
	if not b then return f1, raw:sub(a + 1), "" end
	return f1, raw:sub(a + 1, b - 1), raw:sub(b + 1)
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
	local metaStr, pinsStr, cellsStr = splitTabs3(raw)
	local step = pack.step or 4
	local rows, shape = F.ParseGrid(cellsStr, step)
	if not rows then
		per[key] = false
		return nil
	end
	local meta, stationary, peak = parseMeta(metaStr)
	local entry = {
		rows = rows,
		shape = shape,
		step = step,
		peak = peak,
		stationary = stationary,
		pins = parsePins(pinsStr),
		cutoff = pack.cutoff or 0,
		source = source,
		meta = meta,
		maxQ = F.MAX_Q,
	}
	per[key] = entry
	return entry
end

-- True when either the personal settled pack or the shipped pack holds at least one schema-2 entry.
function F.HasAny()
	local mine, shipped = packs()
	if mine and next(mine.entries) ~= nil then return true end
	if shipped and next(shipped.entries) ~= nil then return true end
	return false
end

-- Settled fused entry for (npc, map): personal pack ("mine") wins over shipped ("shipped").
-- Returns { rows, shape, step, peak, stationary, pins, cutoff, source, meta, maxQ } or nil.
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

local function coversAnyPin(item, isArea, pinYds, step, spotR, G)
	for _, p in ipairs(pinYds) do
		if isArea then
			if item.shape and G then
				if G.InShape(item.shape, p.x, p.y) or G.ShapeNear(item.shape, p.x, p.y) <= step then return true end
			elseif item.x and item.y then
				local lim = (item.r or spotR) + step
				local dx, dy = item.x - p.x, item.y - p.y
				if dx * dx + dy * dy <= lim * lim then return true end
			end
		else
			if item.x and item.y then
				local lim = math.max(item.r or spotR, step) + step
				local dx, dy = item.x - p.x, item.y - p.y
				if dx * dx + dy * dy <= lim * lim then return true end
			elseif item.shape and G then
				if G.InShape(item.shape, p.x, p.y) or G.ShapeNear(item.shape, p.x, p.y) <= step then return true end
			end
		end
	end
	return false
end

-- Merge post-cutoff live Harvest observations into a baked schema-2 density entry on the same 4-yard grid.
-- Returns `entry` directly (O(1), zero allocation) when there are no fresh observations or when the
-- stationary-pin guard suppresses wide unflipped visits consistent with proven stationary pins.
-- Otherwise sums bakedMass + liveMass (1.0 unit per live life/spot/area), re-quantizes to 1..maxQ, and
-- caches the unified view keyed by (entry, freshPlaced, freshPlaced.last).
function F.MergeLive(entry, freshPlaced, m)
	if not (entry and freshPlaced) then return entry end
	local spots = freshPlaced.spots
	local areas = freshPlaced.areas
	local movers = freshPlaced.movers
	local hasSpots = spots and #spots > 0
	local hasAreas = areas and #areas > 0
	local hasMovers = freshPlaced.moved == true
	local hasFallbackApart = (not hasAreas) and freshPlaced.apart ~= nil
	if not (hasSpots or hasAreas or hasMovers or hasFallbackApart) then return entry end

	local hit = mergeCache[entry]
	if hit and hit.placed == freshPlaced and hit.last == freshPlaced.last then
		return hit.view
	end

	local G = C.Grid
	local T = C.Places
	local step = entry.step or (entry.shape and entry.shape.step) or 4
	local spotR = (T and T.SPOT) or 11.6
	local pinYds = (entry.stationary and entry.pins and #entry.pins > 0 and m) and F.PinsInYards(entry, m) or nil
	local guardPins = pinYds and #pinYds > 0 and not hasMovers

	local keepSpots, keepAreas, keepApart = {}, {}, nil
	if hasSpots then
		for _, s in ipairs(spots) do
			if not (guardPins and coversAnyPin(s, false, pinYds, step, spotR, G)) then
				keepSpots[#keepSpots + 1] = s
			end
		end
	end
	if hasAreas then
		for _, a in ipairs(areas) do
			if not (guardPins and coversAnyPin(a, true, pinYds, step, spotR, G)) then
				keepAreas[#keepAreas + 1] = a
			end
		end
	elseif hasFallbackApart then
		local apart = freshPlaced.apart
		if not (guardPins and coversAnyPin({ shape = apart }, true, pinYds, step, spotR, G)) then
			keepApart = apart
		end
	end

	if #keepSpots == 0 and #keepAreas == 0 and not keepApart and not hasMovers then
		mergeCache[entry] = { placed = freshPlaced, last = freshPlaced.last, view = entry }
		return entry
	end

	local nx = m and m.w and math.max(1, math.ceil(m.w / step)) or nil
	local ny = m and m.h and math.max(1, math.ceil(m.h / step)) or nil
	local maxQ = entry.maxQ or F.MAX_Q
	local peak = (entry.peak and entry.peak > 0) and entry.peak or 1
	local scale = peak / maxQ

	local mass = {}
	for j, row in pairs(entry.rows) do
		local mj = {}
		mass[j] = mj
		for k = 1, #row, 3 do
			local w = row[k + 2] * scale
			for i = row[k], row[k + 1] do
				mj[i] = w
			end
		end
	end

	local function inBounds(i, j)
		return (not nx or (i >= 0 and i < nx)) and (not ny or (j >= 0 and j < ny))
	end

	local function addCell(i, j, dw)
		local mj = mass[j]
		if not mj then
			mj = {}
			mass[j] = mj
		end
		mj[i] = (mj[i] or 0) + dw
	end

	local function addShape(sh, weight)
		if not (sh and sh.rows) then return false end
		local n = 0
		for j, row in pairs(sh.rows) do
			if not ny or (j >= 0 and j < ny) then
				for k = 1, #row, 2 do
					local a, b = row[k], row[k + 1]
					if nx then
						if a < 0 then a = 0 end
						if b >= nx then b = nx - 1 end
					end
					if b >= a then n = n + b - a + 1 end
				end
			end
		end
		if n == 0 then return false end
		local dw = weight / n
		for j, row in pairs(sh.rows) do
			if not ny or (j >= 0 and j < ny) then
				for k = 1, #row, 2 do
					local a, b = row[k], row[k + 1]
					if nx then
						if a < 0 then a = 0 end
						if b >= nx then b = nx - 1 end
					end
					for i = a, b do addCell(i, j, dw) end
				end
			end
		end
		return true
	end

	local halfDiag = step * 0.70710678
	local function addAnnulus(cx, cy, lo, hi, weight)
		local i0, i1 = math.floor((cx - hi) / step), math.floor((cx + hi) / step)
		local j0, j1 = math.floor((cy - hi) / step), math.floor((cy + hi) / step)
		if nx then
			if i0 < 0 then i0 = 0 end
			if i1 >= nx then i1 = nx - 1 end
		end
		if ny then
			if j0 < 0 then j0 = 0 end
			if j1 >= ny then j1 = ny - 1 end
		end
		local loCut = math.max(0, lo - halfDiag)
		local hiCut = hi + halfDiag
		local lo2, hi2 = loCut * loCut, hiCut * hiCut
		local cells = {}
		for j = j0, j1 do
			local dy = (j + 0.5) * step - cy
			local dy2 = dy * dy
			for i = i0, i1 do
				local dx = (i + 0.5) * step - cx
				local d2 = dx * dx + dy2
				if d2 >= lo2 and d2 <= hi2 then
					cells[#cells + 1] = i
					cells[#cells + 1] = j
				end
			end
		end
		if #cells == 0 and lo <= 0 then
			local ci, cj = math.floor(cx / step), math.floor(cy / step)
			if inBounds(ci, cj) then
				cells[1], cells[2] = ci, cj
			end
		end
		local n = #cells / 2
		if n == 0 then return false end
		local dw = weight / n
		for k = 1, #cells, 2 do
			addCell(cells[k], cells[k + 1], dw)
		end
		return true
	end

	local mergedPins = {}
	if entry.stationary and not hasMovers and entry.pins then
		for i, p in ipairs(entry.pins) do mergedPins[i] = p end
	end

	local liveAdded = 0
	for _, s in ipairs(keepSpots) do
		local ok = false
		if s.shape then
			ok = addShape(s.shape, 1.0)
		elseif s.x and s.y then
			ok = addAnnulus(s.x, s.y, 0, math.max(s.r or 0, step * 0.5), 1.0)
		end
		if ok then
			liveAdded = liveAdded + 1
			if entry.stationary and not hasMovers and m and m.w and m.h and s.x and s.y then
				mergedPins[#mergedPins + 1] = { x = s.x / m.w * 1000, y = s.y / m.h * 1000 }
			end
		end
	end

	for _, a in ipairs(keepAreas) do
		local ok = false
		if a.shape then
			ok = addShape(a.shape, 1.0)
		elseif a.x and a.y then
			ok = addAnnulus(a.x, a.y, 0, math.max(a.r or step, step * 0.5), 1.0)
		end
		if ok then liveAdded = liveAdded + 1 end
	end

	if keepApart then
		if addShape(keepApart, 1.0) then liveAdded = liveAdded + 1 end
	end

	if hasMovers then
		local addedMover = false
		if freshPlaced.sure then
			if addShape(freshPlaced.sure, 1.0) then liveAdded, addedMover = liveAdded + 1, true end
		elseif freshPlaced.weak then
			if addShape(freshPlaced.weak, 1.0) then liveAdded, addedMover = liveAdded + 1, true end
		elseif movers and m and m.w and m.h then
			local mw, mh = m.w / 1000, m.h / 1000
			for _, l in ipairs(movers) do
				local bestB, bestSpan
				for _, b in ipairs(l.bounds or {}) do
					if b.x and b.y and b.hi and b.hi < 150 then
						local span = b.hi - (b.lo or 0)
						if not bestB or span < bestSpan or (span == bestSpan and b.hi < bestB.hi) then
							bestB, bestSpan = b, span
						end
					end
				end
				if bestB then
					if addAnnulus(bestB.x * mw, bestB.y * mh, bestB.lo or 0, bestB.hi, 1.0) then
						liveAdded, addedMover = liveAdded + 1, true
					end
				end
			end
		end
		if not addedMover and freshPlaced.apart and not keepApart then
			if addShape(freshPlaced.apart, 1.0) then liveAdded = liveAdded + 1 end
		end
	end

	if liveAdded == 0 then
		mergeCache[entry] = { placed = freshPlaced, last = freshPlaced.last, view = entry }
		return entry
	end

	local newPeak = 0
	for _, mj in pairs(mass) do
		for _, w in pairs(mj) do
			if w > newPeak then newPeak = w end
		end
	end
	if newPeak <= 0 then
		mergeCache[entry] = { placed = freshPlaced, last = freshPlaced.last, view = entry }
		return entry
	end

	local outRows, binRows, lo, hi, count = {}, {}, nil, nil, 0
	for j, mj in pairs(mass) do
		local cols = {}
		for i, w in pairs(mj) do
			if w > 0 then cols[#cols + 1] = i end
		end
		if #cols > 0 then
			table.sort(cols)
			local qr, br = {}, {}
			for _, i in ipairs(cols) do
				local q = math.floor(mj[i] / newPeak * maxQ + 0.5)
				if q < 1 then q = 1 elseif q > maxQ then q = maxQ end
				local qn = #qr
				if qn > 0 and qr[qn] == q and qr[qn - 1] == i - 1 then
					qr[qn - 1] = i
				else
					qr[qn + 1], qr[qn + 2], qr[qn + 3] = i, i, q
				end
				local bn = #br
				if bn > 0 and br[bn] == i - 1 then
					br[bn] = i
				else
					br[bn + 1], br[bn + 2] = i, i
				end
			end
			outRows[j] = qr
			binRows[j] = br
			count = count + #cols
			if not lo or j < lo then lo = j end
			if not hi or j > hi then hi = j end
		end
	end

	local merged = {
		rows = outRows,
		shape = { step = step, rows = binRows, j0 = lo, j1 = hi, n = count },
		step = step,
		peak = newPeak,
		stationary = entry.stationary and not hasMovers,
		pins = mergedPins,
		cutoff = entry.cutoff,
		source = "mine",
		meta = entry.meta,
		maxQ = maxQ,
		merged = true,
		liveAdded = liveAdded,
	}
	mergeCache[entry] = { placed = freshPlaced, last = freshPlaced.last, view = merged }
	return merged
end

return F
