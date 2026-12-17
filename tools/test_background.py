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
The open page's work (its draws, then ready[0]) runs first in every update: background work (urgent,
ordinary, ready[1..3]) starts only after it, urgent and ordinary keeping a floor of the slice.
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
function frame:UnregisterAllEvents() self.events = {} end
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
WC.Background(badJob, "shape")
WC.Background(goodJob)
local function frame() if RUNNER.shown then RUNNER.update(RUNNER) end end
frame()
out.problems = #PROBLEMS
out.text = PROBLEMS[1] or ""
assert(out.text:find("(shape)", 1, true))
out.badRuns = bad
out.goodAfterBad = good -- the good job ran in the frame the bad one threw
frame() frame() frame()
out.badRunsLater = bad
out.goodDone = good
out.idle = not RUNNER.shown
-- its owner adds it again: it runs again
WC.Background(badJob, "shape")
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
assert(not RUNNER.events.GLOBAL_MOUSE_DOWN and not RUNNER.events.GLOBAL_MOUSE_UP)
-- Multi-frame background work still finishes during a continuous hold without releasing.
local turns, multiCounts = 0, {}
WC.Background(function() turns = turns + 1; return turns >= 5 end, "multi", nil, nil, multiCounts)
for _ = 1, 10 do frame() end
assert(turns == 5 and multiCounts.ran == 5 and multiCounts.input == 5, tostring(turns))
assert(not RUNNER.events.GLOBAL_MOUSE_DOWN and not RUNNER.events.GLOBAL_MOUSE_UP)
-- Holding with no queued work does not advance the scheduler frame counter.
local idleFrames = WC.WorkStats.frames
frame(); frame()
assert(WC.WorkStats.frames == idleFrames and RUNNER.shown)
WC.RepeatInput(repeatKey, false)
assert(not RUNNER.shown)
WC.Input()
assert(not RUNNER.shown)
frame()
WC.Background(log("later"))
frame()
assert(steps[7] == "later")
-- WC.Scheduled reflects queue membership and tier; unscheduling clears it until re-scheduled.
local probe = {key="probe", step=function() return true end}
assert(not WC.Scheduled(probe))
WC.Schedule(probe, 2)
assert(RUNNER.shown and WC.Scheduled(probe) and WC.Scheduled(probe, 2) and not WC.Scheduled(probe, 0))
WC.Schedule(probe, nil)
assert(not WC.Scheduled(probe, 2))
WC.Schedule(probe, 2)
assert(RUNNER.shown and WC.Scheduled(probe, 2))
frame()
assert(not WC.Scheduled(probe) and not RUNNER.shown)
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
assert(not RUNNER.shown)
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


def reload_suspended():
    # Finding 4: a suspended tier-2 continuation parked in K.deferred (by an earlier copy, with or
    # without pending input, runner shown or hidden) must survive a re-run of Background.lua,
    # finish, and let the runner sleep.
    bg_src = open(os.path.join(ROOT, "addon", "WowCompanion", "Background.lua"), encoding="utf-8").read()
    for with_input in (False, True):
        for hide_before in (False, True):
            lua = luagame.runtime()
            lua.execute(SETUP)
            lua.execute(bg_src)
            lua.execute(r"""
                local withInput, hideBefore = ...
                local K = WC.Kept("Background")
                STEP = 0
                NODE = { key = "suspended" }
                function NODE.step()
                    STEP = STEP + 1
                    if STEP == 1 then
                        NODE.frame = WC.WorkStats.frames
                        return false
                    end
                    return true
                end
                -- Step 1 runs via WC.Schedule, then park in K.deferred as b03f3db4/cf337f65 left it.
                WC.Schedule(NODE, 2)
                RUNNER.update(RUNNER)
                assert(STEP == 1 and NODE.queue == K.ready[2], "step 1 must run and re-queue")
                K.ready[2].head, K.ready[2].tail = nil, nil
                NODE.prev, NODE.next, NODE.queue = nil, nil, K.deferred
                K.deferred.head, K.deferred.tail = NODE, NODE
                K.input = withInput or nil
                if hideBefore then RUNNER:Hide() end
            """, with_input, hide_before)
            lua.execute(bg_src)
            lua.execute(r"""
                assert(RUNNER.shown, "re-run with deferred job must keep/wake the runner")
                assert(RUNNER.events.GLOBAL_MOUSE_DOWN and RUNNER.events.GLOBAL_MOUSE_UP,
                    "re-run with deferred background job must watch mouse events")
                for _ = 1, 5 do
                    if RUNNER.shown then RUNNER.update(RUNNER) end
                end
                assert(STEP == 2, "deferred job stayed at step " .. tostring(STEP))
                assert(not RUNNER.shown, "runner did not sleep after deferred job finished")
                assert(not RUNNER.events.GLOBAL_MOUSE_DOWN and not RUNNER.events.GLOBAL_MOUSE_UP,
                    "mouse watch stayed registered after deferred job finished")
            """)


