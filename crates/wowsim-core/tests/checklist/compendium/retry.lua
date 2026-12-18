local c=HarvestChecklist;local f=c.BookIndex;local bk=c.BookStore.catalogue;local e=c.BookStore.entry("npc",900011)
function resolved(entry)
 local p,pending=c.BookStore.placeOf(entry,MAP)
 if pending then c.BookStore.wake();drain();p,pending=c.BookStore.placeOf(entry,MAP) end
 assert(not pending);return p
end
assert(not c.BookStore.book.npcs[900011] and not resolved(e) and #HarvestChecklist.BookStore.othersAt(e,MAP)==0)
START_HERE=c.BookListModel.nearestAll().repair.here
f.search("test zone");OLD_QUERY=f.job;assert(OLD_QUERY)
c.BookStore.onRecord({kind='unit',npc=900012,map=88},10,'tester');assert(not c.BookStore.entry('npc',900012).unseen)
-- A revised claim stops depending on the old point and must never be resurrected by its pending bucket.
local other={points={[1415]={{x=901,y=300}}},windows={},offers={},takes={}}
HarvestChecklist.BookStore.applyClaim('object',990001,other)
HarvestChecklist.BookStore.applyClaim('object',990001,{points={[99]={{x=1,y=2}}},windows={},offers={},takes={}})
