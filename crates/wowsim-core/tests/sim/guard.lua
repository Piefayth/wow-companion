local C = HarvestChecklist
local S = C.BookStore
local active = setmetatable({}, {__mode="k"})
local slice, read = C.Checkpoint.Slice, S.read
C.Checkpoint.Slice = function(pause)
    active[coroutine.running()] = pause
    slice(pause)
end
S.read = function(...)
    assert(not active[coroutine.running()], "protected model read")
    return read(...)
end
local call = WC.Perf.Call
WC.Perf.Call = function(label,...)
    assert(not active[coroutine.running()], "protected call in model: "..label)
    return call(label,...)
end
