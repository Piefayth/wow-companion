"""Run Agent's real log and job handlers on the window frame stand-ins.

Check growing drafts, scroll anchors, mouse and controller job
targets, heartbeat loss and the final handoff with later messages and combat.
Run with python -I tools/guard.py tools/test_transcript_live.py (needs lupa).
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
from test_window_frames import AGENT, CORE, GAME, ROOT  # noqa: E402

LINK = os.path.join(ROOT, "addon", "WowCompanion_Link")

WRAPPING = GAME.replace(
    "GetStringHeight = function() return 12 end,",
    "GetStringHeight = function(s)\n"
    "\t\tif s.wraps == false or not (s.w and s.w > 0) then return 12 end\n"
    "\t\treturn 12 * math.max(1, math.ceil(#tostring(s.text or '') * 6 / s.w))\n"
    "\tend,\n"
    "\tSetWordWrap = function(s, on) s.wraps = on end,\n"
    "\tSetMaxLines = function(s, n) s.maxLines = n end,\n"
    "\tGetUnboundedStringWidth = function(s) return #s.text * 6 end,").replace(
    "IsVisible = function() return true end, IsShown = function() return true end,",
    """Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
    SetShown = function(s, value) s.shown = value end,
    IsShown = function(s) return s.shown ~= false end,
    IsVisible = function(s) return s:IsShown() and (not s.parent or s.parent:IsVisible()) end,
    ClearAllPoints = function(s) s.point = nil end,
    SetAllPoints = function(s, f) s.fill = f end,
    SetRotation = function(s, a) s.rotation = a end,
    SetAtlas = function(s, a) s.atlas = a end,
    SetClipsChildren = function(s, on) s.clips = on end,
    CreateTexture = function(s)
        local tex = region(s)
        s.textures = s.textures or {}
        table.insert(s.textures, tex)
        return tex
    end,""").replace(
    "CreateTexture = function(s) return region(s) end,", "").replace(
    "IsEnabled = function() return true end,",
    "IsEnabled = function(s) return s.enabled ~= false end,\n"
    "\tSetEnabled = function(s, on) s.enabled = on and true or false end,")

VIEWPORT = r"""
-- Read widget anchors after each synchronous publication and each driver tick.
-- The stand-ins store the last SetPoint, including the divider's RIGHT anchor.
function watchViewport(t)
    local s, sc = t.scroll, t.scroller
    local function near(a,b,what)
        assert(math.abs(a-b)<1e-6, ("%s: %.8f vs %.8f"):format(what,a,b))
    end
    local function check()
        local y,view=s:GetVerticalScroll(),s:GetHeight()
        local h=t.height+(t.extra or 0)
        local occupied=#t.rows>0 or (t.extra or 0)>0 or (t.pending or 0)>0
        local doc=occupied and h+WC.Transcript.HALF_GAP or h
        near(t.content:GetHeight(),doc,"scroll child")
        assert(sc:Slack()==0)
        assert(t.seam.parent==s,"seam must not overhang scroll child")
        local gap=view-(occupied and doc or 0)
        assert(t.inlay:IsShown()==(gap>0),"inlay beyond free space")
        assert(t.seam:IsShown()==(occupied and gap>=t.seam:GetHeight()/2))
        assert(t.shade:IsShown()==t.seam:IsShown())
        if doc>=view then
            assert(not t.inlay:IsShown() and not t.seam:IsShown() and not t.shade:IsShown())
        end
        local bottom=math.max(0,doc-view)
        if sc:Mode()=="bottom" and sc.gap:Settled() then
            near(y,math.min(bottom,s:GetVerticalScrollRange()),"bottom pin")
        end
        assert(y<=bottom+1e-6,"scroll below document")
        local edge=-y
        for _,row in ipairs(t.rows) do
            local band=row.turn
            if band then
                local a=band.point
                assert(a[2]==t.content and a[3]:find("TOP"))
                local top=-y-a[5]
                if band:IsShown() then
                    near(top,edge,"turn join")
                    local rule=row.divider
                    assert(rule:IsShown()==(top> -y))
                    if rule:IsShown() then
                        assert(rule.point[2]==band and rule.point[3]:find("TOP"))
                        near(top-rule.point[5],edge,"divider")
                    end
                    edge=top+band:GetHeight()
                else
                    assert(top>=t.height+WC.Transcript.HALF_GAP-y and not row.divider:IsShown())
                end
            end
        end
        if (t.extra or 0)>0 then
            local ghosts=t.jobsGhosts
            local foot=ghosts.foot
            assert(foot:IsShown() and foot.point[2]==t.content)
            near(-y-foot.point[5],edge,"pending join")
            assert(ghosts.band:IsShown() and ghosts.band.fill==foot)
            edge=edge+foot:GetHeight()
        end
        if #t.rows>0 or (t.extra or 0)>0 then
            assert(edge>=h-y-1e-6,"last backing ended before the document")
            if h>=view then assert(edge>=view-1e-6,"exposed viewport bottom") end
        end
    end
    local fit,step=t.FitContent,WC.Motion.Step
    function t:FitContent()
        fit(self)
        check()
    end
    function WC.Motion.Step(dt)
        step(dt)
        check()
    end
    return check
