local model=Harvest.Model
local planted=chunks[1]
local header=planted:match("^[^\n]+")
local function chunk(rows)
    local lines={header}
    for i,r in ipairs(rows) do lines[#lines+1]=model.Line(r,i) end
    lines[#lines+1]=#rows.." count"
    return table.concat(lines,"\n")
end
local all={
    planted.."\n"..planted:match("\n(%d+) [^\n]*$").." count",
    chunk({
        {kind="loot",window="kill",src="npc",id=7,items={[5001]=1}},
        {kind="loot",window="fish",map=MAP,items={[5002]=2}},
        {kind="container",id=5003,items={[5004]=1}},
        {kind="vendor",npc=10,rows={{item=5005}}},
        {kind="vendor",npc=10,rows={{item=5006}}},
        {kind="loot",window="herb",src="object",id=31,items={[5007]=1}},
        {kind="loot",window="object",src="object",id=32,items={[5001]=1}}
    }),
    chunk({{kind="container",id=5008,items={[5001]=1}}})
}
local m={install="A",generation="g1",cut=0,bytes=0,roots={}}
for n,text in ipairs(all) do model.Commit(m,n,#text,model.Digest(text)) end
local manifest="HarvestDB.manifest="..SAVE_LITERAL(m)
m.roots[1]=nil
local db={install="A",seq=#all,on=true,chunks={[#all]=all[#all]},manifest=m}
local version,build=GetBuildInfo()
return {chunks=all,manifest=manifest,save="HarvestDB="..SAVE_LITERAL(db),build=version.."."..build}
