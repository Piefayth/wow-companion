local C = HarvestChecklist
local S = C.BookStore
C.Read()
for _ = 1, 100 do TICK(.05, true) if S.known() then break end end
assert(S.known())

-- Register a multi-window object claim (not an immediate single-point answer).
local origObj, origPresent = C.Claims.Object, C.Claims.Present
local claim = { points = { [MAP] = { { x = 400, y = 500 }, { x = 410, y = 510 } } } }
C.Claims.Object = function(id) return id == 999123 and claim or origObj(id) end
C.Claims.Present = function(c) return c == claim or origPresent(c) end

local reader = S.mount()
local function solve()
    local e = assert(S.entry("object", 999123))
    local p, pending = S.placeOf(e, MAP, reader)
    assert(pending and not p, "multi-window claim must start pending")
    S.sliceEnd = math.huge
    S.solve()
    p, pending = S.placeOf(e, MAP, reader)
    assert(not pending and p and p.source == "eg_window" and #p.spots >= 1)
end
solve()

-- Drop the weak catalogue entry via GC while the reader still retains the projection.
collectgarbage("collect")
collectgarbage("collect")
assert(S.catalogue.objects[999123] == nil, "weak catalogue entry should be collected")

-- Rebuilding the entry must find the retained projection immediately without re-solving.
local rebuilt = assert(S.entry("object", 999123))
local p2, pending2 = S.placeOf(rebuilt, MAP, reader)
assert(not pending2 and p2 and p2.source == "eg_window" and #p2.spots >= 1,
    "rebuilt entry must find its retained projection immediately")

reader.close()
C.Claims.Object, C.Claims.Present = origObj, origPresent
