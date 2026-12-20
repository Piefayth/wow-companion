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
        local delays, stopped = {}, {}
        local function addTimer(s, fn)
            delays[fn] = s
            timers[#timers + 1] = fn
            return { Cancel = function() stopped[fn] = true end }
        end
        C_Timer = { After = addTimer, NewTimer = addTimer }
        function CreateFrame()
            return {RegisterEvent=noop,SetScript=function(_,k,fn) if k=="OnEvent" then event=fn end end}
        end
        function runTimers(delay)
            local list = timers
            timers = {}
            for _, fn in ipairs(list) do
                if stopped[fn] then
                elseif delays[fn] == (delay or 0) then fn()
                else timers[#timers + 1] = fn end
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
