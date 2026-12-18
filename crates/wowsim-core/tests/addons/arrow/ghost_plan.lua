local T, D = WC.Travel, WC.Travel.Data
local sw, ifn = D.nodes[2], D.nodes[6]
local jg = T.Plan(
    {c=sw.c, x=sw.x, y=sw.y, z=sw.z},
    {c=ifn.c, x=ifn.x, y=ifn.y, z=ifn.z},
    function() return true end, {run=14, swim=4.72, ghost=true}, {}, "Alliance",
    {{name="Hearthstone", cast=10, c=ifn.c, x=ifn.x, y=ifn.y, z=ifn.z}})
while not jg.Step(function() return true end) do end
assert(jg.legs, "M9 ghost SW->IF failed: " .. tostring(jg.reason))
for _, l in ipairs(jg.legs) do
    assert(l.kind == "walk" or l.kind == "passage", "M9 ghost used forbidden leg: " .. tostring(l.kind))
end
