local x,y,r=region.x,region.y,region.r
local s=G.Shape(bounds,x,y,r+G.SHAPE)
if not s then return end
for _,p in ipairs(allowed) do assert(G.InShape(s,p[1],p[2])) end
local function squares(shape)
    local out={}
    for j=shape.j0,shape.j1 do
        local row=shape.rows[j] or {}
        for k=1,#row,2 do for i=row[k],row[k+1] do out[#out+1]={i,j} end end
    end
    return out
end
for i,p in ipairs(queries) do
    local a,b=p[1],p[2]
    local d,nx,ny=G.ShapeNear(s,a,b)
    queries[i]={a,b,not not G.InShape(s,a,b),d,nx,ny,G.ShapeFar(s,a,b)}
end
local lines=G.Outline(s)
for _,line in ipairs(lines) do
    for i=1,#line,2 do assert(G.ShapeNear(s,line[i],line[i+1])<=s.step) end
end
local box=G.BoxShape(x-r/2,y-r/2,x+r/2,y+r/2)
local heat={}
for j,row in pairs(G.Heat({s,box,s}).rows) do
    for k=1,#row,3 do heat[#heat+1]={j,row[k],row[k+1],row[k+2]} end
end
assert(G.ShapeWithin(s,s))
return {step=s.step,n=s.n,squares=squares(s),lines=lines,traps=G.Fill(s),queries=queries,heat=heat,
    rectangle=squares(box),within=not not G.ShapeWithin(box,s)}
