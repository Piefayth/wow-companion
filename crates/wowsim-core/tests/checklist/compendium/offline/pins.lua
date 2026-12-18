local C = HarvestChecklist
local Map = C.BookLayers
local f,T = C.Facts(),C.Places
local entries = {}
CompendiumPlaces = {mine={schema=4, step=4, journal={}, maps={[1454]=PACK_MAP}, entries=entries}}
local function layers(id,claims,pins)
    entries[id..":1454"] = ENTRY(pins or "",125,125)
    local e = {npc=id,claims=claims,maps={[1454]=1}}
    local sub = {e=e,map=1454,placed=RESOLVE(e,1454)}
    local l = {marks={}}
    Map.placeLayers(sub,l,"map",true)
    if l.waiting then C.BookStore.runAllJobs(); Map.placeLayers(sub,l,"map",true) end
    return l
end
local function check(l,n,x)
    assert(not l.fused and not l.drawn and not l.heatKey and #l.shapes==0)
    assert(#l.marks==n and l.marks[1].x==x and l.marks[1].lit)
end
local claims = {points={[1454]={{x=300,y=400},{x=450,y=550}}}}
for _,p in ipairs(claims.points[1454]) do T.Add(f,{kind="vendor",npc=6929,map=1454,x=p.x,y=p.y},1,1) end
check(layers(6929,nil,"500,500"),2,300)
local claimed = layers(3313,claims,"500,500")
check(claimed,2,300)
assert(claimed.marks[1].other)
check(layers(3310,nil,"500,500"),1,500)
local area = layers(11735)
assert(area.fused and area.drawn==area.fused.outline and #area.marks==0)
