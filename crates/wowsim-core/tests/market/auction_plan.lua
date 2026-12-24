local plan=PLAN
BAG = {
        { id = 1, link = "Leather", name = "Leather", n = 20 },
        { id = 1, link = "Leather", name = "Leather", n = 5 },
        { id = 2, link = "Ring", name = "Ring", n = 1, item = true },
        { id = 2, link = "Ring", name = "Ring", n = 1, item = true },
        { id = 3, link = "Oddity", name = "Oddity", n = 1, item = true },
        { id = 4, link = "Heirloom", name = "Heirloom", n = 1, item = true, verdict = "keep" },
        { id = 5, link = "Bound", name = "Bound", n = 1, bound = true },
    }
    PRICE = { Leather = 100, Ring = 5000, Heirloom = 900 }
    VENDOR = { [1] = 10, [2] = 100, [3] = 1, [4] = 50 }
    HOUSE(true)
want("each kind stands at its first bag slot, even when the second is worth more", plan(), "Leather q25 max25 post len2 | Ring q1 max1 post len2 | Oddity q1 max1 no price len1")
LOOK = { id=1, full=true, rows={{each=73}} }
assert(WC.AuctionPlan()[1].p == 73)
LOOK.rows={} WCAuctionPost("Leather")
assert(#POSTS==0 and contains(plan(),"Leather q25 max25 no price"))
LOOK=nil FAIL=1 WCAuctionPost("Leather")
assert(#POSTS==0 and contains(plan(),"Leather q25 max25 no answer"))
FAIL=nil UNCHECKED={[1]=true} POSTS={}
assert(starts(plan(),"Leather q25 max25 not checked"))
local p=WC.AuctionPlan(); for _,e in ipairs(p) do if e.key=="Leather" then assert(e.unchecked and not e.checking and not e.unpriced and not e.failed and not e.blocked) end end
WCAuctionPost("Leather")
assert(#POSTS==0)
WC.AuctionMark("Leather","hold")
local e=WC.AuctionPlan()[1]
assert(e.held and not e.unchecked and not e.post)
WC.AuctionMark("Leather")
assert(WC.AuctionPlan()[1].unchecked)
UNCHECKED=nil LOOK={id=1, full=false, rows={{each=73}}}
assert(contains(plan(),"Leather q25 max25 no answer"))
local p=WC.AuctionPlan(); for _,e in ipairs(p) do if e.key=="Leather" then assert(e.failed and not e.unpriced and not e.checking) end end
LOOK=nil PENDING=999
local p=WC.AuctionPlan(); for _,e in ipairs(p) do if e.key=="Ring" then assert(e.checking and e.why=="reading listings" and not e.blocked) end end
PENDING=nil
assert(WC.AuctionPlan()[1].post and WC.AuctionPlan()[1].p == 100)
-- a typed price is kept and posted at only once the row has its live one, in each state without it
UNCHECKED={[1]=true} WC.AuctionAsking("Leather",250) WC.AuctionMark("Leather","post")
for state, plant in pairs({unchecked=function() end, checking=function() PENDING=1 end, failed=function() PENDING=nil FAIL=1 end}) do
	PENDING=nil FAIL=nil plant()
	e=WC.AuctionPlan()[1]
	assert(e[state] and not e.post and not e.p and WC.AuctionAsking("Leather")==250, state)
	assert(not WC.AuctionCanPost(e), state)
	WCAuctionPost("Leather") WCAuctionPost("Leather")
	assert(#POSTS==0, state)
end
PENDING=nil FAIL=nil UNCHECKED=nil
WCAuctionPost("Leather")
want("the live price in: the post, at the typed price", POSTS, {"Leather x25 at 250 for 2 quiet"})
HOUSE(true) POSTS={} SAID={}
WC.AuctionUnits("Leather", 8) WC.AuctionUnits("Ring", 9) WC.AuctionLasts("Leather", 3) WC.AuctionAsking("Oddity", 250)
want("the player's units (never past the house's count), length and price", plan(), "Leather q8 max25 post len3 | Ring q1 max1 post len2 | Oddity q1 max1 post len2")
WCAuctionPost("Leather") WCAuctionPost("Oddity")
want("the press: quiet, the units, price and length shown", POSTS, {"Leather x8 at 100 for 3 quiet", "Oddity x1 at 250 for 2 quiet"})
POSTS = {} LISTINGS = { { status = "active", link = "Ring", id = 2 } }
assert(contains(plan(),"one up already"))
WCAuctionPost("Ring"); LISTINGS={}; PENDING=2; WCAuctionPost("Ring"); PENDING=nil
WC.AuctionAsking("Heirloom", 9000); WC.AuctionMark("Heirloom","post"); WCAuctionPost("Heirloom")
WC.AuctionAsking("Leather", 1); WCAuctionPost("Leather")
assert(contains(plan(),"vendor pays more") and #POSTS==0)
BAG[2].verdict="keep"; WC.AuctionAsking("Leather", 100)
assert(contains(plan(),"Leather q8 max20"))
BAG[2].verdict=nil
POSTS = {} WC.AuctionBid("Ring", 1200) WCAuctionPost("Ring") WC.AuctionBid("Ring", false) WCAuctionPost("Ring")
want("the kind's starting bid is the post's", POSTS, {"Ring x1 at 5000 for 2 quiet bid 1200", "Ring x1 at 5000 for 2 quiet"})
want("a bid of nothing is none", WC.AuctionBid("Ring", 0), nil)
POSTS = {} HOUSE(true) WCAuctionPost("Heirloom") WCAuctionPost("Oddity")
want("a kept kind and an unpriced kind: no post", POSTS, {})
want("a new visit: the plan's own units and lengths", plan():match("^(.-) | "), "Leather q25 max25 post len2")
BUS.AUCTION_POST_ENDED({ how = "failed", link = "Leather", units = 3, each = 777 })
want("non-Sell failed post: records exact units/each without blocking Sell", WC.AuctionVisit()[1].q .. ":" .. WC.AuctionVisit()[1].each .. ":" .. (WC.AuctionPlan()[1].blocked or "ok"), "3:777:ok")
WCAuctionPost("Leather") BUS.AUCTION_POST_ENDED({ link = "Leather", units = 25, each = 100, quiet = true, how = "failed" })
want("Sell failed post: blocks item for this visit and records exact units/each", (function() local b for _, e in ipairs(WC.AuctionPlan()) do if e.key == "Leather" then b = e.blocked end end return WC.AuctionVisit()[2].q .. ":" .. WC.AuctionVisit()[2].each .. ":" .. (b or "ok") end)(), "25:100:refused this visit")
