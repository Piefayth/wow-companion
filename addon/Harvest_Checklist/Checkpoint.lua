-- The journal's fold kept between sessions (the player, 2026-12-08: "the player's own journal saved
-- finished at logout and reloaded at login, so only chunks collected since are folded"), in
-- HarvestChecklistDB.checkpoint: written as the session ends (Checklist.lua, Harvest.OnEnd), and the next
-- read restores it and folds only the chunks closed after its cut.
--
-- Measured on the player's journal (840 chunks, tools/load_all.py, 2026-12-08): writing it 3.6 s of Lua
-- at the logout, besides the client's encoding; restoring it 54 ms of Lua besides the client's decoding,
-- where folding the journal whole was 9.7 s. Written during play instead, a slice a frame, its walk's
-- tables of every table it meets (about 680,000) grew by doubling, and each doubling is one step of the
-- client's that no slice divides: frames of 54, 105 and 280 ms.
--
-- It holds for the save's install, the game's build (the cells are on the game's map sizes) and FORMAT,
-- the shape of what the fold keeps: raise FORMAT with any change to what a record folds into (Places'
-- facts, Book's entries, the ground's cells), and an older checkpoint is refused and the journal folded
-- whole once. A closed chunk never changes (Harvest's Journal.lua), so the chunks up to the cut are the
-- checkpoint's.
--
-- The fold is a graph: tables shared between owners and tables as keys (Places' events). It is written as
-- nodes, each table once by number with its plain fields, and links, each field whose key or value is a
-- table; a table with few plain fields and one owner is written inside its owner's node. Pages of them are
-- CBOR, compressed, as Base64 (Game.lua's R.Pack): a save of a few hundred strings, far below the constants
-- a save file may hold (WC.Saved's guard), each page read in a slice of its own.
local C = HarvestChecklist
local R = C.Game
local K = {}
C.Checkpoint = K

K.FORMAT = 1
local PAGE = 4096 -- plain fields a page holds, about
local INLINE = 256 -- fields of a table written inside its owner's node, at most
local SPLIT = 512 -- fields a node row holds, at most

-- The pages of root's graph, leaving out every field whose value is in omitted: { nodes = { page, ... },
-- links = { page, ... }, count }
function K.Encode(root, omitted)
	-- each table's: how many hold it, whether it is a node, its size inline, whether linked, its fields
	-- and its inline tables' (a page's share)
	local counts, external, sizes, linked, whole = {}, {}, {}, {}, {}
	local function count(t)
		if counts[t] then counts[t] = counts[t] + 1 return end
		counts[t] = 1
		for k, v in pairs(t) do
			if not omitted[v] then
				if type(k) == "table" then count(k); counts[k] = counts[k] + 1 end
				if type(v) == "table" then count(v) end
			end
		end
	end
	count(root)
	-- a table's size inline (1 once it is a node of its own); one met again while being sized (a cycle)
	-- has no size yet and is a node. A table with a field the client cannot write as it is (a table key, a
	-- node, a field left out) is linked, and a node.
	local visited = {}
	local function size(t)
		if visited[t] then return sizes[t] or 0 end
		visited[t] = true
		local n, link = 1, false
		for k, v in pairs(t) do
			if omitted[v] then link = true
			else
				n = n + 1
				if type(k) == "table" then size(k); link = true end
				if type(v) == "table" then
					n = n + size(v)
					if external[v] or not sizes[v] then link = true end
				end
			end
		end
		linked[t], whole[t] = link, n
		external[t] = link or counts[t] > 1 or n > INLINE
		sizes[t] = external[t] and 1 or n
		return sizes[t]
	end
	size(root)
	local out = { nodes = {}, links = {} }
	local rows, rowsN, links, linksN = {}, 0, { {}, {}, {} }, 0
	local function flushRows()
		if rowsN == 0 then return end
		out.nodes[#out.nodes + 1] = R.Pack(rows)
		rows, rowsN = {}, 0
	end
	local function flushLinks()
		if linksN == 0 then return end
		out.links[#out.links + 1] = R.Pack(links)
		links, linksN = { {}, {}, {} }, 0
	end
	local ids, nodes = { [root] = 1 }, { root }
	local function id(t)
		if not ids[t] then nodes[#nodes + 1] = t; ids[t] = #nodes end
		return ids[t]
	end
	local function row(i, fields, n)
		rows[#rows + 1] = { i, fields }
		rowsN = rowsN + n
		if rowsN >= PAGE then flushRows() end
	end
	local i = 1
	while nodes[i] do
		local t = nodes[i]
		if not linked[t] and whole[t] <= SPLIT then
			row(i, t, whole[t]) -- written by the client as it is
		else
			local fields, n, emitted = {}, 0, false
			for k, v in pairs(t) do
				if not omitted[v] then
					local kr, vr = type(k) == "table", type(v) == "table" and external[v]
					if kr or vr then
						local l = links[(kr and 1 or 0) + (vr and 2 or 0)]
						l[#l + 1], l[#l + 2], l[#l + 3] = i, kr and id(k) or k, vr and id(v) or v
						linksN = linksN + 1 + (not vr and type(v) == "table" and sizes[v] or 0)
						if linksN >= PAGE then flushLinks() end
					else
						fields[k] = v
						n = n + (type(v) == "table" and sizes[v] or 1)
						if n >= SPLIT then row(i, fields, n); fields, n, emitted = {}, 0, true end
					end
				end
			end
			if not emitted or next(fields) ~= nil then row(i, fields, n) end
		end
		i = i + 1
	end
	flushRows()
	flushLinks()
	out.count = i - 1
	return out
end

-- A reader of saved pages, a slice at a time: reader(expired) gives true, root when done (root nil when
-- the pages would not read: C.LoadLog.checkpointError says why); mark(phase) names the work in hand.
function K.Reader(saved, mark)
	local spent
	local function pause() if spent() then coroutine.yield() end end
	local job = coroutine.create(function()
		local nodes = {}
		mark("checkpoint nodes")
		for _, page in ipairs(saved.nodes) do
			for _, r in ipairs(R.Unpack(page)) do
				local t = nodes[r[1]]
				if not t then nodes[r[1]] = r[2] else for k, v in pairs(r[2]) do t[k] = v end end
			end
			pause()
		end
		mark("checkpoint links")
		for _, page in ipairs(saved.links) do
			for mode, fields in ipairs(R.Unpack(page)) do
				for j = 1, #fields, 3 do
					local owner, k, v = nodes[fields[j]], fields[j + 1], fields[j + 2]
					if mode ~= 2 then k = nodes[k] end
					if mode ~= 1 then v = nodes[v] end
					owner[k] = v
				end
				pause()
			end
		end
		for n = 1, saved.count do assert(nodes[n], "a node missing") end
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
