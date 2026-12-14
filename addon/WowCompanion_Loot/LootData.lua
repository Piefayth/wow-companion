-- Coin is observed. Item values are projections at the Horde house, never receipts.
local D = {}
WC.LootData = D
local SOURCES = { { "skin", "Skinning", 393 }, { "herb", "Herbalism", 182 }, { "mine", "Mining", 186 } }
local cache = {}

-- The same tally backs the cached loot pages and the Compendium's source rows.
D.revision = 0
function D.Changed()
	wipe(cache)
	D.revision = D.revision + 1
end

local function cached(key, make)
	local v = cache[key]
	if v == nil then
		v = make()
		if not (v and v.pendingSkills) then cache[key] = v end
	end
	return v
end

local prices = WC.Module("LootPrices")
prices:On("MARKET_SCAN", D.Changed)
prices:Event("ITEM_DATA_LOAD_RESULT", D.Changed)
prices:Event("SKILL_LINES_CHANGED", D.Changed)

function D.Price(item)
	local p, value, house, at, basis = WC.Use("price")
	if p and p.valuation then value, house, at, basis = p.valuation(item, "Horde") end
	if basis == "Thin" then value = nil end
	local net = value and value * (1 - WC.House.Cut(house))
	local sell = select(11, C_Item.GetItemInfo(item))
	if sell and sell > 0 and (not net or sell >= net) then return sell, "vendor" end
	if net and net > 0 then return net, house, at end
end

function D.Drops(items, per)
	local out, total, missing = {}, nil, 0
	for id, r in pairs(items or {}) do
		local price, basis, at = D.Price(id)
		local amount = price and r.q * price
		if not price then missing = missing + r.q end
		if amount and per > 0 then total = (total or 0) + amount / per end
		out[#out + 1] = { id = id, n = r.n, q = r.q, basis = basis, at = at,
			worth = amount and per > 0 and amount / per or nil, each = amount and r.n > 0 and amount / r.n or nil }
	end
	table.sort(out, function(a, b)
		if a.worth ~= b.worth then return b.worth == nil or a.worth ~= nil and a.worth > b.worth end
		return a.id < b.id
	end)
	return out, total, missing
end

local function section(kind, label, tally, times)
	local drops, worth, missing = D.Drops(tally.i, times)
	local coin = times > 0 and (tally.c or 0) / times or nil
	if coin and (coin > 0 or missing == 0) then worth = coin + (worth or 0) end
	return { kind = kind, label = label, times = times, coin = coin, drops = drops, worth = worth, missing = missing }
end

function D.Opening(id)
	local rec = WowCompanionLootDB and WowCompanionLootDB.containers and WowCompanionLootDB.containers[id]
	if not rec or rec.n <= 0 then return end
	local s = section("open", "Opened", rec, rec.n)
	local mixed = rec.mixed or 0
	local basis = ("%d opened, %d unpriced"):format(rec.n, s.missing)
	if mixed > 0 then basis = basis .. (", %d with unknown contents"):format(mixed) end
	return (mixed == 0 or s.worth and s.worth > 0) and s.worth or nil, basis, s.missing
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
	local body = section("drop", "Drops", m, corpses)
	e.sections, e.included = { body }, {}
	e.worth, e.missing = body.worth, body.missing
	-- One resolved kill followed by one gather per learned profession with a sample.
	-- Each mean uses its own trials; rank splits below are not extra gathers.
	local skills, complete
	for _, source in ipairs(SOURCES) do
		local g = m.g and m.g[source[1]]
		if g and g.n > 0 then
			local s = section(source[1], source[2], g, g.n)
			e.sections[#e.sections + 1] = s
			if not skills then
				skills, complete = WC.Professions()
				e.pendingSkills = not complete
			end
			for _, p in ipairs(skills) do
				if p.line == source[3] then
					e.included[#e.included + 1] = s
					if s.worth then e.worth = (e.worth or 0) + s.worth end
					e.missing = e.missing + s.missing
					break
				end
			end
			-- its share at each Bountiful Harvest rank, when there is more than one
			-- (what came before ranks were recorded counts as one)
			local groups, ranked = 0, 0
			for _, t in pairs(g.r or {}) do groups, ranked = groups + 1, ranked + t.n end
			if ranked < g.n then groups = groups + 1 end
			if groups > 1 then
				for rank, t in pairs(g.r) do
					local r = section(source[1] .. rank, ("%s, Bountiful Harvest %d"):format(source[2], rank), t, t.n)
					r.apart = true
					e.sections[#e.sections + 1] = r
				end
			end
		end
	end
	local quest = {}
	for name, of in pairs(m.w or {}) do
		local r = m.q and m.q[name]
		if r and of > 0 then
			quest[#quest + 1] = { id = r.id, n = r.n, q = r.q, of = of, needed = name }
		end
	end
	if #quest > 0 then
		table.sort(quest, function(a, b) return a.id < b.id end)
		e.sections[#e.sections + 1] = { kind = "quest", label = "While a quest needed it", drops = quest }
	end
	if m.g and m.g.pick then
		local s = section("pick", "Pickpocketed", m.g.pick, m.g.pick.n)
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
D.RUNS = { "kill", "skin", "herb", "mine", "pick", "party:kill", "party:skin", "party:herb",
	"party:mine", "party:pick", "gather", "fish", "open" }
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
		for i, of in ipairs({ d.mobs or {}, d.party or {} }) do
			local prefix = i == 1 and "" or "party:"
			for _, m in pairs(of) do
				out.k = out.k + (m.k or 0)
				merge(by[prefix .. "kill"], m)
				for kind, g in pairs(m.g or {}) do merge(by[prefix .. kind], g) end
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
