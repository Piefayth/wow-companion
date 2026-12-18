HOUSE(true)
        PRICE.Leather, VENDOR[1] = 200, 90
        for i=1,2 do
            BAG={{id=1,link="Leather",n=i},{id=1,link="Leather",n=3-i}}
            assert(WC.BagsEval.Verdict(0,i) == "mats")
            local e=WC.AuctionPlan()[1]
            assert(e.post and e.q==3 and e.verdict=="auction")
        end
