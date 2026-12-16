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
-- slots is an "empty" line (the cast's kind or fishing, the place and the group, as a loot line's): a gather or catch that
-- gave nothing is a trial too. Empty windows without a source stay unnamed.
-- A change in another corpse's loot state cannot identify an empty window.
-- Variants belong to accepted sources only.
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
local function opens(kind, src, guid, aim)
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
local window

local function resetWindows()
	window, cast, castGUID, castAt, aim, facing = nil, nil, nil, nil, nil, nil
end
H.Hook("beforeSwitch", "Windows", resetWindows)

-- What the cast that opened an empty window was aimed at: the soft target or the target as the cast
-- was sent, the one whose name is the name the cast was sent at (a gathering clicked with the mouse is
-- sent at what was clicked, whatever the soft target), still the same unit at the window, and of the
-- kind the cast opens; else none
-- (a guess is no source)
local function aimed(cast, aim)
	if not (aim and aim.name and cast) then return nil end
	for _, u in ipairs({ { "softinteract", aim.soft, aim.softName }, { "target", aim.target, aim.targetName } }) do
		local guid, name = u[2], u[3]
		if guid and name == aim.name and H.Read("empty.now", UnitGUID(u[1])) == guid then
			local src, id = H.Parse(guid)
			if opens(cast, src, guid, aim) and (src ~= "npc" or H.Read("empty.controlled", UnitPlayerControlled(u[1])) == false) then
				return src, id
			end
		end
	end
end

-- Keep complete slots across READY and OPENED. Only an entirely readable
-- slot can contribute quantities, and each slot contributes at most once.
local function slot(i)
	local kind = H.Read("loot.type", GetLootSlotType(i))
	if kind == Enum.LootSlotType.None then return false end
	local item, link, currency, own
	if kind == Enum.LootSlotType.Item then
		link = H.Read("loot.link", GetLootSlotLink(i))
		item = link and H.Read("loot.item", C_Item.GetItemInfoInstant(link))
		if not item then return end
	elseif kind == Enum.LootSlotType.Currency then
		currency = H.Read("loot.currency", (select(4, GetLootSlotInfo(i))))
		if not currency then return end
	elseif kind ~= Enum.LootSlotType.Money then return end
	if item or currency then
		own = H.Read("loot.quantity", (select(3, GetLootSlotInfo(i))))
		if not own then return end
	end
	local sources = { GetLootSourceInfo(i) }
	if #sources == 0 or #sources % 2 ~= 0 then return end
	local given = 0
	for j = 1, #sources, 2 do
		local guid = H.Read("loot.source", sources[j])
		local q = #sources == 2 and own or H.Read("loot.count", sources[j+1])
		if not guid or not q then return end
		sources[j+1] = q
		given = given + q
	end
	return { item=item, link=link, currency=currency, sources=sources, odd=own and own ~= given }
end

