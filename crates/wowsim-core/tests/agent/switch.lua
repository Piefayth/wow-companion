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
    TRIGGER(s,"OnSizeChanged")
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
