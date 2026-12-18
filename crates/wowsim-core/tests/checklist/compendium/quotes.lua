u.shift:SetSize(WIDTH,360);u.lay()
item(101); item(102); local req=pending[#pending]
assert(#pending==2 and req.id==102)
local fixed, chartHeight=shape(), PV.chart():GetHeight()
if not MOUSE then local _,s=row("price:history"); WowCompanionCompendium.BookList.choose(s.stop) end
local function stable()
    WowCompanionCompendium.BookRedraw(); assert(shape()==fixed,"quote moved item rows")
    assert(PV.chart():GetHeight()==chartHeight,"quote resized preview")
    if not MOUSE then assert(R.selectedItem().key=="price:history","completion stole selection") end
end
answer(pending[1],NOW,99,1,true); stable()
assert(MK.visit.wait and not MK.visit.look)
local function state(words)
    local r,s=row("price:quote"); assert(r and r.note==words and not s.stop,words)
    assert(row("price:history").dest.place.item==102 and row("price:now").dest.place.arg==102)
end
state("Reading listings")
local t=NOW; answer(req,t,25,6,true); stable();state("25c each")
local stamp="Checked "..date("%b %d, %H:%M:%S",t)
assert(row("head:price").right==stamp)
assert(PV.facts()[1]:GetText()==stamp..": 25c each")
local refresh=row("price:refresh")
local function reload() u.cross.Plain(refresh) end
reload();stable();state("Reading listings");assert(not WC.Row.Action(row("price:refresh")))
assert(#pending==3); local changed=pending[3]
reload();assert(#pending==3,"old action reissued request")
assert(not MK.visit.look and row("head:price").right=="Listings")
changed.done(nil,"timeout");stable();state("No current quote")
assert(row("head:price").right=="Listings" and PV.facts()[1]:GetText()=="Listings: No current quote")
local function retry() u.cross.Plain(row("price:refresh"));return pending[#pending] end
answer(retry(),t,nil,0,true);stable();state("None listed")
answer(retry(),t,nil,nil,true);stable();state("No buyout seen")
answer(retry(),t,nil,0,false);stable();state("No current quote")
answer(retry(),t,nil,4,true);stable();state("No buyout")
retry().done({id=102,house=HOUSE,at=t,total=0,partial=true,rows={}});stable();state("No current quote")
local abandoned=retry();chart(102)
answer(abandoned,t,90,1,true); assert(MK.visit.wait)
local latest=pending[#pending]
archived[1]={taken=t,low=80,gone=5}
answer(latest,t,35,3,true);WowCompanionCompendium.BookRedraw()
assert(PV.facts()[1]:GetText()==stamp..": 35c each",PV.facts()[1]:GetText())
assert(#actual==2 and actual[1].low==80 and actual[2].low==35 and actual[2].live)
assert(not actual[2].gone and #archived==1 and archived[1].gone==5 and not archived[1].live)
local lay=WC.ChartLayout(actual,t-50,t+50,nil,200,120,28)
local last=actual[2]
WC.ChartQuote(actual,MK.visit.look,HOUSE,102)
assert(#actual==2 and actual[2]==last,"duplicate same second/price")
assert(#lay.dots==2 and lay.dots[1].x==lay.dots[2].x and lay.dots[1].y~=lay.dots[2].y and #lay.bars==1)
local stats=PV.facts()[MOUSE and 2 or 3]:GetText()
assert(stats:match("low 80c") and stats:match("high 80c") and stats:match("1 read$"),stats)
if MOUSE then
    local plot
    for _,frame in ipairs(FRAMES) do
        if frame:GetParent()==PV.chart() and frame:GetScript("OnSizeChanged") then plot=frame;break end
    end
    plot:SetSize(200,120)
    local pointed,x,y
    GetCursorPosition=function() return x,y end
    PV.chart():Inspect(function(_,r) pointed=r end)
    PV.chart():Plot(actual,nil,nil,100,t+50,false)
    for i,d in ipairs(lay.dots) do
        x,y=plot:GetLeft()+d.x,plot:GetBottom()+d.y
        plot:GetScript("OnEnter")(plot)
        assert(pointed==actual[i],"same-second tooltip hit the other price")
    end
else
    n:Top().read=2;WowCompanionCompendium.BookRedraw()
    assert(point==actual[2] and PV.facts()[2]:GetText():match("^Listing buyout"))
    n:Top().read=1;WowCompanionCompendium.BookRedraw()
    assert(point==actual[1] and PV.facts()[2]:GetText():find("5 left",1,true))
end
-- The market changed after our check. A redraw is not another observation.
local count=#pending
NOW=NOW+86400
archived[2]={taken=NOW,low=91,gone=0}
for _,event in ipairs({"MARKET_SCAN","AH_BOUGHT","AUCTION_POSTED"}) do
    if event=="MARKET_SCAN" then
        MK.fresh()
        MK.summary[102]=true
        EVENTS[event]({house=HOUSE,taken=NOW})
        MK.fresh()
        assert(not MK.summary[102], "scan publication invalidates even at the same timestamp")
    elseif event=="AH_BOUGHT" then EVENTS[event](102,1)
    else EVENTS[event](77,102,1,2) end
    WowCompanionCompendium.BookRedraw()
    assert(PV.facts()[1]:GetText()==stamp..": 35c each" and #pending==count)
    assert(#actual==2 and actual[#actual].low==91)
end
-- Explicit refresh, house switch, then late answers; neither a check nor navigation buys.
MK.priceVisit(n:Top().place,true);local old=pending[#pending]
n:Top().place.house="Neutral";WowCompanionCompendium.BookRedraw();assert(not MK.visit)
HOUSE="Neutral";WowCompanionCompendium.BookRedraw();local other=pending[#pending]
answer(old,NOW,3,1,true);assert(MK.visit.wait)
answer(other,NOW,48,1,true);WowCompanionCompendium.BookRedraw()
assert(#actual==1 and actual[1].low==48 and PV.facts()[1]:GetText():match("48c each$"))
