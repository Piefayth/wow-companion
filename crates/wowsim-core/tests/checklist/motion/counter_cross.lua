OPEN, MAILOPEN = "Horde", true
local holds, released = 0, 0
WC.Trade.Hold = function()
	assert(holds == released)
	holds = holds + 1
	return function() released = released + 1 end
end
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "9", id = 9, name = "Old Boots", q = 1, p = 50, post = false, why = "keep: worn" },
}
LOOK = { id = 4234, commodity = true, full = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 } } }
LISTINGS = { { auction = 1, id = 4234, units = 10, each = 180, total = 1800, status = "active", left = 7000 },
	{ auction = 4, id = 4234, units = 2, each = 500, total = 1000, status = "sold", left = 1500 } }
BIDS_READ = { at = NOW - 120, rows = {
	{ auctionID = 503, id = 2318, bid = 90, minBid = 95, mine = false },
	{ auctionID = 501, id = 9999, link = "item:9999:cinch-owl", bid = 120, minBid = 125, buyout = 900, left = 2, mine = true } } }
OPEN_BIDS = { { auction = 501, id = 9999, total = 120, at = NOW - 300, house = "Horde" } }
WC.Companion.window = function() return WINDOW end
WINDOW:SetAttribute('tab', 2) WINDOW.pages = { [2] = PAGE }
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
CROSS_WALK(WC.AuctionBuying.Tool(), PAGE, "Counter", MISSES, function() if LOOK_ANSWER then LOOK_ANSWER() end end)
-- an item's Buy page (its buy a held command), as the Compendium's link opens it
WC.AuctionBuying.Tool():Push(WC.AuctionBuying.BuyPlace(4234))
ANSWER_ITEM(4234) -- the held Buy action is enabled only after the item read settles
CROSS_WALK(WC.AuctionBuying.Tool(), PAGE, "Counter", MISSES, function() if LOOK_ANSWER then LOOK_ANSWER() end end)
assert(holds > 0 and holds == released, "a protected click left a house hold behind")
WC.AuctionBuying.Tool():Home()
do
	local back = 0
	local from = { tab = "Chat", back = function() back = back + 1 end }
	OPENS.counter({kind="front"}, from)
	assert(WC.AuctionBuying.Tool().nav:Depth() == 1, "linked root must be drawable")
	assert(PAGE.pad.circle, "linked root has no Circle action")
	PAGE.pad.circle()
	assert(back == 1, "Back from the linked root lost its caller")
end
return table.concat(MISSES, "\n")
