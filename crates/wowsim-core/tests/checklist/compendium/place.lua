local c=HarvestChecklist
local fx,s=c.BookIndex,c.BookStore
c.Read()
for i=1,200 do TICK(.05,true); if s.known() then break end end
assert(s.known())
local giver,taker=c.Book.blank(99001),c.Book.blank(99002)
giver.maps[MAP],taker.maps[MAP]=1,1
giver.offers[99003]={other="offer"}
taker.offers[99003]={other="ready"}
s.book.npcs[99001],s.book.npcs[99002]=giver,taker
fx.project(taker)
fx.project(giver)
local f=c.Facts()
for _,id in ipairs({99001,99002}) do
    c.Places.Add(f,{kind="interaction",src="npc",id=id,what="merchant",map=MAP,art=2169,
        x=300,y=600,inst=c.Game.MapOrigin(MAP),north=60,west=30,z=id-98984,ze=.1},50,1)
    s.placeOf(s.entry("npc",id),MAP)
end
s.sliceEnd=math.huge
s.solve()
local q=PROVIDED.compendium.thing("quest",99003)
assert(#q.givers==1 and q.givers[1].id==99001)
assert(#q.turnins==1 and q.turnins[1].id==99002)
local api=PROVIDED.compendium
local use=WC.Use
WC.Use=function(k) if k=="compendium" then return api end return use(k) end
c.Game.OnQuest=function() end
local p,v=resolve("quest:99003")
assert(not p and v.locationKind=="role_unknown" and v.starts and v.ends)
assert(not WC.Pages.Row("quest:99003").spot)
for _,role in ipairs({"starts","ends"}) do
    a.role=role
    local p,v=resolve("quest:99003")
    assert(p and p.id==q[role].spots[1].id and v.role==role and v.locationKind=="spot",role)
    local floor=assert(p.surfaces[1])
    assert(floor.x and floor.y and floor.c and floor.z==p.id-98984)
    a.role=nil
    c.Game.OnQuest=function() return role=="ends" end
    assert(resolve("quest:99003").id==p.id and WC.Pages.Row("quest:99003").spot.id==p.id)
end
-- Single-spot named NPC whose centre refined without 3D surfaces must still resolve its
-- updated centre and visits (never returning nil,nil,nil to poison the saved pin).
local visitOnly = c.Book.blank(99004)
visitOnly.maps[MAP] = 1
s.book.npcs[99004] = visitOnly
local cl = { name="VisitOnly", windows={merchant=true}, offers={}, takes={},
    points={[MAP]={{x=300, y=600}}} }
c.Claims.cache.npc[99004] = cl
fx.project(s.applyClaim("npc", 99004, cl))
local inst, top, left = c.Game.MapOrigin(MAP)
c.Places.Add(f, {kind="interaction", src="npc", id=99004, what="merchant", map=MAP, art=2169,
    x=300, y=600, inst=inst, north=top-600*c.Map(MAP).h/1000, west=left-300*c.Map(MAP).w/1000}, 50, 1)
s.placeOf(s.entry("npc", 99004), MAP)
s.solve()
local shifted = {npc=99004, map=MAP, x=29, y=59}
local surf, visits, centre = PROVIDED.nav.spotApproach(shifted, true)
assert(surf == nil and visits and #visits == 1)
assert(centre and math.abs(centre.x - 30) < 1e-5 and math.abs(centre.y - 60) < 1e-5)
local uSurf, uVisits, uCentre = PROVIDED.nav.spotApproach(shifted, false)
assert(uSurf == nil and uVisits == nil and uCentre == nil)
WC.Use=use
