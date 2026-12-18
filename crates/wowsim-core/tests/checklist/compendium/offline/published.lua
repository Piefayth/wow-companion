local e,d = CompendiumEGLink,CompendiumDropTables
assert(e.formatVersion==1 and d.formatVersion==1 and e.provenance~=d.provenance)
assert(e.licence=="CC BY 4.0" and d.licence=="CC BY-SA 4.0" and d.imports[1].licence=="MIT")
local npc=HarvestChecklist.Claims.Npc(42)
assert(npc.name=='Mira "M"' and npc.offers[1] and npc.takes[2])
assert(npc.drops.kills==3 and npc.drops.solo.items[1].qty==4)
local drops = HarvestChecklist.Claims.Drops(42)
assert(drops==npc.drops and drops.items[1].item==55 and drops.items[1].qty==4)
assert(drops.solo.items[1].drops==2 and #drops.skins==0)
