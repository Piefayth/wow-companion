"""Background work's one runner (Core's Background.lua): a job that throws is stopped and says so,
never left out silently (python -I tools/test_background.py; needs `pip install lupa`).

The Compendium's job, the journal's read and the walking maps' tiles became WC.Background jobs
(2026-12-05), and the runner then dropped a job that threw with only the game's error handler told:
the work stopped with nothing on the page saying so. Here the real Background.lua: a job that throws
is a problem (WC.Problem) naming where it was made and its error, it is run no more until its owner
adds it again, the other jobs go on in the same frame, and a fight runs none.
WC.First: a page's draw at the start of the next frame, once however often asked, in a fight too, what
it takes counted against the frame's slice (a slice and a whole shelf's draw stacked: 7.7 to 9 ms).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

SETUP = r"""
CLOCK, FIGHT = 0, false
debugprofilestop = function() CLOCK = CLOCK + 0.1 return CLOCK end
InCombatLockdown = function() return FIGHT end
local frame = { shown = true }
function frame:Hide() self.shown = false end
function frame:Show() self.shown = true end
function frame:SetScript(_, fn) self.update = fn end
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
WC.Background(function(stop) while debugprofilestop() < stop do sliced = sliced + 1 end return false end)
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
return out
"""


def main():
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
    if r.fought != 0 or r.afterFight != 1:
        fails.append(f"a fight ran {r.fought} jobs, after it {r.afterFight}")
    for f in fails:
        print("FAIL", f)
    print("background: a job that throws is stopped and said: " + ("ok" if not fails else f"{len(fails)} problems"))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
