local C = HarvestChecklist
local Store, T = C.BookStore, C.Places
C.Read()
while not C.LoadLog.read.ended do TICK(1/60,true) end
local npc = 44444
local e = C.Book.blank(npc)
e.maps[MAP] = 1
Store.book.npcs[npc] = e
e = Store.entry("npc",npc)
CompendiumPlaces = {mine={schema=4, step=4, journal={A=HarvestDB.seq}, maps={[MAP]=PACK_MAP}, entries={[npc..":"..MAP]=RAW}}}
T.Add(C.Facts(),{kind="session",time=NOW,schema=22,start="login",install="A",
    nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",nameplateShowEnemyMinus="1",
    nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},NOW,15)
local function see(time)
    T.Add(C.Facts(),{kind="edge",edge="in",loading=false,dead=false,npc=npc,life=1,map=MAP,x=500,y=500,
        near=0,combat=false,threat=-1,tap=false,mine=false,speed=0},time,15,45)
    Store.sliceEnd = math.huge
    for i=1,4 do
        Store.placeOf(e,MAP)
        Store.solve()
        Store.resolve()
    end
end
see(NOW+1)
local first = PROVIDED.compendium.map("npc",npc,MAP)
assert(first.map == MAP and first.loading and #first.areas == 0)
local slot = "fused:"..npc..":"..MAP
-- Suspend in the decoder so replacement always races an active reader.
local get = C.Fused.Get
C.Fused.Get = function(...) coroutine.yield(); return get(...) end
Store.sliceEnd = math.huge
WC.Step(Store.jobs[slot],math.huge)
assert(coroutine.status(Store.jobs[slot].co) == "suspended")
see(NOW+2)
Store.sliceEnd = math.huge
while Store.jobs[slot] do WC.Step(Store.jobs[slot],math.huge) end
assert(not C.BookLayers.peekFused(e,MAP), "superseded revision published")
assert(PROVIDED.compendium.map("npc",npc,MAP).loading)
-- A replacement facts object can have exactly the same numeric revision.
Store.sliceEnd = math.huge
WC.Step(Store.jobs[slot],math.huge)
assert(coroutine.status(Store.jobs[slot].co) == "suspended")
local prior = C.Facts()
local replacement = {}
for k,v in pairs(prior) do replacement[k]=v end
C.Facts = function() return replacement end
Store.sliceEnd = math.huge
while Store.jobs[slot] do WC.Step(Store.jobs[slot],math.huge) end
C.Facts = function() return prior end
assert(not C.BookLayers.peekFused(e,MAP), "superseded facts published")
assert(PROVIDED.compendium.map("npc",npc,MAP).loading)
while Store.jobs[slot] do WC.Step(Store.jobs[slot],math.huge) end
local final = PROVIDED.compendium.map("npc",npc,MAP)
assert(#final.areas == 1 and not final.loading)
assert(final.areas[1].fused.outline.n > 1 and final.areas[1].outline and not final.areas[1].fused.shape)
