-- Lazy, generation-scoped readers. Only player records enter claims. Reference
-- rows have separate caches and never become observations or loot samples.
--
-- BookStore joins decoded claims to catalogue entries (e.claims). An entry
-- known from claims alone is "unseen" until Harvest records it. Every claim says where it came from
-- (Cl.Source): the source's name, the build it was last recorded on, how many players' files it
-- came from (at least: the same player may count again across builds), and the link to the file it
-- was read from at the pinned commit (the game cannot open a link; the words can be copied).
--
--   Cl.Has()            whether any source is loaded
--   Cl.Npc(id)          a creature's claim: EG Link's record (empty fields where it has none), with
--                       `drops` Drop Tables' counts of it (Cl.Drops) when it has them
--   Cl.Drops(id)        Drop Tables' counts of a creature: { lo, hi, kills, lootable, opened, copper,
--                       coin (corpses with coin), solo (the same of its solo kills alone, items too), items = { { item, drops, qty } }, skinned, skins (as
--                       items), cells = { [map] = { { x0, y0, x1, y1, kills } } } (the cells of its 50 x 50
--                       grid it was killed in, thousandths of the map), maps = { [map] = kills },
--                       betaReports (ordered source-map counts without a position; not current locations), beta (its
--                       corpses counted on the Forever beta), corpses (all its sources' corpses) }
--   Cl.Object(id), Cl.Quest(id), Cl.QuestObjectives(id), Cl.Vendor(id), Cl.Trainer(id), Cl.Flight(id)
--   Cl.Encounter(id), Cl.Roll(key), Cl.Instance(mapId)
--   Cl.TurnIn(questId), Cl.CreaturePay(npcId), Cl.FactionRep(factionId)
--   Cl.BossEncounters(npcId), Cl.EncounterRolls(encId), Cl.ItemRolls(itemId), Cl.HiddenQuest(questId),
--   Cl.QuestsAsking(itemId)
--   Cl.ItemName(id), Cl.ItemIds()   an item's name (WowCompanion_Items', through Sources); every item others' records name
--   Cl.QuestsOn(map)    the quests whose log zone is on map (the pack's index, from the client's tables:
--                       tools/data/eglink_pack.py's area_maps): { { quest, area } }, area the quest's
--                       own when it is an area within the map's (a subzone, a dungeon's), else nil
--   Cl.Loot(key)        what a loot source's windows held: { windows, deaths, empty, unknown, items = {
--                       { item, drops, quantity, shared, quest } }, build, sources }, and its key read once: side ("npc",
--                       "object", "item", "fishing"), id, the way (spell: a gathering, skinning or opening
--                       spell's ID; quest: its quest's drops; group: a group's corpses; harvest: Bountiful
--                       Harvest's rank; luremaster: Luremaster's rank, a fishing talent)
--   Cl.LootOf(side, id) the loot keys of one thing, every way it gave
--   Cl.LootQuests(key) a |quest loot key's counts per quest: { [quest] = { deaths, empty, unknown, windows, items } }
--   Cl.Item(id)         who the records say sells it and what gave it: { vendors = { npc }, loot = { key },
--                       rewards = { quest }, dropped = { npc }, skinned = { npc } (the last two Drop Tables') }
--   Cl.Routes(node)     the flights recorded from a node: { { to, cost = { [standing] = copper }, seconds,
--                       hops = { node, ... }, build, sources } }, by destination
--   Cl.Master(node)     the flight master recorded at a node (an NPC ID), nil when none was
--   Cl.Ids(kind)        every ID a kind holds ("npc", "object"), unsorted, each once
--   Cl.Source(build, dataset)   { name, build, link } for an EG Link claim's build index
--   Cl.DropSource()     { name, link, built } of Drop Tables' counts
--   Cl.CREDITS()        the credit lines of every source loaded: { { name, line, link, licence } }
HarvestChecklist = HarvestChecklist or {}
local Cl = HarvestChecklist.Claims or {}
HarvestChecklist.Claims = Cl

local function data() return HarvestChecklist.Sources.EGLink() end
local function dt() return HarvestChecklist.Sources.DropTables() end
local function baseline() return HarvestChecklist.Sources.Baseline() end
function Cl.BaselineHas() return baseline() ~= nil end
function Cl.Has() return data() ~= nil or dt() ~= nil or Cl.BaselineHas() end

local function fields(s)
	local out, n = {}, 0
	for f in (s .. "\t"):gmatch("([^\t]*)\t") do
		n = n + 1
		out[n] = f
	end
	return out
end
local function num(f) return f ~= "" and tonumber(f) or nil end
local function set(f)
	local out = {}
	for v in f:gmatch("[^;]+") do out[tonumber(v) or v] = true end
	return out
end
-- "map,x,y;..." as { [map] = { { x, y }, ... } } (thousandths of the map, as Harvest's own points)
local function points(f)
	local out = {}
	for m, x, y in f:gmatch("(%d+),(%d+),(%d+)") do
		m = tonumber(m)
		local l = out[m] or {}
		out[m] = l
		l[#l + 1] = { x = tonumber(x), y = tonumber(y) }
	end
	return out
end
-- the game's classification numbers (creature cache) as Harvest's words (UnitClassification's)
local CLASS = { [0] = "normal", [1] = "elite", [2] = "rareelite", [3] = "worldboss", [4] = "rare", [5] = "trivial", [6] = "minus" }

local forward = {byMap=true,byQuest=true,services=true,professions=true,tokens=true,members=true,items=true}
local empty = {master={},boss={},asks={},encounter={},item={},hidden={}}
local function directory(index,required)
	if type(index)~="table" then return nil,"missing index" end
	for name in pairs(required) do
		if type(index[name])~="table" then return nil,"missing index: "..name end
	end
	return index
end
-- Replacing any pack invalidates the indexes and decoded records together.
function Cl.Generation()
	local d, t, b = data(), dt(), baseline()
	if not Cl.cache or d ~= Cl.eg or t ~= Cl.drops or b ~= Cl.baseline then
		Cl.eg, Cl.drops, Cl.baseline = d, t, b
		Cl.cache = { refQuest = {}, refNpc = {}, refObject = {}, refItem = {}, also = {}, npc = {}, object = {}, quest = {}, questText = {}, questObj = {}, vendor = {}, trainer = {},
			loot = {}, item = {}, head = {}, route = {}, mob = {}, lootQuest = {}, encounter = {}, roll = {}, instance = {},
			turnIn = {}, creaturePay = {}, factionRep = {} }
		for _,rows in pairs(Cl.cache) do setmetatable(rows,{__mode="v"}) end
		local cache = Cl.cache
		cache.reverse,cache.reverseError = directory(d and d.reverse,empty)
		cache.localIndexes,cache.allIndexes = {},{}
		for _,pack in ipairs({d or false,t or false,b or false}) do
			local ix = pack and directory(pack.index,forward)
			if ix then
				cache.allIndexes[#cache.allIndexes+1] = ix
				if pack==b then cache.reference = ix
				else cache.localIndexes[#cache.localIndexes+1] = ix end
			end
		end
	end
	return Cl.cache
end
local function cached(kind, id, parse, from, as)
	local c = Cl.Generation()[as or kind][id]
	if c ~= nil then return c or nil end
	local d = (from or data)()
	local s = d and d[kind] and d[kind][id]
	c = s and parse(fields(s))
	Cl.cache[as or kind][id] = c
	return c or nil
end

Cl.REFERENCE = "Reference baseline (unverified)"
Cl.LEGEND = "Reference baseline — unverified on Forever"
function Cl.BaselineSource()
	local d = baseline()
	if not d then return end
	local m = d.meta
	return { name = "Reference baseline", tier = "baseline_unverified", build = m.source, licence = m.licence,
		line = m.source .. " contributors. Unverified on Forever. Packed " .. m.packed .. ".",
		link = "https://github.com/Questie/QuestieDB/tree/" .. m.commit }
end
function Cl.BaselineIds(kind)
	local b = baseline()
	return pairs(b and b[kind] or {})
end
local function firstColumn(row)
	return row and row:match("^[^\t]+")
end
function Cl.PackedName(kind, id)
	local d = data()
	return firstColumn(d and d[kind] and d[kind][id])
end
function Cl.BaselineName(kind, id)
	local b = baseline()
	return firstColumn(b and b[kind] and b[kind][id])
end
-- Only Forever observations contribute to the local catalogue. A
-- reference posting is a discovery aid, never evidence of a visit.
function Cl.Indexes(includeReferences)
	local c = Cl.Generation()
	return includeReferences and c.allIndexes or c.localIndexes
end
local kindsByLetter = {n="npc",o="object",q="quest",i="item"}
function Cl.Postings(text,visit,pace)
	if not text then return end
	for letter,id in text:gmatch("([noqi])(%d+)") do
		visit(kindsByLetter[letter],tonumber(id))
		if pace then pace() end
	end
end
function Cl.InstanceName(area)
	local b = baseline()
	return b and b.instance[area]
end

-- Unsigned 5-bit deltas. A map packs x*1001+y, so no point is a sentinel.
local function unpackIds(s)
	local out, value, scale = {}, 0, 1
	for i = 1, #s do
		local v = s:byte(i) - 63
		value = value + (v % 32) * scale
		if v < 32 then out[#out+1], scale = value, 1 else scale = scale * 32 end
	end
	return out
end
-- Zone counts ask for instance membership without needing the coordinate arrays.
local locationsMeta = { __index = function(row, key)
	if key ~= "points" then return end
	local out = {}
	for map, pack in row.locations:gmatch("(%d+):([^;]+)") do
		local pts = unpackIds(pack)
		for i, v in ipairs(pts) do pts[i] = { x = math.floor(v / 1001), y = v % 1001 } end
		out[tonumber(map)] = pts
	end
	row.points, row.locations = out, nil
	setmetatable(row, nil)
	return out
end }
local function locations(row, s)
	row.instances, row.locations = {}, s
	for area in s:gmatch("inst:(%d+)") do row.instances[#row.instances+1] = tonumber(area) end
	return setmetatable(row, locationsMeta)
end
local function entity(row, f, i)
	row.name = f[1] ~= "" and f[1] or nil
	row.starts, row.ends, row.drops = unpackIds(f[i+1]), unpackIds(f[i+2]), unpackIds(f[i+3])
	return locations(row, f[i])
end
function Cl.BaselineNpc(id)
	return cached("npc", id, function(f)
		return entity({ lo=num(f[2]), hi=num(f[3]), rank=CLASS[num(f[4])], zone=f[5],
			side=f[10] ~= "" and f[10] or nil, title=f[11] ~= "" and f[11] or nil, npcFlags=num(f[12]) }, f, 6)
	end, baseline, "refNpc")
end
-- The last column is npcFlags. Leave the locations and quest links of
-- non-service NPCs packed when scanning a zone for service candidates.
function Cl.BaselineService(id, mask)
	local b = baseline()
	local row = b and b.npc and b.npc[id]
	local flags = row and tonumber(row:match("\t(%d+)$"))
	if flags and flags ~= 0 and bit.band(flags, mask) ~= 0 then return Cl.BaselineNpc(id) end
end
function Cl.BaselineObject(id)
	return cached("object", id, function(f) return entity({}, f, 2) end, baseline, "refObject")
end
function Cl.Baseline(e)
	return (e.npc and Cl.BaselineNpc or Cl.BaselineObject)(e.npc or e.object)
end
function Cl.BaselineItem(id)
	return cached("item", id, function(f)
		return { npcDrops=unpackIds(f[1]), objectDrops=unpackIds(f[2]), vendors=unpackIds(f[3]),
			questRewards=unpackIds(f[4]), startQuest=num(f[5]) }
	end, baseline, "refItem")
end
local kinds = { n="npc", o="object", i="item", k="npc" }
local function targets(s)
	local out = {}
	for k, id in s:gmatch("(%a)(%d+)") do out[#out+1] = { [kinds[k]]=tonumber(id), credit=k=="k" or nil } end
	return out
end
local function prerequisites(s)
	local out = {}
	for id in s:gmatch("%-?%d+") do out[#out+1] = tonumber(id) end
	return out
end
function Cl.BaselineQuest(id)
	return cached("quest", id, function(f)
		return locations({ title=f[1], level=num(f[2]), minLevel=num(f[3]), zone=f[4], givers=targets(f[5]),
			enders=targets(f[6]), pre=prerequisites(f[7]), group=prerequisites(f[8]), next=num(f[9]), objectives=targets(f[10]) }, f[11])
	end, baseline, "refQuest")
end

-- The zone index reads every creature's maps. Expand its loot once, when
-- requested directly by Drops or through the creature's nested record.
local function dropItems(field)
	local out = {}
	for id, n, qty in (field or ""):gmatch("(%d+),(%d+),(%d+)") do
		out[#out + 1] = { item = tonumber(id), drops = tonumber(n), qty = tonumber(qty) }
	end
	return out
end
local GRID = 50 -- Drop Tables' cells a side of the map: cell c is column floor(c / 50), row c % 50
local function expandLoot(row)
	local f = row.loot
	if f then
		row.items, row.skins, row.solo = dropItems(f.items), dropItems(f.skins), f.solo
		row.solo.items = dropItems(row.solo.items)
		row.loot = nil
		setmetatable(row, nil)
	end
	return row
end
local mobMeta = { __index = function(row, key)
	if key == "items" or key == "skins" or key == "solo" then return expandLoot(row)[key] end
end }
local function mob(id)
	return cached("mob", id, function(f)
		local n = {}
		for v in f[3]:gmatch("%d+") do n[#n + 1] = tonumber(v) end
		local cells, maps = {}, {}
		for map, idx, kills in (f[7] or ""):gmatch("(%d+),(%d+),(%d+)") do
			map, idx = tonumber(map), tonumber(idx)
			local l = cells[map] or {}
			cells[map] = l
			local col, row = math.floor(idx / GRID), idx % GRID
			l[#l + 1] = { x0 = col * 1000 / GRID, y0 = row * 1000 / GRID, x1 = (col + 1) * 1000 / GRID, y1 = (row + 1) * 1000 / GRID, kills = tonumber(kills) }
		end
		for map, count in (f[8] or ""):gmatch("(%d+),(%d+)") do maps[tonumber(map)] = tonumber(count) end
		local reports
		if f[11] then
			reports = {}
			for map, kills in f[11]:gmatch("(%d+),(%d+)") do reports[#reports + 1] = { map=tonumber(map), kills=tonumber(kills) } end
		end
		local beta, corpses = (f[9] or ""):match("^(%d+),(%d+)$")
		return setmetatable({ lo = num(f[1]), hi = num(f[2]), kills = n[1] or 0, lootable = n[2] or 0, opened = n[3] or 0, copper = n[4] or 0,
			coin = n[5] or 0, skinned = num(f[5]), cells = cells, maps = maps,
			loot = { items = f[4], skins = f[6], solo = { items = f[10], kills = n[6] or 0, lootable = n[7] or 0,
				opened = n[8] or 0, copper = n[9] or 0, coin = n[10] or 0 } },
			betaReports = reports, beta = tonumber(beta) or 0, corpses = tonumber(corpses) or 0 }, mobMeta)
	end, dt)
end

function Cl.Drops(id)
	local row = mob(id)
	return row and expandLoot(row)
end

function Cl.Npc(id)
	local c = Cl.Generation().npc[id]
	if c ~= nil then return c or nil end
	local d = data()
	local s = d and d.npc and d.npc[id]
	local drops = dt() and mob(id)
	if s then
		local f = fields(s)
		local react = {}
		for side, r in (f[17] or ""):gmatch("(%a)(%d+)") do react[side] = tonumber(r) end
		local class = num(f[6])
		c = { name = f[1] ~= "" and f[1] or nil, title = f[2] ~= "" and f[2] or nil, side = f[3] ~= "" and f[3] or nil,
			lo = num(f[4]), hi = num(f[5]), class = class and CLASS[class] or (f[6] ~= "" and f[6] or nil), ctype = f[7] ~= "" and f[7] or nil,
			windows = set(f[8]), points = points(f[9]), offers = set(f[10]), takes = set(f[11]),
			trainerType = num(f[13]),
			build = num(f[14]), sources = num(f[15]), died = points(f[16] or ""), react = react, drops = drops }
		if f[12] == "0" or f[12] == "1" then c.repairs = f[12] == "1" end
	elseif drops then
		-- known to Drop Tables alone: where it died (its counts' cells), nothing of EG Link's
		c = { windows = {}, points = {}, offers = {}, takes = {}, died = {}, react = {}, drops = drops }
	end
	Cl.cache.npc[id] = c
	return c or nil
end


function Cl.Object(id)
	return cached("object", id, function(f)
		return { name = f[1] ~= "" and f[1] or nil, otype = num(f[2]), windows = set(f[3]), points = points(f[4]),
			offers = set(f[5]), takes = set(f[6]), build = num(f[7]), sources = num(f[8]), near = points(f[9] or "") }
	end)
end

-- "n12;o34" as { { npc = 12 }, { object = 34 } }
local function things(f)
	local out = {}
	for side, n in (f or ""):gmatch("(%a)(%d+)") do
		out[#out + 1] = side == "n" and { npc = tonumber(n) } or { object = tonumber(n) }
	end
	return out
end
-- "id,count;..." as { { item, count } }
local function counted(f)
	local out = {}
	for it, n in (f or ""):gmatch("(%d+),(%d+)") do out[#out + 1] = { item = tonumber(it), count = tonumber(n) } end
	return out
end

-- a quest: its title, levels, zone (an AreaTable ID), the quest after it and those before it, its
-- objectives ({ kind ("monster", "item", "object", ...), id, amount, objectiveId }), rewards (money, items,
-- choices), who gives and who takes it (the records' NPCs and objects), the sides it is for, the races
-- it is for (races: "*" every playable race, else { [race ID] = true }, the pack's from the client's
-- ChrRaces; nil when none recorded; Cl.ForRace) and its experience (xp: the client's QuestXP at its
-- level and difficulty, times its multiplier, the pack's; nil for a level that scales)
function Cl.Quest(id)
	return cached("quest", id, function(f)
		local obj = {}
		for r in (f[7] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			obj[#obj + 1] = { kind = p[1] or "", id = num(p[2] or ""), amount = num(p[3] or ""), objectiveId = num(p[4] or "") }
		end
		local prev = {}
		for q in (f[16] or ""):gmatch("%d+") do prev[#prev + 1] = tonumber(q) end
		return { title = f[1] ~= "" and f[1] or nil, level = num(f[2]), minLevel = num(f[3]), zone = num(f[4]),
			next = num(f[5]), objectives = obj, money = num(f[8]), items = counted(f[10]), choices = counted(f[11]),
			side = f[12], build = num(f[13]), givers = things(f[14]), enders = things(f[15]), prev = prev,
			races = (f[6] == "*" and "*") or (f[6] and f[6] ~= "" and set(f[6])) or nil, xp = num(f[9] or "") }
	end)
end
-- The quest page alone needs prose; searching or indexing a quest never decodes it.
function Cl.QuestText(id)
	return cached("questText", id, function(f)
		return { instructions = f[1] ~= "" and f[1] or nil, description = f[2] ~= "" and f[2] or nil }
	end)
end
-- What other players recorded advancing or ending quest id (EG Link's objectives, item_uses.quests,
-- and the quest cache's startItemId and itemDrops): startItem, itemDrops ({ { item, count } }),
-- ticks ({ [objIdx] = { idx, kind, required, gains, sources, points } }), completed ({ times,
-- sources, points }), failed ({ times, sources }), gossip ({ { npc|object, option, soon, before,
-- sources } }), itemUses ({ { item, spell, uses, progressed, sources, targets, objectives, points } }),
-- and build.
function Cl.QuestObjectives(id)
	return cached("questObj", id, function(f)
		local ticks = {}
		local function tickOf(idx)
			local t = ticks[idx]
			if not t then
				t = { idx = idx, gains = 0, sources = 0, points = {} }
				ticks[idx] = t
			end
			return t
		end
		for r in (f[3] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local idx = num(p[1] or "")
			if idx then
				local t = tickOf(idx)
				t.kind = p[2] ~= "" and p[2] or nil
				t.required = num(p[3] or "")
				t.gains = num(p[4] or "") or 0
				t.sources = num(p[5] or "") or 0
			end
		end
		for idx, m, x, y in (f[4] or ""):gmatch("(%d+),(%d+),(%d+),(%d+)") do
			local t = tickOf(tonumber(idx))
			m = tonumber(m)
			local l = t.points[m] or {}
			t.points[m] = l
			l[#l + 1] = { x = tonumber(x), y = tonumber(y) }
		end
		local completed
		if f[5] and f[5] ~= "" then
			local times, src = f[5]:match("^(%d+),(%d+)$")
			if times then completed = { times = tonumber(times), sources = tonumber(src) or 0, points = points(f[6] or "") } end
		end
		local failed
		if f[7] and f[7] ~= "" then
			local times, src = f[7]:match("^(%d+),(%d+)$")
			if times then failed = { times = tonumber(times), sources = tonumber(src) or 0 } end
		end
		local gossip = {}
		for r in (f[8] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local side, aid = (p[1] or ""):match("^(%a)(%d+)$")
			if side and aid then
				gossip[#gossip + 1] = { npc = side == "n" and tonumber(aid) or nil, object = side == "o" and tonumber(aid) or nil,
					option = num(p[2] or ""), soon = num(p[3] or "") or 0, before = num(p[4] or "") or 0, sources = num(p[5] or "") or 0 }
			end
		end
		local itemUses, byItem = {}, {}
		local function useOf(it)
			local u = byItem[it]
			if not u then
				u = { item = it, uses = 0, progressed = 0, sources = 0, targets = {}, objectives = {}, points = {} }
				byItem[it] = u
				itemUses[#itemUses + 1] = u
			end
			return u
		end
		for r in (f[9] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local it = num(p[1] or "")
			if it then
				local u = useOf(it)
				u.spell = num(p[2] or "")
				u.uses = num(p[3] or "") or 0
				u.progressed = num(p[4] or "") or 0
				u.sources = num(p[5] or "") or 0
			end
		end
		for r in (f[10] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local it, tk, cnt = num(p[1] or ""), p[2] or "", num(p[3] or "")
			if it and tk ~= "" and cnt then
				local u = useOf(it)
				local side, aid = tk:match("^([no])(%d+)$")
				u.targets[#u.targets + 1] = { npc = side == "n" and tonumber(aid) or nil, object = side == "o" and tonumber(aid) or nil,
					kind = not side and tk or nil, count = cnt }
			end
		end
		for it, oi, cnt in (f[11] or ""):gmatch("(%d+),(%d+),(%d+)") do
			local u = useOf(tonumber(it))
			u.objectives[#u.objectives + 1] = { idx = tonumber(oi), count = tonumber(cnt) }
		end
		for it, m, x, y in (f[12] or ""):gmatch("(%d+),(%d+),(%d+),(%d+)") do
			local u = useOf(tonumber(it))
			m = tonumber(m)
			local l = u.points[m] or {}
			u.points[m] = l
			l[#l + 1] = { x = tonumber(x), y = tonumber(y) }
		end
		return { startItem = num(f[1] or ""), itemDrops = counted(f[2]), ticks = ticks, completed = completed,
			failed = failed, gossip = gossip, itemUses = itemUses, build = num(f[13] or "") }
	end)
end
-- whether a quest (Cl.Quest's races) is for race (its ID); nil when either is unknown
function Cl.ForRace(races, race)
	if not (races and race) then return nil end
	return races == "*" or races[race] == true
end

local function ids(f)
	local out = {}
	for n in (f or ""):gmatch("%d+") do out[#out + 1] = tonumber(n) end
	return out
end
-- Common earlier completions among the characters who accepted the quest, reduced per build.
function Cl.AlsoDone(id)
	return cached("also", id, function(f)
		return { characters = tonumber(f[1]), members = tonumber(f[2]), source = Cl.Source(num(f[3]), "quest_prerequisites"),
			before = ids(f[4]) }
	end)
end
function Cl.ItemHead(id)
	local heads = Cl.Generation().head
	if heads[id] == nil then
		local d,t = data(),dt()
		local s = d and d.item and d.item[id]
		local s2 = t and t.item and t.item[id]
		heads[id] = (s or s2) and {fields(s or "\t"),fields(s2 or "\t")} or false
	end
	return heads[id]
end
function Cl.Item(id)
	local c = Cl.Generation().item[id]
	if c ~= nil then return c or nil end
	local head = Cl.ItemHead(id)
	if head then
		local f,f2 = head[1],head[2]
		-- Reverse indexes are addresses. Only the underlying sample can establish a source.
		c = { vendors = {}, loot = {}, rewards = ids(f[3]), dropped = {}, skinned = {} }
		local function include(list, key, rows, of)
			if not of or of <= 0 then return end
			for _, row in ipairs(rows or {}) do
				if row.item == id and (row.drops or 1) > 0 then list[#list+1] = key return end
			end
		end
		for _, npc in ipairs(ids(f[1])) do
			local v = Cl.Vendor(npc)
			if v then include(c.vendors, npc, v.rows, #v.rows) end
		end
		for key in (f[2] or ""):gmatch("[^;]+") do
			local sample = Cl.Loot(key)
			if sample then include(c.loot, key, sample.items, sample.windows) end
		end
		for _, npc in ipairs(ids(f2[1])) do
			local sample = Cl.Drops(npc)
			if sample then include(c.dropped, npc, sample.items, sample.opened) end
		end
		for _, npc in ipairs(ids(f2[2])) do
			local sample = Cl.Drops(npc)
			if sample then include(c.skinned, npc, sample.skins, sample.skinned) end
		end
	end
	Cl.cache.item[id] = c
	return c or nil
end

function Cl.Routes(node)
	return cached("route", node, function(f)
		local out = {}
		for r in f[1]:gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local cost, st = {}, 4
			for c in ((p[2] or "") .. "/"):gmatch("([^/]*)/") do
				cost[st] = num(c)
				st = st + 1
			end
			local hops = {}
			for h in (p[4] or ""):gmatch("%d+") do hops[#hops + 1] = tonumber(h) end
			out[#out + 1] = { to = tonumber(p[1]), cost = cost, seconds = num(p[3] or ""), hops = hops,
				build = num(p[5] or ""), sources = num(p[6] or "") }
		end
		return out
	end)
end

function Cl.Master(node)
	local rev = Cl.Reverse()
	return rev and rev.master and rev.master[node]
end

-- Vendor and trainer prices in copper at each observed standing, with Bartering ranks apart.
local function prices(p, discounted)
	local costs, bartered = {}, {}
	local standing = 4
	for c in ((p or "") .. "/"):gmatch("([^/]*)/") do
		costs[standing] = num(c)
		standing = standing + 1
	end
	for rank, st, copper in (discounted or ""):gmatch("([^+:]+):(%d+):(%d+)") do
		rank = tonumber(rank) or rank
		bartered[rank] = bartered[rank] or {}
		bartered[rank][tonumber(st)] = tonumber(copper)
	end
	return costs, bartered
end
local function flag(s)
	if s == "0" or s == "1" then return s == "1" end
end
local function columns(row)
	local out = {}
	for v in (row .. ","):gmatch("([^,]*),") do out[#out + 1] = v end
	return out
end
function Cl.Vendor(id)
	return cached("vendor", id, function(f)
		local rows = {}
		for r in f[1]:gmatch("[^;]+") do
			local p = columns(r)
			local kind, n = p[1]:match("^(%a)(%d+)$")
			local w = { stack = num(p[2]) or 1, limited = p[3] == "1", stockMax = num(p[4] or ""), costs = {} }
			for k, cid, n in (p[6] or ""):gmatch("(%a)(%d+)x(%d+)") do
				w.costs[#w.costs + 1] = { item = k == "i" and tonumber(cid) or nil, currency = k == "c" and tonumber(cid) or nil, n = tonumber(n) }
			end
			if kind == "i" then w.item = tonumber(n) elseif kind == "c" then w.currency = tonumber(n) else w.spell = tonumber(n) end
			w.key, w.startsQuest = p[7], flag(p[9])
			w.cost, w.bartered = prices(p[5], p[8])
			rows[#rows + 1] = w
		end
		return { rows = rows, build = num(f[2]), sources = num(f[3]) }
	end)
end

-- a lesson: { spell, level, skill (the skill line its rank is of, the pack's from the client's
-- tables: tools/data/eglink_pack.py), rank, cost = { [standing] = copper } }
function Cl.Trainer(id)
	return cached("trainer", id, function(f)
		local rows = {}
		for r in f[1]:gmatch("[^;]+") do
			local p = columns(r)
			local w = { spell = num(p[1]), level = num(p[2]), skill = num(p[3]), rank = num(p[4]) }
			w.cost, w.bartered = prices(p[5], p[6])
			w.profession, w.step, w.build = flag(p[8]), flag(p[9]), num(p[10])
			w.abilities = {}
			for ability in (p[7] or ""):gmatch("[^+]+") do
				w.abilities[#w.abilities + 1] = ability:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
			end
			rows[#rows + 1] = w
		end
		return { rows = rows, build = num(f[2]), sources = num(f[3]) }
	end)
end

-- "item,drops,quantity[,shared[,quest]];..." as { { item, drops, quantity, shared, quest (EG Link flagged it
-- a quest item) } }
local function lootItems(f)
	local items = {}
	for r in (f or ""):gmatch("[^;]+") do
		local it, d, q, s, f = r:match("^(%d+),(%d+),(%d+),?(%d*),?(%d*)$")
		if it then
			items[#items + 1] = { item = tonumber(it), drops = tonumber(d), quantity = tonumber(q), shared = tonumber(s) or 0, quest = f == "1" }
		end
	end
	return items
end
-- a |quest loot key's counts per quest the creature was tied to when it died (a window counts for each
-- of them): { [quest] = { deaths, empty, unknown, windows, items } }, nil for a key with none
function Cl.LootQuests(key)
	local c = Cl.Generation().lootQuest[key]
	if c ~= nil then return c or nil end
	local d = data()
	local s = d and d.lootQuest and d.lootQuest[key]
	if s then
		c = {}
		for part in s:gmatch("[^/]+") do
			local q, de, em, un, wi, items = part:match("^(%d+):(%d+),(%d+),(%d+),(%d+):(.*)$")
			if q then
				c[tonumber(q)] = { deaths = tonumber(de), empty = tonumber(em), unknown = tonumber(un), windows = tonumber(wi), items = lootItems(items) }
			end
		end
	end
	Cl.cache.lootQuest[key] = c
	return c or nil
end
-- a loot source by EG Link's key ("npc:ID" a corpse, "npc:ID|spell:ID" skinning, "object:ID|spell:ID",
-- "item:ID" a container, "|quest", "|group" and talent ranks after): { deaths, empty, unknown,
-- windows, items = { { item, drops, quantity, shared (drops whose units went uncounted: quantity is
-- the others') } }, build, sources }
local gathering = { [2366]="herb", [2368]="herb", [3570]="herb", [11993]="herb",
	[2575]="mine", [2576]="mine", [3564]="mine", [10248]="mine",
	[8613]="skin", [8617]="skin", [8618]="skin", [10768]="skin", [921]="pick" }
function Cl.LootKind(l)
	if l.side == "item" then return "inside" end
	if l.side == "fishing" then return "fish" end
	return gathering[l.spell] or (l.side == "npc" and "drop" or "open")
end
function Cl.Loot(key)
	return cached("loot", key, function(f)
		local deaths, empty, unknown, windows = f[1]:match("^(%d+),(%d+),(%d+),(%d+)$")
		local items = lootItems(f[2])
		local side, id, rest = key:match("^(%a+):(%d+)(.*)$")
		rest = rest or ""
		return { deaths = tonumber(deaths) or 0, empty = tonumber(empty) or 0, unknown = tonumber(unknown) or 0,
			windows = tonumber(windows) or 0, items = items, maps = ids(f[5]), build = num(f[3]), sources = num(f[4]),
			side = side, id = tonumber(id), spell = tonumber(rest:match("|spell:(%d+)") or ""), quest = rest:find("|quest") ~= nil,
			group = rest:find("|group") ~= nil, harvest = tonumber(rest:match("|bountifulHarvest:(%d+)") or ""),
			luremaster = tonumber(rest:match("|luremaster:(%d+)") or "") }
	end)
end
-- the loot keys of one thing ("npc", "object", "item" and its ID): every way it gave (the pack's
-- index of them, each a way past the thing, "" its plain one)
function Cl.LootOf(side, id)
	local d = data()
	local head = side .. ":" .. id
	local ways = d and d.lootOf and d.lootOf[head]
	local out = {}
	if ways then
		for way in (ways .. ";"):gmatch("([^;]*);") do out[#out + 1] = head .. way end
	end
	return out
end

-- an item's name as WowCompanion_Items packs it (Sources.ItemName: the game's own, in English); nil
-- for one it does not hold
function Cl.ItemName(id) return HarvestChecklist.Sources.ItemName(id) end
-- A reference in a reward definition or a zone table alone is never a witness.
function Cl.Present(c)
	return c and ((c.sources or 0) > 0 or next(c.points or {}) or next(c.died or {}) or next(c.near or {})
		or next(c.windows or {}) or next(c.offers or {}) or next(c.takes or {})
		or c.drops and (c.drops.kills > 0 or c.drops.opened > 0))
end
function Cl.QuestSeen(id)
	local C = HarvestChecklist
	local q = Cl.Quest(id)
	if q and (#q.givers > 0 or #q.enders > 0)
		or C.Game.OnQuest(id) or C.Game.QuestDone(id) then return true end
	local ti, obj, also = Cl.TurnIn(id), Cl.QuestObjectives(id), Cl.AlsoDone(id)
	return ti and #ti.obs > 0 or also and also.characters > 0 or obj and (obj.completed or obj.failed
		or next(obj.ticks) or next(obj.gossip) or next(obj.itemUses))
end
function Cl.ItemSeen(id)
	local c = Cl.Item(id)
	if c and (#c.vendors > 0 or #c.loot > 0 or #c.dropped > 0 or #c.skinned > 0) then return true end
	return false
end
function Cl.ItemIds(pace)
	local has = {}
	for _,index in ipairs(Cl.Indexes(true)) do
		Cl.Postings(index.items[1],function(_,id) has[id]=true end,pace)
	end
	for id, observed in HarvestChecklist.Sources.ItemEvidenceRows() do
		if observed then has[id] = "witnessed" end
		if pace then pace() end
	end
	return has
end

function Cl.QuestsOn(map, journal)
	local d = data()
	local out = {}
	for q, area in (d and d.zoneQuests and d.zoneQuests[map] or ""):gmatch("(%d+)@?(%d*)") do
		if journal[tonumber(q)] or Cl.QuestSeen(tonumber(q)) then out[#out + 1] = { quest = tonumber(q), area = tonumber(area) } end
	end
	return out
end

function Cl.Flight(id)
	local d = data()
	return d and d.flight[id] and tonumber(d.flight[id]) or nil
end

-- A boss encounter recorded from combat logs (EG Link's encounters, client DungeonEncounter name):
-- { name, map (instance map ID), pulls, kills, runs, difficulties = { { id, pulls } },
--   bosses = { npcId }, sameRun = { { encounter, runs } }, positions = { { map, uiMap, x, y } },
--   build, sources }
function Cl.Encounter(id)
	return cached("encounter", id, function(f)
		local pulls, kills, runs = (f[3] or ""):match("^(%d+),(%d+),(%d+)$")
		local diffs, same, pts = {}, {}, {}
		for did, cnt in (f[4] or ""):gmatch("(%d+),(%d+)") do
			diffs[#diffs + 1] = { id = tonumber(did), pulls = tonumber(cnt) }
		end
		for oid, cnt in (f[6] or ""):gmatch("(%d+),(%d+)") do
			same[#same + 1] = { encounter = tonumber(oid), runs = tonumber(cnt) }
		end
		for pm, um, x, y in (f[7] or ""):gmatch("(%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+)") do
			pts[#pts + 1] = { map = tonumber(pm), uiMap = tonumber(um), x = tonumber(x), y = tonumber(y) }
		end
		return { name = f[1] ~= "" and f[1] or nil, map = num(f[2] or ""),
			pulls = tonumber(pulls) or 0, kills = tonumber(kills) or 0, runs = tonumber(runs) or 0,
			difficulties = diffs, bosses = ids(f[5]), sameRun = same, positions = pts,
			build = num(f[8] or ""), sources = num(f[9] or "") }
	end)
end

-- Group-loot rolls for an encounter at a quality threshold (EG Link's loot.rolls):
-- key "encounter:<id>|threshold:<quality>" -> { encounter, threshold, kills, unconfirmed,
-- items = { { item, drops, quantity } }, build, sources }
function Cl.Roll(key)
	return cached("roll", key, function(f)
		local kills, unconf = (f[1] or ""):match("^(%d+),(%d+)$")
		local items = {}
		for it, d, q in (f[2] or ""):gmatch("(%d+),(%d+),(%d+)") do
			items[#items + 1] = { item = tonumber(it), drops = tonumber(d), quantity = tonumber(q) }
		end
		local eid, th = tostring(key):match("^encounter:(%d+)|threshold:(%d+)$")
		return { encounter = tonumber(eid), threshold = tonumber(th),
			kills = tonumber(kills) or 0, unconfirmed = tonumber(unconf) or 0,
			items = items, build = num(f[3] or ""), sources = num(f[4] or "") }
	end)
end

-- An instance's encounters and hidden-NPC quests (EG Link's encounters + npcs.hidden, client Map name):
-- { name, encounters = { encId }, offers = { { quest, visits } }, takes = { { quest, visits } }, build, sources }
function Cl.Instance(mapId)
	return cached("instance", mapId, function(f)
		local offers, takes = {}, {}
		for q, v in (f[3] or ""):gmatch("(%d+),(%d+)") do offers[#offers + 1] = { quest = tonumber(q), visits = tonumber(v) } end
		for q, v in (f[4] or ""):gmatch("(%d+),(%d+)") do takes[#takes + 1] = { quest = tonumber(q), visits = tonumber(v) } end
		return { name = f[1] ~= "" and f[1] or nil, encounters = ids(f[2]), offers = offers, takes = takes,
			build = num(f[5] or ""), sources = num(f[6] or "") }
	end)
end
function Cl.Instances()
	local d = data()
	local out = {}
	for mapId in pairs(d and d.instance or {}) do
		local inst = Cl.Instance(mapId)
		if inst and inst.name then
			out[#out + 1] = { id = mapId, name = inst.name, bosses = #(inst.encounters or {}) }
		end
	end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out
end

-- tools/data/eglink_pack.py loads this decoder alone to produce the six directories.
if not HarvestChecklist.Sources then
	local function BuildReverse(d)
		local index = {master={}, boss={}, asks={}, encounter={}, item={}, hidden={}}
		local function append(t,k,v)
			local a = t[k] or {}
			t[k], a[#a+1] = a, v
		end
		for npc, n in pairs(d.flight or {}) do index.master[tonumber(n)] = npc end
		for id, s in pairs(d.encounter or {}) do
			for _,npc in ipairs(ids(fields(s)[5])) do append(index.boss,npc,id) end
		end
		for q,s in pairs(d.quest or {}) do
			for r in (fields(s)[7] or ""):gmatch("[^;]+") do
				local id,n = r:match("^item,(%d+),?(%d*)")
				if id then append(index.asks,tonumber(id),{quest=q,amount=tonumber(n) or 1}) end
			end
		end
		for key,s in pairs(d.roll or {}) do
			local id = tonumber(tostring(key):match("^encounter:(%d+)|"))
			if id then append(index.encounter,id,key) end
			for it in (fields(s)[2] or ""):gmatch("(%d+),%d+,%d+") do append(index.item,tonumber(it),key) end
		end
		for inst,s in pairs(d.instance or {}) do
			local f = fields(s)
			for i,side in ipairs({"offers","takes"}) do
				for q,v in (f[i+2] or ""):gmatch("(%d+),(%d+)") do
					local id = tonumber(q)
					local h = index.hidden[id] or {offers={},takes={}}
					index.hidden[id] = h
					table.insert(h[side],{instance=inst,visits=tonumber(v)})
				end
			end
		end
		for _,t in ipairs({index.boss,index.encounter,index.item}) do
			for _,a in pairs(t) do table.sort(a) end
		end
		local function byInstance(a,b) return a.instance < b.instance end
		for _,h in pairs(index.hidden) do
			table.sort(h.offers,byInstance)
			table.sort(h.takes,byInstance)
		end
		for _,a in pairs(index.asks) do table.sort(a,function(x,y) return x.quest < y.quest end) end
		return index
	end
	return {BuildReverse=BuildReverse}
end

local EMPTY_REV = { boss = {}, asks = {}, encounter = {}, item = {}, hidden = {}, master = {} }
function Cl.Reverse()
	local c = Cl.Generation()
	if not Cl.eg then return EMPTY_REV end
	return c.reverse,c.reverseError
end
function Cl.BossEncounters(id) return (Cl.Reverse() or EMPTY_REV).boss[id] or {} end
function Cl.QuestsAsking(id) return (Cl.Reverse() or EMPTY_REV).asks[id] or {} end
function Cl.EncounterRolls(id) return (Cl.Reverse() or EMPTY_REV).encounter[id] or {} end
function Cl.ItemRolls(id) return (Cl.Reverse() or EMPTY_REV).item[id] or {} end
function Cl.HiddenQuest(id) return (Cl.Reverse() or EMPTY_REV).hidden[id] end

-- Quest turn-in payouts (EG Link's turn_ins quests/withLegacy) and cache reward factions:
-- { obs = { { idx, legacy, side, race, level, xp, money, maxLevel, xpDisabled, diplomat, repFrom,
--   sources, rep = { { faction, change, to, bonus } } } },
--   rewards = { { faction, tier, override, amount } }, build }
function Cl.TurnIn(questId)
	return cached("turnIn", questId, function(f)
		local obs, byIdx = {}, {}
		local function obsOf(idx)
			local o = byIdx[idx]
			if not o then
				o = { idx = idx, rep = {} }
				byIdx[idx] = o
				obs[#obs + 1] = o
			end
			return o
		end
		for r in (f[1] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local idx = num(p[1] or "")
			if idx then
				local o = obsOf(idx)
				o.legacy = p[2] == "1"
				o.side = p[3] ~= "" and p[3] or nil
				o.race = p[4] ~= "" and p[4] or nil
				o.level = num(p[5] or "")
				o.xp = num(p[6] or "")
				o.money = num(p[7] or "")
				o.maxLevel = p[8] == "1"
				o.xpDisabled = p[9] == "1"
				o.diplomat = num(p[10] or "")
				o.repFrom = p[11] == "e" and "event" or p[11] == "c" and "comparison" or nil
				o.sources = num(p[12] or "") or 0
			end
		end
		for r in (f[2] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local idx, fid = num(p[1] or ""), num(p[2] or "")
			if idx and fid then
				local o = obsOf(idx)
				o.rep[#o.rep + 1] = { faction = fid, change = num(p[3] or ""), to = num(p[4] or ""), bonus = num(p[5] or "") }
			end
		end
		local rewards = {}
		for r in (f[3] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local fid = num(p[1] or "")
			if fid then
				rewards[#rewards + 1] = { faction = fid, tier = num(p[2] or ""), override = num(p[3] or ""), amount = num(p[4] or "") }
			end
		end
		return { obs = obs, rewards = rewards, build = num(f[4] or "") }
	end)
end

-- Creature kill reputation and XP payouts (EG Link's creatures.rep and creatures.xp):
-- { rep = { { race, diplomat, faction, change, count } }, xp = { { charLevel, mobLevel, xp, count } }, build, sources }
function Cl.CreaturePay(npcId)
	return cached("creaturePay", npcId, function(f)
		local rep, xp = {}, {}
		for r in (f[1] or ""):gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local fid, chg, cnt = num(p[3] or ""), num(p[4] or ""), num(p[5] or "")
			if fid and chg and cnt then
				rep[#rep + 1] = { race = p[1] ~= "" and p[1] or nil, diplomat = num(p[2] or ""),
					faction = fid, change = chg, count = cnt }
			end
		end
		for cl, ml, xv, cnt in (f[2] or ""):gmatch("(%d+),(%d+),(%d+),(%d+)") do
			xp[#xp + 1] = { charLevel = tonumber(cl), mobLevel = tonumber(ml), xp = tonumber(xv), count = tonumber(cnt) }
		end
		return { rep = rep, xp = xp, build = num(f[3] or ""), sources = num(f[4] or "") }
	end)
end

-- Reverse index of quests and creatures paying reputation to factionId: { quests = { questId }, creatures = { npcId } }
function Cl.FactionRep(factionId)
	return cached("factionRep", factionId, function(f)
		return { quests = ids(f[1]), creatures = ids(f[2]) }
	end)
end

function Cl.Ids(kind, pace)
	local d, t = data(), dt()
	local out = {}
	for id in pairs(d and d[kind] or {}) do
		out[#out + 1] = id
		if pace then pace() end
	end
	if kind == "npc" then
		for id in pairs(t and t.mob or {}) do
			if not (d and d.npc[id]) then out[#out + 1] = id end
			if pace then pace() end
		end
	end
	return out
end

-- where a claim came from: the source's name, the build it was last recorded on and the file it was
-- read from at the pinned commit (dataset: "npcs", "vendors", "trainers", "loot", "quests.enUS"...)
function Cl.Source(build, dataset)
	local d = data()
	if not d then return nil end
	local b = build and d.builds[build]
	return { name = "Efficient Games", build = b,
		link = b and ("https://github.com/%s/blob/%s/data/%s/%s/%s.json"):format(d.repo, d.commit, d.product, b, dataset or "npcs")
			or ("https://github.com/%s/tree/%s"):format(d.repo, d.commit) }
end

function Cl.DropSource()
	local t = dt()
	if not t then return nil end
	return { name = "Forever Drop Tables", built = t.built, link = ("https://github.com/%s/blob/%s/data/shared.json"):format(t.repo, t.commit) }
end

function Cl.CREDITS()
	local d, t, out = data(), dt(), {}
	if d then
		out[#out + 1] = { name = "Efficient Games: EG Link output for World of Warcraft: Forever", line = d.credit, licence = "CC BY 4.0",
			link = ("https://github.com/%s/tree/%s"):format(d.repo, d.commit) }
	end
	if t then
		out[#out + 1] = { name = "Forever Drop Tables: players' drop counts on World of Warcraft: Forever", line = t.credit, licence = "CC BY-SA 4.0",
			link = ("https://github.com/%s/tree/%s"):format(t.repo, t.commit) }
		for _, i in ipairs(t.imports or {}) do
			out[#out + 1] = { name = "In Forever Drop Tables: " .. i.name, line = i.name .. ", imported by Forever Drop Tables", licence = i.licence,
				link = ("https://github.com/%s/blob/%s/LICENSE-DATA"):format(t.repo, t.commit) }
		end
	end
	out[#out+1] = Cl.BaselineSource()
	return out
end

-- the records parsed so far, by kind (a memory probe through the strip walks it)
function Cl.Stores() return Cl.Generation() end

return Cl
