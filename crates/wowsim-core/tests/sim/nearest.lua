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
local function settleNearest()
    debug.getregistry().settle.run({
        dt = 1 / 60,
        limit = 120,
        step = function(_, d)
            TICK(d, true)
            redraw()
        end,
        pending = debug.getregistry().settle.pending,
        state = function()
            local r = LM.nearestAll().inn
            local a = S.answers["claim:npc:999999:" .. map]
            return table.concat({
                tostring(r and r.finding),
                tostring(r and r.best and r.best.e and r.best.e.npc),
                tostring(a and a.rev),
            }, ":")
        end,
    })
end
settleNearest()
assert(LM.nearestAll().inn.best and LM.nearestAll().inn.best.e == inn)
inn.positionRev = 2
collectgarbage("collect")
settleNearest()
local a = S.answers["claim:npc:999999:" .. map]
assert(a and a.rev == 2)
