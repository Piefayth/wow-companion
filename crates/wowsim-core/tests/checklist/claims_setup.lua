local first
for _, text in ipairs(HarvestDB.chunks) do
	HarvestChecklist.Records.Read(text, function(rec)
		if rec.kind == "vendor" and rec.npc == 8 and not first then first = rec.rows[1].item end
	end)
end
CompendiumEGLink.vendor[8] = CompendiumEGLink.vendor[8]:gsub("WARES", "i" .. first .. ",1,,,10////,;i99999,1,,,10////,")
-- item 99999 only others read: sold by vendor 8 (a read of build 2, four players' files) and vendor 900 (build 1, three)
CompendiumEGLink.builds[2] = "1.60.1.71200"
CompendiumEGLink.vendor[8] = CompendiumEGLink.vendor[8]:gsub("	1	4$", "	2	4")
CompendiumEGLink.vendor[900] = CompendiumEGLink.vendor[900]:gsub("	", ";i99999,1,,,20////,	", 1)
CompendiumEGLink.item[99999] = "8;900	"
Enum.TooltipDataLineType = { None = 0, Blank = 1, SellPrice = 11, ItemBinding = 20, EquipSlot = 21, ItemName = 22, Separator = 23, ItemLevel = 31,
	FlavorText = 37 }
INVTYPE_HEAD = "Head"
C_Item.GetItemInfo = function(id)
	if id == 159 or id == "item:159" then return "Claimed Cloth", "link", 2, 25, 20, "Armor", "Leather", 1, "INVTYPE_HEAD", 1, 3129 end
end
ITEM_QUALITY_COLORS[2] = { hex = "|cff1eff00" }
-- the map's own lists: its flight points as the game lists them for the character playing (node 12
-- without whether it is known), points of interest by name; our own navigation's client tables (a
-- node's name, a dungeon entrance on MAP, one on another continent)
Enum.FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 }
Enum.FlightPathFaction = { Neutral = 0, Horde = 1, Alliance = 2 }
FACTION_HORDE, FACTION_ALLIANCE = "Horde", "Alliance"
C_TaxiMap = { GetTaxiNodesForMap = function(map)
	if map == MAP then return { { nodeID = 11, name = "Home Roost", isUndiscovered = false }, { nodeID = 12, name = "Crossroads" },
		{ nodeID = 13, name = "Far Point", isUndiscovered = false } } end
	return {}
end }
C_AreaPoiInfo = { GetAreaPOIInfo = function(map, id) if id ~= 1999 then return { name = "Point " .. id } end end }
-- a refusal's words, a difficulty's name, a variant's name, a craft's colour
ERR_USE_LOCKED_WITH_SPELL_S = "Requires %s"
GetDifficultyInfo = function(d) if d == 1 then return "Normal" end end
Enum.TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 }
local iteminfo = C_Item.GetItemInfo
C_Item.GetItemInfo = function(id) if id == "item:159::::::77::::::2:5:6" then return "Claimed Cloth of the Bear" end return iteminfo(id) end
C_SpellBook = { IsSpellKnown = function(spell) if spell == 116 then return true elseif spell == 133 or spell == 7731 then return false end end }
ERR_SPELL_FAILED_S = "%s"
-- (WowCompanion_Travel installed, load on demand: its table set when the game loads it; entrances by
-- their world places on continent 0, one inside the child map, one on another continent)
TRAVEL = { Data = { nodes = { [12] = { name = "Crossroads, The Barrens" } },
	entrances = { [227] = { c = 0, x = 1720, y = 1200, name = "Deep Hall" }, [229] = { c = 0, x = 1688, y = 1160, name = "City Hall" },
		[228] = { c = 1, x = 1720, y = 1200, name = "Far Hall" } } } }
local info, load = C_AddOns.GetAddOnInfo, C_AddOns.LoadAddOn
C_AddOns.GetAddOnInfo = function(name) if name == "WowCompanion_Travel" then return name, nil, nil, false, nil end return info(name) end
C_AddOns.LoadAddOn = function(name) if name == "WowCompanion_Travel" then WC.Travel = TRAVEL return true end return load(name) end
local quality = C_Item.GetItemQualityByID
C_Item.GetItemQualityByID = function(id) if id == 159 then return 2 end return quality(id) end
local hyperlink = C_TooltipInfo.GetHyperlink
C_TooltipInfo.GetHyperlink = function(link, a, b, hidePrice)
	if link == "item:159" then
		return { lines = { { leftText = "Claimed Cloth", type = 22 }, { leftText = "Binds when equipped", type = 20 },
			{ leftText = "Head", rightText = "Leather", type = 21 }, { leftText = "+5 Agility", type = 0 }, { leftText = "", type = 1 },
			{ leftText = "Requires Level 20", type = 0 },
			{ leftText = "3 - 7 Damage", rightText = "Speed 2.60", type = 0 },
			{ leftText = "Use: Restores 1000 health over 30 sec. Must remain seated while eating. If you spend at least 10 seconds eating you will become well fed.", type = 0 },
			{ leftText = "Equip: Improves your chance to get a critical strike with spells by 1% and increases damage done by shadow spells by up to 20.", type = 0 },
			{ leftText = "(3) Set: Increases damage and healing done by magical spells and effects by up to 15, and more besides.", type = 0 },
			{ leftText = "\"A cloth claimed from the claims of other players, long enough to need a second line of its own.\"", type = 37 },
			{ leftText = "Sell Price:", type = 11 } } }
	end
	return hyperlink(link, a, b, hidePrice)
end
