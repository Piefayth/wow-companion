local M,T=WC.Market,WC.Trade
                event(nil,"AUCTION_HOUSE_SHOW")
                event(nil,"OWNED_AUCTIONS_UPDATED")
                event(nil,"BIDS_UPDATED")
                local answer
                local function start(ids)
                    assert(M.Search(ids or {2589,2318,4306},function(a) answer=a end))
                    runTimers()
                end
local cases={
 ["held book"]=function()
T.LookItem(2589, function(l) assert(l) end)
            event(nil, "COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
            assert(T.FreshItem(2589))
            local release = T.Hold()
            start()
            assert(T.FreshItem(2589) and not T.LookingItem(2589))
            release()
            assert(#searchCalls == 2)
 end,
 ["player browse"]=function()
AH_READY=false
            C_AuctionHouse.GetItemKeyInfo=function() return {isEquipment=true} end
            local player
            C_AuctionHouse.SendBrowseQuery=function(q) player=q.searchString end
            T.Browse({words="player"}, function(why) assert(not why) end)
            start()
            AH_READY=true
            event(nil,"AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            assert(player=="player")
 end,
 ["quote between presses"]=function()
T.Buy(2,2,nil,nil,true,nil,"keyboard")
            event(nil,"COMMODITY_PRICE_UPDATED",50,100)
            assert(T.Pending())
            start()
            assert(#searchCalls==0 and T.Pending())
 end,
 ["silence"]=function()
start()
            assert(#searchCalls==1)
            runTimers(WC.ReadModel.ANSWER)
            runTimers()
            assert(answer[2589].reason=="unanswered" and answer[2318].reason=="unsent")
            assert(answer[4306].reason=="unsent" and not T.Ready())
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            assert(T.Ready() and #searchCalls==1)
 end,
 ["no dispatch"]=function()
AH_READY=false
            start()
            runTimers(WC.ReadModel.WAIT)
            runTimers()
            assert(answer[2589].reason=="unsent" and #searchCalls==0)
 end,
 ["item load"]=function()
C_Item.DoesItemExistByID=function() return true end
            Item={CreateFromItemID=function() return {ContinueOnItemLoad=function(_,fn) late=fn end} end}
            start()
            runTimers(WC.ReadModel.WAIT)
            runTimers()
            late()
            assert(answer[2589].reason=="unsent" and #searchCalls==0)
            assert(T.FailedItem(2589), "another draw would retry the stalled load")
 end,
 ["prepare throws"]=function()
C_AuctionHouse.MakeItemKey=error
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and not M.Searching())
 end,
 ["unavailable item"]=function()
C_Item.DoesItemExistByID=function() return false end
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and #searchCalls==0)
            assert(T.FailedItem(2589), "another draw would retry preparation")
 end,
 ["failed preparation during a hold"]=function()
T.LookItem(2589, function(l) assert(l) end)
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            local release = T.Hold()
            C_Item.DoesItemExistByID=error
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and T.FreshItem(2589))
            release()
 end,
 ["key info throws"]=function()
C_AuctionHouse.GetItemKeyInfo=error
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and not T.LookingItem(2589))
 end,
 ["loading throws"]=function()
C_Item.DoesItemExistByID=error
            start({2589})
            runTimers()
            assert(answer[2589].reason=="failed" and not T.LookingItem(2589))
 end,
 ["combat continuation"]=function()
start()
            COMBAT=true
            C_AuctionHouse.GetItemKeyInfo=function() prepared=true return {isCommodity=true} end
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            runTimers()
            assert(not prepared and #searchCalls==1)
            COMBAT=false
            resume()
            assert(#searchCalls==2)
 end,
 ["combat delivery"]=function()
start({2589})
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            COMBAT=true
            runTimers()
            assert(not answer)
            COMBAT=false
            resume()
            assert(answer[2589].ok)
 end,
 ["continuation turn"]=function()
start()
            event(nil,"COMMODITY_SEARCH_RESULTS_UPDATED",2589)
            assert(#searchCalls==1)
            runTimers()
            assert(#searchCalls==2)
 end,
 ["single flight"]=function()
start()
            assert(not M.Search({2589, 2318}))
            assert(not M.Search({4306}))
 end,
 ["sparse input"]=function()
assert(not M.Search({[2]=2589}))
            assert(not M.Search({bad=1}))
 end,
}
assert(cases[scenario],scenario)()
