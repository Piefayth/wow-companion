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
local R = HarvestChecklist.Game or {}
HarvestChecklist.Game = R

local secret = issecretvalue or function() return false end

-- Account for decoded payload bytes before deserializing a block.
function R.Pack(v)
	local bytes = C_EncodingUtil.SerializeCBOR(v)
	return C_EncodingUtil.EncodeBase64(C_EncodingUtil.CompressString(bytes, Enum.CompressionMethod.Deflate)), #bytes
end
function R.Unpack(s)
	local bytes = C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), Enum.CompressionMethod.Deflate)
	return C_EncodingUtil.DeserializeCBOR(bytes), #bytes
end
function R.InflatePlaces(s)
	return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), Enum.CompressionMethod.Zlib)
end
-- the game's build number and locale (what a checkpoint's answers of the game held for)
function R.Build() return (select(2, GetBuildInfo())) end
function R.Locale() return GetLocale() end

-- v itself when the game shows it, else nil
local function known(v)
	-- asked whether it is secret first: nothing else is done with a value before that, a comparison
	-- with nil too (nil is no secret, and comes back as itself)
	if secret(v) then return nil end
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
	if secret(v) then return nil end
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
function R.MapAt(map, x, y)
	if type(C_Map and C_Map.GetMapInfoAtPosition) ~= "function" then return false end
	return mapInfo((ask(C_Map.GetMapInfoAtPosition, map, x, y)))
end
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
	if type(C_Map and C_Map.GetMapRectOnMap) ~= "function" then return false end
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
-- the art map draws (C_Map.GetMapArtID: a phased version of a map draws another), nil when hidden;
-- its overlays are the client's tables' (MapOverlays.lua)
function R.MapArtID(map) return num((ask(C_Map.GetMapArtID, map))) end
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

-- Items, spells, currencies, quests -------------------------------------------------------------

function R.ItemName(id) return str((ask(C_Item.GetItemNameByID, id))) end
function R.ItemQuality(id) return num((ask(C_Item.GetItemQualityByID, id))) end
function R.ItemIcon(id) return ask(WC.ItemIcon, id) end
function R.ItemClass(id)
	local class, sub = select(6, ask(C_Item.GetItemInfoInstant, id))
	return num(class), num(sub)
end
function R.ItemType(id) return str((select(2, ask(C_Item.GetItemInfoInstant, id)))) end
-- an item's essentials as the game gives them, for a recipe's Makes line: { type, sub (its subtype:
-- "Leather"), slot (its equip slot's name: "Hands"), level (the level it needs), bind (C_Item's
-- bindType), known (the client has the item at all) }; each part nil while hidden or not yet sent
function R.ItemBasics(id)
	local out = {}
	local got, itemType, sub, loc = ask(C_Item.GetItemInfoInstant, id)
	out.known = num(got) ~= nil
	out.type, out.sub = str(itemType), str(sub)
	out.slot = R.GameText(str(loc))
	local name, _, _, _, minLevel, _, _, _, _, _, _, _, _, bindType = ask(C_Item.GetItemInfo, id)
	if str(name) then out.level, out.bind = num(minLevel), num(bindType) end
	return out
end
-- Camelot uses the family's DressUpItemLink. Its ShowUIPanel is protected in combat.
function R.Dressable(id)
	return type(DressUpItemLink) == "function" and known((ask(C_Item and C_Item.IsDressableItemByID, id))) == true
end
function R.TryOn(id)
	if not WC.InCombat() and R.Dressable(id) then ask(DressUpItemLink, "item:" .. id) end
end

-- ItemNames owns item retries. Give unanswered spell and quest requests the same
-- ten-second lifetime. A refusal or combat defers the read until access returns.
local waiting = { spell = {}, quest = {} }
local deferred = { spell = {}, quest = {}, item = {} }
local function request(kind, id, fn)
	local out = waiting[kind]
	if out and out[id] and GetTime() < out[id] then return end
	local ok, accepted
	if fn and not WC.InCombat() then ok, accepted = pcall(fn, id) end
	if not ok or bool(accepted) == false then
		deferred[kind][id] = true
		return
	end
	deferred[kind][id] = nil
	if out then out[id] = GetTime() + 10 end
