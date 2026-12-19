local H = Harvest
local live = {}
H.On("off", function(r, written)
    if not written then live[r.kind] = true end
    if r.kind=="kill" then live.kills=(live.kills or 0)+1 end
end)
HarvestDB.on = false
H.Switched()
local function plate(n)
    local token = "nameplate"..n
    UNITS[token] = { guid="Creature-0-1-1-1-123-"..n, controlled=false, dead=false }
    FIRE("NAME_PLATE_UNIT_ADDED", token)
end
plate(1)
FIRE("NAME_PLATE_UNIT_REMOVED", "nameplate1")
UNITS.nameplate1 = nil
plate(2)
UNITS.target = UNITS.nameplate2
FIRE("PLAYER_TARGET_CHANGED")
UNITS.npc = { guid="Creature-0-1-1-1-42-3", controlled=false }
FIRE("MERCHANT_SHOW")
local dead = "Creature-0-1-1-1-500-4"
FIRE("PARTY_KILL", "Player-1", dead)
assert(not live.kill)
UNITS.target = { guid=dead, dead=true, controlled=false }
FIRE("PARTY_KILL", "Player-1", dead)
UNITS.target = UNITS.nameplate2
local ep, sess, resetFired = H.Epoch(), H.Session(), 0
H.Hook("reset", "test_record_off", function() resetFired = resetFired + 1 end)
H.Count("offonly")
assert(live.life and live.kill and live.unit and live.vendor and HarvestDB.live.k == 0)
PX = .6
HarvestDB.on = true
H.Switched()
assert(H.Epoch() == ep + 1 and H.Session() ~= sess and resetFired == 1)
FIRE("PLAYER_TARGET_CHANGED")
FIRE("MERCHANT_UPDATE")
UNITS.target = { guid=dead, dead=true, controlled=false }
Enum.LootSlotType = { Item=1, None=0 }
function GetNumLootItems() return 1 end
function IsFishingLoot() return false end
function GetLootSlotType() return 1 end
function GetLootSlotLink() return "item:101" end
function GetLootSlotInfo() return nil,nil,1 end
function GetLootSourceInfo() return dead,1 end
C_Item = { GetItemInfoInstant = function() return 101 end }
FIRE("LOOT_READY")
FIRE("LOOT_CLOSED")
FIRE("PLAYER_LOGOUT")
assert(live.kills == 1)
