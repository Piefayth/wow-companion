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
--   one record per GUID and kind, remembered across reloads for 30 minutes;
--   the kind of window from the cast that opened it, never from its contents;
--   coin from the slot type, never from the item name's text;
--   secret values turned into "unknown" at the boundary, never 0.
--
-- What it keeps:
--   mobs[npcID]  = { name, k kills, n corpses opened, e corpses confirmed
--                    empty, c copper, i = items, g = { [kind] = { n, i } },
--                    m = { [uiMapID] = kills } }
--   nodes[objectID] = { kind, n, i }         herb, mine, chests
--   fish[uiMapID] = { n, i }                 fishing casts that caught
--   items: [itemID] = { n windows it was in, q total, h = { [stack] = times } }
--   log: the last 5000 kills, "time npcID uiMapID"
--   coin: the last 20 windows with coin, "sum of sources|money change"

WC.Saved("WowCompanion_Loot", "WowCompanionLootDB")

local KEEP = 1800      -- seconds a recorded GUID stays recorded
local LOG_MAX = 5000
-- the gathering professions' skill lines; their spells are read from the
-- spellbook (GetProfessionInfo), so every rank and Forever's own ids count
local GATHER_LINES = { [393] = "skin", [182] = "herb", [186] = "mine" }

local secret = issecretvalue or function() return false end
local function clean(v) if v == nil or secret(v) then return nil end return v end

local function db()
	local d = WowCompanionLootDB
	d.mobs = d.mobs or {}
	d.nodes = d.nodes or {}
	d.fish = d.fish or {}
	d.log = d.log or {}
	d.coin = d.coin or {}
	d.recent = d.recent or {}
	return d
end

-- "Creature-0-server-instance-zone-npcID-spawn"
local function parse(guid)
	guid = clean(guid)
	if type(guid) ~= "string" then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	id = tonumber(id)
	if not id then return nil end
	if kind == "Creature" or kind == "Vehicle" then return "npc", id end
	if kind == "GameObject" then return "object", id end
	return nil
end

local function here() return clean(C_Map.GetBestMapForUnit("player")) or 0 end

local function nameOf(guid)
	for _, unit in ipairs({ "target", "mouseover" }) do
		local g = clean(UnitGUID(unit))
		if g and g == guid then return clean(UnitName(unit)) end
	end
end

local function mob(id)
	local d = db()
	local m = d.mobs[id]
	if not m then
		m = { k = 0, n = 0, e = 0, c = 0, i = {}, g = {}, m = {} }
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
	while #d.log > LOG_MAX do table.remove(d.log, 1) end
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
end

-- kills by the player or the pet, waiting to be opened or found empty
local pending = {}

