OPEN, MAILOPEN = "Horde", true
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "9", id = 9, name = "Old Boots", q = 1, p = 50, post = false, why = "keep: worn" },
}
LOOK = { id = 4234, commodity = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 } } }
LISTINGS = { { auction = 1, id = 4234, units = 10, each = 180, total = 1800, status = "active", left = 7000 } }
BIDS_READ = { at = NOW - 120, rows = { { auctionID = 503, id = 2318, bid = 90, minBid = 95, mine = false } } }
OPEN_BIDS = { { auction = 503, id = 2318, total = 90, at = NOW - 300, house = "Horde" } }
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
local n = MOUSE_WALK(WC.AuctionBuying.Tool(), "Counter", MISSES, function() if LOOK_ANSWER then LOOK_ANSWER() end end)
return table.concat(MISSES, "\n"), n
