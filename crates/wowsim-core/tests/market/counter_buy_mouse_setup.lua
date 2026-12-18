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
