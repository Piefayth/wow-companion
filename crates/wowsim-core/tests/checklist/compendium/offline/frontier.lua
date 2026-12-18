local C, id, map = HarvestChecklist, 4, 1451
local T, F, m = C.Places, C.Fused, {w=1000,h=1000}
local f = T.Facts()
local notifications = {}
T.OnPlaceDirty(function(npc, ui) notifications[#notifications+1] = T.EvidenceRev(f,npc,ui) end)
local vendor = {kind="vendor",npc=id,map=map,x=100,y=100}
T.Add(f,{kind="session",install="A",seq=1},99,1)
T.Add(f,vendor,99,1)
T.Add(f,{kind="session",install="A",seq=2},99,1)
T.Add(f,vendor,99,1)
assert(notifications[1] == 1 and notifications[2] == 2 and #f.sights[id][map] == 1)
assert(#T.LiveEvidence(f,map,m,id,1).lives == 1 and T.HasLiveEvidence(f,map,id,1))
local function edge(kind,x,speed,t)
    T.Add(f,{kind="session",install="A",seq=t-99,schema=22,nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",
        nameplateShowEnemyMinus="1",nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},t,1)
    T.Add(f,{kind="edge",edge=kind,loading=false,dead=false,npc=id,life=2,map=map,x=x,y=202,speed=speed,
        combat=false,threat=-1,tap=false,mine=false},t,1,45)
end
edge("in",202,0,102)
edge("hold",202,0,103)
edge("hold",202,0,104)
edge("out",202,1,105)
edge("in",802,1,106)
local lf = T.LiveEvidence(f,map,m,id,2).lives[1]
assert(lf.moving and #lf.visits == 2 and #lf.visits[1].cons == 3 and #lf.visits[2].cons == 1)
local motion = T.LiveEvidence(f,map,m,id,5).lives[1]
assert(motion.moving and #motion.visits == 1)
edge("out",802,2,107)
local out = T.LiveEvidence(f,map,m,id,7).lives[1]
assert(out.moving and #out.visits == 0 and T.HasLiveEvidence(f,map,id,7))
