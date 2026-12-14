"""Exercise the installed field-lap code against two HUDs in Lua 5.1; no input to the client."""
from pathlib import Path
import re
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import game
import luagame
from nav.fieldlap import report
R=Path(__file__).resolve().parents[1]
SRC=Path(game.DATA)/"addons"/"WowCompanion_Preferences"/"FieldLap.lua"
if not SRC.is_file():
    sys.exit(f"private addon absent ({SRC})")
src_text=SRC.read_text(encoding="utf-8")
m=re.search(r'first~="([^"]+)"\s+or\s+\w+~="([^"]+)"',src_text)
assert m,"character gate not found in FieldLap.lua"
ALLOW_FIRST,ALLOW_LAST=m.group(1),m.group(2)
import harness_arrow as ar
L=luagame.runtime()
# Exercise the actual producer in the same VM as the checkpoint and its frame sampler.
ar.game(L); L.execute((R/'addon/WowCompanion_Nav/Arrow.lua').read_bytes())
L.execute("""
Maps[3010]={name="lab",cont=1,north0=20,west0=40}
Fight=true; PROVIDED.aim(3010,0,0,"slope fixture")
realObservation=WC.Arrow.Observation
""")
L.execute("""
t=0; first='Other'; last='Tester'; n=50.10244152*100;w=68.65806612*100
function unit(x) return x end
WC={Module=function() mod={Event=function(self,k,f) events[k]=f end};return mod end, Say=function(s) msg=s end}
events={};providers={};function WC.Provide(k,n,o) providers[n]=o end
function WC.Use(k) return k=='nav' and nav or providers.Polestar end
function WC.Has() return 'WowCompanion_Nav' end
function UnitName() return first,last end
function UnitPosition() return n,w,0,1 end
function GetPlayerFacing() return 0 end
function GetUnitSpeed() return 7 end
GetTimePreciseSec=function() return t end
GetServerTime=function() return 9 end
GetBuildInfo=function() return '1','71309' end
C_AddOns={GetAddOnMetadata=function() return 'test' end}
InCombatLockdown=function() return false end; issecretvalue=function() return false end;SlashCmdList={}
function frame()
 return {Show=function(self) self.shown=true end,Hide=function(self) self.shown=false end,SetScript=function(self,k,f) self[k]=f end,
 GetNumPoints=function() return 1 end,GetPoint=function() return 'TOP',UIParent,'TOP',0,-150 end,
 ClearAllPoints=function() end,SetPoint=function(self,s) self.anchor=s end,GetEffectiveScale=function() return 1 end,
 GetCenter=function() return 200 end, GetWidth=function() return 800 end, IsVisible=function() return true end,
 GetEffectiveAlpha=function() return 1 end,IsShown=function() return true end}
end
CreateFrame=function() watcher=frame();return watcher end; UIParent=frame(); hud=frame()
WC.Arrow={Display=function() return token, 'route', 0,hud end}
nav={world=function(_,x,y) return 1,x*100,y*100 end,aim=function(_,x,y) token={};gx=x*100;gy=y*100;return true end,
 release=function() token=nil end}
a={frame=frame(),dial=frame(),body=frame(),GetMode=function() return mode or 'travel' end, IsBusy=function() return false end, GetAngle=function() return 0.2 end}
Polestar={Get=function(k) return k=='nav.arrow' end,ArrowHidden=function() return false end,
 Nav={arrow=a,IsOverride=function() return who~=nil end, IsHeld=function() return false end,HiddenWithGuide=function()return false end,
 API={Active=function() return who~=nil,who end, Navigate=function(owner,_,x,y) who=owner;px=x;py=y;return true end,
 Cancel=function(owner) if owner==who then who=nil end end}}}
""")
L.execute((R/'addon/WowCompanion/Providers/Nav.lua').read_bytes())
L.execute(src_text)
L.globals().ALLOW_FIRST,L.globals().ALLOW_LAST=ALLOW_FIRST,ALLOW_LAST
L.execute("""
mod:Enable();events.PLAYER_LOGIN();assert(not WC.FieldLap)
first=ALLOW_FIRST;last='WrongLast';events.PLAYER_LOGIN();assert(not WC.FieldLap)
last=ALLOW_LAST;events.PLAYER_LOGIN();assert(WC.FieldLap)
who='player';WC.FieldLap();assert(not WCLapLog and who=='player');who=nil
token={};WC.FieldLap();assert(not WCLapLog and token);token=nil
local start=n;n=0;WC.FieldLap();assert(token and not WCLapLog and not who);local staging=token;WC.FieldLap();assert(token==staging);WC.FieldLap('stop');assert(not token);n=0;WC.FieldLap();n=start
WC.FieldLap();assert(WCLapLog and hud.anchor=='LEFT')
for i=1,4 do
 assert(math.abs(px*10000-gx)<1e-8 and math.abs(py*10000-gy)<1e-8)
 t=t+0.13;watcher:OnUpdate(.02);WC.FieldLap();assert(WCLapLog.result=='recording' and gx~=n)
 WC.FieldLap('mark');n=gx;w=gy;t=t+.11;mode='arrived';watcher:OnUpdate(.03);WC.FieldLap();mode=nil
end
assert(WCLapLog.result=='complete' and #WCLapLog.rows==8 and not token and not who and not watcher.shown and hud.anchor=='TOP')
saved=WCLapLog;WC.FieldLap();assert(saved==WCLapLog)
WC.FieldLap('new');local other={};token=other;who='new user aim';t=t+0.2;watcher:OnUpdate(.02)
assert(WCLapLog.result=='destination replaced' and who=='new user aim' and token==other)
""")
d=L.globals().saved
rows,out=report(dict(schema=d.schema,result=d.result,rows=list(d.rows.values()),events=list(d.events.values())))
assert len(rows)==8 and len(out)==17 and sum('no visible needle 1/2' in s for s in out)==4,out
print('PASS alternate characters excluded; all four identical endpoint pairs, stale ownership, player marks, hidden angles, refusal, cleanup and report.')
# Run the actual Compass paint and timing code too; At() would do extra work and report an unpainted bearing.
# Without Travel, Arrow refuses to fabricate a bearing ("Travel unavailable").
A=luagame.runtime()
ar.game(A);A.execute((R/'addon/WowCompanion_Nav/Arrow.lua').read_bytes())
A.execute("""
function LOAD_TRAVEL() end
ARROW_FRAME.IsVisible=function(self) return self:IsShown() end
ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end
Maps[3010]={name="lab",cont=1,north0=20,west0=40}
local id,m,a=WC.Arrow.Display();assert(id==nil and a==nil)
PROVIDED.aim(3010,0,0,"test")
id,m,a=WC.Arrow.Display();assert(id and a==nil)
ARROW_FRAME:OnUpdate()
local live,mode,angle=WC.Arrow.Display();assert(live==id and mode=="Travel unavailable" and angle==nil)
""")
import harness_walk as tw
W=tw.game(tw.one(tw.ground(0.0)))
W.execute("""
ARROW_FRAME.IsVisible=function(self) return self:IsShown() end
ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end
Player.north,Player.west=10,10
Maps[3010]={name="lab",cont=1,north0=30,west0=50}
local id,m,a=WC.Arrow.Display();assert(id==nil and a==nil)
PROVIDED.aim(3010,0,0,"test")
id,m,a=WC.Arrow.Display();assert(id and a==nil)
for i=1,40 do ARROW_FRAME:OnUpdate(1/60); RunJobs(100); if select(3,WC.Arrow.Display()) then break end end
local live,mode,angle=WC.Arrow.Display();assert(live==id and angle and math.abs(angle-math.atan2(40,20))<0.00001, tostring(mode)..","..tostring(angle))
Player.taxi=true; ARROW_FRAME:OnUpdate(1/60);assert(select(3,WC.Arrow.Display())==nil)
PROVIDED.aim(3010,0,0,"test");assert(WC.Arrow.Display()~=id and select(3,WC.Arrow.Display())==nil)
PROVIDED.release();assert(WC.Arrow.Display()==nil)
""")
print('PASS actual Companion HUD: measured painted angle, not aim; hidden, re-aimed and released states distinct.')

