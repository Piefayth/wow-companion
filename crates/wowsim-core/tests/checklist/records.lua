
local function read(text)
    local out={}
    R.Read(text,function(r,t) out[#out+1]={r,t} end)
    return out
end
equal(read("0 session time=7\n3 unit plate 3242 12 normal 2 - 1413 501 499\n4 can 1 4 1 1"),
    {{{kind="session",time=7},7},{{kind="unit",via="plate",npc=3242,level=12,class="normal",reaction=2,map=1413,x=501,y=499},10}})
local old=read("0 session schema=8 time=7\n3 at 1454 500 420 - 17.1 0.02\n4 at 1454 500 430 - - -")
equal(old[2][1],{kind="at",map=1454,x=500,y=420,z=17.1,ze=.02})
equal(old[3][1],{kind="at",map=1454,x=500,y=430})
equal(read("0 session schema=7 time=7\n3 at 1454 500 420 -")[2][1],{kind="at",map=1454,x=500,y=420})

for kind,names in pairs(M.Schema.FIELDS) do
    for _,row in ipairs({false,true}) do
        local fields=row and (M.Schema.ROWS[kind] or {}) or names
        for _,key in ipairs(fields) do
            if M.Schema.FLAGS[key] then
                for _,v in ipairs({false,true}) do
                    local rec={kind=kind}
                    if row then rec.rows={{[fields[1]]=1,[key]=v}} else rec[key]=v end
                    local got=read(M.Line({kind="session",time=1,schema=SCHEMA},0).."\n"..M.Line(rec,1))
                    local last=got[#got][1]
                    if row then last=last.rows[1] end
                    assert(last[key]==v,kind.."."..key)
                end
            end
        end
    end
end

function roundtrip(records)
    local header={kind="session",time=5,schema=SCHEMA,nameplateShowFriendlyNpcs=pick("0","1"),nameplateMaxDistance=pick("45","45.000000","30","60")}
    local want,lines,dt={{header,5}},{M.Line(header,0)},{}
    for i=1,#records do dt[i]=math.random(0,900) end
    table.sort(dt)
    for i,r in ipairs(records) do
        want[i+1]={r,dt[i]+5}
        lines[i+1]=M.Line(r,dt[i])
    end
    local text=table.concat(lines,"\n")
    equal(read(text),want,"journal")
    local parts,seen={},0
    local step,progress=R.Reader(text)
    while not step(function(r,t) parts[#parts+1]={r,t} end,function() return math.random()<.5 end) do
        assert(seen<=progress() and progress()<=#text)
        seen=progress()
    end
    equal(parts,want,"partial")
    assert(progress()==#text)
end
local function copy(v)
    if type(v)~="table" then return v end
    local out={}
    for k,x in pairs(v) do out[k]=copy(x) end
    return out
end
local function same(a,b)
    if a==b then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end

function facts(sessions,reach)
    local f,back=T.Facts(),T.Facts()
    for n,rs in ipairs(sessions) do
        local scope,start="s"..(n-1),100*(n-1)+1
        local lines={M.Line({kind="session",time=start,schema=SCHEMA,character="c1",nameplateMaxDistance=tostring(reach)},0)}
        for i,r in ipairs(rs) do
            local before=copy(f)
            local change=T.Add(f,r,start+i,scope,reach)
            assert(not not change==not same(before,f),r.kind)
            lines[#lines+1]=M.Line(r,i)
        end
        R.Read(table.concat(lines,"\n"),function(r,t)
            if r.kind~="session" then T.Add(back,r,t,scope,reach) end
        end)
    end
    equal(f,back,"replayed facts")
end
