"""Walk Counter's mouse order model on synthetic auction IDs; no live trade calls."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame
from harness_counter import BAGS, CORE, GAME


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    lua.execute((Path(CORE).parent / "WowCompanion_Market" / "ReadModel.lua").read_text(encoding="utf8"))
    lua.execute("""
        WC.Style = { Count=tostring, Ago=tostring }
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
    lua.execute((Path(CORE) / "Chart.lua").read_text(encoding="utf-8"))
    for name in ("AuctionBuy.lua", "AuctionBuying.lua"):
        lua.execute((Path(BAGS) / name).read_text(encoding="utf-8"))
    lua.execute("""
        local t={Details=function(_,r) D=r end,Later=function() end,Draw=function() end,
            list={RowOf=function() return {} end}}
        local X=WC.AuctionBuying
        local function action(label)
            for _,r in ipairs(D) do if r.label and r.label:find(label,1,true)==1 then return r end end
            error("No action " .. label)
        end
        LOOK={id=9999,full=true,rows={{auctionID=1,link="123",each=200,minBid=50},{auctionID=2,link="124",each=200,minBid=50}}}
        local item=X.BuyPlace(9999)
        local rows=item.items(t)
        -- the version: a dropdown at the list's top, never a page; a listing: a thing selected to read
        assert(rows[1].choices and not rows[1].go, "variant opened a page")
        assert(rows[3].listing.auctionID==2 and rows[3].kind == "thing" and not rows[3].press and not rows[3].go)
        function t:Top() return item end
        assert(#rows[1].choices.names==3 and rows[1].choices.chosen==1)
        rows[1].choices.pick(3); local filtered=item.items(t)
        assert(#filtered==2 and filtered[2].listing.auctionID==2, "filter did not stay with the shelf")
        assert(filtered[1].choices.chosen==3)
        filtered[1].choices.pick(1); rows=item.items(t)
        local sel=rows[3]
        item.panel(t, sel)
        assert(not CALL, "selection spent")
        local bid=action("Bid ")
        LOOK.rows[2].minBid=55; bid.run(); assert(not CALL,"stale minimum accepted")
        item.panel(t, sel); action("Bid ").run(); assert(CALL[1]=="bid" and CALL[2]==2 and CALL[3]==55)
        CALL=nil
        local coins
        for _,r in ipairs(D) do if r.coins then coins=r end end
        assert(table.concat(coins.coins,":")=="0:0:55")
        coins.change(3,"100"); item.panel(t, sel); assert(action("Bid").disabled and not action("Buy").disabled)
        coins.change(2,"1"); coins.change(3,""); item.panel(t, sel); assert(action("Bid").disabled)
        coins.change(3,"25"); item.panel(t, sel); local silver=action("Bid 125c"); silver.run()
        assert(CALL[1]=="bid" and CALL[3]==125)
        CALL=nil; coins.change(1,"1")
        item.panel(t, sel)
        local buy=action("Buy for"); buy.run(); assert(CALL[1]=="buy" and CALL[2]==2 and CALL[3]==200)
        CALL=nil; table.remove(LOOK.rows,2); buy.run(); assert(not CALL)
        item.panel(t, sel); assert(D[1].text:find("no longer") and action("Refresh listings").token)
        local mybid=X.ListingOrder(9999,1)
        mybid(t,"Outbid"); assert(D[1].text=="Outbid"); local same=action("Buy for"); LOOK.rows[1].each=201; same.run(); assert(not CALL)
        LOOK={id=4234,commodity=true,rows={{each=20,units=4},{each=20,units=1,mine=true}}}
        local stack=X.BuyPlace(4234)
        t.ShowChart=function() end; t.Lines=function() end; t.LinesFit=function() return 10 end; t.chart={Plot=function() end}
        local function draw()
            local rows=stack.items(t)
            stack.panel(t)
            ACT=rows[2]
            assert(ACT.kind=="command" and ACT.key=="buy" and ACT.press and ACT.press.words==ACT.name)
            return rows
        end
        local rows=draw()
        assert(rows[1].detail=="4 available" and ACT.name=="Buy 1 for 20c")
        WC.ToolType=function(_,_,_,fn) fn("3") end
        rows[1].number.onClick(); rows=draw(); assert(not CALL,"typing bought something")
        assert(rows[1].number and ACT.name=="Buy 3 for 60c")
        local stock = LOOK
        LOOK=nil; rows=draw()
        assert(ACT.cant and rows[1].detail=="Checking stock" and rows[1].number.text=="3")
        local blocked=ACT; blocked.press.fn(); assert(not CALL)
        LOOK,FAILED=stock,{[4234]={why="no answer"}}; rows=draw()
        assert(ACT.cant and rows[1].detail=="Read failed" and rows[1].number.text=="3")
        LOOK,FAILED=stock,nil; rows=draw()
        local old=ACT
        LOOK.rows[1].units=2; old.press.fn(); assert(not CALL,"silently bought partial quantity")
        LOOK.rows[1].units=4; LOOK.rows[1].each=21; old.press.fn(); assert(not CALL,"changed quote accepted")
        draw(); ACT.press.fn(); assert(CALL[1]=="commodity" and CALL[2]==4234 and CALL[3]==3 and CALL[4]==63)
        CALL=nil
        WC.ToolType=function(_,_,_,fn) fn("") end
        rows[1].number.onClick(); draw(); ACT.press.fn(); assert(not CALL and ACT.cant)
        OPEN=nil; draw(); ACT.press.fn(); assert(not CALL)
        X.query="cloth"
        WC.ToolType=function(owner,key,value) assert(owner==t and key=="find" and value=="") end
        X.front.verbs(t)[1].run()
        assert(X.query=="")
    """)
    print("OK: mouse variants, exact auctions, stale terms, bid-to-buyout, commodity quantity and total")


if __name__ == "__main__":
    main()
