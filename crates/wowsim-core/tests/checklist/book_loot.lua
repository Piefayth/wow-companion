local function model(id, times)
	local body = { kind = "drop", label = "Drops", times = times, coin = 18, worth = 78 + id, missing = 1, drops = {
		{ id = 101, n = math.floor(times * 0.44), each = 12, basis = "vendor" }, { id = 102, n = 1 } } }
	local skin = { kind = "skin", label = "Skinning", times = times - 1, coin = 0, worth = 62, missing = 0,
		drops = { { id = 103, n = times - 2, each = 3, basis = "vendor" } } }
	return { id = id, corpses = times, missing = 1, worth = body.worth + skin.worth, included = { skin }, sections = { body, skin } }
end
time = function() return NOW or 0 end
local function run(key, n, c, items) return { key = key, n = n, c = c, i = items } end
local haul = {
	session = { at = (NOW or 0) - 3600, k = 12, runs = { run("kill", 12, 380, { [101] = { n = 9, q = 31 }, [103] = { n = 4, q = 40 } }),
		run("gather", 3, 0, { [104] = { n = 3, q = 6 } }), run("fish", 0, 0, {}), run("open", 0, 0, {}) } },
	all = { k = 90, runs = { run("kill", 90, 2400, { [101] = { n = 40, q = 120 }, [102] = { n = 1, q = 1 } }),
		run("gather", 14, 0, { [104] = { n = 14, q = 30 } }), run("fish", 5, 0, { [105] = { n = 5, q = 5 } }), run("open", 1, 40, {}) } } }
WC.LootData = { LootSamples = function(item, npc)
	local samples = {}
	if npc then
		for i, section in ipairs(model(npc, 87).sections) do
			for _, d in ipairs(section.drops) do
				if not item or d.id == item then
					samples[#samples + 1] = { type = i == 1 and "drop" or "skin", npc = npc, item = d.id,
						drops = d.n, of = section.times, denominator = "windows" }
				end
			end
		end
	end
	return samples
end, Mob = function(id) return model(id, 87) end,
	FishAreas = function(map) if map == MAP then return { [14] = 3, [99] = 1 } end return {} end,
	Corpses = function() return { times = 87, items = { [101] = { n = math.floor(87 * 0.44), q = 40 }, [102] = { n = 1, q = 1 } } } end,
	GroupMob = function(id) if id % 2 == 0 then return model(id, 12) end end,
	Drops = function(items, per)
		local out, total, missing = {}, nil, 0
		for id, r in pairs(items) do
			local value = id ~= 102 and 7 * id * r.q / per or nil
			if value then total = (total or 0) + value else missing = missing + r.q end
			out[#out + 1] = { id = id, n = r.n, q = r.q, worth = value, basis = "vendor", each = value }
		end
		table.sort(out, function(a, b) return a.id < b.id end)
		return out, total, missing
	end,
	Haul = function(scope) return haul[scope] end,
	HaulHere = function(map) return run("here", 7, 20, { [101] = { n = 4, q = 9 }, [102] = { n = 1, q = 1 }, [103] = { n = 2, q = 2 },
		[104] = { n = 1, q = 1 }, [105] = { n = 1, q = 1 }, [106] = { n = 1, q = 1 }, [107] = { n = 1, q = 3 } }) end,
	Node = function(id) return { kind = "mine", n = 6, c = 0, i = { [104] = { n = 5, q = 9 } } } end }
local function reads(id)
	local out = {}
	for i = 1, 30 do
		if i ~= 12 then out[#out + 1] = { taken = (NOW or 0) - (31 - i) * 16 * 3600, low = i % 7 == 0 and 0 or 18000 + i * 300 + id, gone = i % 3 } end
	end
	return out
end
WC.Market = { LISTING = "([^,;]+),([^,;]+),([^,;]+)[^;]*", Home = function() return "Horde" end, Neutral = function() return "Neutral" end,
	Latest = function(h) return { taken = (NOW or 0) - 2400, items = { [101] = "20,370000,3;12,220000,4", [104] = "5,5000,2" } } end,
	Series = function(h, id) if h == "Horde" and (id == 101 or id == 104) then return reads(id) end return {} end,
	Lows = function(h, id, from)
		local out = {}
		if h == "Horde" and (id == 101 or id == 104) then
			for _, r in ipairs(reads(id)) do
				if r.taken >= (from or 0) and r.low > 0 then out[#out + 1] = r.low end
			end
		end
		return out
	end,
	Evidence = function(h, id) if id == 101 then return { perDay = 60 } end end,
	Archived = function() return {} end,
	HasItem = function(_, id) return id == 101 or id == 104 or id == 105 end,
	ItemIDs = function(items) local ids={} for id in pairs(items) do ids[#ids+1]=id end return ids end,
	Items = function() return { 101, 104, 105 } end }
C_Item.GetItemCount = function(id, bank) return id == 101 and (bank and 15 or 12) or id == 104 and 1 or 0 end
GetInventoryItemID = function(unit, slot) return unit == "player" and (slot == 1 and 101 or slot == 32 and 104) or nil end
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
C_Container.ContainerIDToInventoryID = function(bag) return 30 + bag end
C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end
C_Container.GetContainerItemID = function() return 101 end
