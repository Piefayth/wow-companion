local C, S, M = HarvestChecklist, HarvestChecklist.BookStore, WowCompanionCompendium.BookMap
local origCombat = InCombatLockdown
local inFight = false
InCombatLockdown = function() return inFight end
BOOKPAGE:Show()
S.wake()
for i = 1, 500 do
    TICK(.05, true)
    if S.during and S.during.warmed then break end
end
assert(S.during and S.during.warmed, "expected current zone to prewarm")
-- Reset pin pool and re-trigger under combat: no pins may be created while fighting.
for i = #M.pins, 1, -1 do M.pins[i], M.shadows[i], M.pinMeta[i] = nil, nil, nil end
M.pinWarm.warmedFor = nil
inFight = true
for _, l in ipairs(S.zoneWarmListeners) do l.fn(S.warmedMap) end
local before = WC.WorkStats.frames
UNTIL(function() return WC.WorkStats.frames > before end, .05, 30, true, "combat scheduler turn")
assert(WC.Scheduled(M.pinWarm), "combat must keep the pin warm queued")
assert(#M.pins == 0, "pin prewarm must not run during combat, got " .. #M.pins)
-- Out of combat, background slices create all hidden pre-laid pins.
inFight = false
for i = 1, 200 do
    TICK(.05, true)
    if M.pinWarm.specs and M.pinWarm.idx > #M.pinWarm.specs then break end
end
assert(M.pinWarm.specs and #M.pinWarm.specs > 0, "expected warmed zone to have pin specs")
local totalPins = #M.pinWarm.specs
assert(#M.pins == totalPins, "expected all zone pins prewarmed: " .. #M.pins .. " vs " .. totalPins)
for i = 1, #M.pins do
    assert(not M.pins[i]:IsShown() and not M.shadows[i]:IsShown(), "prewarmed pin " .. i .. " must start hidden")
    assert(M.pinMeta[i] and M.pinMeta[i].laid and M.pinShown[i] == false, "prewarmed pin meta missing")
end
-- Interrupt mid-warm by hiding the page: warm must resume and finish on next OnShow without duplicating pins.
assert(totalPins >= 2, "expected at least 2 zone pins to test mid-warm interruption, got " .. totalPins)
for i = #M.pins, 1, -1 do M.pins[i], M.shadows[i], M.pinMeta[i] = nil, nil, nil end
M.pinWarm.warmedFor, M.pinWarm.specs, M.pinWarm.idx = nil, nil, 1
M.warmPins()
-- Advance exactly one pin by letting step hit its deadline after the first pin.
local origStop = debugprofilestop
local calls = 0
debugprofilestop = function()
    calls = calls + 1
    return calls == 1 and 0 or 1e12
end
local doneEarly = M.pinWarm.step(1)
debugprofilestop = origStop
assert(not doneEarly and #M.pins == 1, "expected exactly 1 pin before interruption, got " .. #M.pins)
BOOKPAGE:Hide()
assert(not WC.Scheduled(M.pinWarm), "hiding must cancel the pin warm")
SETTLE(.05, 200, true)
assert(#M.pins == 1 and M.pinWarm.warmedFor == nil,
    "interrupted pin warm should clear warmedFor without creating hidden pins, pins=" .. #M.pins)
BOOKPAGE:Show()
for i = 1, 200 do
    TICK(.05, true)
    if M.pinWarm.specs and M.pinWarm.idx > #M.pinWarm.specs then break end
end
assert(#M.pins == totalPins and M.pinWarm.warmedFor == S.warmedMap,
    "resumed pin warm did not reach exact pin count: " .. #M.pins .. " vs " .. totalPins)
-- Once pin warm completes, hiding and re-showing the page preserves warmedFor instead of re-scanning.
BOOKPAGE:Hide()
assert(M.pinWarm.warmedFor == S.warmedMap, "completed pin warm should stay cached across hide")
BOOKPAGE:Show()
assert(M.pinWarm.warmedFor == S.warmedMap and #M.pins == totalPins,
    "completed pin warm should stay cached across re-show")
InCombatLockdown = origCombat
