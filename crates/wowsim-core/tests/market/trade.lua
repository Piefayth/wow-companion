local checks={
function()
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
end,
function()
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
end,
function()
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
end,
function()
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
end,
function()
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
end,
function()
SECRET=true
        event(nil,"AUCTION_HOUSE_SHOW")
        event(nil,"AUCTION_HOUSE_CLOSED")
        SECRET=false
        event(nil,"AUCTION_HOUSE_SHOW")
        event(nil,"OWNED_AUCTIONS_UPDATED")
        event(nil,"BIDS_UPDATED")
        resume()
        assert(queries==1 and bids==1 and WC.Trade.Ready())
end,
function()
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
end,
function()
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
end,
function()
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
end,
function()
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
end,
function()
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
end,
}
checks[scenario]()