# The hill reuses both HUDs but preserves the tower trace and all prior attempts.
L.execute("""
token=nil;who=nil;IsFalling=function() return fall or false end
IsSwimming=function() return false end;IsFlying=IsSwimming;IsMounted=function() return mount or false end
WC.Arrow.Observation=realObservation
local city=WCLapLog
WC.FieldLap('slope');assert(token and not WCSlopeLog);n=gx;w=gy
mount=true;WC.FieldLap('slope');assert(not WCSlopeLog);mount=false
WC.FieldLap('slope');local hill=WCSlopeLog[1];assert(hill.schema==2 and #hill.rows==1)
local x,y=gx,gy;WC.FieldLap('slope');assert(gx==x and gy==y and hill.events[2]:find('player ended short',1,true))
WC.FieldLap('slope');assert(#hill.events==3);n=gx;w=gy;WC.FieldLap('slope')
local basex,basey=gx,gy;n=gx;w=gy;WC.FieldLap('slope');assert(gx==x and gy==y)
local before=#hill.rows;t=t+0.01;fall=true;watcher:OnUpdate(.01);assert(#hill.rows==before+1)
n=x;w=y;WC.FieldLap('slope');assert(gx==x and gy==y)
t=t+.01;fall=false;watcher:OnUpdate(.01);WC.FieldLap('slope')
n=gx;w=gy;WC.FieldLap('slope');n=gx;w=gy;WC.FieldLap('slope')
assert(hill.result=='complete' and city==WCLapLog and not token and not who);sh=hill
WC.FieldLap('slope');n=gx;w=gy;WC.FieldLap('slope');events.PLAYER_LEAVING_WORLD()
assert(WCSlopeLog[1]==hill and WCSlopeLog[2].result=='left world' and WCLapLog==city)
WC.FieldLap('slope');WC.Arrow.Observation=function() error('unreadable sample') end
t=t+.11;watcher:OnUpdate(.01)
assert(WCSlopeLog[3].result:find('unreadable sample',1,true) and not watcher.shown and not token and not who)
""")
from nav.fieldlap import slope_report
d=L.globals().sh
rows,out=slope_report(dict(schema=2,result=d.result,rows=list(d.rows.values()),events=list(d.events.values())),lambda n,w:(0,1.22))
assert sum('at endpoint' in v for v in out)==3 and 'ended short' in out[1] and any(r[13]=='1' for r in rows) and all(r[17]=='-' for r in rows)
print("PASS hill: on-foot gate, short climb vs reposition, identical uphill endpoints, descent/traverse, takeoff and landing between ticks, both histories retained, CSV and logout.")
