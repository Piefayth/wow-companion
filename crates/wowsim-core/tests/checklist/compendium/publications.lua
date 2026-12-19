local C=HarvestChecklist
local B,S,X,I,L=C.Book,C.BookStore,C.BookIndex,C.BookItemModel,C.BookListModel
C.Read()
for i=1,100 do TICK(.05,true) if S.known() then break end end
assert(S.known())
local function meet(npc,map)
    S.onRecord({kind="unit",npc=npc,map=map},1,"me")
end
for i=1,64 do meet(i,88) end
local read=coroutine.wrap(function()
    return X.posting("byMap",88,coroutine.yield)
end)
assert(not read())
meet(65,88)
local held
repeat held=read() until held
local seen={}
for _,e in ipairs(held) do assert(not seen[e.npc]); seen[e.npc]=true end
assert(#held==65 and seen[65] and X.forMap(88)==held)
meet(66,88)
assert(#held==65 and #X.forMap(88)==66)
local function sell(npc,item,time)
    S.onRecord({kind="vendor",npc=npc,rows={{item=item,price=500}}},time or 1,"me")
end
local function ways(id)
    S.sliceEnd=math.huge
    I.itemWays(id)
    while S.jobs["ways:"..id] do WC.Step(S.jobs["ways:"..id],math.huge) end
    return assert(I.itemWays(id))
end
sell(70,99)
assert(ways(99)[1].rows[1].src=="npc:70")
local rev=B.ItemRev(99)
sell(70,100,2)
assert(B.ItemRev(99)>rev and not I.itemWays(99))
assert(#ways(99)==0 and ways(100)[1].rows[1].src=="npc:70")

-- Re-entering Item.itemWays while ways:<id> is in flight must not clobber job.wants
-- or lose awaited item/quest arrivals recorded on later slices.
local origSections = I.itemWaySections
local awaitedItem, awaitedQuest = 888001, 888002
I.itemWaySections = function(id, pace)
    coroutine.yield()
    C.BookFormat.want("items", awaitedItem)
    C.BookFormat.want("quests", awaitedQuest)
    return { { label = "Placeholder", rows = {} } }
end
assert(not I.itemWays(888000))
local job1 = assert(S.jobs["ways:888000"])
local wants1 = assert(job1.wants)
-- First slice yields mid-way; a repaint calls itemWays again before completion.
WC.Step(job1, math.huge)
assert(S.jobs["ways:888000"] == job1)
assert(not I.itemWays(888000))
assert(job1.wants == wants1, "reused ways job must keep its original wants table")
-- Finish remaining slice so awaitedItem/awaitedQuest are recorded on the job's wants.
while S.jobs["ways:888000"] do WC.Step(S.jobs["ways:888000"], math.huge) end
I.itemWaySections = origSections
assert(I.itemWays(888000) ~= nil)
C.BookFormat.arrived("items", awaitedItem)
assert(not I.itemWays(888000), "item arrival must invalidate cached itemWays after reused in-flight job")
-- Also check quest arrival invalidation when itemWays is called twice before slice 1 runs.
I.itemWaySections = function(id, pace)
    C.BookFormat.want("quests", awaitedQuest)
    return { { label = "Placeholder", rows = {} } }
end
local job2 = assert(S.jobs["ways:888000"])
local wants2 = assert(job2.wants)
assert(not I.itemWays(888000))
assert(S.jobs["ways:888000"] == job2 and job2.wants == wants2)
while S.jobs["ways:888000"] do WC.Step(S.jobs["ways:888000"], math.huge) end
assert(I.itemWays(888000) ~= nil)
C.BookFormat.arrived("quests", awaitedQuest)
assert(not I.itemWays(888000), "quest arrival must invalidate cached itemWays")
I.itemWaySections = origSections

-- A queued tooltip invalidates the old result once. Reading it publishes the new one.
local origId = C.Game.CreatureIdentity
local npcName = "Initial Vendor"
C.Game.CreatureIdentity = function(id)
    if id == 72 then return npcName, nil, 727272, true end
    return origId(id)
end
sell(72, 101, 4)
assert(C.NpcName(72) == "Initial Vendor")
assert(ways(101)[1].rows[1].src == "npc:72")
assert(I.itemWays(101) ~= nil)
npcName = "Renamed Vendor"
C.NpcUpdate("TOOLTIP_DATA_UPDATE", 727272, false)
assert(not I.itemWays(101), "handle-specific NPC tooltip update must invalidate cached itemWays")
local refresh = assert(S.jobs["ways:101"])
while S.jobs["ways:101"] do WC.Step(refresh,math.huge) end
assert(I.itemWays(101), "the job reading the new name cancelled itself")
assert(C.NpcName(72) == npcName)
C.Game.CreatureIdentity = origId

local tx=assert(C.journal.tx)
local calls={}
local observer=S.mount(function(kind)
    assert(not tx.live)
    calls[kind]=true
end)
C.OnRecord(function() assert(not tx.live); calls.read=true end,{})
C.journal.fold({kind="vendor",npc=71,rows={{item=99}}},3)
assert(calls.read and calls.record)
observer.close()

local one,two=S.mount(),S.mount()
local frost={place=C.BookPlaces.spells(),find="frost"}
local fire={place=C.BookPlaces.spells(),find="fire"}
L.prepare(frost,nil,one)
L.prepare(fire,nil,two)
local old,other=one.spell,two.spell
assert(old~=other and S.jobs[old.slot] and S.jobs[other.slot])
frost.find="fire"
L.prepare(frost,nil,one)
assert(not S.jobs[old.slot] and one.spell==other and S.jobs[other.slot].askers[one])
one.close()
assert(S.jobs[other.slot].askers[two])
two.close()
assert(not S.jobs[other.slot])

one,two=S.mount(),S.mount()
C.Find.Set(X.ix,"item:900001",{name={"Frost"}})
C.Find.Set(X.ix,"item:900002",{name={"Fire"}})
L.prepare({place=C.BookPlaces.home(),find="frost"},nil,one)
L.prepare({place=C.BookPlaces.home(),find="fire"},nil,two)
for i=1,500 do
    TICK(.05,true)
    if not one.search.job and not two.search.job then break end
end
assert(one.search.hits["item:900001"] and not one.search.hits["item:900002"])
assert(two.search.hits["item:900002"] and not two.search.hits["item:900001"])
local closed=one.search
one.close()
assert(not X.asked(closed) and X.asked(two.search))
two.close()
assert(not X.searching())

tx.restored=true
local a,b=S.mount(nil,coroutine.yield),S.mount(nil,coroutine.yield)
local first={place=C.BookPlaces.spells(),find="frost"}
local second={place=C.BookPlaces.spells(),find="arcane"}
L.of=function(input) return {items={{name=input.find}}} end
local function resume(reader)
    WC.Step(assert(S.jobs["model:"..tostring(reader)]),math.huge)
end
L.prepare(first,nil,a)
L.prepare(second,nil,b)
resume(a)
resume(b)
first.find="fire"
resume(a)
assert(not a.request.result and a.request.find=="frost")
L.prepare(first,nil,a)
resume(a)
resume(a)
assert(L.prepare(first,nil,a).items[1].name=="fire")
a.close()
resume(b)
assert(L.prepare(second,nil,b).items[1].name=="arcane")
b.close()
