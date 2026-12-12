-- Settled HPD spans are ready to paint. Merges read the complete numerical field and
-- use identified life distributions to update the contribution of a returning personal life.
local C = HarvestChecklist or {}
HarvestChecklist = C
local F = C.Fused or {}
C.Fused = F

F.SCHEMA = 3
F.STEP = 4
F.MAX_Q = 15
F.HPD_MASS = 0.85

local function finite(v)
	return type(v) == "number" and v == v and v < math.huge and v > -math.huge
end

local function validPack(p)
	return type(p) == "table" and p.schema == F.SCHEMA and p.step == F.STEP and type(p.entries) == "table" and p or nil
end

local function packs()
	local src = C.Sources and C.Sources.Places and C.Sources.Places()
	if type(src) ~= "table" then return nil, nil end
	local mine = validPack(src.mine)
	if mine and type(mine.journal) ~= "table" then mine = nil end
	return mine, validPack(src.shipped)
end

-- Both display spans and numerical distributions use j:a-b=level,c=level row runs.
local function runs(text, accept, pace)
	for row, spans in text:gmatch("(%-?%d+):([^;]+)") do
		local j = tonumber(row)
		for a, b, q in spans:gmatch("(%-?%d+)%-?(%-?%d*)=(%x+)") do
			a, b = tonumber(a), tonumber(b)
			accept(j, a, b or a, tonumber(q, 16))
		end
		if pace then pace() end
	end
end

