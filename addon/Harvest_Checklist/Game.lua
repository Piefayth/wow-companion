-- The game as this addon reads it: every value from the game's API passes here, and only here
-- (tools/luarules.py's game-read rule holds every other file of the addon to it). What the game
-- hides is unknown (nil), never compared, joined or indexed: in a battleground, an instance or a
-- fight it answers with secret values (issecretvalue), and comparing one throws ("attempt to
-- compare a secret value", a creature's tooltip text in a battleground, 2026-12-04). An answer
-- missing a part (a tooltip with no second line, a map with no info) is unknown in that part
-- alone (the nil tooltip line a hasty fix indexed, the same day). A call the game refuses
-- (an error) is unknown too. As Harvest's H.Read, one boundary for the whole addon. The window
-- test's and tools/book_replay.py's stand-ins of the game answer with secret values (throwing at any
-- use but issecretvalue) and tooltips of every shape, so a read past this file fails there.
HarvestChecklist = HarvestChecklist or {}
local R = {}
HarvestChecklist.Game = R

local secret = issecretvalue or function() return false end

-- v itself when the game shows it, else nil
local function known(v)
	if v == nil or secret(v) then return nil end
	return v
end
local function num(v)
	v = known(v)
	return type(v) == "number" and v or nil
end
local function str(v)
	v = known(v)
	if type(v) ~= "string" or v == "" then return nil end
	return v
end
local function bool(v)
	v = known(v)
	if v == nil then return nil end
	return v and true or false
end
-- fn's answers, each as the game gave it (or nothing when fn is absent or refused); no table
-- made, as the walking maps' read asks some calls tens of thousands of times
local function answers(ok, ...)
	if ok then return ... end
end
local function ask(fn, ...)
	if type(fn) ~= "function" then return end
	return answers(pcall(fn, ...))
end
-- a table the game gave, read field by field: t when it is a plain table, else nil
local function tab(t)
	t = known(t)
	return type(t) == "table" and t or nil
end

-- a text another addon handed over that may be the game's (a provider reading a tooltip): itself
-- when a plain, shown, non-empty string, else nil
R.Text = str

-- Maps --------------------------------------------------------------------------------------

-- a map's info: { mapID, name, mapType, parentMapID }, each nil when hidden; nil with no ID
local function mapInfo(info)
	info = tab(info)
	local id = info and num(info.mapID)
	if not id then return nil end
	return { mapID = id, name = str(info.name), mapType = num(info.mapType), parentMapID = num(info.parentMapID) }
end
function R.MapInfo(map) return mapInfo((ask(C_Map.GetMapInfo, map))) end
-- the map the game puts at x, y (0-1) of map
function R.MapAt(map, x, y) return mapInfo((ask(C_Map.GetMapInfoAtPosition, map, x, y))) end
-- the same map's ID alone, no table made (the walking maps' read asks it of every cell)
function R.MapIDAt(map, x, y)
	local info = tab((ask(C_Map.GetMapInfoAtPosition, map, x, y)))
	return info and num(info.mapID)
end
-- the maps inside map
function R.MapChildren(map)
	local out = {}
	for _, c in ipairs(tab((ask(C_Map.GetMapChildrenInfo, map))) or {}) do out[#out + 1] = mapInfo(c) end
	return out
end
-- map's size in yards: w, h (nil, nil for none)
function R.MapSize(map)
	local w, h = ask(C_Map.GetMapWorldSize, map)
	return num(w), num(h)
end
-- where map lies on onMap: x0, x1, y0, y1 (0-1), or nil
function R.MapRect(map, onMap)
	local x0, x1, y0, y1 = ask(C_Map.GetMapRectOnMap, map, onMap)
	x0, x1, y0, y1 = num(x0), num(x1), num(y0), num(y1)
	if not (x0 and x1 and y0 and y1) then return nil end
	return x0, x1, y0, y1
end
-- map's top left in the world: the instance map it lies on, and x (north), y (west); or nil
function R.MapOrigin(map)
	local inst, pos = ask(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(0, 0))
	pos = tab(pos)
	local x, y = pos and num(pos.x), pos and num(pos.y)
	inst = num(inst)
	if not (inst and x and y) then return nil end
	return inst, x, y
end
-- the map the game puts the player on
function R.PlayerMap() return num((ask(C_Map.GetBestMapForUnit, "player"))) end
-- the player's place on map: x, y (0-1), or nil
function R.PlayerPlace(map)
	local pos = tab((ask(C_Map.GetPlayerMapPosition, map, "player")))
	local x, y = pos and num(pos.x), pos and num(pos.y)
	if not (x and y) then return nil end
	return x, y
end
-- the way the player faces, radians; nil when hidden
function R.Facing() return num((ask(GetPlayerFacing))) end

-- a map's art layers: { { layerWidth, layerHeight, tileWidth, tileHeight, minScale, maxScale } },
-- nil for a map with none (or one the game hides a size of)
function R.ArtLayers(map)
	local layers = tab((ask(C_Map.GetMapArtLayers, map)))
	if not (layers and layers[1]) then return nil end
	local out = {}
	for i, l in ipairs(layers) do
		l = tab(l)
		local w, h, tw, th = l and num(l.layerWidth), l and num(l.layerHeight), l and num(l.tileWidth), l and num(l.tileHeight)
		if not (w and h and tw and th and tw > 0 and th > 0) then return nil end
		out[i] = { layerWidth = w, layerHeight = h, tileWidth = tw, tileHeight = th,
			minScale = num(l.minScale) or 1, maxScale = num(l.maxScale) or 1 }
	end
	return out
end
-- a layer's tiles, row by row: file IDs (a hidden one nil, its tile left bare)
function R.ArtTiles(map, layer)
	local out = {}
	local files = tab((ask(C_Map.GetMapArtLayerTextures, map, layer))) or {}
	for i = 1, #files do out[i] = known(files[i]) end
	return out
end
-- the explored overlays of map: { textureWidth, textureHeight, offsetX, offsetY, onTop, files }
-- (those shown only by the mouse left out)
function R.Explored(map)
	local out = {}
	for _, o in ipairs(tab((ask(C_MapExplorationInfo.GetExploredMapTextures, map))) or {}) do
		o = tab(o)
		local w, h, x, y = o and num(o.textureWidth), o and num(o.textureHeight), o and num(o.offsetX), o and num(o.offsetY)
		if w and h and x and y and not bool(o.isShownByMouseOver) then
			local files = {}
			for i, f in ipairs(tab(o.fileDataIDs) or {}) do files[i] = known(f) end
			out[#out + 1] = { textureWidth = w, textureHeight = h, offsetX = x, offsetY = y, onTop = bool(o.isDrawOnTopLayer), files = files }
		end
	end
	return out
end
-- Blizzard's highlight art of the zone at x, y of map: file, atlas, px, py, tx, ty, cx, cy
-- (nil when none or any part hidden)
function R.Highlight(map, x, y)
	local file, atlas, px, py, tx, ty, cx, cy = ask(C_Map.GetMapHighlightInfoAtPosition, map, x, y)
	file, atlas = known(file), str(atlas)
	px, py, tx, ty, cx, cy = num(px), num(py), num(tx), num(ty), num(cx), num(cy)
	if not (px and py and tx and ty and cx and cy) then return nil end
	return file, atlas, px, py, tx, ty, cx, cy
end
-- an atlas's size: width, height, or nil when the game has no such atlas
function R.Atlas(name)
	local info = tab((ask(C_Texture.GetAtlasInfo, name)))
	local w, h = info and num(info.width), info and num(info.height)
	if not (w and h) then return nil end
	return w, h
end

-- Addons and data -------------------------------------------------------------------------------

-- whether an addon of that name is installed, loaded or not
function R.AddOnExists(name)
	local got, _, _, _, reason = ask(C_AddOns.GetAddOnInfo, name)
	return str(got) ~= nil and known(reason) ~= "MISSING"
end
-- load the load-on-demand addon of that name: true when it is loaded
function R.LoadAddOn(name) return bool((ask(C_AddOns.LoadAddOn, name))) == true end
-- the bytes a string of zlib in base64 holds, or nil
function R.Inflate(s)
	local b = str((ask(C_EncodingUtil.DecodeBase64, s)))
	return b and str((ask(C_EncodingUtil.DecompressString, b, Enum.CompressionMethod.Zlib)))
end

-- Items, spells, currencies, quests -------------------------------------------------------------

function R.ItemName(id) return str((ask(C_Item.GetItemNameByID, id))) end
function R.ItemQuality(id) return num((ask(C_Item.GetItemQualityByID, id))) end
function R.ItemIcon(id) return known((ask(C_Item.GetItemIconByID, id))) end
-- the item's type, as GetItemInfoInstant's second answer ("Consumable", "Trade Goods"...)
function R.ItemType(id) return str((select(2, ask(C_Item.GetItemInfoInstant, id)))) end
-- the game asked for the item's data (ITEM_DATA_LOAD_RESULT tells when it comes)
function R.LoadItem(id) ask(C_Item.RequestLoadItemDataByID, id) end
-- Where the character's own of an item are, the one answer every page gives (the item page's Yours,
-- the Market's): { worn (equipped: the gear's slots and the bags' own slots), bags, bank (as the
-- game last read it: the bank's contents change only while it is open; nil when the game will not
-- say) }, nil when hidden. GetItemCount's plain count is the bags with everything equipped: a helm on
-- the head, and a bag or quiver in a bag slot (measured 2026-12-06: an equipped Light Quiver and Green
-- Silk Pack counted 1 each, the player's photos). The bank's own bag slots are not read: unmeasured.
function R.ItemHeld(id)
	local held, withBank = num((ask(C_Item.GetItemCount, id, false))), num((ask(C_Item.GetItemCount, id, true)))
	if not held then return nil end
	local worn = 0
	local function at(slot)
		if slot and num((ask(GetInventoryItemID, "player", slot))) == id then worn = worn + 1 end
	end
	for slot = 1, 19 do at(slot) end
	for bag = 1, num(NUM_TOTAL_EQUIPPED_BAG_SLOTS) or num(NUM_BAG_SLOTS) or 0 do
		at(num((ask(C_Container.ContainerIDToInventoryID, bag))))
	end
	return { worn = worn, bags = math.max(0, held - worn), bank = withBank and math.max(0, withBank - held) or nil }
end
-- whether the bank's window is open now (its contents then read as they are)
function R.BankOpen()
	local t = Enum.PlayerInteractionType and Enum.PlayerInteractionType.Banker
	return t ~= nil and bool(ask(C_PlayerInteractionManager.IsInteractingWithNpcOfType, t)) == true
end
-- what the game says an item is (C_Item.GetItemInfo's answers): { quality, level (item level), minLevel,
-- kind, subKind (its class and subclass names), slot (the equip slot's name, as the game names
-- INVTYPE_*), sell (what a vendor pays for one) }, each nil when hidden or none; nil while the game
-- has not answered (its data not loaded yet)
function R.ItemInfo(id)
	local name, _, quality, level, minLevel, kind, subKind, _, equipLoc, _, sell = ask(C_Item.GetItemInfo, id)
	if not str(name) then return nil end
	local loc = str(equipLoc)
	return { quality = num(quality), level = num(level), minLevel = num(minLevel), kind = str(kind), subKind = str(subKind),
		slot = loc and str(_G[loc]) or nil, sell = num(sell) }
end
-- a quality's name ("Uncommon": ITEM_QUALITYn_DESC), nil when unknown
function R.QualityName(q) return q and str(_G["ITEM_QUALITY" .. q .. "_DESC"]) or nil end
-- an item's tooltip as the game gives it (C_TooltipInfo.GetHyperlink, its vendor price left out), its
-- lines in order: { left, right, kind, colour, rightColour } (left and right the line's words, nil
-- when hidden or none; kind the line's type by its name in Enum.TooltipDataLineType, "ItemBinding",
-- "EquipSlot"..., nil when unknown; colour and rightColour the game's own for each side, { r, g, b },
-- nil when it gives none); {} when the game has none
function R.ItemTooltip(id)
	local out, kinds = {}, {}
	for name, v in pairs(Enum and Enum.TooltipDataLineType or {}) do kinds[v] = name end
	local data = tab((ask(C_TooltipInfo.GetHyperlink, ("item:%d"):format(id), nil, nil, true)))
	for i, line in ipairs(data and tab(data.lines) or {}) do
		line = tab(line)
		local kind = line and num(line.type)
		local function colour(c)
			c = tab(c)
			local r, g, b = c and num(c.r), c and num(c.g), c and num(c.b)
			return r and g and b and { r, g, b } or nil
		end
		out[i] = { left = line and str(line.leftText), right = line and str(line.rightText), kind = kind and kinds[kind],
			colour = line and colour(line.leftColor), rightColour = line and colour(line.rightColor) }
	end
	return out
end
-- The map's own lists (the world map's providers'): its flight points as the game lists them for the
-- character playing (C_TaxiMap.GetTaxiNodesForMap): { [node] = { name, known (not isUndiscovered) } },
-- each part nil when hidden; a point of interest's name (C_AreaPoiInfo.GetAreaPOIInfo); each nil when
-- the game does not name it
function R.TaxiNodes(map)
	local out = {}
	for _, info in ipairs(tab((ask(C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap, map))) or {}) do
		info = tab(info)
		local node = info and num(info.nodeID)
		if node then
			local hidden = bool(info.isUndiscovered)
			out[node] = { name = str(info.name), known = hidden ~= nil and not hidden or nil }
		end
	end
	return out
end
function R.AreaPoiName(map, poi)
	local info = tab((ask(C_AreaPoiInfo and C_AreaPoiInfo.GetAreaPOIInfo, map, poi)))
	return info and str(info.name)
end
-- a faction's name (C_Reputation.GetFactionDataByID), nil when the game does not name it
function R.FactionName(id)
	local data = tab((ask(C_Reputation and C_Reputation.GetFactionDataByID, id)))
	return data and str(data.name)
end
-- a slash command's word as the game's client names it (SLASH_TARGET_EXACT1: "/targetexact"), nil when
-- unknown
function R.SlashWord(name) return str(_G["SLASH_" .. name .. "1"]) end
-- a game message's text by its name (an error Harvest's balk line names: ERR_USE_LOCKED_WITH_SPELL_S),
-- the game's format with its blanks; nil when the game has none
function R.GameText(name) return name and str(_G[name]) or nil end
-- whether the character playing knows a spell (a lesson's: C_SpellBook.IsSpellKnown), nil when the game
-- does not say
function R.SpellKnown(spell) return bool((ask(C_SpellBook and C_SpellBook.IsSpellKnown, spell))) end
-- an instance difficulty's name (GetDifficultyInfo's first: "Normal", "Heroic"), nil when unknown
function R.DifficultyName(id) return str((ask(GetDifficultyInfo, id))) end
-- an item's name by its link (a variant: its suffix's name with it, once the client has it), nil when not
function R.ItemLinkName(link) return str((ask(C_Item.GetItemInfo, link))) end
-- a recipe's colour by the game's name of it (Enum.TradeskillRelativeDifficulty's: Optimal, Medium,
-- Easy, Trivial), nil when unknown
function R.CraftColorName(c)
	for name, v in pairs(Enum and Enum.TradeskillRelativeDifficulty or {}) do
		if num(v) == c then return name end
	end
