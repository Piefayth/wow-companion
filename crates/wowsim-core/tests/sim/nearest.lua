local map, LM = 1451, C.BookListModel
local function snapshot(items)
    local settled = {}
    for _, row in ipairs(items) do
        if row.service and row.e then
            assert(row.right:find("yd"))
            settled[row.key] = row.name
        end
    end
    assert(settled["pick:inn"])
    return settled
end
local function compare(previous, items)
    local now = snapshot(items)
    for k, name in pairs(previous) do assert(now[k] == name, k) end
end
local services = {place=P.list("services", nil, "Services")}
local home, all = snapshot(R.items()), snapshot(LM.of(services).items)
local function redraw()
    W.BookRedraw()
    compare(home, R.items())
    compare(all, LM.of(services).items)
end
collectgarbage("collect")
redraw()
-- A second innkeeper needs an asynchronous multi-point solve.
local inn = C.Book.blank(999999)
inn.maps[map], inn.windows.binder = 1, true
inn.points = {[map]={{x=150,y=150},{x=170,y=180}}}
local entries = X.forMap(map)
entries[#entries+1] = inn
local r = LM.nearestAll().inn
assert(r.finding and r.near.e.npc == 15174 and not r.best)
collectgarbage("collect")
redraw()
for i=1,20 do
    TICK(1/60,true)
    redraw()
    if i==10 then
        assert(LM.nearestAll().inn.best.e == inn)
        inn.positionRev = 2
        collectgarbage("collect")
    end
end
assert(S.answers["claim:npc:999999:" .. map].rev == 2)
