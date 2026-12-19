CLOCK = "2026-12-06 10:27:03"
date = function() return CLOCK end
WowCompanionAgentDB = {}
-- the bars: slot -> { kind, id, sub }; the frames drawing slots, by slot
SLOTS = {
	[25] = { "macro", 1, "" }, [49] = { "spell", 5179, "spell" }, [182] = { "item", 159, "" },
}
FRAMES = { [25] = { visible = true, label = "TopBar 1" }, [26] = { visible = true, label = "TopBar 2" },
	[49] = { visible = true, label = "LeftBar 1" }, [182] = { visible = false, label = "RightBar 2" } }
MACROS = { [1] = { "Forms", "#showtooltip\n/cast Bear Form" }, [2] = { "Food", "/use Bread" } }
BAGS = { [0] = { { itemID = 159, itemName = "Refreshing Spring Water", stackCount = 5, quality = 1 } } }
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 0
WC = {
	Saved = function() end,
	Kept = function() return {} end,
	Companion = { modules = function() return {} end },
	Safely = function(_, f) return f() end,
	-- Core's item names (ItemNames.lua): the game's, here every item's
	ItemName = function(id) return (C_Item.GetItemInfo(id)) end,
}
function GetProfessions() return nil, 2 end
function GetProfessionInfo(index) assert(index == 2) return "Mining", nil, 42, 75, nil, nil, 186 end
function GetBuildInfo() return "1.60.1", "99" end
function HasAction(slot) return SLOTS[slot] ~= nil end
function GetActionInfo(slot) local s = SLOTS[slot] if s then return s[1], s[2], s[3] end end
function GetActionText(slot) local s = SLOTS[slot] if s and s[1] == "macro" then return MACROS[s[2]][1] end end
function GetMacroInfo(i) local m = MACROS[i] if m then return m[1], nil, m[2] end end
function GetMacroIndexByName() return 0 end
function GetNumMacros() return 2, 0 end
function UnitName() return "Tester" end
function UnitLevel() return 10 end
function UnitClass() return "Druid", "DRUID", 11 end
function UnitRace() return "Tauren" end
function UnitFactionGroup() return "Horde" end
function UnitGUID() return "Player-1" end
function UnitXP() return 1 end
function UnitXPMax() return 2 end
function GetMoney() return 12345 end
function GetBindLocation() return "Bloodhoof" end
function GetInventoryItemLink() end
function InCombatLockdown() return false end
C_CVar = { GetCVar = function() return "0" end }
C_Container = {
	GetContainerNumSlots = function(bag) return BAGS[bag] and 16 or 0 end,
	GetContainerNumFreeSlots = function(bag) return 16 - #(BAGS[bag] or {}) end,
	GetBagName = function() return "Backpack" end,
	GetContainerItemInfo = function(bag, slot) return (BAGS[bag] or {})[slot] end,
	GetContainerItemQuestInfo = function() return {} end,
}
C_Item = { GetItemInfoInstant = function(id) return id end, GetItemInfo = function(id) return "item" .. id end }
C_Spell = { GetSpellInfo = function(id) return { name = "spell" .. id } end }
C_QuestLog = { GetNumQuestLogEntries = function() return 0 end }
C_SpellBook = { GetNumSpellBookSkillLines = function() return 0 end, IsSpellKnown = function(id) return id == 674 and false or false end }
Enum = { SpellBookSpellBank = { Player = 0 } }
