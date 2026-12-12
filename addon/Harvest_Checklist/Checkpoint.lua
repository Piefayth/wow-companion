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
-- after a page's end that held only empty tables; 4: the path's squares hold their points by the
-- holidays they were walked under). Only the journal fold is checkpointed.
local C = HarvestChecklist
local R = C.Game
local K = {}
C.Checkpoint = K

K.FORMAT = 7 -- immutable journal fold, with a checksum of its closed prefix
local PAGE = 1024 -- fields a page holds, about (one page is one call of the client's to encode or decode)
local INLINE = 256 -- fields of a table written whole in its holder's row, at most
local SPLIT = 512 -- fields a row holds, at most
local STEP = 256 -- fields walked between looks at the clock

-- A writer of a tree, a slice at a time: job(expired) gives true, { pages = { page, ... }, nodes } when
-- done, or true, nil, why when it could not be written (a page that would not pack). The root's own row
-- is plain (its values that are no table); its tables are parts ({ key, get }, in the order written):
-- each taken (get()) as its turn comes, written whole, its last rows packed into a page as it ends and
-- then released(key), which ends the slice (the rest of the frame to what waited on it). Each owner holds its part immutable until release.
function K.Writer(plain, parts, released)
	local spent, steps = nil, 0
	local function pause()
		steps = steps + 1
		if steps >= STEP then
			steps = 0
			if spent() then coroutine.yield() end
		end
	end
	-- the fields of t, its tables' counted, when at most budget; nil past it (a few hundred fields at most:
	-- never a pause)
	local function small(t, budget)
		local n = 0
		for _, v in pairs(t) do
			n = n + 1
			if n > budget then return nil end
			if type(v) == "table" then
				local m = small(v, budget - n)
				if not m then return nil end
				n = n + m
			end
		end
		return n
	end
	local job = coroutine.create(function()
		local out = { pages = {} }
		local rows, rowsN = {}, 0
		local function pack()
			if spent() then coroutine.yield() end
			out.pages[#out.pages + 1] = R.Pack(rows) or error("a page of the checkpoint would not pack", 0)
			rows, rowsN = {}, 0
			if spent() then coroutine.yield() end
		end
		local function row(r, n)
			rows[#rows + 1] = r
			rowsN = rowsN + n
			if rowsN >= PAGE then pack() end
		end
		local n = 0
		for _ in pairs(plain) do n = n + 1 end
		row({ 1, 0, false, plain }, n)
		local nodes = 1
		for _, part in ipairs(parts) do
			-- Depth first. Only the current path and one page are held.
			local function visit(t, id, holder, key)
				local fields, size = {}, 0
				local function flush()
					if holder > 0 or size > 0 then
						row({ id, holder, key, fields }, size)
						holder, key, fields, size = 0, false, {}, 0
					end
				end
				for k, v in pairs(t) do
					pause()
					local n = 0
					if type(v) == "table" then n = small(v, INLINE) end
					if n then
						fields[k], size = v, size + n + 1
						steps = steps + n
						if size >= SPLIT then flush() end
					else
						flush()
						nodes = nodes + 1
						visit(v, nodes, id, k)
					end
				end
				flush()
			end
			nodes = nodes + 1
			visit(part[2](), nodes, 1, part[1])
			if #rows > 0 then pack() end
			released(part[1])
			coroutine.yield()
		end
		out.nodes = nodes
		return out
	end)
	return function(expired)
		spent = expired
		local ok, out = coroutine.resume(job)
		if not ok then return true, nil, tostring(out) end
		if coroutine.status(job) == "dead" then return true, out end
	end
end

-- A reader of saved pages, a slice at a time: reader(expired) gives true, root when done (root nil when
-- the pages would not read: C.LoadLog.checkpointError says why); mark(phase) names the work in hand.
function K.Reader(saved, mark)
	local spent
	local job = coroutine.create(function()
		local nodes, count = {}, 0
		local function pause()
			if spent() then coroutine.yield() end
		end
		mark("checkpoint read")
		for _, page in ipairs(saved.pages) do
			local rows = R.Unpack(page)
			pause()
			for _, r in ipairs(rows) do
				local id, holder, key, fields = r[1], r[2], r[3], r[4]
				local t = nodes[id]
				assert(type(fields) == "table" and id >= 1 and id <= saved.nodes, "invalid checkpoint row")
				if t then
					assert(holder == 0, "duplicate checkpoint node")
					for k, v in pairs(fields) do t[k] = v end
				else
					assert(id == 1 or nodes[holder], "missing parent")
					count = count + 1
					nodes[id] = fields
					if holder > 0 then nodes[holder][key] = fields end
				end
				pause()
			end
			if spent() then coroutine.yield() end
		end
		assert(nodes[1] and count == saved.nodes, "a node missing")
		return nodes[1]
	end)
	return function(expired)
		spent = expired
		local ok, root = coroutine.resume(job)
		if not ok then C.LoadLog.checkpointError = tostring(root); return true end
		if coroutine.status(job) == "dead" then return true, root end
	end
end

-- Adler-32 over each numbered, length-delimited chunk. Check the actual bytes before
-- skipping a prefix, including after a rollback under the same installation ID.
function K.Prefix(queue, chunks, saved)
	return coroutine.wrap(function(stop)
		local a, b, matches = 1, 0, false
		local function feed(s)
			local byte = string.byte
			-- zlib's NMAX bounds the two sums to 32 bits between reductions.
			local NMAX, BASE = 5552, 65521
			for start = 1, #s, NMAX do
				for i = start, math.min(#s, start + NMAX - 1) do
					a = a + byte(s, i)
					b = b + a
				end
				a, b = a % BASE, b % BASE
				if debugprofilestop() >= stop then stop = coroutine.yield() end
			end
		end
		for i = #queue, 1, -1 do
			local n = queue[i]
			feed(n .. ":" .. #chunks[n] .. ":")
			feed(chunks[n])
			if saved and n == saved.cut then matches = saved.checksum == b * 65536 + a end
		end
		return b * 65536 + a, matches
	end)
end

-- whether a saved checkpoint is this journal's, in this game, in this format, and its chunks all closed
-- before this session (cut at most before)
function K.Holds(saved, install, before)
	return type(saved) == "table" and saved.format == K.FORMAT and saved.install == install
		and type(saved.cut) == "number" and saved.cut >= 0 and saved.cut <= before and saved.build == R.Build()
end
