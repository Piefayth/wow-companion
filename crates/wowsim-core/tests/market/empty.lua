Harvest = {}
local H = Harvest
local handlers = {}
WRITTEN = {}
function H.Events(_, h) for k, v in pairs(h) do handlers[k] = v end end
function H.Hook() end
function H.Recording() return HarvestDB and HarvestDB.on and true or false end
function H.Count() end
function H.Read(_, v) return v end
function H.Place() return 1454, 500, 600 end
function H.Group() return 0 end
function H.HarvestRank() return 2 end
function H.Professions(fn) fn(182, nil, 1, 0) fn(393, nil, 1, 1) fn(186, nil, 1, 2) end
function H.Parse(guid)
    if not guid then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    return ({ GameObject = "object", Creature = "npc" })[kind], tonumber(id)
end
function H.Write(rec) WRITTEN[#WRITTEN + 1] = rec end
Fire = function(event, ...) if handlers[event] then handlers[event](...) end end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
Enum = { SpellBookSpellBank = { Player = 0 } }
C_SpellBook = { GetSpellBookItemInfo = function(i) return { spellID = ({2366, 8613, 2575})[i] } end }
GUIDS, NAMES = {}, {}
UnitGUID = function(unit) return GUIDS[unit] end
UnitPlayerControlled = function() return false end
UnitName = function(unit) return NAMES[unit] end
GetNumLootItems = function() return 0 end
IsFishingLoot = function() return false end
GetTime = function() return 10 end
GetServerTime = function() return 100 end
GetGameMessageInfo = function() return "ERR_USE_LOCKED_WITH_SPELL_KNOWN_SI" end
CanLootUnit = function() return false end
-- a cast sent at a name, with these units then; the units at the window; the empty window's record
Cast = function(spell, at, soft, softName, target, targetName, nowSoft, nowTarget)
    WRITTEN = {}
    GUIDS, NAMES = { softinteract = soft, target = target }, { softinteract = softName, target = targetName }
    Fire("UNIT_SPELLCAST_SENT", "player", at, "Cast-1", spell)
    Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", spell)
    GUIDS = { softinteract = nowSoft, target = nowTarget }
    Fire("LOOT_READY")
    Fire("LOOT_OPENED")
    Fire("LOOT_CLOSED")
    return WRITTEN[1]
end
