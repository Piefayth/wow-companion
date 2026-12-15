"""Compendium quote timelines on the real item page and History; simulated read-only house. And every
door to another tab on the item page opens something when pressed: away from the house the Counter's
Buy and Sell cannot be stood in, so the page offers no door to them (View listings pressed away did
nothing: it opened and left at once, 2026-12-09); at the house the door opens the Buy page."""
from pathlib import Path
import re
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim import compendium as window


def world():
    lua, _ = window.setup(17, plant=True, before_load="""
        EVENTS={}
        local module=WC.Module
        WC.Module=function(name,...)
            if name=="Compendium" then return {On=function(_,msg,fn) EVENTS[msg]=fn end} end
            return module(name,...)
        end
    """)
    lua.execute(r"""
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
""")
    return lua


if __name__ == "__main__":
    for mouse, width in ((False,360),(True,360),(False,560),(True,760)):
        lua=world()
        lua.globals().MOUSE, lua.globals().WIDTH=mouse,width
        lua.execute(r"""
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
""")
    # the links between tabs, Pages.lua's own registry (WC.Pages.Opens/CanOpen/Open)
    lua = world()
    pages = (Path(__file__).resolve().parent.parent / "addon" / "WowCompanion" / "Pages.lua").read_text(encoding="utf-8")
    links = re.search(r"(?ms)^function Pages\.Opens\(.*?^function Pages\.Open\(.*?^end$", pages)
    if not links:
        sys.exit("Pages.lua's openers not found")
    lua.execute("local Pages = {}; local K = { destinations = {} }\n" + links.group(0) +
                "\nWC.Pages.Opens, WC.Pages.CanOpen, WC.Pages.Open = Pages.Opens, Pages.CanOpen, Pages.Open")
    lua.execute(r"""
u.shift:SetSize(560,360);u.lay()
OPENED={}
WC.Pages.Opens("buy", function(id) OPENED[#OPENED+1]="buy:"..id end, function() return HOUSE ~= nil end)
WC.Pages.Opens("selling", function(id) OPENED[#OPENED+1]="sell:"..tostring(id) end, function() return HOUSE ~= nil end)
-- every door to another tab on the page, pressed: each opens what it names
function doors()
    local said={}
    for i,r in ipairs(R.items()) do
        if r.dest and r.dest.place.kind=="link" then
            local before=#OPENED
            u.cross.Plain(r)
            said[#said+1]=r.key..(#OPENED>before and ">"..OPENED[#OPENED] or ">nothing")
        end
    end
    return table.concat(said," ")
end
-- item 101: the home house's last read lists it (the harness's Latest), its history one read
WC.Market.Series=function(h,id) return id==101 and {{taken=NOW-100,low=50,gone=0}} or {} end
HOUSE=nil
item(101)
AWAY=doors()
HOUSE="Horde"
WowCompanionCompendium.BookRedraw()
HERE=doors()
""")
    away, here = lua.eval("AWAY"), lua.eval("HERE")
    assert away == "", "away from the house, a door to the Counter that opens nothing: " + away
    assert "price:now>buy:101" in here and "nothing" not in here, "at the house, the doors: " + here
    print("Dated quote, equal-time points, fixed item rows, partial/empty/error, late selection/house, every door opens: passed.")
