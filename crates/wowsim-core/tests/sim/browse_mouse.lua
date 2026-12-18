warm()
Mode(true)
HarvestChecklist.journal.fold({kind="offer",src="npc",id=15176,rows={{quest=8318}}},time())
HarvestChecklist.journal.fold({kind="vendor",npc=15174,rows={{item=8170}}},time())
hooksecurefunc(MenuUtil, "CreateContextMenu", function(b) menuOwner = b end)
open(P.list("browse",nil,"Browse"));settled()
click(visibleRow("browse:dungeons"));settled()
assert(W.BookNav:Top().place.id=="list:dungeons:")
for _,row in ipairs({{P.list("nearby",nil,"Nearby"),"object:180448","object:180448"},
{P.list("zone",1451,"Silithus"),"npc:15176","npc:15176"},
{P.list("pick","inn","Innkeeper"),"npc:15174","npc:15174"},
{P.list("recording",nil,"Recording"),"npc:15176:visit","npc:15176"},
{P.list("todo",nil,"To do"),"npc:15176:take","npc:15176"},
{P.thing("recipe:3501"),"learn:npc:2836","npc:2836"},
{P.spell(2329),"learn:npc:1386","npc:1386"},
{P.thing("item:8170"),"get:sell:npc:15174","npc:15174"}}) do
    open(row[1]);settled()
    local source=W.BookNav:Top().place.id
    local b = visibleRow(row[2])
    menuOwner = nil
    TRIGGER(b, "OnMouseDown", "RightButton")
    TRIGGER(b, "OnClick", "RightButton")
    assert(menuOwner == b)
    local id,key=selection()
    assert(id==source and key==row[2] and not WC.Aim.Holds("compendium"))
    click(verb("Open"));settled()
    assert(W.BookNav:Top().place.key==row[3])
end
