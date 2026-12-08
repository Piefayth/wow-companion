"""Closest reachable approach on a packed cliff map, including its flight/ride graph and arrow.
From the repo root: python tools/test_approach.py (test_walk's numpy/scipy/lupa).
"""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_walk as w
import test_arrow as ar
from lupa import lua51

def main():
 L=lua51.LuaRuntime(encoding="latin1",unpack_returned_tuples=True)
 ar.game(L)
 for f in ('TravelData','Travel','Plan'): L.execute(open('addon/WowCompanion_Travel/'+f+'.lua',encoding='utf8').read())
 w.maps({(31,31):w.tw.Flat(lambda x,y:12. if x>200.01 else 0.)},L)
 L.execute("""local T=WC.Travel;T.Data.nodes={};T.Data.transports={}; T.Data.entrances={}
 local function place(x,y) return {c=1,x=x,y=y} end
 local low,high=place(100,100),place(300,100)
 local memo={}; local know=false
 function route(a,b)
 local j=T.Plan(a,b,42,function() return know end,{run=7,swim=4.72},memo,"test");local k=0
 repeat local done=j.Step(function() k=k+1;return k%9~=0 end) until done
 return j.legs
 end
 local function walk(l) return #l==1 and l[1].kind=='walk' end
 assert(walk(route(high,low)),'directed drop')
 local up=route(low,high); assert(#up==2 and up[2].kind=='bearing' and not up[2].at and up[1].to.x<200,'disconnected goal')
 -- enumerate centres independently along the cliff (its height is constant in y)
 local best=math.huge
 for i=180,211 do for j=94,98 do local x,y=(i+.5)*T.SAMPLE,(j+.5)*T.SAMPLE
 local w=T.Walk(low,place(x,y),{run=7,swim=4.72})
 while not w.Step(function() return true end) do end
 if w.seconds then best=math.min(best,(x-high.x)^2+(y-high.y)^2) end end end
 assert(math.abs(best-((up[1].to.x-high.x)^2+(up[1].to.y-high.y)^2))<1e-7)
 assert(not route(low,{c=99,x=100,y=100}))
 local function p(x) return {x=x,y=100,z=x<200 and 0 or 12,c=1,wait=2} end
 T.Data.nodes={[11]=p(105),[12]=p(290)}
 T.FlightsFrom=function(n) return n==11 and {[12]={seconds=5,hops={12}}} or {} end
 know=true
 local fly=route(low,high); assert(#fly==3 and fly[2].kind=='flight' and fly[3].to.x==high.x)
 know=false
 local tr={stops={p(110),p(290)}}; T.Data.transports={[12]=tr}
 assert(route(low,high)[2].kind=='bearing','unmeasured ride')
 tr.docks,tr.side=tr.stops,"test"
 tr.times={period=60,phase=0,leave={20,40}}
 local ride=route(low,high);assert(#ride==3 and ride[2].kind=='ride' and ride[3].to.x==high.x)
  -- Identical component numbers on another map must not make a route by themselves.
 T.Maps[0]=T.Maps[1]; local far={c=0,x=300,y=100}
 assert(not route(low,far),'mapped but unreachable continent')
 tr.stops[2].c=0
 local across=route(low,far);assert(#across==3 and across[2].kind=='ride' and across[3].to.c==0)
 local far2={c=0,x=310,y=105}
 local again=route(low,far2);local path=again[#again].path
 assert(path[#path].x==far2.x and path[#path].y==far2.y,'walk cache does not alias a different destination')
 tr.stops[2].c=1
 tr.times=nil; local un=route(low,high); assert(un[2].kind=='ride' and un[1].at and not un[2].at and not un[3].at and un[3].seconds,'unknown ride keeps actual walks only')
 tr.side='other'; assert(route(low,high)[2].kind=='bearing','ineligible service')
 T.Data.nodes={};T.Data.transports={}
 MAPEDGE=up[1].to; HIGH=high;LOW=low
 local plan=T.Plan;PLANS=0;T.Plan=function(...) PLANS=PLANS+1;return plan(...) end
 """)
 L.execute(Path(ar.ARROW).read_bytes())
 L.execute("""Maps[3000]={name='cliff',cont=1,north0=HIGH.x,west0=HIGH.y}
 Player.north,Player.west,Player.speed=LOW.x,LOW.y,7
 PROVIDED.aim(3000,0,0,'cliff')
 local function update() ARROW_FRAME:OnUpdate();RunJobs(100);ARROW_FRAME:OnUpdate() end
 local function words(t) for _,w in ipairs(Made) do if rawget(w,'text')==t then return true end end end
 update(); update();local _,x,y=WC.Arrow.At()
 assert(math.abs(x-MAPEDGE.x)<1e-8 and math.abs(y-MAPEDGE.y)<1e-8 and x~=HIGH.x,'edge needle')
 assert(words(math.floor(((x-LOW.x)^2+(y-LOW.y)^2)^.5)..' yd, to mapped edge'),'edge words')
 assert(ROUTES[#ROUTES].lines[2].kind=='bearing')
 Player.north,Player.west=x,y;update();update()
 local _,xx,yy=WC.Arrow.At();assert(xx==HIGH.x and yy==HIGH.y)
 assert(words(math.floor(((xx-x)^2+(yy-y)^2)^.5)..' yd, unmapped'),'bearing words')
 local plans=PLANS
 for i=1,100 do Player.north=x+i*.1;Player.time=i;update() end
 assert(PLANS==plans and #Jobs==0 and ROUTES[#ROUTES].lines[1].kind=='bearing' and ROUTES[#ROUTES].lines[1].from)
 -- Lateral offset along y=100 (0.52 yd off edge.y=99.48) and past-midpoint step both transition cleanly to bearing.
 for _,pos in ipairs({{x, 100}, {x + 0.1, y}, {x + 1.5, 100}}) do
  PROVIDED.release()
  Player.north,Player.west,Player.speed=LOW.x,LOW.y,7
  PROVIDED.aim(3000,0,0,'cliff')
  update(); update()
  Player.north,Player.west=pos[1],pos[2]; update(); update()
  local _,bx,by=WC.Arrow.At()
  assert(bx==HIGH.x and by==HIGH.y, 'missed bearing transition at '..pos[1]..','..pos[2])
  assert(words(math.floor(((bx-pos[1])^2+(by-pos[2])^2)^.5)..' yd, unmapped'),'bearing words after lateral/past-edge')
 end
 """)
 print('PASS directed cliff, disconnected pin, nearest independent walks, missing continent, known flight, measured ride/cache, arrow follows edge then bearing (including lateral/past-midpoint) for 100 moving frames')


