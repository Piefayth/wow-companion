local impl, frame, p = PROVIDED, ARROW_FRAME, Player
local textures, labels, crown = {}, {}
for i,w in ipairs(Made) do
    if w.kind=="Texture" then textures[#textures+1]=w
    elseif w.kind=="FontString" then labels[#labels+1]=w
    elseif i>1 and w.kind=="Frame" then crown=crown or w end
end
local words, label = unpack(labels)
local body, shine = unpack(textures)
local function shown() return body.shown and shine.shown end
local function step() frame:OnUpdate(.016) end
local function distance(x,y) return math.sqrt(x*x+y*y) end
local function offset(a) return math.abs(math.atan2(math.sin(a),math.cos(a))) end
local function cell(t,row)
    assert(#t.coords==8)
    local u,v,l,b,r,y,x,h=unpack(t.coords)
    local cu,cv=(u+x)/2,(v+h)/2
    assert(math.abs(cu-(l+r)/2)<=1e-9 and math.abs(cv-(b+y)/2)<=1e-9)
    local q,s=cu*row-.5,cv*row-.5
    local col,line=math.floor(q+.5),math.floor(s+.5)
    assert(math.abs(q-col)<=1e-6 and math.abs(s-line)<=1e-6)
    assert(math.abs(distance(r-u,y-v)-1/row)<=1e-9 and math.abs(distance(l-u,b-v)-1/row)<=1e-9)
    return line*row+col,math.atan2(y-v,r-u)
end
local tilt = math.sin(math.rad(52))
local function heading()
    assert(body.alpha==shine.alpha and (body.alpha==1 or body.alpha==.65 or body.alpha==nil))
    local i,turn=cell(body,4)
    local j,light=cell(shine,8)
    i=i+(tonumber(body.texture:match("Body(%d)%-5$"))-1)*16
    assert(i==j and math.abs(light-turn)<=1e-9)
    assert(math.abs(turn)<=math.pi/64/tilt+1e-9)
    local th=2*math.pi*i/64
    return th+turn*(math.cos(th)^2*tilt^2+math.sin(th)^2)/tilt
end
Maps[1440]={cont=1,north0=3000,west0=2000,name="Ashenvale"}
Maps[1429]={cont=0,north0=-9000,west0=500,name="Elwynn Forest"}
Maps[2000]={cont=2,north0=0,west0=0}
local secret = setmetatable({secret=true}, {__index=function() error("secret read") end})
local world = C_Map.GetWorldPosFromMapPos
C_Map.GetWorldPosFromMapPos = function() return 1, secret end
assert(PROVIDED.aim(1440, 50, 50, "unreadable")=="rejected")
C_Map.GetWorldPosFromMapPos = world
assert(PROVIDED.aim(1440, 50, 50, "test"))
Player.north, Player.speed, Player.run = secret, secret, secret
ARROW_FRAME:OnUpdate(0.016)
Player.north, Player.speed, Player.run = 0, nil, nil
Player.taxi = secret
ARROW_FRAME:OnUpdate(0.016)
assert(ARROW_FRAME.alpha == 0)
Player.taxi = false
PROVIDED.release()

math.randomseed(7)
local random=math.random
local function angle() return random()*2*math.pi end
local function draw()
    local id=random(20)
    local map=id<=17 and 1440 or id<=19 and 1429 or 2000
    local x,y=random()*100,random()*100
    if random()<.03 then return {map=999,x=x,y=y} end
    local near=random()<.1
    local n,w=3000-y/100*1000,2000-x/100*1000
    local t={map=map,x=x,y=y,n=n,w=w}
    if map~=1440 then t.north,t.west=random()*10000-5000,random()*10000-5000
    elseif near then
        local a,r=angle(),.5+random()*11.5
        t.north,t.west=n+r*math.cos(a),w+r*math.sin(a)
    else t.north,t.west=n+random()*6000-3000,w+random()*6000-3000 end
    t.facing=angle()
    local odd=random()
    if odd<.05 then t.facing=nil
    elseif odd<.08 then t.facing={secret=true}
    elseif odd<.11 then t.north=nil
    elseif map==1440 then t.taxi,t.release=random()<.05,random()<.05 end
    return t
end
local function aim(i,t)
    local text="place "..i
    if t.map==999 then
        local visible,before=frame.shown,label.text
        assert(impl.aim(t.map,t.x,t.y,text)=="rejected" and visible==frame.shown and before==label.text)
        return
    end
    assert(impl.aim(t.map,t.x,t.y,text)=="accepted" and frame.shown and label.text==text,i)
    p.cont,p.taxi,p.north,p.west,p.facing=1,false,t.north,t.west,t.facing
    step()
    assert(not shown() and WC.Arrow.At()==nil,"raw bearing escaped before a route")
    if not p.north then assert(frame.alpha==0) return end
    if t.map~=1440 or type(t.facing)~="number" then return end
    WALK_MODE="straight"
    RunJobs()
    step()
    local dn,dw=t.n-p.north,t.w-p.west
    assert(shown() and offset(p.facing+heading()-math.atan2(dw,dn))<=.001,i)
    assert(words.text==math.floor(distance(dn,dw)).." yd",i)
    if t.taxi then
        local flight=textures[#textures]
        p.taxi=true
        step()
        assert(not shown() and flight.shown and frame.alpha==1)
        p.taxi=false
        step()
        assert(not flight.shown and frame.alpha==1 and label.text==text)
    end
    if t.release then impl.release() assert(not frame.shown) end
end
-- Draw before running any jobs so both VMs agree on every release boundary.
local cases={}
for i=1,2000 do cases[i]=draw() end
local active=...
for i,t in ipairs(cases) do
    if i>1 and cases[i-1].release then active=not active end
    if active then
        aim(i,t)
        TRACES, ROUTES, FROM_Z = {}, {}, {}
    end
end
if not active then return false end
for _,look in ipairs({"Broad","Arrowhead"}) do
    assert(WC.Arrow.Look(look)==look)
    assert(body.texture:match(look.."Body%d%-5$") and shine.texture:match(look.."Shine%-5$"))
end
assert(WC.Arrow.Look("Barbed")=="Arrowhead" and body.blend=="BLEND" and shine.blend=="ADD")
local stops={{0,.42,.52,.62},{.35,.50,.50,.48},{.7,.84,.58,.30},{1,.98,.82,.50}}
local function warm(w)
    for i=2,#stops do
        local a,b=stops[i-1],stops[i]
        if w<=b[1] then
            local t=(w-a[1])/(b[1]-a[1])
            local c={}
            for j=2,4 do c[j-1]=a[j]+(b[j]-a[j])*t end
            return c
        end
    end
end
for i=1,400 do
    impl.aim(1440,50,50,"x")
    assert(not crown.shown)
    p.cont,p.taxi,p.north,p.west,p.facing=1,false,2400,1400,angle()
    local ways={}
    for k=1,12 do
        local r=random()
        if r>=.3 then ways[k]={w=r>.4 and random() or 0,notched=random()<.2 or nil}
        elseif r>=.15 then ways[k]={unknown=true} end
    end
    local centre=random()<.3 and "done" or nil
    impl.crown(ways,centre)
    step()
    assert(crown.shown and textures[27].shown==(centre=="done"))
    for k=1,12 do
        local bar,notch,way=textures[2*k+1],textures[2*k+2],ways[k]
        if not way then assert(not bar.shown and not notch.shown)
        else
            assert(bar.shown and offset(bar.rotation+(k-1)*math.pi/6+p.facing)<=1e-9)
            local tex=way.unknown and "CrownHollow-1" or "CrownBar"..(1+math.min(4,math.floor(way.w*5))).."-1"
            local col=way.unknown and {.78,.66,.45} or warm(way.w)
            assert(bar.texture:sub(-#tex)==tex and notch.shown==(way.notched or false))
            for j=1,3 do assert(math.abs(bar.colour[j]-col[j])<=1e-9) end
        end
    end
end
p.north=nil
step()
assert(crown.alpha==0)
p.north=2400
step()
assert(crown.alpha==1)
impl.release()
assert(not crown.shown and impl.crown({})==nil and not crown.shown)

local org,tb=WowCompanionNavData.nodes[23],WowCompanionNavData.nodes[22]
Maps[3000]={cont=1,north0=-1100,west0=30,name="Mulgore"}
local px,py=org.x+30,org.y+40
p.cont,p.north,p.west,p.facing,p.taxi,p.speed=1,px,py,0,false,0
WALK_MODE="none"
local function at(n,w)
    return shown() and offset(math.atan2(w-p.west,n-p.north)-p.facing-heading())<.001
end
local function straight()
    return at(-1100,30) and words.text==math.floor(distance(p.north+1100,p.west-30)).." yd"
end
local function flight()
    return at(org.x,org.y) and words.text:match("fly to Thunder Bluff, Mulgore$")
end
local function runnableJobs()
    for _, j in ipairs(Jobs) do
        if not Fight or CombatJobs[j] then return true end
    end
    return false
end
local function settle(slice)
    local prev, last
    for _ = 1, 120 do
        step()
        RunJobs(slice)
        local r = ROUTES[#ROUTES]
        local drawn = r and r.lines and #r.lines or 0
        local ang = shown() and string.format("%.6f", heading()) or ""
        last = table.concat({ tostring(shown()), tostring(frame.alpha), ang, tostring(words.text), drawn, PLANS }, ":")
        if not runnableJobs() then
            if last == prev then return end
            prev = last
        else
            prev = nil
        end
    end
    error("arrow display did not settle within 120 frames: jobs=" .. #Jobs .. " last=" .. tostring(last))
end
local function target() impl.aim(3000,0,0,"Mulgore") end
local function pending(why) assert(not shown() and words.text==why,words.text) end
local function lines() return ROUTES[#ROUTES].lines end
local function point(a,x,y) return a.x==x and a.y==y end
target()
step()
pending("Planning route...")
settle()
pending("no way")
p.north=px+1
step()
pending("Planning route...")
settle()
p.north=px
settle()
WALK_MODE="throw"
target()
step()
assert(not pcall(RunJobs))
step()
pending("plan failed")
WALK_MODE="straight"
target()
step()
pending("Planning route...")
settle()
assert(straight(),words.text)
Listed={22,23}
frame:OnEvent("TAXIMAP_OPENED")
settle(3)
assert(flight(),words.text)
Fight=true
target()
settle()
assert(flight(),words.text)
Fight=false
p.north=nil
target()
settle()
p.north=px
settle()
assert(flight())
target()
step()
local old=table.remove(Jobs,1)
p.north,p.west=tb.x,tb.y+300
step()
step()
RunJobs()
Serve(old,1e9)
step()
assert(not flight() and straight(),"old plan replaced newer way")
p.north,p.west=px,py
target()
settle()
p.taxi=true
step()
p.taxi,p.north,p.west=false,tb.x,tb.y
settle()
assert(straight())
p.north,p.west=px,py
settle()
target()
settle()
local before=PLANS
p.speed,p.north=7,px+30
step()
step()
local routes=#ROUTES
settle()
assert(PLANS==before and flight() and #ROUTES==routes)
p.speed,p.taxi=0,true
step()
impl.release()
p.taxi,p.north=false,px+60
before=PLANS
target()
step()
step()
RunJobs()
assert(PLANS==before+1)
target()
assert(not lines())

WowCompanionNavKnown={[22]=true,[23]=true}
p.north,p.west,p.speed=px,py,0
target()
settle()
local walk,fly,last=unpack(lines())
local track=WowCompanionNavData.flights[23][22].track
local marks=ROUTES[#ROUTES].marks
assert(flight() and #lines()==3 and walk.kind=="walk" and fly.kind=="flight" and last.kind=="walk")
assert(walk.from and not walk.later and #walk.pts==1 and point(walk.pts[1],org.x,org.y))
assert(fly.later and point(fly.pts[1],org.x,org.y) and point(fly.pts[2],track[1],track[2]))
assert(point(fly.pts[#fly.pts],tb.x,tb.y) and #marks==1 and point(marks[1],org.x,org.y))
p.taxi=true
step()
assert(not lines())
p.taxi=false
settle()
assert(lines())
impl.release()
assert(not lines())

WowCompanionNavKnown,FROM_Z,STEER_AT,STEER_FN,OFF_MESH={}, {},2,nil,nil
local cx,cy=px-300,py+100
AIMX,AIMY,CORNER,WALK_MODE=-1100,30,{x=cx,y=cy},"corner"
Harvest={Height=function(done) HEIGHT=done return true end}
target()
settle()
assert(HEIGHT and #FROM_Z==0)
HEIGHT(12.5,.1)
settle()
local measured=false
for _,z in ipairs(FROM_Z) do if z==12.5 then measured=true end end
assert(measured)
Harvest=nil
local along=distance(px-cx,py-cy)+distance(cx+1100,cy-30)
assert(at(cx,cy) and words.text==math.floor(along).." yd")
local pts=lines()[1].pts
assert(#pts==2 and point(pts[1],cx,cy) and point(pts[2],-1100,30))

function QUIET()
        collectgarbage()
        collectgarbage("stop")
        unpack({}, 1, 7900)
    end
local idle=function(frame)
        local format, n = string.format, 0
        string.format = function(...) n = n + 1 return format(...) end
        QUIET()
        frame.OnUpdate(frame, 0.016)
        local before = collectgarbage("count")
        frame.OnUpdate(frame, 0.016)
        local made = collectgarbage("count") - before
        collectgarbage("restart")
        string.format = format
        return made, n
    end
local moving=function(frame)
        Player.north = Player.north - 0.0001
        frame.OnUpdate(frame, 0.016)
        RunJobs()
        QUIET()
        Player.north = Player.north - 0.0001
        frame.OnUpdate(frame, 0.016)
        local before, steers = collectgarbage("count"), STEERS
        Player.north = Player.north - 0.0001
        frame.OnUpdate(frame, 0.016)
        local made = collectgarbage("count") - before
        collectgarbage("restart")
        return made, #Jobs, STEERS - steers
    end
local kb,n=idle(frame)
assert(kb==0 and n==0,"idle frame allocated or formatted text")
p.speed=7
local kb,jobs,steers=moving(frame)
assert(kb==0 and jobs==0 and steers==1,"moving frame allocated, queued work or steered repeatedly")
STEER_AT=3
p.north,p.west=cx-1,cy
settle()
assert(straight())
pts=lines()[1].pts
assert(#pts==1 and point(pts[1],-1100,30))
before=PLANS
STEER_FN=function() return nil end
p.north=cx-3
step()
local held=at(-1100,30)
RunJobs()
step()
assert(PLANS==before+1 and not held)
STEER_FN=nil
RunJobs()
impl.release()

p.north,p.west,p.speed=px,py,0
local top,landing=px-100,px-130
TOP,LANDING={x=top,y=py},{x=landing,y=py,drop=true}
WALK_MODE,STEER_AT="drop",2
target()
settle()
assert(at(top,py) and words.text==math.floor(130+distance(landing+1100,py-30)).." yd")
before=PLANS
OFF_MESH,p.falling,p.north,p.speed="nowhere",true,top-5,7
settle()
assert(PLANS==before and (not WC.ArrowFrame or WC.ArrowFrame.alpha~=0))
OFF_MESH,p.falling,STEER_AT,p.north=nil,false,4,landing-1
settle()
assert(at(-1100,30) and PLANS==before)
p.speed,STEER_AT=0,2
impl.release()
return true
