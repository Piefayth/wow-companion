"""Walk Counter's mouse order model on synthetic auction IDs; no live trade calls."""
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.client import spawn_base_vm
from wowsim.market import BAGS, CORE, COUNTER_GAME as GAME


def main():
    lua = spawn_base_vm()
    lua.execute(GAME)
    lua.execute((Path(CORE).parent / "WowCompanion_Market" / "ReadModel.lua").read_text(encoding="utf8"))
    lua.execute("""
        WC.Style = { Count=tostring, Ago=tostring, Money=function(c) return math.floor(c) .. "c" end }; WC.HOLD=0.8
        WC.Mouse = function() return true end
        WC.CanType = WC.Mouse
        WC.Market.Version = function(l) return l end
        WC.Trade.Quote = function(id,n) return PENDING and PENDING.id==id and PENDING.n==n and PENDING.total end
        UnitGUID = function() return "tester" end
        local function tap(...) CALL={...} end
        WC.Trade.Bid = function(a,n,id) tap("bid",a,n,id) end
        WC.Trade.BuyListing = function(a,n,id) tap("buy",a,n,id) end
        WC.Trade.Buy = function(id,n,cap,cb,hold,expect) tap("commodity",id,n,expect) end
    """)
    lua.execute((Path(CORE) / "ItemNames.lua").read_text(encoding="utf-8"))
    lua.execute((Path(CORE) / "Row.lua").read_text(encoding="utf-8"))
    # the money field, the tool page's (ToolPage.lua)
    lua.execute("local S = WC.Style\n" + re.search(r"(?ms)^local WORTH =.*?^end$", (Path(CORE) / "ToolPage.lua").read_text(encoding="utf-8")).group(0))
    lua.execute((Path(CORE) / "Chart.lua").read_text(encoding="utf-8"))
    for name in ("AuctionBuy.lua", "AuctionBuying.lua"):
        lua.execute((Path(BAGS) / name).read_text(encoding="utf-8"))
    lua.execute("""
        local t={Later=function() end,Draw=function() end,Form=function(_,key,title,fields) D=fields end,
            ShowChart=function() end,Lines=function() end,LinesFit=function() return 10 end,chart={Plot=function() end}}
        local X=WC.AuctionBuying
        LOOK={id=9999,full=true,rows={{auctionID=1,link="123",each=200,units=1,minBid=50},{auctionID=2,link="124",each=200,units=1,minBid=50}}}
        local item=X.BuyPlace(9999)
        function t:Top() return item end
        local rows=item.items(t)
        assert(rows[1].widget and not rows[1].dest)
        assert(rows[3].listing.auctionID==2 and rows[3].kind=="thing" and rows[3].action.hold and not rows[3].dest)
        assert(#rows[1].widget.names==3 and rows[1].widget.chosen==1)
        rows[1].widget.pick(3); local filtered=item.items(t)
        assert(#filtered==2 and filtered[2].listing.auctionID==2 and filtered[1].widget.chosen==3)
        filtered[1].widget.pick(1)
        local function drawBid()
            local r=item.items(t)[3]
            item.panel(t,r)
            assert(D[2].kind=="command" and D[2].action.secure and D[2].action.hold)
            return D[2]
        end
        local function edit(i,value)
            WC.ToolType=function(_,_,_,change) change(value) end
            D[1].widget.onCell(i)
            return drawBid()
        end
        local bid=drawBid()
        assert(not CALL and bid.name=="Bid 50c")
        LOOK.rows[2].minBid=55; bid.action.fn(); assert(not CALL,"stale minimum accepted")
        drawBid().action.fn(); assert(CALL[1]=="bid" and CALL[2]==2 and CALL[3]==55)
        CALL=nil
        assert(D[1].widget.copper==55)
        assert(edit(3,"100").action.cant and not item.items(t)[3].action.cant)
        assert(edit(2,"1").action.cant and edit(3,"").action.cant)
        local silver=edit(3,"25"); assert(silver.name=="Bid 125c"); silver.action.fn()
        assert(CALL[1]=="bid" and CALL[3]==125)
        CALL=nil
        local buy=edit(1,"1"); assert(buy.name=="Buy for 200c")
        buy.action.fn(); assert(CALL[1]=="buy" and CALL[2]==2 and CALL[3]==200)
        CALL=nil; table.remove(LOOK.rows,2); buy.action.fn(); assert(not CALL)
        local mybid=X.ListingOrder(9999,1)
        local same=mybid.buy(LOOK.rows[1]); LOOK.rows[1].each=201; same.fn(); assert(not CALL)
        LOOK={id=4234,full=true,commodity=true,rows={{each=20,units=4},{each=20,units=1,mine=true}}}
        local stack=X.BuyPlace(4234)
        t.ShowChart=function() end; t.Lines=function() end; t.LinesFit=function() return 10 end; t.chart={Plot=function() end}
        local function draw()
            local rows=stack.items(t)
            stack.panel(t)
            ACT=rows[2]
            assert(ACT.kind=="command" and ACT.key=="buy" and ACT.action and ACT.action.words==ACT.name)
            return rows
        end
        local rows=draw()
        assert(rows[1].detail=="4 available" and ACT.name=="Buy 1 for 20c")
        WC.ToolType=function(_,_,_,fn) fn("3") end
        rows[1].widget.onClick(); rows=draw(); assert(not CALL,"typing bought something")
        assert(rows[1].widget and ACT.name=="Buy 3 for 60c")
        local stock = LOOK
        LOOK=nil; rows=draw()
        assert(ACT.action.cant and rows[1].detail=="Checking stock" and rows[1].widget.text=="3")
        local blocked=ACT; blocked.action.fn(); assert(not CALL)
        LOOK,FAILED=stock,{[4234]={why="no answer"}}; ANSWER_ITEM(4234); rows=draw()
        assert(ACT.action.cant and rows[1].detail=="Read failed" and rows[1].widget.text=="3")
        LOOK,FAILED=stock,nil; rows=draw()
        local old=ACT
        LOOK.rows[1].units=2; old.action.fn(); assert(not CALL,"silently bought partial quantity")
        LOOK.rows[1].units=4; LOOK.rows[1].each=21; old.action.fn(); assert(not CALL,"changed quote accepted")
        draw(); ACT.action.fn(); assert(CALL[1]=="commodity" and CALL[2]==4234 and CALL[3]==3 and CALL[4]==63)
        CALL=nil
        WC.ToolType=function(_,_,_,fn) fn("") end
        rows[1].widget.onClick(); draw(); ACT.action.fn(); assert(not CALL and ACT.action.cant)
        OPEN=nil; draw(); ACT.action.fn(); assert(not CALL)
        X.query="cloth"
        WC.ToolType=function(owner,key,value) assert(owner==t and key=="find" and value=="") end
        X.front.verbs(t)[1].run()
        assert(X.query=="")
    """)
    print("OK: mouse variants, exact auctions, stale terms, bid-to-buyout, commodity quantity and total")


if __name__ == "__main__":
    main()
