assert(WC.Errands.Route("P"))
local stale = ROUTE_FRAME()
stale.OnUpdate(stale, 0.016)
WC.Aim.Set("Panel", "B", {{map=1,x=90,y=1}}, "New destination")
for i = 1, 200 do
    if not stale.shown then break end
    stale.OnUpdate(stale, 0.016)
end
assert(not stale.shown, "stale route frame did not finish")
assert(#AIMS == 1 and AIMS[1].x == 90 and WC.Aim.Holds("Panel", "B") and not TEST_E[1].step,
       "a superseded route published its result")
assert(WC.Errands.Route("P"))
local f = ROUTE_FRAME()
-- Run 1 poll tick, then complete e1 and delete e2 mid-poll!
f.OnUpdate(f, 0.016)
TEST_E[1].doneAt = 99
TEST_E[4][2] = nil
for i = 1, 200 do
    if not f.shown then break end
    f.OnUpdate(f, 0.016)
end
assert(not f.shown, "errands asker did not finish")
local call = AIMS[2]
assert(#AIMS == 2 and WC.Aim.Holds("errands", 3) and call.map == 1 and call.x == 30 and call.y == 10
       and call.label == "still open" and call.point.npc == 3, "wrong live destination or call count")
local s = call.point.surfaces[1]
assert(s.c == 1 and s.x == 300 and s.y == 12 and s.z == 23, "the chosen surface was lost")
assert(TEST_E[1].at.x == 1 and TEST_E[1].step == nil, "finish() mutated a completed errand")
assert(TEST_E[2].at.x == 2 and TEST_E[2].step == nil, "finish() mutated a deleted errand")
assert(not TEST_E[3].step and TEST_E[3].at.x==3 and RESULT.sequence[1]==3)
assert(WC.Errands.Where(TEST_E[3]).x==30)
WC.Errands.Where(TEST_E[3]).surfaces = {}
assert(not WC.Errands.Aim(TEST_E[3], true) and not WC.Aim.Holds("errands") and #AIMS == 2,
       "a rejected floor still aimed")
