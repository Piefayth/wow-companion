"""Mounted non-collinear replay through a one-sample opening at 60 Hz.
Every render is scored, not just the first result. A known wall and its
aperture are an independent oracle; a later teleport must invalidate the fix.
Run: python tools/guard.py tools/test_nav_corridor.py.
"""
from pathlib import Path
import sys, time, math
R=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(R/'tools'))
import test_walk as w, harness_arrow as ar, luagame, timing
ss=w.TILE/512;lo=241*ss;hi=242*ss
flat=w.tw.Flat().quad((300.,-5,0),(300.,lo,0),(300.,lo,5),(300.,-5,5)).quad((300.,hi,0),(300.,w.TILE+5,0),(300.,w.TILE+5,5),(300.,hi,5))
flat.quad((100,100,20),(140,100,20),(140,140,20),(100,140,20))
L=luagame.runtime(encoding="latin1");ar.game(L)
for f in ('TravelData','Travel','Plan'):L.execute((R/'addon/WowCompanion_Travel'/(f+'.lua')).read_bytes())
w.maps({(31,31):flat},L)
L.execute((R/'addon/WowCompanion_Nav/Arrow.lua').read_bytes())
L.execute((R/'addon/WowCompanion/Background.lua').read_bytes())
g=L.globals();g.QPC=lambda:time.perf_counter()*1000
L.execute("""local T=WC.Travel;T.Data.transports={};T.Data.nodes={}; T.Data.entrances={}
local runner=Made[#Made];local words,body;for _,u in ipairs(Made) do
 if not words and u.kind=='FontString' then words=u end
 if not body and u.kind=='Texture' then body=u end end
ARROW_FRAME.IsVisible=ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end
local offset=0; debugprofilestop=function() return QPC()+offset end
debugstack=function() return 'door replay' end
local n=0;GetTimePreciseSec=function() return n/60 end
WC.Problem=error
local plans=0; local plan=T.Plan;T.Plan=function(...) plans=plans+1;return plan(...) end
local function draw() offset=offset+4 end
for i=1,2 do WC.Background(function(stop) offset=offset+math.max(0,stop-debugprofilestop());return false end) end
function tick(x,y)
 Player.north,Player.west,Player.speed,Player.run=x,y,11.2,11.2
 n=n+1;WC.First(draw);ARROW_FRAME:OnUpdate(1/60)
 local _,tx,ty=WC.Arrow.At()
 hand=select(3,WC.Arrow.Display())
 local s=words:GetText()
 runner:OnUpdate()
 return s,tx,ty,plans
end
Maps[3000]={name='door',cont=1,north0=310,west0=262}
Player.north,Player.west=290,240
PROVIDED.aim(3000,0,0,'door')""")
points=[(290.,240.),(293.,242.6),(295.8,246.6),(299.,lo+.45*ss),(300.6,lo+.55*ss),(303.2,253.8),(306.55,258.35),(309.8,261.8)]
for i in range(2000):
 s,n,y,p=g.tick(*points[0])
 if 'planning' not in s.lower() and n is not None and ' yd' in s:break
rows=[];frames=blank=bad=back=0;maximum=0
for a,b in zip(points,points[1:]):
 step=round(math.dist(a,b)/(11.2/60))
 for f in range(1,step+1):
  x,y=tuple(a[i]+(b[i]-a[i])*f/step for i in (0,1))
  s,tx,ty,p=g.tick(x,y);frames+=1
  if tx is None or ' yd' not in s:blank+=1;continue  # nothing shown: no direction to check
  # Physical aperture oracle. The live ray may point directly to an endpoint
  # THROUGH the door. It need not be aimed at the aperture from the east side.
  # The packed wall is quantized to its terrain grid plane.
  wall=round(300/ss)*ss
  goal=(310.,262.);dx,dy=goal[0]-x,goal[1]-y
  hit=(y+dy*(wall-x)/dx if dx else y)
  ref=(wall,max(lo,min(hi,hit))) if x<wall and not lo<=hit<=hi else goal
  u,v=ref[0]-x,ref[1]-y;d,e=tx-x,ty-y
  err=abs(math.degrees(math.atan2(d*v-e*u,d*u+e*v)))
  bad+=err>1e-6;maximum=max(maximum,err);back+=err>90
  rows.append((x,y,tx,ty))
  assert g.hand is not None
  # The raw floor proof is not the painted hand. Check the latter too: if
  # following it at mount speed during a full half-turn could reach the wall,
  # its intersection must be in the opening.
  if x<wall and math.cos(g.hand)>0 and (wall-x)/math.cos(g.hand)<=11.2*.5:
      assert lo-1e-6<=y+math.tan(g.hand)*(wall-x)<=hi+1e-6
assert frames==160 and back==0, (frames,blank,back)
# blank frames are the planner's work against the real clock: a time limit (tools/timing.py)
if blank and timing.over("%d of 160 frames with no direction (planning on this machine's clock)" % blank):
 raise AssertionError((frames,blank,back))
assert p==1, ("replanned inside the corridor",p)
wall=round(300/ss)*ss
for x,y,tx,ty in rows:
    assert (tx,ty)!=(x,y), "hidden needle"
    if x<wall<tx or tx<wall<x:
        hit=y+(ty-y)*(wall-x)/(tx-x)
        assert lo-1e-9<=hit<=hi+1e-9, ("through wall",x,y,tx,ty,hit)
# The public read must reject a stale waypoint even before the next OnUpdate.
g.Player.north,g.Player.west=-900,-900
assert L.eval("select(2,WC.Arrow.At())") is None
# A corridor is not an XY polygon: removing or changing the standing ordinal
# at a point with a valid straight walk invalidates that same projected ray.
L.execute("""local T=WC.Travel
local g=T.LegCorridor(1,{x=290,y=220,o=0},{x=298,y=240,o=0},function() return true end,function() end)
assert(g and g(291,222,0) and not g(291,222,1) and not g(291,222,nil))
local function check(x,y,z,q,ok)
 local f={};T.Foot(f,1,x,y,z)
 assert(f.n and f.n>0)
 assert((not not T.NearJoin(f,1,x,y,q))==ok)
 assert(not T.NearJoin(f,1,x+0.1,y,q),'old pose accepted')
end
check(120,120,0,{x=122,y=120,o=0},true)
check(120,120,nil,{x=122,y=120,o=0},false) -- floor below is not proof for the deck
check(120,120,20,{x=122,y=120,o=0},false)
check(299,220,0,{x=302,y=220,o=0},false) -- close but through wall
check(291,222,0,{x=320,y=222,o=0},false) -- not a local render-time query
""")
print("PASS",frames,"mounted frames, no hidden/backward/through-wall directions; displaced and wrong floor rejected")
