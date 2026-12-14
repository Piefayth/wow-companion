"""Exercise the private passive recorder in Lua 5.1, including the real HUD observation.
python -I tools/guard.py tools/test_arrow_incidents.py
"""
import re,sys,time
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
import game,luagame,harness_arrow as ar
SRC=Path(game.DATA)/"addons"/"WowCompanion_Preferences"/"ArrowIncidents.lua"
if not SRC.is_file():
    sys.exit(f"private addon absent ({SRC})")
src_text=SRC.read_text(encoding="utf-8")
m=re.search(r'first~="([^"]+)"\s+or\s+\w+~="([^"]+)"',src_text)
assert m,"character gate not found in ArrowIncidents.lua"
ALLOW_FIRST,ALLOW_LAST=m.group(1),m.group(2)
L=luagame.runtime()
ar.game(L)
L.execute(Path(ar.ARROW).read_bytes())
L.execute("""
ARROW_FRAME.IsVisible=ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha=function(s) return s.alpha end
ARROW_FRAME.HookScript=function(_,k,fn) hooks[k]=fn end
function wipe(t) for k in pairs(t) do t[k]=nil end end
hooks={};SlashCmdList={}; first='Other'; last='Tester'
function UnitName() return first,last end
WC.Module=function() M={Event=function(_,k,f) events[k]=f end};return M end;events={}
Maps[3000]={name='lab',cont=1,north0=100,west0=200}
-- (a planner that never answers: no job runs here, so an aim stays planning with no fabricated needle)
WC.Travel={Data={nodes={}}, Dataset=function() return 1 end, Locate=function(c,x,y) return {c=c,p=1,a=1,x=x,y=y,z=0} end}
""")
L.execute(src_text)
L.globals().ALLOW_FIRST,L.globals().ALLOW_LAST=ALLOW_FIRST,ALLOW_LAST
L.execute("""
M:Enable();events.PLAYER_LOGIN();assert(not hooks.OnUpdate and not WCArrowIncidents)
first,last=ALLOW_FIRST,ALLOW_LAST;events.PLAYER_LOGIN()
PROVIDED.aim(3000,0,0,'real');ARROW_FRAME:OnUpdate(.2)
local id,name,why,blank,r=WC.Arrow.Observation()
assert(id and name=='real' and not why and r[2]=='planning' and r[3]==nil and r[6]==0)
local real=WC.Arrow.Observation
function bench(n,dt) for i=1,n do Clock=Clock+1000*dt;hooks.OnUpdate(nil,dt) end end
measure=function() bench(100000,.2) end
PROVIDED.release();assert(not WC.Arrow.Observation())
PROVIDED.aim(3000,0,0,'real');ARROW_FRAME:OnUpdate(.2)
""")
t=time.perf_counter();L.globals().measure()
print(f"Offline Lua: {(time.perf_counter()-t)*1e6/100000:.2f} us/normal sample including real Observation with stubbed client APIs.")
L.execute("""
hooks.OnHide()
local now=100; local id={}; local dest='A'; local issue;local hand,face=1,0;local blanks=0
WC.Arrow.Display=function() return id end
WC.Arrow.Observation=function()
 return id,dest,issue,blanks,{now,issue or 'route',hand,face,1,100,200,7,0,2,nil,'request',1,99,205,20,0}
end
local function run(n) for i=1,n do now=now+.2;hooks.OnUpdate(nil,.2) end end
local db=WCArrowIncidents
run(40000);assert(#db.clips==0)
issue='no verified crossing route';hand=nil;run(40000)
assert(#db.clips==1 and db.total==1)
local a=db.clips[1];assert(a.cause==issue and #a.rows>=49 and #a.rows<=51 and a.ended=='complete')
assert(a.rows[1][1]<a.trigger and a.rows[#a.rows][1]>a.trigger+4.5 and a.rows[#a.rows][2]==issue)
local t=a.rows[1][1]
id={};dest='B';issue=nil;hand=1;run(1); face=2;hand=-1;run(1)
assert(db.total==1,'facing change mistaken for turn')
hand=2;run(1);assert(db.total==2 and db.clips[2].cause=='bearing changed >90 degrees' and #db.clips[2].rows==3)
hooks.OnHide();assert(db.clips[2].ended=='route ended')
run(1);blanks=4;run(1);assert(db.clips[3].cause=='steering gap between samples')
run(31);SlashCmdList.WCNAVMARK();id={};dest='C';run(1);assert(db.total==3,'mark crossed trips')
for i=1,12 do SlashCmdList.WCNAVMARK();run(32) end
assert(db.total==15 and #db.clips==6 and db.clips[1].id==10 and a.rows[1][1]==t)
for _,c in ipairs(db.clips) do assert(c.destination=='C' and c.cause=='player mark' and #c.rows<=51) end
""")
print("PASS: alternate character, no idle frame, two hours stable, sustained failure, pre/post bounds, same-trip world turns, short gaps, interrupted clips, marks and eviction.")
