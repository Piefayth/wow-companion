-- The checklist's ground, with no game calls (property-tested: python -I tools/test_checklist.py).
-- Each map is cut into square cells, counted row * cols + col from 0 at its top left. A
-- point of the player's path sees each cell lying wholly within RADIUS of it; a cell
-- nothing has seen is a Walk task (docs/research/data-harvest/plan.md 6.1).
local G = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Grid = G

-- The yards round the player in which the server sends what stands there (plan.md m10).
-- Measured only as a lower bound: a lone creature's nameplate first showed 40 to 51 yd
-- from where its dialog later opened (npcs 2137, 4731, 4773, 10468, 10837, 10839, 11057,
-- 11184, 12740, 256222, 276793 among 40, 2026-11-30 to 12-02), never further, and this
-- player's nameplateMaxDistance is 45: a plate shows the creature was sent and cannot show
-- one sent from further. Unmeasured above 45; a bound below the radius makes cells smaller
-- than they need be, never one called seen that was not. The player's number to set once
-- measured (plates reaching further, or the cache files' new rows after a walk).
G.RADIUS = 45
-- a cell's side: from anywhere in a cell, all of it lies within RADIUS
G.CELL = G.RADIUS / math.sqrt(2)

-- a map of w by h yards: { w, h, cols, rows }, the last column and row cut at its edge
function G.Map(w, h)
	return { w = w, h = h, cols = math.ceil(w / G.CELL), rows = math.ceil(h / G.CELL) }
end

-- fn(cell) for each cell of map m the point x, y (thousandths of the map, as Harvest's
-- "at" records) sees. The point is the player's place rounded to a thousandth, so up to
-- half a thousandth each way off: the reach is RADIUS less that.
function G.Seen(m, x, y, fn)
	local s = G.CELL
	local w, h = m.w, m.h
	local reach = G.RADIUS - math.sqrt(w * w + h * h) / 2000
	local px, py = x * w / 1000, y * h / 1000
	for row = math.max(0, math.floor((py - reach) / s)), math.min(m.rows - 1, math.floor((py + reach) / s)) do
		local farY = math.max(math.abs(row * s - py), math.abs(math.min((row + 1) * s, h) - py))
		for col = math.max(0, math.floor((px - reach) / s)), math.min(m.cols - 1, math.floor((px + reach) / s)) do
			local farX = math.max(math.abs(col * s - px), math.abs(math.min((col + 1) * s, w) - px))
			if farX * farX + farY * farY <= reach * reach then fn(row * m.cols + col) end
		end
	end
end

-- fn(map, x, y, as) for each "at" line of a journal chunk (Harvest's Model.lua: FIELDS.at
-- is map, x, y, as; "-" for none)
function G.Steps(text, fn)
	for line in text:gmatch("[^\n]+") do
		local map, x, y, as = line:match("^%d+ at (%S+) (%S+) (%S+) (%S+)")
		if map then fn(tonumber(map), tonumber(x), tonumber(y), as ~= "-" and as or nil) end
	end
end

-- fn(first, last) for each run of unseen cells along row of map m, columns from 0, left
-- to right: the map's fog drawn as one piece a run
function G.Runs(m, seen, row, fn)
	local base, first = row * m.cols, nil
	for col = 0, m.cols do
		local open = col < m.cols and not seen[base + col]
		if open and not first then
			first = col
		elseif not open and first then
			fn(first, col - 1)
			first = nil
		end
	end
end

-- The n cells of map m nearest the point px, py (in yards), none in seen, nearest
-- first, ties by cell: { cell, col, row, d (yards to its centre), east, south (yards
-- from the point to its centre) }. Searched ring by ring outward from the point's
-- cell: ring k's cells lie at least (k - 1) cells away, so the search ends once that
-- is past the n-th found.
function G.Nearest(m, seen, px, py, n)
	local s = G.CELL
	local c0, r0 = math.floor(px / s), math.floor(py / s)
	local found = {}
	local function try(col, row)
		if col < 0 or row < 0 or col >= m.cols or row >= m.rows then return end
		local cell = row * m.cols + col
		if seen[cell] then return end
		local east, south = (col + 0.5) * s - px, (row + 0.5) * s - py
		found[#found + 1] = { cell = cell, col = col, row = row, d = math.sqrt(east * east + south * south), east = east, south = south }
	end
	local most = math.max(m.cols, m.rows) + math.abs(c0) + math.abs(r0)
	for k = 0, most do
		if #found >= n then
			table.sort(found, function(a, b)
				if a.d ~= b.d then return a.d < b.d end
				return a.cell < b.cell
			end)
			if (k - 1) * s > found[n].d then break end
		end
		if k == 0 then
			try(c0, r0)
		else
			for i = -k, k do
				try(c0 + i, r0 - k)
				try(c0 + i, r0 + k)
			end
			for i = -k + 1, k - 1 do
				try(c0 - k, r0 + i)
				try(c0 + k, r0 + i)
			end
		end
	end
	table.sort(found, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		return a.cell < b.cell
	end)
	for i = #found, n + 1, -1 do found[i] = nil end
	return found
end

return G