local function read(final, closing)
	if not window then
		local map, x, y = H.Place()
		window = { slots={}, count=0, map=map, x=x, y=y, group=H.Group(), spell=cast, guid=castGUID,
			aim=aim, facing=facing, age=castAt and math.floor((GetTime()-castAt)*10+0.5)/10 }
		cast, castGUID, aim, castAt, facing = nil, nil, nil, nil, nil
	end
	if window.read then return end
	local count
	if not closing then
		count = H.Read("loot.slots", GetNumLootItems())
		if window.fishing == nil then window.fishing = H.Read("loot.fishing", IsFishingLoot()) end
		window.count = math.max(window.count, count or 0)
		for i = 1, count or 0 do
			if not window.slots[i] then window.slots[i] = slot(i) end
		end
	end
	local fishing, spell = window.fishing, window.spell
	local map, x, y = window.map, window.x, window.y
	if window.count == 0 then
		if not final then return end
		if count ~= 0 then return H.Count("loot.unresolved") end
		window.read = true
		local src, id = aimed(spell, window.aim)
		H.Write({ kind = "empty", window = fishing and "fish" or spell, map = map, x = x, y = y,
			rank = HARVESTED[spell] and H.HarvestRank() or nil, src = src, id = id, group = window.group })
		return
	end
	local by, recs, hid, odd, taken = {}, {}, 0, 0, 0
	for i = 1, window.count do
		local s = window.slots[i]
		if not s then
			if not final then return end
			if s == false then taken = taken + 1 else hid = hid + 1 end
		else
			if s.odd then odd = odd + 1 end
			for j = 1, #s.sources, 2 do
				local guid, q = s.sources[j], s.sources[j+1]
				local rec = by[guid]
				if not rec then
					rec = { guid=guid, items={}, currencies={}, copper=0 }
					by[guid] = rec
					recs[#recs+1] = rec
				end
				if s.item then
					rec.items[s.item] = (rec.items[s.item] or 0) + q
					local suffix, bonus = variant(s.link)
					if suffix or bonus then
						rec.variants = rec.variants or {}
						rec.variants[#rec.variants+1] = { item=s.item, suffix=suffix, bonus=bonus }
					end
				elseif s.currency then rec.currencies[s.currency] = (rec.currencies[s.currency] or 0) + q
				else rec.copper = rec.copper + q end
			end
		end
	end
	if #recs == 0 then recs[1] = { items={}, currencies={} } end
	window.read = true
	local group = window.group
	for _, rec in ipairs(recs) do
		rec.src, rec.id = H.Parse(rec.guid)
		if rec.src == "npc" then
			local unit = H.UnitOf(rec.guid)
			if unit and H.Read("loot.controlled", UnitPlayerControlled(unit)) == false then
				rec.dead = H.Read("loot.dead", UnitIsDead(unit))
			else
				rec.src, rec.id = nil, nil
			end
		end
	end
	-- the cast is this window's only if every source is what that cast opens
	if spell then
		for _, rec in ipairs(recs) do
			if not opens(spell, rec.src, rec.guid, window.aim) then
				H.Count("cast.other")
				spell = nil
				break
			end
		end
	end
	for _, rec in ipairs(recs) do
		if rec.src == "npc" and not spell and rec.dead == nil then rec.src, rec.id = nil, nil end
		rec.window = fishing and "fish" or spell or rec.src == "npc" and (rec.dead and "kill" or "living")
			or rec.src == "item" and "item" or rec.src and "open" or "unknown"
		rec.dead = nil
		rec.odd = odd > 0 and odd or nil
		rec.group, rec.map, rec.x, rec.y = group, map, x, y
		rec.rank = HARVESTED[rec.window] and H.HarvestRank() or nil
		rec.facing = fishing and window.facing or nil
		rec.area = fishing and H.Areas(map, x, y) or nil
		rec.cast = spell and window.guid or nil
		rec.age = spell and window.age or nil
		rec.taken = taken > 0 and taken or nil
		rec.hid = hid > 0 and hid or nil
		if rec.src == "item" then
			window.item = true
		elseif rec.src == "npc" then
			H.Tap(rec.guid)
		end
	end
	for _ = 1, M.Window(H.Session(), GetServerTime(), group, recs) do H.Count("loot.again") end
end

local function finishWindows()
	if window and not window.read then read(true, true) end
end
H.Hook("logout", "Windows", finishWindows)

-- a cast that ended without success: the window that follows is not its
local function failed(_, guid)
	if castGUID and H.Read("cast.guid", guid) == castGUID then cast, castGUID = nil, nil end
end

-- The journal holds only the error code and an install-local number. A template
-- like ERR_SPELL_FAILED_S ("%s") cannot reproduce what the player saw.
local function messageID(words)
	if not (H.Recording() and words and words ~= "") then return end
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
	LOOT_READY = function() read(false) end,
	LOOT_OPENED = function() read(true) end,
	LOOT_CLOSED = function()
		finishWindows()
		M.Closed(H.Session(), window and window.item)
		window = nil
	end,
}, { UNIT_SPELLCAST_SUCCEEDED = "player", UNIT_SPELLCAST_SENT = "player", UNIT_SPELLCAST_FAILED = "player",
	UNIT_SPELLCAST_INTERRUPTED = "player" })
