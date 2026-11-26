-- Auctioning the bags. WC.AuctionPlan() is the one list: every unbound item
-- with a scanned price, one entry a kind, whether it posts and, when not, why.
-- An item posts when the bags' verdict is auction (WC.BagsEval.Verdict: never
-- junk, keep, an upgrade, or held for a quest in the log) and it passes
-- WC.BagsEval.Worth; at the house, one whose deposit it will not name stays.
-- WCAuctionPost(key) posts one kind (nil: the plan's first worth posting), one
-- a press: PostItem/PostCommodity need a hardware press, so its callers are a
-- /run macro the player presses and the Auction tab's secure Post button (the
-- item the player is looking at, advised or not). Only what the house cannot
-- take (blocked) is refused. Posted at the scanned price (the price
-- capability), for the length WC.AuctionLength picks.
--
-- A kind is one exact version (price.kind: gear of another suffix is another
-- kind, at its own price). An item that is not a commodity is listed once a
-- kind: never a copy while one is posted this visit or among the player's
-- auctions the house has shown, so the copies do not undercut each other.
--
-- One post at a time: the house answers each (created, or an error), and a
-- press before the answer would be dropped by its throttle, so it waits. What
-- is said is the house's answer, never the request.

local E = WC.BagsEval
local open = false
local pending -- { at, key, id, link, q, p, length, deposit, commodity } while the house has not answered
local failed = {} -- kind -> true: refused this visit, passed over
local posted = {} -- kind -> true: a non-commodity listed this visit

local function money(c) return C_CurrencyInfo.GetCoinTextureString(math.max(0, math.floor(c))) end
WC.AuctionMoney = money

local events = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_AUCTION_CREATED",
	"AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_POST_ERROR" }) do
	events:RegisterEvent(e)
end
events:SetScript("OnEvent", function(_, event, auctionID)
	if event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then
		open = event == "AUCTION_HOUSE_SHOW"
		E.house = open and WC.House.Here() or nil
		pending = nil
		wipe(failed)
		wipe(posted)
		WC.Send("AUCTION_PLAN_CHANGED")
		return
	end
	local post = pending
	if not post then return end
	pending = nil
	if event == "AUCTION_HOUSE_AUCTION_CREATED" then
		if not post.commodity then posted[post.key] = true end
		WC.Send("AUCTION_POSTED", auctionID, post.id, post.length)
		WC.Say(("Posted %s x%d at %s each for %s (deposit %s)."):format(post.link, post.q, money(post.p),
			WC.AuctionLength.Names()[post.length], money(post.deposit)))
	else
		failed[post.key] = true
		WC.Say(("The auction house refused %s; skipped."):format(post.link))
	end
	WC.Send("AUCTION_PLAN_CHANGED")
end)

-- non-commodities already up: this visit's posts and the player's active
-- auctions as the house last sent them (it does when its Auctions tab opens);
-- one whose link the house has not sent yet holds back every version, by item ID
local function listed(price)
	local up = CopyTable(posted)
	if not open then return up end
	local ok, n = pcall(C_AuctionHouse.GetNumOwnedAuctions)
	for k = 1, ok and n or 0 do
		local got, a = pcall(C_AuctionHouse.GetOwnedAuctionInfo, k)
		if got and a and a.status == Enum.AuctionStatus.Active then
			up[a.itemLink and price.kind(a.itemLink) or a.itemKey.itemID] = true
		end
	end
	return up
end

-- why an item whose verdict is not auction stays
local function whyNot(verdict, reason, p, v)
	if reason == "your choice" then return "you marked it " .. (E.TITLE[verdict] or verdict):lower() end
	if reason == "junk" then return "grey junk" end
	if verdict == "equip" then return "an upgrade for you" end
	if reason == "a tool or your hearthstone" or reason == "for a quest in your log" then return reason end
	return ("nets %s; a vendor pays %s"):format(money(p * (1 - E.Cut())), money(v))
end

