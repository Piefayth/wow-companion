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