end
-- Enum.FlightPathState's value of a state by its name ("Reachable"), nil when the game has none
function R.FlightState(name) return num(Enum and Enum.FlightPathState and Enum.FlightPathState[name]) end
-- a flight point's faction (Enum.FlightPathFaction) as the game names the side: Horde's or the
-- Alliance's (FACTION_HORDE, FACTION_ALLIANCE); nil for a neutral one or none
function R.FlightFactionName(f)
	local e = Enum and Enum.FlightPathFaction
	if not (e and f) then return nil end
	if f == num(e.Horde) then return str(FACTION_HORDE) end
	if f == num(e.Alliance) then return str(FACTION_ALLIANCE) end
end
-- what a vendor pays for one (GetItemInfo's eleventh), nil when unknown
function R.ItemSellPrice(id) return num((select(11, ask(C_Item.GetItemInfo, id)))) end
function R.SpellName(id) return str((ask(C_Spell.GetSpellName, id))) end
-- a standing's name as the game shows it (4 "Neutral" .. 8 "Exalted": FACTION_STANDING_LABELn)
function R.StandingName(n) return str(_G["FACTION_STANDING_LABEL" .. n]) end
-- a skill line's name as the game shows it ("Leatherworking"), nil when unknown
function R.SkillLineName(line) return str((ask(C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillDisplayName, line))) end
-- a recipe as the game's own schematic gives it: { name, makes (item ID), takes = { [itemID] = how
-- many } }, nil when the game gives none (C_TradeSkillUI.GetRecipeSchematic, the reagents its
-- window lists)
function R.Recipe(spell)
	local s = tab((ask(C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic, spell, false)))
	if not s then return nil end
	local out = { name = str(s.name), makes = num(s.outputItemID), takes = {} }
	for _, slot in ipairs(tab(s.reagentSlotSchematics) or {}) do
		slot = tab(slot)
		local need = slot and num(slot.quantityRequired)
		for _, r in ipairs(slot and tab(slot.reagents) or {}) do
			local id = tab(r) and num(r.itemID)
			if id then out.takes[id] = need or 1 end
		end
	end
	return out
