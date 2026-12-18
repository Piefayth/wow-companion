local alone = ...
local marks, seen = WC.Kept("Startup").marks, {}
local stats = WC.WorkStats
return function(frame)
    local new
    for k in pairs(marks) do
        if not seen[k] then seen[k] = true new = new or {} new[#new + 1] = k end
    end
    -- a frame profiled alone: split before it and after it
    if alone[frame + 1] then new = new or {} new[#new + 1] = "frame " .. frame end
    if alone[frame] then new = new or {} new[#new + 1] = "frame " .. frame .. " alone" end
    local r = HarvestChecklist.LoadLog.read
    local phases
    if r then
        phases = {}
        for name, p in pairs(r.phases) do phases[name] = p.ms end
    end
    -- the rows the open Compendium list holds
    local list = WowCompanionCompendium and WowCompanionCompendium.BookList
    local items = list and list.items and list.items()
    return {marks = new, split = new and table.concat(new, ", "), ran = stats.frames, steps = stats.steps,
        phases = phases, clock = debug.instructions(), rows = items and #items or 0}
end
