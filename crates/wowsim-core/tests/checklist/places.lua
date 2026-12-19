local m=G.Map(1000,1000)
local pi,cos,sin,floor=math.pi,math.cos,math.sin,math.floor
local function add(f,r,t,s) T.Add(f,r,t or 1,s or "s",45) end
local function facts(schema)
    local f=T.Facts()
    add(f,trusted(schema))
    return f
end
local function edge(k,x,y,ms,near,life,npc)
    return calm{kind="edge",edge=k,map=7,npc=npc or 9,life=life or 1,x=x,y=y,ms=ms,near=near or 0,dead=false,loading=false}
end
local function at(x,y,ms) return {kind="at",map=7,x=x,y=y,ms=ms} end
local function ring(x,y,lo,hi,start)
    local a,d=uniform(start or 0,2*pi),uniform(lo,hi)
    return x+d*cos(a),y+d*sin(a),d
end
local function bits(d)
    local n=0
    for j=1,4 do
        local p=T.NEAR[j]
        if d<=(p[1]+p[2])/2 then n=n+2^(j-1) end
    end
    return n
end
local function holds(p,x,y)
    local n,inside=0,false
    for _,list in ipairs({p.spots,p.areas}) do
        for _,a in ipairs(list) do
            local s=T.Shape(a)
            if s then n=n+s.n inside=inside or G.InShape(s,x,y) end
        end
    end
    return inside,n
end
local n1,n2=T.NEAR[1],T.NEAR[2]
for _,v in ipairs({{"target",9,true,n2[1],n1[2]},{"target",9,false},{"plate",nil,true},{"plate",9,true},
    {"mouse",0,true},{"soft",15,true,0,n2[2]},{"mouse",15,false}}) do
    local f,h=T.Facts(),trusted()
    if not v[3] then h.nameplateShowOffscreen="0" end
    add(f,h)
    add(f,calm{kind="unit",via=v[1],near=v[2],npc=9,map=7,x=1,y=2},100)
    local l=f.sights[9] and f.sights[9][7] and f.sights[9][7][1]
    assert((l and l.lo)==v[4] and (l and l.hi)==v[5])
end
local probe=function(T, f, m, movers)
        local asked = 0
        T.Floor(function() asked = asked + 1 return nil end)
        local co = coroutine.create(function() return T.Tiers(f, 7, m, 9, movers, coroutine.yield) end)
        local resumes, most, before = 0, 0, 0
        while coroutine.status(co) == "suspended" and asked < 50 and resumes < 1000000 do
            assert(coroutine.resume(co))
            resumes = resumes + 1
            most, before = math.max(most, asked - before), asked
        end
        -- unpaced: refused at once, before any ground is asked (an unpaced ask with the ground held
        -- never returned)
        local unpaced = pcall(T.Tiers, f, 7, m, 9, movers)
        T.Floor(nil)
        return coroutine.status(co), asked, most, unpaced
    end

local function sameTiers(a,b)
    if not a or not b then return a==b end
    return same(a.sure,b.sure) and same(a.weak,b.weak)
end

-- Replay a life across a layer change and a chunk boundary. The first progress
-- increment counts a whole stretch on a hit and one sighting on a fresh solve.
do
    local function solve(known,extra,cut)
        local f,header=T.Facts(),trusted()
        header.seq=1
        add(f,header)
        local function see(x,t,v)
            local r=edge("near",x,500,t*1000,15)
            r.speed=v
            add(f,r,t)
        end
        see(500,1,2)
        see(505,4,2)
        add(f,{kind="layer"},5)
        see(600,6,2)
        see(605,9,2)
        if extra then
            header.seq,header.start=2,"chunk"
            add(f,header,10)
            see(610,12,extra)
        end
        local first
        local function progress(n) if n>0 and not first then first=n end end
        local p=T.Places(f,7,m,9)
        local t=T.Tiers(f,7,m,9,p.movers,noop,progress,cut,function() return known end)
        return t,first
    end
    local cold=solve(nil,nil,1)
    local warm,step=solve(cold.runs,nil,1)
    assert(step==2 and not warm.runs and sameTiers(warm,cold))
    for _,v in ipairs({2,8}) do
        local fresh=solve(nil,v,2)
        local kept,first=solve(cold.runs,v,2)
        assert(first==(v==2 and 2 or 1) and sameTiers(kept,fresh))
        equal(kept.runs,fresh.runs,"changed count or speed")
        local live=solve(nil,v,1)
        assert(sameTiers(live,fresh))
        local key,run=next(live.runs)
        assert(run.n==2 and not next(live.runs,key),"saved a stretch with live sightings")
    end
