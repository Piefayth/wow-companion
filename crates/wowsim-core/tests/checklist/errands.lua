WC.Errands = WC.Errands or {}
WC.Kept = WC.Kept or function() return {} end
WC.YardsTo = WC.YardsTo or function(map, x, y)
    local m = HarvestChecklist.Map(map)
    if not m then return nil end
    local pmap = C_Map.GetBestMapForUnit("player")
    local pos = C_Map.GetPlayerMapPosition(pmap)
    if not pos or map ~= pmap then return nil end
    local dx = (x / 100 - pos.x) * m.w
    local dy = (y / 100 - pos.y) * m.h
    return math.sqrt(dx * dx + dy * dy)
end
WC.Use = function(name) return PROVIDED[name] end
WC.Has = function(name, method) return PROVIDED[name] and (not method or PROVIDED[name][method] ~= nil) end
