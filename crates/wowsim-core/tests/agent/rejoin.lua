local id = time()*1000
local job = {slot="", state="running", lead=id, attempt=1, since=id-30000}
WowCompanionAgentDB.jobModel = {jobs={[id]=job}}
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
window.messages = t
WC.WindowStore.SetBuilt(window)
WC.WindowStore.SetWindowBuilder(function() return window end)
WC.Companion.window = function() return window end
WC.Companion.built = WC.Companion.window
WC.Jobs.Refresh()
local live = t.live
assert(live.body.fs:GetText()=="" and not live.view and not live.toggle)
assert(live.line.fs:GetText():find(WC.Link.UNHEARD) and not live.head.cancel:IsEnabled())
HEARD=true
WC.Jobs.Mail({{kind="job",slot="",job=id,state="running",lead=id,attempt=1}})
assert(t.live==live and live.body.fs:GetText()=="" and not live.view)
WC.Jobs.Preview({kind="draft",slot="",lead=id,attempt=1,round=0,revision=5,text="new text",omitted=false})
assert(live.body.fs:GetText()=="new text")
WC.Jobs.Mail({{kind="job",slot="",job=id,state="running",lead=id,attempt=2}})
assert(live.body.fs:GetText()=="" and not live.toggle and not live.drawer)
local saved=WowCompanionAgentDB.jobModel.jobs[id]
assert(not saved.reply and not saved.details)
