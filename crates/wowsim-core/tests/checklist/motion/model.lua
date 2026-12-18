local random=math.random
local pressable={"PADLSHOULDER","PADRSHOULDER","PADLTRIGGER","PADRTRIGGER","PADPADDLE1","PADPADDLE2"}
local orders={"any","only","together"}
local function pick(t) return t[random(#t)] end
local function sample(list,n)
    local pool,out={unpack(list)},{}
    for i=1,n do
        local j=random(#pool)
        out[i],pool[j]=pool[j],pool[#pool]
        pool[#pool]=nil
    end
    return out
end
local function same(a,b)
    if #a~=#b then return false end
    for _,k in ipairs(a) do if not tContains(b,k) then return false end end
    return true
end

local function expected(bars,groups)
    local told,held,active={},{},{}
    for i=1,4 do told[pressable[i]]=true end
    for _,bar in ipairs(bars) do for _,k in ipairs(bar.keys) do told[k]=true end end
    for _,group in ipairs(groups) do
        local g={}
        for _,k in ipairs(group) do if told[k] then
            g[#g+1]=k
            held[#held+1]=k
        end end
        if #g>0 then active[#active+1]=g end
    end
    for _,b in ipairs(bars) do
        if same(held,b.keys) then
            if b.order=="any" then return b end
            local pos,ok=1,true
            for _,group in ipairs(active) do
                if (#group>1 and b.order~="together") or not same(group,{unpack(b.keys,pos,pos+#group-1)}) then
                    ok=false
                    break
                end
                pos=pos+#group
            end
            if ok then return b end
        end
    end
end

for run=1,2000 do
    local bars,groups,down={},{},{}
    for i=1,random(5) do bars[i]={keys=sample(pressable,random(3)),order=pick(orders)} end
    local order,seq=SC.Order(bars),""
    for step=1,random(8) do
        local free,held={},{}
        for _,k in ipairs(pressable) do
            local list=down[k] and held or free
            list[#list+1]=k
        end
        if #held>0 and random()<.35 then
            table.sort(held)
            local gone=pick(held)
            down[gone]=nil
            for _,g in ipairs(groups) do
                for i,k in ipairs(g) do if k==gone then table.remove(g,i) end end
            end
        elseif #free>0 then
            local new=sample(free,math.min(#free,pick({1,1,1,2})))
            groups[#groups+1]=new
            for _,k in ipairs(new) do down[k]=true end
        end
        local bar
        bar,seq=SC.Pressed(order,seq,function(k) return down[k] end,"a")
        assert(bar==expected(bars,groups),run)
    end
end

local pool={unpack(pressable)}
for _,k in ipairs({"PAD1","PADDUP","PADBACK","PADFORWARD","PADLSTICKUP","PADSYSTEM"}) do pool[#pool+1]=k end
local function problem(keys,order,others,mode)
    for _,k in ipairs(keys) do
        if tContains(SC.KEYS,k) then return "bar's own buttons" end
        if k=="PADBACK" or k=="PADFORWARD" then return "cannot be part of a chord" end
        if k=="PADLSTICKUP" then return "A stick pushed" end
    end
    if #keys==1 and tContains({unpack(pressable,1,4)},keys[1]) then return "Add another button" end
    if #keys>3 then return "at most three" end
    if order~="any" and CB.Untold(keys,mode) then return "cannot be told" end
    for _,b in ipairs(others) do
        if same(keys,b.keys) and (order=="any" or b.order=="any" or table.concat(keys,",")==table.concat(b.keys,",")
            or order=="together" and b.order=="together") then return b.name end
    end
end
local rows=CB.Rows()
for run=1,2000 do
    local others={unpack(rows,1,4)}
    for _,b in ipairs(others) do b.keys,b.order=sample(pressable,random(2)+1),pick(orders) end
    local keys=sample(pool,random(4))
    local order,mode=pick(orders),pick({"a","c","q"})
    local got=CB.ChordProblem(keys,order,rows[6],others,mode)
    local want=problem(keys,order,others,mode)
    assert(want==nil and got==nil or want and got and got:find(want,1,true),run)
end
for _,k in ipairs({{"PADPADDLE1"},{"PADLTRIGGER","PADPADDLE1","PADRSHOULDER"}}) do
    assert(table.concat(CB.ChordKeys(CB.ChordText(k)),",")==table.concat(k,","))
end

local ids,valid={},{}
for i,s in ipairs(CB.SOURCES) do
    assert(s.first>12 and (s.first>144 or s.first+7<73))
    for j=1,i-1 do assert(math.abs(s.first-CB.SOURCES[j].first)>7) end
    ids[i],valid[s.id]=s.id,true
end
local choices={unpack(ids)}
choices[#choices+1]="nonsense"
rows=CB.Rows()
for run=1,2000 do
    local full,db,kept,taken,seen,again={},{},{},{},{},{}
    for _,id in ipairs(ids) do full[id]=random()<.4 end
    for _,row in ipairs(rows) do
        if random()<.6 then db[row.setting]=row==CB.EXTRAS or pick({"PADPADDLE1","PADLSHOULDER>PADLTRIGGER",""}) end
        if random()<.4 then db[CB.SlotsKey(row)]=pick(choices) end
        local id=db[CB.SlotsKey(row)]
        if valid[id] and not taken[id] then kept[row],taken[id]=id,true end
    end
    local function empty(s) return not full[s.id] end
    local function rank(id) return (id:match("^page") and 2 or 0)+(full[id] and 1 or 0) end
    local placed,paged=CB.Layout(db,empty)
    for _,row in ipairs(rows) do
        local id=db[CB.SlotsKey(row)]
        again[row]=id
        if id then assert(not seen[id]); seen[id]=true end
        if not CB.Enabled(db,row) then
            assert(not placed[row] and id==kept[row])
        else
            assert(placed[row].id==id)
            if kept[row] then assert(id==kept[row]) else
                assert(valid[id] and not taken[id])
                for _,other in ipairs(ids) do if not taken[other] then assert(rank(id)<=rank(other)) end end
                assert(tContains(paged,row)==(id:match("^page")~=nil))
                taken[id]=true
            end
        end
    end
    local _,changed=CB.Layout(db,empty)
    assert(#changed==0)
    for _,row in ipairs(rows) do assert(again[row]==db[CB.SlotsKey(row)]) end
end
