local before = LISTS
WC.Send("ERRANDS_CHANGED")
local update = TRACKER:GetScript("OnUpdate")
assert(WowCompanionErrands==TRACKER and update~=PREV)
for i=1,200 do update(TRACKER, .05) end
assert(LISTS==before+1 and TRACKER.blocks[1].cells.where.yd==5)
assert(#FRAMES==COUNT and WC.Tap.handler==error and WC.Trade.As==error)
