-- Each cell's questions, open and answered (QuestionRules.lua has the rules), for the window to
-- show. A cell is never finished: it has questions, and facts (walked or not, no ground,
-- unreachable, water). Walked is one thing everywhere: its ground's question answered, seen whole
-- (Checklist.lua's C.Whole).
--   C.CellQuestions(map, cell) -> questions as QuestionRules' T.Map gives them, the ground's
--       own among them (none on a cell that is no ground: Checklist.lua's C.Off): which
--       creatures stand here (answered by a walk with every nameplate, G.Visit; its lacks
--       when walked without), and on a cell of stacked levels what stands on the others
--       (answered once the path, with its heights, came within reach of every level:
--       Checklist.lua's C.Level). In T.Before's order, open first; nil off a
--       gridded map.
--   C.Things(map) -> { thing, ... }: what the map's questions are about and where, for the map's
--       pins: { key, kind, cell (the one its middle lies in), npc | object, questions (its, in
--       T.Before's order), open (how many of them are) }, by key; a creature's kind "spot" (a pin:
--       x, y, r, yards east and south of the map's top left), "area" (where it may stand, within r
--       of x, y) or "roams" (where it moved, patches = { { x, y, r }, ... }), QuestionRules'
--       ctx.creature; an object's "object", one in each cell it was opened from. The ground's own
--       questions are no thing's (the fog says them); nil off a gridded map
--   C.Counts(map) -> { walked (seen whole), total (cells with ground or water), sources
--       (Sources.State(): "ready" when the database's facts are in the questions) }; nil off a
--       gridded map
-- A map's lists are made when first asked, and after a record changing a fact (T.Add) only what
-- it touched is made again, when next asked (T.Touched: its creature's, the objects', the quest
-- givers' and the vendors' that sell after a quest after a character's state or a quest handed
-- in; everything after a change of the database); a cell's questions and the things are read
-- from them. The first ask starts the journal's read (C.Read) and the database's
-- (Sources.Read).
local C = HarvestChecklist
local G, T, S = C.Grid, C.QuestionRules, C.Sources

local facts = T.Facts()
-- what Harvest's records say, as the rules fold them (QuestionRules' T.Facts): the Compendium's
-- places (T.Places) read them too
function C.Facts() return facts end

-- A creature's name as the game's own cache has it (the tooltip of its unit link), else the
-- item source provider's, else its ID; a name found is kept, and one not found is not looked up
-- again for RETRY seconds (a list drawn twice a second asked the tooltip for every unnamed row).
-- Its title is the same tooltip's second line ("Stable Master", "Leatherworking Supplies": this
-- client's creature cache holds one for 59 of 62 vendors seen, the critique's sixth round; read
-- as Questie reads it, player/research/data-harvest/fields.md; unconfirmed in game): a plain line
-- (the tooltip's line type None), never the level line (the game's own TOOLTIP_UNIT_LEVEL words).
-- What the game says of the creature, never a database's.
local names, titles = {}, {}
local missed = {} -- id -> the server's time a lookup last found no name: asked again after RETRY
local RETRY = 5
local LEVEL = type(TOOLTIP_UNIT_LEVEL) == "string" and TOOLTIP_UNIT_LEVEL:match("^(.-)%%") or "Level"
-- a tooltip's text the game hides (secret, in an instance or a battleground's restrictions) is
-- not known yet: never compared, asked again after RETRY
local secret = issecretvalue or function() return false end
local function plainLine(line)
	if not line then return nil end
	local text = line.leftText
	if secret(text) or secret(line.type) or type(text) ~= "string" or text == "" then return nil end
	if line.type and line.type ~= 0 then return nil end
	if LEVEL ~= "" and text:sub(1, #LEVEL) == LEVEL then return nil end
	return text
end
local function look(id)
	if names[id] then return true end
	if missed[id] and GetServerTime() - missed[id] < RETRY then return false end
	local ok, data = pcall(C_TooltipInfo.GetHyperlink, ("unit:Creature-0-0-0-0-%d-0000000000"):format(id))
	local lines = ok and data and data.lines
	local name = lines and lines[1] and lines[1].leftText
	if secret(name) then
		missed[id] = GetServerTime()
		return false
	end
	if type(name) == "string" and name ~= "" then
		names[id], titles[id] = name, plainLine(lines[2]) or false
		return true
	end
	if WC.Has("itemSource", "npcName") then name = WC.Use("itemSource").npcName(id) end
	if not secret(name) and type(name) == "string" and name ~= "" then
		names[id] = name
		return true
	end
	missed[id] = GetServerTime()
	return false
end
function C.NpcName(id)
	return look(id) and names[id] or "Creature " .. id
end
-- whether the game has named it (C.NpcName's words are then its name, not a stand-in)
function C.NpcNamed(id) return look(id) end
-- its title as the game gives it; nil with none (or none known yet)
function C.NpcTitle(id)
	return look(id) and titles[id] or nil
end
-- uiMapID -> its lists, made in parts: { all (made again whole when next asked), dirty = { [key]
-- = true } (made again when next asked), chars (the quest givers' too), parts = { [key] = { [cell]
-- = { question, ... } } } (key: a creature's ID, or "objects": T.Creature's and T.Objects'),
-- keys = { [cell] = { [key] = true } }, cells = { [cell] = { question, ... } } (the parts merged),
-- thingsOf = { [key] = { thing, ... } }, things (C.Things', once asked) }
local cache = {}

-- Harvest's points are thousandths of the map (divided first: 1000 of them is then exactly the
-- map's edge, never a rounding past it)
local function cellOf(map, x, y)
	local m = C.Map(map)
	return m and G.Cell(m, x / 1000 * m.w, y / 1000 * m.h)
end

-- a change: what it touched (T.Touched: "npc" and its ID, "objects", "chars"; nil: everything)
-- is made again when next asked, and the window told within half a second
local telling
local function changed(what, id)
	for _, c in pairs(cache) do
		if what == "npc" then c.dirty[id] = true
		elseif what == "objects" then c.dirty.objects = true
		elseif what == "chars" then c.chars = true
		else c.all = true end
	end
	if telling then return end
	telling = true
	C_Timer.After(0.5, function()
		telling = false
		C.Changed()
	end)
end
C.OnRecord(function(rec, time, character, reach, scope)
	if T.Add(facts, rec, cellOf, time, character, reach, scope) then
		local what, id = T.Touched(facts, rec)
		if what then changed(what, id) end
	end
end)
S.OnReady(function() changed() end)
-- a quest handed in may open a vendor (T4: Sources.Npc's after)
local events = CreateFrame("Frame")
events:RegisterEvent("QUEST_TURNED_IN")
events:SetScript("OnEvent", function() changed("chars") end)

-- the character, for T4, and its quests as Harvest recorded them (its ID, and now)
local SIDE = { Alliance = "A", Horde = "H" }
local function who()
	local _, class = UnitClass("player")
	return { faction = SIDE[UnitFactionGroup("player")], class = class,
		flagged = function(quest) return C_QuestLog.IsQuestFlaggedCompleted(quest) end,
		character = HarvestCharacterDB and HarvestCharacterDB.id, now = GetServerTime() }
end

-- what the database says (Sources.lua), its quests only once they are read (without them every
-- quest would read as one it lacks); a quest's title, else the game's when it has it
local function title(quest) return C_QuestLog.GetTitleForQuestID(quest) end
local function known()
	local quests = S.State() == "ready"
	return { npc = S.Npc, object = S.Object, title = title,
		quest = quests and S.Quest or nil, starts = quests and S.Starts or nil, ends = quests and S.Ends or nil }
end

-- key's part made again: the cells it was in and is in now merged again (each in T.Before's order)
local function remake(c, ctx, key, cells)
	local part, things
	if key == "objects" then part = T.Objects(ctx) else part, things = T.Creature(ctx, key) end
	for cell in pairs(c.parts[key] or {}) do
		c.keys[cell][key] = nil
		cells[cell] = true
	end
	for cell in pairs(part) do
		local k = c.keys[cell] or {}
		c.keys[cell] = k
		k[key] = true
		cells[cell] = true
	end
	c.parts[key] = next(part) and part or nil
	-- a creature's things as T.Creature gives them; the objects' made from their part when asked
	c.thingsOf[key], c.things = things and next(things) and things or nil, nil
end

local function lists(map)
	local m = C.Map(map)
	if not m then return nil end
	C.Read()
	S.Read()
	local c = cache[map]
	if not c then
		c = { all = true, dirty = {} }
		cache[map] = c
	end
	if not (c.all or c.chars or next(c.dirty)) then return c.cells end
	local k = known()
	k.spawns = function(id) return S.Spawns(id, map, m.w, m.h) end
	local ctx = T.Context(facts, map, m, k, who())
	local keys = c.dirty
	if c.all then
		c.parts, c.keys, c.cells, c.thingsOf, c.things = {}, {}, {}, {}, nil
		keys = T.Creatures(facts, map)
		keys.objects = true
	elseif c.chars then
		for key in pairs(c.parts) do
			if key ~= "objects" and ctx.reads(key) then keys[key] = true end
		end
	end
	c.all, c.chars, c.dirty = false, false, {}
	local cells = {}
	for key in pairs(keys) do remake(c, ctx, key, cells) end
	for cell in pairs(cells) do
		local l
		for key in pairs(c.keys[cell] or {}) do
			l = l or {}
			for _, q in ipairs(c.parts[key][cell]) do l[#l + 1] = q end
		end
		if l then table.sort(l, T.Before) end
		c.cells[cell] = l
		if not l then c.keys[cell] = nil end
	end
	return c.cells
end

local LACKS = { { G.FRIENDLY, "friendly nameplates" }, { G.ENEMIES, "enemy nameplates" },
	{ G.MINOR, "minor enemies' nameplates" }, { G.ALL, "nameplates always shown" }, { G.FAR, "nameplates reaching all of it" } }
-- the ground's own questions of a cell, none on one that is no ground
local function ground(map, cell)
	if C.Off(map)[cell] then return {} end
	local whole, missing, high = C.Whole(map)[cell], C.Visited(map)[cell], C.Level(map, cell)
	local q = { kind = "ground", key = "ground:" .. cell, ask = "which creatures stand here" }
	if whole then
		q.answer = high and not high.when and "seen with every nameplate, on the level walked" or "seen with every nameplate"
		q.when, q.why = whole, "walked with every nameplate on (friendly, enemy, minor, always shown) reaching all of it"
	else
		q.open = true
		q.how = ("a walk with friendly, enemy and minor enemies' nameplates on and always shown, reaching %d yards"):format(G.RADIUS)
		q.why = "never walked"
		if missing then
			local lacks = {}
			for _, l in ipairs(LACKS) do
				if missing % (2 * l[1]) >= l[1] then lacks[#lacks + 1] = l[2] end
			end
			q.why = "visited without " .. table.concat(lacks, " or ")
		end
	end
	local out = { q }
	if high then
		local l = { kind = "levels", key = "levels:" .. cell, ask = "what stands on its other levels" }
		if high.when then
			l.answer, l.when = "every level seen with every nameplate", high.when
			l.why = ("a walk with every nameplate on came within %d yd of each, its height read"):format(G.RADIUS)
		else
			l.open = true
			l.why = ("its ground lies on levels more than %d yd apart, and a nameplate's reach counts height"):format(G.RADIUS)
			l.how = high.total and ("a walk with every nameplate on within %d yd of each level, its height read (%d of %d places seen)")
				:format(G.RADIUS, high.total - high.left, high.total) or "nothing yet: the walking maps give no level's height, so its levels are unknown"
		end
		out[2] = l
	end
	return out
end

function C.CellQuestions(map, cell)
	local cells = lists(map)
	if not cells then return nil end
	local out = ground(map, cell)
	for _, q in ipairs(cells[cell] or {}) do out[#out + 1] = q end
	table.sort(out, T.Before)
	return out
end

function C.Things(map)
	local cells = lists(map)
	if not cells then return nil end
	local c = cache[map]
	if c.things then return c.things end
	local out = {}
	local part = c.parts.objects
	if part and not c.thingsOf.objects then
		-- an object is one thing in each cell it was opened from
		local ts, by = {}, {}
		for cell, l in pairs(part) do
			for _, q in ipairs(l) do
				local k = ("object:%d:%d"):format(q.object, cell)
				local t = by[k]
				if not t then
					t = { key = k, kind = "object", cell = cell, object = q.object, questions = {}, open = 0 }
					by[k], ts[#ts + 1] = t, t
				end
				t.questions[#t.questions + 1] = q
				if q.open then t.open = t.open + 1 end
			end
		end
		c.thingsOf.objects = ts
	end
	for _, ts in pairs(c.thingsOf) do
		for _, t in ipairs(ts) do out[#out + 1] = t end
	end
	table.sort(out, function(a, b) return a.key < b.key end)
	c.things = out
	return out
end

function C.Counts(map)
	local m = C.Map(map)
	if not m then return nil end
	local total, walked = m.cols * m.rows, 0
	for _ in pairs(C.Off(map)) do total = total - 1 end
	for _ in pairs(C.Whole(map)) do walked = walked + 1 end
	return { walked = walked, total = total, sources = S.State() }
end
