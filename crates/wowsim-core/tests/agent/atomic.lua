local window=WC.Companion.window()
local t=window.messages
local offset,visible=0,true
strlenutf8=function(s) return select(2,s:gsub("[^\128-\191]", "")) end
local function frame(dt)
    stepMotion(dt)
end
t.scroll:SetHeight(55)
t.scroll.GetVerticalScrollRange=function(s) return math.max(0,t.content:GetHeight()-s:GetHeight()) end
t.scroll.SetVerticalScroll=function(_,y) offset=y end
t.scroll.GetVerticalScroll=function() return offset end
t.scroll.IsVisible=function() return visible end
watchViewport(t)
local function deliver(e)
    e.kind,e.slot="log",""
    return LOG(e)
end
local function start(id,lead,through)
    WC.Send("JOBS",{{kind="job",state="running",job=id,lead=lead or id,attempt=1,slot="",through=through}})
end
local function draft(id,n,text)
    STREAM({kind="activity",slot="",lead=id,attempt=1,round=0,revision=n,
        phase=4,caption="Writing",detail="",tool=0,event=0,active=2,helpers=1,total=2,
        thought="",steps={{tool=6,helper={id=1,child=""},status=1,secs=0,label="Helper"},{tool=1,status=1,secs=1,label="Reading"}}})
    STREAM({kind="draft",slot="",lead=id,attempt=1,round=0,revision=n,omitted=false,text=text})
end
local function final(id,n,joined)
    local jobs={{kind="job",slot="",job=id,state="answered"}}
    if joined then jobs[2]={kind="job",slot="",job=joined,state="answered"} end
    WC.Send("JOBS",jobs)
    return {kind="line",job=id,who="claude",text="**Final**",n=n}
end
local function queued(id,n,text)
    WC.Send("JOBS",{{kind="job",slot="",job=id,state="queued"}})
    deliver({who="you",text=text,job=id,n=n})
end
queued(10,1,"first")
start(10,nil,1)
local live=t.live
local height = t.height
local refresh,place,markdown=WC.Jobs.Refresh,t.Place,t.Markdown
local function forbidden() error("expensive operation on a delta") end
WC.Jobs.Refresh,t.Place,t.Markdown=forbidden,forbidden,forbidden
visible=false
draft(10,1,"hidden")
assert(not live.body.fs:GetText():find("hidden"))
visible=true
local function onlyLive(self,row,...)
    assert(row==live.line or row==live.body, "history was laid out again")
    return place(self,row,...)
end
WC.Jobs.Refresh,t.Place,t.Markdown=forbidden,onlyLive,forbidden
COMBAT=true
detailsCombat(true)
draft(10,2,"combat")
assert(live.body.fs:GetText()=="combat")
COMBAT=false
detailsCombat(false)
local body="# Heading\n\n- **Bold** and `code` |T\n"..("A longer paragraph here.\n\n"):rep(80)
draft(10,3,body)
STREAM({kind="panel",slot="",job=0,writer=0,rev=1,page=1,body={title="First",to="item:1"}})
assert(t.live==live)
local rendered=live.body.fs:GetText()
for _,word in ipairs({"|cffffd100Heading","•","|cfff4ecdcBold","|cff9ad5ffcode","||T"}) do
    assert(rendered:find(word,1,true),word)
end
local from=offset
assert(height==t.height and t.edit, "jumped to the full height before scrolling")
frame(0.04)
local goal=t.scroll:GetVerticalScrollRange()
assert(height<t.height and from<offset and offset<=goal)
assert(live.body.fs:GetAlpha()<1)
local halfway=offset
frame(0.15)
goal=t.scroll:GetVerticalScrollRange()
assert(goal>halfway and offset==goal)
assert(offset==t.scroll:GetVerticalScrollRange() and live.body.fs:GetAlpha()==1)
assert(not t.motion:IsActive() and not t.content:GetScript("OnUpdate"))
assert(live.head.fs:GetText():find("2 active") and live.head.fs:GetText():find("1 helper"))
assert(live.head.fs:GetText():find("2 steps") and live.line.fs:GetText():find("Writing"))
STREAM({kind="activity",slot="",lead=10,attempt=1,round=0,revision=4,phase=2,
    caption="Reading Stream.lua",detail="Reading Stream.lua |T",tool=1,event=1,active=1,helpers=0,
    total=2,thought="",steps={{tool=1,status=1,secs=2,label="Reading Stream.lua |T"},
        {tool=2,status=2,secs=1,label="Searching"}}})
