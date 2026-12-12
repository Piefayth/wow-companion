-- Loot windows: one record per source GUID of the window (area loot of several
-- corpses lands on each), read at LOOT_READY, before autoloot empties it, else at
-- LOOT_OPENED. The kind of window comes from the cast that opened it, never from
-- its contents: skin, herb, mine, pick, disenchant; fishing from the game; with no
-- such cast a creature's is "kill", an item's "item" (a container), anything else
-- "open". Coin and currencies are told by the slot's type (a currency's ID from GetLootSlotInfo,
-- as Blizzard's loot frame reads it); a slot of type None (already taken: autoloot, or another
-- looter) is counted (taken), so a window read after something left it says so (the Fable audit's
-- 9). A slot the game hid any part of is left
-- out, and every record of that window says how many were (hid): what it lists is
-- not all the window held. A slot's quantity: with one source it is the slot's own (the slot is
-- that source's alone; a source's own count can read 1 for a stack on Forever, vanThosDB and
-- WoWDB Profiler both found: the Fable audit's 2); with several, each source's own, and a slot whose
-- own quantity differs from their sum is counted (odd): which source gave the difference cannot
-- be told.
--
-- A cast's kind is the window's only while nothing says otherwise: the cast failed or was
-- interrupted (its cast GUID), the player cast again, or the window's sources are not what
-- that cast opens: then the window is told by its sources, and counted (cast.other). A creature's
-- window whose creature the game says is alive (UnitIsDead false while a token holds it) is
-- no corpse: "living" (a pickpocket whose cast was missed), never kill loot. A window with no
-- slots is an "empty" line (the cast's kind or fishing, and the place): a gather or catch that
-- gave nothing is a trial too. One no cast opened waits for its close: the one corpse whose
-- "holds loot for us" went from yes to no while it was open was its (Model.lua's EmptyWindow and
-- Shut), and it is that corpse's kill window, with nothing in it; with none or several it is the
-- empty line (counted: empty.tied, empty.none, empty.several). An item whose link carries a suffix or bonus IDs is also a
-- "variant" line (its source, the item, its suffix ID, its bonus IDs).
--
-- A "balk" records the world object selected for interaction during UI_ERROR_MESSAGE.
-- That event names no cause. Its formatted text stays local, outside the journal.
--
-- A fishing window's source is the bobber (Fishing Bobber, object 35591, in all of them: the
-- audit, M17), never the school, and the game gives no object's place, so where the bobber
-- landed and whether it was a school are not readable. What is: the way the player faced as
-- the fishing cast went out (GetPlayerFacing, radians anticlockwise from north; none in an
-- instance), written with the catch as `facing`, so a reader can take the water's direction
-- from where the player stood, and the area IDs there (area, H.Areas), so catches are told apart by
-- subzone. A window a cast labels carries age: the seconds from the cast's success to the window
-- read, as the game's events gave them (nothing is decided by it: a reader can see a stale cast's
-- label, the Fable audit's 15).
local H = Harvest
local M = H.Model

-- the gathering professions' skill lines; their spells are read from the
-- spellbook, so every rank and Forever's own ids count
local GATHER_LINES = { [393] = "skin", [182] = "herb", [186] = "mine" }
local FISHING_LINE = 356
local fishSpell = {} -- spellID -> true: Fishing's casts
local facing         -- the way the player faced at the last fishing cast
local PICK_POCKET, DISENCHANT = 921, 13262
local HARVESTED = { skin = true, herb = true, mine = true }

local gatherSpell = {} -- spellID -> kind of window
local function readProfessions()
	wipe(gatherSpell)
	wipe(fishSpell)
	H.Professions(function(line, _, count, offset)
		local kind = GATHER_LINES[line]
		for j = 1, (kind or line == FISHING_LINE) and count or 0 do
			local info = C_SpellBook.GetSpellBookItemInfo(offset + j, Enum.SpellBookSpellBank.Player)
			if info and info.spellID then
				if kind then gatherSpell[info.spellID] = kind else fishSpell[info.spellID] = true end
			end
		end
	end)
	gatherSpell[PICK_POCKET] = "pick"
	gatherSpell[DISENCHANT] = "disenchant"
end

local cast       -- the cast waiting for its window: a kind of window
local castGUID   -- and its cast GUID
local castAt     -- and when it succeeded (GetTime)
local aim        -- what the cast was sent at (UNIT_SPELLCAST_SENT): its target's name, and the soft
                 -- target's and the target's GUIDs and names then
-- A node cast must not turn the next creature's ordinary loot into ore or herbs.
-- For a dual-source profession, require that very creature as the cast target.
local function opens(kind, src, guid)
	if kind == "herb" or kind == "mine" then
		return src == "object" or src == "npc" and aim and aim.name and
			(aim.soft == guid and aim.softName == aim.name or aim.target == guid and aim.targetName == aim.name)
	end
	return (kind == "skin" or kind == "pick") and src == "npc" or kind == "disenchant" and src == "item"
end

-- an item link's suffix ID and bonus IDs ("item:id:enchant:gem1:gem2:gem3:gem4:suffix:unique:
-- level:spec:modifiers:context:bonuses:bonus1:...", each field by its place: an empty one keeps its
-- place), nil when it carries neither. On Forever a random suffix ("of the Owl") is a bonus ID, field 7
-- empty: "item:9768::::::::23:1484:::1:12720::::::"; the modifiers after the bonuses ("1:28:5239" on
-- most loot) are neither. Before schema 27 empty fields were dropped, every later field read in an
-- earlier one's place: 5239 read as a suffix on many items, the real bonus missed.
local function variant(link)
	local body = link:match("item:([%-%d:]*)")
	if not body then return nil end
	local f, i = {}, 0
	for v in (body .. ":"):gmatch("([^:]*):") do
		i = i + 1
		f[i] = tonumber(v)
	end
	local suffix, n = f[7], f[13]
	local bonus = {}
	for i = 1, n or 0 do bonus[#bonus + 1] = f[13 + i] end
	if (suffix or 0) == 0 and #bonus == 0 then return nil end
	return suffix ~= 0 and suffix or nil, #bonus > 0 and table.concat(bonus, ",") or nil
end
-- whether a corpse holds loot for us now (CanLootUnit's hasLoot), for an empty window's corpse
local function can(guid)
	return H.Read("empty.can", (CanLootUnit(guid)))
end
local windowRead -- this window has been recorded
local windowItem -- and its loot came out of an item (a container)

-- What the cast that opened an empty window was aimed at: the soft target or the target as the cast
-- was sent, the one whose name is the name the cast was sent at (a gathering clicked with the mouse is
-- sent at what was clicked, whatever the soft target), still the same unit at the window, and of the
-- kind the cast opens; else none
-- (a guess is no source)
local function aimed()
	if not (aim and aim.name and cast) then return nil end
	for _, u in ipairs({ { "softinteract", aim.soft, aim.softName }, { "target", aim.target, aim.targetName } }) do
		local guid, name = u[2], u[3]
		if guid and name == aim.name and H.Read("empty.now", UnitGUID(u[1])) == guid then
			local src, id = H.Parse(guid)
			if opens(cast, src, guid) then return src, id end
		end
	end
end

-- final: the window has opened (LOOT_OPENED), so no slots is an empty window, not one not filled yet
local function read(final)
	local count = H.Read("loot.slots", GetNumLootItems())
	local fishing = H.Read("loot.fishing", IsFishingLoot())
	if not count or count < 1 then
		if not final or not count then return false end
		local map, x, y = H.Place()
		local src, id = aimed()
		local rec = { kind = "empty", window = fishing and "fish" or cast, map = map, x = x, y = y,
			rank = HARVESTED[cast] and H.HarvestRank() or nil, src = src, id = id }
		if rec.window then H.Write(rec)
		else
			local prev = M.Shut(H.model, GetServerTime(), H.Group(), can)
			if prev then H.Count("empty." .. prev) end
			M.EmptyWindow(H.model, rec, can)
		end
		cast, castGUID = nil, nil
		return true
	end
	local spell, castGUID0 = cast, castGUID
	cast, castGUID = nil, nil
	windowItem = false
	local by, recs, hid, odd, taken, variants = {}, {}, 0, 0, 0, {}
	for slot = 1, count do
		local slotType = H.Read("loot.type", GetLootSlotType(slot))
		local item, link, currency
		if slotType == Enum.LootSlotType.Item then
			link = H.Read("loot.link", GetLootSlotLink(slot))
			item = link and C_Item.GetItemInfoInstant(link)
		elseif slotType == Enum.LootSlotType.Currency then
			currency = H.Read("loot.currency", (select(4, GetLootSlotInfo(slot))))
		end
		if item or currency or slotType == Enum.LootSlotType.Money then
			local sources = { GetLootSourceInfo(slot) }
			local given = 0
			local own = (item or currency) and H.Read("loot.quantity", (select(3, GetLootSlotInfo(slot))))
			local one = #sources == 2 and own
			for j = 1, #sources, 2 do
				local guid, q = H.Read("loot.source", sources[j]), H.Read("loot.count", sources[j + 1])
				if one and guid then q = own end
				if guid and q then
					local rec = by[guid]
					if not rec then
						rec = { guid = guid, items = {}, currencies = {}, copper = 0 }
						by[guid] = rec
						recs[#recs + 1] = rec
					end
					if item then rec.items[item] = (rec.items[item] or 0) + q
					elseif currency then rec.currencies[currency] = (rec.currencies[currency] or 0) + q
					else rec.copper = rec.copper + q end
					given = given + q
					if item then
						local suffix, bonus = variant(link)
						if suffix or bonus then variants[#variants + 1] = { guid = guid, item = item, suffix = suffix, bonus = bonus } end
					end
				else
					hid = hid + 1
				end
			end
			if own and own ~= given then odd = odd + 1 end
		elseif slotType == Enum.LootSlotType.None then
			taken = taken + 1
		else
			hid = hid + 1
		end
	end
	local group = H.Group()
	local map, x, y = H.Place()
	for _, rec in ipairs(recs) do
		rec.src, rec.id = H.Parse(rec.guid)
	end
	-- the cast is this window's only if every source is what that cast opens
	if spell then
		for _, rec in ipairs(recs) do
			if not opens(spell, rec.src, rec.guid) then
				H.Count("cast.other")
				spell = nil
				break
			end
		end
	end
	for _, rec in ipairs(recs) do
		local unit = not fishing and not spell and rec.src == "npc" and H.UnitOf(rec.guid)
		local alive = unit and H.Read("loot.dead", UnitIsDead(unit)) == false
		rec.window = fishing and "fish" or spell or alive and "living" or rec.src == "npc" and "kill" or rec.src == "item" and "item" or "open"
		rec.odd = odd > 0 and odd or nil
		rec.group, rec.map, rec.x, rec.y = group, map, x, y
		rec.rank = HARVESTED[rec.window] and H.HarvestRank() or nil
		rec.facing = fishing and facing or nil
		rec.area = fishing and H.Areas(map, x, y) or nil
		rec.cast = spell and castGUID0 or nil
		rec.age = spell and castAt and math.floor((GetTime() - castAt) * 10 + 0.5) / 10 or nil
		rec.taken = taken > 0 and taken or nil
		rec.hid = hid > 0 and hid or nil
		if rec.src == "item" then
			windowItem = true
			rec.left = C_Item.GetItemCount(rec.id)
		elseif rec.src == "npc" then
			H.Tap(rec.guid)
		end
	end
	for _ = 1, M.Window(H.model, GetServerTime(), group, recs) do H.Count("loot.again") end
	for _, v in ipairs(variants) do
		local src, id = H.Parse(v.guid)
		H.Write({ kind = "variant", window = by[v.guid].window, src = src, id = id, item = v.item, suffix = v.suffix, bonus = v.bonus })
	end
	return true
end

-- READY first; OPENED when READY saw nothing
local function ready()
	if not windowRead then windowRead = read(false) end
end
local function opened()
	if not windowRead then windowRead = read(true) end
end

-- a cast that ended without success: the window that follows is not its
local function failed(_, guid)
	if castGUID and H.Read("cast.guid", guid) == castGUID then cast, castGUID = nil, nil end
end

-- The journal holds only the error code and an install-local number. A template
-- like ERR_SPELL_FAILED_S ("%s") cannot reproduce what the player saw.
local function messageID(words)
	if not (HarvestDB and HarvestDB.on and words and words ~= "") then return end
	local messages = HarvestDB.messages or {}
	HarvestDB.messages = messages
	for i, text in ipairs(messages) do if text == words then return i end end
	messages[#messages + 1] = words
	return #messages
end

function H.ErrorText(id)
	return HarvestDB and HarvestDB.messages and HarvestDB.messages[id]
end

local function balk(kind, message)
	local src, id = H.Parse(H.Read("balk.guid", UnitGUID("softinteract")))
	if src ~= "object" then return end
	local name = H.Read("balk.name", (GetGameMessageInfo(H.Read("balk.type", kind) or -1)))
	local map, x, y = H.Place()
	H.Write({ kind = "balk", src = src, id = id, error = name, messageID = messageID(H.Read("balk.message", message)), map = map, x = x, y = y })
end

H.Events("Windows", {
	UI_ERROR_MESSAGE = balk,
	PLAYER_LOGIN = readProfessions,
	SKILL_LINES_CHANGED = readProfessions,
	UNIT_SPELLCAST_SUCCEEDED = function(_, guid, spell)
		spell = H.Read("cast.spell", spell)
		cast = spell and gatherSpell[spell]
		castGUID = cast and H.Read("cast.guid", guid)
		if not castGUID or not aim or aim.cast ~= castGUID then aim = nil end
		castAt = GetTime()
		if spell and fishSpell[spell] then
			local f = H.Read("fish.facing", GetPlayerFacing())
			facing = f and math.floor(f * 1000 + 0.5) / 1000
		end
	end,
	UNIT_SPELLCAST_SENT = function(_, target, guid)
		cast, castGUID = nil, nil
		aim = { cast = H.Read("cast.guid", guid), name = H.Read("aim.name", target),
			soft = H.Read("aim.soft", UnitGUID("softinteract")), softName = H.Read("aim.softname", (UnitName("softinteract"))),
			target = H.Read("aim.target", UnitGUID("target")), targetName = H.Read("aim.targetname", (UnitName("target"))) }
	end,
	UNIT_SPELLCAST_FAILED = failed,
	UNIT_SPELLCAST_INTERRUPTED = failed,
	LOOT_READY = ready,
	LOOT_OPENED = opened,
	LOOT_CLOSED = function()
		local tie = M.Shut(H.model, GetServerTime(), H.Group(), can, true)
		if tie == "wait" then
			local pending = H.model.empty
			C_Timer.After(0.5, function()
				if H.model.empty ~= pending then return end
				local settled = M.Shut(H.model, GetServerTime(), H.Group(), can)
				if settled then H.Count("empty." .. settled) end
			end)
		elseif tie then H.Count("empty." .. tie) end
		M.Closed(H.model, windowRead and windowItem)
		windowRead = false
		cast, castGUID = nil, nil
	end,
}, { UNIT_SPELLCAST_SUCCEEDED = "player", UNIT_SPELLCAST_SENT = "player", UNIT_SPELLCAST_FAILED = "player",
	UNIT_SPELLCAST_INTERRUPTED = "player" })
