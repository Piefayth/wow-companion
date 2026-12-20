local H = Harvest
function H.Professions(fn) fn(165, 80) end
C_TradeSkillUI = {
    GetRecipeInfo=function(id) return {recipeID=id, learned=id~=99} end,
    GetTradeSkillLineForRecipe=function(id) return id==9850 and 134 or 165 end
}
for _, spell in ipairs({9850,99,2152}) do
    SIM_MEASURE_SECRET({}, "SecretWhenUnitSpellCastRestricted",false,"player","Cast",spell)
    FIRE("UNIT_SPELLCAST_SUCCEEDED","player","Cast",spell)
end
assert(#LINES==2 and LINES[2]:find(" craft 2152 "))
local creature = "Creature-0-1-1-1-123-1"
local u = { guid=creature, controlled=true, dead=true }
UNITS.target,UNITS.npc = u,u
FIRE("MERCHANT_SHOW")
FIRE("NAME_PLATE_UNIT_ADDED",SECRET)
UNITS.softenemy = {guid=SECRET}
FIRE("PLAYER_SOFT_ENEMY_CHANGED")
assert(#LINES==2)
Enum.LootSlotType = {Item=1,None=0}
function GetNumLootItems() return 1 end
function GetLootSlotType() return 1 end
function IsFishingLoot() return false end
function GetLootSlotLink() return LINK end
function GetLootSlotInfo() return nil,nil,2 end
function GetLootSourceInfo() return creature,1 end
C_Item = {GetItemInfoInstant=function() return 9768 end}
function loot()
    LINK=SECRET
    FIRE("LOOT_READY")
    LINK="item:9768::::::::23:1484:::1:12720::::::"
    FIRE("LOOT_OPENED")
    FIRE("LOOT_CLOSED")
end
loot()
u.controlled,u.dead=false,SECRET
loot()
assert(not table.concat(LINES):find(" kill "))
u.dead=true
loot()
loot()
UNITS.nameplate1=u
u.forbidden=true
H.State("Edges").plates.nameplate1=false
POLL()
u.forbidden=false
POLL()
assert(H.Life(creature))
GetMerchantNumItems=function() return SECRET end
FIRE("MERCHANT_SHOW")
assert(not table.concat(LINES):find(" vendor "))
GetMerchantNumItems=function() return 0 end
FIRE("MERCHANT_UPDATE")
assert(table.concat(LINES):find(" vendor "))
UNITS.questnpc=u
function GetQuestID() return 27 end
function GetNumQuestItems() return SECRET end
function GetNumQuestRewards() return SECRET end
function GetNumQuestChoices() return 0 end
C_QuestInfoSystem = {GetQuestRewardCurrencies=function() return {} end, GetQuestRewardSpells=function() return {} end}
function GetRewardMoney() return 0 end
function GetRewardXP() return 0 end
function GetRewardSkillPoints() end
FIRE("QUEST_PROGRESS")
FIRE("QUEST_COMPLETE")
function GetNumQuestItems() return 0 end
FIRE("QUEST_PROGRESS")
FIRE("QUEST_COMPLETE")
assert(not table.concat(LINES):find(" handin "))
function GetNumQuestRewards() return 0 end
FIRE("QUEST_COMPLETE")
FIRE("QUEST_COMPLETE")
