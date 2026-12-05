-- What other players recorded, as claims beside Harvest's own records (the player, 2026-12-04:
-- "sort it out into our data addons and integrate them, though the compendium still should
-- distinguish between seen/unseen, even if subtly"). Today one source: EG Link's Forever data, the
-- data addon Compendium_EGLink (tools/data/eglink_pack.py; Efficient Games, CC BY 4.0), read through
-- Sources.lua (S.EGLink). A record there is one string of tab-separated fields; it is parsed the
-- first time it is asked for and kept. No game calls (pure, as Book.lua's rules).
--
-- A claim is never a record of ours: Book.lua keeps it beside an entry (e.claims) and an entry
-- known from claims alone is "unseen" until Harvest records it. Every claim says where it came from
-- (Cl.Source): the source's name, the build it was last recorded on, how many players' files it
-- came from (at least: the same player may count again across builds), and the link to the file it
-- was read from at the pinned commit (the game cannot open a link; the words can be copied).
--
--   Cl.Has()            whether any source is loaded
--   Cl.Npc(id), Cl.Object(id), Cl.Quest(id), Cl.Vendor(id), Cl.Trainer(id), Cl.Loot(key), Cl.Flight(id)
--   Cl.Item(id)         who the records say sells it and what gave it: { vendors = { npc }, loot = { key } }
--   Cl.Routes(node)     the flights recorded from a node: { { to, cost = { [standing] = copper }, seconds,
--                       hops = { node, ... }, build, sources } }, by destination
--   Cl.Master(node)     the flight master recorded at a node (an NPC ID), nil when none was
--   Cl.Ids(kind)        every ID a kind holds ("npc", "object"), unsorted
--   Cl.Source(build, dataset)   { name, build, link } for a claim's build index
--   Cl.CREDITS()        the credit lines of every source loaded: { { name, line, link, licence } }
local Cl = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Claims = Cl

local function data() return HarvestChecklist.Sources.EGLink() end
function Cl.Has() return data() ~= nil end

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

local cache = { npc = {}, object = {}, quest = {}, vendor = {}, trainer = {}, loot = {}, item = {}, route = {} }
local function cached(kind, id, parse)
	local c = cache[kind][id]
	if c ~= nil then return c or nil end
	local d = data()
	local s = d and d[kind] and d[kind][id]
	c = s and parse(fields(s)) or false
	cache[kind][id] = c
	return c or nil
end

function Cl.Npc(id)
	return cached("npc", id, function(f)
		local react = {}
		for side, r in (f[17] or ""):gmatch("(%a)(%d+)") do react[side] = tonumber(r) end
		local class = num(f[6])
		return { name = f[1] ~= "" and f[1] or nil, title = f[2] ~= "" and f[2] or nil, side = f[3] ~= "" and f[3] or nil,
			lo = num(f[4]), hi = num(f[5]), class = class and CLASS[class] or (f[6] ~= "" and f[6] or nil), ctype = num(f[7]),
			windows = set(f[8]), points = points(f[9]), offers = set(f[10]), takes = set(f[11]),
			repairs = f[12] == "1" and true or (f[12] == "0" and false or nil), trainerType = num(f[13]),
			build = num(f[14]), sources = num(f[15]), died = points(f[16] or ""), react = react }
	end)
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

-- a quest: its title, levels, zone, the quest after it and those before it, its objectives ({ kind
-- ("monster", "item", "object", ...), id, amount }), rewards (money, items, choices), who gives and
-- who takes it (the records' NPCs and objects), the sides it is for
function Cl.Quest(id)
	return cached("quest", id, function(f)
		local obj = {}
		for kind, oid, amount in (f[7] or ""):gmatch("([^,;]*),([^,;]*),([^,;]*)") do
			obj[#obj + 1] = { kind = kind, id = tonumber(oid), amount = tonumber(amount) }
		end
		local prev = {}
		for q in (f[16] or ""):gmatch("%d+") do prev[#prev + 1] = tonumber(q) end
		return { title = f[1] ~= "" and f[1] or nil, level = num(f[2]), minLevel = num(f[3]), zone = num(f[4]),
			next = num(f[5]), objectives = obj, money = num(f[8]), items = counted(f[10]), choices = counted(f[11]),
			side = f[12], build = num(f[13]), givers = things(f[14]), enders = things(f[15]), prev = prev }
	end)
end

function Cl.Item(id)
	return cached("item", id, function(f)
		local vendors, loot = {}, {}
		for n in (f[1] or ""):gmatch("%d+") do vendors[#vendors + 1] = tonumber(n) end
		for key in (f[2] or ""):gmatch("[^;]+") do loot[#loot + 1] = key end
		return { vendors = vendors, loot = loot }
	end)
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

local masters -- node -> NPC, made once from the masters recorded
function Cl.Master(node)
	if not masters then
		masters = {}
		local d = data()
		for npc, n in pairs(d and d.flight or {}) do masters[tonumber(n)] = npc end
	end
	return masters[node]
end

-- a ware: { item | currency | spell, stack, limited, stockMax, cost = { [standing 4..8] = copper }, extra }
function Cl.Vendor(id)
	return cached("vendor", id, function(f)
		local rows = {}
		for r in f[1]:gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local kind, n = p[1]:match("^(%a)(%d+)$")
			local w = { stack = num(p[2]) or 1, limited = p[3] == "1", stockMax = num(p[4] or ""), cost = {}, extra = p[6] ~= "" and p[6] or nil }
			if kind == "i" then w.item = tonumber(n) elseif kind == "c" then w.currency = tonumber(n) else w.spell = tonumber(n) end
			local st = 4
			for c in ((p[5] or "") .. "/"):gmatch("([^/]*)/") do
				w.cost[st] = num(c)
				st = st + 1
			end
			rows[#rows + 1] = w
		end
		return { rows = rows, build = num(f[2]), sources = num(f[3]) }
	end)
end

-- a lesson: { spell, level, skill, rank, cost = { [standing] = copper } }
function Cl.Trainer(id)
	return cached("trainer", id, function(f)
		local rows = {}
		for r in f[1]:gmatch("[^;]+") do
			local p = {}
			for v in (r .. ","):gmatch("([^,]*),") do p[#p + 1] = v end
			local w = { spell = num(p[1]), level = num(p[2]), skill = num(p[3]), rank = num(p[4]), cost = {} }
			local st = 4
			for c in ((p[5] or "") .. "/"):gmatch("([^/]*)/") do
				w.cost[st] = num(c)
				st = st + 1
			end
			rows[#rows + 1] = w
		end
		return { rows = rows, build = num(f[2]), sources = num(f[3]) }
	end)
end

-- a loot source by EG Link's key ("npc:ID" a corpse, "npc:ID|spell:ID" skinning, "object:ID|spell:ID",
-- "item:ID" a container, "|quest", "|group" and talent ranks after): { deaths, empty, unknown,
-- windows, items = { { item, drops, quantity } }, build, sources }
function Cl.Loot(key)
	return cached("loot", key, function(f)
		local deaths, empty, unknown, windows = f[1]:match("^(%d+),(%d+),(%d+),(%d+)$")
		local items = {}
		for it, d, q in (f[2] or ""):gmatch("(%d+),(%d+),(%d+)") do
			items[#items + 1] = { item = tonumber(it), drops = tonumber(d), quantity = tonumber(q) }
		end
		return { deaths = tonumber(deaths) or 0, empty = tonumber(empty) or 0, unknown = tonumber(unknown) or 0,
			windows = tonumber(windows) or 0, items = items, build = num(f[3]), sources = num(f[4]) }
	end)
end

function Cl.Flight(id)
	local d = data()
	return d and d.flight[id] and tonumber(d.flight[id]) or nil
end

function Cl.Ids(kind)
	local d = data()
	local out = {}
	for id in pairs(d and d[kind] or {}) do out[#out + 1] = id end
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

function Cl.CREDITS()
	local d = data()
	if not d then return {} end
	return { { name = "Efficient Games: EG Link output for World of Warcraft: Forever", line = d.credit, licence = "CC BY 4.0",
		link = ("https://github.com/%s/tree/%s"):format(d.repo, d.commit) } }
end

-- the records parsed so far, by kind (a memory probe through the strip walks it)
function Cl.Stores() return cache end

return Cl
