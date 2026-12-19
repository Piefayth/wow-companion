local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
window.messages, window.chatWell = t, t.scroll
WC.WindowStore.SetBuilt(window)
WC.WindowStore.SetWindowBuilder(function() return window end)
WC.Companion.built = function() return window end
WC.Companion.window = WC.Companion.built
WC.Rename = { CanRename = function() return false end }
WC.Companion.CanRename = function() return false end
WC.Conversations.Label = function() return "Main" end
WC.CombatOff = function(e) return e.noCombat and COMBAT and "Fight" or nil end
WC.FocusArt = { Sync = function() end }
HEARD = true
local function start(id)
    WC.Jobs.Mail({{kind="job",state="running",slot="",job=id,lead=id,attempt=1}})
    return t.live
end
WC.Mouse = function() return true end
local live = start(10)
local line, body, head = live.line, live.body, live.head
local incoming=t.height
assert(t.edit)
stepMotion(.09)
assert(t.height>incoming and t.height<t.edit.goal)
stepMotion(.09)
local x = head.cancel
assert(x.ignored and x.point[1]=="TOPRIGHT" and x.point[2]==head.fs and x.point[4]==head.reserve)
assert(head.reserve >= x:GetWidth() and head.fs.maxLines==1 and not head.fs.wraps)
local height, fixed = t.height, line.fixed
local function balanced()
    local above = line.y - body.bottom
    local last = line.y + fixed
    if live.drawer then
        last = last + above + live.drawer:GetHeight()
    end
    local edge = head.turnTop + head.turn:GetHeight()
    assert(math.abs(above - 10) < 1e-9 and math.abs(edge - last - above) < 1e-9, "uneven activity inset: "..above.." above, "..(edge-last).." below")
end
local function collapsed()
    assert(line.fs.maxLines==1 and line.fs.wraps==false and line.fixed==fixed and fixed>0)
    assert(t.height==height and line.bottom==height and not live.drawer)
    balanced()
