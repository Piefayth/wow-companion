-- The journal's fold kept between sessions (the player, 2026-12-08: the journal "saved finished ... and
-- reloaded at login, so only chunks collected since are folded"), in HarvestChecklistDB.checkpoint: the
-- read that folded chunks the last one lacked writes it (Checklist.lua), a slice a frame, the parts
-- something waits on first and the rest as the lowest of the background's work, and the next read
-- restores it a slice a frame and folds only the chunks closed after its cut.
--
-- What it keeps is a tree: every table held in one place, no table a key (Places keeps lives by their
-- keys, Book a point once: 2026-12-09, after a graph's walk measured 3.6 s at a logout, and its tables of
-- every table met grew by doublings no slice divides, frames of up to 280 ms). So it is written without a
-- table of the tables walked: each table small enough (INLINE fields, all its own tables' counted) goes
-- whole into its holder's row, for the client to write as it is; a larger one is a node of its own, its
-- rows naming their holder's node and their key there. Rows go in pages of CBOR, deflated, as Base64
-- (Game.lua's R.Pack): a save of a few hundred strings, far below the constants a save file may hold
-- (WC.Saved's guard). A table held in two places would be read back as two: tools/test_checkpoint.py
-- compares a restored fold with the whole read's, table for table, every table held once.
--
-- It holds for the save's install, the game's build (the cells are on the game's map sizes) and FORMAT,
-- the shape of what the fold keeps: raise FORMAT with any change to what a record folds into (Places'
-- facts, Book's entries, the ground's cells) or to how it is written (3: 2's writer left out the rows
-- after a page's end that held only empty tables), and an older checkpoint is refused and the journal
-- folded whole once. A closed chunk never changes (Harvest's Journal.lua), so the chunks up to the cut are the
-- checkpoint's.
local C = HarvestChecklist
local R = C.Game
local K = {}
C.Checkpoint = K

K.FORMAT = 3
local PAGE = 1024 -- fields a page holds, about (one page is one call of the client's to encode or decode)
local INLINE = 256 -- fields of a table written whole in its holder's row, at most
local SPLIT = 512 -- fields a row holds, at most
local STEP = 256 -- fields walked between looks at the clock

-- A writer of the tree root, a slice at a time: job(expired) gives true, { pages = { page, ... }, nodes }
-- when done; job() alone how far it is: the root's parts written of all. The root's own row holds its
-- plain values; each of its tables (order: their keys, every one) is a part written whole in that order,
-- its last rows packed into a page as it ends and then released(key), which ends the slice: from then on
-- that part may change (what waits on one part waits on that part alone: Checklist.lua), and the caller
-- says when the next one's turn is. Nothing of a part may change before it is released.
function K.Writer(root, order, released)
	local spent, steps = nil, 0
	local written = 0 -- the parts released
	local function pause()
		steps = steps + 1
		if steps >= STEP then
			steps = 0
			if spent() then coroutine.yield() end
		end
	end
	local job = coroutine.create(function()
		-- the fields of t, its tables' counted, when at most budget; nil past it
		local function small(t, budget)
			local n = 0
			for _, v in pairs(t) do
				pause()
				n = n + 1
				if type(v) == "table" then
					local m = small(v, budget - n)
					if not m then return nil end
					n = n + m
				end
				if n > budget then return nil end
			end
			return n
		end
		local out = { pages = {} }
		local rows, rowsN = {}, 0
		local function pack()
			out.pages[#out.pages + 1] = R.Pack(rows)
			rows, rowsN = {}, 0
		end
		local function row(r, n)
			rows[#rows + 1] = r
			rowsN = rowsN + n
			if rowsN >= PAGE then pack() end
		end
		local plain, n = {}, 0
		for k, v in pairs(root) do
			if type(v) ~= "table" then plain[k], n = v, n + 1 end
		end
		row({ 1, 0, false, plain }, n)
		local nodes = 1
		for _, part in ipairs(order) do
			-- nodes waiting: { table, id, holder's id, key }, the last first
			nodes = nodes + 1
			local stack = { { root[part], nodes, 1, part } }
			while #stack > 0 do
				local t, id, holder, key = unpack(table.remove(stack))
				local fields, size, first = {}, 0, true
				for k, v in pairs(t) do
					pause()
					local m = 1
					if type(v) == "table" then
						m = small(v, INLINE)
						m = m and m + 1
					end
					if not m then
						nodes = nodes + 1
						stack[#stack + 1] = { v, nodes, id, k }
					else
						fields[k], size = v, size + m
						if size >= SPLIT then
							row(first and { id, holder, key, fields } or { id, 0, false, fields }, size)
							fields, size, first = {}, 0, false
						end
					end
				end
				if first or next(fields) ~= nil then row(first and { id, holder, key, fields } or { id, 0, false, fields }, size) end
			end
			if #rows > 0 then pack() end
			written = written + 1
			released(part)
			coroutine.yield() -- (the caller asks again whether the next part's turn has come)
		end
		out.nodes = nodes
		return out
	end)
	return function(expired)
		if not expired then return written, #order end
		spent = expired
		local ok, out = coroutine.resume(job)
		if not ok then error(out, 0) end
		if coroutine.status(job) == "dead" then return true, out end
	end
end

-- A reader of saved pages, a slice at a time: reader(expired) gives true, root when done (root nil when
-- the pages would not read: C.LoadLog.checkpointError says why); mark(phase) names the work in hand.
function K.Reader(saved, mark)
	local spent
	local job = coroutine.create(function()
		local nodes = {}
		mark("checkpoint read")
		for _, page in ipairs(saved.pages) do
			for _, r in ipairs(R.Unpack(page)) do
				local id, holder, key, fields = r[1], r[2], r[3], r[4]
				local t = nodes[id]
				if t then
					for k, v in pairs(fields) do t[k] = v end
				else
					nodes[id] = fields
					if holder > 0 then nodes[holder][key] = fields end
				end
			end
			if spent() then coroutine.yield() end
		end
		for n = 1, saved.nodes do assert(nodes[n], "a node missing") end
		return nodes[1]
	end)
	return function(expired)
		spent = expired
		local ok, root = coroutine.resume(job)
		if not ok then C.LoadLog.checkpointError = tostring(root); return true end
		if coroutine.status(job) == "dead" then return true, root end
	end
end

-- whether a saved checkpoint is this journal's, in this game, in this format, and its chunks all closed
-- before this session (cut at most before)
function K.Holds(saved, install, before)
	return type(saved) == "table" and saved.format == K.FORMAT and saved.install == install
		and type(saved.cut) == "number" and saved.cut <= before and saved.build == R.Build()
end
