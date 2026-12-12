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
    "\tSetWordWrap = function(s, on) s.wraps = on end,").replace(
    "IsEnabled = function() return true end,",
    "IsEnabled = function(s) return s.enabled ~= false end,\n"
    "\tSetEnabled = function(s, on) s.enabled = on and true or false end,")

LIVE = r"""
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
debugprofilestop = debugprofilestop or CPU_MS
t:Add({who="you", text="what is in my bags", job=1})
local live = t:AddLive("Claude", "0s  reading")
local below = t.height
t:SetLive(live, "Reading", "Claude", ("A paragraph.\n\n"):rep(100))
assert(t.height > below and live.line.fs:GetText()=="Reading")
local fs = live.body.fs
assert(fs:GetAlpha() < 1)
t.content:OnHide()
assert(fs:GetAlpha()==1 and not t.content.OnUpdate)
t:SetLive(live, "", "Claude", "replacement")
assert(fs:GetAlpha()<1)
t:Clear()
assert(fs:GetAlpha()==1 and not t.content.OnUpdate and not next(t.motion.ink))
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
WC.Conversations = { Wire = function(k) return k == "" and "main" or k end }
-- every button Jobs.lua makes, to find the X on the running job's line
BUTTONS = {}
local childFrame = WC.ChildFrame
WC.ChildFrame = function(kind, ...)
	local f = childFrame(kind, ...)
	if kind == "Button" then
		BUTTONS[#BUTTONS + 1] = f
		f.SetNormalAtlas = function(self, atlas) self.icon = atlas end
		f.SetScript = function(self, key, fn) self[key] = fn end
		f.Show = function(self) self.shown = true end
		f.Hide = function(self) self.shown = false end
		f.SetShown = function(self, shown) self.shown = shown end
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
    f.selectAsk=function() end
    f.messages=WC.Transcript.newTranscript(f)
    return f
end}
HEARD=true
"""

