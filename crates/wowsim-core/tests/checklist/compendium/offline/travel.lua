local keep=M.RIDE_MAX
M.RIDE_MAX=pick(keep,7)
local t,inst,x,node,carrying,cast=100,1,0
local seen,stretches,covered={},{},{}
local flew,jump,flights,jumps={},{},{},{}
local function emit(r)
    if r.kind=="flew" then flights[#flights+1]={r.node,r.seconds}
    elseif r.kind=="jump" then jumps[#jumps+1]={r.spell,r.load}
    else
        assert(r.kind=="ride" and #r.rows<=M.RIDE_MAX+1)
        local lo,hi=math.huge,0
        for _,row in ipairs(r.rows) do
            local at=round(t-row.t,4)
            assert(math.abs(t-row.t-at)<=.06 and seen[at]==row.x and row.y==0)
            lo,hi=math.min(lo,at),math.max(hi,at)
        end
        if hi>0 then covered[#covered+1]={lo,hi} end
    end
end
local s=M.Travel(emit)
local function sample(speed,taxi,absent,ride)
    t=t+.25
    local r={t=t,inst=inst,map=inst*10,speed=speed,taxi=taxi,node=node}
    if not absent then r.wx,r.wy,r.x,r.y=x,0,round(x,1000),0 seen[t]=round(x,10) end
    if ride then
        if not carrying then stretches[#stretches+1]={t-.25} end
        stretches[#stretches][2]=t
    end
    carrying=ride
    M.TravelSample(s,r)
end
local function stop() sample(0,false) end
local function move(n,dx) for i=1,n do x=x+dx sample(0,false,false,true) end end
stop()
for i=1,draw(6,14) do
    local what=pick("walk","fly","hidden","reload","hearth","load","dungeon","knock","boat","unread")
    if what=="walk" then
        for j=1,draw(1,40) do local dx=uniform(-3.5,3.5) x=x+dx sample(math.abs(dx)*4,false) end
    elseif what=="unread" then
        for j=1,draw(1,10) do x=x+uniform(-3,3) sample(nil,false) end
    elseif what=="fly" or what=="hidden" or what=="reload" then
        node=draw(1,400)
        stop()
        local start=t+.25
        if what=="reload" then s=M.Travel(emit) cast=nil end
        local n=draw(4,400)
        local hide=what=="hidden" and draw(n) or -1
        for j=1,n do x=x+7.49 sample(0,j~=hide or nil) end
        local taken=node
        node=nil stop()
        if what=="fly" then flew[#flew+1]={taken,round(t-start,10)} end
    elseif what=="hearth" or what=="load" then
        local load=what=="load"
        cast=load and pick(8690,556,18960,3567) or pick(8690,556,18960)
        M.TravelSpell(s,t+.1,cast)
        local start=t+.2
        if load then
            M.TravelEnd(s,t) M.TravelLoading(s,start,true)
            if draw()<.5 then inst=3-inst end
        end
        x=x+pick(1,-1)*uniform(load and 1 or 30,9000)
        if load then
            for j=1,draw(0,3) do stop() end
            M.TravelLoading(s,t+3.05,false)
        end
        jump[#jump+1]={cast,load and round(t+3.05-start,100) or nil}
        stop()
    elseif what=="dungeon" then
        inst=inst+100
        for j=1,draw(1,10)+1 do sample(0,false,true) end
        inst=inst-100 stop()
        jump[#jump+1]={cast} jump[#jump+1]={cast}
    elseif what=="knock" then move(draw(1,3),3) stop()
    else
        for leg=1,draw(1,3) do
            move(draw(8,120),2.5)
            for j=1,draw(1,20) do stop() end
        end
        if draw()<.3 then move(draw(8,40),2.5) M.TravelEnd(s,t) stop() end
    end
end
stop()
M.TravelEnd(s,t)
equal(flights,flew,"flights")
equal(jumps,jump,"jumps")
assert(#covered>=#stretches)
for _,v in ipairs(stretches) do
    local lo,hi=math.huge,0
    for _,c in ipairs(covered) do
        if v[1]<=c[1] and c[2]<=v[2] then lo,hi=math.min(lo,c[1]),math.max(hi,c[2]) end
    end
    equal({lo,hi},v,"stretch")
end
M.RIDE_MAX=keep
