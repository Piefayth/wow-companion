do
-- Prewarm path under forced yields: zone change + Services/zone warmer + park/resume.
S.wake()
untilDone(function() return S.warmedMap == 1451 and S.during and S.during.warmed end)
local M = WowCompanionCompendium.BookMap
if M and M.pinWarm and M.pinWarm.specs then
    untilDone(function() return M.pinWarm.idx > #M.pinWarm.specs end)
end
end
do
function UnitPosition() return -6863.2,725,45.66211,1 end
function GetUnitSpeed() return 0,7,0,4.72 end
Harvest.Height = function(cb) cb(45.66211,.1) return true end
local nav = WC.Use("nav")
local goal = {world={c=1,x=-6858.8,y=755.1}}
assert(nav.aim(1451,52,39,"Inn",goal)=="accepted")
untilDone(function()
    local a,mode,angle=WC.Arrow.Display()
    return mode=="route" and angle
end)
nav.release()
local E = WC.Errands
for i=1,2 do
    local id = assert(E.Add{text="Stop "..i,plan="Tour",step=i,everyone=true,
        place={map=1451,x=52,y=39},done={have={item=8170,count=100}}})
    E.Get(id).place.world = {c=1,x=-6858.8,y=755.1-i}
    E.Resolve(E.Get(id))
end
assert(E.Route("Tour",true))
untilDone(function() return E.RouteRecord("Tour") end)
end
do
local mv = WC.MapView(UIParent)
local a = {mw=100,mh=100,fill={{1,1,2,2,3,3}},outline={{1,1,2,1,2,2,1,2}}}
assert(mv:Draw({map=1451,areas={a}},240,160))
untilDone(function() return mv:StepLay(math.huge) end)
local prev = C.LoadLog.pendingClaimZones
local info = C.Game.MapInfo
C.Game.MapInfo = function() end
S.projectMap(-101,{})
C.Game.MapInfo = info
assert(C.LoadLog.pendingClaimZones == prev+1)
C.BookFormat.wideMap[-101] = false
S.retryZones()
untilDone(function() return C.LoadLog.pendingClaimZones==prev end)
-- Store.read inside a coroutine must not wrap in pcall (Lua 5.1 C-call boundary).
local readCo = coroutine.create(function()
    return S.read(WowCompanionCompendium.BookReader(), function()
        coroutine.yield("ok")
        return 42
    end)
end)
local rok, rv = coroutine.resume(readCo)
assert(rok and rv == "ok", tostring(rv))
rok, rv = coroutine.resume(readCo)
assert(rok and rv == 42, tostring(rv))
C.journal.tx.restored = true
local me = C.BookFormat.me()
S.book.taxis = S.book.taxis or {}
S.book.travel = S.book.travel or {}
S.book.recipes = S.book.recipes or {}
S.book.crafts = S.book.crafts or {}
S.book.taxis[1451] = { [me] = { t = 100, rows = { { node = 1, x = 500, y = 500, known = true } } } }
S.book.travel[me] = { count = 1 }
S.book.travel[me .. ":0"] = { { kind = "flight", from = { map = 1451, x = 500, y = 500 }, to = { map = 1454, x = 400, y = 400 } } }
S.book.recipes[me] = { [2329] = true }
S.book.crafts[2329] = { [me] = { n = 1, line = 171, lo = 1, hi = 5, places = {} } }
CompendiumProfessions.Recipes[2329] = CompendiumProfessions.Recipes[2329] or { "Elixir of Lion's Strength", { 8170, 1 }, { 8170, 1 } }
local P = C.BookPlaces
local FX = C.BookIndex
-- Cold posting lookups inside a paced coroutine must never cross a metamethod boundary.
FX.resetPostings()
assert(not FX.cachedPosting("byMap")
    and not FX.cachedPosting("byQuest") and not FX.cachedPosting("services"))
local coldCo = coroutine.create(function()
    C.Checkpoint.Slice(S.pace)
    local m = FX.forMap(1451)
    local it = S.observations(8170)
    local q = FX.forQuest(1)
    local sv = FX.forService("vendor")
    C.Checkpoint.Slice(nil)
    return m, it, q, sv
end)
local coldYields = 0
while true do
    S.setSliceEnd(0)
    local ok, r1 = coroutine.resume(coldCo)
    assert(ok, tostring(r1))
    if coroutine.status(coldCo) == "dead" then
        assert(r1 and #r1 > 0, "expected Silithus posting entries")
        break
    end
    coldYields = coldYields + 1
    assert(coldYields < 10000, "cold posting coroutine never finished")
end
assert(coldYields > 0, "expected forced yields inside cold FX.for* lookups")
local W = WowCompanionCompendium
local w = S.mount(nil, W.BookList.stage)
for _, place in ipairs({
    P.home(),
    P.list("zone", 1451, "Silithus"),
    P.list("zone", 1454, "Orgrimmar"),
    P.list("zone", "none", "Unplaced"),
    P.list("recipes", nil, "Professions"),
    P.thing("item:8170"),
    P.thing("recipe:2329"),
    P.spells(),
}) do
    FX.resetPostings()
    collectgarbage("collect")
    C.BookListModel.prepare({place=place, filter="all"}, nil, w)
    untilDone(function()
        local model = S.jobs["model:"..tostring(w)]
        if model then WC.Step(model, math.huge) end
        if w.spell and S.jobs[w.spell.slot] then WC.Step(S.jobs[w.spell.slot], math.huge) end
        return not model and (not w.spell or not S.jobs[w.spell.slot])
    end)
end
-- Cold-cache Home -> Silithus through the real BookTab UI.
WC.Window.Show()
WC.Pages.ShowTab("Compendium")
local UI = W.BookUI
FX.resetPostings()
collectgarbage("collect")
UI.push(P.list("zone", 1451, "Silithus"))
untilDone(function()
    return not S.pending("model:"..tostring(UI.reader)) and UI.model and not UI.model.pendingModel
end)
assert(not UI.model.failed, tostring(UI.model.failed))
assert(#W.BookList.items() > 0, "expected Silithus rows")
UI.pop()
local query = {}
C.BookIndex.search("leather",query)
for i=1,10000 do if S.searchWork(query)==true then break end end
assert(query.query=="leather",tostring(query.query))
local j = C.journal
C.Sources.HasGround = function() return true end
C.Sources.Reach = function()
    local pending = true
    return {got={},Step=function()
        if pending then pending=false return false end
        return true
    end}
end
C.Sources.Ground = function() return nil end
C.Walk(1454)
untilDone(function() return j.readTiles(math.huge) end)
j.changes[1] = {full=true}
untilDone(function() return j.readTiles(math.huge) end)
end
