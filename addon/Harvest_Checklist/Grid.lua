-- The checklist's ground, with no game calls (tested with tools/harvest.py's own rule:
-- python tools/test_checklist.py). Each map is cut into square cells (HarvestTasks, written
-- by `harvest.py checklist`: a map's w and h in yards, its cols and rows, and the cells its
-- path had seen as runs, { first, count, ... }, row * cols + col counted from 0). A path
-- point sees each cell lying wholly within the radius of it; a cell nothing has seen is a
-- Walk task.
local G = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Grid = G

-- a cell's side, from the radius the file was made with
function G.Cell(tasks) return tasks.radius / math.sqrt(2) end

-- fn(cell) for each cell of map m (a HarvestTasks.maps entry) the point x, y
-- (thousandths of the map, as Harvest's "at" records) sees: harvest.py's seen_from
function G.Seen(tasks, m, x, y, fn)
	local s = G.Cell(tasks)
	local w, h = m.w, m.h
	local reach = tasks.radius - math.sqrt(w * w + h * h) / 2000
	local px, py = x * w / 1000, y * h / 1000
	for row = math.max(0, math.floor((py - reach) / s)), math.min(m.rows - 1, math.floor((py + reach) / s)) do
		local farY = math.max(math.abs(row * s - py), math.abs(math.min((row + 1) * s, h) - py))
		for col = math.max(0, math.floor((px - reach) / s)), math.min(m.cols - 1, math.floor((px + reach) / s)) do
			local farX = math.max(math.abs(col * s - px), math.abs(math.min((col + 1) * s, w) - px))
			if farX * farX + farY * farY <= reach * reach then fn(row * m.cols + col) end
		end
	end
end

-- the runs as a set: { [cell] = true }
function G.Runs(runs)
	local set = {}
	for i = 1, #runs - 1, 2 do
		for c = runs[i], runs[i] + runs[i + 1] - 1 do set[c] = true end
	end
	return set
end

-- fn(map, x, y, as) for each "at" line of a journal chunk (Harvest's Model.lua: FIELDS.at
-- is map, x, y, as; "-" for none)
function G.Steps(text, fn)
	for line in text:gmatch("[^\n]+") do
		local map, x, y, as = line:match("^%d+ at (%S+) (%S+) (%S+) (%S+)")
		if map then fn(tonumber(map), tonumber(x), tonumber(y), as ~= "-" and as or nil) end
	end
end

-- The n cells of map m nearest the point px, py (in yards), none in seen, nearest
-- first, ties by cell: { cell, col, row, d (yards to its centre), east, south (yards
-- from the point to its centre) }. Searched ring by ring outward from the point's
-- cell: ring k's cells lie at least (k - 1) cells away, so the search ends once that
-- is past the n-th found.
function G.Nearest(tasks, m, seen, px, py, n)
	local s = G.Cell(tasks)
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