end

local kill={kind="kill",k=1,npc=9,group=0,map=7,x=500,y=500}
SPOTS={}
for run=0,19 do
    local moves=run%4==3
    local f=facts()
    add(f,{kind="rungs",rows={{spell=339,min=0,max=30},{spell=5185,min=8,max=25}}})
    add(f,kill)
    local x,y=uniform(400,600),uniform(400,600)
    local off=(T.RANGE[1]+T.RANGE[2])/2
    for i=0,39 do
        if moves and i==20 then x=x+80 end
        local px,py,d=ring(x,y,3,44)
        local rec=edge(pick("in","near","range"),px,py,i,bits(d))
        rec.speed=moves and (i==19 or i==20) and 4 or 0
        rec.range={[339]=d<=30+off and 1 or 0}
        if d>=8+off and d<=25+off then rec.range[5185]=1 end
        add(f,rec,i+2)
    end
    local p=T.Places(f,7,m,9)
    if moves then
        assert(p.moved and #p.spots==0 and #p.areas==0 and #p.movers==1)
        local tiers=T.Tiers(f,7,m,9,p.movers,noop)
        assert(not tiers or not tiers.sure or tiers.weak)
        if run==3 and tiers and tiers.weak then
            local status,asked,most,unpaced=probe(T,f,m,p.movers)
            assert(status=="suspended" and asked>0 and most<=1 and not unpaced)
        end
        local a=uniform(0,2*pi)
        add(f,edge("near",x+5*cos(a),y+5*sin(a),40,15),42)
        p=T.Places(f,7,m,9)
        if p.movers then
            local again=T.Tiers(f,7,m,9,p.movers,noop)
            local copy={}
            for k,v in pairs(f) do copy[k]=v end
            assert(sameTiers(again,T.Tiers(copy,7,m,9,p.movers,noop)))
        end
    else
        assert(not p.moved and #p.spots==1 and #p.areas==0)
        local t=p.spots[1]
        assert(dist(t.x-x,t.y-y)<=t.r+1e-6)
        local bounds={}
        for _,page in pairs(f.lives) do for _,life in pairs(page) do for _,b in pairs(life.bounds) do
            assert(b.hi==math.huge or b.hi<math.huge)
            bounds[#bounds+1]={b.x/1000*m.w,b.y/1000*m.h,b.lo,b.hi}
        end end end
        SPOTS[#SPOTS+1]={x=t.x,y=t.y,r=t.r,bounds=bounds}
    end
end
for run=1,10 do
    local x,y=uniform(400,600),uniform(400,600)
    for _,named in ipairs({true,false}) do
        local f=T.Facts()
        for i,s in ipairs({"a","b"}) do
            local t=(i-1)*10
            add(f,trusted(),t,s)
            if named then add(f,{kind="life",npc=9,life=1,guid="Creature-0-1-1-1-9-00000000AA"},t,s) end
            for j=0,5 do
                local px,py,d=ring(x,y,3,25,(i-1)*pi)
                add(f,edge("near",px,py,j,bits(d)),t+1+j,s)
            end
        end
        add(f,kill,30,"b")
        assert(f.lifeAt[9].n==(named and 1 or 2))
    end
end
local same=function(a, b)
        local function shape(s)
            if not s then return "-" end
            local o = {}
            for j = s.j0, s.j1 do o[#o + 1] = j .. ":" .. table.concat(s.rows[j] or {}, ",") end
            return table.concat(o, ";")
        end
        local function text(p)
            local o = { tostring(p.moved), tostring(p.conflict), tostring(p.measured_motion) }
            for _, s in ipairs(p.spots) do o[#o + 1] = ("%.6f,%.6f,%.6f"):format(s.x, s.y, s.r) end
            for _, a in ipairs(p.areas) do o[#o + 1] = shape(a.shape) end
            return table.concat(o, "|")
        end
        return text(a) == text(b), text(a), text(b)
    end

local stale=function(r)
        local o = {}
        for k, v in pairs(r) do o[k] = { n = v.n - 1, x = 0, y = 0, r = 1, shape = false, uncertain = false } end
        return o
    end

for run=1,6 do
    local recs={}
    for life=1,4 do
        local tx,ty=uniform(300,700),uniform(300,700)
        for i=0,5 do
            local x,y=ring(tx,ty,0,4)
            if life==4 and i==3 then x,y=x+150,y+150 end
            local r=edge("near",x,y,#recs+2,15,life)
            r.speed=life==3 and i==2 and 4 or 0
            recs[#recs+1]=r
        end
    end
    local function solve(known)
        local f=facts()
        for i,r in ipairs(recs) do add(f,r,i+1) end
        return T.Places(f,7,m,9,nil,known)
    end
    local p=solve()
    local uncertain=false
    for _,v in pairs(p.regions) do uncertain=uncertain or v.uncertain end
    assert(#p.areas>0 and uncertain)
    assert(same(p,solve(p.regions)))
    assert(same(p,solve(stale(p.regions))))
end

local function absence(seed,tx,ty,scenario,fly)
    math.randomseed(seed)
    local f,ms=facts(),0
    local function put(k,x,y,near,life,fight)
        ms=ms+1000
        local r=edge(k,x,y,ms,near,life,life)
        r.target=scenario=="target"
        if fight then r.combat,r.target,r.threat=true,true,2 end
        add(f,r)
    end
    local function walk(x,y)
        local r=at(x,y)
        if fly then r.as="fly" end
        add(f,r)
    end
    if scenario=="peace" then add(f,{kind="unit",via="target",npc=9,map=7,x=tx,y=ty+5,attack=false}) end
    local pinned=scenario=="pinned"
    local x,y=tx+5,ty
    if not pinned then x,y=tx+uniform(32,40),ty+uniform(-5,5) end
    walk(x,y)
    put("in",x,y,pinned and 15 or 0)
    if scenario=="window" then add(f,{kind="dialog",what="gossip",src="npc",id=9,life=1,map=7,x=tx+2,y=ty}) end
    if scenario=="glimpse" then add(f,calm{kind="unit",via="target",npc=9,life=1,map=7,x=tx+3,y=ty,near=15,attack=false}) end
    walk(tx+38,ty)
    put("out",tx+38,ty)
    for i=1,12 do walk(ring(tx,ty,42,70)) end
    if pinned then walk(tx+1,ty+1) end
    if scenario~="peace" then
        x,y=tx-uniform(32,40),ty+uniform(-5,5)
        walk(x,y)
        if scenario=="burst" then
            for k=0,3 do put("in",tx+300,ty+10*k,0,50+k) ms=ms-980 end
        end
        put("in",x,y)
        if scenario=="burst" then ms=ms-980 end
        walk(tx-38,ty)
        put("out",tx-38,ty)
    end
    if scenario=="pulled" then
        walk(tx,ty-150)
        put("in",tx,ty-150,15,nil,true)
        put("near",tx+2,ty-150,15,nil,true)
        put("out",tx+2,ty-150,15,nil,true)
    end
    return T.Places(f,7,m,9),f
end
for run=1,30 do
    local tx,ty,seed=uniform(400,600),uniform(400,600),math.random(1,2^30)
    for _,kind in ipairs({"gap","peace","burst","window","pinned","target","glimpse","pulled"}) do
        local p,f=absence(seed,tx,ty,kind)
        local ok,n=holds(p,tx,ty)
        assert(ok,kind)
        if kind=="glimpse" then
            assert(not (f.sights[9] and f.sights[9][7]) and #p.spots==1 and #p.areas==0)
        elseif kind=="pulled" then assert(not holds(p,tx,ty-150) and not p.moved)
        else
            local _,other=holds(absence(seed,tx,ty,kind,true),tx,ty)
            assert(n==other,kind)
        end
    end
end
assert(T.When==nil and T.During==nil and T.Sizes==nil)

local text=function(a)
        if not a then return "-" end
        local js = {}
        for j in pairs(a.looks) do js[#js + 1] = j end
        table.sort(js)
        local o = {}
        for _, j in ipairs(js) do
            local is = {}
            for i in pairs(a.looks[j]) do is[#is + 1] = i end
            table.sort(is)
            for _, i in ipairs(is) do o[#o + 1] = j .. "," .. i .. "=" .. a.looks[j][i] end
        end
        return table.concat(o, ";")
    end

local store=function()
        local kept = {}
        return function(map) return kept[map] end, function(map, _, final, cells) kept[map] = { final = final, cells = cells } end
    end

for run=1,4 do
    local points={}
    for i=1,80 do points[i]=at(uniform(440,560),uniform(440,560)) end
    local function fold(n)
        local f=facts(19)
        add(f,edge("in",500,500,1,15))
        for i=1,n do add(f,points[i],1+i) end
        return f
    end
    T.LooksKept(store())
    local first=fold(50)
    T.JournalPublished(first)
    for i=51,60 do add(first,points[i],i+9) end
    T.Occupancy(first,7,m,9)
    local next=fold(70)
    T.JournalPublished(next)
    local kept=text(T.Occupancy(next,7,m,9))
    T.LooksKept(nil,nil)
    assert(kept~="-" and kept==text(T.Occupancy(fold(70),7,m,9)))
end

for run=1,20 do
    local tx,ty,perp=uniform(400,600),uniform(400,600),uniform(32,35)
    local half,py=math.sqrt(1600-perp^2),ty-perp
    local function solve(hold)
        local f=facts(28)
        for k=0,4 do
            if k==0 or k==4 or hold then
                local x=tx-half+2*half*k/4
                local t=k==4 and 7 or 2+k
                local ms=(t-1)*1000
                if k>0 and k<4 then add(f,at(x,py,ms),t) end
                local rec=edge(k==0 and "in" or k==4 and "out" or "hold",x,py,ms)
                rec.mine=false
                add(f,rec,t)
            end
        end
        local p=T.Places(f,7,m,9)
        local ok,n=holds(p,tx,ty)
        assert(not p.moved and ok)
        return n,(p.spots[1] or p.areas[1]).r
    end
    local n,r=solve(false)
    local n1,r1=solve(true)
    assert(n1<n and r1<r)
end

local S,R=G.SHAPE,G.REACH
for run=1,6 do
    local f,shown,mask,want=facts(19),false,nil,{}
    for t=0,399 do
        local x=(t%5==0 and 620 or 500)+uniform(-8,8)
        local y=(t%5==1 and 548 or 500)+uniform(-8,8)
        local d=dist((math.random()<.2 and 520 or 500)+uniform(-2,2)-x,500+uniform(-2,2)-y)
        local b=bits(d)
        local k
        if d<=40 and not shown then k,shown,mask="in",true,b
        elseif d<=40 and b~=mask then k,mask="near",b
        elseif d>40 and shown then k,shown="out",false end
        if k then
            local r=edge(k,x,y,1000*(t+1),b)
            r.speed=2
            add(f,r,t)
        end
        add(f,at(x,y),t)
        local lo,hi=0,45+T.PLATE
        for j=1,4 do
            local p=T.NEAR[j]
            if mask and bit.band(mask,2^(j-1))~=0 then hi=math.min(hi,p[2]) else lo=math.max(lo,p[1]) end
        end
        for j=floor((y-R)/S),floor((y+R)/S) do for i=floor((x-R)/S),floor((x+R)/S) do
            local d2=((i+.5)*S-x)^2+((j+.5)*S-y)^2
            if d2<=R^2 then
                want[j]=want[j] or {}
                local a=want[j][i] or {0,0}
                want[j][i]=a
                a[1]=a[1]+1
                if shown and d2>=lo^2 and d2<=hi^2 then a[2]=a[2]+1 end
            end
        end end
    end
    local occ=assert(T.Occupancy(f,7,m,9))
    local got={}
    T.OccEach(occ,function(i,j,n,h) got[j]=got[j] or {} got[j][i]={n,h} end)
    equal(got,want,"occupancy")
    local function share(x)
        local a=want[floor(500/S)][floor(x/S)]
        return a[2]/a[1],a[1]
    end
    assert(share(500)>share(520))
    local far,n=share(620)
    assert(far==0 and n>=10)
    assert(rawequal(occ,T.Occupancy(f,7,m,9)))
    add(f,at(500,500),999)
    assert(not rawequal(occ,T.Occupancy(f,7,m,9)))
    local p=T.Places(f,7,m,9)
    assert(p.moved)
    local tiers=T.Tiers(f,7,m,9,p.movers,noop)
    assert(tiers.weak and G.InShape(tiers.weak,500,500))
    assert(not tiers.sure or not G.InShape(tiers.sure,620,500))
end
