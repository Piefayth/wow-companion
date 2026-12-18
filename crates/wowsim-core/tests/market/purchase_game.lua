BUSY,UNKNOWN,SEARCHED,AFTER=nil,nil,nil,nil
CALLS, RECORD, SAID, FAILED = {}, {}, {}, {}
function ANSWER(rows)
	local done = SEARCHED
	SEARCHED = nil
	if done then done(rows or { { auctionID = 77, each = 900, units = 1, mine = false } }) end
end
GOLD, CLOCK, HELD, COMMODITY, OPEN, BY = 100000, 0, 10, true, true, nil
local function log(name, a, total)
	local b = M and M.Pending()
	CALLS[#CALLS + 1] = {
		name = name,
		a = a,
		total = total ~= nil and total or (b and b.total),
		gold = GOLD,
		ready = READY,
		open = OPEN,
	}
end
local ah = {}
function ah.MakeItemKey(id) return { itemID = id } end
function ah.GetItemKeyInfo(key) if not UNKNOWN then return { isCommodity = COMMODITY } end end
function ah.StartCommoditiesPurchase(id, n) log("Start", id) end
function ah.ConfirmCommoditiesPurchase(id, n) log("Confirm", id) end
function ah.CancelCommoditiesPurchase() log("Cancel") end
function ah.PlaceBid(auction, total) log("Bid", auction, total) BID_SUMS[#BID_SUMS + 1] = total end
BID_SUMS, READY = {}, true
function ah.IsThrottledMessageSystemReady() return READY end
function ah.GetQuoteDurationRemaining() return HELD end
G = {
	stale = function(id) end,
	ah = ah, clock = function() return CLOCK end, gold = function() return GOLD end, open = function() return OPEN end,
	by = function() local b = BY BY = nil return b end,
	busy = function() return BUSY end,
	name = function(id) return "item" .. id end, coins = function(c) return tostring(math.floor(c)) .. "c" end,
	note = function(ev, t) t.ev = ev RECORD[#RECORD + 1] = t return t end,
	say = function(text) SAID[#SAID + 1] = text end,
	send = function(msg, by, why) if msg == "AH_PRESS_FAILED" then FAILED[#FAILED + 1] = { by = by, why = why } end end,
	search = function(id, done) log("Search", id) SEARCHED = done end,
	after = function(s, fn) AFTER = fn end,
}
