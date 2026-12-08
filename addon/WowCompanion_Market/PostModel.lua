-- Posting at the auction house: the one post path, pure (every game call through `g`),
-- so the same code runs in the game and under tools/test_post.py.
--
-- A press (WCAHPost, Trade.lua) is the only way in. It first makes the checks Blizzard's
-- sell frame makes (Blizzard_AuctionHouseSellFrame.lua CanPostItem, SetItem): the house
-- takes the item, the game says whether it is a commodity (Unknown: nothing is sent),
-- the units are at most GetAvailablePostCount, the price is whole silver when the house
-- takes no copper, the deposit is named and affordable, the throttle is ready. The
-- price against the cheapest other listing is a fact said with the post, never a
-- refusal; with no look under 3 minutes old the press looks and the next one posts.
-- An item that is not a commodity may be posted with a starting bid (the press's last argument, copper
-- a unit as the buyout is, from 1c up to under the buyout: Blizzard's sell frame refuses a buyout no
-- more than the bid, Blizzard_AuctionHouseItemSellFrame.lua; its bid, PostItem's fourth argument): the house then takes bids from it. What sells by quantity takes none.
-- m.Can(item, units, each, length, bid) is the one question of whether a press would do anything now
-- (post, confirm a warning, or read the house first): true, or false and why in a word ("Not here",
-- "Busy", "Reading", "Gold"...). A page asks it for its row and the press asks it first (both are
-- `ready`, below), so the two cannot disagree.
-- The throttle is the press's alone to read, never the question's: after each message the house is
-- sent it is not ready for 0.66 to 0.81 s, the answer itself come in 0.13 to 0.27 s (measured live at
-- the house over five of our looks' messages, 2026-12-06), so a row that followed it would blink
-- after every look. A held press waits on it instead (the page's press.ready: WC.Trade.Ready); a
-- press that meets it anyway is refused, and from then the question answers "Busy" until the house
-- says it is ready (m.throttled).
--
-- One post is outstanding at a time, its state forward only:
--   sent -> warned -> confirmed -> multisell -> ended (created, failed or closed)
-- (any state may be skipped). It is sent once: until the house answers
-- (AUCTION_HOUSE_AUCTION_CREATED, an error, a multisell's end) or closes, no timer and
-- no press sends it or another again. A press made on a page that shows the post's states itself
-- is quiet (the last argument): nothing of it is said in chat; m.post is the post outstanding
-- (its state), m.last the one that ended last (how, said: the house's answer in words, ended),
-- m.refusal the last press that sent nothing (item, text, at), and
-- the bus says AUCTION_POST at each change. A warning (PostItem/PostCommodity answering
-- needsConfirmation, or AUCTION_HOUSE_POST_WARNING) waits for the player: the same post
-- pressed again confirms it, as Blizzard's popup does. Every event of the post goes into
-- the trade record (`post`, with `step`), and the first 40 of anything else the game says
-- while it is outstanding (the throttle, searches, UI errors, system lines); each auction
-- made is a `posted` record. A press that fails (refused, or a post ended failed) says why in few
-- words: the post's record's `why`, and the bus's AH_PRESS_FAILED(by, why), `by` naming who pressed
-- (g.by: an errand step's button), so the step pressed shows it; a press refused only for now (an
-- answer outstanding, the throttle, the item's kind not known yet) is no failure.
--
-- g: ah (C_AuctionHouse), status (Enum.ItemCommodityStatus), open() (the house),
-- find(item) -> loc, info (an itemID: the first bag slot holding it; an item link: that
-- exact item), gold() (GetMoney), coins(c) (money text), now() (time()), note(ev, t)
-- (into the record, returns t), serial() (a number new for this character's record),
-- fresh(id, loc) (a look of the item at loc under 3 minutes old: its own version's, as Sell reads it),
-- look(id, fn(text, look), loc), say(text),
-- send(msg, ...) (the bus), owned() (ask for the player's listings), lengths() (their names),
-- warning() (the warning's text), error() (the post error's text), by() (who pressed, named in this
-- press's frame; nil: not said), looking(id, loc) (the look of the item at loc is being read), busy()
-- (another press of ours the house has not answered: a purchase, a cancel; nil: none such).

local P = {}
WC.PostModel = P

local RANK = { sent = 1, warned = 2, confirmed = 3, multisell = 4, ended = 5 }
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
	-- said in chat unless the press was a quiet one
	local quiet, by = false, nil
	local function say(text) if not quiet then g.say(text) end end
	-- a press that sent nothing: why, kept for the page it was pressed on (m.refusal: item, text, at);
	-- why, in few words, when it is a failure of the press rather than a wait
	local function refuse(item, text, why)
		m.refusal = { item = item, text = text, at = g.now() }
		g.send("AUCTION_POST")
		say(text)
		if why then g.send("AH_PRESS_FAILED", by, why) end
	end

	local function step(p, name, t)
		t = t or {}
		t.post, t.step, t.id, t.by = p.n, name, p.id, p.by
		return g.note("post", t)
	end

	local function advance(p, state)
		if RANK[state] <= RANK[p.state] then return false end
		p.state = state
		return true
	end

	-- why: a failure's, in few words
	local function finish(p, how, said, why)
		advance(p, "ended")
		p.how = how
		if m.post == p then m.post = nil end
		m.last = p
		p.said, p.ended = said, g.now()
		step(p, how, { why = why })
		if said then say(said) end
		if how == "failed" then g.send("AH_PRESS_FAILED", p.by, why) end
		if how == "created" then g.owned() end
		g.send("AUCTION_POST_ENDED", p.link, how == "created", p)
	end

	-- an auction made: a multisell (an item not a commodity, more than one) makes one of
	-- units / total each, the deposit shared so its sum is whole; the post ends with its last
	local function created(p, auctionID)
		p.made = (p.made or 0) + 1
		local units, deposit = p.units, p.deposit
		if p.total then
			units = math.floor(p.units / p.total)
			deposit = math.floor(p.deposit / p.total) + (p.made == p.total and p.deposit % p.total or 0)
		end
		-- the name, as an invoice names what sold (a reader of the record matches them)
		g.note("posted", { post = p.n, auction = auctionID, id = p.id, name = p.link:match("%[(.-)%]"), units = units,
			each = p.each, bid = p.bid, length = p.length, deposit = deposit, by = p.by })
		g.send("AUCTION_POSTED", auctionID, p.id, p.length, units, p.by)
		if m.post == p and p.made >= (p.total or 1) then
			finish(p, "created", ("Posted %s x%d at %s each for %s (deposit %s)%s."):format(p.link, p.units,
				g.coins(p.each), g.lengths()[p.length], g.coins(p.deposit), p.total and (", %d auctions"):format(p.total) or ""))
		end
	end

	local function warned(p)
		if not advance(p, "warned") then return end
		g.send("AUCTION_POST")
		say(("The house warns before posting %s: %s Press the same post again to post it anyway."):format(
			p.link, g.warning()))
	end

	local function same(p, item, units, each, length, bid)
		return (item == p.id or item == p.link) and units == p.units and each == p.each and length == p.length and bid == p.bid
	end

	-- What a press of this post would do now: item an itemID or an item link, units, each (copper a
	-- unit), length 1..3. nil, why (a word), said (the refusal's words), failure (why in few words, when
	-- it is a failure of the press rather than a wait) when it would send nothing; else the post as the
	-- press would make it: { confirm = p } (the house's warning, answered by this same post), or { loc,
	-- info, link, commodity, deposit, available, look (its fresh look; nil: the press reads the house
	-- first) }
	local function ready(item, units, each, length, bid)
		if not g.open() then return nil, "Not here", "Open the auction house first.", "the house is not open" end
		local p = m.post
		if p and p.state == "warned" then
			if same(p, item, units, each, length, bid) then return { confirm = p } end
			return nil, BUSY, ("%s waits on the house's warning: press that post again to post it anyway; closing the house drops it."):format(p.link)
		end
		if p then
			return nil, BUSY, ("Still waiting on the house's answer to %s x%d (sent %d s ago): nothing is sent again until it answers or the house closes."):format(
				p.link, p.units, g.now() - p.at)
		end
		if g.busy and g.busy() then return nil, BUSY, "The house has not answered the last press yet: nothing sent." end
		if m.throttled then
			return nil, BUSY, "The house is still taking earlier messages (throttled): nothing sent; press again when it says it is ready."
		end
		local loc, info = g.find(item)
		if not loc then return nil, "Not in bags", ("%s is not in your bags."):format(tostring(item)), "not in your bags" end
		local link = info.hyperlink
		if not g.ah.IsSellItemValid(loc, false) then return nil, "Not taken", ("The house does not take %s."):format(link), "the house does not take it" end
		local status = g.ah.GetItemCommodityStatus(loc)
		if status ~= g.status.Commodity and status ~= g.status.Item then
			-- as Blizzard's sell frame does when an item is set: its key's info, which the game loads
			g.ah.GetItemKeyInfo(g.ah.GetItemKeyFromItem(loc))
			return nil, "Loading", ("The game has not said yet whether %s sells by quantity: press again in a moment."):format(link)
		end
		local commodity = status == g.status.Commodity
		local can = g.ah.GetAvailablePostCount(loc) or 0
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
		if not deposit then return nil, "No deposit", ("%s: the house names no deposit for it."):format(link), "the house names no deposit" end
		if g.gold() < deposit then
			return nil, "Gold", ("%s: the deposit is %s, more than the %s you have."):format(link, g.coins(deposit), g.coins(g.gold())),
				("deposit %s, you have %s"):format(g.coins(deposit), g.coins(g.gold()))
		end
		local look = g.fresh(info.itemID, loc)
		if not look and g.looking and g.looking(info.itemID, loc) then
			return nil, "Reading", ("The house's listings of %s are being read: press again in a moment."):format(link)
		end
		return { loc = loc, info = info, link = link, commodity = commodity, deposit = deposit, available = can, look = look }
	end
	function m.Can(item, units, each, length, bid)
		local r, why = ready(item, units, each, length, bid)
		return r ~= nil, why
	end
	m.Review = ready
	-- a post the house has not answered (one its warning holds waits on the player, not the house)
	function m.Sending() return m.post ~= nil and m.post.state ~= "warned" end

	-- the press
	function m.Press(item, units, each, length, silent, bid)
		quiet = silent == true
		by = g.by and g.by()
		-- the player's press, or nothing (g.players: Core's WC.Pressing; nil: a test's)
		if g.players and not g.players() then return refuse(item, "A post is the player's press alone.") end
		local r, _, refusal, failure = ready(item, units, each, length, bid)
		if not r then
			if m.post then step(m.post, "pressed", { state = m.post.state }) end
			return refuse(item, refusal, failure)
		end
		local p = r.confirm
		if p then
			advance(p, "confirmed")
			step(p, "confirmed")
			if p.commodity then g.ah.ConfirmPostCommodity(p.loc, p.length, p.units, p.each)
			else g.ah.ConfirmPostItem(p.loc, p.length, p.units, p.bid, p.each) end
			return
		end
		if not g.ah.IsThrottledMessageSystemReady() then
			m.throttled = true
			return refuse(item, "The house is still taking earlier messages (throttled): nothing sent; press again when it says it is ready.")
		end
		local loc, info, link, commodity, deposit, l = r.loc, r.info, r.link, r.commodity, r.deposit, r.look
		if not l then
			local pressed = by
			return g.look(info.itemID, function(text, got)
				by = pressed
				if not got then return refuse(item, text, text) end
				say(("%s x%d: %s. Press again to post."):format(link, units, (fact(g, each, got))))
			end, loc)
		end
		local said, cheapest = fact(g, each, l)
		p = { id = info.itemID, link = link, loc = loc, units = units, each = each, length = length, deposit = deposit,
			commodity = commodity, state = "sent", at = g.now(), n = g.serial(), by = by, bid = bid,
			total = not commodity and units > 1 and units or nil }
		m.post = p
		step(p, "sent", { name = link:match("%[(.-)%]"), units = units, each = each, bid = bid, length = length, deposit = deposit,
			commodity = commodity, stack = info.stackCount, available = r.available, cheapest = cheapest and cheapest.each, cheapestUnits = cheapest and cheapest.units,
			lookAt = l.at })
		say(("Posting %s x%d: %s; deposit %s, %s."):format(link, units, said, g.coins(deposit), g.lengths()[length]))
		g.send("AUCTION_POST")
		local needs
		if commodity then needs = g.ah.PostCommodity(loc, length, units, each)
		else needs = g.ah.PostItem(loc, length, units, bid, each) end -- the bid and the buyout are per unit
		if needs and m.post == p then
			step(p, "warned", { by = "return" })
			warned(p)
		end
	end

	-- every event Trade.lua hears; returns true when it answered the outstanding post
	function m.Event(event, a, b)
		local p = m.post
		if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" and m.throttled then
			m.throttled = nil
			say("The house is ready: press the post again.")
			g.send("AUCTION_POST")
		elseif event == "AUCTION_HOUSE_CLOSED" then
			m.throttled = nil
		end
		if not p then
			-- a multisell's last auction may come after its count said done
			local last = m.last
			if event == "AUCTION_HOUSE_AUCTION_CREATED" and last and last.total and (last.made or 0) < last.total then
				created(last, a)
			end
			return false
		end
		if event == "AUCTION_HOUSE_AUCTION_CREATED" then
			created(p, a)
		elseif event == "AUCTION_HOUSE_POST_WARNING" then
			step(p, "event", { event = event })
			warned(p)
		elseif event == "AUCTION_MULTISELL_START" then
			step(p, "event", { event = event, count = a })
			advance(p, "multisell")
			p.total = a
		elseif event == "AUCTION_MULTISELL_UPDATE" then
			step(p, "event", { event = event, count = a, of = b }) -- auctions made of how many
			if a == b then
				finish(p, "created", ("Posted %s: %d auctions at %s each (deposit %s)."):format(p.link, b,
					g.coins(p.each), g.coins(p.deposit)))
			end
		elseif event == "AUCTION_MULTISELL_FAILURE" then
			step(p, "event", { event = event })
			finish(p, "failed", ("Posting %s stopped part way (%d of %d made)."):format(p.link, p.made or 0, p.total or 0),
				("stopped at %d of %d"):format(p.made or 0, p.total or 0))
		elseif event == "AUCTION_HOUSE_POST_ERROR" then
			step(p, "event", { event = event })
			finish(p, "failed", ("The house refused %s: %s"):format(p.link, g.error()), g.error())
		elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
			step(p, "event", { event = event, error = a })
			finish(p, "failed", ("The house refused %s (its error %s)."):format(p.link, tostring(a)),
				("refused by the house (error %s)"):format(tostring(a)))
		elseif event == "AUCTION_HOUSE_CLOSED" then
			finish(p, "closed", ("The house closed before it answered the post of %s x%d: read your listings when it opens."):format(
				p.link, p.units))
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
