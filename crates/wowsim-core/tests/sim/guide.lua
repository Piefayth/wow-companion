open(P.home());settled()
HarvestChecklist.journal.fold({kind="vendor",npc=15174,rows={{item=8170}}},time())
HarvestChecklist.journal.fold({kind="offer",src="npc",id=15176,rows={{quest=8318}}},time())
choose("pick:inn");guide()
open(P.list("services",nil,"Services"));choose("pick:vendor");guide()
local pages={{P.thing("npc:15174"),nil},
{P.list("pick","inn","Innkeeper"),"npc:15174"},
{P.list("recording",nil,"Recording"),"npc:15176:visit"},
{P.list("todo",nil,"To do"),"npc:15176:take"},
{P.thing("recipe:3501"),"learn:npc:2836"},
{P.thing("item:8170"),"get:sell:npc:15174"},
{P.spell(2329),"learn:npc:1386"},
{P.list("nearby",nil,"Nearby"),"object:180448"},
{P.list("zone",1451,"Silithus"),"npc:15176"}}
for _,mouse in ipairs({false,true}) do
    Mode(mouse)
    for _,row in ipairs(pages) do
        open(row[1]);frames(3);settled()
        if row[2] then choose(row[2]) end
        guide(mouse)
    end
end
