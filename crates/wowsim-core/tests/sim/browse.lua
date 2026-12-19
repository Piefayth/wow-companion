warm()
step("Down","home:here");step("Up","home:find");step("Down","home:here")
visit("list:zone:1451")
choose("pick:vendor");step("Right","pick:repair");step("Left","pick:vendor");tabs()
for _,entry in ipairs(U.more(R.selectedItem())) do
    assert(not entry[1]:find("Battlemaster",1,true),"Home nearest tile menu must not offer Battlemaster")
end
for _,pair in ipairs({{P.list("zone",1451,"Silithus"),"vendor"},{P.list("nearby",nil,"Nearby"),"vendor"},{P.list("recording",nil,"Recording"),"visit"}}) do
    local before=filter(unpack(pair));tabs()
    visit("thing:"..before[2]:gsub(":visit$",""));unchanged(before)
end
for _,row in ipairs({{P.list("browse",nil,"Browse"),"browse:services","browse:dungeons","list:services:"},
{P.thing("npc:15174"),"zone:1451","ref:Starts:quest:8307","list:zone:1451"},
{P.list("pick","inn","Innkeeper"),"npc:15174","npc:12777","thing:npc:15174"},
{P.spell(2329),"learn:npc:1386","learn:npc:2132","thing:npc:1386"}}) do
    open(row[1]);settled();step("Down",row[3]);step("Up",row[2]);tabs();visit(row[4])
end
open(P.list("services",nil,"Services"));settled()
choose("pick:battlemaster");tap("Cross");settled()
assert(W.BookNav:Top().place.id=="list:pick:battlemaster")
local seenBM={}
for _,r in ipairs(R.items()) do if r.e then seenBM[r.key]=r.relation or "seen" end end
assert(seenBM["npc:7410"]=="seen" and seenBM["npc:347"]=="baseline_unverified","Browse battlemasters should list EG Link and Baseline NPCs")
