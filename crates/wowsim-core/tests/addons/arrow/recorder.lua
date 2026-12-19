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

local src=...
ALLOW_FIRST,ALLOW_LAST=src:match('first~="([^"]+)"%s+or%s+%w+~="([^"]+)"')
assert(ALLOW_FIRST and ALLOW_LAST, "missing character check")
assert(loadstring(src,"@ArrowIncidents.lua"))()
M:Enable();events.PLAYER_LOGIN();assert(not hooks.OnUpdate and not WCArrowIncidents)
first,last=ALLOW_FIRST,ALLOW_LAST;events.PLAYER_LOGIN()
PROVIDED.aim(3000,0,0,'real');ARROW_FRAME:OnUpdate(.2)
local id,name,why,blank,r=WC.Arrow.Observation()
assert(id and name=='real' and not why and r[2]=='planning' and r[3]==nil and r[6]==0)
function bench(n,dt) for i=1,n do Clock=Clock+1000*dt;hooks.OnUpdate(nil,dt) end end
measure=function() bench(100000,.2) end
PROVIDED.release();assert(not WC.Arrow.Observation())
PROVIDED.aim(3000,0,0,'real');ARROW_FRAME:OnUpdate(.2)
