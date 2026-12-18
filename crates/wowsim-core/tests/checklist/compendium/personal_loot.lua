local D=WC.LootData
WowCompanionLootDB.party[4000]={n=3,e=1,i={[99]={n=2,q=5}}}
local function window(item)
    local counts={[item]={n=1,q=2}}
    return {n=3,i=counts,r={[20]={n=2,i=counts}}}
end
WowCompanionLootDB.fish={[7]={[444]=window(101)}}
WowCompanionLootDB.containers={[445]=window(102)}
local chest=window(103)
chest.kind="object"
WowCompanionLootDB.nodes={[446]=chest}
local sample=D.LootSamples(99)[1]
assert(sample.npc==4000 and sample.group and sample.of==4 and sample.quantity==5)
local rows,rev=D.ItemSamples(99),D.revision
assert(#rows==1 and rows[1].npc==4000)
local seen={}
D.EachItem(function(id) seen[id]=true end,function() end)
rows=D.ItemSamples(99)
assert(seen[99] and #rows==1 and rows[1].npc==4000)
for i,kind in ipairs({"fish","inside","open"}) do
    local r=D.ItemSamples(100+i)
    assert(seen[100+i] and #r==1 and r[1].type==kind and r[1].of==3)
    assert((r[1].object or r[1].container)==443+i and r[1].quantity==2)
end
SCAN()
EVENTS.SKILL_LINES_CHANGED()
EVENTS.ITEM_DATA_LOAD_RESULT()
assert(D.revision==rev and D.ItemSamples(99)==rows)
WowCompanionLootDB.party[4000]=nil
D.Changed()
assert(D.revision>rev and #D.ItemSamples(99)==0)
