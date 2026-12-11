-- Settled fused creature density maps from Compendium_Places (shipped) and Compendium_PlacesLocal (mine).
-- Pure data/merge module (no game frames, WC.Kept-safe, property-testable in luagame.py).
-- Reads CompendiumPlaces exclusively through HarvestChecklist.Sources.Places() so addon separation holds.
-- Personal settled pack (source = "mine") takes precedence over shipped (source = "shipped").
-- Schema 2 (fixed 4-yard grid step) stores compact quantized RLE density grids (levels 1..15 in hex 1..f)
-- plus exact mean cell life-mass per occupied bin, omitted 85% HPD tail mass, and stationary home pins,
-- hydrated lazily into quantized render runs and a native Grid.lua shape table ({ step, rows, j0, j1, n }).
-- Post-cutoff live Harvest lives merge mathematically on the same 4-yard grid via F.MergeLive, preserving
-- the 85% HPD habitat rule and per-life unit weighting before display re-quantization.
local C = HarvestChecklist or {}
HarvestChecklist = C
local F = C.Fused or {}
C.Fused = F

F.SCHEMA = 2
F.STEP = 4
F.MAX_Q = 15
F.HPD_MASS = 0.85

-- Hydration and live-merge caches (weak keys so replaced packs/entries are collected automatically).
-- SAME sentinel avoids storing a weak key as its own value (which prevents collection in Lua 5.1).
local cache = setmetatable({}, { __mode = "k" })
local mergeCache = setmetatable({}, { __mode = "k" })
local SAME = {}

local function finite(v)
	return type(v) == "number" and v == v and v < math.huge and v > -math.huge
end

local function validPack(p)
	return type(p) == "table" and p.schema == F.SCHEMA and p.step == F.STEP and type(p.entries) == "table" and p or nil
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
	if step ~= nil and step ~= F.STEP then return nil, nil end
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
	return qRows, { step = F.STEP, rows = binRows, j0 = lo, j1 = hi, n = count }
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
	if type(str) ~= "string" or str == "" then return nil end
	local lives, logN, harvN, kind, stat, peakStr, tailStr =
		str:match("^(%d+),(%d+),(%d+),([%a]+),([01]),([^,]+),([^,]+)$")
	if not lives then return nil end
	local peak = tonumber(peakStr)
	local tailMass = tonumber(tailStr)
	if not (finite(peak) and peak > 0 and finite(tailMass) and tailMass >= 0) then return nil end
	return {
		lives = tonumber(lives),
		log = tonumber(logN),
		harvest = tonumber(harvN),
		kind = kind,
	}, stat == "1", peak, tailMass
end

local function parseBins(str)
	if type(str) ~= "string" or str == "" then return nil end
	local bins, any = {}, false
	for seg in str:gmatch("[^,]+") do
		local qStr, wStr = seg:match("^([0-9a-fA-F]+)=([^,]+)$")
		local q = qStr and tonumber(qStr, 16)
		local w = wStr and tonumber(wStr)
		if not (q and q >= 1 and q <= F.MAX_Q and finite(w) and w > 0) then return nil end
		bins[q] = w
		any = true
	end
	return any and bins or nil
end

local function splitTabs4(raw)
	local a = raw:find("\t", 1, true)
	if not a then return nil end
	local b = raw:find("\t", a + 1, true)
	if not b then return nil end
	local c = raw:find("\t", b + 1, true)
	if not c then return nil end
	return raw:sub(1, a - 1), raw:sub(a + 1, b - 1), raw:sub(b + 1, c - 1), raw:sub(c + 1)
end

