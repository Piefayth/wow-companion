"""Replay actual transcript frames, measuring what moves relative to the viewport."""
from harness_window import window


CASE = r"""
InCombatLockdown=function() return false end
WC.Mouse=function() return false end
local t = WC.Transcript.newTranscript(CreateFrame("Frame"))
local s, pos = t.scroll, 0
s:SetSize(530, 280)
function s:GetVerticalScroll() return pos end
function s:GetVerticalScrollRange() return math.max(0,t.content:GetHeight()-self:GetHeight()) end
function s:SetVerticalScroll(y) pos=math.max(0,math.min(y,self:GetVerticalScrollRange())) end
local rangeBefore=0
function s:UpdateScrollChildRect()
    self:SetVerticalScroll(pos)
    local now=self:GetVerticalScrollRange()
    if now~=rangeBefore then
        rangeBefore=now
        TRIGGER(self,"OnScrollRangeChanged",0,now)
    end
end
local coverage=watchViewport(t)
local function frame(dt)
    stepMotion(dt)
end
local info={steps={}, round=1, total_steps=6, active_helpers=0, active_tools=0, phase=2, tool_event=2}
for n=1,6 do info.steps[n]={label="Step "..n, status=2, secs=n} end
local live=t:AddLive("Agent","Working")
local function draft(text) t:SetLive(live,"Working","Agent",text,false,info,info) end
draft(("words "):rep(180))
frame(1)
local base=t.height
local open=base+10+20+6*(live.line.fixed+7)-7
local function check(where, actual, expected)
    assert(math.abs(actual-expected)<0.00001,("%s: %.3f, expected %.3f"):format(where,actual,expected))
end
-- Resolve the actual vertical anchors in the draw tree. The frame stand-ins'
-- GetTop() is constant; model edges alone cannot tell us where the ink went.
local function top(f)
    if f==t.content then return -pos end
    local a=assert(f.point,"unpositioned region")
    local relative,point,dy=a[2],a[3],a[5]
    if type(relative)~="table" then relative,point,dy=f:GetParent(),a[1],a[3] end
    local function edge(obj,key)
        if key:find("TOP") then return 0 end
        local h=(obj.kind=="FontString" and obj.text and obj.text~="") and obj:GetStringHeight() or obj:GetHeight()
        return key:find("BOTTOM") and h or h/2
    end
    return top(relative)+edge(relative,point or a[1])-edge(f,a[1])-(dy or 0)
end
local frames,folds,worst=0,0,0
local function sweep(expand, dt, changes)
    folds=folds+1
    local pad=WC.Transcript.HALF_GAP
    local from,start=t.height,math.max(0,t.height+pad-s:GetHeight())
    local goal=expand and open or base
    local dest=math.max(0,goal+pad-s:GetHeight())
    local line=live.line.y
    t:ToggleDetails(live)
    check("first edge",t.height,from)
    check("first scroll",pos,start)
    local samples,prev,speed,elapsed,prevDt={},0,0,0,0
    local i=0
    local lastY,lastGoal=line-start,line-start
    while elapsed<.4 do
        i=i+1
        local delta=type(dt)=="table" and dt[1+(i-1)%#dt] or dt
        frame(delta)
        elapsed=elapsed+delta
        local p=(t.height-from)/(goal-from)
        local y=line-pos
        local edge=t.height-pos
        local u=math.min(1,elapsed/.32)
        local expected=u*u*(3-2*u)
        local want=math.max(0,from+(goal-from)*expected+pad-s:GetHeight())
        local actual,planned=top(live.line.fs),line-want
        check("native measured end",pos,s:GetVerticalScrollRange())
        check("content covers turn backing",t.content:GetHeight(),t.height+pad)
        assert(t.seam.parent==s,"seam must not overhang scroll child")
        local error=math.abs((actual-lastY)-(planned-lastGoal))
        frames,worst=frames+1,math.max(worst,error)
        check("distance per frame",actual-lastY,planned-lastGoal)
        lastY,lastGoal=actual,planned
        assert(p>=prev-1e-9 and p<=1+1e-9,"motion reversed or overshot")
        local nextSpeed=(p-prev)/delta
        -- A rest-to-rest cubic has maximum acceleration 6/duration^2.
        assert(math.abs(nextSpeed-speed)<=(delta+prevDt)*3/.32^2+1e-6,"speed discontinuity")
        prevDt=delta
        check("fold timing",p,expected)
        if live.drawer then
            local f=live.drawer
            assert(t.scroller.gap:Settled(),"second scroll during fold")
            check("ledger edge",f.depth,t.height-base)
            check("headline anchor",actual,planned)
            if f:GetAlpha()>0 then
                check("bottom rule",top(f)+f:GetHeight(),line-pos+live.line.fixed+t.height-base)
            end
            local first=line-pos+live.line.fixed+20
            for n=1,f.shown do
                local expect=first+(f.shown-n)*(live.line.fixed+7)
                check("step "..n,top(f.lines[n]),expect)
                check("stamp "..n,top(f.times[n]),expect)
            end
            if f.shown==0 then check("single thought",top(f.thought),first) end
        end
        speed,prev=nextSpeed,p
        samples[i]={p,t.height}
        check("headline",live.line.y,line)
        check("backing",live.head.turnTop+live.head.turn:GetHeight(),t.height+7)
        check("headline on screen",y,line-want)
        check("bottom on screen",edge,t.height-want)
        if changes and i<12 then changes(i) end
        check("paint after refresh",line-pos,y)
        check("edge after refresh",t.height-pos,edge)
    end
    check("settled height",t.height,goal)
    check("settled scroll",pos,dest)
    assert(not t.edit and t.scroller.gap:Settled())
    return samples
end
for _,room in ipairs({-90,0,60,190}) do
    s:SetHeight(base+room)
    s:SetVerticalScroll(s:GetVerticalScrollRange())
    for _,hz in ipairs({30,60,120,144}) do
        local opened,closed=sweep(true,1/hz),sweep(false,1/hz)
        for i,f in ipairs(opened) do
            check("symmetric easing",f[1],closed[i][1])
            check("complementary extents",f[2]+closed[i][2],base+open)
        end
    end
end
for _,n in ipairs({0,1,3,6}) do
    local steps={}
    for j=1,n do steps[j]=info.steps[j] end
    local v={steps=steps,round=1,total_steps=n,active_helpers=0,active_tools=0,phase=2,tool_event=2}
    t:SetLive(live,"Working","Agent",live.text,false,v,v)
    open=base+30+math.max(1,n)*(live.line.fixed+7)-7
    for _,room in ipairs({-90,35,200}) do
        s:SetHeight(base+room)
        s:SetVerticalScroll(s:GetVerticalScrollRange())
        local cadence={.006,.017,.011,.023,.009,.008}
        sweep(true,cadence)
        sweep(false,cadence)
    end
end
-- A new stream revision every frame, including a full layout refresh,
-- must not slow down or finish an unchanged trajectory.
s:SetHeight(base-80)
s:SetVerticalScroll(s:GetVerticalScrollRange())
local function revise(i)
    draft(("words "):rep(179)..(i%2==0 and "hello " or "world "))
    if i==3 then t:Layout() end
end
sweep(true,1/60,revise)
sweep(false,1/60,revise)
-- A tool completing while the ledger is full rolls the history up.
-- Folding must carry those lines down with the headline instead.
t:ToggleDetails(live)
frame(.32)
local update={steps=info.steps,round=1,total_steps=7,active_helpers=0,active_tools=0,phase=2,tool_event=2}
t:SetLive(live,"Working","Agent",live.text,false,update,update)
frame(.02)
local offset=live.drawer.track.point[3]
local u=.02/.18
check("full ledger roll",offset,-(live.line.fixed+7)*(1-u*u*(3-2*u)))
t:ToggleDetails(live)
frame(.07)
check("opposing roll",live.drawer.track.point[3],offset)
frame(.25)
assert(not t.ledger and not live.drawer)
draft(("words "):rep(180))
frame(.2)
-- Repeated new lines must keep moving at high refresh rates, not
-- restart at rest for every new measurement.
for _,hz in ipairs({30,60,120,144}) do
    local targets={}
    for i=1,hz do
        local before=t.height
        draft(("words "):rep(180+10*i))
        check("retarget",t.height,before)
        targets[i]=live.body.targetBottom
        frame(1/hz)
        assert(t.height >= before)
        local due=targets[i-math.ceil(.18*hz)]
        assert(not due or live.body.bottom>=due,
            ("stream fell behind a full resize: %d Hz frame %d at %.2f, due %.2f"):format(hz,i,live.body.bottom,due or 0))
    end
    frame(.2)
    draft(("words "):rep(180))
    frame(.2)
end
-- Interrupted folds and pending speech inherit the actual displayed
-- frame, including the space between a short message and the viewport.
local foot=CreateFrame("Frame",nil,t.content)
local band=foot:CreateTexture()
band:SetAllPoints(foot)
t.jobsGhosts={foot=foot,band=band}
for _,room in ipairs({-120,60}) do
    s:SetHeight(base+room)
    s:SetVerticalScroll(s:GetVerticalScrollRange())
    t:ToggleDetails(live)
    frame(.32)
    t:ToggleDetails(live)
    frame(.06)
    for _,pending in ipairs({42,0}) do
        local h,y,d=t.height,pos,live.drawer:GetHeight()
        t:SetPending(pending)
        check("speech height",t.height,h)
        check("speech scroll",pos,y)
        check("speech drawer",live.drawer:GetHeight(),d)
        frame(.03)
    end
    local h,y=t.height,pos
    t:ToggleDetails(live)
    check("reversal",t.height,h)
    check("reversal scroll",pos,y)
    frame(.32)
    sweep(false,1/60)
end
-- A queued message must not get laid over the closing drawer.
s:SetHeight(base-60)
s:SetVerticalScroll(s:GetVerticalScrollRange())
t:ToggleDetails(live)
frame(.32)
t:ToggleDetails(live)
frame(.05)
local h,y,d=t.height,pos,live.drawer:GetHeight()
t:Batch(true)
t:Add({who="you",text="Next question"})
t:Batch(false)
check("queued height",t.height,h)
check("queued scroll",pos,y)
check("queued drawer",live.drawer:GetHeight(),d)
for i=1,40 do
    frame(1/120)
    check("queued join",live.head.turnTop+live.head.turn:GetHeight(),t.rows[#t.rows-1].turnTop)
end
check("queue settled",t.height,t.rows[#t.rows].bottom)
-- Opening the side panel rewraps history and the current answer. It
-- must not kick the visible turn down by the growth of earlier turns.
t:Clear()
t:Add({who="you",text=("Previous message "):rep(170)})
live=t:AddLive("Agent","Working")
draft(("words "):rep(180))
frame(1)
t:ToggleDetails(live)
frame(.32)
t:ToggleDetails(live)
frame(.06)
local title,bottom=live.line.y-pos,t.height-pos
s:SetWidth(340)
t:Layout()
check("rewrap headline",live.line.y-pos,title)
check("rewrap bottom",t.height-pos,bottom)
frame(.32)
check("rewrap settled",pos,s:GetVerticalScrollRange())
assert(not live.drawer)
-- WoW reports the new viewport before OnSizeChanged. An unchanged
-- scroll position still belongs to the previous bottom.
s:SetHeight(s:GetHeight()-32)
TRIGGER(s,"OnSizeChanged")
frame(.2)
check("smaller viewport",pos,s:GetVerticalScrollRange())
-- A stale native range must never pull the last backing above the viewport.
local range=s.GetVerticalScrollRange
function s:GetVerticalScrollRange() return range(self)+13 end
s:SetVerticalScroll(s:GetVerticalScrollRange())
local start=t.height+WC.Transcript.HALF_GAP-s:GetHeight()
draft(("words "):rep(220))
local travel=t.edit.goal-t.height
for i=1,20 do
    frame(.01)
    local u=math.min(1,i/18)
    check("measured end throughout resize",pos,start+travel*u*u*(3-2*u))
end
check("bounded range",pos,t.height+WC.Transcript.HALF_GAP-s:GetHeight())
-- A delayed range event can land after the animation, without a new
-- message or an OnSizeChanged. No extra input should be necessary.
function s:GetVerticalScrollRange() return range(self)+31 end
TRIGGER(s,"OnScrollRangeChanged",0,s:GetVerticalScrollRange())
frame(1/60)
check("late range",pos,t.height+WC.Transcript.HALF_GAP-s:GetHeight())
-- User input ends follow even across a resize and another revision.
s:SetVerticalScroll(pos-48)
local manual=pos
TRIGGER(s,"OnScrollRangeChanged",0,s:GetVerticalScrollRange())
frame(1/60)
check("manual before late range",pos,manual)
s:SetHeight(s:GetHeight()-18)
TRIGGER(s,"OnSizeChanged")
draft(("words "):rep(250))
frame(.3)
check("manual scroll",pos,manual)
-- A smaller range can be applied between ticks. A clamp to that end
-- isn't reader input: the next frame must still move toward the top.
s.GetVerticalScrollRange=range
s:SetVerticalScroll(s:GetVerticalScrollRange())
t:ToggleDetails(live)
frame(.4)
t:ToggleDetails(live)
frame(.04)
local prior=pos
local delayed=s.UpdateScrollChildRect
function s:UpdateScrollChildRect() end
function s:GetVerticalScrollRange() return math.max(0,range(self)-1) end
s:SetVerticalScroll(s:GetVerticalScrollRange())
frame(.04)
assert(pos<prior-1,"a range clamp stopped Chat while the drawer continued")
s.UpdateScrollChildRect=delayed
s.GetVerticalScrollRange=range
frame(.4)
check("clamped fold",pos,s:GetVerticalScrollRange())
-- Check every sample of new messages, not only settled endpoints.
for _,height in ipairs({55,180,600}) do
    t:Clear()
    s:SetHeight(height)
    TRIGGER(s,"OnSizeChanged")
    for _,who in ipairs({"error","you","error","game","claude","you"}) do
        local h=t.height
        t:Add({who=who,text=("wrap "):rep(30)})
        assert(t.edit and t.scroller.gap:Settled(),who.." bypassed layout")
        local finish=t.rows[#t.rows].bottom
        for i=0,30 do
            if i>0 then frame(.01) end
            local u=math.min(1,i/18)
            local p=u*u*(3-2*u)
            check(who.." height",t.height,h+(finish-h)*p)
            check(who.." scroll",pos,math.max(0,t.height+WC.Transcript.HALF_GAP-height))
            if i>=18 then assert(not t.edit and t.scroller.gap:Settled(),who.." settled twice") end
        end
    end
end
-- Exercise real reply batches from a full page in both directions.
-- A later turn inherits the displayed frame, including a partial reveal.
s:SetSize(476,180)
local transitions=0
local function pinnedFrame(dt)
    frame(dt)
    assert(t.height>=s:GetHeight() and t.scroller:Mode()=="bottom" and t.scroller.gap:Settled())
    check("pinned conversation",pos,t.height+WC.Transcript.HALF_GAP-s:GetHeight())
    transitions=transitions+1
end
local function finish(dt)
    local start,goal=t.height,t.edit.goal
    local previous=start
    for i=1,math.ceil(.36/dt) do
        pinnedFrame(dt)
        assert((goal-start)*(t.height-previous)>=-1e-6,"page reversed")
        assert((goal-start)*(goal-t.height)>=-1e-6,"page overshot")
        previous=t.height
    end
    check("one settle",t.height,goal)
    assert(not t.edit and not t.outgoing and not t.paper.clips and not t.ink.clips)
end
for _,hz in ipairs({30,60,120,144}) do
    local dt=1/hz
    for _,grow in ipairs({true,false}) do
        for _,insert in ipairs({"none","queued","live"}) do
            t:Hold(true)
            t:Clear()
            t:Add({who="you",text=("Earlier question "):rep(120)})
            live=t:AddLive("Agent","Working")
            draft(("text "):rep(grow and 20 or 420))
            t:Hold(false)
            coverage()
            assert(not t.edit and t.height>s:GetHeight())
            t:ToggleDetails(live)
            pinnedFrame(dt)
            draft(("words "):rep(grow and 40 or 380))
            for i=1,math.ceil(.09/dt) do pinnedFrame(dt) end
            local before,scroll=t.height,pos
            local text=grow and ("Final answer "):rep(320) or "Done"
            t:Batch(true)
            t:EndLive(live,text,true)
            t:Add({who="claude",text=text})
            t:Batch(false)
            assert(t.outgoing==live and (t.edit.goal>before)==grow)
            check("handoff height",t.height,before)
            check("handoff scroll",pos,scroll)
            local reveal=t.paper:GetHeight()
            for i=1,math.ceil(.07/dt) do
                pinnedFrame(dt)
                local p=(t.height-before)/(t.edit.goal-before)
                check("handoff ink",t.ink:GetAlpha(),1-p)
                check("handoff reveal",t.paper:GetHeight(),reveal+(t.edit.goal-reveal)*p)
            end
            if insert~="none" then
                local h,y,alpha,paper=t.height,pos,t.ink:GetAlpha(),t.paper:GetHeight()
                if insert=="queued" then
                    t:Add({who="you",text="A queued request"})
                    assert(t.outgoing==live)
                    check("queued alpha",t.ink:GetAlpha(),alpha)
                    check("queued reveal",t.paper:GetHeight(),paper)
                else
                    local old=live
                    live=t:AddLive("Agent","Writing")
                    draft(("Follow-up "):rep(28))
                    assert(t.outgoing==old and old.line.ink~=live.line.ink)
                    check("live alpha",old.line.ink:GetAlpha(),alpha)
                    check("live reveal",t.paper:GetHeight(),paper)
                end
                check("arrival height",t.height,h)
                check("arrival scroll",pos,y)
            end
            finish(dt)
        end
    end
end
-- The inlay may enter only after the last backing clears the bottom.
t:Clear()
live=t:AddLive("Agent","Working")
draft("Short")
frame(.2)
for _,count in ipairs({300,1}) do
    local wasFull=t.height>=s:GetHeight()
    draft(("word "):rep(count))
    local crossings=0
    for i=1,36 do
        frame(1/144)
        local full=t.height>=s:GetHeight()
        if full~=wasFull then crossings=crossings+1 end
        wasFull=full
        assert(t.inlay:IsShown()==(t.height+WC.Transcript.HALF_GAP<s:GetHeight()))
        check("crossing",pos,math.max(0,t.height+WC.Transcript.HALF_GAP-s:GetHeight()))
    end
    assert(crossings==1 and not t.edit)
end
t:Clear()
live=t:AddLive("Agent","Working")
draft(("word "):rep(300))
frame(.2)
assert(t.height>s:GetHeight())
t:EndLive(live,nil,true)
coverage()
assert(#t.rows==0 and t.empty:IsShown() and not t.edit and pos==0)
-- WoW's UpdateScrollChildRect measures content UNION every child frame
-- (including hidden frames with stale anchors/heights). Verify zero overhang
-- across tall-draft -> short-reply (outgoing & non-outgoing), widen rewrap,
-- Details collapse, and conversation switch.
local function frameBottom(f)
    if not f then return 0 end
    local y = 0
    if f.point then
        local dy = type(f.point[2]) == "table" and f.point[5] or f.point[3]
        y = -(dy or 0)
    end
    return y + (f:GetHeight() or 0)
end
local function assertNoChildOverhang(tag)
    local ch = t.content:GetHeight()
    local checks = {
        paper = frameBottom(t.paper),
        ink = frameBottom(t.ink),
        draft = frameBottom(t.ink and t.ink.draft),
        spareInk = frameBottom(t.spareInk),
        spareDraft = frameBottom(t.spareInk and t.spareInk.draft),
        foot = frameBottom(t.jobsGhosts and t.jobsGhosts.foot),
    }
    for name, bot in pairs(checks) do
        assert(bot <= ch + 1e-5,
            ("%s: %s overhangs content (%.1f > %.1f)"):format(tag, name, bot, ch))
    end
end
-- 1. Tall draft + expanded Details -> short final answer (outgoing handoff)
t:Clear()
s:SetSize(340, 220)
t:Add({who="you", text=("Question "):rep(60)})
live = t:AddLive("Agent", "Working")
draft(("Long streaming draft paragraph "):rep(180))
frame(.2)
t:ToggleDetails(live)
frame(.4)
t:Batch(true)
t:EndLive(live, "Short final answer.", true)
t:Add({who="claude", text="Short final answer."})
t:Batch(false)
frame(.4)
assertNoChildOverhang("outgoing shrink")
assert(t.ink:GetHeight() == 1 and t.ink.draft:GetHeight() == 1 and not t.ink.draft:IsShown(),
    "idle ink and draft must park at 1px after outgoing retire")
-- 2. Side panel closes (viewport widens 340 -> 640, text unwraps to half height)
s:SetWidth(640)
t:Layout()
frame(.4)
assertNoChildOverhang("panel close widen")
-- 3. Non-outgoing EndLive (e.g. finished while hidden / queued row below)
live = t:AddLive("Agent", "Working")
draft(("Tall hidden draft "):rep(200))
frame(.2)
t:EndLive(live, "Tiny", true)
t:Add({who="claude", text="Tiny"})
frame(.4)
assertNoChildOverhang("non-outgoing EndLive")
-- 4. Conversation switch to a short conversation
t:Clear()
t:Add({who="you", text="Hi"})
frame(.4)
assertNoChildOverhang("switch to short")
return folds,frames,worst,transitions
"""


if __name__ == "__main__":
    folds, frames, worst, transitions = window().execute(CASE)
    print(f"Chat: {folds} folds, {frames} frames at 30/60/120/144 Hz and variable cadence; "
          f"{transitions} reply frames, max headline displacement error {worst:.3g} UI units.")
