local T = WC.Trade
        local loc = ItemLocation:CreateFromBagAndSlot(0,1)
        local ah = {IsSellItemValid=function() return true end, GetItemCommodityStatus=function() return KIND[2318] == false and 1 or 2 end,
                GetAvailablePostCount=function() return 100 end, SupportsCopperValues=function() return true end,
                CalculateItemDeposit=function() return POST_FEE or 23 end, CalculateCommodityDeposit=function() return POST_FEE or 23 end, IsThrottledMessageSystemReady=T.Ready,
                PostItem=function() return true end,
                ConfirmPostItem=function(where,len,n,bid,each) CONFIRMED={where,len,n,bid,each} end,
                PostCommodity=function(where,len,n,each)
                    assert(where==loc); PRESSED[#PRESSED+1]="L2318:"..n..":"..each..":"..len
                end}
        local queue = Market.queue
        queue.Connect(ah, function() return OPEN end)
        T.Hold = queue.Hold
        local posting = WC.PostModel.New({
            queue = queue, ah = ah,
            status={Commodity=2,Item=1}, find=function(item)
                if item==2318 or item=="L2318" then return loc,{itemID=2318,hyperlink="L2318"} end end,
            open=function() return OPEN end, gold=GetMoney, coins=tostring, lengths=T.Lengths, warning=function() return 'Confirm post' end,
            fresh=function(id) return T.Fresh(id) end, now=GetTime, serial=function() return 1 end,
            say=function() end, send=function() end, note=function() end, by=function() return PRESSING end, owned=function() end,
            look=function() error("the commit gesture tried to read") end
        })
        T.Post=posting.Press
        POSTS=posting
