local random=math.random
local function path(points,speed)
    local legs,t,prev={},0
    for i=1,#points+1 do
        local p=points[(i-1)%#points+1]
        if prev then
            t=t+dist(p[1]-prev[1],p[2]-prev[2])/speed
        end
        legs[#legs+1]={t,p}
        t=t+p[3]
        legs[#legs+1]={t,p}
        prev=p
    end
    return function(at)
        at=at%t
        local lo,hi=1,#legs
        while hi-lo>1 do
            local j=math.floor((lo+hi)/2)
            if legs[j][1]<=at then lo=j else hi=j end
        end
        local a,b=legs[lo],legs[hi]
        local u=(at-a[1])/(b[1]-a[1])
        local x,y=a[2][1],a[2][2]
        return x+(b[2][1]-x)*u,y+(b[2][2]-y)*u,a[2]~=b[2]
    end
end
local lives={}
local function add(n,pts,born,died)
    lives[#lives+1]={npc=n,guid=string.format("Creature-0-1-1-1-%d-%010X",n,#lives+1),
        at=path(pts,2.5),ring=uniform(27.5,29.6),born=born or 0,died=died or math.huge,seen={}}
end
add(101,{{800,500,1}})
add(102,{{820,560,1}})
add(102,{{760,470,1}})
add(201,{{640,560,2},{760,560,2},{760,620,2},{640,620,2}})
add(202,{{880,420,20},{900,450,0},{930,452,25},{900,450,0}})
for i=1,4 do
    local pts={}
    for j=1,12 do pts[j]={uniform(600,680),uniform(380,430),uniform(2,25)} end
    add(301,pts,i==4 and 960 or nil,i==3 and 900 or nil)
end
for i=0,5 do add(900+i,{{1000+6*i,700+4*(i%2),1}}) end
local stops={{800,520},{700,590},{640,405},{900,430},{1010,690},{760,480},{660,600},
             {620,380},{700,440},{840,560},{930,452},{600,520},{720,360},{1000,640}}
local pts={}
for i=1,minutes*3+8 do
    local p=stops[random(#stops)]
    pts[i]={p[1]+uniform(-15,15),p[2]+uniform(-15,15),uniform(0,20)}
end
local player,lines=path(pts,7),{}
for s=0,1 do
    local t0=s*minutes*30
    local t,look,num,lx,ly=t0,t0,0
    local function write(r) lines[#lines+1]=M.Line(r,math.floor(t-t0)) end
    local h=trusted(22)
    h.time=1700000000+t0
    write(h)
    write{kind="rungs",rows={{spell=9001,min=0,max=30}}}
    for _,l in ipairs(lives) do l.shown,l.bits,l.num=false,nil,nil end
    while t<t0+minutes*30-1e-9 do
        local px,py=player(t)
        local x,y=px/1600*1000,py/1100*1000
        if t>=look then
            look=t+.5
            if not lx or dist(x-lx,y-ly)>5 then
                lx,ly=x,y
                write{kind="at",map=85,x=round(x,1000),y=round(y,1000)}
            end
        end
        local cull=random()<.2/240
        for _,l in ipairs(lives) do
            local cx,cy,moving=l.at(t)
            local d=dist(cx-px,cy-py)
            local bits=(d<=l.ring+noise(.1) and 9 or 0)+(d<=9.5+noise(.1) and 6 or 0)
            local within=d<=30+uniform(.8,3.7) and 1 or 0
            local function edge(k,near,dead)
                if not l.num then
                    num=num+1 l.num=num
                    write{kind="life",life=num,npc=l.npc,guid=l.guid}
                end
                write(calm{kind="edge",edge=k,npc=l.npc,life=l.num,near=near,dead=dead or false,loading=false,mine=false,
                    map=85,x=round(x,1000),y=round(y,1000),ms=500000+math.floor(t*1000),
                    speed=moving and 2.5 or 0,runspeed=7,range={[9001]=within}})
                l.within=within
            end
            if t<l.born or t>=l.died then
                if l.shown then l.shown=false edge("out",bits,true) end
            elseif l.shown then
                l.seen[#l.seen+1]=t
                if d>40.3+noise(.5) then l.shown=false edge("out",d>l.ring and 0 or bits)
                elseif cull then edge("out",bits) edge("in",bits)
                elseif random()<.2/90 then l.shown=false l.back=t+uniform(1,4) edge("out",bits)
                elseif bits~=l.bits then l.bits=bits edge("near",bits)
                elseif within~=l.within then edge("range",bits) end
            elseif d<=41.2+noise(.5) and t>=(l.back or 0) then l.shown,l.bits,l.back=true,bits,nil edge("in",bits) end
        end
        t=t+.2
    end
end
local f,scope=T.Facts()
R.Read(table.concat(lines,"\n"),function(rec,t)
    if rec.kind=="session" then scope=rec.time end
    T.Add(f,rec,t,scope,45)
end)
local m,S=G.Map(1600,1100),G.SHAPE
for _,group in ipairs({{101},{102},{201},{202},{301},{900,901,902,903,904,905}}) do
    local standing=group[1]<200 or group[1]==900
    local places={}
    for _,npc in ipairs(group) do
        local p=T.Places(f,85,m,npc)
        assert(not standing or not p.moved,npc)
        local tiers=p.movers and T.Tiers(f,85,m,npc,p.movers,noop)
        for _,s in ipairs(p.spots) do places[#places+1]=s end
        for _,a in ipairs(p.areas) do places[#places+1]={shape=T.Shape(a)} end
        if tiers and tiers.weak then places[#places+1]={shape=tiers.weak} end
    end
    local function drawn(x,y)
        x,y=(math.floor(x/S)+.5)*S,(math.floor(y/S)+.5)*S
        for _,p in ipairs(places) do
            if p.shape then
                if G.InShape(p.shape,x,y) then return true end
            elseif dist(p.x-x,p.y-y)<=p.r+S*.71 and x>=math.floor((p.x-p.r)/S)*S and x<(math.floor((p.x+p.r)/S)+1)*S
                and y>=math.floor((p.y-p.r)/S)*S and y<(math.floor((p.y+p.r)/S)+1)*S then return true end
        end
    end
    if standing then
        for _,seen in ipairs({true,false}) do
            local n,hit=0,0
            for _,l in ipairs(lives) do
                if (l.npc==group[1] or group[1]==900 and l.npc>=900) and #l.seen>0 then
                    local function count(t)
                        n=n+1
                        if drawn(l.at(t)) then hit=hit+1 end
                    end
                    if seen then for j=1,#l.seen,5 do count(l.seen[j]) end
                    else for t=l.seen[1],l.seen[#l.seen] do count(t) end end
                end
            end
            assert(hit>=.99*n,group[1].." recall "..hit.."/"..n)
        end
    end
end
