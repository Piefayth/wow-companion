local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
window.messages = t
WC.WindowStore.SetBuilt(window)
WC.WindowStore.SetWindowBuilder(function() return window end)
WC.Companion.window = function() return window end
WC.Companion.built = function() return window end
WC.Companion.engineLabel = function() return "Claude" end
HEARD = true
WC.Jobs.Mail({{kind="job",slot="",job=99,state="hearing"}})
WC.Jobs.Refresh()
assert(t.pending>0 and t.extra==0)
stepMotion(.05)
assert(t.extra>0 and t.extra<t.pending and not t.empty:IsShown() and t.seam:IsShown() and t.shade.point[5]==-t.scroller:VisualHeight() and t.seam.point[5]==-t.scroller:VisualHeight())
stepMotion(.15)
assert(t.extra==t.pending)
WC.Jobs.Mail({{kind="job",slot="",job=99,state="cancelled"}})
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
WC.Jobs.Mail({{kind="job",slot="",job=JOB,state="running",lead=JOB,attempt=1}})
local began = time()
time = function() return began+30 end
look("unheard")
HEARD = true
WC.Jobs.Refresh()
look("heard")
HEARD = false
WC.Jobs.Refresh()
look("unheard")
local live = t.live
WC.Jobs.Mail({{kind="job",slot="",job=JOB,state="failed"}})
said[#said + 1] = "ended unheard: " .. live.line.fs:GetText()
-- a command only the companion reads is drawn only while it is heard (Strip.lua)
local function command()
	local told
	WC.Strip.Post({kind="compact",slot=""}, function(read) told = read end)
	local drawn = DRAWN[#DRAWN] and WC.Wire.Value(DRAWN[#DRAWN])
	if drawn then assert(drawn.slot=="") end
	DRAWN = {}
	return ("drawn %s, told %s"):format(tostring(drawn and drawn.kind), tostring(told))
end
said[#said + 1] = "command unheard: " .. command()
HEARD = true
said[#said + 1] = "command heard: " .. command()
return table.concat(said, "\n")
