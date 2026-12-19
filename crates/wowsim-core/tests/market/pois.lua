Harvest = {}
local H = Harvest
local handlers, onMap = {}, {}
WRITTEN = {}
function H.Events(_, h) for k, v in pairs(h) do handlers[k] = v end end
function H.MapChanged(_, fn) onMap[#onMap + 1] = fn end
function H.Calm(fn) return fn end
function H.Count() end
function H.Read(_, v) return v end
function H.Point(_, pos) if pos then return pos.x * 1000, pos.y * 1000 end end
function H.Place() return MAP end
function H.Changed() return true end
function H.Epoch() return 1 end
function H.Write(rec) WRITTEN[#WRITTEN + 1] = rec end
Fire = function(event, ...) if handlers[event] then handlers[event](...) end end
Move = function() for _, fn in ipairs(onMap) do fn() end end
MAP, GRAVES = 1454, nil
C_AreaPoiInfo = { GetAreaPOIForMap = function() return { 7 } end,
    GetAreaPOIInfo = function(_, id) return { areaPoiID = id, position = { x = 0.5, y = 0.5 }, textureIndex = 3 } end }
C_DeathInfo = { GetGraveyardsForMap = function() return GRAVES or {} end }
C_EncounterJournal = { GetDungeonEntrancesForMap = function() return { { journalInstanceID = 226, areaPoiID = 1, position = { x = 0.1, y = 0.1 } } } end }