end
"""

INLAY = r"""
local t = WC.Transcript.newTranscript(CreateFrame("Frame"))
local scroll, art = t.scroll, t.inlay
art.SetTexCoord = function(self,l,r,u,v) self.uv = {l,r,u,v} end
scroll:SetSize(980,672)
t:Layout()
assert(art:IsShown() and art:GetWidth()==960 and art:GetHeight()==424)
assert(art:GetAlpha()==0.55 and t.empty:IsShown() and t.empty:GetText()=="No messages yet")
assert(t.empty.point[2]==scroll and t.empty.point[4]==-10 and t.empty.point[5]==0)
assert(not t.seam:IsShown() and not t.shade:IsShown())
t:Add({who="you",text="A short message"})
stepMotion(.2)
local edge = t.scroller:VisualHeight()
assert(edge==t.height+7 and t.turnTop+t.turnBand:GetHeight()==edge and t.seam.parent==scroll and t.seam.point[5]==-edge)
for _,width in ipairs({980,526}) do
    for _,gap in ipairs({500,182,8,7,1,0,-32}) do
        scroll:SetSize(width,edge+gap)
        scroll:OnSizeChanged()
        assert(not t.empty:IsShown())
        assert(t.content:GetHeight()==edge, "decoration changed scroll range")
        assert(t.seam:IsShown()==(gap>=8) and t.shade:IsShown()==t.seam:IsShown())
        if gap>=8 then assert(t.shade.point[5]==-edge and t.seam.point[5]==-edge) end
        assert(art:IsShown()==(gap>0))
        if gap>0 then
            assert(art:GetWidth()==width-20)
            assert(math.abs(art:GetHeight()-math.min(gap,(width-20)*424/960))<0.001)
            assert(art.uv[4]==424/512 and art.uv[2]==960/1024)
            assert(math.abs((art.uv[4]-art.uv[3])*512*(width-20)/960-art:GetHeight())<0.001)
        end
    end
end
scroll:SetSize(980,672)
t:Clear()
assert(t.empty:IsShown() and not t.seam:IsShown() and art:GetHeight()==424)
local live=t:AddLive("Agent","Working")
assert(not t.empty:IsShown())
local start=t.height
t:SetLive(live,"Reading","Agent",("Long paragraph. "):rep(800))
assert(t.height==start and t.ink.draft.clips and live.body.fs:GetParent()==t.ink.draft)
stepMotion(0.045)
local partial=t.height
assert(partial>start and live.line.fs.point[5]==-live.line.y)
stepMotion(0.15)
assert(t.height>partial and not t.ink.draft.clips)
assert(t.height > scroll:GetHeight(), "draft must overflow even with simulated wrapping")
assert(not art:IsShown() and not t.seam:IsShown())
local full=t.height
t:SetLive(live,"Reading","Agent","Short again.")
assert(t.height==full)
stepMotion(0.06)
assert(t.height<full and t.height>start)
stepMotion(0.12)
assert(art:IsShown() and t.seam:IsShown() and t.shade.point[5]==-t.scroller:VisualHeight() and t.seam.point[5]==-t.scroller:VisualHeight())

