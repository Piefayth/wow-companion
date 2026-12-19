-- 1. Distort _G hash table past rehash boundaries (table layout / placed / phead / ptail).
for i = 1, 400 do _G["__LEAK_GROW_" .. i] = i end
for i = 1, 400 do _G["__LEAK_GROW_" .. i] = nil end
-- 2. Non-table type metatables in G(L)->mt[].
debug.setmetatable(0, { __index = { leak_num = true } })
debug.setmetatable(nil, { __index = { leak_nil = true } })
debug.setmetatable(true, { __index = { leak_bool = true } })
debug.setmetatable(function() end, { __index = { leak_fn = true } })
getmetatable("").leak_str = true
-- 3. Registry named key, integer luaL_ref slot, and live suspended coroutine.
local reg = debug.getregistry()
reg.PLANTED_REG_KEY = "leak"
reg[987654] = "ref_leak"
local co = coroutine.create(function() coroutine.yield("alive") end)
coroutine.resume(co)
reg.PLANTED_REG_CO = co
-- 4. math.random state, VM counter state, and allocation trace state.
math.randomseed(424242)
for i = 1, 25 do math.random() end
debug.counter(true)
debug.allocrun()
debug.alloctrace("leaked")
-- 5. GC accounting & stopped state.
collectgarbage("stop")
local junk = {}
for i = 1, 2000 do junk[i] = { k = "j" .. i } end