end
collapsed()
local n=0
local function activity(steps, event, text, thought, count)
    n=n+1
    local active=0
    for _,s in ipairs(steps) do if s.status==1 then active=active+1 end end
    WC.Jobs.Preview({kind="activity",slot="",lead=10,attempt=1,round=0,revision=n,phase=event==0 and 1 or 2,
        tool=event==0 and 0 or 1,event=event,caption=event==0 and "Thinking" or text,detail=text,
        steps=steps,total=count or #steps,active=active,helpers=0,thought=thought or ""})
    assert(line.fs:GetAlpha()==1 and not t.fades.active[line.fs], "command blink: "..line.fs:GetAlpha())
end
local function step(status,label,secs) return {status=status,tool=1,label=label,secs=secs or 0} end
local a,b,c = step(1,"Reading |T"),step(2,"Searching",2),step(3,"Checking",4)
activity({},0,"")
collapsed()
assert(not live.toggle)
activity({},0,"First","First")
collapsed()
live.toggle:Click("LeftButton")
assert(live.drawer.thought:GetText():find("First") and not live.drawer.track:IsVisible())
assert(live.drawer.clip.clips and live.drawer.thought:IsVisible())
assert(t.height==height)
stepMotion(0.32)
balanced()
local opened=t.height
live.toggle:Click("LeftButton")
stepMotion(0.04)
assert(t.height>height and t.height<opened)
stepMotion(0.28)
activity({a},1,a.label)
collapsed()
local toggle=live.toggle
assert(body.bottom==body.y and line.y-head.bottom>=10 and toggle:GetHeight()>=fixed+8)
assert(toggle.arrow.atlas=="uitools-icon-chevron-right" and toggle.arrow.rotation==0)
assert(toggle.hoverLight:IsShown() and toggle.hoverShade:GetAlpha()>0)
assert(toggle.ignored and toggle.label:GetText()=="Details (1)" and line.fs:GetText():find("|A:common-icon-forwardarrow:12:12|a",1,true))
assert(line.fs:GetWidth()+line.reserve==toggle:GetWidth() and toggle.label:GetWidth()<line.reserve)
activity({a,step(1,"Searching")},1,a.label)
collapsed()
assert(line.fs:GetText():find("(+1)",1,true))
activity({a,b},2,b.label)
collapsed()
assert(line.fs:GetText():find("|A:common-icon-checkmark:12:12|a",1,true))
activity({a,c,b},3,c.label)
collapsed()
assert(line.fs:GetText():find("|A:common-icon-redx:12:12|a",1,true))
n=n+1
WC.Jobs.Preview({kind="activity",slot="",lead=10,attempt=1,round=0,revision=n,phase=3,
    tool=6,event=3,caption="Scout",detail="Review",total=3,active=1,helpers=1,
    steps={{tool=6,helper={id=1,child="Reading |TBookMap.lua"},status=1,label="Scout",secs=7},c,b}})
collapsed()
assert(head.fs:GetText():find("1 helper working") and line.fs:GetText():find("Scout · Reading ||TBookMap.lua",1,true))
assert(line.fs:GetText():find("common-icon-forwardarrow",1,true))
activity({a,c,b},0,"Planning |H","Planning |H")
collapsed()
assert(line.fs:GetText():find("Planning"))
local function draft(text)
    n=n+1
    WC.Jobs.Preview({kind="draft",slot="",lead=10,attempt=1,round=0,revision=n,omitted=false,text=text})
    assert(body.fs:GetText()==text and line.y>body.bottom)
end
draft("draft")
assert(line.y-body.bottom>=10)
balanced()
local y = body.y
COMBAT=true
detailsCombat(true)
assert(not toggle:IsEnabled() and not toggle.hoverLight:IsShown() and toggle:GetAlpha()<1 and line.fs:GetAlpha()==1)
toggle:Click("LeftButton")
assert(not live.drawer)
COMBAT=false
detailsCombat(false)
assert(toggle:IsEnabled() and toggle.hoverLight:IsShown() and toggle:GetAlpha()==1)
WC.Mouse = function() return false end
local function choose(label)
    WC.ConvMenu.More()
    assert(WCConvMenu.list[WCConvMenu.sel][1]==label)
    assert(WC.ConvMenu.CrossDown()=="plain")
end
choose("Show activity details")
local f=live.drawer
assert(body.y==y and f:IsVisible() and toggle.label:GetText()=="Hide (3)")
stepMotion(0.32)
balanced()
assert(f.clip.clips and toggle.arrow.rotation==-math.pi/2)
assert(not f.thought:IsVisible() and line.fs:GetText():find("Planning ||H",1,true))
for i,want in ipairs({"|A:common-icon-forwardarrow:12:12|a","|A:common-icon-redx:12:12|a","|A:common-icon-checkmark:12:12|a"}) do
    assert(f.lines[i].maxLines==1 and f.lines[i]:GetText():find(want,1,true))
end
assert(f.lines[1]:GetText():find("Reading ||T",1,true) and f.times[1]:GetText():find("Live"))
assert(f.times[2]:GetText():find("4s") and f.times[3]:GetText():find("2s"))
WC.Jobs.Preview(nil)
assert(body.fs:GetText()=="draft" and live.drawer==f and not live.view)
assert(f.times[1]:GetText():find("Last seen"))
local saved=WowCompanionAgentDB.jobModel.jobs[10]
assert(not saved.reply and not saved.details)
activity({a,c,b},0,"Planning |H","Planning |H")
assert(f.times[1]:GetText():find("Live"))
draft("draft extended")
choose("Hide activity details")
assert(f:IsVisible() and body.y==y and body.fs:GetText()=="draft extended")
local openHeight,openDrawer=t.height,f:GetHeight()
stepMotion(0.04)
local interrupted=t.height
assert(interrupted<openHeight and f:IsVisible() and f:GetHeight()<openDrawer)
toggle:Click("LeftButton")
assert(t.height==interrupted and live.drawer==f)
stepMotion(0.04)
assert(t.height>interrupted and t.height<openHeight)
local reversing=t.height
toggle:Click("LeftButton")
assert(t.height==reversing)
stepMotion(0.32)
assert(not f:IsVisible() and not live.drawer and not t.paper.clips)
balanced()
toggle:Click("LeftButton")
stepMotion(0.32)
local same=step(2,"Same label")
local initial=f:GetHeight()
draft(("A longer reply. "):rep(18))
stepMotion(0.03)
local at=line.y
activity({a,same,c,b},2,same.label)
assert(line.y==at and f:GetHeight()==initial, "incoming step jumped during text growth")
stepMotion(0.04)
assert(line.y>at and f:GetHeight()>initial and f:GetHeight()<f.full)
local middle=f:GetHeight()
activity({a,same,c,b},0,"Finishing")
assert(f:GetHeight()==middle and live.drawer==f and line.fs:IsVisible())
balanced()
stepMotion(0.28)
assert(body.bottom==body.targetBottom and f:GetHeight()==f.full and not t.edit)
draft("draft extended")
stepMotion(0.2)
activity({step(2,"New"),a,same,c,b},2,"New")
assert(not t.ledger and f.lines[1]:GetAlpha()<1 and f.lines[2]:GetAlpha()==1)
assert(f.times[1].point[1]=="BOTTOMRIGHT" and f.times[1].point[5]<f.times[2].point[5])
stepMotion(0.32)
activity({same,same,same,same,c,b},2,same.label)
assert(not t.ledger)
stepMotion(0.32)
local cap=t.height
balanced()
local place=t.Place
t.Place=function() error("a fixed-size step update moved the transcript") end
activity({same,same,same,same,same,c,b},2,same.label)
local travel=-f.track.point[5]
assert(travel>0 and f.lines[1]:GetAlpha()<1 and f.lines[2]:GetAlpha()==1 and t.height==cap)
stepMotion(0.045)
local halfway=f.track.point[5]
assert(halfway<0 and halfway> -travel and f.lines[1]:GetAlpha()>0.45)
local full={same,same,same,same,same,same,c,b}
activity(full,2,same.label)
assert(f.track.point[5]< -travel, "identical labels must still scroll and carry unfinished travel")
stepMotion(0.2)
assert(f.track.point[5]==0 and not t.ledger and f.lines[1]:GetAlpha()==1)
activity(full,2,same.label)
assert(not t.ledger and f.lines[1]:GetAlpha()==1, "repeat snapshot restarted motion")
for count=9,30 do
    local steps={}
    for i=1,8 do steps[i]=step(2,"Read "..(count+1-i),i) end
    activity(steps,2,steps[1].label,"Checking",count)
    assert(live.drawer==f and body.y==y and body.fs:GetText()=="draft extended")
    assert(#f.lines==8 and f.lines[1]:GetText():find("Read "..count))
    assert(line.fs:GetText():find("+"..(count-6).." earlier",1,true))
    assert(not f.thought:IsVisible() and line.fs:GetText():find("Checking"))
end
assert(t.ledger and -f.track.point[5]<=2*travel, "a burst ran past the two buffered lines")
stepMotion(0.2)
local function helpers(active, first, second)
    n=n+1
    WC.Jobs.Preview({kind="activity",slot="",lead=10,attempt=1,round=0,revision=n,phase=active>0 and 3 or 2,
        tool=6,event=second,caption="Helper",detail="Helper",total=32,
        active=active,helpers=active,thought="",steps={
            {tool=6,helper={id=2,child="Reading Map.lua |T"},status=first,label="Scout |H",secs=7},
            {tool=6,helper={id=1,child=""},status=second,label="Scout",secs=3},same,same,same,same,c,b}})
    assert(t.height==cap and body.y==y and live.drawer==f and line.fixed==fixed)
end
helpers(2,1,1)
assert(not t.ledger, "a pinned helper moved with the history")
assert(head.fs:GetText():find("2 helpers working") and head.fs.maxLines==1 and head.fs.wraps==false)
assert(f.lines[1]:GetText():find("#2  Scout ||H",1,true) and f.lines[1]:GetText():find("Reading Map.lua ||T",1,true))
assert(f.times[1]:GetText():find("7s") and f.times[2]:GetText():find("3s"))
stepMotion(0.2)
local clock=GetTime
GetTime=function() return clock()+4 end
WC.Jobs.PaintPreview("")
assert(f.times[1]:GetText():find("11s") and f.lines[1]:GetAlpha()==1 and not t.ledger)
helpers(1,1,3)
assert(head.fs:GetText():find("1 helper working") and f.lines[2]:GetText():find("common-icon-redx",1,true))
assert(f.lines[1]:GetAlpha()==1 and f.lines[2]:GetAlpha()<1)
WC.Jobs.Preview(nil)
assert(f.times[1]:GetText():find("Last seen") and not head.fs:GetText():find("helper"))
helpers(0,2,3)
assert(not head.fs:GetText():find("helper") and f.lines[1]:GetText():find("common-icon-checkmark",1,true))
assert(f.times[1]:GetText():find("7s") and f.times[2]:GetText():find("3s"))
GetTime=clock
t.Place=place
local function released()
    assert(not t.ledger and f.track.point[5]==0 and not t.fades.active[f.thought])
    assert(not f.thought:IsVisible())
    assert(not toggle:IsVisible() and not x:IsVisible() and not f:IsVisible())
    assert(not toggle.point and not x.point and not f.point and not x.job)
    assert(not toggle.label:IsVisible())
    for _,part in ipairs(f.times) do assert(not part:IsVisible()) end
    for _,part in ipairs(f.lines) do assert(not part:IsVisible()) end
    assert(#t.ink.drawers==1 and #t.ink.toggles==1 and #t.pool.cancel==1)
end
WC.Jobs.Mail({{kind="job",slot="",job=10,state="failed"}})
released()
assert(not WowCompanionAgentDB.jobModel.jobs[10].details)
assert(not t.live and line.fs:GetText():find("failed") and body.released and not body.fs:IsVisible())
t:Clear()
assert(#t.rows==0 and line.released and body.released and head.released)
live=start(11)
WC.Jobs.Preview({kind="activity",slot="",lead=11,attempt=1,round=0,revision=1,phase=1,event=0,
    caption="Thinking",detail="Next",steps={},total=0,active=0,helpers=0,thought="Next"})
assert(live.toggle==toggle and not live.drawer and live.head.cancel==x)
toggle:Click("LeftButton")
assert(live.drawer==f and not f.lines[2]:IsVisible())
WC.Jobs.Preview({kind="draft",slot="",lead=11,attempt=1,round=1,revision=1,omitted=false,text="new"})
assert(live.toggle==toggle and live.drawer==f and f:IsVisible() and live.body.fs:GetText()=="new")
assert(not f.thought:GetText():find("Next"))
WC.Jobs.Preview({kind="activity",slot="",lead=11,attempt=1,round=1,revision=1,phase=1,event=0,
    caption="Thinking",detail="Again",steps={},total=0,active=0,helpers=0,thought="Again"})
assert(live.drawer==f and f.thought:GetText():find("Again"))
WC.Jobs.Mail({{kind="job",slot="",job=11,state="running",lead=11,attempt=2}})
assert(not live.drawer and not live.toggle and live.body.fs:GetText()=="", "A new attempt kept a draft")
t:Clear()
released()
assert(#t.rows==0 and live.head.released and live.line.released and live.body.released)
for _,pool in pairs(t.pool) do
    for _,part in ipairs(pool) do assert(not part:IsVisible()) end
end
