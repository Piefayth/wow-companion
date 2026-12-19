Harvest = { Kept = function() return 0 end, Switched = function() end, ModeApply = function() end }
local H = Harvest
HANDLERS, LABELS, LOGGED, SET_CALLS = {}, {}, 0, 0
function H.Events(_, h) HANDLERS = h end
LoggingCombat = function(v) if v then LOGGED = LOGGED + 1 end end
Settings = {
    VarType = { Boolean = "boolean" },
    Default = { True = true, False = false },
    RegisterVerticalLayoutCategory = function() return {} end,
    RegisterAddOnSetting = function(_, key, _, _, _, label)
        LABELS[key] = label
        return { SetValueChangedCallback = function() end }
    end,
    CreateCheckbox = function() end,
    RegisterAddOnCategory = function() end,
}
