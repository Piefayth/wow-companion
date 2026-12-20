local before = LISTS
WC.Send("ERRANDS_CHANGED")
local update = TRACKER:GetScript("OnUpdate")
assert(WowCompanionErrands==TRACKER and update~=PREV)
debug.getregistry().settle.run({
    limit = 200,
    step = function() update(TRACKER, .05) end,
    pending = function() if LISTS == before then return "errands list" end end,
    state = function()
        return table.concat({ LISTS, #FRAMES, tostring(TRACKER.blocks[1].cells.where.yd), TRACKER:GetHeight() }, ":")
    end,
})
assert(LISTS==before+1 and TRACKER.blocks[1].cells.where.yd==5)
assert(#FRAMES==COUNT and WC.Tap.handler==error and WC.Trade.As==error)
