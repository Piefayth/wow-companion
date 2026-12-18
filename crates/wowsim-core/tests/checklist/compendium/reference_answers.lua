local C=HarvestChecklist
local S,X=C.BookStore,C.BookIndex
C.Game.MapInfo=function(m) return {mapID=m,mapType=3,name="Zone "..m} end
C.Game.PlayerFaction=function() return "Alliance" end
C.Read()
for i=1,100 do TICK(.05,true) if S.known() then break end end
local repair=X.pick("repair")
local b=C.Claims.BaselineNpc(228)
local seen=C.Book.blank(228)
seen.windows.merchant=true
seen.facts={}
assert(X.answers(seen,repair)=="unchecked" and X.serviceHints(seen,b).repair)
local row=C.BookListModel.pickRow(seen,repair)
assert(row.unchecked and row.why=="? Open its shop" and not row.relation,
    "a seen vendor's unchecked repair must not become the pack's reference answer")
local tally=C.BookListModel.nearestAll({seen}).repair
assert(tally.unchecked==1 and tally.all==0)
local unseen=C.Book.blank(228)
assert(X.answers(unseen,repair)=="no")
row=C.BookListModel.pickRow(unseen,repair)
assert(row.relation=="baseline_unverified" and not row.unchecked)
