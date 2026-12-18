local Cl,d,dt=C.Claims,CompendiumEGLink,CompendiumDropTables
local function holds(rows,id,f)
    for _,r in pairs(rows or {}) do if (f and r[f] or r)==id then return true end end
end
local pool=Cl.Ids("npc")
for _,id in pairs(pool) do assert(Cl.Npc(id)) end
for _,id in pairs(Cl.Ids("object")) do assert(Cl.Object(id)) end
for k,get in pairs({vendor=Cl.Vendor,trainer=Cl.Trainer,quest=Cl.Quest,loot=Cl.Loot}) do
    for id in pairs(d[k]) do assert(get(id)) end
end
for id in pairs(d.item) do
    local it=Cl.Item(id)
    for _,npc in pairs(it.vendors or {}) do assert(holds(Cl.Vendor(npc).rows,id,"item")) end
    for _,key in pairs(it.loot or {}) do assert(holds(Cl.Loot(key).items,id,"item")) end
end
for id in pairs(d.quest) do
    local q=Cl.Quest(id)
    for field,what in pairs({givers="offers",enders="takes"}) do
        for _,t in pairs(q[field] or {}) do
            local e=t.npc and Cl.Npc(t.npc) or Cl.Object(t.object)
            assert(e[what][id],id)
        end
    end
    for _,o in pairs(q.objectives or {}) do assert(o.kind~="monster" and o.kind~="item" or o.id) end
end
local routes=0
for node in pairs(d.route) do
    for _,r in pairs(Cl.Routes(node) or {}) do
        routes=routes+1
        local h=r.hops
        assert(not h or #h==0 or h[1]==node and h[#h]==r.to)
    end
end
assert(routes>0)
for _,node in pairs(d.flight) do assert(Cl.Master(tonumber(node))) end
assert(Cl.Source(1,"vendors").link:find("https://github.com/JIVESCORP/eg-link-output-wowf/blob/",1,true)==1)
assert(#Cl.CREDITS()==2+#dt.imports)
for id in pairs(dt.mob) do assert(Cl.Drops(id)) end
for id in pairs(dt.item) do
    local it=Cl.Item(id)
    for field,what in pairs({dropped="items",skinned="skins"}) do
        for _,npc in pairs(it[field] or {}) do assert(holds(Cl.Drops(npc)[what],id,"item")) end
    end
end

C.Game.MapInfo=function(m) return {mapID=m,mapType=3} end
C.Read()
for i=1,10 do if C.Ready() then break end TICK(.05,true) end
assert(C.Ready())
local store,B=C.BookStore,C.Book
local function keys(t,out)
    out=out or {}
    for m in pairs(t or {}) do out[m]=true end
    return out
end
for run=1,30 do
    local first -- The catalogue holds only weak references.
    for i=1,20 do
        local j=draw(i,#pool)
        pool[i],pool[j]=pool[j],pool[i]
        local id=pool[i]
        local c=Cl.Npc(id)
        local e=store.applyClaim("npc",id,c)
        first=first or e
        local maps={}
        for _,t in pairs({c.points,c.died,c.near,c.drops and c.drops.maps,c.drops and c.drops.cells}) do keys(t,maps) end
        assert(e.unseen)
        equal(keys(e.maps),maps)
        local k=B.KindOf(e)
        local gaps=B.Gaps(e) or {}
        if k and k~="creature" and k~="object" then assert(#gaps==1 and gaps[1].key=="unseen")
        else assert(#gaps==0) end
        for _,t in ipairs(B.Recording(e) or {}) do assert(t.key~="kill" and t.key~="pin") end
        if c.windows and c.windows.merchant then assert(k=="vendor") end
        assert(B.Claimed(e,"repair")==c.repairs)
    end
    local id=table.remove(pool,1)
    local union=keys(first.maps,{[99999]=true})
    store.onRecord({kind="unit",npc=id,map=99999,x=500,y=500,level=3},10,"c1")
    assert(store.catalogue.npcs[id]==first)
    assert(not first.unseen)
    equal(keys(first.maps),union)
    store.applyClaim("npc",id,Cl.Npc(id))
    equal(keys(first.maps),union)
end
for run=1,30 do
    local pts={}
    for i=1,draw(1,12) do pts[i]={x=uniform(0,300),y=uniform(0,300)} end
    local r,S=pick(5,12.5,42.3),G.SHAPE
    local sh=G.Discs(pts,r)
    for i=1,200 do
        local p,a,d=pts[draw(#pts)],uniform(0,2*math.pi),r*math.sqrt(draw())*.999
        assert(G.InShape(sh,p.x+d*math.cos(a),p.y+d*math.sin(a)))
    end
    for j,row in pairs(sh.rows) do
        for _,col in ipairs(row) do
            local near=math.huge
            for _,p in ipairs(pts) do near=math.min(near,dist((col+.5)*S-p.x,(j+.5)*S-p.y)) end
            assert(near<=r+S*.75)
        end
    end
end