def reload_hold_and_mouse():
    # Finding 5: reloading Background.lua and WindowKeys.lua during a held direction must replace
    # the repeat callback from actual held state (not a stale shadow flag) and leave no stale
    # idle callback, runner wake, or predecessor Window/Mouse listener after release.
    startup_src = open(os.path.join(ROOT, "addon", "WowCompanion", "Startup.lua"), encoding="utf-8").read()
    bg_src = open(os.path.join(ROOT, "addon", "WowCompanion", "Background.lua"), encoding="utf-8").read()
    wk_src = open(os.path.join(ROOT, "addon", "WowCompanion_Window", "WindowKeys.lua"), encoding="utf-8").read()
    lua = luagame.runtime()
    lua.execute(r"""
        debug = nil
        CLOCK = 0
        GetTimePreciseSec = function() return CLOCK end
        debugprofilestop = function() CLOCK = CLOCK + 0.01 return CLOCK end
        InCombatLockdown = function() return false end
        UIParent = {}
        ALL_FRAMES = {}
        local FM = {}
        FM.__index = FM
        function FM:Hide() self.shown = false end
        function FM:Show() self.shown = true end
        function FM:IsShown() return self.shown end
        function FM:IsVisible() return self.shown end
        function FM:RegisterEvent(e) self.events[e] = true end
        function FM:UnregisterEvent(e) self.events[e] = nil end
        function FM:UnregisterAllEvents() self.events = {} end
        function FM:IsEventRegistered(e) return self.events[e] == true end
        function FM:SetScript(k, fn) self.scripts[k] = fn end
        function FM:GetScript(k) return self.scripts[k] end
        function FM:HookScript(k, fn)
            local prev = self.scripts[k]
            self.scripts[k] = function(...) if prev then prev(...) end return fn(...) end
        end
        function FM:RegisterForClicks() end
        function FM:SetAttribute(k, v) self.attrs[k] = v end
        function FM:GetAttribute(k) return self.attrs[k] end
        function FM:SetAlpha(a) self.alpha = a end
        function FM:GetAlpha() return self.alpha or 1 end
        function CreateFrame(kind, name)
            local f = setmetatable({ kind = kind, name = name, shown = true, events = {}, scripts = {}, attrs = {} }, FM)
            ALL_FRAMES[#ALL_FRAMES + 1] = f
            if name then _G[name] = f end
            return f
        end
        ClearOverrideBindings = function() end
        SetOverrideBindingClick = function() end
        GetBindingAction = function() return "" end
        SecureHandlerSetFrameRef = function() end
        SecureHandlerWrapScript = function() end
        RegisterStateDriver = function() end
        C_Texture = { GetAtlasInfo = function() return nil end }
        SCROLLS = 0
        local page = { pad = { scroll = function() SCROLLS = SCROLLS + 1 end } }
        WIN = CreateFrame("Frame", "WowCompanionLog")
        WIN.attrs.tab = "Chat"
        WIN.pages = { Chat = page }
        WC = {
            Problem = function(t) error(t) end,
            Perf = { Wrap = function(_, fn) return fn end },
            Mouse = function() return false end,
            IsFocused = function(f) return f == WIN end,
            PanelShown = function() return true end,
            InCombat = function() return false end,
            AfterCombat = function(fn) fn() end,
            Module = function() return { On = function() end } end,
            WindowStore = {
                Built = function() return WIN end,
                Window = function() return WIN end,
                Panel = function() return nil end,
                PanelProvider = function() return nil end,
            },
            FocusArt = { Sync = function() end },
            AimCursor = function() end,
            Motion = {
                Group = function(_, _)
                    return {
                        Track = function(_, o)
                            local v = o.value or 1
                            return { Get = function() return v end, Target = function() return v end, To = function(_, x) v = x end }
                        end,
                        OnCommit = function() end,
                        Flush = function() end,
                    }
                end,
            },
        }
    """)
    lua.execute(startup_src)
    lua.execute(bg_src)
    lua.execute(wk_src)
    lua.execute(r"""
        assert(WC.Kept("Frames")["Window/Mouse"] == nil, "fresh boot must not create Window/Mouse frame")
        -- Simulate predecessor state (b03f3db4 + cf337f65) mid-hold: K.scrolling=1, no K.repeating,
        -- old repeat callback in Background, old Window/Mouse listener, and old K.keys updater.
        local bgK = WC.Kept("Background")
        local wkK = WC.Kept("Window/Keys")
        local oldRepeatRan = 0
        bgK.repeatInput = function() oldRepeatRan = oldRepeatRan + 1 end
        bgK.runner:Show()
        wkK.scrolling = 1
        wkK.focusedRoot = WIN
        local oldMouse = WC.KeptEvents("Window/Mouse", {"GLOBAL_MOUSE_DOWN", "GLOBAL_MOUSE_UP"}, function() end)
        assert(oldMouse:IsEventRegistered("GLOBAL_MOUSE_DOWN"))
        wkK.keys = CreateFrame("Frame")
        wkK.keys:RegisterEvent("UPDATE_BINDINGS")
        wkK.keys:SetScript("OnUpdate", function() end)
        OLD_MOUSE = oldMouse
        OLD_KEYS = wkK.keys
        OLD_REPEAT_COUNT = function() return oldRepeatRan end
    """)
    # Re-execute head Background.lua and WindowKeys.lua in load order during the hold.
    lua.execute(bg_src)
    lua.execute(wk_src)
    lua.execute(r"""
        local bgK = WC.Kept("Background")
        assert(bgK.runner:IsShown(), "runner must stay shown while hold continues across reload")
        bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
        assert(SCROLLS == 1 and OLD_REPEAT_COUNT() == 0,
            "new repeatHeld must take over on reload (scrolls=" .. SCROLLS .. ", old=" .. OLD_REPEAT_COUNT() .. ")")
        assert(not OLD_KEYS:IsShown() and not OLD_KEYS:IsEventRegistered("UPDATE_BINDINGS") and OLD_KEYS:GetScript("OnUpdate") == nil,
            "predecessor K.keys frame must be retired on reload")
        -- Release Down.
        WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", false)
        assert(bgK.repeatInput == nil, "stale repeatInput remained after release")
        assert(not bgK.runner:IsShown(), "runner remained shown after release")
        assert(not OLD_MOUSE:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not OLD_MOUSE:IsEventRegistered("GLOBAL_MOUSE_UP"),
            "predecessor Window/Mouse stayed registered for mouse events")
        assert(OLD_MOUSE:GetScript("OnEvent") == nil, "predecessor Window/Mouse kept its OnEvent script")
        for _, f in ipairs(ALL_FRAMES) do
            assert(not f:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not f:IsEventRegistered("GLOBAL_MOUSE_UP"),
                "stale global mouse listener remained registered after release")
        end
        -- A button release whose press already acted and queued background work must not yield that work.
        local ran = 0
        WIN.pages.Chat.pad.crossDown = function()
            WC.Background(function() ran = ran + 1; return true end)
        end
        WCWinCross:GetScript("PreClick")(WCWinCross, "LeftButton", true)
        WCWinCross:GetScript("PreClick")(WCWinCross, "LeftButton", false)
        bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
        assert(ran == 1, "dead Cross release yielded work newly scheduled by Cross down (ran=" .. ran .. ")")
        WIN.pages.Chat.pad.crossDown = nil
        WIN.pages.Chat.pad.move = function()
            WC.Background(function() ran = ran + 1; return true end)
        end
        WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", true)
        WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", false)
        bgK.runner.scripts.OnUpdate(bgK.runner, 0.016)
        assert(ran == 2, "dead Down release yielded work newly scheduled by Down press (ran=" .. ran .. ")")
        WIN.pages.Chat.pad.move = nil
    """)


