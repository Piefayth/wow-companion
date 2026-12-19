Harvest = {}
local handlers = {}
function Harvest.Events(_, h) for k, v in pairs(h) do handlers[k] = v end end
function Harvest.Calm(fn) return fn end
Fire = function(event, ...) if handlers[event] then handlers[event](...) end end
CV = {}
C_CVar = {
    GetCVar = function(n) return CV[n] end,
    SetCVar = function(n, v) CV[n] = tostring(v) Fire("CVAR_UPDATE", n, tostring(v)) return true end,
}
HarvestDB = {}
