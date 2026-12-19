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
WC.Use=use
