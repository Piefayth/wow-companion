local through = ...
local d, m = HarvestDB, HarvestDB.manifest
assert(through <= m.cut and m.roots[through], "the journal's manifest never reached that chunk")
for seq = through + 1, d.seq do
    if d.chunks[seq] then m.bytes = m.bytes - #d.chunks[seq] end
    d.chunks[seq], m.roots[seq] = nil, nil
end
d.seq, m.cut, m.root = through, through, m.roots[through]
