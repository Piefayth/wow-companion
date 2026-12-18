limit = M.RIDE_MAX
local s,t,x,inst,cast,node,carrying,seen,spans,got,want
local function emit(r)
    r.now=t
    table.insert(got[r.kind],r)
end
function begin(n)
    M.RIDE_MAX=n
    s,t,x,inst,cast,node,carrying=M.Travel(emit),100,0,1,nil,nil,false
    seen,spans,got,want={},{},{flew={},jump={},ride={}},{flew={},jump={}}
end
function sample(speed,taxi,missing,ride)
    t=t+.25
    local p={t=t,inst=inst,map=inst*10,speed=speed,taxi=taxi,node=node}
    if not missing then
        p.wx,p.wy,p.x,p.y=x,0,tonumber(string.format("%.3f",x)),0
        seen[t]=tonumber(string.format("%.1f",x))
    end
    if ride then
        if not carrying then spans[#spans+1]={t-.25} end
        spans[#spans][2]=t
    end
    carrying=ride
    M.TravelSample(s,p)
end
function walk(d) x=x+d sample(math.abs(d)*4,false) end
function unread(d) x=x+d sample(nil,false) end
function fly(id,n,hide,reload)
    node=id
    sample(0,false)
    local start=t+.25
    if reload then s,cast=M.Travel(emit),nil end
    for i=0,n-1 do x=x+7.49 sample(0,i~=hide or nil) end
    node=nil
    sample(0,false)
    if not reload and hide<0 then table.insert(want.flew,{node=id,seconds=math.floor((t-start)*10+.5)/10}) end
end
function hearth(spell,d)
    M.TravelSpell(s,t+.1,spell)
    cast,x=spell,x+d
    sample(0,false)
    table.insert(want.jump,{spell=spell})
end
function loading(spell,swap,d,n)
    M.TravelSpell(s,t+.1,spell)
    cast=spell
    M.TravelEnd(s,t)
    local start=t+.2
    M.TravelLoading(s,start,true)
    if swap then inst=3-inst end
    x=x+d
    for i=1,n do sample(0,false) end
    M.TravelLoading(s,t+3.05,false)
    table.insert(want.jump,{spell=spell,load=tonumber(string.format("%.2f",t+3.05-start))})
    sample(0,false)
end
function dungeon(n)
    inst=inst+100
    for i=0,n do sample(0,false,true) end
    inst=inst-100
    sample(0,false)
    for i=1,2 do table.insert(want.jump,{spell=cast}) end
end
function ride(d,n,docked)
    for i=1,n do x=x+d sample(0,false,false,true) end
    if docked==0 then M.TravelEnd(s,t) end
    for i=1,math.max(1,docked) do sample(0,false) end
end
function finish(seed)
    sample(0,false)
    M.TravelEnd(s,t)
    for kind,expected in pairs(want) do
        assert(#got[kind]==#expected,seed)
        for i,e in ipairs(expected) do
            local r=got[kind][i]
            if kind=="flew" then assert(r.node==e.node and r.seconds==e.seconds,seed)
            else assert(r.spell==e.spell and r.load==e.load,seed) end
        end
    end
    local covered={}
    assert(#got.ride>=#spans,seed)
    for _,r in ipairs(got.ride) do
        assert(#r.rows<=M.RIDE_MAX+1,seed)
        local lo,hi=math.huge,-math.huge
        for _,row in ipairs(r.rows) do
            local at=r.now-row.t
            local tick=math.floor(at*4+.5)/4
            assert(math.abs(at-tick)<=.06 and seen[tick]==row.x and row.y==0,seed)
            lo,hi=math.min(lo,tick),math.max(hi,tick)
        end
        if lo<=hi then table.insert(covered,{lo,hi}) end
    end
    for _,span in ipairs(spans) do
        local lo,hi=math.huge,-math.huge
        for _,c in ipairs(covered) do
            if span[1]<=c[1] and c[2]<=span[2] then lo,hi=math.min(lo,c[1]),math.max(hi,c[2]) end
        end
        assert(lo==span[1] and hi==span[2],seed)
    end
end
