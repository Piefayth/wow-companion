local e,C=CompendiumEGLink,HarvestChecklist.Claims
e.quest[500]="Alliance errand\t10\t\t\t\t1;95\titem,700,2\t\t500\t\t\tA\t1\t\t\t3;5"
e.quest[502]="\t\t\t\t\t*\t\t\t\t\t\t\t1\t\to800\t"
e.questText={[500]="Bring [amount] to Marin; then return.\tHello [name].\n\nGo upstairs."}
local q=C.Quest(500)
assert(q.xp==500 and q.side=="A" and #q.enders==0)
assert(C.ForRace(q.races,1) and C.ForRace(q.races,95) and not C.ForRace(q.races,96))
assert(#q.prev==2 and q.prev[1]==3 and q.prev[2]==5)
assert(q.objectives[1].id==700 and q.objectives[1].amount==2)
assert(C.QuestText(500).description=="Hello [name].\n\nGo upstairs.")
assert(C.Quest(502).enders[1].object==800 and C.ForRace(C.Quest(502).races,96))
e.vendor[600]="i8,1,0,,////,,item:8#2,2:4:23+?:5:0,1\t1\t1"
e.trainer[600]="19,0,40,1,////,1:7:5,A%2BB%2C%202,0,1,1\t1\t1"
local v,t=C.Vendor(600).rows[1],C.Trainer(600).rows[1]
assert(v.item==8 and v.key=="item:8#2" and v.startsQuest)
assert(v.bartered[2][4]==23 and v.bartered["?"][5]==0 and t.bartered[1][7]==5)
assert(t.spell==19 and t.skill==40 and t.rank==1 and t.step and not t.profession and t.abilities[1]=="A+B, 2")
local key="npc:600|quest"
e.loot[key]="6,1,0,5\t700,3,3;701,1,0,1\t1\t1\t1413"
e.lootQuest={[key]="500:5,1,0,4:700,3,6"}
local l=C.Loot(key)
assert(l.quest and l.id==600 and l.deaths==6 and l.windows==5 and l.maps[1]==1413)
assert(l.items[1].quantity==3 and l.items[2].shared==1)
local counts=C.LootQuests(key)
assert(not counts[501] and counts[500].windows==4 and counts[500].items[1].quantity==6)
