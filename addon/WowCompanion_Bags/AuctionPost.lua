-- Auctioning the bags. WC.AuctionPlan() is the one list: every unbound item the house takes, one
-- entry a kind, with its price from the house's reads (Market's price) when they have one, whether
-- it posts and, when not, why. One the reads have no price for (never seen listed) posts once the
-- player gives it a price on its Sell page (WC.AuctionAsking); what a post lists and for how long
-- are the plan's unless the player set them there (WC.AuctionUnits, WC.AuctionLasts).
-- An item posts when the bags' verdict is auction (WC.BagsEval.Verdict: never
-- junk, keep, an upgrade, or held for a quest in the log) and it passes
-- WC.BagsEval.Worth; at the house, one whose deposit it will not name stays.
-- WC.AuctionBid(key, copper) is a kind's starting bid this visit (false: none again), set on its Sell page.
-- WC.AuctionCanPost(entry) is whether a press would post that entry of the plan now: true, nil, its
-- price, its starting bid | false, why in a word ("Not taken", "Held", "No price", else the post path's own,
-- WC.Trade.CanPost); Sell asks it for its rows and WCAuctionPost asks it first.
-- WCAuctionPost(key) posts one kind (nil: the plan's first worth posting) at the asking price
-- Sell set for it (WC.AuctionAsking), else the house's price, one
-- a press: PostItem/PostCommodity need a hardware press, so its callers are a
-- /run macro the player presses and the Counter tab's secure Post button (the
-- item the player is looking at). What the house cannot take (blocked) and what the
-- plan holds back are refused: a held kind is put back first, never posted by one press. Posted at the house's price (the price
-- capability), for the length WC.AuctionLength picks.
--
-- A kind is one exact version (price.kind: gear of another suffix is another
-- kind, at its own price). That a copy of an item that is not a commodity is up already (posted
-- this visit, or among the player's auctions the house has shown) is said (e.up), never a reason
-- to refuse the next (the player, 2026-12-05: one copy at a time must not block a post).
--
-- The post itself is WCAHPost (Market's Trade.lua), the one post path: one at a time,
-- its deposit asked and said, and recorded; its end (AUCTION_POST_ENDED, any post's)
-- marks the kind posted or refused this visit.

local E = WC.BagsEval
local press = WC.Press -- Core's gate, taken at load (Engine.lua)
local fallbackOpen = false -- only used in isolated tests without Market.lua
local function isOpen()
	if WC.Market and WC.Market.Open then return WC.Market.Open() ~= nil end
	return fallbackOpen
end
local failed = {} -- kind -> true: refused this visit, passed over
local posted = {} -- kind -> true: posted this visit
-- this visit's posts as they ended, newest last: { link, q, each, ok } (Sell's POSTED THIS VISIT);
-- the asking price each kind was set to on Sell (left and right along the ladder), kind -> each
local visit, asking = {}, {}
-- a kind's starting bid this visit, set on its Sell page (copper a unit; nil: none, a buyout alone)
local bids = {}
function WC.AuctionBid(key, copper)
	if copper ~= nil then bids[key] = copper and copper >= 1 and copper or nil end
	return bids[key]
end
-- the player's own for a kind this visit, set on its Sell page: how many a post lists, and its
-- length (1..3); nil: the plan's
local units, lasts = {}, {}
function WC.AuctionVisit() return visit end
function WC.AuctionUnits(key, n)
	if n then units[key] = n end
	return units[key]
end
function WC.AuctionLasts(key, length)
	if length then lasts[key] = length end
	return lasts[key]
end
-- the player's own marks this visit, kind -> "hold" (square on a row to post: held back) or "post"
-- (cross on a held row: moved up to post, never posted by that press); a blocked kind stays blocked
local marks = {}
function WC.AuctionMark(key, how)
	marks[key] = how
	WC.Send("AUCTION_PLAN_CHANGED")
end
function WC.AuctionAsking(key, each)
	if each then asking[key] = each end
	return asking[key]
end
local sellPending = nil -- link of an active post initiated by WC.AuctionPost

local M = WC.Module("AuctionPost")
M:On("AUCTION_POST_ENDED", function(link, ok, post)
	local price = WC.Use("price")
	local key = price and price.kind(link)
	local fromSell = sellPending ~= nil and (sellPending == link or (post and post.link == sellPending))
	sellPending = nil
	if not key then return end
	post = post or (WC.Trade and WC.Trade.Posted and WC.Trade.Posted())
	local q = post and post.units or nil
	local each = post and post.each or nil
	if ok then posted[key] = true elseif fromSell then failed[key] = true end
	visit[#visit + 1] = { link = link, q = q, each = each, ok = ok and true or false }
	WC.Send("AUCTION_PLAN_CHANGED")
end)

-- every price of the Counter tab: money in columns (Style.lua)
local money = WC.Style.Money
WC.AuctionMoney = money

local events = CreateFrame("Frame")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:SetScript("OnEvent", function(_, event)
	fallbackOpen = event == "AUCTION_HOUSE_SHOW"
	sellPending = nil
	wipe(failed)
	wipe(posted)
	if fallbackOpen then wipe(visit) wipe(asking) wipe(marks) wipe(units) wipe(lasts) wipe(bids) end
	WC.Send("AUCTION_PLAN_CHANGED")
end)

-- non-commodities already up: this visit's posts and the player's active
-- auctions as the house last sent them; one whose link the house has not sent
-- yet counts for every version, by item ID
local function listed(price)
	local up = CopyTable(posted)
	if not isOpen() then return up end
	for _, a in ipairs(WC.Trade.Listings()) do
		if a.status == "active" then up[a.link and price.kind(a.link) or a.id] = true end
	end
	return up
end

-- why an item is not advised: its verdict and the verdict's reason when its price
-- passes the rule, else the price
-- why an item stays: a few words for its row (a sentence cut off at the number it exists to show,
-- visual critique r3), and the lines behind them for the page's column -> words, lines
local function whyNot(e, verdict, reason)
	if e.worth and verdict ~= "auction" then
		local title = (E.TITLE[verdict] or verdict):lower()
		return title, type(reason) == "string" and { { text = reason } } or {}
	end
	-- the rule's first test that fails (E.Worth): a vendor paying more, the margin over the vendor,
	-- then the least gain; each its own words (a price short of the margin was called "vendor pays
	-- more" though the house paid more, 2026-12-05)
	local r = E.Rule()
	local h = E.House and E.House() or (WC.Market and WC.Market.Open and WC.Market.Open() or nil)
	local net = WC.House.Pays and WC.House.Pays(e.p, h) or math.floor(e.p * (1 - E.Cut()))
	local lines = { { text = "Nets at the house", value = money(net) }, { text = "A vendor pays", value = money(e.v) } }
	if net <= e.v then return "vendor pays more", lines end
	if net < r.margin * e.v then return ("under +%d%%"):format(math.floor((r.margin - 1) * 100 + 0.5)), lines end
	lines[#lines + 1] = { text = "Gain", value = money(e.q * (net - e.v)) }
	return "gain under " .. WC.Style.Money(r.gain, true), lines
end

-- the plan: the posts first, then what stays though its price passes the
-- rule (worth), then the rest, each group by value: { key (the kind), id, link, name, bag, slot, q
-- (what one post lists), max (the most one can: all of a commodity, every copy of an item), copies,
-- p (the reads' price each; nil with none: unpriced, until the player asks one), v (each),
-- commodity, length, lengthWhy (nil
-- at the settings page's), deposit (the whole post's, at the house; else nil),
-- post (advised), why (when not: a few words), whyLines (the lines behind them), blocked (why the
-- house cannot take it now), up (a copy of this item, not a commodity, is up already: said, no more),
-- worth (the rule passes) }
-- cheapest listing from a fresh live look of this exact item, if any (nil when none or away)
local function livePrice(open, id, link, loc)
	if not (open and WC.Trade and WC.Trade.LookKey and WC.Trade.Fresh) then return nil end
	local _, as = WC.Trade.LookKey(id, loc)
	local l = WC.Trade.Fresh(as)
	if not (l and l.rows) then return nil end
	local want = link and WC.Market and WC.Market.Version and WC.Market.Version(link) or nil
	local low
	for _, r in ipairs(l.rows) do
		if r.each and r.each > 0 and (not want or (r.link and WC.Market.Version(r.link) or "") == want) then
			if not low or r.each < low then low = r.each end
		end
	end
	return low
end

function WC.AuctionPlan()
	local price = WC.Use("price")
	local open = isOpen()
	local up, byKey, plan = listed(price), {}, {}
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local loc = info and not info.isBound and ItemLocation:CreateFromBagAndSlot(bag, slot)
			-- the house judges an item only while it is open: away, every unbound item counts
			local ok, valid = true, true
			if loc and open then ok, valid = pcall(C_AuctionHouse.IsSellItemValid, loc, false) end
			if loc and (not ok or valid) then
				local key = price.kind(info.hyperlink)
				local e = key and byKey[key]
				if e then
					e.copies = e.copies + 1
					if e.commodity then e.q = e.q + info.stackCount end
				elseif key then
					do
						local p = livePrice(open, info.itemID, info.hyperlink, loc) or price.auction(info.hyperlink)
						local got, status = false, nil
						if open then got, status = pcall(C_AuctionHouse.GetItemCommodityStatus, loc) end
						e = { key = key, id = info.itemID, link = info.hyperlink, name = info.itemName, bag = bag, slot = slot,
							q = info.stackCount, copies = 1, p = p and math.floor(p) or nil, v = price.vendor(info.itemID) or 0,
							-- the house knows only while it is open: away, an item counts as a commodity
							commodity = not (got and status == Enum.ItemCommodityStatus.Item),
							verdict = { E.Verdict(bag, slot) } }
						byKey[key] = e
						plan[#plan + 1] = e
					end
				end
			end
		end
	end
	for _, e in ipairs(plan) do
		local verdict, reason = e.verdict[1], e.verdict[2]
		e.verdict = verdict
		local loc = ItemLocation:CreateFromBagAndSlot(e.bag, e.slot)
		-- the most one post can list: the house's own count while it is open, else all of a
		-- commodity, every copy of an item; a post lists all of a commodity and one of an item
		-- unless the player set how many
		e.max = e.commodity and e.q or e.copies
		if open then
			local ok, n = pcall(C_AuctionHouse.GetAvailablePostCount, loc)
			if ok and n and n > 0 then e.max = n end
		end
		e.q = math.max(1, math.min(e.max, units[e.key] or (e.commodity and e.max or 1)))
		local each = asking[e.key] or e.p
		local function depositFor(length)
			local ok, d
			if e.commodity then ok, d = pcall(C_AuctionHouse.CalculateCommodityDeposit, e.id, length, e.q)
			else ok, d = pcall(C_AuctionHouse.CalculateItemDeposit, loc, length, e.q) end
			return ok and d or nil
		end
		if lasts[e.key] then e.length = lasts[e.key]
		elseif e.p then e.length, e.lengthWhy = WC.AuctionLength.For(e, open and depositFor or nil)
		else e.length = E.Rule().length end
		if open then e.deposit = depositFor(e.length) end
		e.worth = each ~= nil and E.Worth(e.p or each, e.v, e.q)
		e.up = not e.commodity and (up[e.key] or up[e.id]) or nil
		if failed[e.key] then
			e.blocked = "refused this visit"
		elseif open and not e.deposit then
			e.blocked = "no deposit named"
		end
		if e.blocked then
			e.why = e.blocked
		elseif not each then
			e.why, e.unpriced = "no price", true
		elseif not e.p then
			e.post = true -- the player's own price for what the reads never saw: theirs to post
		elseif verdict ~= "auction" or not e.worth then
			e.why, e.whyLines = whyNot(e, verdict, reason)
		else
			e.post = true
		end
	end
	for _, e in ipairs(plan) do
		if marks[e.key] == "hold" and e.post then
			e.post, e.why, e.held = false, "held by you", true
		elseif marks[e.key] == "post" and not e.post and not e.blocked and not e.unpriced then
			e.post, e.why = true, nil
		end
	end
	table.sort(plan, function(a, b)
		if a.post ~= b.post then return a.post == true end
		if a.worth ~= b.worth then return a.worth == true end
		return (asking[a.key] or a.p or 0) * a.q > (asking[b.key] or b.p or 0) * b.q
	end)
	return plan
end

function WC.AuctionCanPost(e)
	if not e then return false, "Gone" end
	if e.blocked then return false, "Not taken" end
	-- what the plan holds back is never posted by one press: put it back first (the player's mark),
	-- then it posts as any other (the Auction critique, 2026-12-04: the end of the list handed cross
	-- to a kept item as "Post anyway")
	if not e.post then return false, e.unpriced and "No price" or "Held" end
	local each = asking[e.key] or e.p
	local ok, why = WC.Trade.CanPost(e.link, e.q, each, e.length, bids[e.key])
	if not ok then return false, why end
	return true, nil, each, bids[e.key]
end
-- WC.AuctionPost(key) is the post itself, inside a press of the player's (Sell's rows call it from
-- their row's press); WCAuctionPost, what a macro names, is that press's entry (Core's WC.Press)
function WCAuctionPost(key) press("WCAuctionPost", WC.AuctionPost, key) end
function WC.AuctionPost(key)
	local e
	for _, x in ipairs(WC.AuctionPlan()) do
		if key == nil and x.post or key ~= nil and x.key == key then e = x break end
	end
	local ok, why, each, bid = WC.AuctionCanPost(e)
	if not ok then return WC.Say(("Post: %s."):format(e and ("%s: %s"):format(e.link, why) or why)) end
	sellPending = e.link
	-- quiet: the page it is pressed on says each state of the post itself (WC.Trade.Posting)
	WC.Trade.Post(e.link, e.q, each, e.length, true, bid)
end

-- the player's terms, on the settings page
local function rule() return E.Rule() end
local function changed() WC.Send("AUCTION_PLAN_CHANGED") end
local lengths = WC.Trade.Lengths
WC.SettingsPage.Add({ kind = "slider", section = "Auction", order = 10, label = "Over vendor",
	text = "How much more than a vendor pays an auction must bring, after the house's cut, if it sells.",
	min = 100, max = 200, steps = 20,
	get = function() return math.floor(rule().margin * 100 + 0.5) end,
	set = function(value) rule().margin = math.floor(value + 0.5) / 100 changed() end,
	format = function(value) return ("+%d%%"):format(math.floor(value + 0.5) - 100) end })
WC.SettingsPage.Add({ kind = "slider", section = "Auction", order = 20, label = "Least gain",
	text = "The least a whole post must gain over selling it to a vendor.",
	min = 0, max = 20, steps = 20,
	get = function() return math.floor(rule().gain / 100 + 0.5) end,
	set = function(value) rule().gain = math.floor(value + 0.5) * 100 changed() end,
	format = function(value) return ("%ds"):format(math.floor(value + 0.5)) end })
WC.SettingsPage.Add({ kind = "dropdown", section = "Auction", order = 30, label = "Shortest length",
	text = "The shortest a post stays up. An item goes longer only when its sales history or your own expired posts clearly call for it. Longer costs a bigger deposit, lost if it does not sell.",
	options = lengths,
	get = function() return lengths()[rule().length] end,
	set = function(name)
		for i, text in ipairs(lengths()) do
			if text == name then rule().length = i end
		end
		changed()
	end })
