local function seedMarket()
	WowCompanionMarketDB = WowCompanionMarketDB or {}
	local now = GetServerTime()
	local itemPrices = {
		[8170]  = { base = 1435, spread = 420, vol = 1800 },
		[14047] = { base = 1190, spread = 240, vol = 2200 },
		[13468] = { base = 885000, spread = 95000, vol = 18 },
		[13452] = { base = 48000, spread = 6500, vol = 120 },
		[13444] = { base = 24500, spread = 3200, vol = 240 },
		[10620] = { base = 4200, spread = 600, vol = 600 },
		[12363] = { base = 485000, spread = 45000, vol = 24 },
		[15417] = { base = 85000, spread = 12000, vol = 45 },
	}
	local times, histItems, latestItems = {}, {}, {}
	local nScans = 44
	for s = nScans, 0, -1 do
		local st = now - s * 14400 - 2040
		times[#times + 1] = st
	end
	for id, spec in pairs(itemPrices) do
		local recs = {}
		for idx, st in ipairs(times) do
			local wave = math.sin(idx * 0.43 + id * 0.1) * spec.spread + math.cos(idx * 0.19) * (spec.spread * 0.35)
			local low = math.max(100, math.floor(spec.base + wave))
			local stock = math.max(5, math.floor(spec.vol * (0.7 + 0.4 * math.abs(math.cos(idx * 0.3 + id)))))
			local gone = math.max(1, math.floor(stock * (0.12 + 0.25 * math.abs(math.sin(idx * 0.65 + id)))))
			local eligible = math.max(gone, math.floor(stock * 0.6))
			-- Market.lua written() format: taken,low,each:units,eligible,stock,gap
			recs[#recs + 1] = ("%d,%d,%d:%d,%d,%d,%d"):format(st, low, low, gone, eligible, stock, 14400)
		end
		histItems[id] = table.concat(recs, ";")
		local p = spec.base
		-- Latest scan listings string: count,buyout,band;...
		latestItems[id] = ("20,%d,3;20,%d,3;10,%d,2"):format(p * 20, math.floor(p * 1.06) * 20, math.floor(p * 1.12) * 10)
	end
	WowCompanionMarketDB.history = { Horde = { times = times, items = histItems } }
	WowCompanionMarketDB.scans = { { house = "Horde", taken = times[#times], bands = 4, items = latestItems } }
	WowCompanionMarketDB.where = { Horde = { map = 1454, x = 55, y = 63 } }
end

local function seedHarvest()
	local now = GetServerTime()
	HarvestCharacterDB = HarvestCharacterDB or { id = "Kaelor-Nightslayer" }
	HarvestDB = HarvestDB or { on = true, seq = 1, chunks = {}, install = "offline-fixture", manifest = {} }
	local recs = {
		{ kind = "session", schema = (Harvest and Harvest.SCHEMA) or 31, time = now - 1440,
			character = "Kaelor-Nightslayer", faction = "Horde", class = 11, race = 6, level = 60,
			instance = "none", start = "login",
			nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
			nameplateShowEnemyMinus = "1", nameplateShowAll = "1",
			nameplateShowOffscreen = "1", nameplateMaxDistance = "45" },
		-- Orgrimmar vendors, repair, mailbox, bank, auction, flight, inn, trainers, reagents (x,y in 0..1000 permille)
		{ kind = "unit", t = 10, via = "target", npc = 3313, level = 50, reaction = 5, map = 1454, x = 500, y = 620, ctype = 7 },
		{ kind = "vendor", t = 12, npc = 3313, map = 1454, x = 500, y = 620, hid = 0, reaction = 5, repair = false,
			rows = { { item = 13444, price = 1200, stack = 1, stock = -1, usable = true }, { item = 8170, price = 500, stack = 1, stock = -1, usable = true } } },
		{ kind = "unit", t = 14, via = "target", npc = 3315, level = 50, reaction = 5, map = 1454, x = 540, y = 660, ctype = 7 },
		{ kind = "vendor", t = 15, npc = 3315, map = 1454, x = 540, y = 660, hid = 0, reaction = 5, repair = true,
			rows = { { item = 8170, price = 500, stack = 1, stock = -1, usable = true } } },
		{ kind = "unit", t = 16, via = "target", npc = 8719, level = 55, reaction = 5, map = 1454, x = 550, y = 630, ctype = 7 },
		{ kind = "interaction", t = 16, what = "auction", src = "npc", id = 8719, map = 1454, x = 550, y = 630 },
		{ kind = "interaction", t = 17, what = "mail", src = "object", id = 142094, map = 1454, x = 510, y = 660 },
		{ kind = "unit", t = 18, via = "target", npc = 3310, level = 55, reaction = 5, map = 1454, x = 450, y = 640, ctype = 7 },
		{ kind = "interaction", t = 18, what = "taxi", src = "npc", id = 3310, map = 1454, x = 450, y = 640 },
		{ kind = "unit", t = 19, via = "target", npc = 6929, level = 50, reaction = 5, map = 1454, x = 540, y = 680, ctype = 7 },
		{ kind = "interaction", t = 19, what = "inn", src = "npc", id = 6929, map = 1454, x = 540, y = 680 },
		{ kind = "unit", t = 20, via = "target", npc = 3365, level = 55, reaction = 5, map = 1454, x = 620, y = 450, ctype = 7 },
		{ kind = "trainer", t = 20, npc = 3365, map = 1454, x = 620, y = 450, filtered = false, hid = 0, reaction = 5, type = "TRADESKILL",
			rows = { { spell = 10621, cost = 5000, level = 40, state = "available", item = 8345 } } },
		{ kind = "unit", t = 21, via = "target", npc = 3353, level = 60, reaction = 5, map = 1454, x = 790, y = 310, ctype = 7 },
		{ kind = "trainer", t = 21, npc = 3353, map = 1454, x = 790, y = 310, filtered = false, hid = 0, reaction = 5, type = "CLASS",
			rows = { { spell = 8921, cost = 10000, level = 50, state = "available" } } },
		{ kind = "unit", t = 22, via = "target", npc = 3342, level = 50, reaction = 5, map = 1454, x = 480, y = 530, ctype = 7 },
		{ kind = "vendor", t = 22, npc = 3342, map = 1454, x = 480, y = 530, hid = 0, reaction = 5, repair = false,
			rows = { { item = 13468, price = 2500, stack = 1, stock = -1, usable = true } } },
		-- Silithus hostile creature + kills + loot + skinning Rugged Leather + quests
		{ kind = "unit", t = 30, via = "target", npc = 11737, level = 58, reaction = 2, map = 1451, x = 440, y = 520, ctype = 1 },
		{ kind = "kill", t = 35, k = 1, npc = 11737, group = 0, map = 1451, x = 440, y = 520 },
		{ kind = "loot", t = 36, window = "corpse", src = "npc", id = 11737, k = 1, group = 0, map = 1451, x = 440, y = 520,
			copper = 425, items = { [8170] = 2, [14047] = 1 } },
		{ kind = "loot", t = 40, window = "skin", src = "npc", id = 11737, k = 1, group = 0, map = 1451, x = 440, y = 520,
			copper = 0, items = { [8170] = 1 } },
		{ kind = "kill", t = 42, k = 2, npc = 11737, group = 0, map = 1451, x = 460, y = 550 },
		{ kind = "loot", t = 43, window = "corpse", src = "npc", id = 11737, k = 2, group = 0, map = 1451, x = 460, y = 550,
			copper = 380, items = { [8170] = 1, [15417] = 1 } },
		{ kind = "offer", t = 45, src = "npc", id = 3313, window = "quest", hid = 0,
			rows = { { quest = 8318, state = "available" }, { quest = 8284, state = "complete" } } },
		{ kind = "recipes", t = 50, line = 165, rank = 300, filtered = false,
			rows = { { spell = 10621, ready = 1 } } },
	}
	-- Walked cells (`at` records!) forming a realistic contiguous walked area in Valley of Strength & Cenarion Hold
	local stepT = 60
	for gx = 440, 620, 20 do
		for gy = 540, 700, 20 do
			stepT = stepT + 2
			recs[#recs + 1] = { kind = "at", t = stepT, map = 1454, x = gx, y = gy }
		end
	end
	for gx = 420, 540, 25 do
		for gy = 400, 560, 25 do
			stepT = stepT + 2
			recs[#recs + 1] = { kind = "at", t = stepT, map = 1451, x = gx, y = gy }
		end
	end
	if Harvest and Harvest.Model and Harvest.Model.Line then
		local lines = {}
		for _, r in ipairs(recs) do
			local line = Harvest.Model.Line(r, r.t or 0)
			if type(line) == "string" and line ~= "" then
				lines[#lines + 1] = line
			end
		end
		if #lines > 0 then
			HarvestDB.chunks = { table.concat(lines, "\n") }
			HarvestDB.seq = 1
		end
	end
end
local function seedChat()
	local now = GetServerTime()
	WowCompanionAgentDB = WowCompanionAgentDB or {}
	WowCompanionAgentDB.windowSize = 2
	WowCompanionAgentDB.log = {
		{ who = "you", at = now - 240, text = "Where is the best place to farm Rugged Leather and what is the current Horde AH price?" },
		{ who = "claude", at = now - 220, engine = "Claude Opus", text = "Rugged Leather is currently 14s 35c on Horde AH (2,198 listed, ~25k sold/day)." },
		{ who = "claude", at = now - 220, continued = true, text = "" },
		{ who = "claude", at = now - 220, continued = true, text = "Best skinning spots nearby:" },
		{ who = "claude", at = now - 220, continued = true, text = "- Silithus: Stonelash Flayers (lvl 57-58) drop and skin Rugged Leather reliably." },
		{ who = "claude", at = now - 220, continued = true, text = "- Un'Goro Crater: Devilsaurs give Rugged Leather + Devilsaur Leather." },
		{ who = "claude", at = now - 220, continued = true, text = "Tip: /way Silithus 44 52 Stonelash Flayers" },
		{ who = "you", at = now - 90, text = "Queue an errand to post my bag stack and collect my mailbox gold." },
		{ who = "claude", at = now - 75, engine = "Claude Opus", text = "Added your Orgrimmar Prep plan to Errands. You have 20x Rugged Leather ready in Counter > Sell and 2g 75s 50c waiting in Inbox." },
	}
end

local function seedErrands()
	WowCompanionErrandsDB = WowCompanionErrandsDB or {}
	local now = GetServerTime()
	if WC.Errands and WC.Errands.Add then
		WC.Errands.Add({
			plan = "Orgrimmar Prep", step = 1, text = "Scan Horde Auction House & post Rugged Leather",
			place = { map = 1454, x = 55, y = 63, name = "Auctioneer Thathung" },
			done = { scanned = { house = "Horde", after = now + 60 } },
			note = "20x Rugged Leather @ 14s 35c",
		})
		WC.Errands.Add({
			plan = "Orgrimmar Prep", step = 2, text = "Collect sales from Valley of Honor Mailbox",
			place = { map = 1454, x = 74, y = 29, name = "Valley of Honor Mailbox" },
			done = { currency = { id = 5, count = 500 } },
			note = "2g 75s 50c + Black Lotus waiting",
		})
		WC.Errands.Add({
			plan = "Orgrimmar Prep", step = 3, text = "Repair gear with Tor'phan in The Drag",
			place = { map = 1454, x = 63, y = 46, name = "Tor'phan" },
			done = { currency = { id = 5, count = 600 } },
			note = "Durability 74%",
		})
		WC.Errands.Add({
			plan = "Orgrimmar Prep", step = 4, text = "Fly to Cenarion Hold via Doras",
			place = { map = 1454, x = 45, y = 64, name = "Doras" },
			done = { currency = { id = 5, count = 700 } },
			note = "Wind Rider Master",
		})
	end
end

seedMarket()
seedHarvest()
seedChat()

function StartSession()
    local agents = {}
    for i, slot in ipairs(WC.Conversations.list) do
        agents[i] = {
            slot = WC.Conversations.Wire(slot), pin = slot, name = WC.Conversations.Label(slot),
            cli = "claude", label = "Claude", model = "opus", short = "Opus",
            full = "Claude Opus", icon = "Model-Claude-1", rank = 3,
        }
    end
    -- Link reports missing handlers and failed deliveries in chat. Fail the boot on either.
    local say = WC.Say
    WC.Say = error
    WC.Link.Dispatch({kind = "status", settings = {agents = agents, archived = {}}}, "Mail.state", "status")
    WC.Link.Dispatch({kind = "context", tokens = 42000, window = 200000}, "Mail.state", "context")
    WC.Link.Dispatch({kind = "usage", at = GetServerTime(), rows = {{slot = "", engine = "claude", five = 64, week = 82}}}, "Mail.state", "usage")
    WC.Say = say
    assert(WC.Link.Settings().agents == agents)
    local context = WC.AgentStore.ContextSet()[""]
    assert(context.tokens == 42000 and context.window == 200000)
    seedErrands()
    WC.Errands.SetTracker(false)
    FIRE("AUCTION_HOUSE_SHOW")
    FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.Auctioneer)
    FIRE("MAIL_SHOW")
    FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.MailInfo)
    FIRE("MAIL_INBOX_UPDATE")
end