end
function R.LoadSpell(id)
	if not bool((ask(C_Spell and C_Spell.IsSpellDataCached, id))) then
		request("spell", id, C_Spell and C_Spell.RequestLoadSpellData)
	end
end
function R.LoadItem(id) request("item", id, WC.ItemAsk) end
function R.LoadQuest(id) request("quest", id, C_QuestLog and C_QuestLog.RequestLoadQuestByID) end
function R.Arrived(kind, id, ok)
	id = num(id)
	if not id then return end
	if waiting[kind] then waiting[kind][id] = nil end
	if bool(ok) then deferred[kind][id] = nil return id end
end
function R.Resume()
	if WC.InCombat() then return end
	for kind, load in pairs({ item = R.LoadItem, quest = R.LoadQuest, spell = R.LoadSpell }) do
		local ids = deferred[kind]
		deferred[kind] = {}
		for id in pairs(ids) do load(id) end
	end
end
function R.SpellDescription(id) return str((ask(C_Spell and C_Spell.GetSpellDescription, id))) end
function R.SpellInfo(id)
	local a = tab((ask(C_Spell and C_Spell.GetSpellInfo, id)))
	if a then
		return { name = str(a.name), iconID = num(a.iconID), castTime = num(a.castTime),
			minRange = num(a.minRange), maxRange = num(a.maxRange) }
	end
