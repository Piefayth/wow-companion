local function new()
    local a={out={},store={},dt=0,group=0}
    function a.emit(r)
        assert(not r.guid and not r.left)
        a.out[#a.out+1]={r,M.Line(r,a.dt),a.group}
    end
    a.m=M.new(a.store,a.emit)
    return a
end
function fixed()
    local a,guid=new(),"Creature-0-1-2-3-9-000001"
    assert(M.Kill(a.m,guid,0,{npc=9,group=0})==1)
    assert(M.Kill(a.m,guid,1800,{npc=9,group=0})==2)
    M.Tap(a.m,guid,false)
    M.Verdict(a.m,guid,false,0)
    M.Window(a.m,1805,0,{{guid=guid,src="npc",id=9,window="kill",copper=0,items={}}})
    local results={}
    for _,v in ipairs(a.out) do
        local r=v[1]
        if r.kind=="corpse" then results[#results+1]={r.k,r.result,r.by,r.was} end
    end
    equal(results,{{1,"unknown","expire"},{2,"empty","read"},{2,"lootable","open","empty"}})
    return {out=a.out}
end
function emptied()
    local a,id=new(),"Creature-0-1-2-3-9-0000A1"
    M.Kill(a.m,id,0,{npc=9,group=0})
    M.Verdict(a.m,id,true,0)
    M.Window(a.m,5,0,{{guid=id,src="npc",id=9,window="skin",copper=0,items={}}})
    return {out=a.out}
end
function world()
    local a,now,casts,stack=new(),1800000000,0,40
    local creatures,kills,sent,first,expect={},{},{},{},{}
    local function spawn()
        local n=pick(3242,3243,3244)
        local l={npc=n,guid=string.format("Creature-0-1-2-3-%d-%06X",n,#creatures+1)}
        creatures[#creatures+1]=l
        return l
    end
    local function key(k,w,id) return tostring(k)..":"..w..":"..id end
    local function window(sources)
        local rows,again={},0
        for i,s in ipairs(sources) do
            local l,w,src,id,guid,cast=unpack(s,1,6)
            if l then id,guid,src=l.npc,l.guid,"npc" end
            local token=l or guid
            if not l and w~="fish" and now-(first[guid] or 0)>=1800 then first[guid]=now sent[token]=nil end
            local k=w..(cast or (w=="item" and stack or ""))
            sent[token]=sent[token] or {}
            if w~="fish" and sent[token][k] then again=again+1
            else expect[#expect+1]=key(l and l.k,w,id) end
            sent[token][k]=true
            rows[i]={guid=guid,src=src,id=id,window=w,group=a.group,map=1413,x=501,y=499,cast=cast,
                copper=draw(0,49),items=draw()<.6 and {[2589]=draw(1,3)} or {}}
        end
        assert(M.Window(a.m,now,a.group,rows)==again)
    end
    for i=1,draw(20,120) do
        now=now+pick(1,3,10,40)
        a.dt=i
        if draw()<.08 then a.group=a.group==0 and 4 or 0 end
        local step=draw(24)
        local alive,loot,bare={},{},{}
        for _,l in ipairs(creatures) do
            if not l.born or now-l.born<=1400 then
                if not l.at then alive[#alive+1]=l
                elseif now-l.at<300 then
                    if l.loot or not l.k then loot[#loot+1]=l end
                    if l.opened or not l.loot then bare[#bare+1]=l end
                end
            end
        end
        if step<=6 then
            local l=#alive>0 and draw()<.6 and alive[draw(#alive)] or spawn()
            l.at,l.born,l.group=now,l.born or now,a.group
            l.tagged=draw()<.12
            l.loot=not l.tagged and draw()<.7
            l.k=assert(M.Kill(a.m,l.guid,now,{npc=l.npc,group=a.group,map=1413,x=500,y=500}))
            assert(not kills[l.k])
            kills[l.k]=l
            if draw()<.7 then M.Tap(a.m,l.guid,l.tagged) end
            if draw()<.2 then assert(M.Kill(a.m,l.guid,now,{npc=l.npc,group=a.group})==nil) end
        elseif step<=11 then
            local ask=M.Unasked(a.m)
            table.sort(ask,function(x,y) return x.k<y.k end)
            for _,k in ipairs(ask) do
                local l=kills[k.k]
                assert(l.guid==k.guid)
                if draw()<.5 then M.Tap(a.m,k.guid,l.tagged) end
                local answer
                if now-l.at<300 and draw()>=.15 then answer=l.loot and not l.opened end
                M.Verdict(a.m,k.guid,answer,a.group)
            end
        elseif step<=16 then
            if #loot>0 then
                local some={}
                for j=1,math.min(#loot,pick(1,1,1,3)) do
                    local k=draw(#loot)
                    local l=loot[k]
                    loot[k]=loot[#loot] loot[#loot]=nil
                    l.opened=true some[j]={l,"kill"}
                end
                window(some)
            end
        elseif step<=18 then
            if #bare>0 then
                local l=bare[draw(#bare)]
                if draw()<.5 and l.k then M.Tap(a.m,l.guid,l.tagged) end
                window({{l,"skin"}})
            end
        elseif step==19 then
            local l=spawn()
            l.at,l.born,l.group,l.loot=now,now,a.group,true
        elseif step==20 then
            if #alive>0 then
                local l=alive[draw(#alive)] l.born=l.born or now
                window({{l,"pick"}})
            end
        elseif step==21 then
            local guid=string.format("GameObject-0-1-2-3-1731-%06X",draw(0,3))
            if draw()<.7 then casts=casts+1 end
            window({{nil,"mine","object",1731,guid,string.format("Cast-3-1-2-3-2575-%010X",casts)}})
        elseif step==22 then stack=stack-1 window({{nil,"item","item",5523,"Item-1-0-ABCDEF"}})
        elseif step==23 then window({{nil,"fish","object",35591,"GameObject-0-1-2-3-35591-000001"}})
        else
            a.m=M.new(a.store,a.emit)
            for _,l in ipairs(creatures) do if l.at and now-l.born<=1400 then M.Verdict(a.m,l.guid,false,a.group) end end
        end
    end
    M.Expire(a.m,now+1801)
    local said,got,counts={},{},{0,0,0}
    for _,row in ipairs(a.out) do
        local r=row[1]
        assert(not r.late)
        if r.kind=="kill" then counts[1]=counts[1]+1 assert(r.k==counts[1])
        elseif r.kind=="corpse" then
            local l,before=kills[r.k],said[r.k]
            assert(before~="unknown" and before~="lootable" and r.was==before)
            said[r.k]=r.result
            assert(r.result=="unknown" or r.result=="lootable" and l.loot or r.result=="tagged" and l.tagged
                or r.result=="empty" and not l.loot and not l.tagged and l.group==0 and row[3]==0)
        elseif r.kind=="loot" then
            got[#got+1]=key(r.k,r.window,r.id)
            if r.window=="kill" then local i=r.k and 2 or 3 counts[i]=counts[i]+1 end
        end
    end
    assert(counts[1]==#kills)
    for k in pairs(kills) do assert(said[k]) end
    for _,row in ipairs(a.out) do
        local r=row[1]
        if r.kind=="loot" and r.window=="kill" and r.k then assert(said[r.k]=="lootable") end
    end
    table.sort(got) table.sort(expect) equal(got,expect,"loot windows")
    return {out=a.out,counts=counts}
end
function pouches()
    local a,slots,bags,purse,flight,owed,busy=new(),{},{},1000,{},{},false
    for i=1,5 do slots[i]=draw(1,3) end
    M.Money(a.m,purse)
    local function at(_,i) if slots[i] then return 5523,slots[i] end end
    local function counts()
        local t={}
        for k,v in pairs(bags) do t[k]=v end
        for _,v in pairs(slots) do t[5523]=(t[5523] or 0)+v end
        return t
    end
    local function lock(i,v) M.Lock(a.m,0,i,{id=5523,locked=v,loot=true,stack=slots[i]},false,counts) end
    for n=1,draw(5,40) do
        if draw()<.08 then
            busy=not busy M.Busy(a.m,busy)
            if busy then for _,o in ipairs(flight) do o.busy=true end end
        else
            local step,free,waiting,closed,taken=draw(),{},{},{},{}
            for _,o in ipairs(flight) do
                taken[o.key]=true
                local t=o.closed and closed or waiting
                t[#t+1]=o
            end
            for i=1,5 do if slots[i] and not taken[i] then free[#free+1]=i end end
            if step<.35 and #free>0 and #flight<3 then
                local k=free[draw(#free)]
                lock(k,true)
                if draw()<.15 then lock(k,false)
                elseif draw()<.15 and #waiting==0 then M.Window(a.m,0,0,{}) M.Closed(a.m,true)
                else
                    flight[#flight+1]={key=k,coin=draw(1,499),items=draw()<.5 and {[4306]=draw(1,2)} or {},busy=busy}
                end
            elseif step<.7 and #waiting>0 then
                local o=waiting[1]
                M.Closed(a.m,false) o.closed=true
                local half=math.floor(o.coin/2)
                for _,v in ipairs({half,o.coin-half}) do purse=purse+v M.Money(a.m,purse) end
            elseif #closed>0 then
                local leaving,mixed={},false
                for _,o in ipairs(closed) do
                    if o.stayed or draw()<.7 then
                        leaving[#leaving+1]=o
                        for i,v in ipairs(flight) do if v==o then table.remove(flight,i) break end end
                        slots[o.key]=slots[o.key]>1 and slots[o.key]-1 or nil
                        for item,v in pairs(o.items) do bags[item]=(bags[item] or 0)+v mixed=true end
                    end
                    o.stayed=true
                end
                mixed=#leaving>1 and mixed
                for _,o in ipairs(leaving) do
                    owed[#owed+1]=o.busy and {id=5523,items={},busy=true}
                        or {id=5523,copper=o.coin,items=mixed and {} or o.items,mixed=mixed}
                end
                M.Bags(a.m,at,counts)
            elseif #flight==0 then M.Bags(a.m,at,counts) end
        end
    end
    local got={}
    for i,v in ipairs(a.out) do
        local r=v[1]
        got[i]={id=r.id,copper=r.copper,items=r.items or {},mixed=r.mixed,busy=r.busy}
    end
    equal(got,owed,"containers")
    return {out=a.out}
end

function state()
    local chars={c1={done={},rep={}},c2={done={},rep={}}}
    local held,chunks,owed={c1={},c2={}},{},{}
    local on,t,who,t0=true,1000
    local function append(r)
        local i=#chunks
        chunks[i]=chunks[i].."\n"..M.Line(r,t-t0)
        local entry={chunks={unpack(chunks)},who=who}
        owed[#owed+1]=entry
        return entry
    end
    local function ids(done)
        local out={}
        for q in pairs(done) do out[#out+1]=q end
        table.sort(out)
        return out
    end
    for i=1,draw(5,60) do
        local step=draw()
        t=t+draw(1,100)
        if step<.15 or not who then
            who=pick("c1","c2") t0=t
            chunks[#chunks+1]="0 session start=login schema=7 time="..t.." character="..who
        elseif step<.2 then on=not on
        elseif step<.23 then held={c1={},c2={}}
        elseif step<.6 then
            local done=chars[who].done
            for j=1,pick(0,1,1,3) do done[draw(1,40)]=true end
            if draw()<.1 and next(done) then local qs=ids(done) done[qs[draw(#qs)]]=nil end
            local r=M.Done(held[who].done,done)
            if r and on then
                append(r).done=ids(done)
                local copy={}
                for q in pairs(done) do copy[q]=true end
                held[who].done=copy
            elseif not r then equal(done,held[who].done or {},"done") end
        else
            local rep=chars[who].rep
            for j=1,draw(0,3) do
                local reaction,standing,f=draw(1,8),draw(0,42000),draw(1,6)
                rep[f]={faction=f,reaction=reaction,standing=standing}
            end
            if next(rep) then
                local rows,truth,kept={},{},{}
                for f,v in pairs(rep) do
                    rows[#rows+1]=v truth[#truth+1]={f,v.reaction} kept[f]=v.reaction
                end
                local r=M.Standings(held[who].rep,rows)
                if r and on then append(r).rep=truth held[who].rep=kept end
            end
        end
    end
    return owed
end
