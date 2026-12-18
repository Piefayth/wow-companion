local min,max,abs,floor,ceil,sqrt,rand=math.min,math.max,math.abs,math.floor,math.ceil,math.sqrt,math.random
local kinds={"ground","water","unreachable","elsewhere","none"}
local variants={{0,0}}
for v=1,3 do
    for _,q in ipairs({{45},{46},{46,{}},{46,{0,7}}}) do
        for _,owner in ipairs({{},{false},{77},{78}}) do
            variants[#variants+1]={v,q[1],q[2],owner[1]}
        end
    end
end
local function pair(a,b)
    local into={best={},elsewhere={},levels={}}
    local samples,reads={a,b},{}
    local function owner(e)
        local i=e>1 and 1 or 2
        reads[#reads+1]=i
        return samples[i][4]
    end
    G.Ground(G.Map(4,4),2,2,string.char(a[1],b[1],0,0),0,0,1,2,string.char(a[2],b[2],0,0),
        45,into,{a[3],b[3]},owner,noop)
    local best,foreign,stacked,n=5,nil,false,0
    for i,q in ipairs(samples) do
        if q[1]>0 then
            if q[4]~=nil then
                if foreign==nil then foreign=q[4] end
                best=min(best,4)
            else
                best=min(best,q[1])
                if q[1]<3 and q[2]>45 then
                    stacked=true
                    for _,z in ipairs(q[3] or {}) do
                        n=n+1
                        local p=into.floors[0][n]
                        assert(p.e==2.5-i and p.z==z)
                    end
                end
            end
        end
    end
    if best<4 then foreign=nil end
    assert(G.Kind(into,0)==kinds[best] and into.elsewhere[0]==foreign and not not into.levels[0]==stacked)
    assert(#(into.floors and into.floors[0] or {})==n)
    if a==variants[2] and b==a then equal(reads,{1}) end
    if a[4]~=nil and b[1]>0 then equal(reads,{1,2}) end
end
function paired_samples()
    for _,a in ipairs(variants) do for _,b in ipairs(variants) do pair(a,b) end end
end

local function fog(m,seen)
    local row=rand(0,m.rows-1)
    local lo=rand(0,m.cols-1)
    local hi=rand(lo,m.cols-1)
    local function walked(x,y)
        return x>=0 and y>=0 and x<m.cols and y<m.rows and seen[y*m.cols+x]
    end
    local drawn,prev={[0]={},{}},{}
    G.Fog(m,seen,row,lo,hi,function(h,a,b,k,right)
        local merge=k=="solid" or k=="edgeY"
        assert(a==b or merge)
        assert(not (merge and prev[h] and prev[h][1]+1==a and prev[h][2]==k))
        prev[h]={b,k}
        for q=a,b do
            assert(not drawn[h][q])
            drawn[h][q]={k,not not right and not merge}
        end
    end)
    for h=0,1 do
        local want={}
        for x=lo,hi do
            if not walked(x,row) then
                for side=0,1 do
                    local dx,dy=2*side-1,2*h-1
                    local s,v,d=walked(x+dx,row),walked(x,row+dy),walked(x+dx,row+dy)
                    local k=s and v and "mitre" or s and "edgeX" or v and "edgeY" or d and "round" or "solid"
                    want[2*x+side]={k,side==1 and k~="solid" and k~="edgeY"}
                end
            end
        end
        equal(want,drawn[h],"fog")
    end
end

local function path()
    local got,bursts,points,t,ms={},{},{},1000,500000
    local path=G.Path(function(p) got[#got+1]=p.n return true end)
    for i=0,59 do
        t=t+pick(0,0,1,1,2,4)
        ms=ms+rand(200,400)
        if rand()<.15 then
            for k=0,G.BURST-1 do path.edge(t,ms+k*rand(1,floor(G.BURST_MS/G.BURST))) end
            ms=ms+G.BURST_MS
            bursts[#bursts+1]=t
        elseif rand()<.3 then path.edge(t,ms)
        else
            points[#points+1]={i,t}
            path.point(t,{n=i})
        end
        path.flush(t)
    end
    path.flush()
    local want={}
    for _,p in ipairs(points) do
        local keep=true
        for _,b in ipairs(bursts) do if abs(b-p[2])<=G.WINDOW then keep=false end end
        if keep then want[#want+1]=p[1] end
    end
    equal(got,want,"path")
    assert(path.dropped==#points-#want)
    local a,b=rand(0,63),rand(0,63)
    assert(G.Both(a,b)==bit.band(a,b))
end

local function visit(m,x,y,seen)
    local head={schema=pick("8","12","13","17",nil),nameplateMaxDistance=pick("0","20","30","40","45","60",nil)}
    local far=tonumber(head.nameplateMaxDistance or 0)<45
    local miss=0
    for i,name in ipairs({"FriendlyNpcs","Enemies","EnemyMinus","All","Offscreen"}) do
        local v=pick("0","1","1",nil)
        head["nameplateShow"..name]=v
        if v~="1" or i==5 and tonumber(head.schema or 0)<13 then miss=miss+({1,2,8,16,32})[i] end
    end
    local p=G.Plates(head)
    assert(not not G.Every(p)==(miss==0))
    if far then miss=miss+4 end
    assert(not not G.Trusted(p)==(miss==0))
    local got={}
    G.Visit(m,x,y,p,function(c,n) assert(n==miss) got[#got+1]=c end)
    table.sort(got)
    equal(seen,got,"visited")
end

local paint=function(...) local args={...}; local co=coroutine.create(function()
            HarvestChecklist.Grid.Ground(unpack(args,1,14)) end); args[14]=coroutine.yield
            repeat local ok,err=coroutine.resume(co);assert(ok,err) until coroutine.status(co)=='dead' end

function grid(q)
    math.randomseed(71346+q.run)
    local w,h,x,y=q.w,q.h,q.x,q.y
    local m,S,R=G.Map(w,h),G.CELL,G.REACH
    local cols,rows=m.cols,m.rows
    assert(cols==ceil(w/S) and rows==ceil(h/S))
    local function box(c)
        local col,row=c%cols,floor(c/cols)
        return col*S,row*S,min((col+1)*S,w),min((row+1)*S,h)
    end
    local function far(c,px,py)
        local x0,y0,x1,y1=box(c)
        return dist(max(abs(x0-px),abs(x1-px)),max(abs(y0-py),abs(y1-py)))
    end
    local got,want={},{}
    G.Seen(m,x,y,function(c)
        got[#got+1]=c
        for dx=-.5,.5 do for dy=-.5,.5 do
            assert(far(c,(x+dx)*w/1000,(y+dy)*h/1000)<=R+1e-9)
        end end
    end)
    local px,py=x*w/1000,y*h/1000
    for row=max(0,floor((py-2*R)/S)),min(rows-1,floor((py+2*R)/S)) do
        for col=max(0,floor((px-2*R)/S)),min(cols-1,floor((px+2*R)/S)) do
            local c=row*cols+col
            if far(c,px,py)<=R-dist(w,h)/2000 then want[#want+1]=c end
        end
    end
    table.sort(got)
    equal(got,want,"seen")
    visit(m,x,y,got)
    local ex,sy=uniform(-5,w+5),uniform(-5,h+5)
    local c=G.Cell(m,ex,sy)
    if ex>=0 and ex<=w and sy>=0 and sy<=h then
        local a,b,d,e=box(c)
        assert(a<=ex and ex<=d+1e-9 and b<=sy and sy<=e+1e-9)
    else assert(c==nil) end
    local seen={}
    for _,i in ipairs(q.seen) do seen[i]=true end
    local near=G.Nearest(m,seen,q.qx,q.qy,q.n)
    assert(#near==#q.want)
    for i,v in ipairs(near) do
        local c=v.cell
        assert(c==q.want[i] and abs(v.d-dist((c%cols+.5)*S-q.qx,(floor(c/cols)+.5)*S-q.qy))<1e-6)
    end
    fog(m,seen)
    path()
    local top,left=uniform(-9000,9000),uniform(-9000,9000)
    local covered,tiles,count={},{},0
    local total=cols*rows
    local function cover(c)
        if not covered[c] then
            if c<0 or c>=total or c%1~=0 then error("invalid tile cell "..c) end
            covered[c]=true
            count=count+1
        end
    end
    G.Tiles(m,top,left,function(a,b,cells)
        local prev=tiles[#tiles]
        assert(not prev or prev[1]>a or prev[1]==a and prev[2]>=b)
        tiles[#tiles+1]={a,b}
        cells(cover)
    end)
    assert(count==total)
    local side,tile=pick(4,8,16),tiles[rand(#tiles)]
    local cs,x0,y0=G.TILE/side,tile[1]-G.TILE/2,tile[2]-G.TILE/2
    local values,spreads,owners,floors={},{},{},{}
    for i=1,side*side do
        values[i],spreads[i],owners[i]=pick(0,0,0,1,2,3),pick(0,10,44,45,46,120,255),pick(nil,nil,77,78,false)
        if spreads[i]>0 then
            floors[i]={}
            for j=1,rand(1,3) do floors[i][j]=uniform(-50,300) end
        end
    end
    local given=rand()<.5
    local own=q.run%4~=0 and function(e,s) return owners[floor((top-x0-s)/cs)*side+floor((left-y0-e)/cs)+1] end or nil
    local into={best={},levels={},elsewhere={}}
    paint(m,top,left,string.char(unpack(values)),x0,y0,cs,side,string.char(unpack(spreads)),45,into,given and floors or nil,own)
    local best,levels,away,patches={},{},{},{}
    for i=0,side-1 do for j=0,side-1 do
        local p=i*side+j+1
        local v=values[p]
        if v>0 then
            local a,b=left-y0-(j+1)*cs,left-y0-j*cs
            local d,e=top-x0-(i+1)*cs,top-x0-i*cs
            for r=max(0,floor(d/S)-1),min(rows-1,floor(e/S)+1) do
                for col=max(0,floor(a/S)-1),min(cols-1,floor(b/S)+1) do
                    local cell=r*cols+col
                    local l,t,rr,bb=box(cell)
                    if l<b and a<rr and t<e and d<bb then
                        if own and owners[p]~=nil then
                            if away[cell]==nil then away[cell]=owners[p] end
                        else
                            best[cell]=min(best[cell] or 4,v)
                            if v~=3 and spreads[p]>45 then
                                levels[cell]=true
                                if given then
                                    local list=patches[cell] or {}
                                    patches[cell]=list
                                    for _,z in ipairs(floors[p]) do list[#list+1]={e=(a+b)/2,s=(d+e)/2,z=z,r=cs/sqrt(2)} end
                                end
                            end
                        end
                    end
                end
            end
        end
    end end
    for cell in pairs(best) do away[cell]=nil end
    equal(best,into.best,"rank")
    equal(away,into.elsewhere,"owner")
    for cell in pairs(into.levels) do assert(levels[cell]) end
    for cell in pairs(levels) do assert(into.levels[cell]~=nil) end
    for cell,ps in pairs(into.floors or {}) do
        assert(#ps==#patches[cell])
        for i,p in ipairs(ps) do
            local a=patches[cell][i]
            assert(round(a.e,1e6)==round(p.e,1e6) and round(a.s,1e6)==round(p.s,1e6) and p.z==a.z and p.r==a.r)
        end
        patches[cell]=nil
    end
    assert(not next(patches))
    local kind=G.Kind
    for cell=0,total-1 do
        if kind(into,cell)~=kinds[best[cell] or (away[cell]~=nil and 4 or 5)] then
            error("wrong kind for cell "..cell)
        end
    end
    local reach,side=pick(30,45),pick(4.17,2,8)
    local p={e=uniform(0,w),s=uniform(0,h),z=uniform(-20,80),r=side/sqrt(2)}
    local a,b=rand(0,1000),rand(0,1000)
    if rand()<.7 then
        a=min(1000,max(0,round((p.e+uniform(-40,40))/w*1000,1)))
        b=min(1000,max(0,round((p.s+uniform(-40,40))/h*1000,1)))
    end
    local z,ze=round(p.z+uniform(-50,50),10),pick(nil,0,.02,1.5)
    if G.Lifted(m,a,b,z,ze,reach,p) then
        for dx=-.5,.5 do for dy=-.5,.5 do for dz=-1,1,2 do
            for ce=-.5,.5 do for cn=-.5,.5 do
                assert(dist(dist((a+dx)*w/1000-p.e-ce*side,(b+dy)*h/1000-p.s-cn*side),z+dz*((ze or 0)+.05)-p.z)<=reach+1e-9)
            end end
        end end end
    end
    assert(G.Lifted(m,p.e/w*1000,p.s/h*1000,p.z,.02,reach,p) or dist(w,h)/2000+p.r+.07>reach)
end
