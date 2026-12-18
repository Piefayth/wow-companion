local reload=...
for _, f in ipairs(FRAMES) do if f.events and f.events.PLAYER_LOGIN then f:OnEvent("PLAYER_LOGIN") end end
local route=WCPins.Route
local function line(kind,from,...)
    local pts={}
    for i=1,select("#",...),2 do
        local x,y=select(i,...)
        pts[#pts+1]={x=x,y=y}
    end
    return {kind=kind,c=1,from=from,pts=pts}
end
local function rgba(l,r,g,b,a)
    local v=l.vertex
    return v and v[1]==r and v[2]==g and v[3]==b and (not a or v[4]==a)
end
local function shown(f)
    local cores,edges={},{}
    for _,l in ipairs(linesOf(f)) do
        if l.vertex then
            local a=rgba(l,0,0,0) and edges or cores
            a[#a+1]=l
        end
    end
    return cores,edges
end
local function ends(l)
    return {l.start[3],l.start[4],l.finish[3],l.finish[4]}
end
local function has(f,x,y,u,v)
    for _,l in ipairs(shown(f)) do
        local e=ends(l)
        if math.max(math.abs(e[1]-x),math.abs(e[2]-y),math.abs(e[3]-u),math.abs(e[4]-v))<1e-9 then return true end
    end
    return false
end
local function dist(x,y) return math.sqrt(x*x+y*y) end
local function mark(x,y) return {c=1,x=x,y=y} end
local way=line("ride",true,50,0,50,-100)
local later=line("flight",false,50,-100,900,-100)
local away=line("ride",false,500,500,600,600)
local other=line("ride",false,0,0,10,0)
later.later,away.later,other.c=true,true,2
local function start() route({way,later,away,other},{mark(50,-100),mark(900,0)}) end
start()
local mini=routeLayer(Minimap)
local function tick()
    if rawget(mini,"OnUpdate") then mini:OnUpdate(.016) end
end
tick()
local cores,edges=shown(mini)
assert(#cores==3 and has(mini,0,0,0,17.5) and has(mini,0,17.5,35,17.5))
assert(#edges==3)
local flights=0
for i,l in ipairs(cores) do
    assert(l.thick==5 and edges[i].thick==7)
    if rgba(l,.55,.78,1,.45) then
        flights=flights+1
        local e=ends(l)
        assert(math.abs(dist(e[3],e[4])-68)<1e-6 and math.abs(e[1]-35)<1e-9)
    else assert(rgba(l,.45,.85,.7,1)) end
end
assert(flights==1)
local marks=marksOf(mini,9)
assert(#marks==1 and marks[1].at[4]==35 and marks[1].at[5]==17.5)
ROTATE,FACING="1",.5
route({line("ride",true,60*math.cos(.5),60*math.sin(.5))})
tick()
assert(#shown(mini)==1 and has(mini,0,0,0,21))
ROTATE,FACING="0",0
start()

for _,f in ipairs(FRAMES) do if f.parent==CANVAS then f:OnUpdate(.2) end end
local world=routeLayer(CANVAS)
local function update(dt) world:OnUpdate(dt or .2) end
assert(#shown(world)==4)
assert(has(world,500,-400,500,-380) and has(world,500,-380,550,-380))
assert(has(world,550,-380,550,-40) and has(world,250,-200,200,-160))
for _,l in ipairs(shown(world)) do assert(l.thick==4) end
marks=marksOf(world,6.5)
assert(#marks==2 and marks[1].at[4]==550 and marks[1].at[5]==-380 and marks[2].at[4]==500 and marks[2].at[5]==-40)
local draws,placed=DRAWS,PLACED
update()
assert(DRAWS==draws and PLACED==placed)
CANVASSCALE=4
update()
assert(DRAWS~=draws and PLACED==placed)
for _,l in ipairs(shown(world)) do assert(l.thick==3) end
CANVASSCALE=2
local player=PLAYER
PLAYER=nil
update() tick()
assert(#shown(world)==0 and #shown(mini)==0 and #marksOf(world,6.5)==0)
PLAYER=player
update() tick()
assert(#shown(world)==4 and #shown(mini)==3)
local first=way.pts[1]
first.x,first.y=40,-20
placed=PLACED
update() tick()
assert(has(world,500,-400,510,-384) and has(world,510,-384,550,-380))
assert(PLACED==placed+1 and has(mini,0,0,7,14))
first.x,first.y=50,0
update() tick()
PLAYER={20,10,1}
update()
assert(has(world,495,-392,500,-380))
PLAYER=player
route({line("ride",false,0,0,5000,0,10,10)})
update()
assert(#shown(world)==0)
route({line("ride",false,0,0,10,10)})
CANVASSCALE=4
update()
assert(#shown(world)==1 and has(world,500,-400,495,-396) and shown(world)[1].thick==3)
SHOWN=901
update()
assert(#shown(world)==0)
SHOWN,STEP=900,0

local function runs(lines)
    route(nil)
    route(lines)
    update()
    local out={}
    for _,l in ipairs(shown(world)) do out[#out+1]=string.format("%.17g %.17g %.17g %.17g",unpack(ends(l))) end
    table.sort(out)
    return out
end
local split=runs({line("walk",true,100,0,500,0),line("walk",false,200,300,600,300)})
local partial=runs({line("walk",true,100,0,500,0,5000,0,200,300,600,300)})
assert(#split>3 and table.concat(split,";")==table.concat(partial,";"))
local project = C_Map.GetMapPosFromWorldPos
function C_Map.GetMapPosFromWorldPos(c, v, map)
    if map ~= 901 then return project(c, v, map) end
    local _, p = project(c, v, 900)
    if p then return 901, CreateVector2D(1 - p.x, p.y) end
end

route(nil)
route({line("ride",false,0,600,0,400)})
update()
assert(ends(shown(world)[1])[1]==200)
route({line("ride",false,0,420,0,200)})
SHOWN=901
update(1/60)
assert(ends(shown(world)[1])[1]==710)
SHOWN,STEP=900,1
route({way})
assert(#shown(mini)==2)
update(.001)
assert(#shown(world)==2)
update(.05)
route(nil)
route({way,later})
MAPSHOWN=false
update()
MAPSHOWN=true
world:OnShow()
update(.001)
assert(#shown(world)==3)
ROTATE,FACING="1",nil
tick()
assert(#shown(mini)==0)
ROTATE,FACING="0",0

local way2=line("ride",true,50,-50,50,-100)
marks={mark(50,-100)}
route({line("ride",true,50,0,50,-100),later},marks)
update() tick()
draws,placed=DRAWS,PLACED
tick() tick()
assert(draws==DRAWS)
route({way2,later},marks)
update()
assert(PLACED==placed+2)
way2.from=false
tick() update()
assert(not has(world,500,-400,525,-380) and #shown(world)==2)
way2.from=true
tick() update()
local secret={secret=true}
PLAYER={secret,secret,1}
tick() update()
assert(not WCPins.routeError and not WCPins.routeMapError and #shown(mini)==0 and #shown(world)==2)
PLAYER,ROTATE,FACING=player,"1",secret
tick()
assert(not WCPins.routeError and #shown(mini)==0)
ROTATE,FACING="0",0
tick()
Minimap.visible,PLAYER=false,{10,10,1}
draws=DRAWS
tick()
assert(DRAWS==draws)
Minimap.visible,PLAYER,STEP=true,player,0

OLD=line("ride",true,50,0,50,-100)
NEW=line("ride",true,0,60,80,60,120,0)
route({OLD})
NOW=NOW+1
tick() update()
local function poly(frame)
    local p={}
    for _,l in ipairs(shown(frame)) do
        local e=ends(l)
        if #p==0 then p[1]={e[1],e[2]} end
        p[#p+1]={e[3],e[4]}
    end
    return p
end
local function on(p,path)
    for i=2,#path do
        local a,b=path[i-1],path[i]
        local dx,dy=b[1]-a[1],b[2]-a[2]
        local x,y=p[1]-a[1],p[2]-a[2]
        local len=dx*dx+dy*dy
        local t=len==0 and 0 or math.max(0,math.min(1,(x*dx+y*dy)/len))
        if dist(x-t*dx,y-t*dy)<1e-6 then return true end
    end
end
local function same(a,b)
    assert(#a>0 and #b>0)
    for _,p in ipairs(a) do assert(on(p,b)) end
    for _,p in ipairs(b) do assert(on(p,a)) end
end
local function apart(a,b)
    local d=0
    for i=1,math.min(#a,#b) do d=math.max(d,dist(a[i][1]-b[i][1],a[i][2]-b[i][2])) end
    return d
end
local before={poly(mini),poly(world)}
route({NEW})
local frames={{poly(mini)},{}}
update(.016)
frames[2][1]=poly(world)
for i=2,22 do
    NOW=NOW+1/60
    tick() update(1/60)
    frames[1][i],frames[2][i]=poly(mini),poly(world)
end
NOW=NOW+1
route({NEW})
NOW=NOW+1
tick() update()
for k,frame in ipairs({mini,world}) do
    local seq=frames[k]
    same(seq[1],before[k])
    same(seq[#seq],poly(frame))
    local span,step=0,nil
    for i=2,#seq do
        span=math.max(span,apart(seq[1],seq[i]))
        if #seq[i-1]==#seq[i] then step=math.max(step or 0,apart(seq[i-1],seq[i])) end
    end
    assert(step and step<=span/10+1e-9)
end
local made=function(mini, world)
        local function tick() mini.OnUpdate(mini, 1 / 60) end
        local route = WCPins.Route
        local old, new = { OLD }, { NEW }
        -- (the morph run through once, so the pools and buffers have grown, then again to the same frame)
        for pass = 1, 2 do
            NOW = NOW + 1
            route(old, nil)
            NOW = NOW + 1
            tick() world.OnUpdate(world, 0.2)
            route(new, nil)
            for f = 1, pass == 1 and 30 or 3 do
                NOW = NOW + 1 / 60
                tick() world.OnUpdate(world, 0.016)
            end
        end
        -- Warm the Lua stack after collection before measuring one frame.
        collectgarbage() collectgarbage("stop")
        unpack({}, 1, 7900)
        local function deep(n) if n > 0 then return deep(n - 1) + 0 end return 0 end
        deep(200)
        local before = collectgarbage("count")
        NOW = NOW + 1 / 60
        tick() world.OnUpdate(world, 0.016)
        local made = collectgarbage("count") - before
        collectgarbage("restart")
        return made
    end
assert(made(mini,world)<=0)
NOW=NOW+1
local flight=line("flight",false,150,0,150,100)
flight.later=true
route({line("walk",true,150,0),flight},{mark(150,0)})
NOW=NOW+1
tick()
local function dashes()
    local ds,starts={},{}
    for _,l in ipairs(shown(mini)) do
        if rgba(l,1,.82,0) then
            local e=ends(l)
            ds[#ds+1]=e
            starts[#starts+1]=e[2]
        end
    end
    table.sort(starts)
    return ds,starts
end
local ds,starts=dashes()
assert(#ds>0)
for i=2,#ds-1 do
    local e=ds[i]
    assert(math.abs(dist(e[1]-e[3],e[2]-e[4])-5.6)<=1e-6)
end
for i=3,#starts-1 do assert(math.abs(starts[i]-starts[i-1]-9.6)<=1e-6) end
flights=0
for _,l in ipairs(shown(mini)) do if rgba(l,.55,.78,1) then flights=flights+1 end end
assert(flights==1)
NOW=NOW+.1
tick()
local _,after=dashes()
local moved={}
for i=1,math.min(#starts,#after) do
    local d=after[i]-starts[i]
    if math.abs(d)<4.8 then moved[#moved+1]=d end
end
assert(#moved>0)
for i=2,#moved-1 do assert(math.abs(moved[i]-.67*9.6*.1)<=1e-6) end
update()
local drawn={}
for _,frame in ipairs({mini,world}) do
    for _,pieces in ipairs({linesOf(frame),texturesOf(frame)}) do
        assert(#pieces>0)
        for _,t in ipairs(pieces) do
            assert(not t.colour and t.snap==false and t.bias==0)
            assert(t.texture:find("RouteLine") or t.texture:find("RouteDot"))
            drawn[#drawn+1]=t
        end
    end
end
local nf,nl,nt=#FRAMES,#LINES,#TEXTURES
reload()
route=WCPins.Route
update()
assert(#FRAMES==nf and #LINES==nl and #TEXTURES==nt)
for _,t in ipairs(drawn) do assert(t.shown) end
route(nil) update()
for _,t in ipairs(drawn) do assert(not t.shown) end

STEP=1
CLIPS=0
local clip=WCPins.Clip
function WCPins.Clip(...) CLIPS=CLIPS+1 return clip(...) end
PLAYER={0,0,1}
route({line("walk",false,1000,0,11000,0)})
assert(CLIPS==1)
tick()
assert(CLIPS==1 and #dashes()==0)
PLAYER[1],NOW,STEP=6000,0,0
tick()
ds=dashes()
assert(CLIPS==2 and #ds>0)
local top,n=5000*.35,0
for i=1,math.ceil((top+68)/9.6) do
    local hi=top-i*9.6
    local lo=hi-5.6
    if lo<68 and hi> -68 then
        n=n+1
        assert(dist(ds[n][2]-math.min(hi,68),ds[n][4]-math.max(lo,-68))<1e-8)
    end
end
assert(n==#ds)
route(nil) update()
assert(not rawget(mini,"OnUpdate") and #shown(mini)==0 and #shown(world)==0 and #marksOf(mini,9)==0)
for _,t in ipairs(texturesOf(world)) do assert(not t.at) end
PLAYER,NOW={0,0,1},100
local path={25,14,45,20,65,24,85,30,105,36,125,42,145,48,165,54,185,60}
local a,b=line("walk",true,10,4,unpack(path)),line("walk",true,unpack(path))
for i=1,250 do
    NOW=NOW+1/60
    route({i%2==1 and a or b})
    tick() update(1/60)
end
local function segments(f)
    local n=0
    for _,l in ipairs(LINES) do if l.parent==f then n=n+1 end end
    return n/2
end
assert(segments(mini)<=60 and segments(world)<=120)
route(nil) update()
