Harvest = {}
local H = Harvest
local handlers = {}
WRITTEN, HIDDEN = {}, {}
function H.Events(_, h) for k, v in pairs(h) do handlers[k] = v end end
function H.Read(name, v) if HIDDEN[name] then return nil end return v end
function H.Write(rec) WRITTEN[#WRITTEN + 1] = rec end
Fire = function(event, ...) if handlers[event] then handlers[event](...) end end
