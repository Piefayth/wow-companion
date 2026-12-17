-- Bind the Arrow test game's frames to the shipped scheduler and map packages.
local T,p,f = WC.Travel,Player,ARROW_FRAME
local runner = Made[#Made]
local layer,words
for _,w in ipairs(Made) do
    if w.kind=="Texture" and not layer then layer=w end
    if w.kind=="FontString" and not words then words=w end
end
f.IsVisible=f.IsShown
function f:GetEffectiveAlpha() return self.alpha end
date=os.date
WC.Problem=error
T.Game.CanLoad=available
T.Game.LoadAddOn=loadPackage
T.Game.Inflate=inflate
function UnitFactionGroup() return p.side end
function UnitIsGhost() return p.ghost end
C_DeathInfo={GetCorpseMapPosition=function() return {GetXY=function() return 0,0 end} end}
Harvest={Height=function(done) done(p.z,p.ze) return true end}
local home,replaying
function WC.Arrow.Jumps() if home then return {home} end end
local start=clock()
function debugprofilestop() return Clock + clock()-start end
function GetTimePreciseSec() return debugprofilestop()/1000 end
local function set(q)
    p.cont,p.north,p.west,p.z,p.ze=q.c,q.x,q.y,q.z,q.ze
    p.run,p.swim=q.run or p.run,q.swim or p.swim
end
function begin(r)
    replaying=r.samples~=nil
    if r.samples then
        r.from,r.to=r.samples[1],r.samples[#r.samples]
        r.run,r.swim=r.from.run,r.from.swim
    end
    p.run,p.swim,p.side,p.ghost=r.run,r.swim or 4.72,r.side,r.ghost or false
    set(r.from)
    home=r.home
    WowCompanionNavKnown={}
    for _,n in ipairs(r.known or {}) do WowCompanionNavKnown[n]=true end
    Maps[3000]={cont=r.to.c,north0=r.to.x,west0=r.to.y,name=r.name}
    start=clock()
    assert(PROVIDED.aim(3000,0,0,r.name,r.to)~="rejected")
end

-- Unsliced counterfactuals run *after* the drive so no observer warms a cold map.
function compare(r)
    local speeds={run=r.move=="mount" and 14 or r.run,swim=r.swim or 4.72,ghost=r.ghost}
    local function quote(to,side,knows,jumps)
        local job=T.Plan(r.from,to,knows,speeds,{},side,jumps)
        while not job.Step(function() return true end) do end
        return job.legs
    end
    local to={c=r.to.c,x=r.to.x,y=r.to.y,z=r.to.z,ze=r.to.ze,point=not r.ghost and r.to or nil}
    local best=quote(to,r.side,function(n) return not r.ghost and WowCompanionNavKnown[n] end,
                     r.home and {r.home})
    local ground,via,lower
    if r.direct or r.via then
        -- A straight line at maximum speed already rules out most unassisted walks.
        if r.from.c==r.to.c then lower=math.sqrt((r.from.x-r.to.x)^2+(r.from.y-r.to.y)^2)/math.max(r.run,speeds.swim) end
        if r.from.c==r.to.c and (not r.direct or lower<=r.direct) then ground=quote(to) end
        if r.via then
            local walk=quote(r.via)
            if walk then via=walk.seconds+T.TransportEstimate(303,1,2) end
        end
    end
    local function contact(q)
        local hold={}
        while not T.Load(q.c,q.x,q.y,hold) do end
        local surface,why=T.Locate(q.c,q.x,q.y,q.z,nil,q.ze)
        if not surface then return why end
        return surface.off and "projected" or "exact"
    end
    return {origin=contact(r.from),goal=contact(T.Data.entrances[to.c] or to),
            best=best and best.seconds,ground=ground and ground.seconds,direct=r.direct or via,
            drops=best and best.drops,lower=lower}
end

local last,seq,action,at,summary,crossing,corner
local function water(surface)
    -- Walk's test mesh API, read only. Remaining wet yards include later stretches.
    local tile=T.Mesh.adt(surface.c,T.Maps[surface.c],surface.a,nil,"mesh")
    return tile.pw[surface.p]
end
local function itinerary(way)
    if not last or last.legs~=way.legs then seq=(seq or 0)+1 end
    last=way
    local steps={}
    action=nil
    for i=way.walks+1,#way.legs do
        local leg=way.legs[i]
        if leg.kind~="walk" then
            action=action or leg
            steps[#steps+1]=leg.kind..(leg.transport or leg.transfer or leg.to.node or "")
        end
    end
    summary=#steps>0 and table.concat(steps,"/") or "walk"
end

function tick(time,dt,facing,speed)
    Clock,p.time,p.facing,p.speed=time*1000,math.floor(time),facing,speed
    start=clock()
    f:OnUpdate(dt)
    local split=clock()
    local a,_,issue,_,o=WC.Arrow.Observation()
    local way=a.way
    -- the needle's point when it is a vertex of the mesh (a corner, or a point of the path made of one): the body
    -- walks onto it as that vertex
    corner=nil
    local c1=way and way.corners and way.corners[1]
    if c1 and c1.ca and c1[1]==o[23] and c1[2]==o[24] then corner=c1 end
    for _,q in ipairs(not corner and way and way.path or {}) do
        if q.ca and q.x==o[23] and q.y==o[24] then corner={q.x,q.y,ca=q.ca,cx=q.cx,cz=q.cz} break end
    end
    -- (or the walk's end, a place made on the mesh: on its polygon by identity)
    local e=way and way.walk and way.walk.endpoint
    if not corner and e and e.a and e.x==o[23] and e.y==o[24] then corner={e.x,e.y,a=e.a,p=e.p} end
    local text=not o[3] and words:GetText() or nil
    local change
    if way and way~=last then
        change=way.change
        itinerary(way)
    end
    local drawn=ROUTES[#ROUTES]
    local line=drawn and drawn.lines and drawn.lines[1] or nil
    local head=line and line.pts[1]
    local linked=head and line.from and line.c==p.cont and head.x==o[23] and head.y==o[24]
    -- Snapshot before the next job can publish a replacement.
    local before=clock()
    if runner:IsShown() then runner:OnUpdate(dt) end
    local jobs=clock()-before
    if not at and o[3] and not replaying then
        at=T.Locate(p.cont,p.north,p.west,p.z,nil,p.ze)
    end
    return {angle=o[3],x=o[23],y=o[24],mode=o[2],issue=issue or text or o[10] or nil,reason=o[12],
            seq=way and seq,route=way and summary,quote=way and way.legs.seconds,left=way and way.left,change=change,
            action=way and action and action.kind,lx=head and head.x,ly=head and head.y,
            linked=not not linked,alpha=layer.alpha,arrow=split-start,jobs=jobs,busy=runner:IsShown(),
            wet=at and not at.off and water(at) or false}
end

function pose(q)
    set(q)
    at=nil
    if q.z then Harvest.HeightSample=q end
end
function sight(x,y)
    if at and not at.off and x then
        local clear,t=T.Sight(p.cont,at,p.north,p.west,x,y)
        return clear,t
    end
end
function move(x,y,run)
    p.run=run
    -- A surveyed passage is traversable between its lips even where the baked mesh is split.
    local link=action and action.kind=="passage" and T.Data.passages[action.to.passage]
    if link and T.InPassage(at,p.north,p.west,link,p.z,p.ze,crossing==link) then
        local inside,z=T.InPassage(nil,x,y,link,nil,nil,true)
        if inside then
            p.north,p.west,p.z,p.ze=x,y,nil,nil
            at,crossing=T.Locate(p.cont,x,y,z),link
            return x,y
        end
        local b=action.to
        local s=link.stops[3-b.stop]
        if (x-b.x)*(b.x-s.x)+(y-b.y)*(b.y-s.y)>=0 then
            local bat=T.Locate(p.cont,b.x,b.y,b.z)
            local q=bat and not bat.off and T.Advance(bat,x,y)
            if q then
                crossing=nil
                at=q
                p.north,p.west,p.z,p.ze=x,y,nil,nil
                return x,y
            end
        end
    end
    if not at or at.off then return nil,nil,"no contact" end
    -- The needle's point when it is made on the mesh (a corner's vertex, the walk's end) is reached by that identity.
    local to=corner and x==corner[1] and y==corner[2] and corner or nil
    local open,_,a,b=T.Sight(p.cont,at,p.north,p.west,x,y,nil,to)
    local q
    if open then
        q={c=p.cont,dataset=at.dataset,a=a,p=b,x=x,y=y,ca=to and to.ca,cx=to and to.cx,cz=to and to.cz}
    else
        -- Else the body moves along the surface (Detour's moveAlongSurface: T.Locate from the place it stands on,
        -- through portals, else slid along its polygon to the point nearest). A body's floating position along a wall
        -- can stand a rounding outside the wall's line, where an exact ray from it is stopped.
        q=T.Locate(p.cont,x,y,nil,at)
        if not q or q.off then return nil,nil,"ray stopped" end
        if to and to.p and q.a==to.a and q.p==to.p then q.x,q.y=x,y end
        x,y=q.x,q.y
    end
    if x==p.north and y==p.west then return nil,nil,"ray stopped" end
    crossing=nil
    at=q
    p.north,p.west,p.z,p.ze=x,y,nil,nil
    return x,y
end
function board()
    local to,cost=action.to,action.seconds
    if action.kind=="jump" then home=nil end
    if action.kind=="flight" then
        p.taxi=true
        f:OnUpdate(1/60)
        p.taxi=false
    else
        f:OnEvent("LOADING_SCREEN_ENABLED")
    end
    set(to)
    if action.kind~="flight" then f:OnEvent("LOADING_SCREEN_DISABLED") end
    at,action,last=nil,nil,nil
    return to.x,to.y,cost
end
