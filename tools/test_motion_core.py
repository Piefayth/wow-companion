"""Exercise Core's production motion driver against deterministic widget events."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
import luagame

SOURCE = (Path(luagame.ROOT) / "addon/WowCompanion/Motion.lua").read_text(encoding="utf-8")
SETUP = r"""
function frame()
    local f={alpha=1}
    function f:SetScript(k,fn) self[k]=fn end
    function f:HookScript(k,fn) assert(not self[k]); self[k]=fn end
    function f:IsVisible() return not self.hidden end
    function f:IsProtected() return self.protected end
    function f:GetAlpha() return self.alpha end
    function f:SetAlpha(a) self.alpha=a end
    function f:SetHeight(h) self.h=h end
    function f:GetHeight() return self.h end
    function f:IsShown() return not self.hidden end
    function f:GetText() return "abc" end
    function f:SetAlphaGradient() self.mask=true end
    function f:ClearAlphaGradient() self.mask=nil end
    return f
end
CreateFrame=frame
function InCombatLockdown() return combat end
WC={Perf={Wrap=function(_,fn) return fn end},
    AfterCombat=function(fn) pending=fn end}
function close(a,b) assert(math.abs(a-b)<1e-6,a.." vs "..b) end
"""
CASE = r"""
local m=WC.Motion
local function run(n,dt) for i=1,n do m.Step(dt) end end
local function idle()
    assert(m.ActiveCount()==0 and not WC.Kept("Motion").driver.OnUpdate)
end
local a=frame()
local n,order=0,""
local g=m.Group(a,{onCommit=function() n=n+1;order=order.."a" end})
local b=m.Group(a,{onCommit=function() order=order.."b" end})
local c=m.Group(a,{order=10,onCommit=function() order=order.."c" end})
b:Wake();g:Wake();c:Wake()
m.Step(.01)
assert(order=="cab")
idle()
for _,hz in ipairs({30,60,120,144}) do
    local t=g:Track({curve="carry",duration=.18})
    t:To(100)
    run(hz/6,1/hz)
    local u=1/6/.18
    close(t:Get(),100*u*u*(3-2*u))
    m.Step(1/60);assert(t:Settled());idle()
    t:Destroy()
end
local x=g:Track({curve="carry"})
-- The map and chart use one arrival boundary for all dimensions.
for _,hz in ipairs({30,60,120,144}) do
    local pan,zoom
    local camera=m.Group(a,{arrived=function()
        return math.abs(pan:Get()-pan:Target())<.001 and math.abs(zoom:Get()-zoom:Target())<.001
    end})
    pan=camera:Track({curve="exp",tau=.09})
    zoom=camera:Track({curve="exp",tau=.09,log=true,value=1})
    pan:To(100);zoom:To(4)
    run(hz/6,1/hz)
    local k=1-math.exp(-1/6/.09)
    close(pan:Get(),100*k);close(zoom:Get(),4^k)
    local here=pan:Get()
    pan:To(-50);close(pan:Get(),here)
    run(hz*2,1/hz);idle();close(pan:Get(),-50);close(zoom:Get(),4)
    camera:Destroy()
end
local spring
local fades=m.Group(a,{arrived=function() return math.abs(spring:Get()-spring:Target())<.00001 end})
spring=fades:Track({curve="spring",duration=.18})
spring:To(100);m.Step(.05);m.Step(.01)
local k=5.83/.18*.06
close(spring:Get(),100*(1-(1+k)*math.exp(-k)))
spring:To(60)
for i=1,80 do local v=spring:Get();m.Step(.01);assert(spring:Get()>=v and spring:Get()<=60) end
idle()
spring:To(0);m.Step(.02);spring:To(100)
assert(spring:Velocity()==0)
fades:Destroy();idle()
x:To(100)
m.Step(2)
local u=.05/.18
close(x:Get(),100*u*u*(3-2*u))
m.Step(.01)
x:To(60)
for i=1,80 do local before=x:Get();m.Step(.01);assert(x:Get()>=before and x:Get()<=60) end
x:To(200);m.Step(.05)
local v=x:Velocity()
x:To(300);close(v,x:Velocity())
x:To(10)
for i=1,80 do local before=x:Get();m.Step(.01);assert(x:Get()<=before and x:Get()>=10) end
idle()
local p=g:Track({curve="smooth",duration=.32})
p:To(1)
run(4,.04);close(p:Get(),.5)
local tick=WC.Kept("Motion").driver
RELOAD()
assert(tick==WC.Kept("Motion").driver and m==WC.Motion)
run(4,.04);assert(p:Settled());close(p:Get(),1)
x:To(4);a:OnHide();idle();close(x:Get(),4)
m.SetReduced(true)
local before=n
p:To(0);x:To(33)
assert(n==before);g:Flush();assert(n==before+1);idle()
m.SetReduced(false)
local ink=g:Ink()
local f=frame()
local old=g:Bind(f,"a")
local tr=g:Track({binding=old,onSettle=function() error("stale") end})
tr:To(1)
ink:Reveal(f,"a",true,"a");assert(f.mask)
g:Bind(f,"b");assert(not f.mask and not old.live)
ink:Reveal(f,nil,false,"b");assert(f.alpha<1)
assert(g:Bind(f,"a")~=old and f.alpha==1)
m.Step(.01);idle()
local swap=g:Swap()
g:Bind(f,"nudge")
for i=1,30 do swap:Nudge(f,1);m.Step(.01);assert(f.alpha>=.65 and f.alpha<1) end
g:Release(f);close(f.alpha,1);m.Step(.01);idle()
swap:Nudge(f,-1);run(3,.05);close(f.alpha,1);idle()
local out=frame()
combat=true;out.protected=true
assert(not g:CanMove(out) and g:CanMove(f))
combat=false;pending();idle()
local receipt=0
local s,child=frame(),frame()
s.h,s.pos,s.range=100,0,0
function s:GetVerticalScrollRange() return self.range end
function s:GetVerticalScroll() return self.pos end
function s:SetVerticalScroll(v)
    assert(m.Writing(self))
    receipt=receipt+1
    self.pos=math.min(self.range,math.max(0,v))
