-- The same map pin through Aim, Nav, Plan and Walk. The player's fresh
-- observation changes only altitude. Neither the pin nor the player moves.
Player.cont,Player.north,Player.west = 1,x,y
local function frame()
    ARROW_FRAME:OnUpdate(1/60)
    RunJobs()
    ARROW_FRAME:OnUpdate(1/60)
end
local height = 46.22
Harvest={Height=function(done) done(height,.01) return true end}
local point = {map=1454,x=45.4,y=55.6,npc=3331,service="merchant"}
assert(WC.Aim.Set("test",3331,{point},"Kareth")=="rejected")
assert(not WC.Arrow.At() and not WC.Aim.Holds("test",3331))
Maps[1454]={cont=1,north0=x+556,west0=y+454,name="Orgrimmar"}
ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
assert(WC.Aim.Set("test",3331,{point},"Kareth")=="accepted")
assert(WC.Aim.Set("next",1,{{map=999,x=1,y=2}})=="rejected")
assert(WC.Aim.Holds("test",3331))
frame()
local aim,mode = WC.Arrow.Display()
-- On the roof over the shop the ways to its decks part at once.
assert(mode == T.UNKNOWN_FLOOR..": lowest or middle or highest" and not WC.Arrow.At() and not WC.Aim.Arrived("test",3331),mode)
-- Dec 11, the last measured footstep before this merchant window.
point.surfaces={{c=1,x=1755.224224,y=-4315.185632,z=5.9,ze=.145,
                 window={x=1751.737926,y=-4318.515415,span=23.2}}}
WC.Aim.Set("test",3331,{point},"Kareth")
frame()
aim,mode = WC.Arrow.Display()
assert(mode=="route" and not aim.way.text,mode)
assert(aim.way.legs.surface.window and not WC.Aim.Arrived("test",3331))
point.surfaces={{c=1,x=x,y=y,z=6,ze=.01}}
WC.Aim.Set("test",3331,{point},"Kareth")
frame()
aim,mode = WC.Arrow.Display()
assert(mode == "route" and not WC.Aim.Arrived("test",3331),mode)
assert(aim.way.legs.destination.point.npc==3331 and aim.way.legs.surface.ze==.01)
height=6
Harvest.HeightSample={c=1,x=x,y=y,z=height,ze=.01}
frame()
assert(aim.stand.at.p==LOW and WC.Aim.Arrived("test",3331))
height=46.22
Harvest.HeightSample={c=1,x=x,y=y,z=height,ze=.01}
assert(not WC.Aim.Arrived("test",3331))
frame()
assert(aim.stand.at.p==ROOF and not WC.Aim.Arrived("test",3331))
local GD = WowCompanionCompendium.BookGuide
local function stand(n,w,z)
    Player.north, Player.west, height = n,w,z
    Harvest.HeightSample = {c=1,x=n,y=w,z=z,ze=.01}
end
for _, s in ipairs(starts) do
    for _, z in ipairs({false,6,16.35}) do
        stand(s[1],s[2],nil)
        Harvest.HeightSample = nil
        SAID, SURFACES = nil, z and {{c=1,x=x,y=y,z=z,ze=.01}} or nil
        GD.start({key="npc:3331",e={npc=3331},map=1454,service="merchant",name="Kareth"})
        frame()
        GD.plate("nameplate1")
        assert(GD.cur and SAID=="Kareth in view")
        stand(x,y,46.22)
        frame()
        GD.step()
        assert(GD.cur and not GD.cur.reached[1] and WC.Aim.Holds("compendium","npc:3331"), tostring(SAID))
        assert(SAID=="Kareth in view", tostring(SAID))
        if z then
            stand(x,y,z)
            frame()
            GD.step()
            local a,m = WC.Arrow.Display()
            assert(not GD.cur and SAID=="Kareth: you're there" and not WC.Aim.Holds("compendium"),
                table.concat({s[3],z,SAID or "-",m or "-",a and a.stand.at and a.stand.at.p or "-"}, " "))
        else
            GD.stop()
        end
    end
end
stand(x,y,46.22)
Harvest.HeightSample = nil
local callback
Harvest.Height = function(done) callback=done return true end
WC.Aim.Set("test",3331,{point},"Kareth")
frame()
Player.north = x+30
callback(6,.01)
assert(not WC.Arrow.Display().z and not WC.Aim.Arrived("test",3331))
WC.Aim.Release()