local function onKill(attacker, target)
	attacker, target = clean(attacker), clean(target)
	if not attacker or not target then return end
	if attacker ~= clean(UnitGUID("player")) and attacker ~= clean(UnitGUID("pet")) then return end
	local kind, id = parse(target)
	if kind ~= "npc" or seen(target, "kill") then return end
	mark(target, "kill")
	local m, map = mob(id), here()
	m.k = m.k + 1
	m.m[map] = (m.m[map] or 0) + 1
	m.name = m.name or nameOf(target)
	local log = db().log
	log[#log + 1] = time() .. " " .. id .. " " .. map
	pending[target] = id
end

-- after a fight, a kill's corpse the game says holds nothing counts as empty;
-- one it cannot answer for stays uncounted
local function sweep()
	for guid, id in pairs(pending) do
		local hasLoot = clean((CanLootUnit(guid)))
		if hasLoot == false then
			pending[guid] = nil
			if not seen(guid, "loot") then
				mark(guid, "loot")
				local m = mob(id)
				m.e = m.e + 1
			end
		end
	end
end

-- the window open now
local gather            -- the gathering cast waiting for its window
local window            -- { done, money } while a window is open

local function read()
	local count = GetNumLootItems()
	if not count or count < 1 then return false end
	local fishing = IsFishingLoot()
	local kind = fishing and "fish" or gather or "loot"
	gather = nil
	local per, coin = {}, 0
	for slot = 1, count do
		local slotType = GetLootSlotType(slot)
		local itemID
		if slotType == Enum.LootSlotType.Item then
			local link = clean(GetLootSlotLink(slot))
			itemID = link and C_Item.GetItemInfoInstant(link)
		end
		if itemID or slotType == Enum.LootSlotType.Money then
			local sources = { GetLootSourceInfo(slot) }
			for j = 1, #sources, 2 do
				local guid, q = clean(sources[j]), clean(sources[j + 1])
				if guid then
					local e = per[guid]
					if not e then e = { items = {}, copper = 0 } per[guid] = e end
					if itemID then
						e.items[itemID] = (e.items[itemID] or 0) + (q or 1)
					elseif q then
						e.copper = e.copper + q
						coin = coin + q
					end
				end
			end
		end
	end
	local d = db()
	if fishing then
		local map = here()
		local f = d.fish[map]
		if not f then f = { n = 0, i = {} } d.fish[map] = f end
		f.n = f.n + 1
		local all = {}
		for _, e in pairs(per) do
			for id, q in pairs(e.items) do all[id] = (all[id] or 0) + q end
		end
		addItems(f.i, all)
	else
		for guid, e in pairs(per) do
			local what, id = parse(guid)
			if what and not seen(guid, kind) then
				if what == "npc" then
					local m = mob(id)
					m.name = m.name or nameOf(guid)
					if kind == "loot" then
						m.n = m.n + 1
						m.c = m.c + e.copper
						addItems(m.i, e.items)
						pending[guid] = nil
					else
						local g = m.g[kind]
						if not g then g = { n = 0, i = {} } m.g[kind] = g end
						g.n = g.n + 1
						addItems(g.i, e.items)
						-- a corpse is skinnable only once nothing is left on it, so a
						-- kill of ours skinned unopened was empty
						if pending[guid] and not seen(guid, "loot") then
							mark(guid, "loot")
							m.e = m.e + 1
						end
						pending[guid] = nil
					end
				else
					local o = d.nodes[id]
					if not o then o = { n = 0, i = {}, kind = kind == "loot" and "object" or kind } d.nodes[id] = o end
					o.n = o.n + 1
					addItems(o.i, e.items)
				end
				-- marked only once written, so a failed read is tried again
				mark(guid, kind)
			end
		end
	end
	if coin > 0 then window.coin = coin end
	return true
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("SKILL_LINES_CHANGED")
f:RegisterEvent("PARTY_KILL")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
f:RegisterEvent("LOOT_READY")
f:RegisterEvent("LOOT_OPENED")
f:RegisterEvent("LOOT_CLOSED")
f:RegisterEvent("PLAYER_LOGOUT")
f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
f:SetScript("OnEvent", function(_, event, a, b, c)
	if event == "PLAYER_LOGIN" then
		prune()
		readProfessions()
	elseif event == "SKILL_LINES_CHANGED" then
		readProfessions()
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local spell = clean(c)
		gather = spell and gatherSpell[spell]
	elseif event == "PARTY_KILL" then
		onKill(a, b)
	elseif event == "PLAYER_REGEN_ENABLED" then
		sweep()
	elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
		-- READY first (before autoloot empties it); OPENED when READY saw nothing
		if not window then window = { money = GetMoney() } end
		if not window.done then window.done = read() end
	elseif event == "LOOT_CLOSED" then
		if window and window.coin then
			local coin = db().coin
			coin[#coin + 1] = window.coin .. "|" .. (GetMoney() - window.money)
		end
		window = nil
		gather = nil
	elseif event == "PLAYER_LOGOUT" then
		prune()
	end
end)

-- The record as text, one line per creature, node or zone, most kills first:
--   npc 4397 Mudrock Spikeshell | kills 40 opened 36 empty 2 copper 5120
--     | 5503:9 q9 (1x9)  ...  | skin 30: 4234:28 q31 (1x25,2x3)
-- An item "id:n qQ (stack x times)" was in n windows, Q in all. npcID limits
-- it to one creature.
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
	local ids = {}
	for id in pairs(d.mobs) do
		if not npcID or id == npcID then ids[#ids + 1] = id end
	end
	table.sort(ids, function(x, y) return d.mobs[x].k > d.mobs[y].k end)
	local lines = {}
	for _, id in ipairs(ids) do
		local m = d.mobs[id]
		local maps = {}
		for map, k in pairs(m.m) do maps[#maps + 1] = map .. "x" .. k end
		local line = ("npc %d %s | kills %d opened %d empty %d copper %d | maps %s | %s"):format(
			id, m.name or "?", m.k, m.n, m.e, m.c, table.concat(maps, ","), items(m.i))
		for kind, g in pairs(m.g) do line = line .. (" | %s %d: %s"):format(kind, g.n, items(g.i)) end
		lines[#lines + 1] = line
	end
	if not npcID then
		for id, o in pairs(d.nodes) do
			lines[#lines + 1] = ("object %d %s | %d: %s"):format(id, o.kind, o.n, items(o.i))
		end
		for map, fz in pairs(d.fish) do
			lines[#lines + 1] = ("fish map %d | %d: %s"):format(map, fz.n, items(fz.i))
		end
		lines[#lines + 1] = "coin check (sources|money change): " .. table.concat(d.coin, " ")
	end
	return table.concat(lines, "\n")
end
