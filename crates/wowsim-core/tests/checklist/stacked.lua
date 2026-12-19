local run,seed=RUN_INDEX,SEED
math.randomseed(seed)
local T,N=1600/3,64
local cs=T/N
local heights=run%5~=0
local east,south,side,low=uniform(100,400),uniform(100,400),uniform(20,120),uniform(-30,30)
local stack={}
local function ground(_,x,y)
    local i,j=math.floor(x/T),math.floor(y/T)
    local spread,floors={},{}
    for a=0,N-1 do for b=0,N-1 do
        local e,s=5000-(j*T+(b+.5)*cs),5000-(i*T+(a+.5)*cs)
        local k=a*N+b+1
        spread[k]="\0"
        if east<=e and e<=east+side and south<=s and s<=south+side then
            spread[k]=string.char(100)
            floors[k]={low,low+100}
            stack[i..":"..j..":"..k]={e,s}
        end
    end end
    return string.rep("\1",N*N),i*T,j*T,cs,N,table.concat(spread),heights and floors or nil
end
local points={}
local function point(e,s,z,ze)
    points[#points+1]={kind="at",map=7,x=round(e/600*1000,1),y=round(s/600*1000,1),z=round(z,10),ze=ze}
end
if run%5==1 then
    local n=math.floor(side/cs)+1
    for a=0,n do for b=0,n do
        for _,z in ipairs({low,low+100}) do point(east+a*cs,south+b*cs,z,0) end
    end end
elseif run%5~=2 then
    for i=1,math.random(0,40) do
        point(east+uniform(-30,side+30),south+uniform(-30,side+30),pick(low,low+100,low+50)+uniform(-20,20),pick(0,.02,2))
    end
end
local old,head=math.floor(#points/2),trusted(SCHEMA)
head.time=100
local events={{100,head}}
for i=1,old do events[i+1]={100+i,points[i]} end
chunk(events,old+1)

function stacked()
    local src=C.Sources
    src.HasGround=function() return true end
    src.Ground=ground
    src.Reach=function() return {got={},Step=function() return true end} end
    C.Read()
    RUN()
    if run%5==1 then
        local lift,base,extra=G.Lifted,debugprofilestop,0
        debugprofilestop=function() return base()+extra end
        G.Lifted=function(...) if not HIT then HIT=true extra=4 end return lift(...) end
    elseif run==0 then
        local reach,tiles=src.Reach,G.Tiles
        src.Reach=function() return {got={},Step=function() end} end
        G.Tiles=function() error("enumerated tiles without reach") end
        C.Walk(7)
        RUN()
        assert(C.LoadLog.terrain.partial and not next(C.Off(7)))
        G.Tiles,src.Reach=tiles,reach
        src.Ground=function(_,x,y)
            local i,j=math.floor(x/T),math.floor(y/T)
            if i==9 and j==9 then return end
            return "\3",i*T,j*T,T,1,"\0"
        end
        C.Walk(9)
        RUN()
        local m,want=C.Map(9),{}
        for c=0,m.cols*m.rows-1 do
            if c%m.cols*G.CELL>=5000-9*T or math.floor(c/m.cols)*G.CELL>=5000-9*T then want[c]="unreachable" end
        end
        assert(C.LoadLog.terrain.partial)
        equal(C.Off(9),want,"missing tile")
        src.Ground=ground
    end
    C.Walk(7)
    local m=C.Map(7)
    if run%5==1 then
        RUN(function() return HIT end)
        assert(HIT and not C.LoadLog.terrain,"floor replay was not interrupted")
        for c=0,m.cols*m.rows-1 do assert(C.Level(7,c)==nil) end
    else RUN() end
    LIVE(head)
    for i=old+1,#points do NOW=1999+i-old LIVE(points[i]) end
    NOW=2002+#points-old
    RUN()
    local t=C.LoadLog.terrain
    assert(not t.partial and t.waitMS>=0 and t.workMS>=t.maxMS and t.maxMS>=t.peakMS and t.peakMS>0 and t.peakPhase)
    local function span(x)
        return math.floor((x-cs/2)/G.CELL),math.ceil((x+cs/2)/G.CELL)-1
    end
    local cells={}
    for _,p in pairs(stack) do
        local e,s=p[1],p[2]
        local left,right=span(e)
        local top,bottom=span(s)
        for _,z in ipairs({low,low+100}) do
            local seen
            for k,r in ipairs(points) do
                local d=math.sqrt((r.x*.6-e)^2+(r.y*.6-s)^2+(r.z-z)^2)
                if d+math.sqrt(2*600^2)/2000+cs/math.sqrt(2)+r.ze+.05<=G.REACH then
                    seen=k<=old and 100+k or 1999+k-old
                    break
                end
            end
            for row=top,bottom do
                for col=left,right do
                    local c=row*m.cols+col
                    local v=cells[c] or {total=0,left=0}
                    cells[c]=v
                    v.total=v.total+1
                    if seen then v.when=math.max(v.when or 0,seen) else v.left=v.left+1 end
                end
            end
        end
    end
    local states={}
    for c=0,m.cols*m.rows-1 do
        local want,got=cells[c],C.Level(7,c)
        if want then
            if want.left>0 then want.when=nil end
            if not heights then want={} end
        end
        equal(got,want,"level "..c)
        if got then states[not next(got) and "unknown" or got.when and "answered" or "open"]=true end
    end
    local made=({[0]="unknown","answered","open"})[run%5]
    assert(not made or states[made],made)
    return states
end
