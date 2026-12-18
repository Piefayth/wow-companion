local function step() STEP() return LINES[#LINES] end
samples={step()}
COMBAT=true
samples[2]=step()
COMBAT,SECRETS=false,true
samples[3]=step()
for i=1,3 do
    local token="nameplate"..i
    UNITS[token]={guid="Creature-0-1-1-1-3242-00000"..i,controlled=false,dead=i==3,tap=false,combat=i==2,
        threat=i==2 and 3 or nil,near=0,inRange=false}
    FIRE("NAME_PLATE_UNIT_ADDED",token)
end
local one,two=UNITS.nameplate1,UNITS.nameplate2
samples[4]=step()
SECRETS=false one.hidden=true
samples[5]=step()
one.hidden=false
RESTRICTED,READS=true,0
samples[6]=step()
assert(READS==0)
RESTRICTED=false
NOW,WAIT,MOUNTED=12.345,true,true
one.near,one.inRange=9,true
local before=#LINES
STEP() POLL() one.inRange=false POLL()
one.combat,one.tap,one.threat,one.dead=true,true,2,true
FIRE("NAME_PLATE_UNIT_REMOVED","nameplate2")
FIRE("SHARD_TRANSFER")
assert(#LINES==before)
MAP,MOUNTED,NOW,WAIT=7,false,14.5,false
FIX(12.34,.051)
assert(#LINES==before+5)
for i=1,5 do samples[6+i]=LINES[before+i] end
FIRE("LOADING_SCREEN_ENABLED")
samples[12]=step()
FIRE("LOADING_SCREEN_DISABLED")
one.threat,one.hiddenRing,one.inRange=SECRET,true,SECRET
two.guid=SECRET FIRE("NAME_PLATE_UNIT_ADDED","nameplate2")
samples[13]=step()
one.forbidden=true
samples[14]=step()
one.forbidden,one.threat,one.hiddenRing,one.inRange=false,nil,false,false
FIRE("NAME_PLATE_UNIT_REMOVED","nameplate2")
HIDDEN=true
samples[15]=step()
HIDDEN,TAXI=false,true
samples[16]=step()
TAXI,GHOST=false,true
samples[17]=step()
GHOST,WAIT=false,true
local f = Harvest.Frame("Path")
function VERTICAL(z)
    f.scripts.OnUpdate(f,.5)
    FIX(z,.01)
end
VERTICAL(9) VERTICAL(25.2)
before=#LINES
VERTICAL(25.2)
assert(#LINES==before)
samples[18],samples[19]=LINES[before-1],LINES[before]
STEP()
HarvestDB.on=false Harvest.Switched()
HarvestDB.on=true Harvest.Switched()
FIX(99,1)
WAIT=false
samples[20]=step()
UNITS.npc={guid="Creature-0-1-1-1-3331-0000AB",controlled=false}
WAIT=true
FIRE("MERCHANT_SHOW")
FIRE("MERCHANT_UPDATE")
FIX(6,.01)
FIRE("MERCHANT_CLOSED")
FIRE("MERCHANT_SHOW")
FIX(nil,nil)
FIRE("MERCHANT_CLOSED")
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.Banker)
FIX(16.35,.02)
UNITS.npc.controlled=true
FIRE("MERCHANT_SHOW")
WAIT=false
FIRE("PARTY_KILL","Player-1",one.guid)
FIRE("PLAYER_LOGOUT")
