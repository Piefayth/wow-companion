local order={}
local function schedule(name,tier)
    WC.Schedule({key=name,step=function()
        table.insert(order,name)
        return true
    end},tier)
end
for _,k in ipairs({"identity","fold","claims","search","write","solve"}) do schedule(k,3) end
schedule("zone",2)
schedule("links",1)
schedule("input",0)
local p=P.thing("item:159")
U.push(p)
assert(#WowCompanionCompendium.BookList.items()>0)
local stale=P.thing("item:888888")
S.follow("inspector",0,{stale})
local old=S.jobs["read:"..stale.key]
S.follow("inspector",0,{p})
tick()
assert(order[1]=="input" and not S.owners.inspector.hold[stale.key])
assert(not old.queue and S.owners.inspector.hold[p.key])
for i=1,200 do if #order==9 then break end tick() end
assert(table.concat(order,",")=="input,links,zone,identity,fold,claims,search,write,solve")
BOOKPAGE:Hide()
local a={}
for i=1,20 do a[i]=P.thing("item:"..(900000+i)) end
S.follow("lookahead",1,a)
assert(size(S.owners.lookahead.keys)==16)
S.follow("visited",2,{a[1]})
local shared=S.jobs["read:"..a[1].key]
S.focus(a[1])
assert(shared.tier==0)
S.focus(nil)
assert(shared.tier==1)
S.follow("lookahead",1,{a[20]})
assert(shared.tier==2 and not S.jobs["read:"..a[2].key])
S.follow("lookahead",1,a)
local initial=S.stats.decoded
local solves=S.solves
local ground,shape=C.Places.Places,C.Grid.Shape
C.Grid.Shape=function() error("rasterized lookahead") end
C.Places.Places=function() error("solved lookahead") end
for i=1,16 do
    tick()
    assert(S.owners.lookahead.hold[a[i].key],"missed free quantum "..i)
    if size(S.owners.lookahead.hold)==20 then break end
end
C.Places.Places,C.Grid.Shape=ground,shape
assert(not C.LoadLog.jobError and S.solves==solves)
assert(size(S.owners.lookahead.hold)==20 and S.stats.decoded-initial==20)
BOOKPAGE:Show()
initial=S.stats.decoded
U.push(a[7])
assert(S.stats.decoded==initial,"click decoded twice")
for _,item in ipairs(a) do S.visit(item) end
S.visit(a[19])
assert(#S.mru==16 and S.mru[1].key==a[19].key and S.mru[16].key==a[5].key)
local use,id,notify=WC.Use,99876
WC.Use=function(k)
    if k=="chatLinks" then
        return {recent=function(_,callback)
            notify=callback
            return {{data="item:"..id}}
        end}
    end
    return use(k)
end
-- the place solves parked until the journal and claims were in share these frames
local function settle(done) for _=1,30 do tick() if done() then return end end end
S.recent()
settle(function() return S.owners.recent.hold["item:99876"] end)
assert(S.owners.recent.hold["item:99876"])
id=99877
notify()
settle(function() return S.owners.recent.hold["item:99877"] end)
assert(S.owners.recent.hold["item:99877"] and not S.owners.recent.hold["item:99876"])
WC.Use=use
local map=S.warmedMap
local epoch=S.owners.zone.epoch
C.Game.PlayerMap=function() return map+1 end
S.wake()
assert(S.owners.zone.subject==map+1 and S.owners.zone.epoch>epoch)
print("preemption, stale focus, scroll, shared decode, MRU and zone passed")