def footing():
    """A missing tile, a cold mapped tile, and two distinct floors over the same XY."""
    L = lua51.LuaRuntime(encoding="latin1", unpack_returned_tuples=True)
    ar.game(L)
    for f in ('TravelData', 'Travel', 'Plan'):
        L.execute(Path('addon/WowCompanion_Travel', f+'.lua').read_bytes())
    deck = w.tw.Flat().quad((100,100,20),(140,100,20),(140,140,20),(100,140,20))
    w.maps({(31,31):deck}, L)
    L.execute(Path(ar.ARROW).read_bytes())
    L.execute(Path("addon/WowCompanion/Background.lua").read_bytes())
    L.execute("""
        local T,p,runner=WC.Travel,Player,Made[#Made]
        T.Data.nodes,T.Data.transports,T.Data.entrances={},{},{}
        WC.Problem=error; debugstack=function() return "fixture" end
        debugprofilestop=function() Clock=Clock+.01;return Clock end
        local from,pin={},{}
        local plan=T.Plan
        function T.Plan(h,g,...)
            from[#from+1],pin[#pin+1]=h,g
            return plan(h,g,...)
        end
        local words
        for _,w in ipairs(Made) do if w.kind=='FontString' then words=w;break end end
        local function draw()
            local n=LOADS
            ARROW_FRAME:OnUpdate()
            assert(LOADS==n,"render loaded terrain")
        end
        local function serve() if runner:IsShown() then runner:OnUpdate() end end
        local function tick(dx) p.north=p.north+dx;draw();serve() end
        local function aim(x)
            Maps[3000]={name="here",cont=1,north0=x,west0=120}
            PROVIDED.aim(3000,0,0,"here")
        end
        local function missing(n)
            for i=1,80 do tick(.03) end
            assert(#from==n and words:GetText():find("no mapped footing here",1,true),words:GetText())
            assert(not ROUTES[#ROUTES].lines and not runner:IsShown(),"idle negative is not idle")
        end
        p.north,p.west,p.speed=-12,120,7
        aim(40); missing(1)
        assert(T.Foot({},1,1,120)==nil,"control requires a cold tile")
        local n=LOADS
        Fight=true;p.north=1
        for i=1,12 do tick(.12) end
        assert(LOADS==n and #from==1 and not words:GetText():find("no mapped footing",1,true),"cold is not an absent floor; no load or trip in combat")
        Fight=false
        for i=1,100 do tick(.03); if ROUTES[#ROUTES].lines then break end end
        local lines=ROUTES[#ROUTES].lines
        assert(#from==2 and from[2].o==0 and from[2].x>2 and lines and lines[1].pts[#lines[1].pts].x==40)
        for i=1,40 do tick(.08) end
        assert(#from==2,"warm motion on one floor started a trip")

        p.north=-12
        aim(125);missing(3)
        local replies={}
        Harvest={Height=function(done) replies[#replies+1]=done;return true end}
        p.north=114
        for i=1,16 do tick(.05) end
        assert(#replies==1 and #from==3 and words:GetText():find("Need your floor",1,true))
        replies[1](20);draw() -- supported, but the queued trip has not been served
        Harvest=nil;aim(130);replies[1](0) -- late old observation, new destination
        Harvest={Height=function(done) done(20);return true end}
        for i=1,120 do tick(.02);if ROUTES[#ROUTES].lines then break end end
        lines=ROUTES[#ROUTES].lines
        assert(#from==4 and pin[4].x==130 and from[4].o==1 and lines and lines[1].pts[#lines[1].pts].x==130,
               "obsolete recovery, old height or wrong destination published")
        -- Recover the unchanged destination from the stacked sample as well.
        Harvest=nil;p.north=-12;aim(125);missing(5)
        p.north=115
        Harvest={Height=function(done) replies[#replies+1]=done;return true end}
        for i=1,12 do tick(.04) end
        assert(#replies==2 and #from==5)
        replies[2](20)
        for i=1,120 do tick(.02);if ROUTES[#ROUTES].lines then break end end
        assert(#from==6 and from[6].o==1 and pin[6].x==125 and ROUTES[#ROUTES].lines)

        -- Hitch resilience: moving 3 samples (3.1 yd) in one tick on the stacked upper deck preserves floor identity.
        local hf={}
        assert(T.Foot(hf,1,115,120,20)==1)
        assert(T.Foot(hf,1,118.1,120)==1,"3-sample hitch dropped stacked floor identity")
        assert(hf.pin~=nil,"active foot tile was not pinned against LRU eviction")
    """)
    print("PASS moving footing recovery: cold tile, combat, idle negative, ambiguous floor, hitch resilience, obsolete work and same-map destination")


