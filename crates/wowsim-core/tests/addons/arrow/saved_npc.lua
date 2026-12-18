local ready, pending, lookups, drawn = false, nil, 0, 0
local contact = {c=1, x=-1198.7000732422, y=29.60000038147, z=176.6, ze=.275}
local visits = {{c=1, x=-1197.21, y=29.71}}
local function pin()
    return {npc=2995, map=1456, x=46.526051702845, y=49.427652095047, label="Tal"}
end
WC.Background = function(job) pending=job end
PROVIDED.spotApproach = function(p,named)
    assert(p.npc==2995 and p.map==1456)
    lookups=lookups+1
    if not ready then return false end
    if p.service=="bank" then return nil,visits end
    if named then return {contact},visits,{x=46.7,y=50.1,r=11.6} end
    return {contact},visits
end
local last
PROVIDED.aim = function(map,x,y,label,p)
    drawn=drawn+1
    last=p
    return "accepted"
end
WowCompanionAimDB.target={owner="compendium",key="npc:2995",points={pin()}}
AIM_EVENTS.PLAYER_LOGIN()
assert(pending and not pending() and drawn==0)
ready=true
assert(pending() and drawn==1 and last.surfaces[1]==contact and last.visits==visits)
assert(last==WowCompanionAimDB.target.points[1] and not last.z)
assert(last.x==46.7 and last.y==50.1 and not last.radius)
local explicit=pin()
explicit.z=176.6
local before=lookups
WC.Aim.Set("Panel","explicit",{explicit})
assert(last.z==176.6 and not last.surfaces and lookups==before)
local other=pin()
other.service="bank"
WC.Aim.Set("Panel","service",{other})
assert(last.visits==visits and not last.surfaces)
ready=false
assert(WC.Aim.Set("Panel","old",{pin()})=="deferred" and WC.Aim.Holds("Panel","service"))
WC.Aim.Set("Panel","new",{{map=1456,x=1,y=2,label="New"}})
ready=true
assert(pending() and last.label=="New" and drawn==4)
local count=lookups
for _,kind in ipairs({"area","reference"}) do
    local p=pin()
    p.locationKind=kind
    WC.Aim.Set("Panel",kind,{p})
    assert(lookups==count and not last.surfaces and not last.visits)
end
