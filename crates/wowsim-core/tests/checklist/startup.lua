function startupFrame(dt) TICK(dt,true) end
function hidden()
    local c = HarvestChecklist
    c.Read(); c.BookStore.wake()
    local solves = c.BookStore.solves
    for i = 1, 6000 do
        startupFrame(1/60)
        if c.BookStore.known() and c.BookIndex.built and c.BookStore.during and c.BookStore.during.warmed then
            assert(c.BookStore.solves > solves and not c.BookIndex.namesJob)
            return
        end
    end
    error("hidden book never warmed")
end
function idle()
    local K = WC.Kept("Background")
    local watched, direct, ownSteps, laterSteps, bothQueued = setmetatable({}, {__mode = "k"}), 0, 0, 0, 0
    local function watch(n)
        if watched[n] then return end
        watched[n] = true
        local step = n.step
        n.step = function(...)
            if n.tier == 0 then ownSteps = ownSteps + 1
            elseif direct == 0 then
                laterSteps = laterSteps + 1
                assert(K.ready[0].head == nil, ("%s (tier %s) ran while the page's %s waited"):format(
                    tostring(n.key), tostring(n.tier), tostring(K.ready[0].head and K.ready[0].head.key)))
            end
            return step(...)
        end
    end
    local schedule, stepNow = WC.Schedule, WC.Step
    WC.Schedule = function(n, tier) watch(n) return schedule(n, tier) end
    WC.Step = function(n, stop) direct = direct + 1; local done = stepNow(n, stop); direct = direct - 1; return done end
    for t = 0, 3 do local n = K.ready[t].head; while n do watch(n); n = n.next end end
    BOOKPAGE:Show()
    local c = HarvestChecklist
    for i = 1, 6000 do
        if K.ready[0].head and (K.ready[1].head or K.ready[2].head or K.ready[3].head) then bothQueued = bothQueued + 1 end
        startupFrame(1/60)
        if c.BookStore.known() and c.BookIndex.isBuilt() and not c.BookStore.finding()
            and not K.runner:IsShown() then
            assert(ownSteps > 0 and laterSteps > 0 and bothQueued > 0, ("page steps %d, later steps %d, updates with both %d"):format(ownSteps, laterSteps, bothQueued))
            WC.Schedule, WC.Step = schedule, stepNow
            local frames = WC.WorkStats.frames
            startupFrame(1/60)
            assert(WC.WorkStats.frames == frames and not K.runner:IsShown())
            return
        end
    end
    error("settled Home still schedules background work")
end
function cold()
    local c = HarvestChecklist
    local fx = c.BookIndex
    local tried, work = false, c.BookStore.searchWork
    c.BookStore.searchWork = function()
        if fx.job and not fx.built then tried = true end
        return work()
    end
    local index = fx.work
    fx.work = function(...) if tried then return index(...) end end
    BOOKPAGE:Show()
    fx.search("claimed cloth")
    for i = 1, 6000 do
        startupFrame(0.05)
        if fx.query == "claimed cloth" and fx.built and not fx.job and not fx.regrow then
            assert(tried and fx.want == fx.query)
            for _, row in ipairs(fx.top) do if row.item == 159 then return end end
            error("search missed claimed cloth")
        end
    end
    error("cold search never settled")
end
