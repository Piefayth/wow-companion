return function(dt)
        GAMETIME = GAMETIME + dt
        local total, work = 0, 0
        local list = {}
        for _, f in ipairs(UPDATERS) do if f.scripts.OnUpdate and f:IsVisible() then list[#list + 1] = f end end
        for _, f in ipairs(list) do
            local u = f.scripts.OnUpdate
            if u and f:IsVisible() then
                local label = HandlerLabel(f, u) .. " (" .. tostring(f.addon) .. ")"
                local kb = collectgarbage("count")
                local ms, _, ticks = RUN("OnUpdate of " .. label, f.addon, u, f, dt)
                GREW[label] = (GREW[label] or 0) + collectgarbage("count") - kb
                WORK[label] = (WORK[label] or 0) + ms
                total, work = total + ms, work + ticks
            end
        end
        local due, keep = {}, {}
        for _, t in ipairs(TIMERS) do
            if t.cancelled then
            elseif t.at <= GAMETIME then due[#due + 1] = t else keep[#keep + 1] = t end
        end
        TIMERS = keep
        FIRED_TIMERS = FIRED_TIMERS or {}
        for _, t in ipairs(due) do
            local info = type(t.fn) == "function" and debug.getinfo(t.fn, "S")
            if info then FIRED_TIMERS[info.source .. ":" .. info.linedefined] = true end
            local ms, _, ticks = RUN("timer " .. HandlerLabel(t, t.fn), "timer", t.fn, t)
            total, work = total + ms, work + ticks
            if t.every and (not t.left or t.left > 1) then
                t.at, t.left = GAMETIME + t.every, t.left and t.left - 1
                TIMERS[#TIMERS + 1] = t
            end
        end
        return total, work
    end
