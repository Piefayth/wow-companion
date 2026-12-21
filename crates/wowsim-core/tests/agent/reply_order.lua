local t = WC.Companion.window().messages
local s, offset, visible = t.scroll, 0, true
s:SetHeight(65)
s.GetVerticalScrollRange = function() return math.max(0,t.content:GetHeight()-s:GetHeight()) end
s.SetVerticalScroll = function(_,y) offset=y end
s.GetVerticalScroll = function() return offset end
s.IsVisible = function() return visible end
watchViewport(t)

local function job(slot,id,state,through,attempt,lead)
    WC.Send("JOBS",{{kind="job",slot=slot,job=id,state=state,through=through,
        lead=lead or id,attempt=attempt or 1}})
end
local function line(slot,id,n,text,through)
    LOG({kind="line",slot=slot,n=n,job=id,text=text,through=through,who=through and "claude" or "you"})
end
local function chunk(slot,id,revision,text,attempt,through)
    STREAM({kind="draft",slot=slot,lead=id,attempt=attempt or 1,round=0,
        revision=revision,text=text,omitted=false,through=through})
end
local function order(expected)
    local parts, last = {}, nil
    for _,r in ipairs(t.rows) do
        if r.header then
            local id = r.job or r.entry and r.entry.job or t.live.lead
            parts[#parts+1]=(r.you and "Q" or r.entry and "A" or "L")..id
        elseif r.part ~= "line" then
            parts[#parts+1] = r.fs:GetText()
        end
        if last then assert(r.y >= last.bottom-1e-6, "overlapping rows") end
        if r.part=="line" then assert(r.bottom >= r.y+r.fixed, "status overlaps next turn") end
        last = r
    end
    local actual=table.concat(parts," ")
    assert(actual==expected,actual.." expected "..expected)
end
local function settled(expected)
    stepMotion(.4)
    order(expected)
    assert(not t.edit and offset==s:GetVerticalScrollRange())
end

-- Both inputs arrive late, with descending job ids and identical text.
job("",90,"running",2)
job("",12,"running",2,1,90)
chunk("",90,1,"first")
line("",12,2,"same")
order("")
line("",90,1,"same")
local live = assert(t.live)
local q = "Q90 same Q12 same"
order(q.." L90 first")
settled(q.." L90 first")
job("",30,"queued")
line("",30,3,"later")
settled(q.." L90 first Q30 later")
local queued=t.rows[#t.rows-1]
assert(queued.status:find("queued"))
chunk("",90,2,"writing")
order(q.." L90 writing Q30 later")
assert(t.live==live and t.rows[#t.rows-1]==queued)
settled(q.." L90 writing Q30 later")

-- Switch while streaming. Same line numbers in another conversation
-- must neither displace this draft nor inherit it.
WowCompanion_SetConversation("l1")
line("l1",70,1,"other")
chunk("l1",70,1,"elsewhere")
order("Q70 other")
job("l1",70,"running",1)
chunk("",90,3,"ready")
chunk("l1",90,4,"wrong slot")
settled("Q70 other L70 elsewhere")
WowCompanion_SetConversation("")
order(q.." L90 ready Q30 later")
local later = t.rows[#t.rows-1]
offset = t.live.body.y + 1
local reading = offset
line("",90,4,"ready\nnow",2)
local answer = q.." A90 ready now Q30 later"
assert(offset==reading, "final handoff moved the reader")
offset=s:GetVerticalScrollRange()
settled(answer)
assert(not t.live and t.rows[#t.rows-1]==later)
job("",90,"answered")
job("",12,"answered")
line("",90,4,"ready\nnow",2)
chunk("",90,5,"too late")
order(answer)
WowCompanion_SetConversation("l1")
order("Q70 other L70 elsewhere")
job("l1",70,"answered")
line("l1",70,2,"done",1)
settled("Q70 other A70 done")
WowCompanion_SetConversation("")
order(answer)

-- Send now relaunches the leader with the next input. A subsequent
-- pickup includes exactly one more turn and leaves the rest queued.
job("",30,"running",4)
chunk("",30,1,"old")
job("",31,"queued")
line("",31,5,"again")
settled(answer.." L30 old Q31 again")
chunk("",30,1,"new",2)
order(answer.." L30 old Q31 again")
job("",30,"running",5,2)
job("",31,"running",5,2,30)
chunk("",30,2,"stale",1)
local group = answer.." Q31 again"
settled(group.." L30 new")
job("",32,"queued")
job("",33,"queued")
line("",33,7,"waiting")
line("",32,6,"picked")
settled(group.." L30 new Q32 picked Q33 waiting")
local current, waiting = t.live, t.rows[#t.rows-1]
local prior = waiting.y
job("",30,"running",6,2)
local picked = group.." Q32 picked L30 "
order(picked.."new Q33 waiting")
assert(t.live==current and waiting.y==prior)
chunk("",30,2,"com",2,6)
order(picked.."com Q33 waiting")
stepMotion(.05)
job("",30,"running",5,2)
chunk("",30,3,"combined",2,6)
order(picked.."combined Q33 waiting")
settled(picked.."combined Q33 waiting")
assert(t.live==current and t.rows[#t.rows-1]==waiting)
job("",30,"answered")
job("",31,"answered")
job("",32,"answered")
settled(picked.."combined Q33 waiting")
assert(t.live==current)
assert(not t.live.head.cancel, "terminal snapshot left a cancel on the draft")
prior=waiting.y
line("",30,8,"combined",6)
assert(t.rows[#t.rows-1]==waiting and waiting.y==prior, "final moved the queued turn")
local final = group.." Q32 picked A30 combined Q33 waiting"
order(final)
stepMotion(.06)
order(final)
settled(final)
WowCompanion_SetConversation("l1")
order("Q70 other A70 done")
WowCompanion_SetConversation("")
order(final)

-- Mailbox replay can see the final before its question and job snapshot.
WowCompanion_SetConversation("r1")
line("r1",55,2,"early",1)
job("r1",55,"running",1)
chunk("r1",55,1,"late")
order("")
line("r1",55,1,"trigger")
settled("Q55 trigger A55 early")
visible=false
job("r1",56,"running",3)
chunk("r1",56,1,"hidden")
line("r1",56,3,"another")
visible=true
TRIGGER(s,"OnShow")
order("Q55 trigger A55 early Q56 another L56 hidden")

-- Stream carries the same pickup position if it outruns both Mail and the input.
local held = t.live
chunk("r1",56,2,"together",1,4)
job("r1",56,"running",3)
order("Q55 trigger A55 early Q56 another L56 hidden")
line("r1",57,4,"more")
order("Q55 trigger A55 early Q56 another Q57 more L56 together")
job("r1",56,"running",4)
assert(t.live==held)
settled("Q55 trigger A55 early Q56 another Q57 more L56 together")

-- Both messages can already be painted when the launch arrives.
WowCompanion_SetConversation("r2")
line("r2",60,1,"one")
line("r2",61,2,"two")
job("r2",61,"queued")
settled("Q60 one Q61 two")
job("r2",60,"running",1)
chunk("r2",60,1,"draft")
local between="Q60 one L60 draft Q61 two"
order(between)
stepMotion(.06)
order(between)
settled(between)
local before=t.rows[#t.rows-1].y
job("r2",60,"answered")
line("r2",60,3,"final",1)
assert(t.rows[#t.rows-1].y==before, "queued turn jumped during handoff")
settled("Q60 one A60 final Q61 two")
