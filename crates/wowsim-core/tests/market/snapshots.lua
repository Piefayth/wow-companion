local lines = {}
local function step(name)
    STEP()
    lines[name] = LINES[#LINES]
end
step("empty")
COMBAT = true
step("combat")
COMBAT, SECRETS = false, true
step("secrets")
for i=1,3 do
    local token = "nameplate"..i
    UNITS[token] = {guid="Creature-0-1-1-1-3242-00000"..i, controlled=false, dead=i==3,
        tap=false, combat=i==2, threat=i==2 and 3 or nil, near=0, inRange=false}
    FIRE("NAME_PLATE_UNIT_ADDED",token)
end
local one,two = UNITS.nameplate1,UNITS.nameplate2
step("populated")
SECRETS, one.hidden = false,true
step("missing")
one.hidden, RESTRICTED, READS = false,true,0
step("blocked")
assert(READS == 0)
RESTRICTED = false
NOW, WAIT, MOUNTED = 12.345,true,true
one.near,one.inRange = 9,true
local before = #LINES
STEP()
POLL()
one.inRange = false
POLL()
one.combat,one.tap,one.threat,one.dead = true,true,2,true
FIRE("NAME_PLATE_UNIT_REMOVED","nameplate2")
FIRE("SHARD_TRANSFER")
assert(#LINES == before)
MAP,MOUNTED,NOW,WAIT = 7,false,14.5,false
FIX(12.34,.051)
assert(#LINES == before+5)
for i=1,5 do lines["after"..i]=LINES[before+i] end
FIRE("LOADING_SCREEN_ENABLED")
step("loading")
FIRE("LOADING_SCREEN_DISABLED")
one.threat, one.hiddenRing, one.inRange = SECRET,true,SECRET
two.guid = SECRET
FIRE("NAME_PLATE_UNIT_ADDED","nameplate2")
step("partial")
one.forbidden = true
step("forbidden")
one.forbidden, one.threat, one.hiddenRing, one.inRange = false,nil,false,false
FIRE("NAME_PLATE_UNIT_REMOVED","nameplate2")
HIDDEN = true
step("hidden")
HIDDEN, TAXI = false,true
step("taxi")
TAXI,GHOST = false,true
step("ghost")
GHOST, WAIT = false,true
local f = Harvest.Frame("Path")
function VERTICAL(z)
    f:GetScript("OnUpdate")(f,.5)
    FIX(z,.01)
end
VERTICAL(9)
VERTICAL(25.2)
before = #LINES
VERTICAL(25.2)
assert(#LINES == before)
lines.low,lines.high=LINES[before-1],LINES[before]
STEP()
HarvestDB.on = false
Harvest.Switched()
HarvestDB.on = true
Harvest.Switched()
FIX(99,1)
WAIT = false
step("resumed")
UNITS.npc={guid="Creature-0-1-1-1-3331-0000AB",controlled=false}
WAIT=true
FIRE("MERCHANT_SHOW")
FIRE("MERCHANT_UPDATE")
FIX(6,.01)
FIRE("MERCHANT_CLOSED")
FIRE("MERCHANT_SHOW")
FIX(nil,nil)
FIRE("MERCHANT_CLOSED")
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.Banker)
FIX(16.35,.02)
UNITS.npc.controlled=true
FIRE("MERCHANT_SHOW")
WAIT=false
SIM_MEASURE_SECRET({}, "SecretWhenUnitIdentityRestricted",false,"Player-1",one.guid)
FIRE("PARTY_KILL","Player-1",one.guid)
FIRE("PLAYER_LOGOUT")
return lines
