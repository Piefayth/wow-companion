-- Coin is observed. Item values are projections at the player's home house, never receipts.
local L = WC.Loot
local D = {}
WC.LootData = D
local SOURCES = { { "skin", "Skinning", 393 }, { "herb", "Herbalism", 182 }, { "mine", "Mining", 186 } }
local cache, samples, indexed = {}, {}
local function revalue() wipe(cache) end

-- The same tally backs the cached loot pages and the Compendium's source rows.
D.revision = 0
function D.Changed()
	revalue()
	wipe(samples)
	indexed = nil
	D.revision = D.revision + 1
end
L.OnChanged(D.Changed)

local function cached(key, make)
	local v = cache[key]
	if v == nil then
		v = make()
		if not (v and v.pendingSkills) then cache[key] = v end
	end
	return v
end

local prices = WC.Module("LootPrices")
prices:On("MARKET_SCAN", revalue)
prices:Event("ITEM_DATA_LOAD_RESULT", revalue)
prices:Event("SKILL_LINES_CHANGED", revalue)

function D.Price(item)
	local p, value, house, at, basis = WC.Use("price")
	if p and p.valuation then value, house, at, basis = p.valuation(item) end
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
	local rec = L.Container(id)
	if not rec then return end
	local s = section("open", "Opened", rec, rec.n)
	local mixed = rec.mixed or 0
	local basis = ("%d opened, %d unpriced"):format(rec.n, s.missing)
	if mixed > 0 then basis = basis .. (", %d with unknown contents"):format(mixed) end
	return (mixed == 0 or s.worth and s.worth > 0) and s.worth or nil, basis, s.missing
end

D.NpcName = L.NpcName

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

-- one creature's tally (solo or grouped), priced and cached on demand until the record changes
local function mobOf(group, id)
	local v = cached((group and "party" or "mobs") .. id, function()
		local m = L.Mob(id, group)
		return m and model(id, m) or false
	end)
	return v or nil
end
function D.Mob(id) return mobOf(false, id) end
function D.GroupMob(id) return mobOf(true, id) end
D.Corpses = L.Corpses
D.LootSamples = L.Samples
D.FishAreas = L.FishAreas
D.Node = L.Node
D.RUNS = L.RUNS

-- Rank and map breakdowns describe the same trials. Fishing has only map totals.
local function collect(item, pace)
	local byItem = {}
	L.EachSample(item, nil, function(row)
		if row.harvest or row.map and row.type ~= "fish" or not row.of or row.of <= 0 or row.drops <= 0 then return end
		local list = byItem[row.item] or {}
		byItem[row.item], list[#list + 1] = list, row
	end, pace)
	return byItem
end
function D.EachItem(visit, pace)
	local revision = D.revision
	local items = collect(nil, pace)
	for id in pairs(items) do visit(id); pace() end
	if revision == D.revision then samples, indexed = items, true end
end
function D.ItemSamples(item)
	if not samples[item] then samples[item] = not indexed and collect(item)[item] or {} end
	return samples[item]
end

function D.Haul(scope)
	return cached("haul" .. scope, function() return L.Haul(scope) end)
end

function D.HaulHere(map)
	return cached("here" .. map, function() return L.HaulHere(map) end)
end
