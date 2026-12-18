local module = WC.Module
WC.Module = function(name, ...)
    if name ~= "ActivityDetails" then return module(name, ...) end
    return { On = function(_, event, fn)
        assert(event == "COMBAT_CHANGED")
        detailsCombat = fn
    end }
end
