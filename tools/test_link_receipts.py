"""Play mailbox-first, live-first and repeated deliveries through Link's dispatcher."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame

link = Path(luagame.ROOT, "addon/WowCompanion_Link/Link.lua").read_text(encoding="utf-8")
dispatch = link[link.index("-- One message,"):link.index("-- The inbox, read through")]
from wowsim import window as sim_window
from wowsim.security import sandbox_runtime
from wowsim.window import AGENT_GAME, JOBS_GAME

addon = Path(luagame.ROOT, "addon")
agent = addon / "WowCompanion_Agent"
luagame.runtime().execute("""
local slotCount, nextSlot, BELLS, due, RELOAD_AT = 1, 1, 1, 1, 1
local attempts, reports = 0, {}
WC={Link={PromptReload=function() attempts=attempts+1 error("panel failed") end}}
local function say(message) reports[#reports+1]=message end
local function report(key,value) say(key .. value) end
""" + link[link.index("-- Running low on slots"):link.index("local function receive")] + """
askReload()
askReload()
assert(attempts==1 and #reports==2)
assert(reports[1]:find("panel failed") and reports[2]:find("reload soon"))
""")

lua = sim_window.window([JOBS_GAME, AGENT_GAME, """
handlers, errors = {}, {}
WC.Problem=function(text) errors[#errors+1]=text end
WC.Link.Handle=function(k,fn) handlers[k]=fn end
WC.Perf.Call=function(_,fn,...) return pcall(fn,...) end
local send=WC.Send
WC.Send=function(...)
    local ok,err=pcall(send,...)
    if not ok then errors[#errors+1]=err end
end
""" + "WC.ChatTab = { PublishSlots = function() end }\n"] + [(agent / f"{name}.lua").read_text(encoding="utf-8")
        for name in ("JobsModel", "Jobs", "Steps", "Agent")])
for name in ("Catalog", "Wire", "Strip"):
    lua.execute((addon / f"WowCompanion_Link/{name}.lua").read_text(encoding="utf-8"))
lua.execute(r"""
local audit = function() end
local function report(label,err) errors[#errors+1]=err end
local current
""" + dispatch + r"""
WC.Link.Current=function() return current end
WC.Link.As=function(slot,fn,...) current=slot fn(...) current=nil end
local queued, attempts = nil, {}
WC.Sandbox={Busy=function() return queued==nil end,Queue=function(fn) queued=fn end}
WC.Chat={Line=function(text)
    attempts[#attempts+1]=current
    PAGE={title=text}
    if text=="fail" then error("step failed") end
end}
local t=WC.Companion.window().messages
t.scroll.IsVisible=function() return true end
local db, model=WowCompanionAgentDB, WC.Jobs.Model()
local line={kind="line",who="claude",slot="",n=1,job=1,text="one\ntwo\nthree"}
model:Mail({{kind="job",job=1,state="answered",slot=""}})
-- the panel is its own held value; a step stands in for a reply's actions
PAGE={title="draft"}
local act={kind="act",slot="",of=1,steps={{kind="chat",text="done"}}}
local label=WC.Conversations.Agent
WC.Conversations.Agent=function() error("preparation") end
dispatch(line,"Mail.write","write")
assert(#errors==1 and errors[1]:find("preparation") and not db.log and not next(db.lines))
assert(model:Ended(1) and PAGE.title=="draft" and not queued)
WC.Conversations.Agent=label
local add=t.Add
t.Add=function()
    assert(#db.log==3 and db.lines[""]==1 and model:Ended(1) and db.jobModel.jobs[1].state=="answered")
    error("first paint")
end
dispatch(line,"Mail.write","write")
dispatch(act,"Mail.write","action")
t.Add=add
dispatch(line,"Mail.write","retry")
dispatch(act,"Mail.write","duplicate")
assert(#errors==2 and errors[2]:find("first paint"))
assert(#db.log==3 and db.log[1].text=="one" and db.log[2].text=="two" and db.log[3].text=="three")
assert(queued and PAGE.title=="draft" and #attempts==0)
WowCompanion_SetConversation("other")
queued(function() end)
assert(PAGE.title=="done" and #attempts==1 and attempts[1]=="")
WowCompanion_SetConversation("")
local replayed = {}
for i = 2, #t.rows do replayed[#replayed + 1] = t.rows[i].fs:GetText() end
assert(t.rows[1].header and table.concat(replayed, "\n") == line.text and not t.live and not t.batching)
COMBAT=true
dispatch({kind="line",who="claude",slot="",n=2,text="before switch"},"Mail.write","write")
WowCompanion_SetConversation("other")
COMBAT=false
AFTER()
assert(#t.rows==0)
for _,n in ipairs({2,1,2}) do
    local mail={kind="line",who="claude",slot="other",n=n,text="message "..n}
    dispatch(mail,"Mail.lines","mailbox")
    if #db.log==5 then assert(db.lines.other==0 and db.lines.above.other[2]) end
    dispatch(mail,"Mail.write","live")
    local action={kind="act",slot="other",of=n,steps={{kind="chat",text=n==1 and "fail" or "ok"}}}
    dispatch(action,"Mail.write","live")
    dispatch(mail,"Mail.write","live retry")
    dispatch(action,"Mail.write","retry")
end
assert(#db.log==6 and db.lines.other==2 and not db.lines.above.other)
assert(#attempts==3 and attempts[2]=="other" and attempts[3]=="other" and #errors==3)
assert(errors[3]:find("step failed"))
for size=299,301 do
    local text=("x\n"):rep(size-1).."last"
    dispatch({kind="line",slot="large",job=33,n=size-298,who="you",text=text},"Mail.write","large")
    local count=0
    for _,e in ipairs(db.log) do
        if e.slot=="large" then
            count=count+1
            assert((count==1 and not e.continued and e.job==33) or (count>1 and e.continued))
        end
    end
    assert(count==math.min(300,size))
end
WowCompanion_SetConversation("large")
assert(t.rows[1].job==33 and #t.rows==301 and t.rows[301].fs:GetText():find("truncated"))
-- Cross the compaction boundary in the active view, with a second slot
-- between turns. The retained prefix must agree on replay.
WowCompanion_SetConversation("trim")
local function lines(slot,n,size)
    dispatch({kind="line",slot=slot,n=n,who="you",job=n,text=("a\n"):rep(size-1).."end"},"Mail.write","trim")
end
lines("trim",1,125)
lines("other",3,1)
lines("trim",2,175)
lines("trim",3,1)
local function retained()
    local turns={}
    for _,row in ipairs(t.rows) do
        if row.header then turns[#turns+1]={job=row.job, lines=0}
        elseif #turns > 0 then turns[#turns].lines = turns[#turns].lines + 1 end
    end
    assert(t.rows[1].entry.who=="summary" and #turns==2)
    assert(turns[1].job==2 and turns[1].lines==175 and turns[2].job==3 and turns[2].lines==1)
end
retained()
WowCompanion_SetConversation("other")
WowCompanion_SetConversation("trim")
retained()
for i=1,9 do lines("slot"..i,1,299) end
assert(#db.log==8*299 and db.log[1].slot=="slot2" and not db.log[1].continued)
assert(#t.rows==0 and #errors==3)
-- A held cancel of the running job freezes its conversation's panel at the press
WowCompanion_SetConversation("frz")
local heard, clock = HEARD, 0
HEARD, GetTime = true, function() return clock end
local call=WC.Perf.Call
WC.Perf.Call=function(name,fn,...)
    if name=="Link strip draw" then DRAWN[#DRAWN+1]=(...) return true end
    return call(name,fn,...)
end
model:Mail({{kind="job",job=60,state="running",slot="frz",lead=60,attempt=1}})
WC.Jobs.CancelPress(true)
clock = clock + 1
WC.Jobs.CancelPress(false)
assert(FROZEN.frz==60, "the cancel froze the panel")
local msg=WC.Wire.Value(DRAWN[1])
assert(msg.attempt==1 and msg.kind=="cancel" and msg.slot=="frz" and msg.job==60)
local cancel=assert(msg.key)
dispatch({kind="receipt",key=cancel},"Mail.write","receipt")
model:Mail({{kind="job",job=60,state="cancelled",slot="frz"},
            {kind="job",job=61,state="queued",slot="frz"}})
DRAWN={}
model:SendNow(61)
local msg=WC.Wire.Value(DRAWN[1])
assert(msg.attempt==1 and msg.kind=="now" and msg.slot=="frz" and msg.job==61)
local key=assert(msg.key)
dispatch({kind="receipt",key=key},"Mail.write","receipt")
clock=clock+5
model:Tick()
assert(#DRAWN==1 and model:Job(61).sending,"a received Send now stays pending without retries")

HEARD = heard
""")

lua = sandbox_runtime()
for name in ("Catalog", "Wire"):
    lua.execute((addon / f"WowCompanion_Link/{name}.lua").read_text(encoding="utf-8"))
lua.execute(r"""
local handlers, current = {}, nil
local function audit() end
local function report(_, reason) error(reason) end
WC.Perf = {Call=function(_,fn,...) return pcall(fn,...) end}
WC.Link.Handle = function(kind,fn) handlers[kind]=fn end
local strip = {Post=function(msg) result=msg end}
WC.Problem = error
""" + link[link.index("local questions = {}"):link.index("-- The inbox, read through")] + r"""
questions.lua = WC.Link.lua
receive = dispatch
""")
lua.execute((agent / "Steps.lua").read_text(encoding="utf-8"))
lua.execute(r"""
WowCompanion_DiskModules = {rev=5, code={Example="COUNT=1"}}
WC.Sandbox.loadModules()
local function edit(n, name, rev, remove)
    local step = {kind="module",name=name,rev=rev}
    if remove then step.remove=true else step.code="COUNT=COUNT+1" end
    local act = {kind="act",slot="",of=n,steps={step}}
    assert(not WC.Wire.Check(act,"Mail.lines"))
    assert(receive(act,"Mail.write","edit"))
end
edit(1,"Example",5)
edit(2,"Removed",4)
assert(COUNT==1)
edit(3,"Example",8)
edit(4,"Example",7)
edit(5,"Other",6)
assert(COUNT==3)
edit(6,"Example",10,true)
edit(7,"Example",9)
assert(COUNT==3)
local read = {kind="ask",key="17",lua='LATER=function() WCAnswer(true, "done") end'}
assert(receive(read,"Mail.write","read"))
assert(receive({kind="ask",key="18",lua='WCAnswer(true, "now")'},"Mail.write","read"))
assert(result.kind=="answer" and result.key=="18" and result.ok and result.text=="now")
LATER()
assert(result.kind=="answer" and result.key=="17" and result.ok and result.text=="done")
""")

lua = luagame.runtime()
lua.execute("""
handlers, events, rows = {}, {}, {}
local function noop() end
local frame = setmetatable({}, {__index=function() return noop end})
function CreateFrame() return frame end
function frame:CreateTexture() return frame end
function frame:CreateFontString() return setmetatable({SetText=noop},{__index=frame}) end
function frame:SetScript(k,v) self[k]=v end
function frame:GetText() return rawget(self,"text") or "" end
function frame:SetText(t) self.text=t self:OnTextChanged() end
function strtrim(s) return s:match("^%s*(.-)%s*$") end
function time() return 10 end
function GetPhysicalScreenSize() return 1024,768 end
C_Timer = { NewTimer=function(_,fn) timeout=fn return {Cancel=noop} end,
            After=function(_,fn) confirm=fn end }
actual = {feedback="beep"}
WC = {Link={SetStrip=function(api) strip=api end, Handle=function(k,h) handlers[k]=h end, Unheard=noop, Settings=function() return actual end,
    Loads=function() return WowCompanionLinkDB and WowCompanionLinkDB.loads or 0 end},
    Perf={Call=function(_,fn,...) return pcall(fn,...) end}, Kept=function() return {} end,
    Module=function() return {On=function(_,k,f)
        local prev=events[k]
        events[k]=function(...) if prev then prev(...) end f(...) end
    end} end,
    SettingsPage={Add=function(r) rows[r.key]=r end}, Say=function(text) said=text end, Problem=noop,
    Send=function(event,...) if events[event] then events[event](...) end end,
    Style={FONT={},BRONZE={},DIM={},CLEAR=1}, Transcript={PAD_X=1}, ChildFrame=CreateFrame,
    Conversations={Wire=function(s) return s end,Label=function(s) return s end,list={}}}
""")
lua.execute((addon / "WowCompanion/Background.lua").read_text(encoding="utf-8"))
for name in ("Catalog", "Wire", "Strip", "Conversations", "CompanionSettings"):
    lua.execute((addon / f"WowCompanion_Link/{name}.lua").read_text(encoding="utf-8"))
lua.execute(link[link.index("function handlers.notice"):link.index("-- dev_load >>>")])
chat = (addon / "WowCompanion_Agent/ChatTab.lua").read_text(encoding="utf-8")
lua.execute(chat[chat.index("local function editor(slot)"):chat.index("local function writingSurface")] + """
local function safely(_,fn,...) fn(...) end
local function report(_,err) error(err) end
""" + link[link.index("local held, releases"):link.index("local streaming, mismatch")] + """
local function project(claim, job, slot)
    snapshot({jobs={{kind="job",state="queued",slot=slot,claim=claim,job=job}}})
end
local function receipt(key, refused, field, answer)
    local msg = {kind="receipt",key=key,refused=refused,field=field,answer=answer}
    assert(WC.Wire.Check(msg,"Mail.write"))
    handlers.receipt(msg)
end
assert(not WC.Wire.Check({kind="receipt"},"Mail.write"))
local command, key = WC.Strip.Post
function WC.Strip.Post(...) key=command(...) return key end
local b=editor("l1")
b:SetText("question")
b:OnEnterPressed()
local first=key
receipt(key)
assert(b:GetText()=="question")
b:OnEnterPressed()
assert(key==first)
receipt(key,"refused")
assert(said:find("refused"))
assert(b:GetText()=="question")
b:OnEnterPressed()
assert(key==first)
timeout()
assert(b:GetText()=="question")
b:OnEnterPressed()
assert(key==first)
project(key,31,"l1")
assert(b:GetText()=="")
b:SetText("question")
b:OnEnterPressed()
assert(key~=first)
project(first,31,"l1")
assert(b:GetText()=="question")
timeout()
project(key,32,"l1")
assert(b:GetText()=="")
b:SetText("another")
b:OnEnterPressed()
b:SetText("replacement")
project(key,33,"l1")
assert(b:GetText()=="replacement")
local compact=command({kind="compact",slot=""})
receipt(compact,"failed")
local confirmed = 0
assert(command({kind="compact",slot=""},function(ok,entry)
    assert(ok and entry.job==34 and entry.slot=="")
    confirmed=confirmed+1
end)==compact)
project(compact,34,"")
receipt(compact)
project(compact,34,"")
assert(confirmed==1)
local received=0
WC.Strip.Post({kind="answer",key="17",text="done",ok=true})
local fresh=command({kind="fresh",slot=""},function(ok) assert(ok) received=received+1 end)
handlers.notice({text="still working"})
receipt(first)
receipt(fresh)
assert(received==0)
receipt("17")
receipt(fresh)
receipt(fresh)
assert(received==1)
local created
WC.Module("test"):On("COMPANION_ANSWER",function(answer) created=answer.created end)
WC.Conversations.Edit("new","c1")
receipt(key,nil,nil,{created="c1"})
assert(created=="c1")
WC.Conversations.Edit("archive","c1")
receipt(key,"busy","tab_archive")
assert(said=="busy")
local row=rows.feedback
row.set("rumble")
local old=key
receipt(key,nil,nil,{})
confirm()
assert(row.get()=="rumble" and row.text():find("unconfirmed"))
row.set("both")
receipt(old,"late","feedback")
assert(row.get()=="both" and row.text():find("Applying"))
receipt(key,"refused","feedback")
assert(row.get()=="both" and row.text():find("refused") and row.text():find("beep"))
row.set("both")
receipt(key,nil,nil,{})
events.COMPANION_HEARD(false)
assert(row.get()=="both" and row.text():find("Disconnected"))
actual.feedback="both"
events.COMPANION_STATUS({settings=actual})
assert(not row.text():find("Disconnected"))
-- an edit that changes nothing: its answer ends "Applying" at once, since the held
-- status, already showing the value, will not be sent again (review 2026-12-16, #6)
row.set("rumble")
receipt(key,"refused","feedback")
assert(row.text():find("refused"))
row.set("both")
assert(row.text():find("Applying"))
receipt(key,nil,nil,{})
assert(not row.text():find("Applying") and not row.text():find("unconfirmed") and row.get()=="both")
""")
print("Link receipts, retries, draft revisions and settings application passed")
