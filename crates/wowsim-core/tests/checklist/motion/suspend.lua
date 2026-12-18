local withInput, hideBefore = unpack(...)
local K = WC.Kept("Background")
STEP = 0
NODE = { key = "suspended" }
function NODE.step()
    STEP = STEP + 1
    if STEP == 1 then
        NODE.frame = WC.WorkStats.frames
        return false
    end
    return true
end
-- Step 1 runs via WC.Schedule, then park in K.deferred as b03f3db4/cf337f65 left it.
WC.Schedule(NODE, 2)
RUNNER.update(RUNNER)
assert(STEP == 1 and NODE.queue == K.ready[2], "step 1 must run and re-queue")
K.ready[2].head, K.ready[2].tail = nil, nil
NODE.prev, NODE.next, NODE.queue = nil, nil, K.deferred
K.deferred.head, K.deferred.tail = NODE, NODE
K.input = withInput or nil
if hideBefore then RUNNER:Hide() end
