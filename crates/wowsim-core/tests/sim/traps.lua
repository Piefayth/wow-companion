local function pause() coroutine.yield() end
local function trap(fn)
    local before = #violations
    coroutine.resume(coroutine.create(fn))
    assert(#violations>before, "illegal yield went unobserved")
end
trap(function() for _ in pause do end end)
trap(function() pcall(pause) end)
trap(function() xpcall(pause,function() return "masked" end) end)
trap(function() table.sort({2,1},pause) end)
trap(function() string.gsub("a","a",pause) end)
trap(function() local x = setmetatable({}, {__index=pause}).key end)
trap(function() setmetatable({}, {__newindex=pause}).key = 1 end)
trap(WC.Perf.Wrap("invalid",pause))
