local problems = {}
WC = { Problem = function(text) problems[#problems + 1] = text end }
Startup()
CLOCK, FIGHT = 0, false
debugprofilestop = function() CLOCK = CLOCK + 0.1 return CLOCK end
InCombatLockdown = function() return FIGHT end
debugstack = function() error("scheduling took a stack trace") end

-- Reload an idle runner, then resume a suspended job with and without pending input.
Background()
local runner = WC.Kept("Background").runner
local function frame() if runner:IsShown() then runner:GetScript("OnUpdate")(runner) end end
Background()
local ran = 0
WC.Background(function() ran = ran + 1 return true end)
for _ = 1, 3 do frame() end
assert(ran == 1)
local function resume(withInput, hideBefore)
	local K = WC.Kept("Background")
	local STEP = 0
	local NODE = { key = "suspended" }
	function NODE.step()
		STEP = STEP + 1
		if STEP == 1 then
			NODE.frame = WC.WorkStats.frames
			return false
		end
		return true
	end
	-- Reload between the first step and the deferred continuation.
	WC.Schedule(NODE, 2)
	runner:GetScript("OnUpdate")(runner)
	assert(STEP == 1 and NODE.queue == K.ready[2], "step 1 must run and re-queue")
	K.ready[2].head, K.ready[2].tail = nil, nil
	NODE.prev, NODE.next, NODE.queue = nil, nil, K.deferred
	K.deferred.head, K.deferred.tail = NODE, NODE
	K.input = withInput or nil
	if hideBefore then runner:Hide() end
	Background()
	assert(runner:IsShown(), "re-run with deferred job must keep/wake the runner")
	assert(runner:IsEventRegistered("GLOBAL_MOUSE_DOWN") and runner:IsEventRegistered("GLOBAL_MOUSE_UP"),
		"re-run with deferred background job must watch mouse events")
	for _ = 1, 5 do
		if runner:IsShown() then runner:GetScript("OnUpdate")(runner) end
	end
	assert(STEP == 2, "deferred job stayed at step " .. tostring(STEP))
	assert(not runner:IsShown(), "runner did not sleep after deferred job finished")
	assert(not runner:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not runner:IsEventRegistered("GLOBAL_MOUSE_UP"),
		"mouse watch stayed registered after deferred job finished")
end
for _,input in ipairs({false,true}) do
	resume(input,false)
	resume(input,true)
end

local good, bad = 0, 0
local function goodJob(stop) good = good + 1 return good >= 3 end
local function badJob(stop) bad = bad + 1 error("the shape had no edge") end
WC.Background(badJob, "shape")
WC.Background(goodJob)
frame()
assert(#problems == 1 and problems[1]:find("Background work stopped (shape)", 1, true))
assert(problems[1]:find("runner.lua", 1, true) and problems[1]:find("the shape had no edge", 1, true))
assert(bad == 1 and good >= 1)
frame() frame() frame()
assert(bad == 1 and good >= 3 and not runner:IsShown())
-- its owner adds it again: it runs again
WC.Background(badJob, "shape")
frame()
assert(bad == 2)
-- a fight runs none
FIGHT = true
local fought = 0
WC.Background(function() fought = fought + 1 return true end)
frame() frame()
assert(fought == 0)
FIGHT = false
frame()
assert(fought == 1)
-- First: once however often asked, before the frame's jobs, in a fight too; its time the slice's
local drew, sliced = 0, 0
local function draw() drew = drew + 1 for _ = 1, 25 do debugprofilestop() end end -- 2.5 ms
WC.Background(function(stop) while debugprofilestop() < stop do sliced = sliced + 1 end return SLICED end)
WC.First(draw) WC.First(draw)
local before = CLOCK
frame()
assert(drew == 1 and CLOCK - before <= WC.SLICE + 1)
FIGHT = true
WC.First(draw)
frame()
assert(drew == 2)
FIGHT = false
-- a draw asked every frame, each longer than the slice, with a job waiting: they take turns
SLICED = true
for _ = 1, 3 do frame() end
local worked, drawn, frames, worst = 0, 0, 100, 0
local retire
local function long() drawn = drawn + 1 for _ = 1, 40 do debugprofilestop() end end -- 4 ms
local function job(stop)
	if retire then return true end
	local did = false
	while debugprofilestop() < stop do did = true end
	if did then worked = worked + 1 end
	return false
end
local counts = {}
WC.Background(job, "measured", nil, nil, counts)
FIGHT = true
frame()
FIGHT = false
for _ = 1, frames do
	WC.First(long)
	local t = CLOCK
	frame()
	worst = math.max(worst, CLOCK - t)
end
assert(counts.ran == worked and counts.combat == 1)
local missed = 0
for k, n in pairs(counts) do if k ~= "ran" and k ~= "combat" then missed = missed + n end end
assert(missed == frames - worked and missed > 0)
assert(worked >= 50 and drawn >= 50 and worst <= 4 + WC.SLICE)
-- The ordinary cursor survives an urgent request, duplicate registration and
-- a throwing foreground callback. Combat pauses both queues.
local seq = {}
local function urgent(stop) seq[#seq+1]="direction"; CLOCK=stop; return true end
WC.Background(urgent,nil,true)
WC.Background(urgent)
WC.Background(function() error("bad direction") end,nil,true)
local before=worked
FIGHT=true; frame(); FIGHT=false
assert(#seq==0 and worked==before)
frame(); assert(#seq==1 and worked==before and WC.SLICE==3)
frame(); assert(#seq==1 and worked==before+1 and problems[#problems]:match("bad direction"))
retire=true; frame()
-- Urgent work starts first but leaves the ordinary queue its reserved turn.
local order, stop = {}, false
local function lateJob(s) order[#order+1]="urgent"; CLOCK = s; return stop end
local function steadyJob() order[#order+1]="ordinary"; return stop end
WC.Background(steadyJob)
WC.Background(lateJob)
WC.Background(lateJob, nil, true)
frame(); frame()
assert(table.concat(order,",")=="urgent,ordinary,urgent,ordinary",table.concat(order,","))
WC.Background(lateJob)
order={}
frame(); frame()
assert(table.concat(order,",")=="urgent,ordinary,urgent",table.concat(order,","))
stop = true
frame(); frame()
-- A burst yields background tiers (jobs, urgent, ready[1..3]) for one update, even if combat
-- would allow them, while foreground draws (K.first, ready[0]) still run immediately.
local steps, frames = {}, WC.WorkStats.frames
local function log(key) return function() steps[#steps+1] = key; return true end end
WC.Input()
WC.Background(log("regular"), nil, false, true)
WC.Background(log("urgent"), nil, true, true)
WC.Schedule({key="bg1",step=log("bg1"),combat=true}, 1)
WC.Schedule({key="bg3",step=log("bg3"),combat=true}, 3)
WC.Schedule({key="fg0",step=log("fg0"),combat=true}, 0)
WC.First(log("draw"))
WC.Input()
FIGHT=true
frame()
assert(table.concat(steps,",") == "draw,fg0" and WC.WorkStats.frames == frames+1 and runner:IsShown(), table.concat(steps,","))
frame()
assert(#steps == 6 and WC.WorkStats.frames == frames+2)
-- Pure background yield without foreground draws skips frame() completely.
-- Global mouse events are watched only while background work is queued.
local bgSteps, bgFrames = {}, WC.WorkStats.frames
assert(not runner:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not runner:IsEventRegistered("GLOBAL_MOUSE_UP"))
WC.Background(function() bgSteps[#bgSteps+1] = "bg"; return true end, nil, false, true)
assert(runner:IsEventRegistered("GLOBAL_MOUSE_DOWN") and runner:IsEventRegistered("GLOBAL_MOUSE_UP"))
runner:GetScript("OnEvent")(runner, "GLOBAL_MOUSE_DOWN", "LeftButton")
frame()
assert(#bgSteps == 0 and WC.WorkStats.frames == bgFrames and runner:IsShown())
frame()
assert(#bgSteps == 1 and WC.WorkStats.frames == bgFrames+1)
assert(not runner:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not runner:IsEventRegistered("GLOBAL_MOUSE_UP"))
FIGHT=false
-- Held repeats dispatch ahead of the slice and yield background for one update,
-- then alternate with background turns so continuous input never starves any queue.
local repeats = 0
local holdLog, holdCounts = {}, {}
local function holdTag(key) return function() holdLog[#holdLog+1] = key; return true end end
local function repeatKey()
	repeats = repeats+1
	WC.Input()
end
local function previous() error("previous control still repeating") end
WC.RepeatInput(previous, true)
WC.RepeatInput(repeatKey, true)
WC.RepeatInput(previous, false)
WC.First(holdTag("draw"))
WC.Schedule({key="t0",step=holdTag("t0")}, 0)
WC.Schedule({key="t1",step=holdTag("t1")}, 1)
WC.Schedule({key="t2",step=holdTag("t2")}, 2)
WC.Schedule({key="t3",step=holdTag("t3")}, 3)
WC.Background(holdTag("urgent"), nil, true)
WC.Background(holdTag("ordinary"), "ordinary", nil, nil, holdCounts)
frame()
assert(repeats == 1 and table.concat(holdLog,",") == "draw,t0" and holdCounts.input == 1, table.concat(holdLog,","))
frame()
assert(repeats == 2 and #holdLog == 7 and holdCounts.ran == 1, table.concat(holdLog,","))
assert(not runner:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not runner:IsEventRegistered("GLOBAL_MOUSE_UP"))
-- Multi-frame background work still finishes during a continuous hold without releasing.
local turns, multiCounts = 0, {}
WC.Background(function() turns = turns + 1; return turns >= 5 end, "multi", nil, nil, multiCounts)
for _ = 1, 10 do frame() end
assert(turns == 5 and multiCounts.ran == 5 and multiCounts.input == 5, tostring(turns))
assert(not runner:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not runner:IsEventRegistered("GLOBAL_MOUSE_UP"))
-- Holding with no queued work does not advance the scheduler frame counter.
local idleFrames = WC.WorkStats.frames
frame(); frame()
assert(WC.WorkStats.frames == idleFrames and runner:IsShown())
WC.RepeatInput(repeatKey, false)
assert(not runner:IsShown())
WC.Input()
assert(not runner:IsShown())
frame()
WC.Background(log("later"))
frame()
assert(steps[7] == "later")
-- WC.Scheduled reflects queue membership and tier; unscheduling clears it until re-scheduled.
local probe = {key="probe", step=function() return true end}
assert(not WC.Scheduled(probe))
WC.Schedule(probe, 2)
assert(runner:IsShown() and WC.Scheduled(probe) and WC.Scheduled(probe, 2) and not WC.Scheduled(probe, 0))
WC.Schedule(probe, nil)
assert(not WC.Scheduled(probe, 2))
WC.Schedule(probe, 2)
assert(runner:IsShown() and WC.Scheduled(probe, 2))
frame()
assert(not WC.Scheduled(probe) and not runner:IsShown())
-- The open page's work is never held behind background work: in every update with no input its
-- draw runs first, then its ready[0] work, before urgent, ordinary or ready[1..3] work starts; urgent
-- and ordinary still get their floor each update; ready[1..3] (the zone's prewarm) waits for the page.
local seen, pageLeft, bgDone = {}, 30, false
local function mark(key) seen[#seen + 1] = key end
local page = {key="page", step=function() mark("page"); pageLeft = pageLeft - 1; return pageLeft <= 0 end}
local warm = {key="warm", step=function() mark("warm"); return true end}
local function urgentJob(stop) mark("urgent"); CLOCK = stop; return bgDone end
local function ordinaryJob(stop) mark("ordinary"); CLOCK = stop; return bgDone end
WC.Background(ordinaryJob)
WC.Background(urgentJob, nil, true)
WC.Schedule(warm, 3)
WC.Schedule(page, 0)
local updates, warmAt = 0
while pageLeft > 0 do
	seen = {}
	WC.First(function() mark("draw") end)
	frame()
	updates = updates + 1
	local order = table.concat(seen, ",")
	assert(updates < 50, "the page's work never finished")
	assert(seen[1] == "draw" and seen[2] == "page", order)
	for _, k in ipairs(seen) do if k == "warm" then warmAt = updates end end
	assert(order:find("urgent") and order:find("ordinary"), "background got no floor: " .. order)
	assert(not warmAt or pageLeft <= 0, "ready[3] ran while the page had work: " .. order)
end
assert(updates > 1)
seen = {}
frame()
for _, k in ipairs(seen) do if k == "warm" then warmAt = updates + 1 end end
assert(warmAt, "ready[3] never ran after the page finished")
bgDone = true
for _ = 1, 3 do frame() end
assert(not runner:IsShown())
