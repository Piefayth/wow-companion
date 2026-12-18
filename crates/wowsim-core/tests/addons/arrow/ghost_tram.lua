local T, D = WC.Travel, WC.Travel.Data
local sw, ifn = D.nodes[2], D.nodes[6]
local job = T.Plan({c=sw.c,x=sw.x,y=sw.y,z=sw.z}, {c=ifn.c,x=ifn.x,y=ifn.y,z=ifn.z},
    function() return false end, {run=14, swim=4.72, ghost=true}, {}, "Alliance")
while not job.Step(function() return true end) do end
for _, l in ipairs(job.legs or {}) do
    assert(not (l.kind == "lift" and l.transfer == 176080), "Ghost must not route through Deeprun Tram instance portal")
end