end
function R.SpellIcon(id) return known((ask(C_Spell.GetSpellTexture, id))) end
-- a currency's icon file
function R.CurrencyIcon(id)
	local info = tab((ask(C_CurrencyInfo.GetCurrencyInfo, id)))
	return info and known(info.iconFileID)
end
-- copper as the game's coin text ("1|TInterface...|t 2..."); nil when refused
function R.Coins(copper) return str((ask(C_CurrencyInfo.GetCoinTextureString, copper))) end
function R.QuestTitle(q) return str((ask(C_QuestLog.GetTitleForQuestID, q))) end
-- the game asked for the quest's data (QUEST_DATA_LOAD_RESULT tells when it comes)
function R.LoadQuest(q) ask(C_QuestLog.RequestLoadQuestByID, q) end
-- this character's state of quest q: true, false, or nil when hidden
function R.QuestDone(q) return bool((ask(C_QuestLog.IsQuestFlaggedCompleted, q))) end
function R.QuestReady(q) return bool((ask(C_QuestLog.ReadyForTurnIn, q))) end
function R.OnQuest(q) return bool((ask(C_QuestLog.IsOnQuest, q))) end
-- a currency's name; nil when unknown
function R.CurrencyName(id)
	local info = tab((ask(C_CurrencyInfo.GetCurrencyInfo, id)))
	return info and str(info.name)
