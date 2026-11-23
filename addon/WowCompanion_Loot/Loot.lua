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
--                  p = spots of its kills }
--                  kinds: loot, skin, herb, mine, pick
--   nodes[objectID] = tally + kind, p spots  herb, mine, chests
--   containers[itemID] = tally               opened from the bags
--   fish[uiMapID][objectID] = tally          by what was fished: the bobber
--                                            or a school (0: neither named),
--                                            with p spots
--   spots: { [uiMapID] = { [x * 100 + y] = times } }, where the player stood,
--          on a 1% grid of the map
--   session = tally + { at start time, k kills }: since the last login, or
--          since the Loot tab's New session
--   items: [itemID] = { n windows it was in, q total, h = { [stack] = times } }
--   log: the last 5000 kills, "time npcID uiMapID"
--   coin: the last 20 windows with coin, "sum of sources|money gained since"

WC.Saved("WowCompanion_Loot", "WowCompanionLootDB")

local KEEP = 1800      -- seconds a recorded GUID stays recorded
local LOG_MAX = 5000
-- the gathering professions' skill lines; their spells are read from the
-- spellbook (GetProfessionInfo), so every rank and Forever's own ids count
local GATHER_LINES = { [393] = "skin", [182] = "herb", [186] = "mine" }
local PICK_POCKET, DISENCHANT = 921, 13262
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

local function nameOf(guid)
	local unit = unitOf(guid)
	return unit and clean(UnitName(unit))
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

local function sub(parent, key)
	local rec = parent[key]
	if not rec then rec = { n = 0, c = 0, i = {} } parent[key] = rec end
	return rec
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
	gatherSpell[PICK_POCKET] = "pick"
	gatherSpell[DISENCHANT] = "disenchant"
end

-- kills by the player or the pet, waiting to be opened or found empty:
-- guid -> { id, denied } (denied: another player's tag; nil, not known yet)
local pending = {}

-- a creature seen alive is on a new life, even under a GUID already recorded
local function sighted(unit)
	local guid = clean(UnitGUID(unit))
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
	if p.denied then m.t = (m.t or 0) + 1 else m.e = m.e + 1 end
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
local paying            -- { coin, money, at }: the coin GetMoney has yet to show

local function read()
	local count = GetNumLootItems()
	if not count or count < 1 then return false end
	local fishing = IsFishingLoot()
	local kind = fishing and "fish" or cast or "loot"
	cast = nil
	if kind == "disenchant" then return true end
	local money = GetMoney()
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
			local key = what == "item" and "open" .. C_Item.GetItemCount(id) or kind
			if not seen(guid, key) then
				if what == "npc" then
					local m = mob(id)
					m.name = m.name or nameOf(guid)
					m.z = m.z or {}
					m.z[map] = m.z[map] or {}
					tally(sub(m.z[map], kind), e)
					if kind == "loot" then
						tally(m, e)
						pending[guid] = nil
					else
						tally(sub(m.g, kind), e)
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
					tally(o, e)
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

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("SKILL_LINES_CHANGED")
f:RegisterEvent("PARTY_KILL")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
f:RegisterEvent("LOOT_READY")
f:RegisterEvent("LOOT_OPENED")
f:RegisterEvent("LOOT_CLOSED")
f:RegisterEvent("PLAYER_LOGOUT")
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
		readProfessions()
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
		if not windowRead then windowRead = read() end
	elseif event == "LOOT_CLOSED" then
		windowRead = false
		cast = nil
	elseif event == "PLAYER_MONEY" then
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
	elseif event == "PLAYER_LOGOUT" then
		prune()
	end
end)

-- The record as text, one line per creature, node, container or fishing
-- source, most kills first:
--   npc 4397 Mudrock Spikeshell | kills 40 opened 36 empty 2 tagged 1
--     copper 5120 | maps 1413x40 | 5503:9 q9 (1x9) ... | skin 30 copper 0: ...
-- An item "id:n qQ (stack x times)" was in n windows, Q in all. npcID limits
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
	local function record(r) return ("%d copper %d: %s"):format(r.n, r.c or 0, items(r.i)) end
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
		local line = ("npc %d %s | kills %d opened %d empty %d tagged %d copper %d | maps %s | %s"):format(
			id, m.name or "?", m.k, m.n, m.e, m.t or 0, m.c, table.concat(maps, ","), items(m.i))
		for kind, g in pairs(m.g) do line = line .. (" | %s %s"):format(kind, record(g)) end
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