def reload_bookstore_and_ownership():
    # Finding 6 + Queue ownership: re-running BookStore.lua alone must keep mounted visible
    # readers connected for Store.dirty and Store.wakeViewport, and Store.wakeViewport must
    # query Background through WC.Scheduled rather than reading task-node internals.
    startup_src = open(os.path.join(ROOT, "addon", "WowCompanion", "Startup.lua"), encoding="utf-8").read()
    bg_src = open(os.path.join(ROOT, "addon", "WowCompanion", "Background.lua"), encoding="utf-8").read()
    bs_src = open(os.path.join(ROOT, "addon", "Harvest_Checklist", "BookStore.lua"), encoding="utf-8").read()
    lua = luagame.runtime()
    lua.execute(r"""
        debug = nil
        CLOCK = 0
        GetTimePreciseSec = function() return CLOCK end
        GetTime = function() return CLOCK end
        debugprofilestop = function() CLOCK = CLOCK + 0.01 return CLOCK end
        InCombatLockdown = function() return false end
        wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
        local FM = {}
        FM.__index = FM
        function FM:Hide() self.shown = false end
        function FM:Show() self.shown = true end
        function FM:IsShown() return self.shown end
        function FM:RegisterEvent(e) self.events[e] = true end
        function FM:UnregisterEvent(e) self.events[e] = nil end
        function FM:UnregisterAllEvents() self.events = {} end
        function FM:SetScript(k, fn) self.scripts[k] = fn end
        function CreateFrame()
            return setmetatable({ shown = true, events = {}, scripts = {} }, FM)
        end
        C_Texture = { GetAtlasInfo = function() return nil end }
        WC = {
            Problem = function(t) error(t) end,
            Module = function() return { On = function() end } end,
            Use = function() return nil end,
        }
        HarvestChecklist = {
            Sources = { TravelWaits = function() return false end, LoadTravel = function() return false end, Resume = function() end },
            Book = { Facts = function() return { npcs = {}, objects = {}, quests = {} } end, TASKS = {}, RecordKinds = function() return {} end },
            Places = { Floor = function() end, Fetch = function() end, LooksKept = function() end, Packed = function() end, OnPassDirty = function() end, OnPlaceDirty = function() end },
            Game = { Resume = function() end },
            Grid = {},
            BookFormat = {
                keyOf = function() return "k" end, me = function() end, nameOf = function() return "" end,
                zoneName = function() return "" end, player = function() return nil end,
                getWants = function() return 0 end, setWants = function() end,
            },
            BookIndex = { subscribe = function() end, install = function() end, searching = function() return false end, asked = function() return false end },
            LoadLog = {},
            JournalLive = function() return false end,
            JournalHashing = function() return false end,
            JournalRestored = function() return false end,
            Ready = function() return true end,
            ReadPublished = function() return -1 end,
            ReadProgress = function() return 0, 0 end,
            OnRecord = function() end,
            OnNpcChanged = function() end,
            Kept = function() end,
            OnReset = function() end,
            OnSeen = function() end,
            Fused = { Packs = function() return 1, 1 end },
            Claims = { ItemSeen = function() return false end, Generation = function() return 1 end },
        }
    """)
    lua.execute(startup_src)
    lua.execute(bg_src)
    lua.execute(bs_src)
    lua.execute(r"""
        local Store = HarvestChecklist.BookStore
        Store.claims = { generation = 1, mine = 1, shipped = 1 }
        Store.claimsDone = true
        local runner = WC.Kept("Background").runner
        local fgRuns, workRuns, pendingCalls, needWork = 0, 0, 0, false
        Store.registerLoader("probeWork", {
            words = "Probe",
            pending = function() pendingCalls = pendingCalls + 1; return needWork end,
            progress = function() return 0, 0 end,
            work = function() workRuns = workRuns + 1; needWork = false; return true end,
        })
        READER = Store.mount(nil, nil, function() fgRuns = fgRuns + 1 end)
        READER.place = { place = { kind = "home" } }
        Store.dirty("list")
        assert(READER.revision == 1, "initial dirty must advance revision")
        -- Re-run BookStore.lua alone: mounted reader must remain connected.
        CHECK_AFTER_RELOAD = function()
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
            runner.scripts.OnUpdate(runner, 0.016)
            assert(workRuns == 1 and fgRuns == 1 and READER.revision == 3,
                ("viewport job did not service retained reader (work=%d, fg=%d, rev=%d)"):format(workRuns, fgRuns, READER.revision))
            -- Once completed (unscheduled), wakeViewport re-schedules on new pending work.
            local beforePending = pendingCalls
            needWork = true
            Store.wakeViewport()
            assert(scheduledCalls == 3 and pendingCalls == beforePending + 1 and runner:IsShown(),
                "wakeViewport must re-schedule via WC.Scheduled after completion")
            WC.Scheduled = realScheduled
        end
    """)
    lua.execute(bs_src)
    lua.execute("CHECK_AFTER_RELOAD()")


def main():
    ran = second_run()
    reload_suspended()
    reload_hold_and_mouse()
    reload_bookstore_and_ownership()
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
