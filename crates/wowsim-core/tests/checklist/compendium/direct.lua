local all=pairs
local quests=CompendiumEGLink.quest
assert(size(quests)==5714 and C.Claims.Reverse()==CompendiumEGLink.reverse)
pairs=function(t) assert(t~=quests,"quest scan on demand"); return all(t) end
for _,key in ipairs({"item:2770","quest:8508","spell:133","recipe:2660","npc:11735","object:1731"}) do
    U.push(P.thing(key))
    assert(#WowCompanionCompendium.BookList.items()>0 and WowCompanionCompendium.BookNav:Top().place.key==key,key)
    assert(not C.Ready())
end
pairs=all
local members={}
for i=1,102 do
    local e=C.Book.blank(700000+i)
    e.maps[MAP],e.attack=1,true
    e.offers[700001]={player="offer"}
    members[i]=e
end
local origForMap=X.forMap
X.forMap=function(m) if m==MAP then return members end return origForMap(m) end
C.BookFormat.questCounts=function() return {ready=0,offered=1,done=0} end
local read,n=C.BookPlaces.thingRow,0
C.BookPlaces.thingRow=function(...) n=n+1; return read(...) end
U.push(P.home())
assert(n==0 and size(S.owners[WowCompanionCompendium.BookReader()].keys)==0)
for _,set in ipairs({"zone","nearby","todo"}) do
    n=0
    U.push(P.list(set,MAP,set))
    assert(n>0 and n<=#WowCompanionCompendium.BookList.stops()+1 and n<102,set.." read "..n)
    assert(size(S.owners[WowCompanionCompendium.BookReader()].keys)<=n)
    assert(size(S.owners.lookahead.keys)<=16)
    -- what is placed shows at once, never a provisional order; the page says it still waits
    for _,it in ipairs(WowCompanionCompendium.BookList.items()) do assert(it.key~="head:here") end
    assert(U.model.waiting or U.model.claimsPending, set.." does not say it still waits")
    if set~="todo" then assert(not U.model.count, set.." counted before claims") end
end
local R=WowCompanionCompendium.BookList
R.choose(1)
local old=S.owners.focus.subject
R.choose(2)
local current=S.owners.focus.subject
assert(old and current and old~=current)
tick()
assert(S.owners.focus.subject==current and S.owners.focus.hold[current])
print("cold direct pages, viewport",n,#R.stops())
assert(not C.Claims.BuildReverse and not C.Claims.IndexReverse)
C.Sources.EGLink=function() return {reverse={asks={}}} end
assert(not C.Claims.Reverse())
local pack={reverse=REVERSE}
C.Sources.EGLink=function() return pack end
local row=C.Claims.QuestsAsking(2770)[1]
assert(row.quest==9 and row.amount==4)