-- A plain conversation edit has no live job, activity line or drawer.
t:Clear()
t:Add({who="claude",text="Plain"})
local base=t.height
t:Add({who="claude",continued=true,text=("another word "):rep(150)})
local last=t.rows[#t.rows]
assert(t.height==base and t.paper.clips)
stepMotion(0.04)
assert(t.height>base and t.height<last.bottom)
stepMotion(0.2)
local tall=t.height
assert(tall==last.bottom and not t.paper.clips)
t:Batch(true)
last.fs:SetText("Short")
t:Layout()
t:Batch(false)
assert(t.height==tall)
stepMotion(0.04)
assert(t.height<tall and t.height>last.bottom)
stepMotion(0.2)
assert(t.height==last.bottom and not t.paper.clips)
"""

LIVE = r"""
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
debugprofilestop = debugprofilestop or CPU_MS
t:Add({who="you", text="what is in my bags", job=1})
local live = t:AddLive("Claude", "0s  reading")
local below = t.height
t:SetLive(live, "Reading", "Claude", ("A paragraph.\n\n"):rep(100))
assert(t.height == below, "the first draft jumped before its first frame")
stepMotion(0.04)
assert(t.height > below and live.line.fs:GetText()=="Reading")
local fs = live.body.fs
assert(fs:GetAlpha() < 1)
t.content:OnHide()
assert(fs:GetAlpha()==1 and not t.motion:IsActive() and not t.content.OnUpdate)
t:SetLive(live, "", "Claude", "replacement")
assert(fs:GetAlpha()<1)
t:Clear()
assert(fs:GetAlpha()==1 and not t.motion:IsActive() and not t.content.OnUpdate and not next(t.fades.active))
local original="Café ❤️ 😄 ✓ ✗" .. string.char(7) .. "end"
local readable="Café [love] :D [ok] [failed] end"
live=t:AddLive("Claude","Reading")
t:SetLive(live,"Reading ⚠️","Claude",original)
assert(live.line.fs:GetText()=="Reading [warning]")
assert(live.body.fs:GetText()==readable and live.text==original, "draft contains a missing glyph")
t:Clear()
local entry={who="claude",text=original}
t:Add(entry)
assert(t.rows[#t.rows].fs:GetText()==readable, "saved reply contains a missing glyph")
assert(entry.text==original and t.currentTurn.raw[1]==original, "source and copy must keep original UTF-8")
return "grew"
"""

# what Jobs.lua reads of the rest of the addon and the game, stood in
JOBS_GAME = r"""
HEARD, COMBAT = false, false
InCombatLockdown = function() return COMBAT end
WC.AfterCombat = function(fn) if COMBAT then AFTER = fn else fn() end end
WowCompanion_ViewSlot = function() return "" end
WowCompanionAgentDB = {}
GetTime = function() return 100 end
UIParent = CreateFrame("Frame")
CANCEL = "Cancel"
WC.Safely = function(_, fn, ...) return fn(...) end
-- every strip drawn, by its words
DRAWN = {}
WC.Perf = { Call = function(name, fn, text, ...)
	if name == "Link strip draw" then DRAWN[#DRAWN + 1] = text return true end
	return fn(text, ...)
end, Wrap = function(_, fn) return fn end }
C_Timer.NewTimer = function() return { Cancel = function() end } end
WC.Send = function() end
WC.Link = { Audit = function() end, Handle = function() end, UNHEARD = "companion not heard from",
	Unheard = function() return not HEARD and "companion not heard from" or nil end }
WC.Conversations = { Agent = function() end, Wire = function(k) return k == "" and "main" or k end }
-- every button Jobs.lua makes, to find the X on the running job's line
BUTTONS = {}
WC.MarkIgnored = function(b) b.ignored = true end
local childFrame = WC.ChildFrame
WC.ChildFrame = function(kind, ...)
	local f = childFrame(kind, ...)
	if kind == "Button" then
		BUTTONS[#BUTTONS + 1] = f
		f.SetNormalAtlas = function(self, atlas) self.icon = atlas end
		f.SetScript = function(self, key, fn) self[key] = fn end
	end
	return f
end
"""

HEARTBEAT = r"""
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
window.messages = t
WC.Companion.window = function() return window end
WC.Companion.built = function() return window end
WC.Companion.compacting = function() return false end
WC.Companion.engineLabel = function() return "Claude" end
debugprofilestop = debugprofilestop or CPU_MS
HEARD = true
WC.Jobs.Apply({kind="progress",slot="",job=99,state="hearing"})
WC.Jobs.Refresh()
assert(t.pending>0 and t.extra==0)
stepMotion(.05)
assert(t.extra>0 and t.extra<t.pending and not t.empty:IsShown() and t.seam:IsShown() and t.shade.point[5]==-t.scroller:VisualHeight() and t.seam.point[5]==-t.scroller:VisualHeight())
stepMotion(.15)
assert(t.extra==t.pending)
WC.Jobs.Apply({kind="stopped",slot="",job=99,state="cancelled"})
WC.Jobs.Refresh()
stepMotion(.2)
assert(t.extra==0 and t.empty:IsShown() and not t.seam:IsShown() and t.inlay:IsShown())
HEARD = false
local JOB = 1790000000000
t:Add({who="you", text="what is in my bags", job=JOB})
local function cancelX()
	for _, b in ipairs(BUTTONS) do
		if b.job and b.job.id == JOB then return b end
	end
end
local said = {}
local function look(when)
	local live = t.live
	local x = cancelX()
	said[#said + 1] = ("%s: %s, cancel %s"):format(when, live and live.line.fs:GetText() or "no line",
		not x and "none" or x:IsEnabled() and "on" or "greyed")
end
WC.Jobs.Apply({ kind = "progress", slot = "", job = JOB, state = "running", text = "reading the bags", since = 30 })
look("unheard")
HEARD = true
WC.Jobs.Refresh()
look("heard")
HEARD = false
WC.Jobs.Refresh()
look("unheard")
local live = t.live
WC.Jobs.Apply({ kind = "stopped", slot = "", job = JOB, state = "failed" })
said[#said + 1] = "ended unheard: " .. live.line.fs:GetText()
-- a command only the companion reads is drawn only while it is heard (Strip.lua)
local function command()
	local told
	WowCompanion_Strip.Command("compact main", function(read) told = read end)
	local drawn = DRAWN[#DRAWN] and DRAWN[#DRAWN]:match("^WCCMD %d+ (.*)$")
	DRAWN = {}
	return ("drawn %s, told %s"):format(tostring(drawn), tostring(told))
end
said[#said + 1] = "command unheard: " .. command()
HEARD = true
said[#said + 1] = "command heard: " .. command()
return table.concat(said, "\n")
"""

HEARTBEAT_WANT = "\n".join([
    "unheard: |cff9d9d9dcompanion not heard from|r, cancel greyed",
    "heard: 30s  reading the bags, cancel on",
    "unheard: |cff9d9d9dcompanion not heard from|r, cancel greyed",
    "ended unheard: |cffff7777failed|r",
    "command unheard: drawn nil, told false",
    "command heard: drawn compact main, told nil",
])


REJOIN = r"""
local id = time()*1000
local job = {slot="", state="running", lead=id, attempt=1, since=id-30000, text="thinking",
    reply={round=0,revision=4,text="Already visible"},
    details={round=0,revision=3,total_steps=1,steps={{status=1,secs=0,tool=1,label="Reading"}}}}
WowCompanionAgentDB.jobModel = {jobs={[id]=job}}
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
window.messages = t
WC.Companion.window = function() return window end
WC.Companion.built = WC.Companion.window
WC.Companion.compacting = function() return false end
WC.Jobs.Refresh()
local live = t.live
assert(live.body.fs:GetText()=="Already visible" and not live.view)
assert(live.line.fs:GetText():find(WC.Link.UNHEARD) and not live.head.cancel:IsEnabled())
live.toggle:OnClick("LeftButton")
assert(live.drawer.times[1]:GetText():find("Last seen"))
HEARD=true
WC.Jobs.Mail({{slot="",job=id,state="running",lead=id,attempt=1}})
assert(t.live==live and live.body.fs:GetText()=="Already visible" and not live.view)
WC.Jobs.Preview({kind=1,slot="",lead=id,attempt=1,round=0,revision=5,offset=0,total=7,text="new"})
assert(live.body.fs:GetText()=="Already visible")
WC.Jobs.Preview({kind=1,slot="",lead=id,attempt=1,round=0,revision=5,offset=3,total=7,text=" text"})
assert(live.body.fs:GetText()=="new text")
WC.Jobs.Mail({{slot="",job=id,state="running",lead=id,attempt=2}})
assert(live.body.fs:GetText()=="" and not live.toggle and not live.drawer)
local saved=WowCompanionAgentDB.jobModel.jobs[id]
assert(not saved.reply and not saved.details)
"""


DETAILS = r"""
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
window.messages, window.chatWell = t, t.scroll
WC.Companion.built = function() return window end
WC.Companion.window = WC.Companion.built
WC.Companion.compacting = function() return false end
WC.Companion.CanRename = function() return false end
WC.Conversations.Label = function() return "Main" end
WC.CombatOff = function(e) return e.noCombat and COMBAT and "Fight" or nil end
WC.FocusArt = { Sync = function() end }
HEARD = true
local function start(id)
    WC.Jobs.Apply({kind="progress",state="running",slot="",job=id,lead=id,attempt=1,started=true,text="thinking"})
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
    WC.Jobs.Preview({kind=0,slot="",lead=10,attempt=1,round=0,revision=n,phase=event==0 and 1 or 2,
        tool=event==0 and 0 or 1,tool_event=event,caption=event==0 and "Thinking" or text,detail=text,
        steps=steps,total_steps=count or #steps,active_tools=active,active_helpers=0,thought=thought or ""})
    assert(line.fs:GetAlpha()==1 and not t.fades.active[line.fs], "command blink: "..line.fs:GetAlpha())
end
local function step(status,label,secs) return {status=status,tool=1,label=label,secs=secs or 0} end
local a,b,c = step(1,"Reading |T"),step(2,"Searching",2),step(3,"Checking",4)
activity({},0,"")
collapsed()
assert(not live.toggle)
activity({},0,"First","First")
collapsed()
live.toggle:OnClick("LeftButton")
assert(live.drawer.thought:GetText():find("First") and not live.drawer.track:IsVisible())
assert(live.drawer.clip.clips and live.drawer.thought:IsVisible())
assert(t.height==height)
stepMotion(0.32)
balanced()
local opened=t.height
live.toggle:OnClick("LeftButton")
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
WC.Jobs.Preview({kind=0,slot="",lead=10,attempt=1,round=0,revision=n,phase=3,
    tool=6,tool_event=3,caption="Scout",detail="Review",total_steps=3,active_tools=1,active_helpers=1,
    steps={{tool=6,id=1,status=1,label="Scout",child="Reading |TBookMap.lua",secs=7},c,b}})
collapsed()
assert(head.fs:GetText():find("1 helper working") and line.fs:GetText():find("Scout · Reading ||TBookMap.lua",1,true))
assert(line.fs:GetText():find("common-icon-forwardarrow",1,true))
activity({a,c,b},0,"Planning |H","Planning |H")
collapsed()
assert(line.fs:GetText():find("Planning"))
local function draft(text)
    n=n+1
    WC.Jobs.Preview({kind=1,slot="",lead=10,attempt=1,round=0,revision=n,offset=0,total=#text,text=text})
    assert(body.fs:GetText()==text and line.y>body.bottom)
end
draft("draft")
assert(line.y-body.bottom>=10)
balanced()
local y = body.y
COMBAT=true
detailsCombat(true)
assert(not toggle:IsEnabled() and not toggle.hoverLight:IsShown() and toggle:GetAlpha()<1 and line.fs:GetAlpha()==1)
toggle:OnClick("LeftButton")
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
assert(saved.reply.text=="draft" and saved.details.total_steps==3 and not saved.details.caption)
activity({a,c,b},0,"Planning |H","Planning |H")
assert(f.times[1]:GetText():find("Live"))
draft("draft extended")
choose("Hide activity details")
assert(f:IsVisible() and body.y==y and body.fs:GetText()=="draft extended")
local openHeight,openDrawer=t.height,f:GetHeight()
stepMotion(0.04)
local interrupted=t.height
assert(interrupted<openHeight and f:IsVisible() and f:GetHeight()<openDrawer)
toggle:OnClick("LeftButton")
assert(t.height==interrupted and live.drawer==f)
stepMotion(0.04)
assert(t.height>interrupted and t.height<openHeight)
local reversing=t.height
toggle:OnClick("LeftButton")
assert(t.height==reversing)
stepMotion(0.32)
assert(not f:IsVisible() and not live.drawer and not t.paper.clips)
balanced()
toggle:OnClick("LeftButton")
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
assert(f.times[1].point[1]=="BOTTOMRIGHT" and f.times[1].point[3]<f.times[2].point[3])
stepMotion(0.32)
activity({same,same,same,same,c,b},2,same.label)
assert(not t.ledger)
stepMotion(0.32)
local cap=t.height
balanced()
local place=t.Place
t.Place=function() error("a fixed-size step update moved the transcript") end
activity({same,same,same,same,same,c,b},2,same.label)
local travel=-f.track.point[3]
assert(travel>0 and f.lines[1]:GetAlpha()<1 and f.lines[2]:GetAlpha()==1 and t.height==cap)
stepMotion(0.045)
local halfway=f.track.point[3]
assert(halfway<0 and halfway> -travel and f.lines[1]:GetAlpha()>0.45)
local full={same,same,same,same,same,same,c,b}
activity(full,2,same.label)
assert(f.track.point[3]< -travel, "identical labels must still scroll and carry unfinished travel")
stepMotion(0.2)
assert(f.track.point[3]==0 and not t.ledger and f.lines[1]:GetAlpha()==1)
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
assert(t.ledger and -f.track.point[3]<=2*travel, "a burst ran past the two buffered lines")
stepMotion(0.2)
local function helpers(active, first, second)
    n=n+1
    WC.Jobs.Preview({kind=0,slot="",lead=10,attempt=1,round=0,revision=n,phase=active>0 and 3 or 2,
        tool=6,tool_event=second,caption="Helper",detail="Helper",total_steps=32,
        active_tools=active,active_helpers=active,thought="",steps={
            {tool=6,id=2,status=first,label="Scout |H",child="Reading Map.lua |T",secs=7},
            {tool=6,id=1,status=second,label="Scout",secs=3},same,same,same,same,c,b}})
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
    assert(not t.ledger and f.track.point[3]==0 and not t.fades.active[f.thought])
    assert(not f.thought:IsVisible())
    assert(not toggle:IsVisible() and not x:IsVisible() and not f:IsVisible())
    assert(not toggle.point and not x.point and not f.point and not x.job)
    assert(not toggle.label:IsVisible())
    for _,part in ipairs(f.times) do assert(not part:IsVisible()) end
    for _,part in ipairs(f.lines) do assert(not part:IsVisible()) end
    assert(#t.ink.drawers==1 and #t.ink.toggles==1 and #t.pool.cancel==1)
end
WC.Jobs.Apply({kind="stopped",slot="",job=10,state="failed"})
released()
assert(not WowCompanionAgentDB.jobModel.jobs[10].details)
assert(not t.live and line.fs:GetText():find("failed") and body.released and not body.fs:IsVisible())
t:Clear()
assert(#t.rows==0 and line.released and body.released and head.released)
live=start(11)
WC.Jobs.Preview({kind=0,slot="",lead=11,attempt=1,round=0,revision=1,phase=1,tool_event=0,
    caption="Thinking",detail="Next",steps={},total_steps=0,active_tools=0,active_helpers=0,thought="Next"})
assert(live.toggle==toggle and not live.drawer and live.head.cancel==x)
toggle:OnClick("LeftButton")
assert(live.drawer==f and not f.lines[2]:IsVisible())
WC.Jobs.Preview({kind=1,slot="",lead=11,attempt=1,round=1,revision=1,offset=0,total=3,text="new"})
assert(live.toggle==toggle and live.drawer==f and f:IsVisible() and live.body.fs:GetText()=="new")
assert(not f.thought:GetText():find("Next"))
WC.Jobs.Preview({kind=0,slot="",lead=11,attempt=1,round=1,revision=1,phase=1,tool_event=0,
    caption="Thinking",detail="Again",steps={},total_steps=0,active_tools=0,active_helpers=0,thought="Again"})
assert(live.drawer==f and f.thought:GetText():find("Again"))
WC.Jobs.Invalidate("")
WC.Jobs.PaintPreview("")
assert(not live.drawer and not live.toggle and live.body.fs:GetText()=="", "Start over kept a draft")
t:Clear()
released()
assert(#t.rows==0 and live.head.released and live.line.released and live.body.released)
for _,pool in pairs(t.pool) do
    for _,part in ipairs(pool) do assert(not part:IsVisible()) end
end
"""

AGENT_GAME = r"""
local on = {}
WC.Module = function() return {On=function(_,key,fn) on[key]=fn end} end
WC.Send = function(key,...) if on[key] then on[key](...) end end
WC.Tap = {}
WC.Conversations.list = {""}
WC.Conversations.Label = function() return "Main" end
WC.Link.Slash = function() end
WC.Link.HELD = "held"
WC.Link.Current = function() return "" end
WC.Link.SetUnread = function() end
WC.Link.Handle = function(kind,fn) if kind=="log" then LOG=fn end end
WC.PanelShown = function() return true end
WC.Board = {toastBoard=function() end,SetPoster=function() end}
WC.Clip = function(s) return s end
WC.Panel = {SetRunCaption=function(_,text) CAPTION=text end,
    ShowDraft=function(_,spec) PAGE=spec end, ClearDraft=function() PAGE=nil end}
C_Timer.NewTicker = function() return {Cancel=function() end} end
WC.Saved = function() end
WC.CursorLocked = function() return false end
WC.Window = {buildLog=function()
    local f = CreateFrame("Frame","WowCompanionLog")
    f.convButtons, f.usageMeters = {}, {Paint=function() end}
    f.selectAsk=function() end
    f.messages=WC.Transcript.newTranscript(f)
    return f
end}
HEARD=true
"""

SWITCH = r"""
local t=WC.Companion.window().messages
local s=t.scroll
local offset,delayed=0,false
s.GetVerticalScroll=function() return offset end
s.SetVerticalScroll=function(_,y) offset=y end
s.GetVerticalScrollRange=function()
    return delayed and 0 or math.max(0,t.content:GetHeight()-s:GetHeight())
end
s.IsVisible=function() return true end
local check=watchViewport(t)
local function frame()
    stepMotion(0.016)
end
local function resize(width)
    s:SetSize(width,622)
    s:OnSizeChanged()
end
local log={{slot="quick",who="you",text="One"},{slot="quick",who="claude",text="Two"}}
for i=1,25 do log[#log+1]={slot="",who="you",text=("A long message. "):rep(20)} end
for i=1,16 do log[#log+1]={slot="other",who="claude",text=("Different reply "):rep(16)} end
WowCompanionAgentDB.log=log
resize(968)
WowCompanion_SetConversation("quick")
assert(s:GetVerticalScrollRange()==0)
WowCompanion_SetConversation("")
local wide=s:GetVerticalScrollRange()
assert(wide>0 and offset==wide)
-- Main's side panel can finish narrowing Chat after the history was placed.
resize(526)
local narrow=s:GetVerticalScrollRange()
assert(narrow>wide)
local full={[""]=narrow}
local show=t.inlay.Show
t.inlay.Show=function() error("empty background during a full conversation switch") end
for _,slot in ipairs({"other","","other",""}) do
    WowCompanion_SetConversation(slot)
    check()
    assert(not t.edit and t.height>s:GetHeight() and offset==s:GetVerticalScrollRange())
    full[slot]=full[slot] or offset
    assert(offset==full[slot])
    for i=1,24 do frame(); assert(not t.edit and offset==full[slot]) end
end
assert(full.other~=narrow)
t:Add({who="claude",text=("Interrupted "):rep(70)})
frame()
assert(t.edit)
WowCompanion_SetConversation("other")
assert(not t.edit and offset==full.other)
WowCompanion_SetConversation("")
t.inlay.Show=show
frame()
assert(offset==narrow and t.scroller.gap:Settled(), "panel resize animated the restored transcript")
WowCompanion_SetConversation("quick")
assert(offset==0)
-- Even at a fixed width, the scroll child can report its range one frame late.
delayed=true
WowCompanion_SetConversation("")
delayed=false
frame()
assert(offset==narrow and t.scroller.gap:Settled(), "late range animated the restored transcript")
WowCompanion_SetConversation("quick")
WowCompanion_SetConversation("")
offset=narrow-48
assert(t.scroller:Sample()=="free")
frame()
assert(offset==narrow-48, "restore overrode a manual scroll")
"""

ATOMIC = r"""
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
    local result=LOG(e)
    if result~=WC.Link.HELD then WC.Send("JOB_MESSAGE",e) end
    return result
end
local function start(id,lead)
    WC.Send("JOB_MESSAGE",{kind="progress",started=true,state="running",job=id,lead=lead or id,attempt=1,slot="",text="thinking"})
end
local function draft(id,n,text)
    WC.Send("STREAM_VIEW",{kind=0,slot="",lead=id,attempt=1,round=0,revision=n,
        phase=4,caption="Writing",detail="",tool=0,tool_event=0,active_tools=2,active_helpers=1,total_steps=2,
        thought="",steps={{tool=6,status=1,secs=0,label="Helper"},{tool=1,status=1,secs=1,label="Reading"}}})
    WC.Send("STREAM_VIEW",{kind=1,slot="",lead=id,attempt=1,round=0,revision=n,offset=0,total=#text,text=text})
end
local function final(id,n)
    return {job=id,state="answered",list={{job=id,state="answered"}},who="claude",text="**Final**",n=n}
end
deliver({who="you",text="first",job=10,state="queued",n=1})
start(10)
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
draft(10,2,"combat")
assert(live.body.fs:GetText()=="combat")
COMBAT=false
local body="# Heading\n\n- **Bold** and `code` |T\n"..("A longer paragraph here.\n\n"):rep(80)
draft(10,3,body)
WC.Send("STREAM_VIEW",{kind=2,slot="",lead=10,attempt=1,revision=1,spec={title="First"}})
assert(PAGE.title=="First" and t.live==live)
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
assert(not t.motion:IsActive() and not t.content.OnUpdate)
assert(live.head.fs:GetText():find("2 active") and live.head.fs:GetText():find("1 helper"))
assert(live.head.fs:GetText():find("2 steps") and live.line.fs:GetText():find("Writing"))
WC.Send("STREAM_VIEW",{kind=0,slot="",lead=10,attempt=1,round=0,revision=4,phase=2,
    caption="Reading Stream.lua",detail="Reading Stream.lua |T",tool=1,tool_event=1,active_tools=1,active_helpers=0,
    total_steps=2,thought="",steps={{tool=1,status=1,secs=2,label="Reading Stream.lua |T"},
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
    WC.Send("STREAM_VIEW",{kind=1,slot="",lead=10,attempt=1,round=0,revision=i,offset=#body,total=#body+#more,text=more})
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
live.toggle:OnClick("LeftButton")
local opened=live.drawer
assert(opened and offset==fixed)
frame(0.32)
local priorHeight=t.height
assert(offset==fixed and t.scroller.gap:Settled())
WC.Send("JOB_MESSAGE",{kind="progress",slot="",job=10,lead=10,attempt=1,round=0,revision=100,text="line\n|Tliteral"})
assert(live.line.fs:GetText():find("line ||Tliteral",1,true) and live.body.fs:GetText():find("Heading") and not CAPTION)
assert(live.drawer==opened and t.height==priorHeight and offset==fixed)
assert(opened.times[1]:GetText():find("Last seen"))
live.toggle:OnClick("LeftButton")
draft(10,101,"pending")
assert(not fs.edge and fs:GetAlpha()<1, "replacement inherited the append mask")
live.toggle:OnClick("LeftButton")
local inset, toggle = live.drawer, live.toggle
assert(inset:IsVisible())
for id=11,15 do deliver({who="you",text="later",job=id,state="queued",n=id-9}) end
local stable
for _,row in ipairs(t.rows) do if row.job==11 then stable=row end end
frame(0.2)
offset=t.scroll:GetVerticalScrollRange()
local priorY,priorH=stable.y,t.height
toggle:OnClick("LeftButton")
assert(t.height==priorH and stable.y==priorY and inset:IsVisible(), "queued turn snapped on close")
frame(0.04)
assert(stable.y<priorY and t.height<priorH and inset:IsVisible())
assert(math.abs((stable.y-priorY)-(t.height-priorH))<0.001)
frame(0.28)
assert(not inset:IsVisible() and offset==t.scroll:GetVerticalScrollRange())
toggle:OnClick("LeftButton")
frame(0.32)
assert(stable.y==priorY and t.height==priorH and inset:IsVisible())
offset=stable.y+3
draft(10,102,("More text "):rep(200))
assert(offset==stable.y+3)
WC.Send("STREAM_VIEW",{kind=2,slot="",lead=10,attempt=1,revision=2,spec={title="Second"}})
assert(PAGE.title=="Second" and t.live==live)
-- Pickup leaves the player header plain without disturbing the next queued message.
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
start(15,10)
assert(not picked.status and picked.fs:GetText()==picked.base and queueIcons(15)==0)
assert(stable.status:find("queued") and queueIcons(11)==2 and t.live==live)
local answer=final(10,7)
answer.list[2]={job=15,state="answered"}
answer.andThen={kind="batch",steps={{kind="panel",title="Committed"}}}
assert(LOG(answer)~=WC.Link.HELD)
assert(not t.live and live.head.released and live.body.released and t.batching and not CAPTION)
assert(not toggle:IsVisible() and not inset:IsVisible())
WC.Jobs.Refresh()
assert(not t.live)
WC.Send("JOB_MESSAGE",answer)
assert(not t.batching and not t.live and offset==stable.y+3 and stable.job==11)
assert(PAGE.title=="Second" and not next(WC.Jobs.Model().drafts)) -- until Link runs the step
PAGE=nil
assert(#WowCompanionAgentDB.log==7 and WowCompanionAgentDB.log[7].text=="**Final**")
assert(deliver(answer)==WC.Link.HELD and #WowCompanionAgentDB.log==7)
start(11)
draft(11,1,"never commit")
WC.Send("STREAM_VIEW",{kind=2,slot="",lead=11,attempt=1,revision=1,spec={title="Temporary"}})
assert(PAGE.title=="Temporary")
local held=t.live
offset=t.scroll:GetVerticalScrollRange()-4
COMBAT=true
deliver(final(11,8))
assert(#WowCompanionAgentDB.log==8 and t.live==held and not PAGE)
COMBAT=false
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
for id=16,18 do deliver({who="you",text="later",job=id,state="queued",n=id-7}) end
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
old.toggle:OnClick("LeftButton")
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
WowCompanion_Strip.Command=function(s) commands[#commands+1]=s end
local function click(atlas, id)
    for _,b in ipairs(BUTTONS) do
        if b.shown and b.icon==atlas and b.job.id==id then
            assert(b:IsEnabled())
            return b:OnClick()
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
assert(table.concat(commands,",")=="now main 18,cancel main 18,cancel main 13")
deliver(final(13,13))
start(19)
draft(19,1,"Short")
t.live.toggle:OnClick("LeftButton")
frame(0.32)
offset=t.scroll:GetVerticalScrollRange()
draft(19,2,("Wrapping reply "):rep(100))
frame(0.04)
local running=t.live
WC.Send("STREAM_VIEW",{kind=0,slot="",lead=19,attempt=1,round=0,revision=3,
    phase=7,caption="Finishing",detail="",tool=0,tool_event=0,active_tools=0,active_helpers=0,total_steps=2,
    thought="",steps={{tool=6,status=2,secs=2,label="Helper"},{tool=1,status=2,secs=1,label="Reading"}}})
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
live.toggle:OnClick("LeftButton")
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
t.scroll:OnSizeChanged()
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
t.live.toggle:OnClick("LeftButton")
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
    WC.Send("JOB_MESSAGE",{kind="progress",slot="",job=job,state="hearing"})
    frame(delay)
    if i==3 then offset=t.scroll:GetVerticalScrollRange()-18 end
    deliver({who="you",text=("A follow-up "):rep(16),job=job,state="queued",n=17+i})
    for n=1,24 do frame(1/60) end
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
t.scroll:OnShow()
assert(t.live.text==hidden and t.height>h and not t.edit)
local shown=t.height
for i=1,24 do
    frame(1/60)
    assert(t.height==shown and offset==t.scroll:GetVerticalScrollRange())
end
"""


def window(extra=()):
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(WRAPPING)
    lua.execute(VIEWPORT)
    lua.execute("""
        local module = WC.Module
        WC.Module = function(name, ...)
            if name ~= "ActivityDetails" then return module(name, ...) end
            return { On = function(_, event, fn)
                assert(event == "COMBAT_CHANGED")
                detailsCombat = fn
            end }
        end
    """)
    luagame.gate(lua)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(CORE, "Row.lua"), os.path.join(CORE, "Motion.lua"),
                 os.path.join(AGENT, "Transcript.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    for chunk in extra:
        lua.execute(chunk)
    return lua


def main():
    if "GetStringHeight = function(s)" not in WRAPPING or "SetEnabled" not in WRAPPING:
        sys.exit("the stand-in's GetStringHeight or IsEnabled was not found in test_window_frames.GAME")
    failed = 0
    window().execute(INLAY)
    got = window().execute(LIVE)
    want = "grew"
    if got != want:
        print("FAIL the work entry's line, as its doing grows: %r, wanted %r" % (got, want))
        failed += 1
    jobs = [JOBS_GAME] + [open(os.path.join(AGENT, name), encoding="utf-8").read() for name in ("JobsModel.lua", "Jobs.lua")]
    jobs.insert(1, open(os.path.join(LINK, "Strip.lua"), encoding="utf-8").read())
    window(jobs).execute(REJOIN)
    got = window(jobs).execute(HEARTBEAT)
    if got != HEARTBEAT_WANT:
        print("FAIL a running job as the heartbeat comes and goes:\n%s\nwanted:\n%s" % (got, HEARTBEAT_WANT))
        failed += 1
    menu = open(os.path.join(AGENT, "ConvMenu.lua"), encoding="utf-8").read()
    window(jobs + [menu]).execute(DETAILS)
    agent = open(os.path.join(AGENT, "Agent.lua"), encoding="utf-8").read()
    for mouse in ("true", "false"):
        for case in (SWITCH, ATOMIC):
            window(jobs + [AGENT_GAME, agent, "MOUSE=" + mouse]).execute(case)
    if failed:
        return 1
    print("transcript live: inlay crop and seam, fixed status, capped drawer, pooling, drafts, heartbeat, anchors, combat, mouse and controller passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
