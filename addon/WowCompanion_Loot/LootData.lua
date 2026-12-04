-- The loot record read for showing (WC.LootData, for the Loot tab and the
-- tooltips): what a creature, node or session is worth, and what Polestar's
-- database says about things the player has not looted (called, never copied).
-- A kill's loot is over its corpses with a known result; skinning, herbs,
-- ore and pickpocketing each over its own windows, since any corpse of a
-- creature gives them (another player's kill too, which has no loot result);
-- a creature's total is its loot plus each gathering; pickpocketing, and a
-- gathering's shares by Bountiful Harvest rank, are apart, as are quest items,
-- each over the corpses seen while a quest needed it. Prices are the price
-- provider's auction price (the player's own scans) after a faction house's cut,
-- or the vendor's when that pays more; a container is worth at least what
-- opening it gives on average (D.Opening).

local D = {}
WC.LootData = D

local HOME_CUT = 0.05
D.HOME_CUT = HOME_CUT
local SOURCES = { { "skin", "Skinning" }, { "herb", "Herbalism" }, { "mine", "Mining" } }
local cache = {}

-- the record changed (Loot.lua, at each of Harvest's records)
function D.Changed() wipe(cache) end

local function cached(key, make)
	local v = cache[key]
	if v == nil then v = make() cache[key] = v end
	return v
end

function D.Money(copper)
	return C_CurrencyInfo.GetCoinTextureString(math.floor(copper + 0.5))
end

-- What a sealed writ opens into: one Craftsman's Writ of its tier, at random.
-- The client's own tables say which writ is which tier (each one's name
-- description: Journeyman, Expert, Artisan), and each tier is one run of item
-- ids (tools/gamedata.py, build 71091). Every order of the tier is counted
-- alike: the server's odds are not in the client.
local POOLS = { [262888] = { 264011, 264055 }, [262889] = { 264056, 264115 }, [262890] = { 264116, 264160 } }

-- What one opening of a container is worth on average, and what that rests
-- on: a sealed writ by its tier's orders ("orders", how many have an auction
-- price, of how many), anything else by what the player's own openings gave
-- ("opened", times). Nil when nothing is known, or while it is being priced
-- (one inside itself).
local opening = {}
function D.Opening(id)
	if opening[id] then return nil end
	local pool, rec = POOLS[id], WowCompanionLootDB and WowCompanionLootDB.containers and WowCompanionLootDB.containers[id]
	if not pool and not (rec and rec.n > 0) then return nil end
	opening[id] = true
	local p = WC.Use("price")
	local worth, priced, of = 0, 0, 0
	local basis
	if pool then
		for item = pool[1], pool[2] do
			worth, of = worth + D.Price(item), of + 1
			if p and p.auction and p.auction(item) then priced = priced + 1 end
		end
		worth = worth / of
		basis = ("%d orders, %d priced"):format(of, priced)
	else
		worth, of = rec.c or 0, rec.n
		for item, r in pairs(rec.i) do worth = worth + r.q * D.Price(item) end
		worth = worth / of
		basis = ("%d opened"):format(of)
	end
	opening[id] = nil
	return worth, basis
end

function D.Price(id)
	return cached("p" .. id, function()
		local p = WC.Use("price")
		local auction = p and p.auction and p.auction(id)
		local sell = select(11, C_Item.GetItemInfo(id))
		return math.max(auction and auction * (1 - HOME_CUT) or 0, sell or 0, (D.Opening(id)) or 0)
	end)
end

-- when a time was: "today", "yesterday", else "Nov 26"
function D.Day(t)
	local day = function(x) return date("%Y%m%d", x) end
	if day(t) == day(time()) then return "today" end
	if day(t) == day(time() - 86400) then return "yesterday" end
	return (date("%b %d", t):gsub(" 0", " "))
end

function D.ZoneName(map)
	local info = map and map > 0 and C_Map.GetMapInfo(map)
	return info and info.name or "Unknown place"
end

