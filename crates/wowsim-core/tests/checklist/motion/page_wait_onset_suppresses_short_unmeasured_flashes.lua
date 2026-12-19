local bar = WC.Style.Progress(UIParent)
bar:Hide()
local now, ended = 10.0, 0
local oldGetTime = GetTime
GetTime = function() return now end
local w = WC.PageWait(bar, function() ended = ended + 1 end)
local ownerA, ownerB = { id = "a" }, { id = "b" }

-- Unmeasured wait finishing within 150ms never shows the bar or triggers fade-out.
assert(w:Update(ownerA, 0, 0, "Reading records", 1, 1, true, false))
assert(w:Active() and not w:Shown() and not bar:IsShown())
now = 10.05
assert(w:Update(ownerA, 0, 0, "Reading records", 1, 1, true, false))
assert(not w:Shown() and not bar:IsShown())
now = 10.08
assert(not w:Update(ownerA, nil, 0, nil, nil, nil, true, false))
assert(not w:Active() and not w:Shown() and not bar:IsShown() and not bar.ending and ended == 0)

-- Unmeasured wait persisting >= 150ms shows the bar and fades out on completion.
now = 20.0
w:Update(ownerA, 0, 0, "Reading records", 1, 1, true, false)
assert(not bar:IsShown())
now = 20.16
w:Update(ownerA, 0, 0, "Reading records", 1, 1, true, false)
assert(w:Shown() and bar:IsShown())
-- Switching to a new owner whose wait is sub-onset hides the old bar immediately.
now = 20.20
w:Update(ownerB, 0, 0, "Reading records", 1, 1, true, false)
assert(not w:Shown() and not bar:IsShown())
now = 20.24
w:Update(ownerB, nil, 0, nil, nil, nil, true, false)
assert(not bar:IsShown() and not bar.ending)

-- Measured wait (total > 0) shows immediately on frame 0.
now = 30.0
w:Update(ownerA, 3, 10, "Reading", 1, 1, true, true)
assert(w:Shown() and bar:IsShown())
GetTime = oldGetTime