end
-- a quest line's name as the game gives it on map (C_QuestLine.GetQuestLineInfo); nil when unknown
function R.QuestLineName(q, map)
	local info = tab((ask(C_QuestLine and C_QuestLine.GetQuestLineInfo, q, map)))
	return info and str(info.questLineName)
end
-- objective i of quest q in the game's words (its text, as the quest log gives it for a quest the
-- character holds), without the count the game puts in it (WC.ObjectiveName); nil when none
function R.QuestObjective(q, i)
	local list = tab((ask(C_QuestLog.GetQuestObjectives, q)))
	local o = list and tab(list[i])
	local text = o and str(o.text)
	return text and (WC.ObjectiveName(text)) or nil
end
-- a creature type's name (UnitCreatureType's ID: "Beast"); nil when unknown. C_CreatureInfo's two
-- reads are tier read, measured live on Forever 2026-12-05 (GetCreatureTypeInfo(1).name "Beast",
-- GetClassInfo(1) "Warrior"; docs/api-useful.md)
function R.CreatureTypeName(id)
	local info = tab((ask(C_CreatureInfo and C_CreatureInfo.GetCreatureTypeInfo, id)))
	return info and str(info.name)
end
-- a class's name (UnitClassBase's ID: "Warrior"); nil when unknown
function R.ClassName(id)
	local info = tab((ask(C_CreatureInfo and C_CreatureInfo.GetClassInfo, id)))
	return info and str(info.className)
