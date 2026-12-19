TICK()
assert(not PIN and not Harvest.State("Journal").fix and not Harvest.State("Height").job)
STEP()
FIRE("SHARD_TRANSFER")
TICK()
assert(not PIN and #LINES==5)
local solve = Harvest.Model.Height
Harvest.Model.Height = function() error("solver") end
STEP()
TICK()
Harvest.Model.Height = solve
assert(not PIN and not Harvest.State("Journal").fix)
STEP()
COMBAT=true
FIRE("PLAYER_REGEN_DISABLED")
assert(PIN and not Harvest.State("Journal").fix)
COMBAT=false
FIRE("PLAYER_REGEN_ENABLED")
assert(not PIN)
STEP()
FAILED=true
FIRE("CVAR_UPDATE","nameplateMaxDistance")
assert(PIN and Harvest.State("Height").pending and not Harvest.State("Journal").fix)
FAILED=false
FIRE("PLAYER_REGEN_ENABLED")
assert(not PIN and not Harvest.State("Height").pending)

local calls = 0
function GetServerTime() calls=calls+1 return 10000-calls end
STEP()
assert(calls==1)
Harvest.On("nested", function(rec)
    if rec.kind=="at" then Harvest.Write({kind="level", level=42}) end
end)
NOW=NOW+901
FIRE("SHARD_TRANSFER")
TICK()
assert(HarvestDB.seq==2 and HarvestDB.chunks[2]:find("901 layer"))
assert(Harvest.OpenLines()[2]=="0 level 42")
STEP()
FIRE("PLAYER_LOGOUT")
assert(not PIN)
