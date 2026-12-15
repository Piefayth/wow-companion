-- One press posts one auction. A warning requires a second press on the
-- same offer, including the original instance, terms, source and visit. A post sent is answered
-- until the house opens again; still out then, it ends unknown, and no answer heard after is
-- credited to it (an auction created names no post: one from Blizzard's window draws the same).
local P = {}
WC.PostModel = P

local BUSY = "Busy"

-- the price against the cheapest listing of anyone else, from a look
local function fact(g, each, l)
	local c
	for _, r in ipairs(l.rows) do
		if not r.mine then c = r break end
	end
	if not c then return ("%s each; no one else lists it"):format(g.coins(each)), nil end
	local where = each > c.each and "above" or each < c.each and "under" or "level with"
	return ("%s each, %s the cheapest at %s (x%d)"):format(g.coins(each), where, g.coins(c.each), c.units), c
end

function P.New(g)
	local m = { post = nil, last = nil, throttled = nil }
	local trade, seen = g.trade or {}, {}
	local function say(quiet, text) if not quiet then g.say(text) end end
	local function step(p, name, t)
		t = t or {}
		t.house = p.house
		t.post, t.step, t.id, t.by = p.n, name, p.id, p.by
		return g.note("post", t)
	end

	-- why: a failure's, in few words
	local function finish(p, how, said, why)
		if trade.owner == p then trade.owner = nil end
		p.state = "ended"
		p.how = how
		if m.post == p then m.post = nil end
		m.last = p
		p.said, p.ended = said, g.now()
		step(p, how, { why = why })
		if said then say(p.quiet, said) end
		if how == "failed" then g.send("AH_PRESS_FAILED", p.by, why) end
		if how == "created" then g.owned() end
		g.send("AUCTION_POST_ENDED", p.link, how == "created", p)
	end

	local function created(p, auctionID)
		if type(auctionID) ~= "number" or auctionID <= 0 or seen[auctionID] or g.recorded and g.recorded(auctionID) then return end
		seen[auctionID] = true
		local receipt = g.note("posted", { house = p.house, post = p.n, auction = auctionID, id = p.id,
			link = p.link, name = p.link:match("%[(.-)%]"), units = p.units,
			each = p.each, bid = p.bid, length = p.length, deposit = p.deposit, by = p.by })
		g.send("AUCTION_POSTED", receipt)
		finish(p, "created", ("Posted %s x%d at %s each for %s (deposit %s)."):format(p.link, p.units,
			g.coins(p.each), g.lengths()[p.length], g.coins(p.deposit)))
	end

	local function warned(p)
		if p.state ~= "sent" or p.unresolved then return end
		p.state = "warned"
		g.send("AUCTION_POST")
		say(p.quiet, ("The house warns before posting %s: %s Press the same post again to post it anyway."):format(
			p.link, g.warning()))
	end

	local function same(p, item, units, each, length, bid)
		return (item == p.id or item == p.link) and units == p.units and each == p.each and length == p.length and bid == p.bid
	end

	local function ready(item, units, each, length, bid, by)
		local visit = g.open()
		if not visit then return nil, "Not here", "Open the auction house first." end
		local p = m.post
		if trade.owner ~= p or g.busy and g.busy() then return nil, BUSY, "The house is busy." end
		if p and (p.state ~= "warned" or p.visit ~= visit or p.by ~= by or not same(p, item, units, each, length, bid)) then
			return nil, BUSY, "Waiting for the original post."
		end
		if m.throttled then
			return nil, BUSY, "The house is still taking earlier messages (throttled): nothing sent; press again when it says it is ready."
		end
		-- Trade returns a location only after verifying its GUID and stack.
		local loc, info, identity = g.find(item, p and p.loc)
		if not loc then return nil, "Not in bags", ("%s is not in your bags."):format(tostring(item)), "not in your bags" end
		local link = info.hyperlink
		if not link or info.isLocked or info.isBound or (item ~= link and item ~= info.itemID) then
			return nil, "Unavailable", "Review the item in your bags."
		end
		if not g.ah.IsSellItemValid(loc, false) then return nil, "Not taken", ("The house does not take %s."):format(link), "the house does not take it" end
		local status = g.ah.GetItemCommodityStatus(loc)
		if status ~= g.status.Commodity and status ~= g.status.Item then
			-- as Blizzard's sell frame does when an item is set: its key's info, which the game loads
			g.ah.GetItemKeyInfo(g.ah.GetItemKeyFromItem(loc))
			return nil, "Loading", ("The game has not said yet whether %s sells by quantity: press again in a moment."):format(link)
		end
		local commodity = status == g.status.Commodity
		if not commodity and units ~= 1 then return nil, "One at a time", "Post one copy at a time." end
		if g.stock then
			local why = g.stock(info, commodity)
			if why then return nil, why, why end
		end
		local can = g.ah.GetAvailablePostCount(loc) or 0
		if commodity and info.eligible and can > info.eligible then return nil, "Protected", "Protected stock in bags." end
		can = math.min(can, info.eligible or math.huge)
		if type(units) ~= "number" or units < 1 or units ~= math.floor(units) or units > can then
			return nil, "Too many", ("%s: %s asked, %d can be posted from your bags."):format(link, tostring(units), can),
				("%s asked, %d in your bags"):format(tostring(units), can)
		end
		if type(each) ~= "number" or each < 1 or each ~= math.floor(each) then
			return nil, "No price", ("%s: %s is not a price in copper."):format(link, tostring(each)), "no price in copper"
		end
		if each % 100 ~= 0 and not g.ah.SupportsCopperValues() then
			return nil, "Whole silver", ("%s: this house takes whole silver, not %s."):format(link, g.coins(each)), "whole silver only"
		end
		if bid ~= nil then
			if commodity then
				return nil, "No bid", ("%s sells by quantity: the house takes no starting bid for it."):format(link), "no starting bid on what sells by quantity"
			end
			if type(bid) ~= "number" or bid < 1 or bid ~= math.floor(bid) or bid >= each then
				return nil, "No bid", ("%s: a starting bid of %s is not from 1c up to under the buyout, %s."):format(link, tostring(bid), g.coins(each)),
					"starting bid not under the buyout"
			end
			if bid % 100 ~= 0 and not g.ah.SupportsCopperValues() then
				return nil, "Whole silver", ("%s: this house takes whole silver, not a bid of %s."):format(link, g.coins(bid)), "whole silver only"
			end
		end
		if not g.lengths()[length] then
			return nil, "No length", ("%s: length %s is not 1, 2 or 3."):format(link, tostring(length)), "length is 1, 2 or 3"
		end
		local deposit
		if commodity then deposit = g.ah.CalculateCommodityDeposit(info.itemID, length, units)
		else deposit = g.ah.CalculateItemDeposit(loc, length, units) end
		if type(deposit) ~= "number" or deposit < 0 or deposit % 1 ~= 0 then return nil, "No deposit", ("%s: the house names no deposit for it."):format(link), "the house names no deposit" end
		if g.gold() < deposit then
			return nil, "Gold", ("%s: the deposit is %s, more than the %s you have."):format(link, g.coins(deposit), g.coins(g.gold())),
				("deposit %s, you have %s"):format(g.coins(deposit), g.coins(g.gold()))
		end
		local look = g.fresh(info.itemID, loc)
		if look and (look.partial or look.incomplete or not look.full) then return nil, "Incomplete", "Incomplete listings." end
		if p and (not look or p.identity ~= identity or p.id ~= info.itemID or p.link ~= link or p.count ~= info.stackCount
			or p.commodity ~= commodity or p.available ~= can or p.deposit ~= deposit) then
			return nil, "Changed", "The post changed. Review again."
		end
		if not look and g.looking and g.looking(info.itemID, loc) then
			return nil, "Reading", ("The house's listings of %s are being read: press again in a moment."):format(link)
		end
		return { confirm = p, identity = identity, loc = loc, info = info, link = link, commodity = commodity, deposit = deposit, available = can, look = look }
	end
	function m.Can(item, units, each, length, bid)
		local r, why = ready(item, units, each, length, bid)
		return r ~= nil, why, r and r.identity
	end
	m.Review = ready
	function m.Withdraw()
		local p = m.post
		if p and p.state == "warned" then finish(p, "withdrawn", "Post withdrawn. Review again.") end
	end

	function m.Press(item, units, each, length, quiet, bid, by, expected)
		local function refuse(text, why)
			m.refusal = { item = item, text = text, at = g.now() }
			g.send("AUCTION_POST")
			say(quiet, text)
			if why then g.send("AH_PRESS_FAILED", by, why) end
		end
		if g.players and not g.players() then return refuse("A post is the player's press alone.") end
		local r, _, refusal, failure = ready(item, units, each, length, bid, by)
		if not r or expected and expected ~= r.identity then
			if m.post then
				step(m.post, "pressed", { state = m.post.state })
				if same(m.post, item, units, each, length, bid) and m.post.by == by then m.Withdraw() end
			end
			return refuse(refusal or "Item changed. Review again.", failure)
		end
		if not g.ah.IsThrottledMessageSystemReady() then
			m.throttled = true
			m.Withdraw()
			return refuse("The house is busy. Review again.")
		end
		local p = r.confirm
		if p then
			p.state = "confirmed"
			step(p, "confirmed")
			if p.commodity then g.ah.ConfirmPostCommodity(r.loc, p.length, p.units, p.each)
			else g.ah.ConfirmPostItem(r.loc, p.length, p.units, p.bid, p.each) end
			return
		end
		local loc, info, link, commodity, deposit, l = r.loc, r.info, r.link, r.commodity, r.deposit, r.look
		if not l then
			return g.look(info.itemID, function(text, got)
				if not got or not got.full then return refuse(text, text) end
				say(quiet, ("%s x%d: %s. Press again to post."):format(link, units, (fact(g, each, got))))
			end, loc)
		end
		local said, cheapest = fact(g, each, l)
		p = { id = info.itemID, link = link, loc = loc, units = units, each = each, length = length, deposit = deposit,
			commodity = commodity, state = "sent", at = g.now(), n = g.serial(), by = by, bid = bid,
			identity = r.identity, count = info.stackCount, available = r.available, quiet = quiet,
			visit = g.open(), house = g.house and g.house() }
		m.post, trade.owner = p, p
		step(p, "sent", { name = link:match("%[(.-)%]"), units = units, each = each, bid = bid, length = length, deposit = deposit,
			commodity = commodity, stack = info.stackCount, available = r.available, cheapest = cheapest and cheapest.each, cheapestUnits = cheapest and cheapest.units,
			lookAt = l.at })
		local needs
		if commodity then needs = g.ah.PostCommodity(loc, length, units, each)
		else needs = g.ah.PostItem(loc, length, units, bid, each) end -- the bid and the buyout are per unit
		say(quiet, ("Posting %s x%d: %s; deposit %s, %s."):format(link, units, said, g.coins(deposit), g.lengths()[length]))
		g.send("AUCTION_POST")
		if needs and m.post == p then
			step(p, "warned", { via = "return" })
			warned(p)
		end
	end

	-- every event Trade.lua hears; returns true when it answered the outstanding post
	function m.Event(event, a, b)
		local p = m.post
		if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" and m.throttled then
			m.throttled = nil
			g.say("The house is ready: press the post again.")
			g.send("AUCTION_POST")
		elseif event == "AUCTION_HOUSE_CLOSED" then
			m.throttled = nil
		end
		if not p then return false end
		if event == "BAG_UPDATE_DELAYED" or event == "PLAYER_MONEY" then
			if p.state == "warned" and not ready(p.link, p.units, p.each, p.length, p.bid, p.by) then m.Withdraw() end
		elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
			if p.state ~= "warned" then created(p, a) end
		elseif event == "AUCTION_HOUSE_POST_WARNING" then
			step(p, "event", { event = event })
			warned(p)
		elseif event == "AUCTION_HOUSE_POST_ERROR" then
			step(p, "event", { event = event })
			finish(p, "failed", ("The house refused %s: %s"):format(p.link, g.error()), g.error())
		elseif event == "AUCTION_HOUSE_CLOSED" then
			m.Withdraw()
			if m.post then
				p.unresolved = true
				g.say("Post unresolved. Waiting for its auction ID.")
			end
		elseif event == "AUCTION_HOUSE_SHOW" then
			finish(p, "unknown", ("%s: the house never answered; see your listings."):format(p.link))
		else
			-- anything else the game says meanwhile (the throttle, searches, errors, system
			-- lines), the first 40 of a post
			p.heard = (p.heard or 0) + 1
			if p.heard <= 40 then step(p, "event", { event = event, a = a ~= nil and tostring(a) or nil, b = b ~= nil and tostring(b) or nil }) end
			return false
		end
		return true
	end

	return m
end
