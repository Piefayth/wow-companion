-- Shared WC.Pages provider for Counter ("counter", "counter:sell[:<key>]", "counter:buy[:<id>]",
-- "counter:posts", "counter:bids", "counter:inbox", "counter:send"):
-- renders Counter's live data (active/sold auctions, bids, bag sell plan, bought this visit and an item's
-- market view, mailbox letters) in the shared page language with onward links to items and price charts.
-- Dev-load safe.
if not (WC.Pages and WC.Pages.Register) then return end

local S, B = WC.Style, WC.AuctionBuy

local function house()
	return (WC.Market and ((WC.Market.Open and WC.Market.Open()) or (WC.Market.Home and WC.Market.Home()))) or nil
end

local function itemIcon(id)
	return id and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id) or nil
end

local function atHouse()
	return WC.Market and WC.Market.Open and WC.Market.Open() ~= nil or false
end

local function atMailbox()
	return WC.Mail and WC.Mail.Open and WC.Mail.Open() == true or false
end

local function buildFront()
	local ah = atHouse()
	local mb = atMailbox()
	local postsRight = B.PostSummary(house())
	local bids = B.Bids(house())
	local items = {
		{ kind = "door", key = "c:sell", label = "AT THE HOUSE", name = "Sell",
			detail = ah and "Post bag items" or "At the auction house", dest = WC.Row.To("counter:sell") },
		{ kind = "door", key = "c:posts", name = "Posts", right = postsRight, dest = WC.Row.To("counter:posts") },
		{ kind = "door", key = "c:bids", name = "Bids", right = bids.status or S.Count(bids.count), dest = WC.Row.To("counter:bids") },
		{ kind = "door", key = "c:buy", name = "Buy",
			detail = ah and "Browse and buy" or "At the auction house", dest = WC.Row.To("counter:buy") },
		{ kind = "door", key = "c:inbox", label = "AT THE MAILBOX", name = "Inbox",
			detail = WC.MailPlaces.inbox.summary(), dest = WC.Row.To("counter:inbox") },
		{ kind = "door", key = "c:send", name = "Send",
			detail = mb and "Outgoing mail" or "At a mailbox", dest = WC.Row.To("counter:send") },
	}
	local lines = {
		{ kind = "head", text = "COUNTER", value = GetMoney and S.Money(GetMoney()) or nil },
		{ text = "House", value = house() or "—" },
	}
	return { address = "counter", title = "Counter", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildPosts()
	local active, sold, status, asking, expected, read = B.Posts(house())
	local lines, items = {}, {}
	if status then
		lines[1] = { text = status, kind = "dim" }
	else
		if read and not atHouse() then lines[1] = { text = "Last checked", value = S.Ago(read.at) } end
		lines[#lines + 1] = { text = "Active", value = #active > 0 and S.Money(asking) or "None" }
		if #sold > 0 then lines[#lines + 1] = { text = "Expected payout", value = S.Money(expected) } end
	end
	for _, run in ipairs({ active, sold }) do
		for i, a in ipairs(run) do
			local detail
			if a.expected then
				detail = S.Money(a.total) .. " gross"
				if a.each then detail = detail .. " · " .. S.Money(a.each) .. " each" end
			else
				local depth, note = WC.AuctionBuying.PostDepth(a, true)
				detail = S.Money(a.each) .. " each · Cheaper: " .. depth .. (note and (" · " .. note) or "")
			end
			items[#items + 1] = { kind = "door", key = a.status .. ":" .. a.auction .. ":" .. i,
				label = i == 1 and (a.expected and "SOLD" or "ACTIVE") or nil,
				name = WC.ItemName(a.link or a.id) .. " x" .. a.units, detail = detail,
				right = S.Money(a.expected or a.total), icon = itemIcon(a.id), dest = WC.Row.To(a.link or "item:" .. a.id) }
		end
	end
	return { address = "counter:posts", title = "Posts", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildBids()
	local bids = B.Bids(house())
	local lines = { { kind = "head", text = "BIDS", value = bids.status or S.Count(bids.count) } }
	if bids.at then lines[2] = { text = "Last checked", value = S.Ago(bids.at) } end
	local items = {}
	for k, run in ipairs(bids.runs) do
		for i, b in ipairs(run) do
			items[#items + 1] = { kind = "door", key = "bid:" .. b.auctionID, label = i == 1 and B.BID_LABEL[k] or nil,
				name = WC.ItemName(b.link or b.id), right = b.bid and S.Money(b.bid) or S.UNKNOWN,
				icon = itemIcon(b.id), dest = WC.Row.To(b.link or "item:" .. b.id) }
		end
	end
	return { address = "counter:bids", title = "Bids", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function marketFacts(lines, id)
	local mk = WC.Has("market", "lines") and WC.Use("market")
	if not mk then
		lines[#lines + 1] = { text = "Market unavailable", kind = "dim" }
		return
	end
	for _, row in ipairs(mk.lines(id, house())) do lines[#lines + 1] = row end
	return mk
end

local function buildSell(arg)
	local ah = atHouse()
	local lines = { { kind = "head", text = "SELL", value = ah and "At house" or "Away" } }
	local items = {}
	local targetId = tonumber(arg)
	if targetId then
		local name = WC.ItemName(targetId) or ("Item " .. targetId)
		local bags = WC.LiveValue.Holdings(targetId).bags.count
		lines[#lines + 1] = { text = "In bags", value = bags and S.Count(bags) or S.UNKNOWN, icon = itemIcon(targetId) }
		marketFacts(lines, targetId)
		items[#items + 1] = { kind = "door", key = "sell:item:" .. targetId, label = "RELATED", name = name, icon = itemIcon(targetId), dest = WC.Row.To("item:" .. targetId) }
		items[#items + 1] = { kind = "door", key = "sell:chart:" .. targetId, name = "Price history", dest = WC.Row.To("chart:" .. targetId) }
		return { address = "counter:sell:" .. targetId, title = "Sell " .. name, tab = "Counter", lines = lines, items = items, hasLive = true }
	end
	local plan = WC.AuctionPlan and WC.AuctionPlan() or {}
	local toPost, rest = {}, {}
	for _, e in ipairs(plan) do
		if e.post then toPost[#toPost + 1] = e else rest[#rest + 1] = e end
	end
	lines[#lines + 1] = { text = "Ready to post", value = #toPost > 0 and tostring(#toPost) or "none" }
	for i, e in ipairs(toPost) do
		local each = (WC.AuctionAsking and WC.AuctionAsking(e.key)) or e.p
		local row = {
			kind = "door",
			key = "sell:post:" .. tostring(e.key or i),
			name = e.name or WC.ItemName(e.id) or ("Item " .. tostring(e.id)),
			detail = e.q and ("x%d"):format(e.q),
			right = each and e.q and S.Money(each * e.q) or S.UNKNOWN,
			icon = itemIcon(e.id),
			dest = WC.Row.To(e.id and ("item:" .. e.id) or nil),
		}
		if i == 1 then row.label = "TO POST" end
		items[#items + 1] = row
	end
	for i, e in ipairs(rest) do
		local row = {
			kind = "door",
			key = "sell:hold:" .. tostring(e.key or i),
			name = e.name or WC.ItemName(e.id) or ("Item " .. tostring(e.id)),
			detail = e.why,
			icon = itemIcon(e.id),
			dest = WC.Row.To(e.id and ("item:" .. e.id) or nil),
		}
		if i == 1 then row.label = "NOT TO POST" end
		items[#items + 1] = row
	end
	return { address = "counter:sell", title = "Sell", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildBuy(arg)
	local ah = atHouse()
	local targetId = tonumber(arg)
	if targetId then
		local name = WC.ItemName(targetId) or ("Item " .. targetId)
		local lines = { { kind = "head", text = "BUY", value = ah and "At house" or "Away" } }
		local mk = marketFacts(lines, targetId)
		local reads = mk and mk.history and mk.history(targetId, house()) or {}
		local items = {
			{ kind = "door", key = "buy:item:" .. targetId, label = "RELATED", name = name, icon = itemIcon(targetId), dest = WC.Row.To("item:" .. targetId) },
			{ kind = "door", key = "buy:chart:" .. targetId, name = "Price history", dest = WC.Row.To("chart:" .. targetId) },
		}
		return {
			address = "counter:buy:" .. targetId,
			title = "Buy " .. name,
			tab = "Counter",
			chart = #reads > 0 and { reads = reads, span = 7 * 86400, words = "none" } or nil,
			lines = lines,
			items = items,
			hasLive = true,
		}
	end
	local bought = WC.AuctionBuying and WC.AuctionBuying.boughtThisVisit and WC.AuctionBuying.boughtThisVisit() or {}
	local lines = {
		{ kind = "head", text = "BUY", value = ah and "At house" or "Away" },
		{ text = "Bought this visit", value = #bought > 0 and tostring(#bought) or "none" },
	}
	local items = {}
	for i, t in ipairs(bought) do
		local row = {
			kind = "door",
			key = "buy:bought:" .. i,
			name = WC.ItemName(t.id) or ("Item " .. tostring(t.id)),
			right = t.total and S.Money(t.total) or S.UNKNOWN,
			icon = itemIcon(t.id),
			dest = WC.Row.To("counter:buy:" .. t.id),
		}
		if i == 1 then row.label = "BOUGHT THIS VISIT" end
		items[#items + 1] = row
	end
	return { address = "counter:buy", title = "Buy", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildInbox()
	local letters, _, at = WC.Mail.Letters()
	local lines = { { kind = "lead", text = WC.MailPlaces.inbox.summary() } }
	local items = {}
	for i, m in ipairs(letters or {}) do
		local right = m.money and m.money > 0 and S.Money(m.money) or m.attached and (S.Count(m.attached) .. " attached") or ""
		local row = {
			kind = "thing",
			key = "mail:" .. i,
			name = (m.subject and m.subject ~= "") and m.subject or "(No subject)",
			detail = m.sender,
			right = right,
		}
		if i == 1 then row.label = at and "LAST CHECKED" or "LETTERS" end
		items[#items + 1] = row
	end
	return { address = "counter:inbox", title = "Inbox", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildSend()
	local mb = atMailbox()
	local lines = {
		{ kind = "head", text = "SEND", value = mb and "At mailbox" or "Away" },
		{ text = "Mailbox", value = mb and "Open" or "At a mailbox", kind = mb and "good" or "dim" },
	}
	return { address = "counter:send", title = "Send", tab = "Counter", lines = lines, items = {}, hasLive = true }
end

WC.Pages.Register("counter", {
	tab = "Counter",
	build = function(parsed)
		if parsed.kind == "front" then return buildFront() end
		if parsed.kind == "posts" then return buildPosts() end
		if parsed.kind == "bids" then return buildBids() end
		if parsed.kind == "sell" then return buildSell(parsed.arg) end
		if parsed.kind == "buy" then return buildBuy(parsed.arg) end
		if parsed.kind == "inbox" then return buildInbox() end
		if parsed.kind == "send" then return buildSend() end
		return nil
	end,
	canTab = function(parsed)
		if not WC.Companion then return false end
		if parsed.kind == "sell" and parsed.arg then
			return WC.Companion.CanOpen and WC.Companion.CanOpen("selling", parsed.arg) or WC.Companion.ShowTab ~= nil
		end
		if parsed.kind == "buy" and tonumber(parsed.arg) then
			return WC.Companion.CanOpen and WC.Companion.CanOpen("buy", tonumber(parsed.arg)) or WC.Companion.ShowTab ~= nil
		end
		return (WC.Companion.CanOpen and WC.Companion.CanOpen("counter", parsed)) or WC.Companion.ShowTab ~= nil
	end,
	openTab = function(parsed, from)
		if not WC.Companion then return false end
		if parsed.kind == "sell" and WC.Companion.CanOpen and WC.Companion.CanOpen("selling", parsed.arg) then
			WC.Companion.Open("selling", parsed.arg, from)
			return true
		end
		if parsed.kind == "buy" and tonumber(parsed.arg) and WC.Companion.CanOpen and WC.Companion.CanOpen("buy", tonumber(parsed.arg)) then
			WC.Companion.Open("buy", tonumber(parsed.arg), from)
			return true
		end
		if WC.Companion.CanOpen and WC.Companion.CanOpen("counter", parsed) then
			WC.Companion.Open("counter", parsed, from)
			return true
		end
		if WC.Companion.ShowTab then WC.Companion.ShowTab("Counter"); return true end
		return false
	end,
})
