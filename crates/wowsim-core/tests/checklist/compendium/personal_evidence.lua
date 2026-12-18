local C,nav=HarvestChecklist,PROVIDED.nav
local S=C.BookStore
C.Read()
for i=1,100 do TICK(.05,true) if S.known() then break end end
local rec={kind="trainer",npc=900,type=2,rows={{spell=2660}},map=MAP,x=100,y=200}
C.journal.fold(rec,20)
local line=assert(CompendiumProfessions.ProfessionSpells[2660])
assert(C.BookIndex.professionsOf(S.entry("npc",900))[line]=="ours")
nav.nearest("trainer",line)
S.sliceEnd=math.huge
S.solve()
local nearest=assert(nav.nearest("trainer",line))
assert(nearest.npc==900 and not nav.nearest("trainer",line+1))
