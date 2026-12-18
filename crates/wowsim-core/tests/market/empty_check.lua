local m = Harvest.Model.new({}, Harvest.Write)
Harvest.Session = function() return m end
Harvest.Model.Kill(m, "corpse", 100, {npc=9, group=0})
Harvest.Model.Verdict(m, "corpse", true, 0)
Fire("LOOT_OPENED")
Harvest.Model.Verdict(m, "corpse", false, 0)
Fire("LOOT_CLOSED")
assert(#WRITTEN == 3 and WRITTEN[3].kind=="empty" and not WRITTEN[3].src)
local node,other,wolf = "GameObject-0-1-1-1-1617-0000000001","GameObject-0-1-1-1-1618-0000000002","Creature-0-1-1-1-2956-0000000003"
local function check(src,id,rank,...)
    local r=Cast(...)
    assert(r and r.kind=="empty" and r.src==src)
    if src then assert(r.id==id and (not rank or r.rank==rank)) end
end
check("object",1617,2,2366,"Peacebloom",node,"Peacebloom",nil,nil,node,nil)
check("npc",2956,2,2366,"Wolf",wolf,"Wolf",nil,nil,wolf,nil)
check("npc",2956,2,2575,"Wolf",nil,nil,wolf,"Wolf",nil,wolf)
check("npc",2956,nil,8613,"Wolf",nil,nil,wolf,"Wolf",nil,wolf)
check(nil,nil,nil,8613,"Wolf",nil,nil,wolf,"Wolf",nil,"Creature-0-1-1-1-2957-0000000004")
check(nil,nil,nil,8613,"Peacebloom",node,"Peacebloom",nil,nil,node,nil)
check(nil,nil,nil,2366,"Silverleaf",other,"Peacebloom",nil,nil,other,nil)
Harvest.Group=function() return 3 end
local grouped=Cast(2366,"Peacebloom",node,"Peacebloom",nil,nil,node,nil)
assert(grouped.group==3)
GROUPED=Harvest.Model.Line(grouped,1)
Harvest.Group=function() return 0 end
Enum.LootSlotType = { Item = 1 }
GetNumLootItems = function() return 1 end
GetLootSlotType = function() return 1 end
GetLootSlotLink = function() return "item:101" end
GetLootSlotInfo = function() return nil, nil, 2 end
C_Item = { GetItemInfoInstant = function() return 101 end }
Harvest.Tap = function() end
Harvest.UnitOf = function() return "target" end
UnitIsDead = function() return true end
local mob = "Creature-0-1-1-1-2956-0000000003"
GetLootSourceInfo = function() return mob, 1 end
for spell, kind in pairs({[2366]="herb", [2575]="mine"}) do
    local r = Cast(spell, "Wolf", mob, "Wolf", nil, nil, nil, nil)
    assert(r.src == "npc" and r.window == kind and r.items[101] == 2 and r.rank == 2)
end
Cast(2575, "Vein", "GameObject-0-1-1-1-1732-0000000003", "Vein")
assert(WRITTEN[#WRITTEN].window == "kill", "node cast leaked onto corpse")
WRITTEN={}
GUIDS={softinteract="GameObject-0-1-1-1-1732-0000000003"}
HarvestDB={on=true}
local herb,mine="Requires Herbalism 175","Requires Mining 175"
for _,words in ipairs({herb,mine,herb}) do Fire("UI_ERROR_MESSAGE",1,words) end
Fire("UI_ERROR_MESSAGE",1,nil)
HarvestDB.on=false
Fire("UI_ERROR_MESSAGE",1,"Not recording")
assert(#WRITTEN==5 and #HarvestDB.messages==2)
assert(Harvest.ErrorText(1)==herb and Harvest.ErrorText(2)==mine)
local keys={kind=true,src=true,id=true,map=true,x=true,y=true,error=true,messageID=true}
for i,r in ipairs(WRITTEN) do
    assert(r.messageID==({1,2,1})[i])
    assert(r.kind=="balk" and r.error=="ERR_USE_LOCKED_WITH_SPELL_KNOWN_SI")
    for k in pairs(r) do assert(keys[k],k) end
end
