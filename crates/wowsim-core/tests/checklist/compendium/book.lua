local B=C.Book
function check_schema(sample)
    local own=units:match("local OWN = {([^}]+)}")
    for _,w in ipairs(dialogs) do
        assert(not own:find(w.." = true",1,true) or units:find('dialog("'..w..'"',1,true) or units:find('write("'..w..'"',1,true),w)
    end
    for _,r in ipairs(sample) do
        local function fields(t,fields,allowed)
            for _,k in pairs(fields or {}) do allowed[k]=true end
            for k in pairs(t) do assert(allowed[k],r.kind.."."..k) end
        end
        fields(r,M.Schema.FIELDS[r.kind],{kind=true,src=true,id=true})
        for _,row in ipairs(r.rows or {}) do fields(row,M.Schema.ROWS[r.kind],{}) end
    end
end

for schema=4,5 do
    local b=B.Facts()
    R.Read("0 session time=1000 schema="..schema.." character=c1\n5 trainer 7 1454 100 200 1 - 123/0/1/0/available",
        function(r,t) B.Add(b,r,t,"c1") end)
    local e=b.npcs[7]
    assert(not e.trainer.whole and e.trainer.filtered==(schema==5 or nil))
    local gaps=B.Gaps(e)
    assert(#gaps==1 and gaps[1].words==(schema==4 and "Lessons: partly read" or "Lessons: read filtered"))
end
local b,r=B.Facts(),{kind="dialog",what="banker",src="npc",id=7}
B.Add(b,r,20,"c1") B.Add(b,r,nil,"c1") B.Add(b,r,10,"c1")
equal(b.banked,{c1=20})
b=B.Facts()
B.Add(b,r,nil,"c1")
assert(not b.banked)
for i,v in ipairs({{"gossip"},{"greeting"},{"detail"},{"gossip",1},{"gossip",nil,"c2"}}) do
    local b=B.Facts()
    B.Add(b,{kind="offer",src="npc",id=7,window="gossip",rows={{quest=11,state="offer"}}},10,"c1")
    B.Add(b,{kind="offer",src="npc",id=7,window=v[1],hid=v[2],rows={{quest=12,state="offer"}}},20,v[3] or "c1")
    assert((not B.OfferedTo(b.npcs[7],11,"c1"))==(i<=2))
end

local icons={[132050]="banker",[132051]="battleMaster",[132052]="binder",[132054]="spiritHealer",
    [132057]="taxiNode",[132058]="trainer",[132060]="merchant"}
local gather={herb=182,mine=186}
function model(out,r,t)
    local k=r.kind
    local side,id=r.src or "npc",r.npc or r.id
    if k=="vignette" and side~="npc" or k=="gossip" and not r.rows or k=="loot" and side=="npc" and r.window~="kill" then return end
    if not ({unit=true,edge=true,vignette=true,dialog=true,vendor=true,trainer=true,offer=true,handin=true,gossip=true,
        kill=true,loot=true,object=true})[k] then return end
    local e=out[side][id] or {maps={},windows={},offers={},handins={},kills=0,opened=0,points={},approached={},
        gave={},read={},gossip={},corpses=0,empty=0,facts={},at={}}
    out[side][id]=e
    e.first=math.min(e.first or t,t)
    e.last=math.max(e.last or t,t)
    if r.map then e.maps[r.map]=math.max(e.maps[r.map] or t,t) end
    if side=="object" and r.map and r.x then
        local all=k=="object" and e.approached or e.points
        local pts=all[r.map] or {}
        local cell=math.floor(r.x)..","..math.floor(r.y)
        pts[cell]=pts[cell] or {r.x,r.y}
        all[r.map]=pts
    end
    if k=="unit" then
        if r.level then
            local lv=e.level or {lo=r.level,hi=r.level}
            e.level={lo=math.min(lv.lo,r.level),hi=math.max(lv.hi,r.level)}
        end
        for _,field in ipairs({"class","reaction","them"}) do if r[field]~=nil then e[field]=r[field] end end
        e.attack=r.attack or e.attack
    elseif k=="dialog" then
        if side=="object" then e.opened=e.opened+1 end
        e.windows[r.what]=e.windows[r.what] or t
    elseif k=="vendor" or k=="trainer" then
        local whole=r.hid==nil and (k=="vendor" or r.filtered==false)
        local old=e[k]
        if r.rows and (not old or whole and not old.whole or whole==old.whole and t>=old.time) then
            e[k]={n=#r.rows,whole=whole,time=t}
        end
        local function fact(name,v)
            if v~=nil and t>=(e.at[name] or t) then e.facts[name],e.at[name]=v,t end
        end
        if k=="vendor" then fact("repair",r.repair) else fact("trainerType",r.type) end
    elseif k=="offer" or k=="handin" then
        if r.rows or k=="handin" then e.read.c1=math.max(t,e.read.c1 or t) end
        if k=="handin" then
            local by=e.handins[r.quest] or {}
            by.c1=math.min(t,by.c1 or t)
            e.handins[r.quest]=by
        else
            local shown={}
            for _,row in ipairs(r.rows or {}) do
                shown[row.quest]=true
                e.offers[row.quest]={c1=row.state or "offer"}
            end
            if (r.window=="gossip" or r.window=="greeting") and r.rows and not r.hid then
                for q,v in pairs(e.offers) do if v.c1=="offer" and not shown[q] then e.offers[q]=nil end end
            end
        end
    elseif k=="gossip" then
        e.gossip={}
        for _,row in ipairs(r.rows) do
            local w=icons[row.override or row.icon]
            if w then e.gossip[w]=true end
        end
    elseif k=="kill" then e.kills=e.kills+1
    elseif k=="loot" then
        if side=="npc" then
            e.corpses=e.corpses+1
            if r.items and not next(r.items) and (r.copper or 0)==0 then e.empty=e.empty+1 end
        elseif r.window=="fish" then e.fish=true
        else
            e.opened=e.opened+1
            e.gather=gather[r.window] or e.gather
            for item,n in pairs(r.items or {}) do e.gave[item]=(e.gave[item] or 0)+n end
        end
    end
    return side,id
end
