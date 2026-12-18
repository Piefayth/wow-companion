local B=C.Book
local min,max,abs=math.min,math.max,math.abs
function shaped(x,y,r,lo)
    local shape=G.Shape({{x=x,y=y,lo=lo or 0,hi=r}},x,y,r+G.SHAPE)
    return {x=x,y=y,r=r,lo=lo or 0,shape=shape}
end
local function bounds(shape,x,y)
    local S,near,far=shape.step,math.huge,0
    for j,row in pairs(shape.rows) do
        local a,b=j*S,(j+1)*S
        for k=1,#row,2 do
            local c,d=row[k]*S,(row[k+1]+1)*S
            near=min(near,dist(max(0,c-x,x-d),max(0,a-y,y-b)))
            far=max(far,dist(max(abs(c-x),abs(d-x)),max(abs(a-y),abs(b-y))))
        end
    end
    return near,far
end
local function clusters(run)
    local r,pts=pick(5,11.6),{}
    for i=1,draw(0,40) do pts[i]={x=uniform(0,120),y=uniform(0,120)} end
    if run%3==0 then
        local x,y=uniform(0,60),uniform(0,60)
        for i=0,draw(3,6)-1 do pts[#pts+1]={x=x+1.5*r*i,y=y} end
    end
    local function d(a,b) return dist(a.x-b.x,a.y-b.y) end
    local function spots(ps)
        local s=B.ObjectSpots(ps,r) or {}
        for _,v in ipairs(s) do v.x,v.y=round(v.x,1e6),round(v.y,1e6) end
        table.sort(s,function(a,b) return a.x<b.x or a.x==b.x and a.y<b.y end)
        return s
    end
    local all=spots(pts)
    local parent,groups={},{}
    local function root(i) while parent[i] do i=parent[i] end return i end
    for i,p in ipairs(pts) do
        local held=false
        for _,s in ipairs(all) do if d(p,s)<=r+1e-6 then held=true end end
        assert(held)
        for j=i+1,#pts do
            if d(p,pts[j])<=2*r and root(i)~=root(j) then parent[root(i)]=root(j) end
        end
    end
    for i,p in ipairs(pts) do
        local g=groups[root(i)] or {}
        g[#g+1]=p groups[root(i)]=g
    end
    for _,g in pairs(groups) do
        local one,held=spots(g),false
        for _,s in ipairs(one) do
            local ok=true
            for _,p in ipairs(g) do if d(p,s)>r+1e-6 then ok=false end end
            held=held or ok
        end
        assert(#one>=1 and (#one==1)==held)
    end
    for i=#pts,2,-1 do local j=draw(i) pts[i],pts[j]=pts[j],pts[i] end
    local shuffled=spots(pts)
    assert(#all==#shuffled)
    for i,p in ipairs(all) do assert(p.x==shuffled[i].x and p.y==shuffled[i].y) end
end
function geometry(run)
    local function coord() return uniform(0,500) end
    local x,y,p=coord(),coord(),{spots={},areas={}}
    for i=1,draw(0,2) do p.spots[i]={x=coord(),y=coord(),r=pick(0,5)} end
    for i=1,draw(0,2) do p.areas[i]=shaped(coord(),coord(),uniform(12,60)) end
    if draw()<.3 then
        local parts={}
        for i=1,draw(1,3) do
            local r=uniform(5,40)
            parts[i]=shaped(coord(),coord(),r,pick(0,r/2)).shape
        end
        p.weak=G.Union(parts)
        if draw()<.6 then p.sure=parts[1] end
    end
    local s=p.spots[1]
    if draw()<.3 and s then p.areas[#p.areas+1]=shaped(s.x+3,s.y,20) end
    if draw()<.3 and s then p.areas[#p.areas+1]=shaped(s.x,s.y,40,20) end
    local first,kind,near,far
    local function add(k,n,f)
        first=first or k
        if not near or n<near then kind,near,far=k,n,f end
    end
    for _,v in ipairs(p.spots) do
        local d=dist(v.x-x,v.y-y)
        add("spot",max(0,d-v.r),d+v.r)
    end
    if not s then
        if p.weak then add("roams",bounds(p.sure or p.weak,x,y)) end
        for _,a in ipairs(p.areas) do
            local n,f=bounds(a.shape,x,y)
            local d=dist(a.x-x,a.y-y)
            local ring=max(0,d-a.r,a.lo-d)
            assert(n<=ring+1e-9 and n>=ring-a.shape.step*1.5-1e-9)
            add("area",n,f)
        end
    end
    local got=B.Distance(p,x,y)
    assert((not near and not got) or abs(got-near)<1e-6)
    assert(B.Distance(nil,x,y)==nil and B.Distance(p,nil,nil)==nil)
    local k,n,f=B.Place(p,x,y)
    assert(k==kind and B.Place(p,nil,nil)==first)
    if kind then assert(abs(n-near)<1e-6) end
    if kind=="area" then assert(abs(f-far)<1e-6) end
    clusters(run)
end