end
-- an area's name (AreaTable's: a zone or a part of one); nil when unknown
function R.AreaName(id) return str((ask(C_Map.GetAreaInfo, id))) end
-- the character's race ID (UnitRace's third); nil when hidden
function R.PlayerRace() return num((select(3, ask(UnitRace, "player")))) end

-- Holidays ------------------------------------------------------------------------------------

-- a holiday's name (eventID as Harvest's Holidays.lua records it) as the game's calendar gives it:
-- found among the days of the months the calendar holds (the one it is set to and those round it,
-- as Blizzard's calendar reads a day), kept once found; nil while the calendar holds it on no day
-- it has (a holiday months away), asked again after RETRY seconds
local holidayNames, holidayMissed = {}, {}
local RETRY = 60
function R.HolidayName(id)
	if holidayNames[id] then return holidayNames[id] end
	local now = GetTime()
	if holidayMissed[id] and now - holidayMissed[id] < RETRY then return nil end
	holidayMissed[id] = now
	for offset = -1, 1 do
		local cal = C_Calendar or {}
		local month = tab((ask(cal.GetMonthInfo, offset)))
		local days = month and num(month.numDays) or 0
		for day = 1, days do
			for i = 1, num((ask(cal.GetNumDayEvents, offset, day))) or 0 do
				local e = tab((ask(cal.GetDayEvent, offset, day, i)))
				if e and known(e.calendarType) == "HOLIDAY" then
					local eid, title = num(e.eventID), str(e.title)
					if eid and title then holidayNames[eid] = title end
				end
			end
		end
	end
	return holidayNames[id]
end

-- The player and the game's settings -----------------------------------------------------------

-- the player's class token ("WARRIOR") and faction ("Horde", "Alliance"), nil when hidden
function R.PlayerClass() return str((select(2, ask(UnitClass, "player")))) end
function R.PlayerFaction() return str((ask(UnitFactionGroup, "player"))) end
function R.CVar(name) return known((ask(C_CVar.GetCVar, name))) end
-- the creature ID of a unit (its GUID's: Creature-0-server-instance-zone-ID-spawn), nil for none or hidden
function R.UnitNpc(unit)
	local guid = str((ask(UnitGUID, unit)))
	return guid and tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")) or nil
end

-- a creature's tooltip from the game's cache, its lines in order: { text, type } (text a plain
-- string or nil when hidden or empty, type the line's kind or nil); {} when the game has none
function R.CreatureTooltip(id)
	local out = {}
	local data = tab((ask(C_TooltipInfo.GetHyperlink, ("unit:Creature-0-0-0-0-%d-0000000000"):format(id))))
	for i, line in ipairs(data and tab(data.lines) or {}) do
		line = tab(line)
		out[i] = { text = line and str(line.leftText), type = line and num(line.type) }
	end
	return out
end

-- The pad's sticks: the left (walking) stick's x, y and the right (camera) stick's, 0 when centred
function R.Sticks()
	local state = tab((ask(C_GamePad.GetDeviceMappedState, (ask(C_GamePad.GetActiveDeviceID)))))
	local lx, ly, rx, ry = 0, 0, 0, 0
	for i, stick in ipairs(state and tab(state.sticks) or {}) do
		stick = tab(stick)
		local name = str((ask(C_GamePad.StickIndexToConfigName, i - 1)))
		local x, y = stick and num(stick.x) or 0, stick and num(stick.y) or 0
		if name == "Movement" then lx, ly = x, y
		elseif name == "Camera" then rx, ry = x, y end
	end
	return lx, ly, rx, ry
end
