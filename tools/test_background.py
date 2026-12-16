"""Background work's one runner (Core's Background.lua): a job that throws is stopped and says so,
never left out silently (python -I tools/guard.py tools/test_background.py; needs `pip install lupa`).

The Compendium's job, the journal's read and the walking maps' tiles became WC.Background jobs
(2026-12-05), and the runner then dropped a job that threw with only the game's error handler told:
the work stopped with nothing on the page saying so. Here the real Background.lua: a job that throws
is a problem (WC.Problem) naming where it was made and its error, it is run no more until its owner
adds it again, the other jobs go on in the same frame, and a fight runs none.
WC.First: a page's draw at the start of the next frame, once however often asked, in a fight too, what
it takes counted against the frame's slice (a slice and a whole shelf's draw stacked: 7.7 to 9 ms);
a page asked to draw every frame, each draw longer than the slice, never stops the jobs: the two take
turns, the jobs a whole slice every other frame and the draws the frames between.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

SETUP = r"""
debug = nil -- the WoW client does not ship the desktop debug library
CLOCK, FIGHT = 0, false
debugprofilestop = function() CLOCK = CLOCK + 0.1 return CLOCK end
InCombatLockdown = function() return FIGHT end
local frame = { shown = true, events = {} }
function frame:Hide() self.shown = false end
function frame:Show() self.shown = true end
function frame:IsShown() return self.shown end
function frame:RegisterEvent(e) self.events[e] = true end
function frame:UnregisterEvent(e) self.events[e] = nil end
function frame:SetScript(k, fn) if k == "OnUpdate" then self.update = fn elseif k == "OnEvent" then self.onEvent = fn end end
CreateFrame = function() RUNNER = frame return frame end
PROBLEMS = {}
WC = { Problem = function(text) PROBLEMS[#PROBLEMS + 1] = text end }
"""

CHECK = r"""
local out = {}
local good, bad = 0, 0
local function goodJob(stop) good = good + 1 return good >= 3 end
local function badJob(stop) bad = bad + 1 error("the shape had no edge") end
WC.Background(badJob)
WC.Background(goodJob)
local function frame() if RUNNER.shown then RUNNER.update(RUNNER) end end
frame()
out.problems = #PROBLEMS
out.text = PROBLEMS[1] or ""
out.badRuns = bad
out.goodAfterBad = good -- the good job ran in the frame the bad one threw
frame() frame() frame()
out.badRunsLater = bad
out.goodDone = good
out.idle = not RUNNER.shown
-- its owner adds it again: it runs again
WC.Background(badJob)
frame()
out.badAgain = bad
-- a fight runs none
FIGHT = true
local fought = 0
WC.Background(function() fought = fought + 1 return true end)
frame() frame()
out.fought = fought
FIGHT = false
frame()
out.afterFight = fought
-- First: once however often asked, before the frame's jobs, in a fight too; its time the slice's
local drew, sliced = 0, 0
local function draw() drew = drew + 1 for _ = 1, 25 do debugprofilestop() end end -- 2.5 ms
WC.Background(function(stop) while debugprofilestop() < stop do sliced = sliced + 1 end return SLICED end)
WC.First(draw) WC.First(draw)
local before = CLOCK
frame()
out.drewOnce = drew
out.frameMs = CLOCK - before
FIGHT = true
WC.First(draw)
frame()
out.drewInFight = drew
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
WC.Background(job, counts)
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
out.turnsWorked, out.turnsDrawn, out.turnsWorst = worked, drawn, worst
-- The ordinary cursor survives an urgent request, duplicate registration and
-- a throwing foreground callback. Both queues still obey the combat gate.
local seq = {}
local function urgent(stop) seq[#seq+1]="direction"; CLOCK=stop; return true end
WC.Background(urgent,nil,true)
WC.Background(urgent)
WC.Background(function() error("bad direction") end,nil,true)
local before=worked
FIGHT=true; frame(); FIGHT=false
assert(#seq==0 and worked==before)
frame(); assert(#seq==1 and worked==before and WC.SLICE==3)
frame(); assert(#seq==1 and worked==before+1 and PROBLEMS[#PROBLEMS]:match("bad direction"))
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
assert(table.concat(steps,",") == "draw,fg0" and WC.WorkStats.frames == frames+1 and RUNNER.shown, table.concat(steps,","))
frame()
assert(#steps == 6 and WC.WorkStats.frames == frames+2)
-- Pure background yield without foreground draws skips frame() completely.
-- Global mouse events are watched only while background work is queued.
local bgSteps, bgFrames = {}, WC.WorkStats.frames
assert(not RUNNER.events.GLOBAL_MOUSE_DOWN and not RUNNER.events.GLOBAL_MOUSE_UP)
WC.Background(function() bgSteps[#bgSteps+1] = "bg"; return true end, nil, false, true)
assert(RUNNER.events.GLOBAL_MOUSE_DOWN and RUNNER.events.GLOBAL_MOUSE_UP)
RUNNER.onEvent(RUNNER, "GLOBAL_MOUSE_DOWN", "LeftButton")
frame()
assert(#bgSteps == 0 and WC.WorkStats.frames == bgFrames and RUNNER.shown)
frame()
assert(#bgSteps == 1 and WC.WorkStats.frames == bgFrames+1)
assert(not RUNNER.events.GLOBAL_MOUSE_DOWN and not RUNNER.events.GLOBAL_MOUSE_UP)
FIGHT=false
-- Repeats dispatch ahead of the slice, including on consecutive frames.
local repeats = 0
local function repeatKey()
	repeats = repeats+1
	WC.Input()
	if repeats == 2 then WC.RepeatInput(repeatKey, false) end
end
local function previous() error("previous control still repeating") end
WC.RepeatInput(previous, true)
WC.RepeatInput(repeatKey, true)
WC.RepeatInput(previous, false)
WC.Background(log("resumed"))
frame(); frame()
assert(repeats == 2 and #steps == 6)
frame()
assert(steps[7] == "resumed" and not RUNNER.shown)
WC.Input()
assert(not RUNNER.shown)
frame()
WC.Background(log("later"))
frame()
assert(steps[8] == "later")
return out
"""


REPLAY = r"""
-- A runner kept from an earlier copy of this file, idle and hidden, as any earlier copy left it
local K = WC.Kept("Background")
K.runner = CreateFrame("Frame")
K.runner:Hide()
"""

REPLAYED = r"""
local ran = 0
WC.Background(function() ran = ran + 1 return true end)
for _ = 1, 3 do if RUNNER.shown then RUNNER.update(RUNNER) end end
return ran
"""


def second_run():
    # dev-load runs the file again over the runner an earlier copy kept: work queued after must run
    lua = luagame.runtime()
    lua.execute(SETUP)
    lua.execute(REPLAY)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion", "Background.lua"), encoding="utf-8").read())
    return lua.execute(REPLAYED)


def main():
    ran = second_run()
    lua = luagame.runtime()
    lua.execute(SETUP)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion", "Background.lua"), encoding="utf-8").read())
    r = lua.execute(CHECK)
    fails = []
    if r.problems != 1:
        fails.append(f"a job that threw made {r.problems} problems, not one")
    if "Background work stopped" not in r.text or "the shape had no edge" not in r.text or "Background" not in r.text.split(":")[0]:
        fails.append(f"the problem does not say the work stopped, where and why: {r.text!r}")
    if "<python>" not in r.text and ".lua" not in r.text:
        fails.append(f"the problem does not name where the job was made: {r.text!r}")
    if r.goodAfterBad < 1:
        fails.append("the other job did not run in the frame the throwing one stopped")
    if r.badRunsLater != r.badRuns:
        fails.append(f"a stopped job ran {r.badRunsLater - r.badRuns} times more without being added again")
    if r.goodDone < 3 or not r.idle:
        fails.append(f"the other job did not finish ({r.goodDone} turns) or the runner did not sleep")
    if r.badAgain != r.badRuns + 1:
        fails.append("a stopped job added again by its owner did not run again")
    if r.drewOnce != 1:
        fails.append(f"a draw asked twice ran {r.drewOnce} times")
    if r.frameMs > lua.globals().WC.SLICE + 1:
        fails.append(f"a draw and the frame's slice took {r.frameMs:.1f} ms together, past the slice")
    if r.drewInFight != 2:
        fails.append("a draw asked in a fight did not run")
    if r.turnsWorked < 50 or r.turnsDrawn < 50:
        fails.append(f"a draw every frame and a job: the job worked {r.turnsWorked} of 100 frames, the draw ran {r.turnsDrawn}")
    if r.turnsWorst > 4 + lua.globals().WC.SLICE:
        fails.append(f"a frame took {r.turnsWorst:.1f} ms: a draw and a whole slice stacked")
    if r.fought != 0 or r.afterFight != 1:
        fails.append(f"a fight ran {r.fought} jobs, after it {r.afterFight}")
    if ran != 1:
        fails.append(f"after a second run over a kept idle runner, a queued job ran {ran} times, not once")
    for f in fails:
        print("FAIL", f)
    print("background: a job that throws is stopped and said: " + ("ok" if not fails else f"{len(fails)} problems"))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