end
local sc=g:Scroll(s,child)
function s:UpdateScrollChildRect()
    assert(m.Writing(self))
    local old=self.range
    self.range=math.max(0,child.h-self.h)
    if self.native then self.pos=math.min(self.pos,self.range) end
    if old~=self.range then sc:RangeChanged() end
    if self.fail then error("deliberate failed commit") end
end
local height=g:Track({duration=.32,curve="smooth"})
g:OnCommit(function() sc:Commit(height:Get()) end)
for _,view in ipairs({100,100.5,100.375}) do
    s.h=view
    for _,start in ipairs({20,60,100,220}) do
        height:Jump(start);sc:PinBottom(true);g:Flush()
        for _,dest in ipairs({start+70,start}) do
            local from=height:Get()
            height:To(dest)
            for i=1,16 do
                receipt=0;m.Step(.02)
                local u=i/16
                local p=u*u*(3-2*u)
                local h=from+(dest-from)*p
                local y=math.max(0,h-s.h)
                assert(receipt<=1)
                close(child.h,h); close(sc:Slack(),0)
                close(s.pos,y); close(sc:VisualHeight()-s.pos,math.min(s.h,h))
                assert(sc:Mode()=="bottom" and not m.Writing(s))
            end
            close(sc:Slack(),0);idle()
        end
    end
end
-- A bottom pin is a constraint even if the viewport moves during growth.
for _,view in ipairs({100.375,100.6,100.125,99.75}) do
    s.h=view
    sc:Commit(100.6)
    close(sc:VisualHeight(),100.6);close(sc:Slack(),0)
    close(s.pos,math.max(0,100.6-view))
end
s.h=100
height:Jump(200);g:Flush()
s.pos=25
assert(not sc:AtEnd())
sc:PinBottom()
for i=0,18 do
    if i>0 then m.Step(.01) end
    close(child.h,200);close(sc:Slack(),0)
    local u=i/18
    close(s.pos,25+75*u*u*(3-2*u))
end
idle()
for _,native in ipairs({true,false}) do
    s.native=native
    sc:PinBottom(true);sc:Commit(180)
    s.pos=s.pos-10;sc:Commit(220);assert(sc:Mode()=="free");close(s.pos,70)
    receipt=0;sc:Commit(130)
    close(s.pos,30);close(sc:VisualScroll(),30)
    assert(receipt==(native and 0 or 1) and not m.Writing(s) and sc:Mode()=="free")
    sc:Commit(220);close(s.pos,30);assert(sc:Mode()=="free")
end
s.fail=true;assert(not pcall(sc.Commit,sc,200) and not m.Writing(s))
s.fail=false
g:Destroy();idle()
local d=m.Group(frame())
local other=d:Track({duration=.05})
d:Track({duration=.05,onSettle=function() other:To(10) end}):To(1)
m.Step(.05);assert(d:IsActive());m.Step(.05);idle()
"""


if __name__ == "__main__":
    lua = luagame.runtime()
    lua.execute(SETUP)
    lua.execute(SOURCE)
    lua.globals().RELOAD = lambda: lua.execute(SOURCE)
    lua.execute(CASE)
    print("Core motion: easing, rebind, batch, scroll, nudge, combat, idle passed.")