local function allBinsPresent(rows, bins)
	if type(bins) ~= "table" then return false end
	for _, row in pairs(rows) do
		for k = 3, #row, 3 do
			local w = bins[row[k]]
			if not (finite(w) and w > 0) then return false end
		end
	end
	return true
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
	local metaStr, binsStr, pinsStr, cellsStr = splitTabs4(raw)
	if not metaStr then
		per[key] = false
		return nil
	end
	local meta, stationary, peak, tailMass = parseMeta(metaStr)
	local bins = meta and parseBins(binsStr) or nil
	local rows, shape
	if bins then rows, shape = F.ParseGrid(cellsStr, pack.step) end
	if not (rows and shape and allBinsPresent(rows, bins)) then
		per[key] = false
		return nil
	end
	local entry = {
		rows = rows,
		shape = shape,
		step = F.STEP,
		peak = peak,
		bins = bins,
		tailMass = tailMass,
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

-- True when either the personal settled pack or the shipped pack holds at least one valid schema-2 entry.
function F.HasAny()
	local mine, shipped = packs()
	if mine and next(mine.entries) ~= nil then return true end
	if shipped and next(shipped.entries) ~= nil then return true end
	return false
end

-- Settled fused entry for (npc, map): personal pack ("mine") wins over shipped ("shipped").
-- Returns { rows, shape, step, peak, bins, tailMass, stationary, pins, cutoff, source, meta, maxQ } or nil.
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

-- Effective personal-facts cutoff for an entry: personal packs fold personal history through cutoff;
-- shipped packs hold other players' data, so personal observations are never filtered by shipped cutoff.
function F.EffectiveCutoff(entry)
	if entry and entry.source == "mine" then return entry.cutoff or 0 end
	return 0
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

-- True when Harvest facts hold personal observations newer than the entry's effective cutoff.
function F.HasNewerLive(facts, map, npc, entry)
	local T = C.Places
	if not (facts and map and npc and entry and T and T.HasLiveEvidence) then return false end
	return T.HasLiveEvidence(facts, map, npc, F.EffectiveCutoff(entry))
end

-- Exact feasible-region consistency test for stationary-pin guarding:
-- prefers exact observed distance constraints `cons` (which already carry Places.lua's documented
-- coordinate precision `rounded`), else exact Grid shape, else circle radius, plus 0.05-thousandth
-- pin-storage rounding (`pinEps`). Never pads with an arbitrary yard floor.
local function visitCoversPin(v, px, py, pinEps, G)
	if v.cons and #v.cons > 0 then
		for _, c in ipairs(v.cons) do
			local d = math.sqrt((px - c.x) ^ 2 + (py - c.y) ^ 2)
			if d < (c.lo or 0) - pinEps or d > c.hi + pinEps then return false end
		end
		return true
	end
	if v.shape and G then
		return G.InShape(v.shape, px, py)
	end
	local p = v.p or v
	if p.x and p.y then
		local lim = (p.r or 0) + pinEps
		local dx, dy = p.x - px, p.y - py
		return dx * dx + dy * dy <= lim * lim
	end
	return false
end

local function visitCoversAnyPin(v, pinYds, pinEps, G)
	for _, pin in ipairs(pinYds) do
		if visitCoversPin(v, pin.x, pin.y, pinEps, G) then return true end
	end
	return false
end

local function lifeGuarded(lf, pinYds, pinEps, G)
	if lf.moving then return false end
	local visits = lf.visits
	if not (visits and #visits > 0) then return true end
	for _, v in ipairs(visits) do
		if not visitCoversAnyPin(v, pinYds, pinEps, G) then return false end
	end
	return true
end

local function totalBakedMass(entry)
	if not (entry and entry.rows and entry.bins) then return 0 end
	local total = entry.tailMass or 0
	for _, row in pairs(entry.rows) do
		for k = 1, #row, 3 do
			local w = entry.bins[row[k + 2]]
			if w then total = total + (row[k + 1] - row[k] + 1) * w end
		end
	end
	return total
end
F.TotalMass = totalBakedMass

-- Merge per-life post-cutoff Harvest evidence (`T.LiveEvidence`) into a baked schema-2 density entry
-- on the same 4-yard grid.
-- - Reconstructs baked cell mass from exact per-bin mean weights `entry.bins[q]` (never `(q/15)*peak`).
-- - Applies the stationary-pin guard per-life against each visit's actual feasible region.
-- - Gives each kept life 1.0 unit divided across its visits (matching tools/places_fusion.py).
-- - Computes the exact 85% HPD habitat mask (including baked `tailMass`) before display re-quantization.
-- - Caches by monotonic evidence revision without strong self-references back to weak key `entry`.
function F.MergeLive(entry, evidence, m, pace)
	if not (entry and entry.rows and entry.bins and finite(entry.peak) and entry.peak > 0 and entry.step == F.STEP) then
		return nil
	end
	local lives = evidence and evidence.lives
	if not (lives and #lives > 0) then return entry end

	local rev = evidence.rev
	local mw = m and m.w or 0
	local mh = m and m.h or 0
	if rev ~= nil then
		local hit = mergeCache[entry]
		if hit and hit.rev == rev and hit.mw == mw and hit.mh == mh then
			return hit.view == SAME and entry or hit.view
		end
	end

	local function cacheAndReturn(view)
		if rev ~= nil then
			mergeCache[entry] = { rev = rev, mw = mw, mh = mh, view = view == entry and SAME or view }
		end
		return view
	end

	local G = C.Grid
	local step = F.STEP
	local pinYds = (entry.stationary and entry.pins and #entry.pins > 0 and m) and F.PinsInYards(entry, m) or nil
	local pinEps = (m and m.w and m.h) and (math.sqrt(m.w * m.w + m.h * m.h) / 20000) or 0

	local keptLives, anyMoved = {}, false
	for _, lf in ipairs(lives) do
		if lf.moving then
			anyMoved = true
			keptLives[#keptLives + 1] = lf
		elseif not (pinYds and #pinYds > 0 and lifeGuarded(lf, pinYds, pinEps, G)) then
			keptLives[#keptLives + 1] = lf
		end
	end

	if #keptLives == 0 then
		return cacheAndReturn(entry)
	end

	local nx = m and m.w and math.max(1, math.ceil(m.w / step)) or nil
	local ny = m and m.h and math.max(1, math.ceil(m.h / step)) or nil
	local maxQ = entry.maxQ or F.MAX_Q
	local bins = entry.bins

	-- Reconstruct exact baked cell mass per occupied quantization bin
	local mass = {}
	local nRows = 0
	for j, row in pairs(entry.rows) do
		local mj = {}
		mass[j] = mj
		for k = 1, #row, 3 do
			local w = bins[row[k + 2]]
			if not (finite(w) and w > 0) then return nil end
			for i = row[k], row[k + 1] do
				mj[i] = w
			end
		end
		nRows = nRows + 1
		if pace and nRows % 64 == 0 then pace() end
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
		local rCount = 0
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
				rCount = rCount + 1
				if pace and rCount % 64 == 0 then pace() end
			end
		end
		return true
	end

	local halfDiag = step / math.sqrt(2)
	local function addAnnulus(cx, cy, lo, hi, weight)
		if not (finite(cx) and finite(cy) and finite(hi) and hi >= 0) then return false end
		lo = math.max(0, lo or 0)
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
			if pace and (j - j0) % 32 == 31 then pace() end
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

	local function addVisit(v, weight)
		if v.shape then
			return addShape(v.shape, weight)
		end
		if v.cons and #v.cons >= 2 and G and v.p then
			local sh = G.Shape(v.cons, v.p.x, v.p.y, (v.p.r or 0) + step, pace)
			if sh then return addShape(sh, weight) end
		end
		if v.cons and #v.cons == 1 then
			local c = v.cons[1]
			return addAnnulus(c.x, c.y, c.lo or 0, c.hi, weight)
		end
		local p = v.p or v
		if p.x and p.y then
			return addAnnulus(p.x, p.y, 0, p.r or 0, weight)
		end
		return false
	end

	local mergedPins = {}
	if entry.stationary and not anyMoved and entry.pins then
		for i, p in ipairs(entry.pins) do mergedPins[i] = p end
	end

	local liveAdded = 0
	for _, lf in ipairs(keptLives) do
		local visits = lf.visits
		if visits and #visits > 0 then
			local visitW = 1.0 / #visits
			local okAny = false
			for _, v in ipairs(visits) do
				if addVisit(v, visitW) then okAny = true end
				if pace then pace() end
			end
			if okAny then
				liveAdded = liveAdded + 1
				if entry.stationary and not anyMoved and not lf.moving and #visits == 1 then
					local v = visits[1]
					local p = v.p or v
					if v.spot and p.x and p.y and m and m.w and m.h then
						mergedPins[#mergedPins + 1] = { x = p.x / m.w * 1000, y = p.y / m.h * 1000 }
					end
				end
			end
		end
	end

	if liveAdded == 0 then
		return cacheAndReturn(entry)
	end

	-- Compute the exact 85% HPD habitat mask from numerical weights (accounting for omitted baked tail mass)
	-- BEFORE display quantization to 1..maxQ. Uses O(N) paced weighted quickselect on flat parallel arrays
	-- (zero per-cell table allocations, strict total order (-w, j, i) matching places_pack.py:hpd_cells).
	local ci, cj, cw = {}, {}, {}
	local nCells, visibleMass, rowSeen = 0, 0, 0
	for j, mj in pairs(mass) do
		for i, w in pairs(mj) do
			if w > 0 then
				nCells = nCells + 1
				ci[nCells], cj[nCells], cw[nCells] = i, j, w
				visibleMass = visibleMass + w
			end
		end
		rowSeen = rowSeen + 1
		if pace and rowSeen % 32 == 0 then pace() end
	end
	if nCells == 0 or visibleMass <= 0 then
		return cacheAndReturn(entry)
	end

	local function swap(a, b)
		if a == b then return end
		ci[a], ci[b] = ci[b], ci[a]
		cj[a], cj[b] = cj[b], cj[a]
		cw[a], cw[b] = cw[b], cw[a]
	end
	local function better(a, b)
		local wa, wb = cw[a], cw[b]
		if wa ~= wb then return wa > wb end
		local ja, jb = cj[a], cj[b]
		if ja ~= jb then return ja < jb end
		return ci[a] < ci[b]
	end

	local totalMass = visibleMass + (entry.tailMass or 0)
	local target = F.HPD_MASS * totalMass
	local keepCount, acc
	if visibleMass <= target then
		keepCount, acc = nCells, visibleMass
	else
		local loIdx, hiIdx = 1, nCells
		acc = 0
		while loIdx < hiIdx do
			local midIdx = math.floor((loIdx + hiIdx) / 2)
			-- Median-of-3 pivot selection to prevent quadratic worst cases
			if better(midIdx, loIdx) then swap(loIdx, midIdx) end
			if better(hiIdx, loIdx) then swap(loIdx, hiIdx) end
			if better(midIdx, hiIdx) then swap(midIdx, hiIdx) end
			local pw, pj, pi = cw[hiIdx], cj[hiIdx], ci[hiIdx]
			local store, leftMass = loIdx, 0
			for k = loIdx, hiIdx - 1 do
				local wk = cw[k]
				if wk > pw or (wk == pw and (cj[k] < pj or (cj[k] == pj and ci[k] < pi))) then
					swap(k, store)
					leftMass = leftMass + wk
					store = store + 1
				end
				if pace and (k - loIdx) % 512 == 511 then pace() end
			end
			swap(store, hiIdx)
			if acc + leftMass >= target then
				hiIdx = store - 1
			elseif acc + leftMass + pw >= target then
				acc = acc + leftMass + pw
				loIdx, hiIdx = store, store
				break
			else
				acc = acc + leftMass + pw
				loIdx = store + 1
			end
			if pace then pace() end
		end
		if loIdx == hiIdx and acc < target then
			acc = acc + cw[loIdx]
		end
		keepCount = loIdx
	end

	local keptByRow, newPeak = {}, 0
	for idx = 1, keepCount do
		local i, j, w = ci[idx], cj[idx], cw[idx]
		if w > newPeak then newPeak = w end
		local r = keptByRow[j]
		if not r then
			r = {}
			keptByRow[j] = r
		end
		r[#r + 1] = i
		if pace and idx % 512 == 0 then pace() end
	end

	local outRows, binRows, lo, hi, count = {}, {}, nil, nil, 0
	local binSum, binCnt = {}, {}
	local outRowSeen = 0
	for j, cols in pairs(keptByRow) do
		table.sort(cols)
		local mj = mass[j]
		local qr, br = {}, {}
		for _, i in ipairs(cols) do
			local w = mj[i]
			local q = math.floor(w / newPeak * maxQ + 0.5)
			if q < 1 then q = 1 elseif q > maxQ then q = maxQ end
			binSum[q] = (binSum[q] or 0) + w
			binCnt[q] = (binCnt[q] or 0) + 1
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
		outRowSeen = outRowSeen + 1
		if pace and outRowSeen % 32 == 0 then pace() end
	end

	local newBins = {}
	for q, s in pairs(binSum) do
		newBins[q] = s / binCnt[q]
	end
	local newTailMass = math.max(0, totalMass - acc)

	local merged = {
		rows = outRows,
		shape = { step = step, rows = binRows, j0 = lo, j1 = hi, n = count },
		step = step,
		peak = newPeak,
		bins = newBins,
		tailMass = newTailMass,
		stationary = entry.stationary and not anyMoved,
		pins = mergedPins,
		cutoff = entry.cutoff,
		source = "mine",
		meta = entry.meta,
		maxQ = maxQ,
		merged = true,
		liveAdded = liveAdded,
	}
	return cacheAndReturn(merged)
end

return F