-- { id, n, q, worth, each } best first: worth is the drops' share over `per` (what they add to
-- a kill), each what one drop is worth (its average stack), which is what a drop's row shows
function D.Drops(items, per)
	local out, total = {}, 0
	for id, r in pairs(items or {}) do
		local worth = r.q * D.Price(id) / per
		total = total + worth
		out[#out + 1] = { id = id, n = r.n, q = r.q, worth = worth, each = r.n > 0 and r.q / r.n * D.Price(id) or 0 }
	end
	table.sort(out, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		return a.id < b.id
	end)
	return out, total
end

local function section(label, tally, corpses)
	local drops, worth = D.Drops(tally.i, corpses)
	local coin = (tally.c or 0) / corpses
	return { label = label, times = tally.n, coin = coin, drops = drops, worth = coin + worth }
end

-- a creature's name from Polestar's database: the record keeps none of its own
function D.NpcName(id)
	local C = D.Codex()
	local r = C and C.Npc(id)
	return r and r.name
end

local function model(id, m)
	local corpses = m.n + m.e
	local e = { id = id, m = m, name = D.NpcName(id) or ("Creature " .. id), kills = m.k, last = m.l, corpses = corpses }
	local body = section("Corpses", m, corpses)
	body.times = corpses
	e.sections = { body }
	e.worth = body.worth
	for _, source in ipairs(SOURCES) do
		local g = m.g and m.g[source[1]]
		if g then
			local s = section(source[2], g, g.n)
			e.sections[#e.sections + 1] = s
			e.worth = e.worth + s.worth
			-- its share at each Bountiful Harvest rank, when there is more than one
			-- (what came before ranks were recorded counts as one)
			local groups, ranked = 0, 0
			for _, t in pairs(g.r or {}) do groups, ranked = groups + 1, ranked + t.n end
			if ranked < g.n then groups = groups + 1 end
			if groups > 1 then
				for rank, t in pairs(g.r) do
					local r = section(("%s, Bountiful Harvest %d"):format(source[2], rank), t, t.n)
					r.apart = true
					e.sections[#e.sections + 1] = r
				end
			end
		end
	end
	-- a quest item while a quest needed it: each over the corpses then (without the
	-- quest, it is an ordinary drop)
	-- (apart from the creature's worth: while a quest needs it, it goes to the quest)
	local quest, questWorth = {}, 0
	for name, of in pairs(m.w or {}) do
		local r = m.q and m.q[name]
		if r then
			local worth = r.q * D.Price(r.id) / of
			questWorth = questWorth + worth
			quest[#quest + 1] = { id = r.id, n = r.n, q = r.q, of = of, worth = worth,
				each = r.n > 0 and r.q / r.n * D.Price(r.id) or 0 }
		end
	end
	if #quest > 0 then
		table.sort(quest, function(a, b) return a.n / a.of > b.n / b.of end)
		e.sections[#e.sections + 1] = { label = "While a quest needed it", coin = 0, drops = quest, worth = questWorth, apart = true }
	end
	if m.g and m.g.pick then
		local s = section("Pickpocket", m.g.pick, m.g.pick.n)
		s.apart = true
		e.sections[#e.sections + 1] = s
	end
	return e
end

-- every creature with a corpse on record, best a kill first
function D.Mobs()
	return cached("mobs", function()
		local out = {}
		for id, m in pairs(WowCompanionLootDB and WowCompanionLootDB.mobs or {}) do
			if m.n + m.e > 0 then out[#out + 1] = model(id, m) end
		end
		table.sort(out, function(a, b)
			if a.worth ~= b.worth then return a.worth > b.worth end
			return a.id < b.id
		end)
		return out
	end)
end

function D.Mob(id)
	return cached("byMob", function()
		local by = {}
		for _, e in ipairs(D.Mobs()) do by[e.id] = e end
		return by
	end)[id]
end
-- the same creature's kills and corpses in a group (Loot.lua's party), apart: what a group's
-- corpse holds for us is not what a lone kill's holds; nil with none
function D.GroupMob(id)
	return cached("groupMob", function()
		local by = {}
		for mid, m in pairs(WowCompanionLootDB and WowCompanionLootDB.party or {}) do
			if m.n + m.e > 0 then by[mid] = model(mid, m) end
		end
		return by
	end)[id]
end

-- itemID -> { { mob = e, n, of }, ... } most often first
function D.Sources()
	return cached("sources", function()
		local by = {}
		local function add(id, e, n, of)
			by[id] = by[id] or {}
			table.insert(by[id], { mob = e, n = n, of = of })
		end
		for _, e in ipairs(D.Mobs()) do
			for _, s in ipairs(e.sections) do
				for _, d in ipairs(s.drops) do add(d.id, e, d.n, d.of or s.times) end
			end
		end
		for _, list in pairs(by) do
			table.sort(list, function(a, b) return a.n / a.of > b.n / b.of end)
		end
		return by
	end)
end

-- Polestar's database, nil without it
function D.Codex()
	local C = Polestar and Polestar.Codex
	if C and C.Load() then return C end
end

-- the kinds of material (trade goods' subclasses) and their items
D.MATERIALS = { { 5, "Cloth" }, { 6, "Leather" }, { 7, "Metal & Stone" }, { 9, "Herbs" },
	{ 8, "Cooking" }, { 10, "Elemental" }, { 12, "Enchanting" } }
function D.MaterialIDs()
	return cached("materials", function()
		local by = {}
		local C = D.Codex()
		if C then
			C.Each("item", function(id, _, _, status)
				if status then return end
				local _, _, _, _, _, class, sub = C_Item.GetItemInfoInstant(id)
				if class == 7 then
					by[sub] = by[sub] or {}
					table.insert(by[sub], id)
				end
			end)
		end
		return by
	end)
end

-- npcID -> { { id, chance }, ... }: the materials each creature drops
local function materialDrops()
	return cached("npcMaterials", function()
		local by = {}
		local C = D.Codex()
		if not C then return by end
		for _, ids in pairs(D.MaterialIDs()) do
			for _, id in ipairs(ids) do
				local item = C.Item(id)
				for _, s in ipairs(item and item.sources or {}) do
					if s.type == "drop" and s.npc and s.chance and not s.instance then
						by[s.npc] = by[s.npc] or {}
						table.insert(by[s.npc], { id = id, chance = s.chance })
					end
				end
			end
		end
		return by
	end)
end

-- Creatures around a level by what their materials should bring a kill, from
-- the database's drop chances: open world, not elite, not of the player's side.
D.GRIND_BAND = 3
D.GRIND_SHOWN = 50
function D.Grind(level)
	return cached("grind" .. level, function()
		local out = {}
		local C = D.Codex()
		if not C then return out end
		local side = (UnitFactionGroup("player") or ""):sub(1, 1)
		for npc, drops in pairs(materialDrops()) do
			local r = C.Npc(npc)
			if r and r.level and r.spawns and #r.spawns > 0 and not r.instance
				and not (r.elite or r.boss or r.rare)
				and not (r.faction and r.faction:find(side, 1, true))
				and (r.levelMax or r.level) >= level - D.GRIND_BAND and r.level <= level + D.GRIND_BAND then
				local worth = 0
				for _, d in ipairs(drops) do worth = worth + d.chance / 100 * D.Price(d.id) end
				out[#out + 1] = { id = npc, npc = r, drops = drops, worth = worth }
			end
		end
		table.sort(out, function(a, b)
			if a.worth ~= b.worth then return a.worth > b.worth end
			return a.id < b.id
		end)
		for i = #out, D.GRIND_SHOWN + 1, -1 do out[i] = nil end
		return out
	end)
end

function D.NewSession()
	WowCompanionLootDB.session = { at = time(), k = 0, n = 0, c = 0, i = {} }
	D.Changed()
end
