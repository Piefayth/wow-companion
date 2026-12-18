local heap = collectgarbage("count")
assert(debug.getmetatable(0) == nil, "number metatable survived restore")
assert(debug.getmetatable(nil) == nil, "nil metatable survived restore")
assert(debug.getmetatable(true) == nil, "boolean metatable survived restore")
assert(debug.getmetatable(function() end) == nil, "function metatable survived restore")
assert(getmetatable("").leak_str == nil, "string metatable entry survived restore")
local reg = debug.getregistry()
assert(reg.PLANTED_REG_KEY == nil, "named registry key survived restore")
assert(reg[987654] == nil, "integer registry slot survived restore")
assert(reg.PLANTED_REG_CO == nil, "registry coroutine survived restore")
local probe = { 1, 2, 3 }
assert(probe[1] == 1 and #debug.allocreport() == 0, "alloc trace survived restore")
return {heap, math.random(1,100000), math.random(1,100000), math.random(1,100000)}
