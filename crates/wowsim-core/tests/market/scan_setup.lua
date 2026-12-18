local market = Market
        market.queue.Connect(market.Wrap(C_AuctionHouse), WC.Market.Open)
        local fire = FIRE
        function FIRE(e, ...) fire(e, ...) market.queue.Event(e, ...) end
