local UI, P, FX = WowCompanionCompendium.BookUI, C.BookPlaces, C.BookIndex
local origOf = C.BookListModel.of
local boomCalls = 0
C.BookListModel.of = function(...)
    for _ = 1, 5 do coroutine.yield("frame") end
    boomCalls = boomCalls + 1
    error("injected model failure")
end
FX.resetPostings()
UI.push(P.list("zone", 1451, "Silithus"))
assert(UI.reader.state() == "Reading records", tostring(UI.reader.state()))
local sawWaitBar = false
for _ = 1, 200 do
    TICK(0.1, true)
    if UI.wait:Shown() then sawWaitBar = true end
    if UI.model and UI.model.failed then break end
end
assert(sawWaitBar, "expected Reading records wait bar to become visible before failure")
assert(UI.model and UI.model.failed, "expected model failure fallback")
for _ = 1, 120 do
    TICK(0.05, true)
    if not UI.wait:Active() and not UI.wait:Shown() and not UI.reader.state() then break end
end
C.BookListModel.of = origOf
assert(boomCalls == 1, "expected single failure with no retry loop, got " .. boomCalls)
assert(not UI.reader.state(), "expected cleared loader state, got " .. tostring(UI.reader.state()))
assert(not UI.waiting, "expected UI.waiting false after failure")
assert(not UI.wait:Active(), "expected UI.wait inactive after failure")
assert(not UI.wait:Shown(), "expected UI.wait hidden after failure")

local d=Diagnostics()
assert(not d.errors[1],d.errors[1])
assert(#d.problems==1,d.problems[1])
local msg=d.problems[1]
assert(msg:find("Compendium calculation failed",1,true),msg)
local _,last=msg:find("injected model failure",1,true)
assert(last and msg:find("Harvest_Checklist/",last+1,true),msg)
