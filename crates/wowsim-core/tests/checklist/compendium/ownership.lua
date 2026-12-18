local C=HarvestChecklist
local S,P=C.BookStore,C.BookPlaces
local function size(set) local n=0 for _ in pairs(set) do n=n+1 end return n end
local ids={}
for i=1,17 do ids[i]=P.thing("recipe:"..(800000+i)) end
S.follow("lookahead",1,ids)
local old=S.jobs["read:"..ids[1].key]
local generation=C.Claims.Generation()
CompendiumBaseline={meta={}}
assert(C.Claims.Generation()~=generation)
local first={}
for i=1,16 do first[i]=ids[i] end
S.follow("visited",2,first)
local job=S.jobs["read:"..ids[1].key]
assert(job~=old and not old.queue and job.tier==1 and job.askers.visited)
assert(size(S.owners.lookahead.keys)==16)
S.sliceEnd=math.huge
S.resolve(job)
assert(S.jobs["read:"..ids[17].key])
S.runAllJobs()
assert(size(S.owners.lookahead.hold)==17 and size(S.owners.visited.hold)==16)

local block,failed=S.block,false
WC.Problem=function(msg) assert(msg:find("failed read")) failed=true end
S.block=function(p)
    if p==ids[1] then coroutine.yield() error("failed read") end
    return block(p)
end
CompendiumBaseline=nil
S.follow("lookahead",1,ids)
S.runAllJobs()
assert(failed and not next(S.owners.lookahead.keys) and S.owners.lookahead.hold[ids[17].key])
S.block=block

local e=C.Book.blank(42)
S.book.npcs[42]=e
for map=7,9 do
    e.maps[map]=map
    C.Places.Add(C.Facts(),{kind="vendor",npc=42,map=map,x=200,y=250},50,1)
end
local one,two=S.mount(),S.mount()
local before=S.solves
local row=S.locations(e,7,one)
assert(#row==1 and row[1].pending and size(S.jobs)==1)
local shared=S.jobs["place:42:7"]
S.locations(e,7,two)
assert(shared.askers[one] and shared.askers[two])
assert(one.awaited["42:7"] and two.awaited["42:7"])
one.close()
assert(not S.owners[one] and not next(one.awaited))
assert(shared==S.jobs["place:42:7"] and shared.askers[two] and not shared.askers[one])
S.runAllJobs()
assert(S.solves==before+1 and S.locations(e,7,two)[1].placed.spots[1] and not next(S.jobs))
two.close()
assert(not S.owners[two])
assert(#S.locations(e)==3 and size(S.jobs)==2)
S.runAllJobs()
print("single-map demand, shared owners, replacement and failed read passed")
