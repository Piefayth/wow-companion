local c, b = HarvestChecklist, HarvestChecklist.BookStore.book
local function add(r, t, who) c.Book.Add(b, r, t, who or "c1") end
add({kind="taxi", map=MAP, rows={{node=5,x=350,y=450,known=true},{node=6,x=410,y=480,known=false}}}, 50)
add({kind="taxi", map=MAP, rows={{node=6,x=410,y=480,known=true}}}, 60, "alt")
add({kind="flight",src="npc",id=900,node=5,rows={{node=6,reach=c.Game.FlightState("Unreachable")}}}, 55)
add({kind="flew",node=5,seconds=74,map=MAP,x=640,y=700}, 100)
add({kind="jump",from=MAP,fx=100,fy=200,map=MAP,x=300,y=400,spell=8690,ago=1,load=2}, 103)
add({kind="bound",map=MAP,x=310,y=410,src="npc",id=9}, 104)
add({kind="ride",inst=1,rows={{t=11,x=5,y=7},{t=2,x=10,y=12}}}, 105)
assert(b.travel.c1.count==3 and b.travel["c1:0"][3].seconds==9)
WC.Travel = { Data = { transports = { [293] = { stops = {
    {c=0,x=-20,y=-30,wait=60}, {c=0,x=-120,y=-180,wait=45}
} } } } }
local facts = PROVIDED.compendium.travel(MAP)
assert(facts.bound.id == 9)
local found = {}
for _, r in ipairs(facts.legs) do
    if r.kind == "flight" and r.from.node == 5 and r.to.node == 6 then
        assert(r.usable == false and r.to.known == false and r.chartAt == 55)
        found.flight = true
    elseif r.kind == "flew" then found.flew = r.evidence.seconds == 74 and not r.to.node
    elseif r.kind == "jump" then found.jump = r.evidence.spell == 8690 and r.from.x == 100
    elseif r.transport == 293 and r.from.wait == 60 then
        found.stops = r.shore == false and r.sideAllows == nil and r.finish and r.to.wait == 45
    end
end
assert(found.flight and found.flew and found.jump and found.stops)
for _, section in ipairs(c.BookZoneModel.mapSections(MAP)) do
    for _, row in ipairs(section.rows) do
        if row.name == "transport 293" then
            assert(#row.points == 2 and row.points[1].x ~= row.points[2].x)
            return
        end
    end
end
error("missing transport stops on the zone map")
