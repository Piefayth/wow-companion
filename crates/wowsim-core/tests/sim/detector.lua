assert(_VERSION=="Lua 5.1")
local protected, extended, resume = pcall, xpcall, coroutine.resume
hits, violations = {}, {}
function expire()
    if coroutine.running() then
        local at=debug.getinfo(2,"Sl")
        hits[at.source:sub(2)..":"..at.currentline]=true
        return true
    end
end
local function observe(co, ok, ...)
    if not ok and tostring((...)):find("yield across",1,true) then
        violations[#violations+1] = co and debug.traceback(co, tostring((...))) or debug.traceback(tostring((...)))
    end
    return ok,...
end
pcall = function(...) return observe(nil, protected(...)) end
xpcall = function(fn, handler)
    return extended(fn, function(err) observe(nil, false, err) return handler(err) end)
end
coroutine.resume = function(co, ...) return observe(co, resume(co, ...)) end
