-- The loot recorder: what kills, skinning, gathering and fishing give, from
-- the player's own play, kept account wide in WowCompanionLootDB for the
-- agents (WowCompanion_LootText) to read. It reads events and the open loot
-- window only; it clicks, loots and sends nothing.
--
-- Ideas taken from the recorders read on 2026-11-19 (MobLootGuide and
-- FarmLog-Forever, MIT; LootInsight, Blackthornes Farmer, vanThosDB and
-- CommandCenter read for their ideas only, no code):
--   kills from PARTY_KILL, so a corpse with nothing on it still counts;
--   each window split per source GUID (GetLootSourceInfo), so area loot of
--   several corpses lands on each;
--   one record per GUID and kind, across reloads for 30 minutes or until
--   the creature is seen alive;
--   the kind of window from the cast that opened it, never from its contents;
--   coin from the slot type, never from the item name's text;
--   secret values turned into "unknown" at the boundary, never 0.
--
-- From Blackthornes Farmer, ideas only (read again 2026-11-23): a GUID seen
-- alive is a new life; a corpse tapped by someone else is not an empty one;
-- pickpockets, containers and fishing sources kept apart.
--
-- What it keeps (a tally is { n windows, c copper, i = items }):
--   mobs[npcID]  = tally of corpses opened, plus { name, k kills, e corpses
--                  confirmed empty, t tagged by someone else,
--                  g = { [kind] = tally }, m = { [uiMapID] = kills },
--                  z = { [uiMapID] = { [kind] = tally } },
--                  p = spots of its kills, l = time of the last kill }
--                  kinds: loot, skin, herb, mine, pick
--                  w = { [item name] = corpses opened or found empty while a
--                  quest in the log still needed that item },
--                  q = { [item name] = items + id }: a quest item while one
--                  needed it, kept out of the corpse tally (without one, an
--                  ordinary drop)
--                  a skin, herb or mine tally also keeps r = { [rank] = tally },
--                  by the Bountiful Harvest rank in effect (0 when not taken);
--                  what its n has beyond them was gathered before 2026-11-26
--   nodes[objectID] = tally + kind, p spots  herb, mine (with r), chests
--   containers[itemID] = tally               opened from the bags: from its
--                                            window, or for one that pays
--                                            with none (Forever's Coin Pouches)
--                                            from its slot's lock, the coin and
--                                            the bags; mixed: openings whose
--                                            items could not be told apart
--   fish[uiMapID][objectID] = tally          by what was fished: the bobber
--                                            or a school (0: neither named),
--                                            with p spots
--   spots: { [uiMapID] = { [x * 100 + y] = times } }, where the player stood,
--          on a 1% grid of the map
--   session = tally + { at start time, k kills }: since the last login, or
--          since the Loot tab's New session
--   items: [itemID] = { n windows it was in, q total, h = { [stack] = times } }
--   log: every kill, "time npcID uiMapID"
--   coin: the last 20 windows with coin, "sum of sources|money gained since"

WC.Saved("WowCompanion_Loot", "WowCompanionLootDB")

local KEEP = 1800      -- seconds a recorded GUID stays recorded
-- the gathering professions' skill lines; their spells are read from the
-- spellbook (GetProfessionInfo), so every rank and Forever's own ids count
local GATHER_LINES = { [393] = "skin", [182] = "herb", [186] = "mine" }
local PICK_POCKET, DISENCHANT = 921, 13262
-- The Legacy talents that change what gathering gives, from the client's own
-- tables (TraitNode, build 71139): only Bountiful Harvest, node 110291 of the
-- Professions tree, Scarce materials from skinning, herbs and ore
local HARVEST_NODE = 110291
local HARVESTED = { skin = true, herb = true, mine = true }
-- what one life of a creature can be recorded for; a pickpocket is taken from
-- the living, so its mark ends at the kill instead
local ONE_LIFE = { "kill", "loot", "skin", "herb", "mine" }

local secret = issecretvalue or function() return false end
local function clean(v) if v == nil or secret(v) then return nil end return v end

local function db()
	local d = WowCompanionLootDB
	d.mobs = d.mobs or {}
	d.nodes = d.nodes or {}
	d.fish = d.fish or {}
	d.containers = d.containers or {}
	d.log = d.log or {}
	d.coin = d.coin or {}
	d.recent = d.recent or {}
	d.session = d.session or { at = time(), k = 0, n = 0, c = 0, i = {} }
	return d
end

-- "Creature-0-server-instance-zone-npcID-spawn"
local function parse(guid)
	guid = clean(guid)
	if type(guid) ~= "string" then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind == "Item" then return "item", clean(C_Item.GetItemIDByGUID(guid)) end
	id = tonumber(id)
	if not id then return nil end
	if kind == "Creature" or kind == "Vehicle" then return "npc", id end
	if kind == "GameObject" then return "object", id end
	return nil
end

local function here() return clean(C_Map.GetBestMapForUnit("player")) or 0 end

-- one more time at the player's spot, when the game gives a position here
local function spot(rec, map)
	if map == 0 then return end
	local pos = C_Map.GetPlayerMapPosition(map, "player")
	local x, y = pos and clean(pos.x), pos and clean(pos.y)
	if not x or not y then return end
	local cell = math.min(99, math.floor(x * 100)) * 100 + math.min(99, math.floor(y * 100))
	rec.p = rec.p or {}
	rec.p[map] = rec.p[map] or {}
	rec.p[map][cell] = (rec.p[map][cell] or 0) + 1
end

-- a unit token for this GUID now, if the game has one
local function unitOf(guid)
	for _, unit in ipairs({ "target", "mouseover", "softenemy", "softinteract" }) do
		if clean(UnitGUID(unit)) == guid then return unit end
	end
	for i = 1, 40 do
		local unit = "nameplate" .. i
		if clean(UnitGUID(unit)) == guid then return unit end
	end
end

-- creature names by ID, from every unit seen this session: the killed one is
-- often no unit by the time it dies
local names = {}

local function nameOf(guid)
	local unit = unitOf(guid)
	local _, id = parse(guid)
	return unit and clean(UnitName(unit)) or names[id]
end

local function mob(id)
	local d = db()
	local m = d.mobs[id]
	if not m then
		m = { k = 0, n = 0, e = 0, t = 0, c = 0, i = {}, g = {}, m = {}, z = {} }
		d.mobs[id] = m
	end
	return m
end

local function addItems(into, items)
	for id, q in pairs(items) do
		local r = into[id]
		if not r then r = { n = 0, q = 0, h = {} } into[id] = r end
		r.n = r.n + 1
		r.q = r.q + q
		r.h[q] = (r.h[q] or 0) + 1
	end
end

local function tally(rec, e)
	rec.n = (rec.n or 0) + 1
	rec.c = (rec.c or 0) + e.copper
	addItems(rec.i, e.items)
end

-- items an unfinished objective of a quest in the log asks for, by name ("2/4
-- Name" or "Name: 2/4"): the game names them only in the objective's text
local needed
local function wanted()
	if needed then return needed end
	needed = {}
	for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
		local q = C_QuestLog.GetInfo(i)
		if q and not q.isHeader and q.questID then
			for _, o in ipairs(C_QuestLog.GetQuestObjectives(q.questID) or {}) do
				local name = o.type == "item" and not o.finished and o.text
					and (o.text:match("^%d+/%d+ (.+)$") or o.text:match("^(.-): %d+/%d+$"))
				if name then needed[name] = true end
			end
		end
	end
	return needed
end

-- one more corpse of m seen while each needed item could drop
local function chance(m)
	m.w = m.w or {}
	for name in pairs(wanted()) do m.w[name] = (m.w[name] or 0) + 1 end
end

-- a quest item a quest needs now leaves the corpse's tally for m.q
local function questDrops(m, e)
	local need, rest = wanted(), {}
	for id, q in pairs(e.items) do
		local name = e.names[id]
		local class = select(6, C_Item.GetItemInfoInstant(id))
		if class == Enum.ItemClass.Questitem and name and need[name] then
			m.q = m.q or {}
			local r = m.q[name]
			if not r then r = { id = id, n = 0, q = 0, h = {} } m.q[name] = r end
			r.n, r.q = r.n + 1, r.q + q
			r.h[q] = (r.h[q] or 0) + 1
		else
			rest[id] = q
		end
	end
	e.items = rest
end

local function sub(parent, key)
	local rec = parent[key]
	if not rec then rec = { n = 0, c = 0, i = {} } parent[key] = rec end
	return rec
end

-- the Bountiful Harvest rank in effect, nil when the game does not say
local function harvestRank()
	local tree = Constants.LegacyConsts and Constants.LegacyConsts.LEGACY_TREE_PROFESSIONS_ID
	local config = tree and clean(C_Traits.GetConfigIDByTreeID(tree))
	local info = config and C_Traits.GetNodeInfo(config, HARVEST_NODE)
	return info and clean(info.activeRank)
end

-- a gathering's tally, and its share under the rank in effect
local function gathered(rec, e, rank)
	tally(rec, e)
	if rank then
		rec.r = rec.r or {}
		tally(sub(rec.r, rank), e)
	end
end

-- recorded already? (GUID and kind, across reloads)
local function seen(guid, kind)
	local t = db().recent[guid .. "|" .. kind]
	return t and time() - t < KEEP
end
local function mark(guid, kind) db().recent[guid .. "|" .. kind] = time() end

local function prune()
	local d, now = db(), time()
	for key, t in pairs(d.recent) do
		if now - t >= KEEP then d.recent[key] = nil end
	end
	while #d.coin > 20 do table.remove(d.coin, 1) end
end

-- the gathering spells this character knows: spellID -> kind
local gatherSpell = {}
local function readProfessions()
	wipe(gatherSpell)
	for _, index in ipairs({ GetProfessions() }) do
		local _, _, _, _, count, offset, line = GetProfessionInfo(index)
		local kind = GATHER_LINES[line]
		if kind then
			for j = 1, count or 0 do
				local info = C_SpellBook.GetSpellBookItemInfo(offset + j, Enum.SpellBookSpellBank.Player)
				if info and info.spellID then gatherSpell[info.spellID] = kind end
			end
		end
	end
	gatherSpell[PICK_POCKET] = "pick"
	gatherSpell[DISENCHANT] = "disenchant"
end

-- kills by the player or the pet, waiting to be opened or found empty:
-- guid -> { id, denied } (denied: another player's tag; nil, not known yet)
local pending = {}

-- a creature seen alive is on a new life, even under a GUID already recorded
local function sighted(unit)
	local guid = clean(UnitGUID(unit))
	local kind, id = parse(guid)
	local name = kind == "npc" and clean(UnitName(unit))
	if name then
		names[id] = name
		local m = db().mobs[id]
		if m and not m.name then m.name = name end
	end
	if not guid or clean(UnitIsDead(unit)) ~= false then return end
	local recent = db().recent
	for _, kind in ipairs(ONE_LIFE) do recent[guid .. "|" .. kind] = nil end
	pending[guid] = nil
end

local function readTap(guid, p)
	local unit = unitOf(guid)
	local denied = unit and clean(UnitIsTapDenied(unit))
	if denied ~= nil then p.denied = denied end
end

-- a corpse of ours that gave nothing: empty, or another player's to loot.
-- Whose it was unknown, it counts as neither.
local function settle(guid, p)
	if p.denied == nil or seen(guid, "loot") then return end
	mark(guid, "loot")
	local m = mob(p.id)
	if p.denied then m.t = (m.t or 0) + 1 else m.e = m.e + 1 chance(m) end
end

local function onKill(attacker, target)
	attacker, target = clean(attacker), clean(target)
	if not attacker or not target then return end
	if attacker ~= clean(UnitGUID("player")) and attacker ~= clean(UnitGUID("pet")) then return end
	local kind, id = parse(target)
	if kind ~= "npc" or seen(target, "kill") then return end
	mark(target, "kill")
	db().recent[target .. "|pick"] = nil
	local m, map = mob(id), here()
	m.k = m.k + 1
	m.l = time()
	m.m[map] = (m.m[map] or 0) + 1
	spot(m, map)
	m.name = m.name or nameOf(target)
	local session = db().session
	session.k = session.k + 1
	local log = db().log
	log[#log + 1] = time() .. " " .. id .. " " .. map
	local p = { id = id }
	readTap(target, p)
	pending[target] = p
end

-- a creature whose kills came before l was kept takes its last from the log
local function lastFromLog()
	local mobs = db().mobs
	for _, entry in ipairs(db().log) do
		local t, id = entry:match("^(%d+) (%d+)")
		local m = mobs[tonumber(id)]
		if m and (m.l or 0) < tonumber(t) then m.l = tonumber(t) end
	end
end

-- after a fight, a kill's corpse the game says holds nothing is settled; one
-- it cannot answer for stays uncounted
local function sweep()
	for guid, p in pairs(pending) do
		readTap(guid, p)
		if clean((CanLootUnit(guid))) == false and p.denied ~= nil then
			pending[guid] = nil
			settle(guid, p)
		end
	end
end

-- the window open now
local cast              -- the cast waiting for its window: a kind of loot
local windowRead        -- this window has been recorded
local windowItem        -- and its loot came out of an item (a container)
local paying            -- { coin, money, at }: the coin GetMoney has yet to show

local function read()
	local count = GetNumLootItems()
	if not count or count < 1 then return false end
	local fishing = IsFishingLoot()
	local kind = fishing and "fish" or cast or "loot"
	cast = nil
	windowItem = false
	if kind == "disenchant" then return true end
	local rank = HARVESTED[kind] and harvestRank()
	local money = GetMoney()
	local per, coin = {}, 0
	for slot = 1, count do
		local slotType = GetLootSlotType(slot)
		local itemID, itemName
		if slotType == Enum.LootSlotType.Item then
			local link = clean(GetLootSlotLink(slot))
			itemID = link and C_Item.GetItemInfoInstant(link)
			itemName = link and link:match("|h%[(.-)%]|h")
		end
		if itemID or slotType == Enum.LootSlotType.Money then
			local sources = { GetLootSourceInfo(slot) }
			for j = 1, #sources, 2 do
				local guid, q = clean(sources[j]), clean(sources[j + 1])
				if guid then
					local e = per[guid]
					if not e then e = { items = {}, names = {}, copper = 0 } per[guid] = e end
					if itemID then
						e.items[itemID] = (e.items[itemID] or 0) + (q or 1)
						e.names[itemID] = itemName
					elseif q then
						e.copper = e.copper + q
						coin = coin + q
					end
				end
			end
		end
	end
	local d, map = db(), here()
	for guid, e in pairs(per) do
		local what, id = parse(guid)
		if fishing then
			d.fish[map] = d.fish[map] or {}
			local rec = sub(d.fish[map], what == "object" and id or 0)
			tally(rec, e)
			spot(rec, map)
			tally(d.session, e)
		elseif what and id then
			-- a stack of containers shares one GUID, so an opening is told by
			-- how many are left
			if what == "item" then windowItem = true end
			local key = what == "item" and "open" .. C_Item.GetItemCount(id) or kind
			if not seen(guid, key) then
				if what == "npc" then
					local m = mob(id)
					m.name = m.name or nameOf(guid)
					if kind == "loot" then questDrops(m, e) chance(m) end
					m.z = m.z or {}
					m.z[map] = m.z[map] or {}
					gathered(sub(m.z[map], kind), e, rank)
					if kind == "loot" then
						tally(m, e)
						pending[guid] = nil
					else
						gathered(sub(m.g, kind), e, rank)
						-- a corpse is skinnable only once nothing is left on it, so a
						-- kill of ours skinned unopened gave nothing
						if kind ~= "pick" and pending[guid] then
							readTap(guid, pending[guid])
							settle(guid, pending[guid])
							pending[guid] = nil
						end
					end
				elseif what == "object" then
					local o = d.nodes[id]
					if not o then o = { n = 0, c = 0, i = {}, kind = kind == "loot" and "object" or kind } d.nodes[id] = o end
					gathered(o, e, rank)
					spot(o, map)
				elseif kind == "loot" then
					tally(sub(d.containers, id), e)
				end
				tally(d.session, e)
				-- marked only once written, so a failed read is tried again
				mark(guid, key)
			end
		end
	end
	if coin > 0 then
		d.coin[#d.coin + 1] = coin .. "|0"
		paying = { coin = coin, money = money, at = #d.coin }
	end
	return true
end

-- Containers opened with no loot window to read (2026-11-26, measured on Coin
-- Pouches: the slot locks, an unshown window closes, the coin arrives at once,
-- the pouch leaves its slot at the next bag change). The lock names the slot
-- whichever way the item was used (the bags, a bar, a macro). Several may be in
-- flight when they are opened quickly, so each is its own entry, in lock order:
-- the coin after a window closes is the one that closed it; the items that
-- arrive go to the one that left its slot at that bag change, and when several
-- left at the same change, which gave what cannot be told: their items are not
-- counted and the record says how many such openings it has (mixed).
local pend = {}  -- { id, bag, slot, stack, closed, copper, seen }, in lock order
local payee      -- the opening whose window closed last: the coin arriving is its
local have       -- every bag item's count, from before the openings settling now
local purse      -- GetMoney() as last seen

local function bagCounts()
	local t = {}
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info then t[info.itemID] = (t[info.itemID] or 0) + info.stackCount end
		end
	end
	return t
end

local function locked(bag, slot)
	local info = slot and C_Container.GetContainerItemInfo(bag, slot)
	if info and info.isLocked then
		if info.hasLoot and not GetCursorInfo() then
			if #pend == 0 then have = bagCounts() end
			pend[#pend + 1] = { id = info.itemID, bag = bag, slot = slot, stack = info.stackCount, copper = 0 }
		end
		return
	end
	-- unlocked before its window closed: not opened (a refused use)
	for i, o in ipairs(pend) do
		if o.bag == bag and o.slot == slot and not o.closed then table.remove(pend, i) return end
	end
end

-- a window closed: the oldest opening still waiting for one is the window's;
-- read (a container showing its loot) it was recorded from its sources
local function closed(read)
	for i, o in ipairs(pend) do
		if not o.closed then
			if read then table.remove(pend, i) else o.closed, payee = true, o end
			return
		end
	end
end

local function paid()
	local now = GetMoney()
	if payee and purse and now > purse then payee.copper = payee.copper + now - purse end
	purse = now
end

-- a bag change: the openings whose container has left its slot are settled; one
-- whose window closed and that stays through a second change was not opened
local function settle()
	local gone, i = {}, 1
	while pend[i] do
		local o = pend[i]
		local info = o.closed and C_Container.GetContainerItemInfo(o.bag, o.slot)
		if o.closed and not (info and info.itemID == o.id and info.stackCount >= o.stack) then
			gone[#gone + 1] = table.remove(pend, i)
		elseif o.closed and o.seen then
			table.remove(pend, i)
		else
			o.seen = o.closed
			i = i + 1
		end
	end
	if #gone == 0 then return end
	local now, items, opened = bagCounts(), {}, {}
	for _, o in ipairs(gone) do opened[o.id] = true end
	for id, n in pairs(now) do
		local got = n - (have[id] or 0)
		if got > 0 and not opened[id] then items[id] = got end
	end
	local mixed = #gone > 1 and next(items) ~= nil
	local d = db()
	for _, o in ipairs(gone) do
		local e = { items = mixed and {} or items, copper = o.copper }
		local rec = sub(d.containers, o.id)
		tally(rec, e)
		if mixed then rec.mixed = (rec.mixed or 0) + 1 end
		tally(d.session, e)
		if o.copper > 0 then d.coin[#d.coin + 1] = o.copper .. "|" .. o.copper end
		if payee == o then payee = nil end
	end
	have = now
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("SKILL_LINES_CHANGED")
f:RegisterEvent("PARTY_KILL")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
f:RegisterEvent("LOOT_READY")
f:RegisterEvent("LOOT_OPENED")
f:RegisterEvent("LOOT_CLOSED")
f:RegisterEvent("ITEM_LOCK_CHANGED")
f:RegisterEvent("BAG_UPDATE_DELAYED")
f:RegisterEvent("PLAYER_LOGOUT")
f:RegisterEvent("QUEST_LOG_UPDATE")
f:RegisterEvent("PLAYER_MONEY")
f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
f:RegisterEvent("PLAYER_SOFT_ENEMY_CHANGED")
f:RegisterEvent("PLAYER_SOFT_INTERACT_CHANGED")
f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
f:SetScript("OnEvent", function(_, event, a, b, c)
	if event == "PLAYER_LOGIN" then
		prune()
		lastFromLog()
		readProfessions()
		purse = GetMoney()
	elseif event == "PLAYER_ENTERING_WORLD" then
		if a then db().session = { at = time(), k = 0, n = 0, c = 0, i = {} } end
	elseif event == "SKILL_LINES_CHANGED" then
		readProfessions()
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local spell = clean(c)
		cast = spell and gatherSpell[spell]
	elseif event == "PARTY_KILL" then
		onKill(a, b)
	elseif event == "PLAYER_REGEN_ENABLED" then
		sweep()
	elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
		-- READY first (before autoloot empties it); OPENED when READY saw nothing
		if not windowRead then
			windowRead = read()
			-- the coin that follows is this window's
			if windowRead then payee = nil end
		end
	elseif event == "LOOT_CLOSED" then
		closed(windowRead and windowItem)
		windowRead = false
		cast = nil
	elseif event == "ITEM_LOCK_CHANGED" then
		locked(a, b)
	elseif event == "BAG_UPDATE_DELAYED" then
		settle()
	elseif event == "PLAYER_MONEY" then
		paid()
		-- the coin lands after the window closes, sometimes in parts
		if paying then
			local gained = GetMoney() - paying.money
			db().coin[paying.at] = paying.coin .. "|" .. gained
			if gained >= paying.coin then paying = nil end
		end
	elseif event == "PLAYER_TARGET_CHANGED" then
		sighted("target")
	elseif event == "UPDATE_MOUSEOVER_UNIT" then
		sighted("mouseover")
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		sighted(a)
	elseif event == "PLAYER_SOFT_ENEMY_CHANGED" then
		sighted("softenemy")
	elseif event == "PLAYER_SOFT_INTERACT_CHANGED" then
		sighted("softinteract")
	elseif event == "QUEST_LOG_UPDATE" then
		needed = nil
	elseif event == "PLAYER_LOGOUT" then
		prune()
	end
end)

-- The record as text, under one line naming the tool that ranks farms from it (an
-- agent reading this to rank farms is going around that tool), then one line per
-- creature, node, container or fishing source, most kills first:
--   npc 4397 Mudrock Spikeshell | kills 40 opened 36 empty 2 tagged 1
--     copper 5120 | maps 1413x40 | 5503:9 q9 (1x9) ... | skin 30 copper 0: ...
-- An item "id:n qQ (stack x times)" was in n windows, Q in all; a gathering's
-- [Bountiful Harvest n: ...] is its share at that rank. npcID limits
-- it to one creature and adds its record per zone.
function WowCompanion_LootText(npcID)
	local d = db()
	local function items(t)
		local out = {}
		for id, r in pairs(t) do
			local h = {}
			for q, times in pairs(r.h) do h[#h + 1] = q .. "x" .. times end
			table.sort(h)
			out[#out + 1] = ("%d:%d q%d (%s)"):format(id, r.n, r.q, table.concat(h, ","))
		end
		table.sort(out)
		return table.concat(out, " ")
	end
	local function record(r)
		local text = ("%d copper %d: %s"):format(r.n, r.c or 0, items(r.i))
		for rank, t in pairs(r.r or {}) do
			text = text .. (" [Bountiful Harvest %d: %d copper %d: %s]"):format(rank, t.n, t.c or 0, items(t.i))
		end
		return text
	end
	local ids = {}
	for id in pairs(d.mobs) do
		if not npcID or id == npcID then ids[#ids + 1] = id end
	end
	table.sort(ids, function(x, y) return d.mobs[x].k > d.mobs[y].k end)
	local lines = { "-- where to farm, ranked in gold an hour from this record and the Classic database: python -I tools/farm.py <level> (farm.py mob <name>: one creature)" }
	for _, id in ipairs(ids) do
		local m = d.mobs[id]
		local maps = {}
		for map, k in pairs(m.m) do maps[#maps + 1] = map .. "x" .. k end
		local line = ("npc %d %s | kills %d opened %d empty %d tagged %d copper %d | maps %s | %s"):format(
			id, m.name or "?", m.k, m.n, m.e, m.t or 0, m.c, table.concat(maps, ","), items(m.i))
		for kind, g in pairs(m.g) do line = line .. (" | %s %s"):format(kind, record(g)) end
		for name, of in pairs(m.w or {}) do
			local r = m.q and m.q[name]
			line = line .. (" | quest %s: %d of %d needed corpses"):format(r and (r.id .. " q" .. r.q) or name, r and r.n or 0, of)
		end
		lines[#lines + 1] = line
		if npcID then
			for map, kinds in pairs(m.z or {}) do
				for kind, r in pairs(kinds) do
					lines[#lines + 1] = ("  map %d %s %s"):format(map, kind, record(r))
				end
			end
		end
	end
	if not npcID then
		for id, o in pairs(d.nodes) do
			lines[#lines + 1] = ("object %d %s | %s"):format(id, o.kind, record(o))
		end
		for id, r in pairs(d.containers) do
			lines[#lines + 1] = ("container %d | %s"):format(id, record(r))
		end
		for map, sources in pairs(d.fish) do
			for id, r in pairs(sources) do
				lines[#lines + 1] = ("fish map %d object %d | %s"):format(map, id, record(r))
			end
		end
		lines[#lines + 1] = "coin check (sources|money gained): " .. table.concat(d.coin, " ")
	end
	return table.concat(lines, "\n")
end
