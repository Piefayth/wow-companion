LOGIN()
local t = WC.Transcript.newTranscript(CreateFrame("Frame", nil, UIParent))
ENTER_COMBAT()
CHECK_PARENTED = true
assert(not pcall(CreateFrame, "Frame", nil, UIParent) and PARENTED_IN_COMBAT == 1)
local reply = {
	"# A heading", "## A smaller one", "Some **bold**, `code` and ![x](icon:spell:8921) inline.",
	"", "- a bullet with [Moonfire](spell:8921) and [Thunderfury](item:19019)",
	"  - nested, [a quest](quest:123)", "1. numbered", "> a quote", "> with [Moonfire](spell:8921)",
	">", "---", "```", "code | line", "```", "![shot](shot:name:200x100)", "plain words",
}
local function conversation()
	t:Add({who="you", text="show me [Moonfire](spell:8921)", job=7})
	local live = t:AddLive("Claude", "reading")
	t:SetLive(live, "Reading", "working", ("e|"):rep(100))
	t:Batch(true)
	t:Add({who="you", text="a later queued turn", job=8})
	t:EndLive(live, "done", true)
	t:Batch(false)
	for i, line in ipairs(reply) do t:Add({who="claude", text=line, continued=i > 1}) end
	t:Add({who="game", text="slot 5 now spell Moonfire (was nothing)"})
	t:Add({who="error", text="nothing heard"})
	t:EndLive(t:AddLive("Claude", "working"), "cancelled", false)
end
conversation()
t:Clear()
t:Hold(true)
conversation()
conversation()
t:Hold(false)
t:Layout()
for i = 1, 4 do TICK(0.05, true) end
assert(PARENTED_IN_COMBAT == 1, "transcript created a parented frame in combat")