assert(live.line.fs:GetText():find("Reading Stream.lua ||T",1,true) and live.body.fs:GetText()==rendered)
frame(0.03)
offset=t.rows[1].y+3
local fixed=offset
local fs=live.body.fs
fs.SetAlphaGradient=function(self,edge,width) self.edge=edge; self.width=width end
fs.ClearAlphaGradient=function(self) self.edge=nil end
for i=5,99 do
    local more="é|🚀\n"
    STREAM({kind="draft",slot="",lead=10,attempt=1,round=0,revision=i,omitted=false,text=body..more})
    body=body..more
    local edge=fs.edge
    assert(edge and edge>0, "the already visible prefix must stay bright")
    if i==5 then assert(fs.width==4, "count glyphs, not UTF-8 bytes or doubled pipes") end
    frame(0.01)
    assert(fs.edge>edge)
    assert(offset==fixed and CAPTION=="Reading Stream.lua")
end
assert(live.body.fs:GetText():sub(-9)=="é||🚀\n")
assert(#WowCompanionAgentDB.log==1 and not WowCompanionAgentDB.unread)
WC.Jobs.Refresh,t.Place,t.Markdown=refresh,place,markdown
live.toggle:Click("LeftButton")
local opened=live.drawer
assert(opened and offset==fixed)
frame(0.32)
local priorHeight=t.height
assert(offset==fixed and t.scroller.gap:Settled())
WC.Jobs.Preview(nil)
assert(live.line.fs:GetText():find("working") and live.body.fs:GetText():find("Heading") and not CAPTION)
assert(live.drawer==opened and t.height==priorHeight and offset==fixed)
assert(opened.times[1]:GetText():find("Last seen"))
live.toggle:Click("LeftButton")
draft(10,101,"pending")
assert(not fs.edge and fs:GetAlpha()<1, "replacement inherited the append mask")
live.toggle:Click("LeftButton")
local inset, toggle = live.drawer, live.toggle
assert(inset:IsVisible())
queued(15,2,"picked")
for id=11,14 do queued(id,id-8,"later") end
local stable
for _,row in ipairs(t.rows) do if row.job==11 then stable=row end end
frame(0.2)
offset=t.scroll:GetVerticalScrollRange()
local priorY,priorH=stable.y,t.height
toggle:Click("LeftButton")
assert(t.height==priorH and stable.y==priorY and inset:IsVisible(), "queued turn snapped on close")
frame(0.04)
assert(stable.y<priorY and t.height<priorH and inset:IsVisible())
assert(math.abs((stable.y-priorY)-(t.height-priorH))<0.001)
frame(0.28)
assert(not inset:IsVisible() and offset==t.scroll:GetVerticalScrollRange())
toggle:Click("LeftButton")
frame(0.32)
assert(stable.y==priorY and t.height==priorH and inset:IsVisible())
offset=stable.y+3
draft(10,102,("More text "):rep(200))
assert(offset==stable.y+3)
STREAM({kind="panel",slot="",job=0,writer=0,rev=2,page=2,body={title="Second",to="item:1"}})
assert(t.live==live)
-- Pickup keeps the open drawer and the reader's place during an active edit.
local details=assert(WC.Jobs.Model():Job(10).details)
local queueY, heightAtPickup=stable.y, t.height
start(10,nil,2)
assert(stable.y==queueY and t.height==heightAtPickup, "pickup snapped the active edit")
assert(t.live==live and live.drawer==inset and live.toggle==toggle and inset:IsVisible())
assert(WC.Jobs.Model():Job(10).details==details and live.body.fs==fs and offset==stable.y+3)
-- Joining the run clears only the picked message's queue controls.
local function queueIcons(id)
    local count=0
    for _,b in ipairs(BUTTONS) do
        if b.shown and b~=live.head.cancel and b.job and b.job.id==id then count=count+1 end
    end
    return count
end
local picked
for _,row in ipairs(t.rows) do if row.job==15 then picked=row end end
assert(picked.status:find("queued") and queueIcons(15)==2)
assert(picked.bottom<=live.head.y and live.line.bottom<=stable.y)
start(15,10,2)
assert(not picked.status and picked.fs:GetText()==picked.base and queueIcons(15)==0)
assert(stable.status:find("queued") and queueIcons(11)==2 and t.live==live)
local beforeEnd=stable.y
local answer=final(10,7,15)
assert(stable.y==beforeEnd, "the queue jumped before Mail delivered the final")
answer.through=2
deliver(answer)
assert(not t.live and live.head.released and live.body.released and not t.batching and not CAPTION)
assert(not toggle:IsVisible() and not inset:IsVisible())
assert(WC.Jobs.Model():Ended(10) and WC.Jobs.Model():Ended(15))
assert(not t.batching and not t.live and offset==stable.y+3 and stable.job==11)
assert(not WC.Jobs.Model():Job(10).reply)
assert(#WowCompanionAgentDB.log==7 and WowCompanionAgentDB.log[7].text=="**Final**")
deliver(answer)
assert(#WowCompanionAgentDB.log==7)
start(11)
draft(11,1,"never commit")
STREAM({kind="panel",slot="",job=0,writer=0,rev=3,page=3,body={title="Temporary",to="item:1"}})
local held=t.live
offset=t.scroll:GetVerticalScrollRange()-4
COMBAT=true
detailsCombat(true)
deliver(final(11,8))
assert(#WowCompanionAgentDB.log==8 and t.live==held)
COMBAT=false
detailsCombat(false)
AFTER()
assert(not t.live and held.head.released and #WowCompanionAgentDB.log==8)
assert(t.edit and t.ink.clips and not held.head.cancel)
frame(0.4)
assert(not t.edit and not t.ink.draft:IsShown())
assert(offset==t.scroll:GetVerticalScrollRange())

start(12)
draft(12,1,("Longer reply "):rep(150))
frame(0.03)
offset=offset-20
local manual=offset
frame(0.04)
assert(offset==manual, "draft motion reclaimed a manual scroll")
draft(12,2,"temporary")
assert(offset==manual)
frame(0.03)
assert(offset==manual)
frame(0.2)
local entry=t.live
for id=16,18 do queued(id,id-7,"later") end
frame(.18)
assert(entry.line.y+2<t.scroll:GetVerticalScrollRange(), "reading position must be reachable")
offset=entry.line.y+2
deliver(final(12,12))
local successor
for _,row in ipairs(t.rows) do if row.job==16 then successor=row end end
assert(successor and offset==successor.y+2)
WowCompanion_SetConversation("r1")
WowCompanion_SetConversation("")
local restored
for _,row in ipairs(t.rows) do if row.job==16 then restored=row end end
assert(restored and restored~=successor and offset==restored.y+2)
start(13)
draft(13,1,("long draft "):rep(300))
local old=t.live
frame(0.3)
assert(offset==restored.y+2, "writing interrupted the reader")
offset=t.scroll:GetVerticalScrollRange()
local firstY,tail=old.body.y,offset
t.Place=function(self,row,...)
    assert(row~=old.body, "opening Details laid out the long message again")
    return place(self,row,...)
end
old.toggle:Click("LeftButton")
assert(t.scroll:GetVerticalScrollRange()==tail and offset==tail and old.body.y==firstY)
frame(0.04)
local middle=offset
assert(middle>tail and middle==t.scroll:GetVerticalScrollRange())
frame(0.3)
assert(offset>middle and offset==t.scroll:GetVerticalScrollRange())
t.Place=place
local reading = old.body.y+31
assert(reading<t.scroll:GetVerticalScrollRange()-4)
offset=reading
WowCompanion_SetConversation("r1")
assert(not old.drawer and not old.toggle and old.line.released)
WowCompanion_SetConversation("")
assert(offset==reading, "returning to a live reply lost the reading position")
assert(t.live and t.live.toggle and t.live.drawer and t.live.body.fs:GetAlpha()==1)
frame(0.3)
assert(offset==reading and t.scroller.gap:Settled(), "return started an unwanted scroll")
draft(13,2,("long draft "):rep(350))
frame(0.3)
assert(offset==reading)
offset=t.scroll:GetVerticalScrollRange()
WowCompanion_SetConversation("r1")
WowCompanion_SetConversation("")
assert(offset==t.scroll:GetVerticalScrollRange() and t.live.drawer)
local commands={}
WC.Strip.Post=function(s) commands[#commands+1]=s end
local function click(atlas, id)
    for _,b in ipairs(BUTTONS) do
        if b.shown and b.icon==atlas and b.job.id==id then
            assert(b:IsEnabled())
            return b:Click()
        end
    end
    error("missing button for job "..id)
end
assert(WC.Jobs.Sendable() and WC.Jobs.CancelPrompt()[3])
if MOUSE then
    click("common-icon-forwardarrow",18)
    click("common-icon-redx",18)
else
    WC.Jobs.SendNow()
    local clock=GetTime
    WC.Jobs.CancelPress(true)
    assert(#commands==1)
    GetTime=function() return clock()+WC.HOLD+.01 end
    WC.Jobs.CancelPress(false)
    GetTime=clock
end
assert(not WC.Jobs.Sendable())
click("common-icon-redx",13)
assert(not t.live.drawer and not t.live.toggle and not t.live.head.cancel)
assert(#commands==3)
for i,msg in ipairs(commands) do
    assert(msg.slot=="" and msg.kind==(i==1 and "now" or "cancel") and msg.job==(i==3 and 13 or 18))
end
deliver(final(13,13))
start(19)
draft(19,1,"Short")
t.live.toggle:Click("LeftButton")
frame(0.32)
offset=t.scroll:GetVerticalScrollRange()
draft(19,2,("Wrapping reply "):rep(100))
frame(0.04)
local running=t.live
STREAM({kind="activity",slot="",lead=19,attempt=1,round=0,revision=3,
    phase=7,caption="Finishing",detail="",tool=0,event=0,active=0,helpers=0,total=2,
    thought="",steps={{tool=6,helper={id=1,child=""},status=2,secs=2,label="Helper"},{tool=1,status=2,secs=1,label="Reading"}}})
assert(running.line.fs:GetText():find("Finishing") and running.drawer:IsVisible())
local prev,before,drawer,toggle=offset,t.height,running.drawer,running.toggle
assert(t.edit)
deliver(final(19,14))
local last=t.rows[#t.rows]
assert(not t.live and last.fs:GetText():find("Final") and not toggle:IsEnabled())
assert(t.height==before and offset==prev, "commit snapped instead of inheriting the displayed height")
assert(drawer:IsVisible() and t.edit and before>last.bottom)
assert(toggle:IsVisible() and t.ink:GetAlpha()==1, "Hide vanished before its drawer")
frame(0.04)
assert(t.ink:GetAlpha()>0.9 and t.ink:GetAlpha()<1, "Details jumped on its first frames")
assert(last.bottom<t.height and t.height<before and offset<prev)
assert(t.content:GetHeight()==t.scroller:VisualHeight() and t.content:GetHeight()==t.height+7 and offset==t.scroll:GetVerticalScrollRange())
assert(t.turnBand:GetHeight()+t.turnTop==t.height+7)
frame(0.15)
assert(drawer:IsVisible() and t.ink:GetAlpha()<0.5 and t.ink:GetAlpha()>0)
frame(0.2)
assert(not toggle:IsVisible() and not drawer:IsVisible() and not t.edit and not t.ink.draft:IsShown())
assert(t.content:GetHeight()==last.bottom+7 and offset==t.scroll:GetVerticalScrollRange())

start(20)
draft(20,1,"Short")
frame(0.2)
local initial=t.height
local longer=final(20,15)
longer.text=("The final reply is longer. "):rep(100)
deliver(longer)
local finish=t.rows[#t.rows].bottom
assert(t.height==initial and finish>initial and not t.ink.draft:IsShown())
frame(0.04)
assert(initial<t.height and t.height<finish and t.paper.clips)
frame(0.4)
assert(t.height==finish and not t.paper.clips and not t.edit)

-- The answer may fill or exceed all of the drawer's space, including
-- when committing the panel changes the room available for Chat.
start(21)
draft(21,1,"Short")
local live=t.live
live.toggle:Click("LeftButton")
frame(0.32)
local drawer,button=live.drawer,live.toggle
local before,edge=t.height,live.body.bottom
local bigger=final(21,16)
bigger.text=("The final reply is longer. "):rep(100)
deliver(bigger)
assert(t.height==before and drawer:IsVisible() and not button:IsEnabled())
assert(t.paper:GetHeight()==edge and t.ink:GetAlpha()==1, "new text covered the drawer on commit")
frame(0.08)
local alpha=t.ink:GetAlpha()
assert(alpha>0 and alpha<1 and t.paper:GetHeight()>edge and t.paper:GetHeight()<t.height)
t:Layout()
assert(t.ink:GetAlpha()==alpha and drawer:IsVisible(), "panel layout cut the fade short")
t.scroll:SetWidth(t.scroll:GetWidth()-80)
TRIGGER(t.scroll,"OnSizeChanged")
assert(t.ink:GetAlpha()==alpha and drawer:IsVisible() and t.edit)
local shown,scroll,reveal=t.height,offset,t.paper:GetHeight()
t:Add({who="game",text="Step completed"})
assert(t.height==shown and offset==scroll and t.paper:GetHeight()==reveal, "note jumped during handoff")
t:SetPending(36)
assert(t.height==shown and offset==scroll and t.paper:GetHeight()==reveal, "speech jumped during handoff")
assert(t.ink:GetAlpha()==alpha and drawer:IsVisible(), "a step note cut the fade short")
frame(0.08)
assert(t.extra>0 and t.extra<36)
assert(t.ink:GetAlpha()<alpha and t.ink:GetAlpha()>0 and t.paper:GetHeight()<t.height)
frame(0.3)
assert(t.extra==36)
t:SetPending(0)
frame(0.2)
assert(not drawer:IsVisible() and not button:IsVisible() and t.ink:GetAlpha()==1)
assert(not t.edit and t.height==t.rows[#t.rows].bottom and offset==t.scroll:GetVerticalScrollRange())

-- Mail splits Markdown into lines, but the stream supplies the whole draft.
start(22)
local same="First paragraph.\n\nSecond paragraph."
draft(22,1,same)
assert(t.live.toggle:IsEnabled())
t.live.toggle:Click("LeftButton")
frame(0.3)
local done=final(22,17)
done.text=same
deliver(done)
assert(t.rows[#t.rows].fs:GetAlpha()==1 and not t.fades.active[t.rows[#t.rows].fs], "the same reply blinked")
frame(0.4)
assert(not t.edit and not t.paper.clips and not t.ink.clips)

-- A spoken follow-up replaces a one-line placeholder while a previous
-- question is still running. Its wrapped text must reach the actual end.
start(23)
draft(23,1,"Working")
frame(.4)
for i,delay in ipairs({.3,.04,0}) do
    local job=23+i
    WC.Send("JOBS",{{kind="job",slot="",job=job,state="hearing"}})
    frame(delay)
    if i==3 then offset=t.scroll:GetVerticalScrollRange()-18 end
    queued(job,17+i,("A follow-up "):rep(16))
    for _ = 1, 60 do
        frame(1/60)
        if not t.edit then break end
    end
    assert(not t.edit, "follow-up did not finish scrolling")
    assert(offset==t.scroll:GetVerticalScrollRange(),
        ("follow-up %d left %.2f clipped"):format(i,t.scroll:GetVerticalScrollRange()-offset))
    start(job,23)
    frame(.3)
    assert(offset==t.scroll:GetVerticalScrollRange(),"pickup lost the last line")
end

-- No partial layout on the first visible frame after hidden streaming.
local h=t.height
visible=false
local hidden=("A longer answer "):rep(180)
draft(23,2,hidden)
assert(t.height==h and t.live.text~=hidden)
visible=true
TRIGGER(t.scroll,"OnShow")
assert(t.live.text==hidden and t.height>h and not t.edit)
local shown=t.height
for i=1,24 do
    frame(1/60)
    assert(t.height==shown and offset==t.scroll:GetVerticalScrollRange())
end
