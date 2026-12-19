local B=C.Book
local function check(e,w,npc)
    for _,f in ipairs({"first","last"}) do equal(e[f],w[f],f) end
    for _,f in ipairs({"windows","maps","offers","handins"}) do equal(e[f] or {},w[f],f) end
    if npc then
        for _,f in ipairs({"class","reaction","them","kills","corpses","empty"}) do equal(e[f],w[f],f) end
        if w.level then assert(e.level.lo==w.level.lo and e.level.hi==w.level.hi) else assert(not e.level) end
        assert(not e.attack==not w.attack)
        equal(e.read or {},w.read,"read")
        local r=w.reaction
        assert(B.Standing(e)==(r and (r<=3 and "hostile" or r==4 and "neutral" or "friendly")))
        for _,f in ipairs({"vendor","trainer"}) do
            local a,b=e[f],w[f]
            if b then assert(#(a.rows or {})==b.n and not a.whole==not b.whole and a.time==b.time and a.by=="c1",f)
            else assert(not a,f) end
        end
        for _,f in ipairs({"repair","trainerType"}) do equal(B.Fact(e,f),w.facts[f],f) end
    else
        assert(e.opened==w.opened and e.gather==w.gather and not e.fish==not w.fish)
        equal(e.gave or {},w.gave)
        for _,f in ipairs({"points","approached"}) do
            local pts={}
            for m,list in pairs(e[f] or {}) do
                local cells={}
                for _,p in ipairs(list) do
                    local cell=math.floor(p.x)..","..math.floor(p.y)
                    assert(not cells[cell])
                    cells[cell]={p.x,p.y}
                end
                pts[m]=cells
            end
            equal(pts,w[f],f)
        end
    end
    local offered,kinds={},{}
    for _,windows in ipairs({w.windows,w.gossip}) do
        for k in pairs(windows) do
            offered[k]=true
            if not w.fish and not ({gossip=true,merchant=true,quest=true,text=true,trainer=true})[k] then kinds.service=true end
        end
    end
    if not w.fish and (next(w.offers) or next(w.handins) or offered.quest) then kinds.giver=true end
    if npc then
        kinds.creature=true
        kinds.vendor=w.vendor or offered.merchant
        kinds.trainer=w.trainer or offered.trainer
    elseif not w.fish and w.opened>0 then kinds.object=true kinds.gather=w.gather end
    local first
    for _,kind in ipairs(B.KINDS) do
        assert(not B.Holds(e,kind.key)==not kinds[kind.key],kind.key)
        if not first and kinds[kind.key] then first=kind.key end
    end
    assert(not B.Holds(e,"all")==not next(kinds) and B.KindOf(e)==first)
    for _,list in ipairs({w.offers,w.handins}) do
        for q in pairs(list) do
            local state=(w.offers[q] or {}).c1
            assert(not B.Takes(e,q)==not (w.handins[q] or state=="active" or state=="ready"))
            assert(not B.OfferedTo(e,q,"c1")==(state~="offer") and not B.OfferedTo(e,q,"someone else"))
        end
    end
    local title,gaps=pick(nil,"Stable Master"),{}
    if npc and title and (w.reaction or 0)>=5 and not next(w.windows) and not w.vendor and not w.trainer
        and not next(w.offers) and not next(w.handins) then gaps[#gaps+1]="talk" end
    if npc and offered.merchant and not (w.vendor and w.vendor.whole) then gaps[#gaps+1]="sells" end
    if npc and (w.trainer and not w.trainer.whole or not w.trainer and offered.trainer) then gaps[#gaps+1]="teaches" end
    if not w.fish and (next(w.offers) or next(w.handins) or w.windows.quest) and not next(w.read) then gaps[#gaps+1]="quests" end
    if not next(w.maps) then gaps[#gaps+1]="place" end
    local got={}
    for i,g in ipairs(B.Gaps(e,title) or {}) do got[i]=g.key end
    equal(got,gaps,"gaps")
    local q=draw()<.5 and {ready=draw(0,2),offered=draw(0,2)} or nil
    local shape=pick("none","spot","area","roams")
    local pl=shape~="none" and {spots=shape=="spot" and {{x=1,y=1,r=0}} or {},
        areas=(shape=="area" or shape=="spot") and {shaped(5,5,20)} or {},
        weak=shape=="roams" and shaped(9,9,10).shape or nil} or nil
    local want,todo={},{}
    if q and q.ready>0 then want[#want+1]={"handin"} end
    if q and q.offered>0 then want[#want+1]={"take"} end
    for _,k in ipairs(gaps) do want[#want+1]={"visit",k} end
    if npc and w.attack and w.kills==0 then want[#want+1]={"kill"} end
    if npc and shape=="area" then want[#want+1]={"pin"} end
    for _,t in ipairs(B.Todo(q) or {}) do
        assert(t.key=="take" or t.key=="handin")
        todo[#todo+1]={t.key,t.gap}
    end
    for _,t in ipairs(B.Recording(e,title,pl) or {}) do todo[#todo+1]={t.key,t.gap} end
    equal(todo,want,"todo")
end
function check_fold(sample)
    local b,want=B.Facts(),{npc={},object={}}
    local lines={M.Line({kind="session",time=1000,schema=SCHEMA,character="c1"},0)}
    for _,pair in ipairs(sample) do
        local r,t=unpack(pair)
        if r.items then
            local items={}
            for id,n in pairs(r.items) do items[tonumber(id)]=n end
            r.items=items
        end
        local side,id=model(want,r,t)
        local kind,key=B.Add(b,r,t,"c1")
        assert(kind==side and key==id,r.kind)
        lines[#lines+1]=M.Line(r,t-1000)
    end
    local back=B.Facts()
    R.Read(table.concat(lines,"\n"),function(r,t) B.Add(back,r,t,"c1") end)
    for _,side in ipairs({"npc","object"}) do
        local entries=b[side.."s"]
        for id in pairs(entries) do assert(want[side][id]) end
        for id,w in pairs(want[side]) do check(entries[id],w,side=="npc") end
        equal(entries,back[side.."s"],"round trip "..side)
    end
end
