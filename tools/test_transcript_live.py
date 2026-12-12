"""Run Agent's real log and job handlers on the window frame stand-ins.

Check fixed-height preview paints, scroll anchors, mouse and controller job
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
local placed = live.line.fs:GetStringHeight()
local below = t.height
t:SetLive(live, "41s  running python -I tools/guard.py tools/auctions.py tick --house Horde and reading every listing it kept since the last read...")
return ("%d then %d high, %s"):format(placed, live.line.fs:GetStringHeight(), t.height == below and "nothing under it moved" or "the lines under it moved")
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
WC.Panel = {SetRunCaption=function(_,text) CAPTION=text end}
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
    WC.Send("STREAM_VIEW",{slot="",lead=id,attempt=1,round=0,revision=n,preview=text,
        phase=4,caption="writing",detail="",tool=5,active_tools=2,active_helpers=1,omitted=true})
end
local function final(id,n)
    return {job=id,state="answered",list={{job=id,state="answered"}},who="claude",text="**Final**",n=n}
end
deliver({who="you",text="first",job=10,state="queued",n=1})
start(10)
local live=t.live
local height,previous = t.height,offset
local refresh,place,markdown=WC.Jobs.Refresh,t.Place,t.Markdown
local function forbidden() error("expensive operation on a delta") end
WC.Jobs.Refresh,t.Place,t.Markdown=forbidden,forbidden,forbidden
visible=false
draft(10,1,"hidden")
assert(not live.line.fs:GetText():find("hidden"))
visible=true
COMBAT=true
draft(10,2,"combat")
assert(not live.line.fs:GetText():find("combat"))
COMBAT=false
WC.Jobs.Refresh=refresh
t.Place,t.Markdown=place,markdown
AFTER()
assert(live.line.fs:GetText()=="...combat")
WC.Jobs.Refresh,t.Place,t.Markdown=forbidden,forbidden,forbidden
local function detail(n,phase,body)
    WC.Send("STREAM_VIEW",{slot="",lead=10,attempt=1,round=0,revision=n,preview="",
        phase=phase,caption="Reading Stream.lua",detail=body,tool=1,active_tools=1,active_helpers=0,omitted=false})
end
for phase=2,3 do
    detail(phase+1,phase,"Reading Stream.lua\nDone: Searching |T")
    assert(live.line.fs:GetText()=="Reading Stream.lua" and live.tail.fs:GetText()=="Done: Searching ||T")
    assert(CAPTION=="Reading Stream.lua")
end
local width=live.line.fs:GetWidth()
live.line.fs:SetWidth(78)
live.tail.fs:SetWidth(78)
detail(5,1,"Checking\nthese files")
assert(live.line.fs:GetText():match("^Checking%s*$") and live.tail.fs:GetText():match("^%s*these files$"))
WC.Send("STREAM_VIEW",{slot="",lead=10,attempt=1,round=0,revision=6,preview=("é|"):rep(10).."🚀",
    phase=4,caption="Writing",detail="",tool=1,active_tools=0,active_helpers=0,omitted=false})
assert(live.line.fs:GetText():sub(1,3)=="..." and live.tail.fs:GetText():sub(-4)=="🚀")
for _,row in ipairs({live.line,live.tail}) do
    local text=row.fs:GetText()
    assert(#text<=13 and text:gsub("%.%.%.",""):gsub("é",""):gsub("🚀",""):gsub("||","")=="")
end
assert(live.head.fs:GetText():find("Writing") and not live.head.fs:GetText():find("Read"))
live.line.fs:SetWidth(width)
live.tail.fs:SetWidth(width)
for i=7,99 do draft(10,i,("é|"):rep(100).."end") end
assert(live.line.fs:GetText():sub(1,3)=="..." and live.tail.fs:GetText():sub(-3)=="end")
assert(live.head.fs:GetText():find("2 tools") and live.head.fs:GetText():find("1 helper"))
assert(height==t.height and previous==offset and CAPTION=="writing")
assert(#WowCompanionAgentDB.log==1 and not WowCompanionAgentDB.unread)
WC.Jobs.Refresh,t.Place,t.Markdown=refresh,place,markdown
WC.Send("JOB_MESSAGE",{kind="progress",slot="",job=10,lead=10,attempt=1,round=0,revision=100,text="line\n|Tliteral"})
assert(live.line.fs:GetText():find("line ||Tliteral",1,true) and live.tail.fs:GetText()=="" and not CAPTION)
draft(10,101,"pending")
for id=11,15 do deliver({who="you",text="later",job=id,state="queued",n=id-9}) end
local stable
for _,row in ipairs(t.rows) do if row.job==11 then stable=row end end
offset=stable.y+3
local answer=final(10,7)
assert(LOG(answer)~=WC.Link.HELD)
assert(not t.live and live.head.released and live.tail.released and t.batching and not CAPTION)
WC.Jobs.Refresh()
assert(not t.live)
WC.Send("JOB_MESSAGE",answer)
assert(not t.batching and not t.live and offset==stable.y+3 and stable.job==11)
assert(#WowCompanionAgentDB.log==7 and WowCompanionAgentDB.log[7].text=="**Final**")
assert(deliver(answer)==WC.Link.HELD and #WowCompanionAgentDB.log==7)
start(11)
draft(11,1,"never commit")
local held=t.live
offset=t.scroll:GetVerticalScrollRange()-4
COMBAT=true
deliver(final(11,8))
assert(#WowCompanionAgentDB.log==8 and t.live==held)
COMBAT=false
AFTER()
assert(not t.live and held.head.released and #WowCompanionAgentDB.log==8)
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
    want = "12 then 12 high, nothing under it moved"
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
    print("transcript live: fixed rows, heartbeat, anchored handoff, combat, mouse and controller targets passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
