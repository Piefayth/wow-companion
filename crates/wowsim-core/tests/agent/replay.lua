local before = LISTS
WC.Send("ERRANDS_CHANGED")
local update = TRACKER:GetScript("OnUpdate")
assert(WowCompanionErrands==TRACKER and update~=PREV)
local settled
for i=1,200 do
    update(TRACKER, .05)
    if LISTS==before+1 and TRACKER.blocks[1].cells.where.yd==5 then settled=true break end
end
assert(settled, "errands tracker did not settle within 200 frames")
assert(LISTS==before+1 and TRACKER.blocks[1].cells.where.yd==5)
assert(#FRAMES==COUNT and WC.Tap.handler==error and WC.Trade.As==error)
