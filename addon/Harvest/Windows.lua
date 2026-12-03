-- Loot windows: one record per source GUID of the window (area loot of several
-- corpses lands on each), read at LOOT_READY, before autoloot empties it, else at
-- LOOT_OPENED. The kind of window comes from the cast that opened it, never from
-- its contents: skin, herb, mine, pick, disenchant; fishing from the game; with no
-- such cast a creature's is "kill", an item's "item" (a container), anything else
-- "open". Coin is told by the slot's type. A slot the game hid any part of is left
-- out, and every record of that window says how many were (hid): what it lists is
-- not all the window held.
--
-- A fishing window's source is the bobber (Fishing Bobber, object 35591, in all of them: the
-- audit, M17), never the school, and the game gives no object's place, so where the bobber
-- landed and whether it was a school are not readable. What is: the way the player faced as
-- the fishing cast went out (GetPlayerFacing, radians anticlockwise from north; none in an
-- instance), written with the catch as `facing`, so a reader can take the water's direction
-- from where the player stood.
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
local windowRead -- this window has been recorded
local windowItem -- and its loot came out of an item (a container)

local function read()
	local count = GetNumLootItems()
	if not count or count < 1 then return false end
	local fishing = IsFishingLoot()
	local spell = cast
	cast = nil
	windowItem = false
	local by, recs, hid = {}, {}, 0
	for slot = 1, count do
		local slotType = H.Read("loot.type", GetLootSlotType(slot))
		local item
		if slotType == Enum.LootSlotType.Item then
			local link = H.Read("loot.link", GetLootSlotLink(slot))
			item = link and C_Item.GetItemInfoInstant(link)
		end
		if item or slotType == Enum.LootSlotType.Money then
			local sources = { GetLootSourceInfo(slot) }
			for j = 1, #sources, 2 do
				local guid, q = H.Read("loot.source", sources[j]), H.Read("loot.count", sources[j + 1])
				if guid and q then
					local rec = by[guid]
					if not rec then
						rec = { guid = guid, items = {}, copper = 0 }
						by[guid] = rec
						recs[#recs + 1] = rec
					end
					if item then rec.items[item] = (rec.items[item] or 0) + q else rec.copper = rec.copper + q end
				else
					hid = hid + 1
				end
			end
		elseif slotType == nil or slotType == Enum.LootSlotType.Item then
			hid = hid + 1
		end
	end
	local group = H.Group()
	local map, x, y = H.Place()
	for _, rec in ipairs(recs) do
		rec.src, rec.id = H.Parse(rec.guid)
		rec.window = fishing and "fish" or spell or rec.src == "npc" and "kill" or rec.src == "item" and "item" or "open"
		rec.group, rec.map, rec.x, rec.y = group, map, x, y
		rec.rank = HARVESTED[rec.window] and H.HarvestRank() or nil
		rec.facing = fishing and facing or nil
		rec.hid = hid > 0 and hid or nil
		if rec.src == "item" then
			windowItem = true
			rec.left = C_Item.GetItemCount(rec.id)
		elseif rec.src == "npc" then
			H.Tap(rec.guid)
		end
	end
	M.Window(H.model, GetServerTime(), group, recs)
	return true
end

-- READY first; OPENED when READY saw nothing
local function shown()
	if not windowRead then windowRead = read() end
end

H.Events({
	PLAYER_LOGIN = readProfessions,
	SKILL_LINES_CHANGED = readProfessions,
	UNIT_SPELLCAST_SUCCEEDED = function(_, _, spell)
		spell = H.Read("cast.spell", spell)
		cast = spell and gatherSpell[spell]
		if spell and fishSpell[spell] then
			local f = H.Read("fish.facing", GetPlayerFacing())
			facing = f and math.floor(f * 1000 + 0.5) / 1000
		end
	end,
	LOOT_READY = shown,
	LOOT_OPENED = shown,
	LOOT_CLOSED = function()
		M.Closed(H.model, windowRead and windowItem)
		windowRead = false
		cast = nil
	end,
}, { UNIT_SPELLCAST_SUCCEEDED = "player" })
