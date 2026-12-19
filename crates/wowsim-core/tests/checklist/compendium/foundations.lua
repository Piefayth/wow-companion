local C = HarvestChecklist
local S, FX, R, Z = C.BookStore, C.BookIndex, C.Game, C.BookZoneModel
assert(not C.Ready())
local external = assert(S.entryOf("npc:901"))
assert(external.unseen and external.claims and not S.book.npcs[901])
assert(not S.claimsReady() and not C.Ready())
S.sliceEnd = math.huge
S.placeOf(external, MAP)
S.solve()
assert(S.placeOf(external, MAP) and not C.Ready())
local published, owner = 1, {}
local token = owner
S.want("case","case",0,function()
    coroutine.yield()
    return function() published = 2 end
end, token, nil, function() return token == owner end)
S.heatWork("case")
owner = {}
S.heatWork("case")
assert(published == 1 and not S.pending("case"))

local level, off = 42, false
R.PlayerLevel = function() return level end
R.PlayerXPDisabled = function() return off end
CompendiumEGLink.turnIn = {
    [777] = "1,0,,,42,735,250,,,,,1;2,1,,,42,1,999,,,,,1;3,0,,,60,0,9900,1,,,,1\t\t1"
}
local function rewards()
    local rows = {}
    for _, section in ipairs(Z.questSections(777)) do
        assert(section.label ~= "Turn-in payouts")
        for _, row in ipairs(section.rows) do rows[row.key] = row.right end
    end
    assert(rows["reward:item:2589"] and rows["reward:rep:1:1"])
    return rows["reward:xp"], rows["reward:coin"]
end
local xp, money = rewards()
assert(xp == "735 XP" and money)
off = true
assert(not rewards())
level, off = 60, false
local capped, coin = rewards()
assert(not capped and coin == money, "level cap changed listed coin")

local fight, asks, was = true, 0, WC.InCombat
WC.InCombat = function() return fight end
C_QuestLog.RequestLoadQuestByID = function() asks = asks + 1 end
R.LoadQuest(999001)
assert(asks == 0)
fight = false
R.Resume()
R.LoadQuest(999001)
assert(asks == 1)
R.Arrived("quest",999001,false)
R.LoadQuest(999001)
assert(asks == 2)
WC.InCombat = was

BOOKPAGE:Show()
for i=1,10000 do
    TICK(.05,true)
    if C.LoadLog.read.ended and FX.built then break end
end
assert(C.LoadLog.read.ended and FX.built)
local inst = assert(R.MapOrigin(MAP))
HARVEST_ON({kind="session",time=NOW,start="chunk",schema=30,character="c1",install="A"})
HARVEST_ON({kind="interaction",src="npc",id=8,what="merchant",repair=true,
    map=MAP,art=2169,x=300,y=600,inst=inst,north=60,west=30,z=17,ze=0.1})
HARVEST_ON({kind="interaction",src="npc",id=8,what="merchant",repair=false,
    map=MAP,art=2169,x=780,y=200,inst=inst,north=20,west=78,z=51,ze=0.1})
local e = S.entry("npc",8)
local surfaces = assert(S.surfaces(e,MAP,"repair"))
assert(#surfaces==1 and surfaces[1].z==17 and surfaces[1].ze>0.1)
assert(not S.surfaces(e,MAP,"bank") and not S.surfaces(e,MAP+1))
local pin, arrived
WC.Aim.Set = function(_,_,pins) pin=pins[1] end
WC.Aim.Arrived = function() return arrived end
for i=1,100 do
    local p, pending, stale = S.placeOf(e,MAP)
    if p and not (pending or stale) then break end
    TICK(.05,true)
end
local sub = {e=e,name="Vendor",map=MAP,service="repair",placed=assert(S.placeOf(e,MAP))}
local repair=S.anchors(sub.placed,MAP,e,"repair")
assert(#sub.placed.spots>=2 and #repair==1 and repair[1].surfaces[1].z==17)
local merchant=S.anchors(sub.placed,MAP,e,"vendor")
assert(#merchant==2 and merchant[1].surfaces[1].z~=merchant[2].surfaces[1].z)
for _,pick in ipairs({"reagent","general","food"}) do
    local s=assert(S.surfaces(e,MAP,pick),pick)
    assert(#s==2,pick)
    local a=S.anchors(sub.placed,MAP,e,pick)
    assert(#a==2 and a[1].surfaces and a[2].surfaces,pick)
end
HARVEST_ON({kind="interaction",src="npc",id=99008,what="trainer",
    map=MAP,art=2169,x=400,y=500,inst=inst,north=50,west=40,z=29,ze=0.1})
local trainer = S.entry("npc",99008)
for _,pick in ipairs({"class","profession","pet","riding"}) do
    local s=assert(S.surfaces(trainer,MAP,pick),pick)
    assert(#s==1 and s[1].z==29,pick)
end
assert(not S.surfaces(trainer,MAP,"vendor") and not S.surfaces(trainer,MAP,"reagent"))
WowCompanionCompendium.BookGuide.start(sub)
assert(pin and pin.npc==8 and pin.surfaces[1].z==17 and math.abs(pin.x-30)<1e-5)
arrived=true
WowCompanionCompendium.BookGuide.step()
assert(not WowCompanionCompendium.BookGuide.cur)
local map = WowCompanionCompendium.BookMap
map.drawMap(sub)
local camera, marks, rev = map.E.cur, map.E.marks, map.E.pinRevision
assert(camera and #marks>0)
for i=1,5 do map.drawMap(sub) end
assert(camera==map.E.cur and marks==map.E.marks and rev==map.E.pinRevision)
assert(not C.LoadLog.jobError)
