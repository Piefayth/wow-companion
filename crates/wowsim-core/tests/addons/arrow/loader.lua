local T=WC.Travel
local S=HarvestChecklist.Sources
-- The addon list includes maps enabled only for another character.
C_AddOns.GetAddOnInfo=function(id) return id,nil,nil,true end
assert(S.HasGround(1) and not T.Maps[1], "checking an enabled map loaded it")
local calls,load={},T.Game.LoadAddOn
T.Game.LoadAddOn=function(id)
    calls[id]=(calls[id] or 0)+1
    return load(id)
end
local hold={}
local function position() return 1707.59,-4295.71,nil,1 end
-- two readers of the same map, each a job of Background's, served in the same frames
local done={}
for i,read in ipairs({T.Footing(hold,nil,position),T.Footing({},nil,position)}) do
    WC.Background(function(stop)
        done[i]=read(function() return debugprofilestop()<stop end)
        return done[i]
    end)
end
while RUNNER:IsShown() do RUNNER:OnUpdate(1/60) NEXT_FRAME() end
assert(done[1] and done[2], "a reader never finished")
local at=T.Locate(1,1707.59,-4295.71,30.9)
assert(at and at.p)
for _,n in pairs(calls) do assert(n==1, "a package loaded again") end
local A=hold[4096+at.a]
assert(A.loc and A.stage=="ready")
A.stage,A.b="fail",nil
assert(T.Mesh.adt(1,T.Maps[1],at.a,hold,true)=="fail")
local checks=0
C_AddOns.IsAddOnLoadable=function(id,character,demandLoaded)
    assert(character==UnitGUID("player") and demandLoaded==true)
    if id=="WowCompanion_Walk9" then return false,"MISSING" end
    if id=="WowCompanion_Walk12" then checks=checks+1 return false,"DISABLED" end
    if id=="WowCompanion_Walk13_1" then return false,"DISABLED" end
    return true
end
T.Game.LoadAddOn=function(id) error("tried to load "..id) end
assert(not S.HasGround(12) and not T.Reach(12,{}), "disabled map offered before the first load")
assert(not T.WalkMaps(12) and select(2,T.Locate(12,0,0))=="no map" and checks==1)
assert(select(2,T.Locate(9,0,0))=="no map" and not T.WalkMaps(9))
T.Maps[13]={partOf=string.rep(string.char(1,0),4096),tiles={}}
assert(S.HasGround(13) and select(2,T.Locate(13,1,1))=="unreadable")
assert(T.Load(13,1,1,{}), "disabled tile package still pending")
T.Game.LoadAddOn=function() return true end
assert(not T.WalkMaps(10) and select(2,T.Locate(10,0,0))=="unreadable")
-- The game can still refuse a package after a successful check.
assert(S.HasGround(11))
local refused=0
T.Game.LoadAddOn=function() refused=refused+1 return false,"DISABLED" end
for i=1,50 do assert(T.WalkMaps(11)==nil, "a refused map answered as loading") end
assert(refused==1 and select(2,T.Locate(11,0,0))=="no map", "a refused map asked again")
assert(not T.HasWalkMaps(9) and not T.HasWalkMaps(11) and T.HasWalkMaps(10), "two answers to whether a map is there")
assert(not S.HasGround(11) and not S.HasGround(12) and S.HasGround(10))
