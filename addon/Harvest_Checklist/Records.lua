-- Harvest's journal read back into records (no game calls; property-tested: python -I tools/guard.py
-- tools/test_checklist.py): each line of a chunk as the record Harvest wrote it, in the shape
-- Harvest.On hands a live one over, so the checklist takes both the same way. A line is
-- "<dt> <kind> <fields>" by Harvest's Model.lua (FIELDS, ROWS; an older schema's by BEFORE).
local R = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Records = R

local schema = HarvestChecklist.Sources.RecordSchema()
-- lists Harvest writes as text ("id,id", "1+2"), one ID alone included
local TEXT = { add = true, drop = true, objectives = true, creatures = true, area = true, bonus = true, shiftedBonus = true,
	nameplateShowFriendlyNpcs = true, nameplateShowEnemies = true, nameplateShowEnemyMinus = true, nameplateShowAll = true,
	nameplateShowOffscreen = true, nameplateMaxDistance = true }

-- ID counts and spell ranges written as "id:n,id:n" or a row's "id*n+id*n" ("." none): read back as Harvest held them, { [id] = n }
local TABLES = { events = true, range = true }
local function tableOf(word)
	if word == nil or word == "-" then return nil end
	local out = {}
	for id, n in word:gmatch("(%-?%d+)[:*](%-?%d+)") do out[tonumber(id)] = tonumber(n) end
	return out
end

-- a field's word as its value: "-" unknown (nil), "." a table or list known to hold nothing (schema
-- 12), a flag a boolean, a text itself, else a number when it reads as one. Each name's reading is
-- chosen once (asked of four tables at every word, it was a sixth of the journal's read, 2026-12-05)
local function flag(word)
	if word == "-" then return nil end
	if word == "." then return "" end
	return word == "1"
end
local function asText(word)
	if word == "-" then return nil end
	if word == "." then return "" end
	return word
end
local function number(word)
	if word == "-" then return nil end
	if word == "." then return "" end
	return tonumber(word) or word
end
local reading = {} -- name -> its reading, chosen at its first word
local function readingOf(name)
	local fn = TABLES[name] and tableOf or schema.FLAGS[name] and flag or TEXT[name] and asText or number
	reading[name] = fn
	return fn
end

-- a list's rows: { [name] = value } each; nil when the list
-- is unknown ("-"), never the empty list one known to hold nothing (".") is
local function rows(kind, word)
	local out, names = {}, schema.ROWS[kind]
	if word == "-" then return nil end
	if word == "." then return out end
	for text in word:gmatch("[^,]+") do
		local row, i = {}, 0
		for cell in (text .. "/"):gmatch("([^/]*)/") do
			i = i + 1
			local name = names[i]
			if name then row[name] = (reading[name] or readingOf(name))(cell) end
		end
		out[#out + 1] = row
	end
	return out
end

-- one line of a chunk: fn(rec, time) when it is a record; the session header it is under is
-- head = { start (its time), schema }, which a header line sets
local function line(text, head, fn, kinds)
	-- its words in one pass, the offset and kind first (no copy of the rest of the line made)
	local words = text:gmatch("%S+")
	local dt, kind = tonumber(words()), words()
	if not (dt and kind and kind:find("^%a+$")) then return end
	if kind == "session" then
		local rec = { kind = "session" }
		for key, word in text:gmatch("(%w+)=(%S*)") do rec[key] = word ~= "-" and word or nil end
		rec.time, rec.schema = tonumber(rec.time), tonumber(rec.schema)
		rec.events = tableOf(rec.events)
		head.start, head.schema = rec.time, rec.schema or 1
		fn(rec, head.start)
	elseif kind and (not kinds or kinds[kind]) then
		local older = not head.current and schema.BEFORE[head.schema or 1]
		local fields = older and older[kind] or schema.FIELDS[kind]
		if not fields then return end
		local rec, i = { kind = kind }, 0
		for word in words do
			i = i + 1
			local name = fields[i]
			if name == "source" then
				if word ~= "-" then rec.src, rec.id = schema.SOURCES[word:sub(1, 1)], tonumber(word:sub(2)) end
			elseif name == "rows" then
				rec.rows = rows(kind, word)
			elseif name then
				rec[name] = (reading[name] or readingOf(name))(word)
			end
		end
		-- before schema 5 a trainer's filtered counted the used filter too, off by default
		-- (Trainers.lua): its yes is another fact, whether the list was whole unknown
		if kind == "trainer" and (head.schema or 1) < 5 and rec.filtered then rec.filtered = nil end
		fn(rec, head.start and head.start + dt)
	end
end

-- A chunk read a part at a time: R.Reader(text) gives read(fn, stop), which calls fn(rec, time)
-- for each line from where it last stopped, in order, until stop() (asked every few lines)
-- says to stop; true once every line is read (and a second function: how many of the text's
-- bytes are read so far, for a reader's progress). rec is the record as Harvest made it (a source
-- as src and id; "-" as nil), time the server's when the line was written (its session
-- header's time and the line's offset; nil before a header). A session header is a record
-- too (kind "session", its key=value words as the text the game gave, as a live one's, time
-- and schema as numbers). Kinds this schema does not know are passed over, and with kinds
-- ({ [kind] = true }) every kind it does not hold but the session header.
local EVERY = 16 -- lines between asks of stop()
function R.Reader(text, kinds)
	local at, head = 1, {}
	return function(fn, stop)
		local n = 0
		while at <= #text do
			n = n + 1
			if stop and n % EVERY == 0 and stop() then return false end
			local e = text:find("\n", at, true) or #text + 1
			if e > at then line(text:sub(at, e - 1), head, fn, kinds) end
			at = e + 1
		end
		return true
	end, function() return math.min(at - 1, #text) end
end

-- every line of a chunk at once
function R.Read(text, fn) R.Reader(text)(fn) end
-- one line under head (its session's { start, schema }, which a header line sets; current: a line
-- this Harvest wrote, in its own fields whatever header came before): fn(rec, time) when it is a
-- record (the checklist reads each live record so, from the line Harvest wrote)
function R.Line(text, head, fn) line(text, head, fn) end

return R
