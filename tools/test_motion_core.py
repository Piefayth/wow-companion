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
    function f:SetShown(v) self.hidden=not v end
    function f:IsShown() return not self.hidden end
    function f:GetText() return "abc" end
    function f:SetAlphaGradient() self.mask=true end
    function f:ClearAlphaGradient() self.mask=nil end
    return f
end
CreateFrame=frame
function InCombatLockdown() return combat end
WC={Style={Pixel=function(f) return f.unit or 1 end},Perf={Wrap=function(_,fn) return fn end},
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
    local t=g:Track({value=0,duration=.18,eps=0})
    t:To(100)
    run(hz/6,1/hz)
    local k=5.83/.18/6
    close(t:Get(),100*(1-(1+k)*math.exp(-k)))
    t:Destroy()
end
local x=g:Track({})
x:To(100)
m.Step(2)
local k=5.83/.18*.05
close(x:Get(),100*(1-(1+k)*math.exp(-k)))
m.Step(.01)
x:To(60)
for i=1,80 do local before=x:Get();m.Step(.01);assert(x:Get()>=before and x:Get()<=60) end
x:To(200);m.Step(.05)
local v=x:Velocity()
x:To(300);close(v,x:Velocity())
x:To(10)
for i=1,80 do local before=x:Get();m.Step(.01);assert(x:Get()<=before and x:Get()>=10) end
idle()
local p=g:Track({mode="ease",curve="smooth",duration=.32})
local q=g:Track({mode="exp",log=true,value=1})
p:To(1);q:To(4)
run(4,.04);close(p:Get(),.5);assert(q:Get()>1 and q:Get()<4)
local tick=WC.Kept("Motion").driver
RELOAD()
assert(tick==WC.Kept("Motion").driver and m==WC.Motion)
run(4,.04);assert(p:Settled());close(p:Get(),1)
a:OnHide();idle();close(q:Get(),4)
m.SetReduced(true)
local before=n
p:To(0);q:To(2);x:To(33)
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
local stack=g:Stack({mode="ease",duration=.2,curve="smooth"})
local one,two={key="first",height=12},{key="second",height=18}
stack:Layout({one,two});run(2,.05)
close(stack:VisualBottom(),15)
stack:Shift(20);g:Flush();close(stack:VisualBottom(),35);close(stack:TargetBottom(),50)
run(2,.05);stack:Layout({one});run(2,.05);close(stack:VisualBottom(),41)
run(2,.05);assert(not stack:State("second"));idle()
local recycled,returns=frame(),0
local pool=g:Stack({mode="ease",duration=.1,onExit=function() returns=returns+1 end})
local function reuse(key,h)
    pool:Layout({{key=key,height=h,clip=recycled}})
    g:Flush()
end
reuse("a",14);run(2,.05)
reuse("b",35);m.Step(.04)
reuse("a",20);run(3,.05)
assert(returns==0 and recycled.h==20 and recycled:IsShown())
pool:Layout({});run(2,.05)
assert(returns==1 and not recycled:IsShown() and not g.bindings[recycled]);idle()
local swap=g:Swap()
for i=1,30 do swap:Nudge(f,1);m.Step(.01);assert(f.alpha>=.65) end
run(5,.05);idle()
local out=frame()
swap:Crossfade(f,out,{onDone=function(o) assert(o==out);o.hidden=true end})
run(4,.05);assert(out.hidden);idle()
combat=true;out.protected=true
assert(not g:CanMove(out) and g:CanMove(f))
combat=false;pending();idle()
local receipt=0
local h,s,child=100,frame(),frame()
s.h,s.pos,s.range=100,0,0
function s:GetVerticalScrollRange() return self.range end
function s:GetVerticalScroll() return self.pos end
function s:SetVerticalScroll(v) receipt=receipt+1;self.pos=v end
local sc=g:Scroll(s,child,{mode="ease",duration=.32,curve="smooth"})
function s:UpdateScrollChildRect()
    assert(m.Writing(self))
    self.range=math.max(0,child.h-self.h)
    sc:RangeChanged()
    if self.fail then error("deliberate failed commit") end
end
local height=g:Track({mode="ease",duration=.32,curve="smooth"})
g:OnCommit(function() sc:Commit(height:Get()) end)
for _,unit in ipairs({1,.5,.375}) do
    s.unit=unit
    for _,start in ipairs({20,60,100,220}) do
        height:Jump(start);sc:PinBottom(true);sc:SetTarget(start,{instant=true});g:Flush()
        for _,dest in ipairs({start+70,start}) do
            local from=height:Get()
            height:To(dest);sc:SetTarget(dest)
            for i=1,16 do
                receipt=0;m.Step(.02)
                local u=i/16
                local p=u*u*(3-2*u)
                local y=math.max(0,from-100)*(1-p)+math.max(0,dest-100)*p
                assert(receipt<=1 and math.abs(s.pos-y)<=unit+1e-8)
                assert(math.abs(sc:VisualHeight()-s.pos-(height:Get()-y))<=unit+1e-8)
                assert(sc:Mode()=="bottom" and not m.Writing(s))
            end
            close(sc:Slack(),0);idle()
        end
    end
end
s.unit=1
sc.offset:Jump(.4);sc:Commit(100.6)
close(sc:VisualHeight(),100);close(sc:Slack(),0)
sc:Commit(180)
s.pos=s.pos-10;sc:Commit(220);assert(sc:Mode()=="free");close(s.pos,70)
receipt=0;sc:Commit(130);close(s.pos,30);assert(receipt==1)
s.fail=true;assert(not pcall(sc.Commit,sc,200) and not m.Writing(s))
s.fail=false
g:Destroy();idle()
local d=m.Group(frame())
local other=d:Track({mode="ease",duration=.05})
d:Track({mode="ease",duration=.05,onSettle=function() other:To(10) end}):To(1)
m.Step(.05);assert(d:IsActive());m.Step(.05);idle()
"""


if __name__ == "__main__":
    lua = luagame.runtime()
    lua.execute(SETUP)
    lua.execute(SOURCE)
    lua.globals().RELOAD = lambda: lua.execute(SOURCE)
    lua.execute(CASE)
    print("Core motion: curves, rebind, batch, scroll, stack, swap, combat, idle passed.")