ATOMIC = r"""
local window=WC.Companion.window()
local t=window.messages
local offset,visible=0,true
strlenutf8=function(s) return select(2,s:gsub("[^\128-\191]", "")) end
local function frame(dt)
    if t.content.OnUpdate then t.content:OnUpdate(dt) end
end
t.scroll.GetVerticalScrollRange=function() return math.max(0,t.content:GetHeight()-55) end
t.scroll.SetVerticalScroll=function(_,y) offset=y end
t.scroll.GetVerticalScroll=function() return offset end
t.scroll.IsVisible=function() return visible end
local function deliver(e)
    e.kind,e.slot="log",""
    local result=LOG(e)
    if result~=WC.Link.HELD then WC.Send("JOB_MESSAGE",e) end
    return result
end
local function start(id)
    WC.Send("JOB_MESSAGE",{kind="progress",started=true,state="running",job=id,lead=id,attempt=1,slot="",text="thinking"})
end
local function draft(id,n,text)
    WC.Send("STREAM_VIEW",{kind=0,slot="",lead=id,attempt=1,round=0,revision=n,
        phase=4,caption="writing",detail="Reading",tool=5,active_tools=2,active_helpers=1})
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
COMBAT=true
draft(10,2,"combat")
assert(not live.body.fs:GetText():find("combat"))
COMBAT=false
WC.Jobs.Refresh=refresh
t.Place,t.Markdown=place,markdown
AFTER()
assert(live.body.fs:GetText()=="combat")
local function onlyLive(self,row,...)
    assert(row==live.line or row==live.body, "history was laid out again")
    return place(self,row,...)
end
WC.Jobs.Refresh,t.Place,t.Markdown=forbidden,onlyLive,forbidden
local body="# Heading\n\n- **Bold** and `code` |T\n"..("A longer paragraph here.\n\n"):rep(80)
draft(10,3,body)
WC.Send("STREAM_VIEW",{kind=2,slot="",lead=10,attempt=1,revision=1,spec={title="First"}})
assert(PAGE.title=="First" and t.live==live)
local rendered=live.body.fs:GetText()
for _,word in ipairs({"|cffffd100Heading","•","|cfff4ecdcBold","|cff9ad5ffcode","||T"}) do
    assert(rendered:find(word,1,true),word)
end
local from=offset
local goal=t.scroll:GetVerticalScrollRange()
assert(height<t.height and from<goal)
frame(0.04)
assert(offset>from and offset<goal and live.body.fs:GetAlpha()<1)
frame(0.15)
assert(offset==t.scroll:GetVerticalScrollRange() and live.body.fs:GetAlpha()==1)
assert(not t.content.OnUpdate)
assert(live.head.fs:GetText():find("2 tools") and live.head.fs:GetText():find("1 helper"))
WC.Send("STREAM_VIEW",{kind=0,slot="",lead=10,attempt=1,round=0,revision=4,phase=2,
    caption="Reading Stream.lua",detail="Reading Stream.lua\nDone: Searching |T",active_tools=1,active_helpers=0})
assert(live.line.fs:GetText()=="Reading Stream.lua\nDone: Searching ||T" and live.body.fs:GetText()==rendered)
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
WC.Send("JOB_MESSAGE",{kind="progress",slot="",job=10,lead=10,attempt=1,round=0,revision=100,text="line\n|Tliteral"})
assert(live.line.fs:GetText():find("line ||Tliteral",1,true) and live.body.fs:GetText():find("Heading") and not CAPTION)
draft(10,101,"pending")
assert(not fs.edge and fs:GetAlpha()<1, "replacement inherited the append mask")
for id=11,15 do deliver({who="you",text="later",job=id,state="queued",n=id-9}) end
local stable
for _,row in ipairs(t.rows) do if row.job==11 then stable=row end end
offset=stable.y+3
draft(10,102,("More text "):rep(200))
assert(offset==stable.y+3)
WC.Send("STREAM_VIEW",{kind=2,slot="",lead=10,attempt=1,revision=2,spec={title="Second"}})
assert(PAGE.title=="Second" and t.live==live)
local answer=final(10,7)
answer.andThen={kind="batch",steps={{kind="panel",title="Committed"}}}
assert(LOG(answer)~=WC.Link.HELD)
assert(not t.live and live.head.released and live.body.released and t.batching and not CAPTION)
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
frame(0.2)
assert(offset==t.scroll:GetVerticalScrollRange())

start(12)
draft(12,1,"temporary")
local entry=t.live
for id=16,18 do deliver({who="you",text="later",job=id,state="queued",n=id-7}) end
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
draft(13,1,"temporary")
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
assert(WC.Jobs.Sendable() and WC.Jobs.CancelLabel()=="Cancel")
if MOUSE then
    click("common-icon-forwardarrow",18)
    click("common-icon-redx",18)
else
    WC.Jobs.SendNow()
    WC.Jobs.CancelNewest()
end
assert(not WC.Jobs.Sendable())
click("common-icon-redx",13)
assert(table.concat(commands,",")=="now main 18,cancel main 18,cancel main 13")
"""


def window(extra=()):
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(WRAPPING)
    luagame.gate(lua)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(AGENT, "Motion.lua"),
                 os.path.join(AGENT, "Transcript.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    for chunk in extra:
        lua.execute(chunk)
    return lua


def main():
    if "GetStringHeight = function(s)" not in WRAPPING or "SetEnabled" not in WRAPPING:
        sys.exit("the stand-in's GetStringHeight or IsEnabled was not found in test_window_frames.GAME")
    failed = 0
    got = window().execute(LIVE)
    want = "grew"
    if got != want:
        print("FAIL the work entry's line, as its doing grows: %r, wanted %r" % (got, want))
        failed += 1
    jobs = [JOBS_GAME] + [open(os.path.join(AGENT, name), encoding="utf-8").read() for name in ("JobsModel.lua", "Jobs.lua")]
    jobs.insert(1, open(os.path.join(LINK, "Strip.lua"), encoding="utf-8").read())
    got = window(jobs).execute(HEARTBEAT)
    if got != HEARTBEAT_WANT:
        print("FAIL a running job as the heartbeat comes and goes:\n%s\nwanted:\n%s" % (got, HEARTBEAT_WANT))
        failed += 1
    agent = open(os.path.join(AGENT, "Agent.lua"), encoding="utf-8").read()
    for mouse in ("true", "false"):
        window(jobs + [AGENT_GAME, agent, "MOUSE=" + mouse]).execute(ATOMIC)
    if failed:
        return 1
    print("transcript live: growing Markdown, heartbeat, anchored handoff, combat, mouse and controller targets passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