end
function R.SpellSchool(mask) return str((ask(C_Spell and C_Spell.GetSchoolString, mask))) end
function R.SpellCosts(id)
	local costs = tab((ask(C_Spell and C_Spell.GetSpellPowerCost, id)))
	local out = {}
	for i = 1, costs and #costs or 0 do
		local c = tab(costs[i])
		local name, cost = c and str(c.name), c and num(c.cost)
		if name and cost and cost > 0 then out[#out + 1] = cost .. " " .. (R.GameText(name) or name) end
	end
	return out
end
function R.SpellTip(id)
	local data = tab((ask(C_TooltipInfo and C_TooltipInfo.GetSpellByID, id)))
	local lines = data and tab(data.lines)
	local out = {}
	for i = 1, lines and #lines or 0 do
		local line = tab(lines[i])
		local left = line and str(line.leftText)
		if left then out[#out + 1] = { left = left, right = str(line.rightText) } end
	end
	return out
end
-- whether the bank's window is open now (its contents then read as they are)
function R.BankOpen()
	local t = Enum.PlayerInteractionType and Enum.PlayerInteractionType.Banker
	return t ~= nil and bool(ask(C_PlayerInteractionManager.IsInteractingWithNpcOfType, t)) == true
end
-- an item as the game shows it, its tooltip's lines (Core's Style.ItemTip, which leaves out what the
-- game hides, as this file does): {} until the game has sent the item
function R.ItemTip(id, link) return WC.Style.ItemTip(link or ("item:%d"):format(id)) end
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
			out[node] = { name = str(info.name) }
			if hidden ~= nil then out[node].known = not hidden end
		end
	end
	return out
end
function R.AreaPoiName(map, poi)
	local info = tab((ask(C_AreaPoiInfo and C_AreaPoiInfo.GetAreaPOIInfo, map, poi)))
	return info and str(info.name)
end
-- a faction's name (C_Reputation.GetFactionDataByID or Classic GetFactionInfoByID), nil when unknown
function R.FactionName(id)
	local data = tab((ask(C_Reputation and C_Reputation.GetFactionDataByID, id)))
	if data and str(data.name) then return str(data.name) end
	return str((ask(_G.GetFactionInfoByID, id)))
end
-- this character's live standing with faction id (C_Reputation.GetFactionDataByID):
-- { name, reaction, standing, min, max } or nil when unknown or hidden
function R.FactionStanding(id)
	local data = tab((ask(C_Reputation and C_Reputation.GetFactionDataByID, id)))
	if not data then return nil end
	local reaction, standing = num(data.reaction), num(data.currentStanding)
	if not (reaction or standing) then return nil end
	return { name = str(data.name), reaction = reaction, standing = standing,
		min = num(data.currentReactionThreshold), max = num(data.nextReactionThreshold) }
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
function R.SpellName(id) return str((ask(C_Spell and C_Spell.GetSpellName, id))) end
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
function R.SpellIcon(id)
	local icon = known((ask(C_Spell and C_Spell.GetSpellTexture, id)))
	return num(icon) or str(icon)
end
-- a currency's icon file
function R.CurrencyIcon(id)
	local info = tab((ask(C_CurrencyInfo.GetCurrencyInfo, id)))
	return info and known(info.iconFileID)
end
function R.QuestLog()
	local n = num((ask(C_QuestLog and C_QuestLog.GetNumQuestLogEntries)))
	if not n then return end
	local quests = {}
	for i = 1, n do
		local info = tab((ask(C_QuestLog.GetInfo, i)))
		local id = info and num(info.questID)
		if id and id > 0 and not bool(info.isHeader) and not bool(info.isHidden) then
			quests[#quests+1] = { id = id, title = str(info.title), here = bool(info.isOnMap),
				ready = R.QuestReady(id), failed = bool(info.isFailed) }
		elseif not info then return end
	end
	return quests
end

function R.QuestTitle(q) return str((ask(C_QuestLog.GetTitleForQuestID, q))) end
-- An omitted index would read the selected quest, which may be a different one.
function R.QuestText(q)
	local i = num((ask(C_QuestLog.GetLogIndexForQuestID, q)))
	if not i or i < 1 then return end
	local description, instructions = ask(GetQuestLogQuestText, i)
	return str(instructions), str(description)
end
-- this character's state of quest q: true, false, or nil when hidden
function R.CurrentOffer(q)
	if QuestFrameDetailPanel and QuestFrameDetailPanel:IsVisible() and num((ask(GetQuestID))) == q then return "detail" end
	for _, row in ipairs(tab((ask(C_GossipInfo and C_GossipInfo.GetAvailableQuests))) or {}) do
		if tab(row) and num(row.questID) == q then return "gossip" end
	end
	for i = 1, num((ask(GetNumAvailableQuests))) or 0 do
		if num((select(5, ask(GetAvailableQuestInfo, i)))) == q then return "greeting" end
	end
end
function R.QuestDone(q) return bool((ask(C_QuestLog.IsQuestFlaggedCompleted, q))) end
function R.QuestReady(q) return bool((ask(C_QuestLog.ReadyForTurnIn, q))) end
function R.OnQuest(q)
	local v = ask(C_QuestLog and C_QuestLog.IsOnQuest, q)
	if not secret(v) and type(v)=="boolean" then return v end
end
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
function R.PlayerLevel() return num((ask(UnitLevel, "player"))) end
function R.PlayerXPDisabled() return bool((ask(IsXPUserDisabled))) end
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

function R.Context()
	if WC.InCombat() then return end
	local tip, kinds = GameTooltip, Enum.TooltipDataType
	if tip and kinds and ask(tip.IsShown, tip) then
		local data = tab((ask(tip.GetTooltipData, tip)))
		local kind, id = data and num(data.type), data and num(data.id)
		if kind and id and id > 0 then
			if kind == kinds.Item then return "item:" .. id end
			if kind == kinds.Spell then return "spell:" .. id end
			if kind == kinds.Quest then return "quest:" .. id end
		end
		local spell = num((select(2, ask(tip.GetSpell, tip))))
		if spell then return "spell:" .. spell end
		local link = str((select(2, ask(tip.GetItem, tip))))
		local item = link and link:match("item:(%d+)")
		if item then return "item:" .. item end
		local unit = str((select(2, ask(tip.GetUnit, tip))))
		local npc = unit and R.UnitNpc(unit)
		if npc then return "npc:" .. npc end
	end
end

-- Event arguments and aura fields can independently be hidden, even the unit token.
-- Only plain IDs, names and kinds reach the session history. During combat Forever's
-- secret-value rules hide spell and aura IDs, so leaving combat and changing target or
-- nameplates re-scan readable auras once secrecy lifts.
function R.SpellEvent(see, plates, event, token, update, spell)
	local function enemy(u) return known((ask(UnitCanAttack, "player", u))) == true end
	local function emit(id, source, kind)
		if not id or id <= 0 then return end
		local npc = source and R.UnitNpc(source)
		local name = source and str((ask(UnitName, source)))
		see(id, npc, name, kind)
	end
	local function aura(a, kind)
		local source = str(a.sourceUnit)
		emit(num(a.spellId), source, kind)
	end
	local function auraEntry(a, player)
		if not a then return end
		if known(a.isHarmful) == true then aura(a, "debuff")
		elseif not player and known(a.isHelpful) == true then aura(a, "buff") end
	end
	local function scanUnit(u)
		if not u then return end
		local player = u == "player"
		if not (player or u == "target" or u == "focus" or u:match("^nameplate%d+$") and enemy(u)) then return end
		local function scan(filter, kind)
			local i = 1
			while true do
				local a = tab((ask(C_UnitAuras and C_UnitAuras.GetAuraDataByIndex, u, i, filter)))
				if not a then break end
				aura(a, kind)
				i = i + 1
			end
		end
		if not player then scan("HELPFUL", "buff") end
		scan("HARMFUL", "debuff")
	end
	if event == "PLAYER_REGEN_ENABLED" then
		scanUnit("player")
		scanUnit("target")
		scanUnit("focus")
		for u in pairs(plates or {}) do scanUnit(u) end
		return
	elseif event == "PLAYER_TARGET_CHANGED" then
		scanUnit("target")
		return
	elseif event == "PLAYER_FOCUS_CHANGED" then
		scanUnit("focus")
		return
	elseif event == "PLAYER_ENTERING_WORLD" then
		scanUnit("player")
		scanUnit("target")
		return
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		local u = str(token)
		if u then
			if plates then plates[u] = true end
			scanUnit(u)
		end
		return
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		local u = str(token)
		if u and plates then plates[u] = nil end
		return
	end
	local unit = str(token)
	if not unit then return end
	if event ~= "UNIT_AURA" then
		local id = num(spell)
		if id and enemy(unit) then emit(id, unit, "cast") end
		return
	end
	local player = unit == "player"
	if not (player or unit == "target" or unit == "focus" or unit:match("^nameplate%d+$") and enemy(unit)) then return end
	if secret(update) then return end
	local info = tab(update)
	if info and known(info.isFullUpdate) ~= true then
		local added = tab(info.addedAuras)
		for i = 1, added and #added or 0 do auraEntry(tab(added[i]), player) end
		local updated = tab(info.updatedAuraInstanceIDs)
		for i = 1, updated and #updated or 0 do
			local inst = num(updated[i])
			if inst then
				auraEntry(tab((ask(C_UnitAuras and C_UnitAuras.GetAuraDataByAuraInstanceID, unit, inst))), player)
			end
		end
		return
	end
	scanUnit(unit)
end

-- The hyperlink instance owns its update event, not the creature ID. A missing
-- second line can still acquire a title; a visible level line isn't a title.
local LEVEL = type(TOOLTIP_UNIT_LEVEL) == "string" and TOOLTIP_UNIT_LEVEL:match("^(.-)%%") or "Level"
function R.CreatureIdentity(id)
	local data = tab((ask(C_TooltipInfo.GetHyperlink, ("unit:Creature-0-0-0-0-%d-0000000000"):format(id))))
	local lines = data and tab(data.lines)
	local a, b = lines and tab(lines[1]), lines and tab(lines[2])
	local name, text = a and str(a.leftText), b and str(b.leftText)
	local visible = name and text and not secret(b.type)
	local title = visible and (not b.type or b.type == 0) and (LEVEL == "" or text:sub(1,#LEVEL) ~= LEVEL) and text
	return name, title or nil, data and num(data.dataInstanceID), visible
end
-- nil denotes Blizzard's general refresh. A hidden instance is not a general refresh.
function R.TooltipUpdate(handle)
	if secret(handle) then return false end
	return handle == nil or num(handle) or false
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
