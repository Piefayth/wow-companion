function planPair(fr, to, side, known)
    local function solveWhole()
        local job = WC.Travel.Plan(fr, to, known, {run=14, swim=4.72}, {}, side)
        while not job.Step(function() return true end) do end
        return assert(job.legs, "plan failed: " .. tostring(job.reason))
    end
    local function solveSliced()
        local job = WC.Travel.Plan(fr, to, known, {run=14, swim=4.72}, {}, side)
        local n, falsePolls, yields, peakBetween, peakStep = 0, 0, 0, 0, 0
        local lastPoll = WORK_INSTRUCTIONS()
        local more = function()
            local now = WORK_INSTRUCTIONS()
            local span = now - lastPoll
            if span > peakBetween then peakBetween = span end
            lastPoll = now
            n = n + 1
            if n % 5 == 0 then
                falsePolls = falsePolls + 1
                return false
            end
            return true
        end
        while true do
            local s0 = WORK_INSTRUCTIONS()
            lastPoll = s0
            local done = job.Step(more)
            local s1 = WORK_INSTRUCTIONS()
            local tail = s1 - lastPoll
            if tail > peakBetween then peakBetween = tail end
            local sw = s1 - s0
            if sw > peakStep then peakStep = sw end
            if done then break end
            yields = yields + 1
        end
        assert(n > 0, "sliced solver never polled more()")
        if falsePolls > 0 then
            assert(yields > 0, "sliced solver ignored false from more()")
        end
        return assert(job.legs, "plan failed: " .. tostring(job.reason)), {
            polls = n,
            yields = yields,
            peak_between_polls = peakBetween,
            peak_step = peakStep,
        }
    end
    local whole = solveWhole()
    local sliced, stats = solveSliced()
    return whole, sliced, stats
end
