local checks={
function()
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
end,
function()
M.Buy(2672, 2, 50, nil, true, 100)
            READY=false
            M.Event("COMMODITY_PRICE_UPDATED", 50, 100)
            change()
            READY=true
            M.Event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            M.Tick()
            for _,c in ipairs(CALLS) do assert(c.name ~= "Confirm") end
end,
function()
M.Buy(2672, 2, nil, nil, true, 100)
        M.Event("COMMODITY_PRICE_UPDATED", 50, 100)
        assert(M.Pending().state == "sent")
        OPEN = false
        M.Event("AUCTION_HOUSE_CLOSED")
        M.Event("COMMODITY_PURCHASE_SUCCEEDED")
        local bought = 0
        for _, t in ipairs(RECORD) do if t.ev == "bought" then bought = bought + 1 end end
        assert(not M.Pending() and not G.queue.Busy() and bought == 1)
end,
function()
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
end,
function()
seller.press(2672, 2, 50, 1)
        assert(seller.outstanding() == "sent" and G.queue.Busy())
        seller.event("AUCTION_HOUSE_CLOSED")
        assert(seller.outstanding() == "sent")
        seller.event("AUCTION_HOUSE_SHOW")
        assert(not seller.outstanding() and not G.queue.Busy() and seller.can(2672, 2, 50, 1))
        seller.event("AUCTION_HOUSE_AUCTION_CREATED", 77)
        for _, t in ipairs(seller.record) do assert(t.ev ~= "posted") end
        assert(seller.record[#seller.record].step == "unknown")
end,
function()
BID_SUMS={}
        M.Bid(222, 45, 10)
        M.Event("BID_ADDED")
        M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 333)
        assert(M.Pending().auctionID==222)
        M.Event("AUCTION_HOUSE_PURCHASE_COMPLETED", 222)
        assert(not M.Pending())
end,
}
checks[scenario]()
