local Store = HarvestChecklist.BookStore
local runner = WC.Kept("Background").runner
HarvestChecklist.Read()
for _ = 1,600 do
	if not runner:IsShown() then break end
	runner:GetScript("OnUpdate")(runner, 1/60)
end
assert(HarvestChecklist.Ready() and not runner:IsShown())
local fgRuns, workRuns, pendingCalls, needWork = 0, 0, 0, false
Store.registerLoader("probeWork", {
	words = "Probe",
	pending = function() pendingCalls = pendingCalls + 1; return needWork end,
	progress = function() return 0, 0 end,
	work = function() workRuns = workRuns + 1; needWork = false; return true end,
})
local READER = Store.mount(nil, nil, function() fgRuns = fgRuns + 1 end)
READER.place = { place = { kind = "home" } }
Store.dirty("list")
assert(READER.revision == 1)
BookStore()
local Store = HarvestChecklist.BookStore
Store.dirty("list")
assert(READER.revision == 2, "BookStore reload disconnected reader (rev=" .. READER.revision .. ")")
-- Instrument WC.Scheduled to verify BookStore queries Background's interface.
local realScheduled = WC.Scheduled
local scheduledCalls = 0
WC.Scheduled = function(n, tier)
	scheduledCalls = scheduledCalls + 1
	return realScheduled(n, tier)
end
needWork = true
pendingCalls = 0
Store.wakeViewport()
assert(scheduledCalls == 1, "Store.wakeViewport must query WC.Scheduled, not task-node internals")
assert(pendingCalls == 1, "Store.wakeViewport must check pending work when unscheduled")
assert(runner:IsShown(), "Store.wakeViewport must schedule viewport work for retained reader")
-- Calling wakeViewport again while scheduled must short-circuit via WC.Scheduled without re-scanning.
Store.wakeViewport()
assert(scheduledCalls == 2 and pendingCalls == 1,
	"scheduled viewport must short-circuit via WC.Scheduled (calls=" .. scheduledCalls .. ", pending=" .. pendingCalls .. ")")
runner:GetScript("OnUpdate")(runner, 0.016)
assert(workRuns == 1 and fgRuns == 1 and READER.revision == 3,
	("viewport job did not service retained reader (work=%d, fg=%d, rev=%d)"):format(workRuns, fgRuns, READER.revision))
-- Once completed (unscheduled), wakeViewport re-schedules on new pending work.
local beforePending = pendingCalls
needWork = true
Store.wakeViewport()
assert(scheduledCalls == 3 and pendingCalls == beforePending + 1 and runner:IsShown(),
	"wakeViewport must re-schedule via WC.Scheduled after completion")
WC.Scheduled = realScheduled
