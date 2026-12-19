local navImpl, pinsImpl
local origProvide = WC.Provide
function WC.Provide(cap, name, impl)
    if cap == "nav" then navImpl = impl PROVIDED = impl end
    if cap == "pins" then pinsImpl = impl end
end
function WC.Has(cap, method)
    if cap == "nav" then return navImpl and navImpl[method] ~= nil end
    if cap == "pins" then return pinsImpl and pinsImpl[method] ~= nil end
    return false
end
function WC.Use(cap)
    if cap == "nav" then return navImpl end
    if cap == "pins" then return pinsImpl end
end
function WC.Safely(_, fn, ...) return fn(...) end
AIM_EVENTS = {}
function WC.Module(name)
    local m = {
        Event = function(_, ev, fn) AIM_EVENTS[ev] = fn end,
    }
    AIM_MODULE = m
    return m
end
PINS_SET = {}
WC.Provide("pins", "stub", {
    set = function(layer, pts) PINS_SET[layer] = pts end,
    clear = function(layer) PINS_SET[layer] = nil end,
    route = function(lines, marks) ROUTES[#ROUTES + 1] = { lines = lines or false, marks = marks } return true end,
})
