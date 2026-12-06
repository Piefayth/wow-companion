"""Route.lua offline: a quest chain (accept, kill, turn in at one spot) with a free stop between,
routed with its needs kept, one leg coming back empty once (asked again).  python tools/test_route.py  (needs `pip install lupa`)"""
import lupa, sys
from lupa import lua51
L=lua51.LuaRuntime()
L.execute("""
bit={band=function(a,b) local r,p=0,1 while a>0 and b>0 do if a%2==1 and b%2==1 then r=r+p end a=math.floor(a/2) b=math.floor(b/2) p=p*2 end return r end,
 bor=function(a,b) local r,p=0,1 while a>0 or b>0 do if a%2==1 or b%2==1 then r=r+p end a=math.floor(a/2) b=math.floor(b/2) p=p*2 end return r end,
 lshift=function(a,n) return a*2^n end}
GetTime=function() return CLOCK or 0 end WC={Errands={}} function CreateFrame() return {Hide=function() end,SetScript=function(s,k,f) ASK=f end,Show=function() end} end
""")
src=open(__import__("os").path.join(__import__("os").path.dirname(__file__),"..","addon","WowCompanion_Errands","Route.lua"),encoding='utf-8').read()
L.execute(src)
L.execute("""
local E=WC.Errands
-- points on a line: A at 0, B at 10, C at 20. Chain: accept@A(1) -> kill@C(2) -> turnin@A(3); other: x@B(4) any time
local es={{id=1,text='acc',p=0,place={}},{id=2,text='kill',p=20,needs={1},place={}},{id=3,text='turn',p=0,needs={2},place={}},{id=4,text='other',p=10,place={}}}
local st={} function E.Store() return st end function E.Changed() end function E.Aim(e) AIMED=e.text end
function E.Plan() return es end function E.Spots(e) return {{map=1,x=e.p,y=0}} end
function E.Get(id) return es[id] end
function E.MinutesText(s) return s..'' end
time=os.time WC.Say=function(t) print(t) end
WC.Use=function(c) if c=='nav' then return {travel=function(m,x,y,m2,x2,y2) if x2==20 and not FLAKED then FLAKED=true return nil,'unknown' end return math.abs(x2-x) end, jumps=function() return {} end} end end
C_Map={GetBestMapForUnit=function() return 1 end, GetPlayerMapPosition=function() return {x=0.05,y=0} end}
print(E.Route('p'))
for i=1,200 do ASK() end
CLOCK=(CLOCK or 0)+10
for i=1,200 do ASK() end
local t=E.RouteText('p') print(t) -- the needs kept: accept, then kill, then turn in (the free stop may fall anywhere: its
-- legs tie, 0-10-20-0 or 0-20-10-0)
local a, k, u = t:find('%d%. acc'), t:find('%d%. kill'), t:find('%d%. turn')
assert(a and k and u and a < k and k < u and t:find('%d%. other'), 'needs not kept')
""")