function F.ParseGrid(str, step, pace, bins)
	if (step and step ~= F.STEP) or type(str) ~= "string" then return nil, nil end
	local rows, shape = {}, {step=F.STEP, rows={}, n=0}
	local valid = true
	runs(str, function(j,a,b,q)
		if q < 1 or q > F.MAX_Q or a > b or (bins and not bins[q]) then valid = false; return end
		local row, spans = rows[j], shape.rows[j]
		if not row then
			row, spans = {}, {}
			rows[j], shape.rows[j] = row, spans
			shape.j0 = math.min(shape.j0 or j, j)
			shape.j1 = math.max(shape.j1 or j, j)
		end
		row[#row+1], row[#row+2], row[#row+3] = a,b,q
		if spans[#spans] == a-1 then spans[#spans] = b else spans[#spans+1], spans[#spans+2] = a,b end
		shape.n = shape.n + b-a+1
	end, pace)
	if valid and shape.n > 0 then return rows, shape end
	return nil, nil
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
		if not (q and q >= 1 and finite(w) and w > 0) then return nil end
		bins[q] = w
		any = true
	end
	return any and bins or nil
end

local function hydrate(pack, key, source, pace)
	local raw = pack.entries[key]
	if type(raw) ~= "string" then return nil end
	local start, parts = 1, {}
	for k = 1, 5 do
		local stop = raw:find("\t", start, true)
		if not stop then return nil end
		parts[k], start = raw:sub(start, stop-1), stop+1
	end
	local metaStr, binsStr, pinsStr, field, model = unpack(parts)
	if field == "" or model == "" then return nil end
	local meta, stationary, peak, tailMass = parseMeta(metaStr)
	local bins = meta and parseBins(binsStr) or nil
	local rows, shape
	if bins then rows, shape = F.ParseGrid(raw:sub(start), pack.step, pace, bins) end
	if not (rows and shape) then
		return nil
	end
	local entry = {
		field = field, model = model, kernels = pack.kernels,
		rows = rows,
		shape = shape,
		step = F.STEP,
		peak = peak,
		bins = bins,
		tailMass = tailMass,
		stationary = stationary,
		pins = parsePins(pinsStr),
		journal = source == "mine" and meta.harvest > 0 and pack.journal or nil,
		source = source,
		meta = meta,
		maxQ = F.MAX_Q,
	}
	return entry
end

function F.HasAny()
	local mine, shipped = packs()
	if mine and next(mine.entries) ~= nil then return true end
	if shipped and next(shipped.entries) ~= nil then return true end
	return false
end

-- Prefer the personal pack. Lookup can run synchronously without decoding the entry.
function F.Lookup(npc, map)
	if not (npc and map) then return nil end
	local mine, shipped = packs()
	local key = npc .. ":" .. map
	if mine and mine.entries[key] ~= nil then
		return mine, key, "mine"
	end
	if shipped and shipped.entries[key] ~= nil then
		return shipped, key, "shipped"
	end
	return nil
end

function F.Get(npc, map, pace)
	local pack, key, source = F.Lookup(npc, map)
	if pack then return hydrate(pack, key, source, pace) end
end

-- A shipped field or a personal field built solely from logs covers no journal records.
function F.PackedThrough(entry, facts)
	return entry and entry.journal and facts and entry.journal[facts.install]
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

-- Full baked mass in binary32 byte planes. Span headers are (row, first column, count),
-- little-endian uint32s; the kernel factors are needed only for lives that were revisited.
function F.EachMass(entry, add, pace)
	local data = C.Game.InflatePlaces(entry.field)
	local function uint(at)
		local a,b,c,d = data:byte(at,at+3)
		return a + 256*(b + 256*(c + 256*d))
	end
	local at = 5 + uint(1)
	local n = (#data-at+1)/4
	for pos = 5, at-1, 12 do
		local j, first, size = uint(pos), uint(pos+4), uint(pos+8)
		for i = first, first+size-1 do
			local high = data:byte(at+2*n)
			local exponent = 2*data:byte(at+3*n) + math.floor(high/128)
			local fraction = (high%128)*65536 + 256*data:byte(at+n) + data:byte(at)
			local w = exponent == 0 and math.ldexp(fraction,-149) or math.ldexp(1+fraction/8388608,exponent-127)
			add(i,j,w)
			at = at+1
		end
		if pace then pace() end
	end
end

local function expand(entry, nx, ny, updated, add, pace)
	F.EachMass(entry, add, pace)
	if entry.source ~= "mine" or not updated.identified then return 0 end
	local kernelName, sources, folded = nil, {}, 0
	local function flush()
		if not next(sources) then return end
		local weights, cells = C.Game.InflatePlaces(entry.kernels[kernelName]):match("^([^\t]+)\t(.+)$")
		local bins, kernel = parseBins(weights), {}
		runs(cells, function(j,a,b,q)
			local row = kernel[j] or {}
			kernel[j] = row
			row[#row+1], row[#row+2], row[#row+3] = a,b,bins[q]
		end, pace)
		for y, row in pairs(sources) do
			for x, w in pairs(row) do
				for dy, spans in pairs(kernel) do
					local j = y + dy
					if j >= 0 and j < ny then
						for k = 1, #spans, 3 do
							local weight = w * spans[k+2]
							for i = math.max(0,x+spans[k]), math.min(nx-1,x+spans[k+1]) do add(i,j,weight) end
						end
					end
					if pace then pace() end
				end
			end
		end
		sources = {}
	end
	for line in C.Game.InflatePlaces(entry.model):gmatch("[^\n]+") do
		if line:sub(1,2) == "K\t" then
			flush()
			kernelName = line:sub(3)
		else
			local ids, count, scale, weights, cells = line:match("^([^\t]+)\t(%d+)\t([^\t]+)\t([^\t]+)\t(.+)$")
			for id in ids:gmatch("[^,]+") do
				local rec = updated[id]
				if rec then
					rec.prior = tonumber(count)
					local factor = -#rec.visits / ((rec.prior + #rec.visits) * tonumber(scale))
					local bins = parseBins(weights)
					runs(cells, function(j,a,b,q)
						local row = sources[j] or {}
						sources[j] = row
						local w = factor * bins[q]
						for i = a,b do row[i] = (row[i] or 0) + w end
					end, pace)
					folded = folded + 1
					break
				end
			end
			if pace then pace() end
		end
	end
	flush()
	return folded
end

-- Merge one life unit per identity, sharing a revisited unit across folded and fresh visits.
function F.MergeLive(entry, evidence, m, pace)
	if not (entry and entry.rows and entry.bins and finite(entry.peak) and entry.peak > 0 and entry.step == F.STEP) then
		return nil
	end
	local lives = evidence and evidence.lives
	if not (lives and #lives > 0) then return entry end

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
		return entry
	end

	local nx, ny = math.ceil(m.w / step), math.ceil(m.h / step)
	local maxQ = entry.maxQ or F.MAX_Q
	local mass = {}

	local function addCell(i, j, dw)
		local mj = mass[j]
		if not mj then
			mj = {}
			mass[j] = mj
		end
		mj[i] = (mj[i] or 0) + dw
	end

	local function clip(sh)
		local rows, n = {}, 0
		for j, row in pairs(sh.rows) do
			if j >= 0 and j < ny then
				local spans = {}
				for k = 1, #row, 2 do
					local a, b = math.max(0, row[k]), math.min(nx-1, row[k+1])
					if a <= b then
						spans[#spans+1], spans[#spans+2] = a, b
						n = n+b-a+1
					end
				end
				if #spans > 0 then rows[j] = spans end
			end
			if pace then pace() end
		end
		return n > 0 and {rows=rows, n=n} or nil
	end

	local function raster(cons)
		local x0, y0, x1, y1 = 0, 0, m.w, m.h
		for _, c in ipairs(cons) do
			x0, x1 = math.max(x0, c.x-c.hi), math.min(x1, c.x+c.hi)
			y0, y1 = math.max(y0, c.y-c.hi), math.min(y1, c.y+c.hi)
		end
		local rows, n = {}, 0
		-- Closed cell rectangles intersecting the outer circle's bounding square, clipped to the map.
		for j = math.max(0, math.ceil(y0/step)-1), math.min(ny-1, math.floor(y1/step)) do
			local row = {}
			for i = math.max(0, math.ceil(x0/step)-1), math.min(nx-1, math.floor(x1/step)) do
				local fits = true
				for _, c in ipairs(cons) do
					local a, b = i*step-c.x, math.min((i+1)*step,m.w)-c.x
					local d, e = j*step-c.y, math.min((j+1)*step,m.h)-c.y
					local dx, dy = math.max(0,a,-b), math.max(0,d,-e)
					if dx*dx+dy*dy > c.hi*c.hi or math.max(a*a,b*b)+math.max(d*d,e*e) < (c.lo or 0)^2 then
						fits = false
						break
					end
				end
				if fits then
					if row[#row] == i-1 then row[#row] = i else row[#row+1], row[#row+2] = i,i end
					n = n + 1
				end
			end
			if #row > 0 then rows[j] = row end
			if pace then pace() end
		end
		return n > 0 and { rows = rows, n = n } or nil
	end

	local mergedPins = {}
	if entry.stationary and not anyMoved and entry.pins then
		for i, p in ipairs(entry.pins) do mergedPins[i] = p end
	end

	local liveAdded, updated = 0, {}
	for _, lf in ipairs(keptLives) do
		local visits = {}
		for _, v in ipairs(lf.visits) do
			local shapes = {}
			if v.shape then
				shapes[1] = clip(v.shape)
			elseif lf.moving and v.cons and #v.cons > 1 then
				-- A mover occupied its observed regions at different times within this plate visit.
				for _, c in ipairs(v.cons) do
					if c.hi < math.huge then shapes[#shapes+1] = raster({c}) end
				end
			else
				local p = v.p or v
				shapes[1] = raster(v.cons or {{x=p.x, y=p.y, hi=p.r or 0}})
			end
			if #shapes > 0 then visits[#visits+1] = shapes end
		end
		if #visits > 0 then
			local rec = { visits = visits, prior = 0 }
			updated[#updated+1] = rec
			if lf.id then updated[lf.id], updated.identified = rec, true end
			liveAdded = liveAdded + 1
			if entry.stationary and not anyMoved and #lf.visits == 1 then
				local v = lf.visits[1]
				local p = v.p or v
				if v.spot then mergedPins[#mergedPins+1] = {x=p.x/m.w*1000, y=p.y/m.h*1000} end
			end
		end
	end
	if #updated == 0 and not anyMoved then return entry end
	local folded = expand(entry, nx, ny, updated, addCell, pace)
	liveAdded = liveAdded - folded
	for _, rec in ipairs(updated) do
		for _, shapes in ipairs(rec.visits) do
			local weight = 1 / ((#rec.visits + rec.prior) * #shapes)
			for _, shape in ipairs(shapes) do
				local dw = weight / shape.n
				for j, row in pairs(shape.rows) do
					for k = 1, #row, 2 do
						for i = row[k], row[k+1] do addCell(i, j, dw) end
					end
					if pace then pace() end
				end
			end
		end
	end

	-- Select the 85% HPD prefix of the complete field in descending mass, then row and column.
	local ci, cj, cw = {}, {}, {}
	local nCells, totalMass = 0, 0
	for j, mj in pairs(mass) do
		for i, w in pairs(mj) do
			if w > 0 then
				nCells = nCells + 1
				ci[nCells], cj[nCells], cw[nCells] = i, j, w
				totalMass = totalMass + w
			end
		end
		if pace then pace() end
	end
	if nCells == 0 then
		return entry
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

	local target = F.HPD_MASS * totalMass
	local loIdx, hiIdx = 1, nCells
	local acc = 0
	while loIdx < hiIdx do
		local midIdx = math.floor((loIdx + hiIdx) / 2)
		-- Median of first, middle and last in the same order as the partition.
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
			if pace then pace() end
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
	local keepCount = loIdx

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
		if pace then pace() end
	end

	local outRows, binRows, lo, hi, count = {}, {}, nil, nil, 0
	local binSum, binCnt = {}, {}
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
		if pace then pace() end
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
		journal = entry.journal,
		source = "mine",
		meta = { lives = entry.meta.lives + liveAdded, harvest = entry.meta.harvest, log = entry.meta.log, kind = entry.meta.kind },
		maxQ = maxQ,
		merged = true,
		liveAdded = liveAdded,
	}
	return merged
end

return F
