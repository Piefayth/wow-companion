local C = HarvestChecklist
local e = C.Fused.Get(4949,1)
assert(e.stationary and #e.pins == 1 and e.pins[1].x == 4 and e.pins[1].y == 4)
assert(C.Grid.InShape(e.outline,4,4) and not e.shape)
