"""Mutation ownership, terminal evidence and query provenance under Lua 5.1."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from wowsim import market as sim_market
import luagame


def order():
    lua = luagame.runtime()
    lua.execute(sim_market.PURCHASE_GAME)
    sim_market.load_purchase(lua)
    _, seller = sim_market.post_world(lua)
    lua.globals().seller = seller
    return lua


def trade_world():
    lua = luagame.runtime()
    lua.execute("""
        local function noop() end
        local function yes() return true end
        WC={Trade={Coins=tostring},Market={Open=function() return HOUSE_OPEN end},
            Send=noop, Say=noop}
        HOUSE_OPEN = "Horde"
        local waiting={}
        function WC.Held() return COMBAT or SECRET end
        function WC.AfterCombat(fn, held)
            if held() then waiting[#waiting+1]=fn else fn() end
        end
        function resume()
            assert(not WC.Held())
            local list=waiting
            waiting={}
            for _,fn in ipairs(list) do fn() end
        end
        WowCompanionMarketDB={}
        Enum={AuctionStatus={Active=1,Sold=2},AuctionHouseSortOrder={Price=0,Name=1}}
        time=function() return 1000 end
        date=function() return "12-16 12:00:00" end
        GetTime=time
        UnitName=function() return "Seller" end
        UnitGUID=UnitName
        UnitFactionGroup=function() return "Horde" end
        GetMoney=function() return 500 end
        C_Item={GetItemInfo=function() return "Leather", "item:1" end, DoesItemExistByID=yes}
        Item={CreateFromItemID=function() return {ContinueOnItemLoad=function(_,fn) fn() end} end}
        InCombatLockdown=function() return COMBAT end
        timers={}
        local delays={}
        C_Timer={After=function(s,fn) delays[fn]=s timers[#timers+1]=fn end}
        function CreateFrame()
            return {RegisterEvent=noop,SetScript=function(_,k,fn) if k=="OnEvent" then event=fn end end}
        end
        function runTimers(delay)
            local list = timers
            timers = {}
            for _,fn in ipairs(list) do
                if delays[fn]==(delay or 0) then fn() else timers[#timers+1]=fn end
            end
        end
        function row(status,n)
            return {status=status,quantity=n,itemLink="item:1",itemKey={itemID=1},auctionID=20,buyoutAmount=100}
        end
        rows={row(1,2)}
        function partial() rows={row(1,1), row(2,1)} end
        function sold() rows={row(2,2)} end
        queries, bids, returns = 0, 0, 0
        searchCalls, books, AH_READY = {}, {}, true
        C_AuctionHouse={IsThrottledMessageSystemReady=function() return AH_READY end,
            QueryOwnedAuctions=function() queries=queries+1 end, QueryBids=function() bids=bids+1 end,
            HasFullOwnedAuctionResults=function() assert(not HIDDEN) return not PARTIAL end,
            GetNumOwnedAuctions=function() return #rows end,
            GetOwnedAuctionInfo=function(i) assert(not BLOCKED) return rows[i] end,
            CanCancelAuction=yes,GetCancelCost=function() return 5 end,
            CancelAuction=function(id) cancelled=id end, GetNumBids=function() return 0 end, HasFullBidResults=yes,
            MakeItemKey=function(id) return {itemID=id} end,GetItemKeyInfo=function() return {isCommodity=true} end,
            HasSearchResults=function() return false end,
            SendSearchQuery=function(k) searchCalls[#searchCalls+1]=k.itemID end,
            GetCommoditySearchResultsQuantity=function(id)
                local b = books[id] or {}
                local n = 0
                for _, r in ipairs(b) do n = n + r[2] end
                return n
            end,
            GetNumCommoditySearchResults=function(id) return #(books[id] or {}) end,
            GetCommoditySearchResultInfo=function(id, i)
                local r = books[id][i]
                return {unitPrice=r[1], quantity=r[2], numOwnerItems=0}
            end,
            HasFullCommoditySearchResults=yes,
            StartCommoditiesPurchase=noop,GetQuoteDurationRemaining=function() return 4 end,
            ConfirmCommoditiesPurchase=function() confirmed=true end,
            CancelCommoditiesPurchase=function() returns=returns+1 end}
    """)
    luagame.gate(lua)
    lua.execute("""
        local agent=WC.AgentCode
        WC.AgentCode=function() return SECRET or AGENT or agent() end
        WC.Pressing=function() return true end
    """)
    market = lua.table(Wrap=lua.eval("function(api) return api end"), OnOwnTrades=lambda fn: None)
    for name in ("HouseQueue", "ReadModel", "PostModel", "PurchaseModel", "Trade"):
        lua.execute((Path(__file__).resolve().parents[1] / f"addon/WowCompanion_Market/{name}.lua").read_text(), "Market", market)
    return lua


def trade():
    trade_world().execute("""
        local T=WC.Trade
        event(nil,"AUCTION_HOUSE_SHOW")
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"BIDS_UPDATED")
        local calls=0
        T.Buy(2,2,50,function(ok)
            if ok then calls=calls+1 end
            error("subscriber failed")
        end)
        event(nil,"COMMODITY_PRICE_UPDATED",50,100)
        assert(confirmed)
        T.AskOwned()
        C_Item.GetItemInfo=function() error("restricted item data") end
        event(nil,"COMMODITY_PURCHASE_SUCCEEDED")
        event(nil,"COMMODITY_PURCHASE_SUCCEEDED")
        local bought=0
        for _,r in ipairs(T.Record()) do if r.ev=="bought" then bought=bought+1 end end
        assert(calls==1 and bought==1 and not T.Pending() and queries==2)
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(T.Ready())
    """)
    trade_world().execute("""
        local T=WC.Trade
        event(nil,"AUCTION_HOUSE_SHOW")
        SECRET,HIDDEN=true,true
        event(nil,"OWNED_AUCTIONS_UPDATED")
        for _,fn in ipairs(timers) do fn() end
        SECRET,HIDDEN=false,false
        resume()
        assert(queries==2 and bids==0)
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(bids==1 and T.CanCancel(20))
        event(nil,"BIDS_UPDATED")
        assert(T.Ready())
    """)
    trade_world().execute("""
        local T=WC.Trade
        event(nil,"AUCTION_HOUSE_SHOW")
        SECRET,HIDDEN=true,true
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(not T.Ready() and select(2,T.Listings()).status=="unavailable" and bids==0)
        SECRET,HIDDEN=false,false
        resume()
        assert(queries==1 and T.CanCancel(20) and bids==1)
        local count=C_AuctionHouse.GetNumBids
        C_AuctionHouse.GetNumBids=function() error("restricted") end
        SECRET=true
        event(nil,"BIDS_UPDATED")
        C_AuctionHouse.GetNumBids=count
        SECRET=false
        resume()
        assert(bids==2)
        event(nil,"BIDS_UPDATED")
        assert(T.Ready() and T.Bids().full)
    """)
    for outcome in ("unlisted", "sold", "cancelled", "expired"):
        lua = trade_world()
        lua.globals().outcome = outcome
        lua.execute("""
            local T=WC.Trade
            local gone, failed, sales, fees = 0, 0, 0, 0
            WC.Send=function(msg, a, b, how)
                if msg=="AH_GONE" then
                    assert(a==20 and b==1 and how==outcome and T.Gone(20)==how)
                    gone=gone+1
                elseif msg=="AH_PRESS_FAILED" then
                    assert(a==42 and b==outcome)
                    failed=failed+1
                end
            end
            partial()
            event(nil,"AUCTION_HOUSE_SHOW")
            event(nil,"OWNED_AUCTIONS_UPDATED")
            event(nil,"BIDS_UPDATED")
            assert(not T.Gone(20))
            T.Cancel(20,42)
            assert(T.Cancelling().units==1)
            if outcome=="cancelled" then event(nil,"AUCTION_CANCELED",20)
            elseif outcome=="expired" then event(nil,"AUCTION_HOUSE_AUCTIONS_EXPIRED",20) end
            rows={row(2,1)}
            if outcome=="sold" then rows[2]=row(2,1) end
            event(nil,"OWNED_AUCTIONS_UPDATED")
            event(nil,"OWNED_AUCTIONS_UPDATED")
            assert(not T.Cancelling() and T.Ready() and T.Gone(20)==outcome)
            for _,r in ipairs(T.Record()) do
                if r.ev=="sold" then sales=sales+r.units end
                if r.cost then fees=fees+r.cost end
            end
            assert(gone==1 and failed==((outcome=="sold" or outcome=="expired") and 1 or 0))
            assert(sales==(outcome=="sold" and 2 or 1) and fees==(outcome=="cancelled" and 5 or 0))
        """)
    trade_world().execute("""
        local T=WC.Trade
        SECRET=true
        event(nil,"AUCTION_HOUSE_SHOW")
        assert(queries==0 and bids==0 and not select(2,T.Listings()).complete)
        for _,fn in ipairs(timers) do fn() end
        SECRET=false
        resume()
        assert(queries==1 and bids==0)
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(bids==1)
        event(nil,"BIDS_UPDATED")
        AGENT=true
        T.AskOwned()
        T.AskBids()
        AGENT=false
        resume()
        assert(queries==1 and bids==1 and T.CanCancel(20))
        T.Buy(2,2,nil,nil,true,nil,"keyboard")
        event(nil,"COMMODITY_PRICE_UPDATED",50,100)
        assert(T.Quote(2,2,"keyboard")==100)
        COMBAT, SECRET=true,true
        event(nil,"PLAYER_REGEN_DISABLED")
        COMBAT=false
        event(nil,"PLAYER_REGEN_ENABLED")
        assert(not T.Pending() and returns==0)
        SECRET=false
        resume()
        for _,fn in ipairs(timers) do fn() end
        assert(returns==1 and not confirmed and T.CanBuy(2,2))
        T.Cancel(20)
        assert(cancelled==20)
        COMBAT, SECRET=true,true
        event(nil,"PLAYER_REGEN_DISABLED")
        event(nil,"AUCTION_CANCELED",20)
        assert(T.Gone(20)=="cancelled" and not select(2,T.Listings()).complete)
        COMBAT=false
        event(nil,"PLAYER_REGEN_ENABLED")
        SECRET=false
        resume()
        assert(queries==2 and returns==1)
        rows={}
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(select(2,T.Listings()).complete and #T.Listings()==0 and T.Ready())
    """)
    trade_world().execute("""
        SECRET=true
        event(nil,"AUCTION_HOUSE_SHOW")
        event(nil,"AUCTION_HOUSE_CLOSED")
        SECRET=false
        event(nil,"AUCTION_HOUSE_SHOW")
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"BIDS_UPDATED")
        resume()
        assert(queries==1 and bids==1 and WC.Trade.Ready())
    """)
    trade_world().execute("""
        local T=WC.Trade
        event(nil,"AUCTION_HOUSE_SHOW")
        COMBAT, SECRET=true,true
        event(nil,"PLAYER_REGEN_DISABLED")
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(select(2,T.Listings()).complete and not T.CanCancel(20) and bids==0)
        COMBAT, SECRET=false,false
        event(nil,"PLAYER_REGEN_ENABLED")
        assert(queries==1 and bids==1)
        event(nil,"BIDS_UPDATED")
        for _,fn in ipairs(timers) do fn() end
        assert(T.CanCancel(20))
        T.Cancel(20)
        assert(T.Cancelling())
        COMBAT, SECRET=true,true
        event(nil,"PLAYER_REGEN_DISABLED")
        sold()
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(not T.Cancelling() and T.Gone(20)=="sold")
        COMBAT, SECRET=false,false
        event(nil,"PLAYER_REGEN_ENABLED")
        assert(T.CanBuy(2,2) and T.Ready())
    """)
    trade_world().execute("""
        local T=WC.Trade
        event(nil,"AUCTION_HOUSE_SHOW")
        COMBAT, SECRET, BLOCKED=true,true,true
        event(nil,"PLAYER_REGEN_DISABLED")
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(select(2,T.Listings()).status=="unavailable" and queries==1 and bids==0)
        COMBAT=false
        event(nil,"PLAYER_REGEN_ENABLED")
        assert(queries==1 and bids==0)
        SECRET, BLOCKED=false,false
        resume()
        assert(queries==2 and bids==0)
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"BIDS_UPDATED")
        assert(T.CanCancel(20))
        T.Cancel(20)
        T.AskBids()
        SECRET, BLOCKED=true,true
        sold()
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(T.Cancelling() and select(2,T.Listings()).status=="unavailable")
        SECRET, BLOCKED=false,false
        resume()
        assert(not T.Cancelling() and T.Gone(20)=="sold" and queries==2 and bids==2)
        event(nil,"BIDS_UPDATED")
        assert(T.Ready())
    """)
    trade_world().execute("""
        event(nil,"AUCTION_HOUSE_SHOW")
        SECRET, BLOCKED=true,true
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"AUCTION_HOUSE_CLOSED")
        SECRET, BLOCKED=false,false
        event(nil,"AUCTION_HOUSE_SHOW")
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"BIDS_UPDATED")
        resume()
        assert(queries==2 and WC.Trade.Ready() and WC.Trade.CanCancel(20))
    """)
    trade_world().execute("""
        local T=WC.Trade
        assert(T.Stale==nil, "a look dropped and asked again is Trade's own, never published")
        event(nil,"AUCTION_HOUSE_SHOW")
        PARTIAL=true
        event(nil,"OWNED_AUCTIONS_UPDATED")
        local _,read=T.Listings()
        assert(not read.complete and not T.CanCancel(20))
        PARTIAL=false
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"BIDS_UPDATED")
        assert(T.CanCancel(20))
        timers={}
        T.AskOwned()
        local armed=#timers
        PARTIAL=true
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(#timers==armed and not T.CanCancel(20))
        for i=1,armed do timers[i]() end
        PARTIAL=false
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(select(2,T.Listings()).status=="unavailable" and not T.CanCancel(20))
        T.AskOwned()
        assert(not T.CanCancel(20))
        partial()
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(not T.Gone(20) and T.CanCancel(20))
        T.Buy(2,2,nil,nil,true,100)
        T.Cancel(20)
        assert(not cancelled)
        COMBAT=true
        event(nil,"PLAYER_REGEN_DISABLED")
        event(nil,"COMMODITY_PRICE_UPDATED",50,100)
        assert(not confirmed)
        COMBAT=false
        event(nil,"PLAYER_REGEN_ENABLED")
        T.Cancel(20)
        assert(cancelled==20)
        T.Buy(2,2,nil,nil,true,100)
        event(nil,"COMMODITY_PRICE_UPDATED",50,100)
        assert(not confirmed)
        event(nil,"AUCTION_CANCELED")
        assert(T.Cancelling())
        sold()
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(not T.Cancelling() and T.Gone(20)=="sold")
        for _,r in ipairs(T.Record()) do assert(r.ev~="cancelled") end
        T.AskOwned()
        PARTIAL=true
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"AUCTION_HOUSE_CLOSED")
        PARTIAL=false
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(select(2,T.Listings()).status=="unavailable")
        event(nil,"AUCTION_HOUSE_SHOW")
        event(nil,"OWNED_AUCTIONS_UPDATED")
        assert(select(2,T.Listings()).complete)
    """)


def market_search():
    trade_world().execute("""
        local M, T = WC.Market, WC.Trade
        assert(M.SearchBridge == nil)
        -- Before AUCTION_HOUSE_SHOW (closed): refuses cleanly and calls onAnswer with reason="closed"
        local closedAns, closedWhy
        local ok, why = M.Search({ 2589, 2318 }, function(res, err) closedAns, closedWhy = res, err end)
        assert(not ok and closedWhy == why and closedAns[2589].reason == "closed" and closedAns[2318].reason == "closed")
        assert(#searchCalls == 0)

        -- Invalid arguments and empty list
        local badAns, badWhy
        ok, why = M.Search("not-a-list", function(res, err) badAns, badWhy = res, err end)
        assert(not ok and badAns == nil and badWhy == why)
        ok, why = M.Search({ 2589, -3 })
        assert(not ok)
        local emptyAns
        ok = M.Search({}, function(res) emptyAns = res end)
        assert(ok and type(emptyAns) == "table" and next(emptyAns) == nil)

        -- Open house and drain initial owned/bids queries
        event(nil, "AUCTION_HOUSE_SHOW")
        event(nil, "OWNED_AUCTIONS_UPDATED")
        event(nil, "BIDS_UPDATED")
        assert(T.Ready())

        -- Combat refusal
        COMBAT = true
        local combatAns
        ok = M.Search({ 2589 }, function(res) combatAns = res end)
        assert(not ok and not combatAns and #searchCalls == 0)
        COMBAT = false
        resume()
        assert(combatAns[2589].reason == "combat")

        -- Agent code enqueues deduplicated list: ZERO synchronous C_AuctionHouse sends!
        books[2589] = { { 120, 40 }, { 150, 20 } }
        books[2318] = { { 350, 10 } }
        local gotAns, gotErr, cbAgent
        local agentSearch = assert(loadstring([[
            local set = ...
            return WC.Market.Search({ 2589, 2318, 2589 }, function(res, err)
                set(res, err, WC.AgentCode())
                -- Direct Trade queries remain refused inside the agent callback.
                WC.Trade.AskOwned()
            end)
        ]], WC.AGENT_CHUNK .. "search"))
        ok = WC.AsAgent(agentSearch, function(res, err, inAgent)
            gotAns, gotErr, cbAgent = res, err, inAgent
        end)
        assert(ok and #searchCalls == 0, "Search must never send synchronously during agent call")
        assert(M.Searching(2589) and M.Searching(2318))
        runTimers()
        assert(#searchCalls == 1 and searchCalls[1] == 2589)

        -- A player press / owned refresh takes priority before item 2!
        local ownedBefore = queries
        T.AskOwned()
        assert(queries == ownedBefore, "owned waits behind in-flight item 1")
        event(nil, "COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
        assert(queries == ownedBefore + 1 and #searchCalls == 1, "owned runs ahead of search item 2")
        event(nil, "OWNED_AUCTIONS_UPDATED")
        runTimers()
        assert(#searchCalls == 2 and searchCalls[2] == 2318, "item 2 runs after owned settles")
        assert(gotAns == nil, "onAnswer waits until every item settles")

        event(nil, "COMMODITY_SEARCH_RESULTS_UPDATED", 2318)
        assert(gotAns == nil, "delivery happens in isolated timer turn, never inside OnEvent")
        runTimers()
        assert(gotAns and not gotErr and cbAgent == true, "onAnswer delivered in agent context")
        assert(queries == ownedBefore + 1, "T.AskOwned inside agent callback was refused")
        assert(gotAns[2589].ok and gotAns[2589].lowest == 120 and gotAns[2589].listed == 60 and gotAns[2589].full)
        assert(gotAns[2318].ok and gotAns[2318].lowest == 350 and gotAns[2318].listed == 10 and gotAns[2318].full)
        assert(not M.Searching(2589) and not M.Searching(2318) and T.Ready())

        -- Throttle drop -> reason == "dropped"; AH error -> reason == "failed"
        searchCalls = {}
        local errAns
        M.Search({ 2589, 2318 }, function(res) errAns = res end)
        runTimers()
        assert(#searchCalls == 1 and searchCalls[1] == 2589)
        event(nil, "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
        runTimers()
        assert(#searchCalls == 2 and searchCalls[2] == 2318)
        event(nil, "AUCTION_HOUSE_SHOW_ERROR", 4)
        runTimers()
        assert(errAns and errAns[2589].ok == false and errAns[2589].reason == "dropped")
        assert(errAns[2318].ok == false and errAns[2318].reason == "failed")

        -- House closes mid-search: item 1 keeps its answer, remaining items get reason="closed"
        searchCalls = {}
        local closeAns, closeErr
        M.Search({ 2589, 2318, 4306 }, function(res, err) closeAns, closeErr = res, err end)
        runTimers()
        event(nil, "COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
        runTimers()
        assert(#searchCalls == 2 and searchCalls[2] == 2318)
        HOUSE_OPEN = nil
        event(nil, "AUCTION_HOUSE_CLOSED")
        runTimers()
        assert(closeAns and closeErr and closeAns[2589].ok and closeAns[2589].lowest == 120)
        assert(closeAns[2318].ok == false and closeAns[2318].reason == "closed")
        assert(closeAns[4306].ok == false and closeAns[4306].reason == "closed")
        assert(not M.Searching())
    """)


def market_admission():
    cases = {
        "held book": """
            T.LookItem(2589, function(l) assert(l) end)
            event(nil, "COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
            assert(T.FreshItem(2589))
            local release = T.Hold()
            start()
            assert(T.FreshItem(2589) and not T.LookingItem(2589))
            release()
            assert(#searchCalls == 2)
        """,
        "player browse": """
            AH_READY=false
            C_AuctionHouse.GetItemKeyInfo=function() return {isEquipment=true} end
            local player
            C_AuctionHouse.SendBrowseQuery=function(q) player=q.searchString end
            T.Browse({words="player"}, function(why) assert(not why) end)
            start()
            AH_READY=true
            event(nil,"AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            assert(player=="player")
        """,
        "quote between presses": """
            T.Buy(2,2,nil,nil,true,nil,"keyboard")
            event(nil,"COMMODITY_PRICE_UPDATED",50,100)
            assert(T.Pending())
            start()
            assert(#searchCalls==0 and T.Pending())
        """,
        "silence": """
            start()
            assert(#searchCalls==1)
            runTimers(WC.ReadModel.ANSWER)
            runTimers()
            assert(answer[2589].reason=="unanswered" and answer[2318].reason=="unsent")
            assert(answer[4306].reason=="unsent" and not T.Ready())
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            assert(T.Ready() and #searchCalls==1)
        """,
        "no dispatch": """
            AH_READY=false
            start()
            runTimers(WC.ReadModel.WAIT)
            runTimers()
            assert(answer[2589].reason=="unsent" and #searchCalls==0)
        """,
        "item load": """
            C_Item.DoesItemExistByID=function() return true end
            Item={CreateFromItemID=function() return {ContinueOnItemLoad=function(_,fn) late=fn end} end}
            start()
            runTimers(WC.ReadModel.WAIT)
            runTimers()
            late()
            assert(answer[2589].reason=="unsent" and #searchCalls==0)
            assert(T.FailedItem(2589), "another draw would retry the stalled load")
        """,
        "prepare throws": """
            C_AuctionHouse.MakeItemKey=error
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and not M.Searching())
        """,
        "unavailable item": """
            C_Item.DoesItemExistByID=function() return false end
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and #searchCalls==0)
            assert(T.FailedItem(2589), "another draw would retry preparation")
        """,
        "failed preparation during a hold": """
            T.LookItem(2589, function(l) assert(l) end)
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            local release = T.Hold()
            C_Item.DoesItemExistByID=error
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and T.FreshItem(2589))
            release()
        """,
        "key info throws": """
            C_AuctionHouse.GetItemKeyInfo=error
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and not T.LookingItem(2589))
        """,
        "loading throws": """
            C_Item.DoesItemExistByID=error
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and not T.LookingItem(2589))
        """,
        "combat continuation": """
            start()
            COMBAT=true
            C_AuctionHouse.GetItemKeyInfo=function() prepared=true return {isCommodity=true} end
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            runTimers()
            assert(not prepared and #searchCalls==1)
            COMBAT=false
            resume()
            assert(#searchCalls==2)
        """,
        "combat delivery": """
            start({2589})
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            COMBAT=true
            runTimers()
            assert(not answer)
            COMBAT=false
            resume()
            assert(answer[2589].ok)
        """,
        "continuation turn": """
            start()
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            assert(#searchCalls==1)
            runTimers()
            assert(#searchCalls==2)
        """,
        "single flight": """
            start()
            assert(not M.Search({2589, 2318}))
            assert(not M.Search({4306}))
        """,
        "sparse input": """
            assert(not M.Search({[2]=2589}))
            assert(not M.Search({bad=1}))
        """,
    }
    failures = []
    for label, code in cases.items():
        lua = trade_world()
        try:
            lua.execute("""
                local M,T=WC.Market,WC.Trade
                event(nil,"AUCTION_HOUSE_SHOW")
                event(nil,"OWNED_AUCTIONS_UPDATED")
                event(nil,"BIDS_UPDATED")
                local answer
                local function start(ids)
                    assert(M.Search(ids or {2589,2318,4306},function(a) answer=a end))
                    runTimers()
                end
            """ + code)
        except Exception as exc:
            failures.append(f"{label} {str(exc).splitlines()[0]}")
    assert not failures, "\n".join(failures)


def main():
    market_admission()
    trade()
    market_search()
    order().execute("""
        M.Buy(2672, 2, nil, nil, true, 100, 12)
        assert(G.queue.Out("press") == M.Pending())
        seller.press(2672, 2, 50, 1)
        assert(#seller.calls == 0)
        BUSY = true
        M.Event("COMMODITY_PRICE_UPDATED", 50, 100)
        assert(#CALLS == 2 and CALLS[1].name=="Start" and CALLS[2].name=="Cancel" and not M.Pending())
        BUSY = false
        seller.set("needs", true)
        seller.press(2672, 2, 50, 1)
        assert(seller.outstanding() == "warned")
        M.Buy(2672, 2, nil, nil, true, 100)
        M.Event("COMMODITY_PRICE_UPDATED", 50, 100)
        assert(#CALLS == 2)
    """)
    for changed in ("OPEN=false", "GOLD=99", "HELD=0", "M.Pending().n=1", "M.Cancel('withdraw')", "READY=true M.Cancel('withdraw')"):
        order().execute("""
            M.Buy(2672, 2, 50, nil, true, 100)
            READY=false
            M.Event("COMMODITY_PRICE_UPDATED", 50, 100)
            %s
            READY=true
            M.Event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            M.Tick()
            for _,c in ipairs(CALLS) do assert(c.name ~= "Confirm") end
        """ % changed)
    # A purchase sent as the house closes is answered until it opens again: the answer heard while it is
    # shut is the purchase's; still unanswered at the next opening it ends unknown, frees the house, and
    # an answer heard after (Blizzard's own window draws the same, with no ID) is never credited.
    order().execute("""
        M.Buy(2672, 2, nil, nil, true, 100)
        M.Event("COMMODITY_PRICE_UPDATED", 50, 100)
        assert(M.Pending().state == "sent")
        OPEN = false
        M.Event("AUCTION_HOUSE_CLOSED")
        M.Event("COMMODITY_PURCHASE_SUCCEEDED")
        local bought = 0
        for _, t in ipairs(RECORD) do if t.ev == "bought" then bought = bought + 1 end end
        assert(not M.Pending() and not G.queue.Busy() and bought == 1)
    """)
    order().execute("""
        M.Buy(2672, 2, nil, nil, true, 100)
        CLOCK=6 M.Tick()
        assert(M.Pending() and G.queue.Busy())
        M.Event("AUCTION_HOUSE_SHOW_ERROR", 3)
        assert(not M.Pending())
        M.Buy(2672, 2, nil, nil, true, 100)
        M.Event("COMMODITY_PRICE_UPDATED", 50, 100)
        OPEN = false
        M.Event("AUCTION_HOUSE_CLOSED")
        assert(M.Pending().state == "sent" and select(2, M.Can(2672, 2)) == "Not here")
        OPEN = true
        assert(select(2, M.Can(2672, 2)) == "Busy")
        M.Event("AUCTION_HOUSE_SHOW")
        assert(not M.Pending() and not G.queue.Busy() and M.Can(2672, 2))
        M.Event("COMMODITY_PURCHASE_SUCCEEDED")
        local bought, unknown, n = 0, 0, 0
        for _, t in ipairs(RECORD) do
            if t.ev == "bought" then bought = bought + 1 end
            if t.ev == "buy" and t.step == "unknown" then unknown = unknown + 1 end
        end
        for _,c in ipairs(CALLS) do if c.name=="Confirm" then n=n+1 end end
        assert(bought == 0 and unknown == 1 and n == 1)
    """)
    # A post the same: unanswered as the house opens again it ends unknown, and the auction created
    # after (it names no post) is never recorded as it.
    order().execute("""
        seller.press(2672, 2, 50, 1)
        assert(seller.outstanding() == "sent" and G.queue.Busy())
        seller.event("AUCTION_HOUSE_CLOSED")
        assert(seller.outstanding() == "sent")
        seller.event("AUCTION_HOUSE_SHOW")
        assert(not seller.outstanding() and not G.queue.Busy() and seller.can(2672, 2, 50, 1))
        seller.event("AUCTION_HOUSE_AUCTION_CREATED", 77)
        for _, t in ipairs(seller.record) do assert(t.ev ~= "posted") end
        assert(seller.record[#seller.record].step == "unknown")
    """)
    order().execute("""
        BID_SUMS={}
        M.Bid(222, 45, 10)
        M.Event("BID_ADDED")
        M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 333)
        assert(M.Pending().auctionID==222)
        M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 222)
        assert(not M.Pending())
    """)
    lua, h = sim_market.fresh_world()
    first = h.look(20)
    h.m.Stale(20)
    second = h.look(20)
    h.tick(6)
    h.commodity(20, lua.table(lua.table(450, 1)), True)
    h.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 20)
    assert h.m.FreshItem(20) is None and h.ended[first].times == h.ended[second].times == 1
    h.look(20)
    h.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 20)
    assert h.m.FreshItem(20).rows[1].each == 450
    h.commodity(25, lua.table(lua.table(500, 1)), True)
    h.look(25)
    h.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 25)
    answers = []
    h.read(lua.table(25), answers.append)
    h.tick(6)
    assert len(answers) == 1 and "did not answer" in answers[0] and "500" not in answers[0]
    assert "500" in h.m.LiveText(25)
    h.set("ready", True)
    h.owned()
    assert h.lastQuery()[0] != "QueryOwnedAuctions"
    h.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 25)
    assert h.lastQuery()[0] == "QueryOwnedAuctions" and len(answers) == 1
    h.tick(6)
    h.set("ready", True)
    h.owned()
    h.answer("OWNED_AUCTIONS_UPDATED")
    assert h.out() is not None
    h.answer("OWNED_AUCTIONS_UPDATED")
    assert h.out() is None
    h.set("ready", False)
    h.bids(lua.table())
    h.tick(lua.globals().WC.ReadModel.WAIT + 1)
    assert h.bidsEnded[1] == "Bids query not sent"
    # A subscriber deadline leaves the last observation intact. The unanswered
    # send still owns the next reply until close.
    h.bidList(lua.table(lua.table(5, 20, 100, "Player-1")))
    h.answer("BIDS_UPDATED")
    assert h.bidsRead().full is True and h.bidsRead().rows[1].auctionID == 5
    h.bids(lua.table())
    assert h.lastQuery()[0] == "QueryBids" and h.bidsRead().full is False
    h.tick(lua.globals().WC.ReadModel.ANSWER + 1)
    assert h.bidsEnded[2] != "in" and h.bidsRead().full is True
    h.set("ready", True)
    h.bids(lua.table())
    h.event("AUCTION_HOUSE_CLOSED")
    assert h.bidsEnded[3] == "the auction house closed first" and h.bidsRead().full is True

    # Agent code asks the house nothing, whatever it called: m.Look is the one way an asker reaches a
    # look, and refuses it alike whether a look of ours is out (it joins none) or not.
    lua, h = sim_market.fresh_world()
    g = lua.globals()
    h.commodity(20, lua.table(lua.table(450, 1)), True)
    ours = h.look(20)
    sent = len(h.calls)
    g.AGENT = True
    joined, alone = h.look(20), h.look(21)
    g.AGENT = False
    for n in (joined, alone):
        assert h.ended[n].times == 1 and "refused" in h.ended[n].text, (h.ended[n].times, h.ended[n].text)
    assert len(h.calls) == sent
    # Stale is Trade's own, at an answer of the house's, and in a fight the stack reads as agent code:
    # our look out is asked again for its askers, its old answer drained, each told once, with the
    # book after the change (a refusal there told them twice, the second time with the old book)
    g.AGENT = True
    h.m.Stale(20)
    assert len(h.calls) == sent
    g.AGENT = False
    h.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 20)
    assert h.ended[ours].times == 0 and len(h.calls) == sent + 1, (h.ended[ours].times, len(h.calls))
    h.commodity(20, lua.table(lua.table(500, 1)), True)
    h.answer("COMMODITY_SEARCH_RESULTS_UPDATED", 20)
    e = h.ended[ours]
    assert e.times == 1 and e.look.rows[1].each == 500, (e.times, e.text)
    assert h.ended[joined].times == 1 and len(h.calls) == sent + 1
    print("auction safety: ownership, deferred confirmation, close and read deadlines passed")


if __name__ == "__main__":
    main()
