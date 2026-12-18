local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
t:Add({who="you", text="what is in my bags", job=1})
local live = t:AddLive("Claude", "0s  reading")
local below = t.height
t:SetLive(live, "Reading", "Claude", ("A paragraph.\n\n"):rep(100))
assert(t.height == below, "the first draft jumped before its first frame")
stepMotion(0.04)
assert(t.height > below and live.line.fs:GetText()=="Reading")
local fs = live.body.fs
assert(fs:GetAlpha() < 1)
t.content:Hide()
assert(fs:GetAlpha()==1 and not t.motion:IsActive() and not t.content:GetScript("OnUpdate"))
t.content:Show()
t:SetLive(live, "", "Claude", "replacement")
assert(fs:GetAlpha()<1)
t:Clear()
assert(fs:GetAlpha()==1 and not t.motion:IsActive() and not t.content:GetScript("OnUpdate") and not next(t.fades.active))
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
assert(entry.text==original, "source must keep original UTF-8")
return "grew"