def shipped():
    import base64
    import zlib
    root = Path("addon")
    lua = lua51.LuaRuntime(encoding="latin1", unpack_returned_tuples=True)
    lua.execute("WC={}")
    for name in ("TravelData", "Travel", "Walk", "Plan"):
        lua.execute((root / "WowCompanion_Travel" / (name + ".lua")).read_bytes())
    def load(name):
        for file in (root / name).glob("*.lua"):
            lua.execute(file.read_bytes())
        return True
    T = lua.globals().WC.Travel
    T.Game = lua.table(AddOnExists=lambda name: (root/name).is_dir(), LoadAddOn=load,
                       Inflate=lambda s: zlib.decompress(base64.b64decode(s)), Fight=lambda: False)
    known = {22,23,25,29,30,38,40,42,44,48,53,55,58,61,69,72,77,79,80,559,3242}
    cases = [(-200.91667846682867,-4648.549691894563,-192,-4463),
             (-415.9416710205405,-4928.787172485385,-400,-4696),
             (1656.9699707031,-4425.3837890625,None,None)]
    finish = lua.eval("function(j) while not j.Step(function() return true end) do end; return j.legs end")
    for x,y,ix,iy in cases:
        org = ix is None
        origin = lua.table(c=1, x=-6815.1000976562 if org else -6830, y=813 if org else 746.63)
        speed = lua.table(run=11.199999809265 if org else 7, swim=4.7222218513489)
        legs = finish(T.Plan(origin,lua.table(c=1,x=x,y=y),0,known.__contains__,speed,lua.table(),"Horde"))
        end = legs[len(legs)]
        assert (end.to.x,end.to.y)==(x,y)
        if org:
            assert [legs[i].kind for i in range(1,4)]==["walk","flight","walk"] and len(legs)==3
            assert legs[2].node==23 and abs(end.at-550.6860293502053)<1e-7
        else:
            walk=legs[len(legs)-1]
            p=walk.path[len(walk.path)]
            assert end.kind=="bearing" and end.at is None and walk.kind=="walk"
            assert (p.x,p.y)==(walk.to.x,walk.to.y)==((ix+.5)*T.SAMPLE,(iy+.5)*T.SAMPLE)
    # Errand 808. These are the 21 saved nodes, NOT every master of either faction.
    def crossing():
        speed = lua.table(run=11.199999809265,swim=4.7222218513489)
        job = T.Plan(lua.table(c=1,x=1650.4,y=-4417),lua.table(c=0,x=-14270.037,y=491.515),
                             0,known.__contains__,speed,lua.table(),"Horde")
        result = finish(job)
        assert result, job.reason
        return result
    legs = crossing()
    assert [legs[i].kind for i in range(1,len(legs)+1)] == ["walk","flight","walk","ride","walk","bearing"]
    assert legs[1].to.node==23 and list(legs[2].hops.values())==[25,80]
    assert (legs[3].to.x,legs[3].to.y,legs[3].to.z)==(-988.66,-3801.62,5.1)
    assert (legs[4].transport,legs[4].to.x,legs[4].to.y)==(241,-14287.05,555.33)
    assert abs(legs[3].at-186.24927144937834)<1e-6 and abs(legs[5].seconds-9.81030871948051)<1e-6
    assert all(legs[i].at is None for i in (4,5,6))
    assert (legs[5].to.x,legs[5].to.y)==((-13705+.5)*T.SAMPLE,(480+.5)*T.SAMPLE)
    assert (legs[6].to.x,legs[6].to.y)==(-14270.037,491.515)
    # The same character's archived chart at Undercity master 11, timestamp
    # 1796521286: Current or Reachable, excluding 68 (Unreachable).
    known.update((10,11,13,17,18,20,21,56,70,75,76,3203))
    legs = crossing()
    assert [legs[i].kind for i in range(1,len(legs)+1)] == ["walk","ride","walk","flight","walk","bearing"]
    assert legs[2].transport==285 and (legs[3].to.node,legs[4].to.node)==(20,18)
    assert legs[4].seconds>0 and all(legs[i].at is None for i in range(2,7))
    print("PASS errand 808, neutral boat and Horde zeppelin, real land legs, no ETA after either crossing")
    print("PASS both Durotar approaches and unchanged mounted Orgrimmar trip on shipped maps")


if __name__ == "__main__":
    footing()
    main()
    shipped()
