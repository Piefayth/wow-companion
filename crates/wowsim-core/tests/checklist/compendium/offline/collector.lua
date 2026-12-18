NOW, COMBAT, PX, PY = 10.0, false, 0.500, 0.500
UNITS, SECRET, MAP = {}, {}, 1413
function issecretvalue(v) return rawequal(v, SECRET) end
GetServerTime = function() return 1000 + math.floor(NOW) end
GetTime = function() return NOW end
InCombatLockdown = function() return COMBAT end
geterrorhandler = function() return error end
UnitOnTaxi = function() return TAXI == true end
UnitIsGhost = function() return GHOST == true end
IsMounted = function() return MOUNTED == true end
GetBuildInfo = function() return "1", "2" end
UnitRace, UnitClass, UnitFactionGroup, GetLocale, UnitLevel = function() end, function() end, function() end, function() end, function() end
GetInstanceInfo = function() return nil, "none" end
C_GameRules = { GetForeverExperiencePreset = function() end, GetCurrentGameModeRecordID = function() end }
C_CVar.GetCVar = function(name)
    if name == "nameplateMaxDistance" then return "45.000000" end
    if name == "nameplateShowEnemies" and HIDDEN then return "0" end
    return "1"
end
C_Secrets,C_RestrictedActions,C_MapExplorationInfo,C_NamePlate,C_SpellBook={},{},{},{},{}
C_Secrets.HasSecretRestrictions = function() return SECRETS == true end
C_RestrictedActions.IsAddOnRestrictionActive = function() return RESTRICTED == true end
C_MapExplorationInfo.GetExploredAreaIDsAtPosition = function() return { 17 } end
C_Map.GetBestMapForUnit = function() return MAP end
C_Map.GetMapArtID = function() return MAP + 1 end
C_Map.GetPlayerMapPosition = function() return { x = PX, y = PY } end
C_NamePlate.GetNamePlateForUnit = function(u, includeForbidden)
    assert(includeForbidden == false)
    if UNITS[u].hidden then return nil end
    return { GetAlpha = function() return 1 end }
end
C_SpellBook.GetNumSpellBookSkillLines = function() return 1 end
C_SpellBook.GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = 1 } end
C_SpellBook.GetSpellBookItemInfo = function() return { itemType = 1, isPassive = false, spellID = 339 } end
UnitPosition = function() return 1753.78555322, -4317.38351367, 0, 1 end
UnitReaction = function() return 5 end
CanMerchantRepair = function() return true end
Enum.TooltipDataLineType = { QuestTitle = 1 }
C_Spell.GetSpellInfo = function() return { minRange = 0, maxRange = 30 } end
C_Spell.IsSpellHelpful = function() return false end
C_Spell.IsSpellHarmful = function() return true end
C_Spell.IsSpellInRange = function(_, u) return UNITS[u] and UNITS[u].inRange end
CheckInteractDistance = function(u, i)
    if i == 3 and UNITS[u].hiddenRing then return SECRET end
    return UNITS[u] and UNITS[u].near and (UNITS[u].near % (2 ^ i) >= 2 ^ (i - 1)) or false
end
UnitGUID = function(u)
    if u == "player" then return "Player-1" end
    READS = (READS or 0) + 1
    if UNITS[u] and UNITS[u].forbidden then error("forbidden") end
    return UNITS[u] and UNITS[u].guid
end
UnitPlayerControlled = function(u) return UNITS[u] and UNITS[u].controlled end
UnitIsDead = function(u) return UNITS[u] and UNITS[u].dead end
UnitIsTapDenied = function(u) return UNITS[u] and UNITS[u].tap end
UnitAffectingCombat = function(u) return UNITS[u] and UNITS[u].combat end
UnitExists = function(u) return UNITS[u] ~= nil end
UnitThreatSituation = function(_, u) return UNITS[u] and UNITS[u].threat end
GetUnitSpeed = function(u) return UNITS[u] and UNITS[u].speed or 0, 7 end
C_QuestLog.UnitIsRelatedToActiveQuest = function() return false end
UnitClassification, UnitCanAttack, UnitSex, UnitIsPVP, UnitClassBase, UnitCreatureType =
    function() end, function() end, function() end, function() end, function() end, function() end
C_NamePlateManager = { IsNamePlateUnitBehindCamera = function() return false end }
function UnitIsPlayer(unit) return unit=="player" end
function UnitIsUnit(a,b) return a==b end
function IsInRaid() return false end
function GetNumGroupMembers() return 0 end
function GetMerchantNumItems() return 0 end
function GetLootMethod() return "freeforall",0,0 end
