-- A sale is one exact version. Only eligible stacks enter the quantity.
-- A player can override a margin suggestion, never a protection or gear limit.
local press = WC.Press -- Core's gate, taken at load (Engine.lua)
local failed = {} -- kind -> true: refused this visit, passed over
local seen = {} -- kind -> { p = low }: last verified live price this visit, kept only while a refresh is in flight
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
-- the player's own marks this visit, kind -> "hold" (Hold back in the row's menu) or "post"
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

local M = WC.Module("AuctionPost")
M:On("AUCTION_POST_ENDED", function(link, ok, post)
	local price = WC.Use("price")
	local key = price and price.kind(link)
	if not key then return end
	post = post or (WC.Trade and WC.Trade.Posted and WC.Trade.Posted())
	local q = post and post.units or nil
	local each = post and post.each or nil
	if not ok and post and post.quiet and post.how == "failed" then failed[key] = true end
	seen[key] = nil
	visit[#visit + 1] = { link = link, q = q, each = each, ok = ok and true or false }
	WC.Send("AUCTION_PLAN_CHANGED")
end)

-- every price of the Counter tab: money in columns (Style.lua)
local money = WC.Style.Money

WC.KeptEvents("Counter/AuctionPost", { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }, function(_, event)
	wipe(failed)
	wipe(seen)
	if event == "AUCTION_HOUSE_SHOW" then wipe(visit) wipe(asking) wipe(marks) wipe(units) wipe(lasts) wipe(bids) end
	WC.Send("AUCTION_PLAN_CHANGED")
end)

local function listed(price, open)
	local up = {}
	if not open then return up, false end
	local rows, state = WC.Trade.Listings()
	for _, a in ipairs(rows) do
		if a.status == "active" then up[a.link and price.kind(a.link) or a.id] = true end
	end
	return up, state and state.complete
end

-- Explain the first failed test at the price the player actually entered.
local function whyNot(e)
	if e.worth then
		local title = (WC.Trade.VerdictTitle(e.verdict) or e.verdict):lower()
		return title, type(e.reason) == "string" and { { text = e.reason } } or {}
	end
	local r = WC.Market.Rule()
	local net = WC.House.Pays(asking[e.key] or e.p, WC.Market.Open())
	local lines = { { text = "Nets at the house", value = money(net) }, { text = "A vendor pays", value = money(e.v) } }
	if net <= e.v then return "vendor pays more", lines end
	if net < r.margin * e.v then return ("under +%d%%"):format(math.floor((r.margin - 1) * 100 + 0.5)), lines end
	lines[#lines + 1] = { text = "Gain", value = money(e.q * (net - e.v)) }
	return "gain under " .. WC.Style.Money(r.gain), lines
end

local function planPrice(price, open, id, link, loc, key)
	if not open then return price.auction(link), "ready" end
	local _, as = WC.Trade.LookKey(id, loc)
	local l = WC.Trade.Fresh(as)
	if l and l.full and not l.partial then
		local want = link and WC.Market and WC.Market.Version and WC.Market.Version(link) or nil
		local low
		for _, r in ipairs(l.rows) do
			if r.each and r.each > 0 and (not want or (r.link and WC.Market.Version(r.link) or "") == want) then
				if not low or r.each < low then low = r.each end
			end
		end
		seen[key] = { p = low }
		return low, "ready"
	end
	if WC.Trade.Looking(as) then
		local prev = seen[key]
		if prev then return prev.p, "ready" end
		return nil, "checking"
	end
	seen[key] = nil
	if l or WC.Trade.LookFailed(as) then return nil, "failed" end
	return nil, "checking"
end

function WC.AuctionPlan()
	local price = WC.Use("price")
	local open = WC.Market.Open()
	local up, complete = listed(price, open)
	local byKey, plan = {}, {}
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local loc = info and not info.isBound and ItemLocation:CreateFromBagAndSlot(bag, slot)
			-- the house judges an item only while it is open: away, every unbound item counts
			local ok, valid = true, true
			if loc and open then ok, valid = pcall(C_AuctionHouse.IsSellItemValid, loc, false) end
			local v, reason, candidate
			if loc then v, reason, candidate = WC.Trade.ClassifyBag(bag, slot, info) end
			if loc and ok and valid and not info.isLocked and WC.Trade.EligibleBag(v) then
				local key = price.kind(info.hyperlink)
				local e = key and byKey[key]
				if e then
					e.copies = e.copies + 1
					if e.commodity then e.q = e.q + info.stackCount end
				elseif key then
					local p, priceState = planPrice(price, open, info.itemID, info.hyperlink, loc, key)
					local got, status = false, nil
					if open then got, status = pcall(C_AuctionHouse.GetItemCommodityStatus, loc) end
					e = { key = key, id = info.itemID, link = info.hyperlink, name = info.itemName, bag = bag, slot = slot,
						q = info.stackCount, copies = 1, p = p and math.floor(p) or nil, priceState = priceState, v = price.vendor(info.itemID),
						-- the house knows only while it is open: away, an item counts as a commodity
						commodity = not (got and status == Enum.ItemCommodityStatus.Item),
						verdict = v, reason = reason, candidate = candidate ~= nil }
					byKey[key] = e
					plan[#plan + 1] = e
				end
			end
		end
	end
	for _, e in ipairs(plan) do
		local loc = ItemLocation:CreateFromBagAndSlot(e.bag, e.slot)
		e.max = e.commodity and e.q or 1
		if open then
			local ok, n = pcall(C_AuctionHouse.GetAvailablePostCount, loc)
			e.max = ok and n and math.min(e.max, n) or 0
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
		elseif each and e.v then e.length = WC.AuctionLength.For(e, open and depositFor or nil, each)
		else e.length = WC.Market.Rule().length end
		if open then e.deposit = depositFor(e.length) end
		e.worth = each ~= nil and e.v ~= nil and WC.Market.Worth(each, e.v, e.q)
		if e.candidate and e.worth then e.verdict = "auction" end
		e.up = not e.commodity and (up[e.key] or up[e.id]) or nil
		if e.max < 1 then e.blocked = "no stock"
		elseif e.up then e.blocked = "one up already"
		elseif not e.v then e.blocked = "vendor value unknown"
		elseif failed[e.key] then
			e.blocked = "refused this visit"
		elseif open and not e.deposit then
			e.blocked = "no deposit named"
		end
		if e.blocked then
			e.why = e.blocked
		elseif open and not e.commodity and not complete then
			e.checking, e.why = true, "reading listings"
		elseif not asking[e.key] and e.priceState == "checking" then
			e.checking, e.why = true, "checking"
		elseif not asking[e.key] and e.priceState == "failed" then
			e.failed, e.why = true, "no answer"
		elseif not each then
			e.why, e.unpriced = "no price", true
		elseif not e.worth or e.verdict ~= "auction" and not asking[e.key] then
			e.why, e.whyLines = whyNot(e)
		else
			e.post = true
		end
	end
	for _, e in ipairs(plan) do
		if marks[e.key] == "hold" and e.post then
			e.post, e.why, e.held = false, "held by you", true
		elseif marks[e.key] == "post" and not e.post and not e.blocked and not e.checking and not e.failed and not e.unpriced then
			e.post, e.why = true, nil
		end
	end
	table.sort(plan, function(a, b)
		if a.post ~= b.post then return a.post == true end
		if a.worth ~= b.worth then return a.worth == true end
		local va, vb = (asking[a.key] or a.p or 0) * a.q, (asking[b.key] or b.p or 0) * b.q
		if va ~= vb then return va > vb end
		return (a.name or a.key) < (b.name or b.key)
	end)
	return plan
end

function WC.AuctionCanPost(e)
	if not e then return false, "Gone" end
	if e.blocked then return false, "Not taken" end
	if e.checking then return false, "Checking" end
	if e.failed then return false, "No answer" end
	-- what the plan holds back is never posted by one press: put it back first (the player's mark),
	-- then it posts as any other (the Auction critique, 2026-12-04: the end of the list handed cross
	-- to a kept item as "Post anyway")
	if not e.post then return false, e.unpriced and "No price" or "Held" end
	local each = asking[e.key] or e.p
	local ok, why, identity = WC.Trade.CanPost(e.link, e.q, each, e.length, bids[e.key])
	if not ok then return false, why end
	e.identity = identity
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
	-- quiet: the page it is pressed on says each state of the post itself (WC.Trade.Posting)
	WC.Trade.Post(e.link, e.q, each, e.length, true, bid, nil, e.identity)
end

-- the player's terms, on the settings page
local function rule() return WC.Market.Rule() end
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
