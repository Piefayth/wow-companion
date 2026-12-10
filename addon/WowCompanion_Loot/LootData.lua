-- The loot record read for showing (WC.LootData, for the Compendium's pages and the
-- tooltips): what a creature, node or session is worth (D.Haul: what the session or
-- all time gave, by what gave it).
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

-- The same tally backs the cached loot pages and the Compendium's source rows.
D.revision = 0
function D.Changed()
	wipe(cache)
	D.revision = D.revision + 1
end

local function cached(key, make)
	local v = cache[key]
	if v == nil then v = make() cache[key] = v end
	return v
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

-- a creature's name (the record keeps none of its own): the game's, else other players' record of
-- it, through the itemSource capability (the Compendium's, when it is loaded); nil without one
function D.NpcName(id)
	local src = WC.Has("itemSource", "npcName") and WC.Use("itemSource")
	return src and src.npcName(id) or nil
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

-- one creature's tally of a table of them (Loot.lua's mobs, or party: a group's kills apart), its
-- model made for it alone and kept until the record changes; nil with no corpse on record (every
-- creature's made at a first ask, and again at each record, was a 70 ms frame of the Compendium's
-- index as the journal read ended, tools/load_all.py, 2026-12-05)
local function mobOf(of, id)
	local v = cached(of .. id, function()
		local m = WowCompanionLootDB and WowCompanionLootDB[of] and WowCompanionLootDB[of][id]
		return m and m.n + m.e > 0 and model(id, m) or false
	end)
	return v or nil
end
function D.Mob(id) return mobOf("mobs", id) end
-- a creature's corpses as the record holds them, nothing priced: { times (its corpses with a known
-- result), items = { [itemID] = { n corpses with it, q all of it } } }; nil with none. For what reads
-- which items and how often and not their worth (a search's words, who drops an item): its model
-- prices every drop, the first time each, and a creature's commodities' listings took a 75 ms frame
-- of the Compendium's index (tools/load_all.py, 2026-12-05)
function D.Corpses(id)
	local m = WowCompanionLootDB and WowCompanionLootDB.mobs and WowCompanionLootDB.mobs[id]
	if not (m and m.n + m.e > 0) then return nil end
	return { times = m.n + m.e, items = m.i or {} }
end
-- Read unpriced counts in either direction. Each sample keeps its own conditions and denominator.
function D.LootSamples(item, npc)
	local d, out = WowCompanionLootDB or {}, {}
	local function found(id, r, kind, side, src, of, denominator, group, map, rank, needed)
		if r then out[#out + 1] = { item = id, type = kind, [side] = src, of = of, denominator = denominator,
			group = group, map = map, harvest = rank, needed = needed, drops = r.n, quantity = r.q, source = "Harvest" } end
	end
	local function tally(items, ...)
		if not items then return end
		if item then found(item, items[item], ...)
		else for id, r in pairs(items) do found(id, r, ...) end end
	end
	local function window(t, kind, side, src, map, group)
		tally(t.i, kind, side, src, t.n, "windows", group, map)
		for rank, v in pairs(t.r or {}) do tally(v.i, kind, side, src, v.n, "windows", group, map, rank) end
	end
	local function mob(id, m, group)
		if not m then return end
		tally(m.i, "drop", "npc", id, m.n + m.e, "resolved corpses", group)
		for name, r in pairs(m.q or {}) do
			if r.id and (not item or r.id == item) then
				found(r.id, r, "drop", "npc", id, m.w[name], "eligible corpses", group, nil, nil, name)
			end
		end
		for kind, t in pairs(m.g or {}) do window(t, kind, "npc", id, nil, group) end
		for map, kinds in pairs(m.z or {}) do
			for kind, t in pairs(kinds) do window(t, kind == "loot" and "drop" or kind, "npc", id, map, group) end
		end
	end
	for _, bucket in ipairs({ "mobs", "party" }) do
		local mobs = d[bucket] or {}
		if npc then mob(npc, mobs[npc], bucket == "party")
		else for id, m in pairs(mobs) do mob(id, m, bucket == "party") end end
	end
	if npc then return out end
	for id, t in pairs(d.nodes or {}) do window(t, t.kind == "object" and "open" or t.kind, "object", id) end
	for id, t in pairs(d.containers or {}) do window(t, "inside", "container", id) end
	for map, objects in pairs(d.fish or {}) do
		for id, t in pairs(objects) do window(t, "fish", "object", id, map) end
	end
	return out
end
-- the creatures whose tallies hold an item at all (their corpses, a gathering, pickpocketing, a quest's
-- while one needed it), by ID, nothing made or priced; kept until the record changes (who gives an
-- item was looked for in every creature's model, each made and priced: most of an item's page in the
-- Compendium, 2026-12-09)
function D.Givers(item)
	return cached("givers" .. item, function()
		local out = {}
		for id, m in pairs(WowCompanionLootDB and WowCompanionLootDB.mobs or {}) do
			local live = m.n + m.e > 0
			local has = live and m.i ~= nil and m.i[item] ~= nil
			for _, g in pairs(live and not has and m.g or {}) do
				if g.i and g.i[item] then has = true break end
			end
			for _, r in pairs(live and not has and m.q or {}) do
				if r.id == item then has = true break end
			end
			if has then out[#out + 1] = id end
		end
		table.sort(out)
		return out
	end)
end
-- the same creature's kills and corpses in a group (Loot.lua's party), apart: what a group's
-- corpse holds for us is not what a lone kill's holds; nil with none
function D.GroupMob(id) return mobOf("party", id) end

-- What play gave, by what gave it (the Compendium's Haul): scope "session" (since the login,
-- Loot.lua's session runs) or "all" (every tally kept: creatures' corpses and gatherings, a group's
-- too, objects, fishing, containers). { runs = { { key, n windows, c copper, i = items } }, at
-- (the session's start), k kills }. Items as Loot.lua keeps them: [id] = { n, q }.
D.RUNS = { "kill", "gather", "fish", "open" }
local function merge(into, tally)
	into.n, into.c = into.n + (tally.n or 0), into.c + (tally.c or 0)
	for id, r in pairs(tally.i or {}) do
		local to = into.i[id]
		if not to then to = { n = 0, q = 0 } into.i[id] = to end
		to.n, to.q = to.n + r.n, to.q + r.q
	end
end
local function run(key) return { key = key, n = 0, c = 0, i = {} } end
function D.Haul(scope)
	return cached("haul" .. scope, function()
		local d = WowCompanionLootDB or {}
		local out = { runs = {}, k = 0 }
		local by = {}
		for _, key in ipairs(D.RUNS) do by[key] = run(key) out.runs[#out.runs + 1] = by[key] end
		if scope == "session" then
			local s = d.session or {}
			out.at, out.k = s.at, s.k or 0
			for key, t in pairs(s.g or {}) do if by[key] then merge(by[key], t) end end
			return out
		end
		for _, of in ipairs({ d.mobs or {}, d.party or {} }) do
			for _, m in pairs(of) do
				out.k = out.k + (m.k or 0)
				merge(by.kill, m)
				for _, g in pairs(m.g or {}) do merge(by.kill, g) end
			end
		end
		for _, o in pairs(d.nodes or {}) do merge(by.gather, o) end
		for _, sources in pairs(d.fish or {}) do
			for _, t in pairs(sources) do merge(by.fish, t) end
		end
		for _, t in pairs(d.containers or {}) do merge(by.open, t) end
		return out
	end)
end

-- What kills and fishing gave on one map (creatures' tallies by zone, a group's too, and the
-- fishing there): a run as D.Haul's; objects keep no tally by map, so they are not in it
function D.HaulHere(map)
	return cached("here" .. map, function()
		local d = WowCompanionLootDB or {}
		local out = run("here")
		for _, of in ipairs({ d.mobs or {}, d.party or {} }) do
			for _, m in pairs(of) do
				for _, t in pairs(m.z and m.z[map] or {}) do merge(out, t) end
			end
		end
		for _, t in pairs(d.fish and d.fish[map] or {}) do merge(out, t) end
		return out
	end)
end

-- the catches on one map by each area the game named where the line was cast: { [areaID] = n }
function D.FishAreas(map)
	local out = {}
	for area, t in pairs(WowCompanionLootDB and WowCompanionLootDB.fishAreas and WowCompanionLootDB.fishAreas[map] or {}) do out[area] = t.n end
	return out
end
-- an object's tally (a node, a chest), nil with none: { kind, n openings, c, i }
function D.Node(id)
	local o = WowCompanionLootDB and WowCompanionLootDB.nodes and WowCompanionLootDB.nodes[id]
	if o and (o.n or 0) > 0 then return o end
end
