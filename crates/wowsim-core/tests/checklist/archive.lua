local M = Harvest.Model
local head = chunks[1]:match("^[^\n]+")
local function chunk(rows)
    local lines = {head}
    for i,row in ipairs(rows) do lines[i+1] = M.Line(row,i) end
    lines[#lines+1] = #rows .. ' count'
    return table.concat(lines,'\n')
end
return {chunk({
    {kind="loot", window="kill", src="npc", id=7, items={[5001]=1}},
    {kind="loot", window="fish", map=7, items={[5002]=2}},
    {kind="container", id=5003, items={[5004]=1}},
    {kind="vendor", npc=10, rows={{item=5005}}},
    {kind="vendor", npc=10, rows={{item=5006}}},
    {kind="loot", window="herb", src="object", id=31, items={[5007]=1}},
    {kind="loot", window="object", src="object", id=32, items={[5001]=1}},
}),chunk({{kind="container",id=5008,items={[5001]=1}}})}
