"""Replay actual transcript frames, measuring what moves relative to the viewport."""
from test_transcript_live import window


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
        self:OnScrollRangeChanged(0,now)
    end
end
local function frame(dt)
    if t.content.OnUpdate then t.content:OnUpdate(dt) end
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
local function sweep(expand, dt, changes)
    local from,start=t.height,pos
    local goal=expand and open or base
    local dest=math.max(0,goal-s:GetHeight())
    local line=live.line.y
    t:ToggleDetails(live)
    check("first edge",t.height,from)
    check("first scroll",pos,start)
    local samples,prev,speed={},0,0
    for i=1,math.ceil(.4/dt) do
        frame(dt)
        local p=(t.height-from)/(goal-from)
        local y=line-pos
        local edge=t.height-pos
        local want=start+(dest-start)*p
        assert(p>=prev-1e-9 and p<=1+1e-9,"motion reversed or overshot")
        local nextSpeed=(p-prev)/dt
        -- A rest-to-rest cubic has maximum acceleration 6/duration^2.
        assert(math.abs(nextSpeed-speed)<=dt*6/.32^2+1e-6,"speed discontinuity")
        local u=math.min(1,i*dt/.32)
        check("fold timing",p,u*u*(3-2*u))
        if live.drawer then
            assert(live.drawer.track.point[1]=="BOTTOMLEFT")
            check("ledger edge",live.drawer.depth,t.height-base)
        end
        speed,prev=nextSpeed,p
        samples[i]={p,y,edge,live.drawer and live.drawer:GetHeight() or 0,s:GetHeight()}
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
    assert(not t.motion.resize and not t.motion:Sliding())
    return samples
end
local results={}
for _,room in ipairs({-90,0,60,190}) do
    s:SetHeight(base+room)
    s:SetVerticalScroll(s:GetVerticalScrollRange())
    for _,hz in ipairs({30,60,120,144}) do
        local opened,closed=sweep(true,1/hz),sweep(false,1/hz)
        for i,f in ipairs(opened) do
            check("symmetric easing",f[1],closed[i][1])
            check("symmetric travel",f[2]+closed[i][2],opened[#opened][2]+closed[#closed][2])
        end
        if hz==60 then
            results[#results+1]=opened
            results[#results+1]=closed
        end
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
assert(offset<0)
t:ToggleDetails(live)
frame(.07)
check("opposing roll",live.drawer.track.point[3],offset)
frame(.25)
assert(not t.motion.roll and not live.drawer)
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
        targets[i]=live.body.extent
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
t.jobsGhosts={foot=CreateFrame("Frame")}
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
s:OnSizeChanged()
frame(.2)
check("smaller viewport",pos,s:GetVerticalScrollRange())
-- The ScrollFrame's range is authoritative after layout, even when
-- its extent differs from the predicted child height.
local range=s.GetVerticalScrollRange
function s:GetVerticalScrollRange() return range(self)+13 end
s:SetVerticalScroll(s:GetVerticalScrollRange())
draft(("words "):rep(220))
frame(.2)
check("actual range",pos,s:GetVerticalScrollRange())
-- A delayed range event can land after the animation, without a new
-- message or an OnSizeChanged. No extra input should be necessary.
function s:GetVerticalScrollRange() return range(self)+31 end
s:OnScrollRangeChanged(0,s:GetVerticalScrollRange())
frame(1/60)
check("late range",pos,s:GetVerticalScrollRange())
-- User input ends follow even across a resize and another revision.
s:SetVerticalScroll(pos-48)
local manual=pos
s:OnScrollRangeChanged(0,s:GetVerticalScrollRange())
frame(1/60)
check("manual before late range",pos,manual)
s:SetHeight(s:GetHeight()-18)
s:OnSizeChanged()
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
return results
"""


if __name__ == "__main__":
    window().execute(CASE)
    print("Chat edges and scroll: overflow, exact fit, partial overflow and underfill at 30/60/120/144 Hz passed.")
