local c=HarvestChecklist
local function fields(s)
    local t={}
    for v in (s or ""):gmatch("[^;]+") do
        local r={}
        for n in v:gmatch("[^,]+") do r[#r+1]=assert(tonumber(n)) end
        t[#t+1]=r
    end
    return t
end
local function xy(m,x,y)
    if (m==1414 or m==1415) and x<500 then return 7,(x/1000-.1)/.8*1000,y end
    return m,x,y
end
local function equal(want,got,id)
    table.sort(want) table.sort(got)
    assert(table.concat(want,";")==table.concat(got,";"),id)
end
local function geometry(kind,src,id)
    local e=c.BookStore.entry(kind,id)
    local raw=(kind=="npc" and c.Claims.Npc or c.Claims.Object)(id)
    if not c.Claims.Present(raw) then assert(not e,id) return end
    local maps,v={},assert(e,id).claims
    local row={}
    for s in ((src[id] or "").."\t"):gmatch("([^\t]*)\t") do row[#row+1]=s end
    for k,index in pairs(kind=="npc" and {points=9,died=16} or {points=4,near=9}) do
        local want,got={},{}
        for _,p in ipairs(fields(row[index])) do
            local m,x,y=xy(unpack(p))
            want[#want+1]=("%d,%.7f,%.7f"):format(m,x,y)
            maps[m]=true
        end
        for m,ps in pairs(v[k]) do for _,p in pairs(ps) do
            got[#got+1]=("%d,%.7f,%.7f"):format(m,p.x,p.y)
        end end
        equal(want,got,id)
    end
    local dr=kind=="npc" and CompendiumDropTables.mob[id]
    if dr then
        local cols={}
        for s in (dr.."\t"):gmatch("([^\t]*)\t") do cols[#cols+1]=s end
        local counts={}
        for _,p in ipairs(fields(cols[8])) do counts[p[1]]=p[2] maps[p[1]]=true end
        for m,n in pairs(v.drops.maps) do assert(counts[m]==n,id) counts[m]=nil end
        assert(not next(counts),id)
        local fmt="%d,%.7f,%.7f,%.7f,%.7f,%d"
        local want,got={},{}
        for _,p in ipairs(fields(cols[7])) do
            local m,i,n=unpack(p)
            local x,y=20*math.floor(i/50),20*(i%50)
            local to=xy(m,x+10,y+10)
            local x0,x1=x,x+20
            if to~=m then x0,x1=(x/1000-.1)/.8*1000,((x+20)/1000-.1)/.8*1000 end
            maps[to]=true
            want[#want+1]=fmt:format(to,x0,y,x1,y+20,n)
        end
        for m,ps in pairs(v.drops.cells) do for _,p in pairs(ps) do
            got[#got+1]=fmt:format(m,p.x0,p.y0,p.x1,p.y1,p.kills)
        end end
        equal(want,got,id)
    end
    if id==900012 then maps[88]=true end
    for m in pairs(e.maps) do assert(maps[m],id) maps[m]=nil end
    assert(not next(maps),id)
end
for _,kind in ipairs({"npc","object"}) do
    local src=CompendiumEGLink[kind]
    for id in pairs(src) do geometry(kind,src,id) end
    if kind=="npc" then for id in pairs(CompendiumDropTables.mob) do
        if not src[id] then geometry(kind,src,id) end
    end end
end
