C,p=HarvestChecklist,BOOKPAGE
u,n,MK,R,PV=WowCompanionCompendium.BookUI,WowCompanionCompendium.BookNav,C.BookMarket,WowCompanionCompendium.BookList,WowCompanionCompendium.BookPreview
HOUSE, pending, archived = "Horde", {}, {}
WC.Market.Open=function() return HOUSE end
WC.Trade={LookItem=function(id,done) pending[#pending+1]={id=id, house=HOUSE, done=done} end}
WC.Market.Series=function(h,id) return h=="Horde" and id==102 and archived or {} end
WC.Pages.CanOpen=function(to) return to=="buy" end
p:Show()
function item(id) u.push(C.BookPlaces.thing("item:"..id)) end
function row(key)
    for i,r in ipairs(R.items()) do if r.key==key then return r,R.slots()[i] end end
end
function shape()
    local rows, slots = {}, R.slots()
    for i,r in ipairs(R.items()) do rows[i]=r.key.."@"..slots[i].top..":"..slots[i].h end
    return table.concat(rows," ")
end
function answer(req,at,each,total,full)
    req.done({id=req.id, house=req.house, at=at, full=full,total=total,
        rows=each and {{each=each,units=total}} or {}})
end
function chart(id) u.push(C.BookPlaces.chart(id,HOUSE)) end
local ch=PV.chart()
local plot=ch.Plot
function ch:Plot(reads,line,cursor,...)
    actual,point=reads,cursor
    return plot(self,reads,line,cursor,...)
end
