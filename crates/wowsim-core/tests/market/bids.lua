local P = WC.PurchaseModel
local out = {}
local function said(rows, total)
	local t = {}
	for _, r in ipairs(rows) do t[#t + 1] = ("%d:%d@%s"):format(r.auction, r.total, tostring(r.house)) end
	return table.concat(t, " ") .. " =" .. total
end
local function ends(list)
	local t = {}
	for _, e in ipairs(list) do t[#t + 1] = ("%d %s %d"):format(e.auction, e.how, e.total) end
	return table.concat(t, ", ")
end
-- the record: a bid raised on its own auction, a bid at another house, one outbid, one won, one bought out
local rec = {
	{ ev = "bid", auction = 1, id = 10, total = 100, at = 1, house = "Horde" },
	{ ev = "bid", auction = 2, id = 20, total = 300, at = 2, house = "Horde" },
	{ ev = "bid", auction = 1, id = 10, total = 150, at = 3, house = "Horde" },
	{ ev = "bid", auction = 3, id = 30, total = 50, at = 4, house = "Neutral" },
	{ ev = "bid", auction = 4, id = 40, total = 70, at = 5, house = "Horde" },
	{ ev = "bidEnd", auction = 4, id = 40, total = 70, how = "outbid", at = 6 },
	{ ev = "bid", auction = 5, id = 50, total = 90, at = 7, house = "Horde" },
	{ ev = "bought", auction = 5, id = 50, units = 1, total = 90, won = true, at = 8 },
	{ ev = "bid", auction = 6, id = 60, total = 40, at = 9, house = "Horde" },
	{ ev = "bought", auction = 6, id = 60, units = 1, total = 400, at = 10 },
	{ ev = "bought", id = 10, units = 5, total = 55, commodity = true, at = 11 },
}
out.open = said(P.OpenBids(rec))
-- a bid on again after it ended stands by its newest bid (the newest are the ones the house is asked of)
do
	local again = { { ev = "bid", auction = 1, id = 10, total = 100, at = 1, house = "Horde" },
		{ ev = "bid", auction = 2, id = 20, total = 300, at = 2, house = "Horde" },
		{ ev = "bidEnd", auction = 1, id = 10, total = 100, how = "outbid", at = 3 },
		{ ev = "bid", auction = 1, id = 10, total = 400, at = 4, house = "Horde" } }
	out.again = said(P.OpenBids(again))
end
-- a list at Horde naming auction 1 with another's bid over ours: outbid. Auction 2, which it does not
-- name, is ended by nothing (a list answers whoever asked: absence names no auction); the Neutral
-- bid is not this house's
local read = { at = 20, rows = { { auctionID = 1, mine = false, bid = 160 }, { auctionID = 3, mine = false, bid = 999 } } }
out.ends = ends(P.BidEnds(rec, read, "Horde"))
-- a list from before our bid (it names another's bid no higher than ours, which a bid must better): ends nothing
out.stale = ends(P.BidEnds(rec, { at = 2, rows = { { auctionID = 1, mine = false, bid = 150 }, { auctionID = 2, mine = false, bid = 250 } } }, "Horde"))
-- named the player's: stays open
out.stays = ends(P.BidEnds(rec, { at = 20, rows = { { auctionID = 1, mine = true, bid = 150 } } }, "Horde"))
-- an empty list, and none: nothing ends
out.empty = ends(P.BidEnds(rec, { at = 20, rows = {} }, "Horde"))
out.unread = ends(P.BidEnds(rec, nil, "Horde"))
-- each open bid as the last list and the clock leave it: leading when the list, read since the bid,
-- names it the player's; over once no auction of its time can still run (its gold then not counted),
-- a bid nothing names again never ended by guess
do
	-- each bid line carries the longest its auction could still run when it was taken; one line has none
	for _, t in ipairs(rec) do if t.ev == "bid" and t.auction ~= 3 then t.longest = 100 end end
	local function states(now, lists)
		local rows, total = P.OpenBids(rec, now, function(house) return lists[house] end)
		local t = {}
		for _, r in ipairs(rows) do t[#t + 1] = ("%d%s%s"):format(r.auction, r.leading and " leading" or "", r.over and " over" or "") end
		return table.concat(t, ", ") .. " =" .. total
	end
	-- no list: a bid is over its longest after it was taken, its gold then not counted; the line with
	-- no longest (the game named none) is never over, its gold counted
	out.states = states(103, {})
	out.forever = states(1000000, {})
	-- a list read long after the bids names auction 1 the player's: the auction ran then, so it is not
	-- over until its longest after that list, however old the bid (a bid a fresh list names is never over)
	local lists = { Horde = { at = 500, rows = { { auctionID = 1, mine = true, bid = 150 } } } }
	out.fresh = states(550, lists)
	out.oldList = states(601, lists)
	-- a list read before the bid names nothing of it; another house's list names nothing of this one's
	out.before = states(50, { Horde = { at = 2, rows = { { auctionID = 1, mine = true, bid = 150 } } } })
	out.other = states(50, { Neutral = { at = 20, rows = { { auctionID = 1, mine = true, bid = 150 } } } })
	-- the house's word naming a bid that is over still ends it properly
	out.late = tostring((P.BidNoticed(rec, "won", 2)))
end
-- the house's word with the auction's ID
local ev, t, house = P.BidNoticed(rec, "won", 2)
out.won = ("%s %s x%s %s auction %s won %s at %s"):format(tostring(ev), tostring(t and t.id), tostring(t and t.units), tostring(t and t.total),
	tostring(t and t.auction), tostring(t and t.won), tostring(house))
ev, t = P.BidNoticed(rec, "outbid", 1)
out.outbid = ("%s %s %s"):format(tostring(ev), tostring(t and t.how), tostring(t and t.total))
out.noID = tostring((P.BidNoticed(rec, "won", nil)))
out.notOurs = tostring((P.BidNoticed(rec, "won", 77)))
out.over = tostring((P.BidNoticed(rec, "won", 4)))
-- noted, each is over: a win is a purchase naming its auction
rec[#rec + 1] = { ev = "bought", auction = 2, id = 20, units = 1, total = 300, won = true }
rec[#rec + 1] = { ev = "bidEnd", auction = 1, id = 10, total = 150, how = "outbid" }
out.after = said(P.OpenBids(rec))
want("open",out.open,"2:300@Horde 1:150@Horde 3:50@Neutral =500")
want("again",out.again,"2:300@Horde 1:400@Horde =700")
want("ends",out.ends,"1 outbid 150")
want("stale",out.stale,"")
want("stays",out.stays,"")
want("empty",out.empty,"")
want("unread",out.unread,"")
want("states",out.states,"2 over, 1 over, 3 =50")
want("forever",out.forever,"2 over, 1 over, 3 =50")
want("fresh",out.fresh,"2 over, 1 leading, 3 =200")
want("oldList",out.oldList,"2 over, 1 leading over, 3 =50")
want("before",out.before,"2, 1, 3 =500")
want("other",out.other,"2, 1, 3 =500")
want("late",out.late,"bought")
want("won",out.won,"bought 20 x1 300 auction 2 won true at Horde")
want("outbid",out.outbid,"bidEnd outbid 150")
want("noID",out.noID,"nil")
want("notOurs",out.notOurs,"nil")
want("over",out.over,"nil")
want("after",out.after,"3:50@Neutral =50")