-- the plan: the posts first, then what stays though its price passes the
-- rule (worth), then the rest, each group by value: { key (the kind), id, link, name, bag, slot, q
-- (what one post lists), copies, p, v (each), commodity, length, lengthWhy (nil
-- at the settings page's), deposit (the whole post's, at the house; else nil),
-- post (advised), why (when not), blocked (why the house cannot take it now),
-- worth (the rule passes) }
function WC.AuctionPlan()
	local price = WC.Use("price")
	if not (price and WC.Has("price", "auction")) then return {}, "No auction prices: Auctionator is needed, with a scan." end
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
				else
					local p = key and price.auction(info.hyperlink)
					if p then
						local got, status = false, nil
						if open then got, status = pcall(C_AuctionHouse.GetItemCommodityStatus, loc) end
						e = { key = key, id = info.itemID, link = info.hyperlink, name = info.itemName, bag = bag, slot = slot,
							q = info.stackCount, copies = 1, p = math.floor(p), v = price.vendor(info.itemID) or 0,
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
		if open and e.commodity then
			local ok, n = pcall(C_AuctionHouse.GetAvailablePostCount, loc)
			if ok and n then e.q = n end
		end
		local function depositFor(length)
			local ok, d
			if e.commodity then ok, d = pcall(C_AuctionHouse.CalculateCommodityDeposit, e.id, length, e.q)
			else ok, d = pcall(C_AuctionHouse.CalculateItemDeposit, loc, length, e.q) end
			return ok and d or nil
		end
		e.length, e.lengthWhy = WC.AuctionLength.For(e, open and depositFor or nil)
		if open then e.deposit = depositFor(e.length) end
		e.worth = E.Worth(e.p, e.v, e.q)
		if failed[e.key] then
			e.blocked = "the house refused it this visit"
		elseif not e.commodity and (up[e.key] or up[e.id]) then
			e.blocked = "one is already listed"
		elseif open and not e.deposit then
			e.blocked = "the house names no deposit for it"
		end
		if e.blocked then
			e.why = e.blocked
		elseif verdict ~= "auction" or not e.worth then
			e.why = whyNot(verdict, reason, e.p, e.v)
		else
			e.post = true
		end
	end
	table.sort(plan, function(a, b)
		if a.post ~= b.post then return a.post == true end
		if a.worth ~= b.worth then return a.worth == true end
		return a.p * a.q > b.p * b.q
	end)
	return plan
end

function WCAuctionPost(key)
	if not open then return WC.Say("Open the auction house first.") end
	if pending and GetTime() - pending.at > 5 then
		WC.Say(("No answer for %s; check your auctions."):format(pending.link))
		pending = nil
	end
	if pending then return WC.Say(("Still posting %s: press again in a moment."):format(pending.link)) end
	local plan, why = WC.AuctionPlan()
	if why then return WC.Say(why) end
	local e
	for _, x in ipairs(plan) do
		if key == nil and x.post or key ~= nil and x.key == key then e = x break end
	end
	if not e then return WC.Say(key == nil and "Nothing left worth posting." or "That item is no longer in your bags.") end
	if e.blocked then return WC.Say(("%s: %s."):format(e.link, e.blocked)) end
	local loc = ItemLocation:CreateFromBagAndSlot(e.bag, e.slot)
	local warn
	if e.commodity then
		warn = C_AuctionHouse.PostCommodity(loc, e.length, e.q, e.p)
	else
		-- the buyout is per unit (Blizzard's total: quantity * buyout)
		warn = C_AuctionHouse.PostItem(loc, e.length, e.q, nil, e.p)
	end
	if warn then
		failed[e.key] = true
		WC.Send("AUCTION_PLAN_CHANGED")
		return WC.Say(("%s needs the game's price warning confirmed: post it by hand."):format(e.link))
	end
	pending = { at = GetTime(), key = e.key, id = e.id, link = e.link, q = e.q, p = e.p, length = e.length,
		deposit = e.deposit, commodity = e.commodity }
end

-- the player's terms, on the settings page
local function rule() return E.Rule() end
local function changed() WC.Send("AUCTION_PLAN_CHANGED") end
local lengths = WC.AuctionLength.Names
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
