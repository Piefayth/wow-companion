-- Shared WC.Pages provider for Counter ("counter", "counter:sell[:<key>]", "counter:buy[:<id>]",
-- "counter:posts", "counter:bids", "counter:inbox", "counter:send"):
-- renders Counter's live data (active/sold auctions, bids, bag sell plan, wanted/buy market view,
-- mailbox letters) in the shared page language with onward links to items, price charts and errands.
-- Dev-load safe.
if not (WC.Pages and WC.Pages.Register) then return end

local S = WC.Style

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
	local listings = WC.Trade and WC.Trade.Listings and WC.Trade.Listings() or {}
	local up, sold = 0, 0
	for _, a in ipairs(listings) do
		if a.status == "active" then up = up + 1 elseif a.status == "sold" then sold = sold + 1 end
	end
	local postsRight = (up > 0 or sold > 0) and (sold > 0 and ("%d up, %d sold"):format(up, sold) or ("%d up"):format(up)) or "none"
	local bids = WC.Trade and WC.Trade.Bids and WC.Trade.Bids() or {}
	local letters = WC.Mail and WC.Mail.Letters and WC.Mail.Letters() or {}
	local items = {
		{ kind = "door", key = "c:sell", label = "AT THE HOUSE", name = "Sell",
			detail = ah and "Post bag items" or "At the auction house", to = "counter:sell" },
		{ kind = "door", key = "c:posts", name = "Posts", right = postsRight, to = "counter:posts" },
		{ kind = "door", key = "c:bids", name = "Bids", right = #bids > 0 and tostring(#bids) or "none", to = "counter:bids" },
		{ kind = "door", key = "c:buy", name = "Buy",
			detail = ah and "Browse and buy" or "At the auction house", to = "counter:buy" },
		{ kind = "door", key = "c:inbox", label = "AT THE MAILBOX", name = "Inbox",
			right = #letters > 0 and tostring(#letters) or "none", to = "counter:inbox" },
		{ kind = "door", key = "c:send", name = "Send",
			detail = mb and "Outgoing mail" or "At a mailbox", to = "counter:send" },
	}
	if WC.Pages.CanResolve("errands") then
		items[#items + 1] = { kind = "door", key = "c:errands", label = "ERRANDS", name = "Errands", to = "errands" }
	end
	local lines = {
		{ kind = "head", text = "COUNTER", value = GetMoney and S.Money(GetMoney()) or nil },
		{ text = "House", value = house() or "—" },
	}
	return { address = "counter", title = "Counter", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildPosts()
	local listings = WC.Trade and WC.Trade.Listings and WC.Trade.Listings() or {}
	local active, sold = {}, {}
	local upGold, soldGold = 0, 0
	for _, a in ipairs(listings) do
		if a.status == "active" then
			active[#active + 1] = a
			upGold = upGold + (a.each or 0) * (a.units or 1)
		elseif a.status == "sold" then
			sold[#sold + 1] = a
			soldGold = soldGold + (a.payout or ((a.each or 0) * (a.units or 1)))
		end
	end
	local lines = { { kind = "head", text = "POSTS" } }
	lines[#lines + 1] = { text = "Active", value = #active > 0 and ("%d (%s)"):format(#active, S.Money(upGold)) or "none" }
	if #sold > 0 then lines[#lines + 1] = { text = "Sold", value = ("%d (%s)"):format(#sold, S.Money(soldGold)) } end
	local items = {}
	for i, a in ipairs(active) do
		local id = tonumber(a.id)
		local row = {
			kind = id and "door" or "thing",
			key = "post:up:" .. i .. ":" .. tostring(id or ""),
			name = (id and WC.ItemName(id)) or ("Item " .. tostring(id or "")),
			detail = ("%s x%d"):format(S.Money(a.each or 0), a.units or 1),
			right = S.Money((a.each or 0) * (a.units or 1)),
			icon = itemIcon(id),
			to = id and ("item:" .. id) or nil,
		}
		if i == 1 then row.label = "UP" end
		items[#items + 1] = row
	end
	for i, a in ipairs(sold) do
		local id = tonumber(a.id)
		local row = {
			kind = id and "door" or "thing",
			key = "post:sold:" .. i .. ":" .. tostring(id or ""),
			name = (id and WC.ItemName(id)) or ("Item " .. tostring(id or "")),
			detail = ("x%d"):format(a.units or 1),
			right = S.Money(a.payout or ((a.each or 0) * (a.units or 1))),
			icon = itemIcon(id),
			to = id and ("item:" .. id) or nil,
		}
		if i == 1 then row.label = "SOLD" end
		items[#items + 1] = row
	end
	return { address = "counter:posts", title = "Posts", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildBids()
	local bids = WC.Trade and WC.Trade.Bids and WC.Trade.Bids() or {}
	local lines = { { kind = "head", text = "BIDS", value = #bids > 0 and tostring(#bids) or "none" } }
	local items = {}
	for i, b in ipairs(bids) do
		local id = tonumber(b.id)
		local row = {
			kind = id and "door" or "thing",
			key = "bid:" .. i .. ":" .. tostring(id or ""),
			name = (id and WC.ItemName(id)) or ("Item " .. tostring(id or "")),
			detail = b.outbid and "Outbid" or "Leading",
			right = b.bid and S.Money(b.bid) or "",
			icon = itemIcon(id),
			to = id and ("item:" .. id) or nil,
		}
		if i == 1 then row.label = "BIDS" end
		items[#items + 1] = row
	end
	return { address = "counter:bids", title = "Bids", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildSell(arg)
	local ah = atHouse()
	local lines = { { kind = "head", text = "SELL", value = ah and "At house" or "Away" } }
	local items = {}
	local targetId = tonumber(arg)
	if targetId then
		local name = WC.ItemName(targetId) or ("Item " .. targetId)
		local bags = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(targetId, false) or 0
		local mk = WC.Has("market", "item") and WC.Use("market")
		local m = mk and mk.item and mk.item(targetId)
		lines[#lines + 1] = { text = "In bags", value = S.Count(bags), icon = itemIcon(targetId) }
		if m and m.floor then lines[#lines + 1] = { text = "Auction floor", value = S.Money(m.floor) } end
		if m and m.normal then lines[#lines + 1] = { text = "Usual", value = S.Money(m.normal) } end
		items[#items + 1] = { kind = "door", key = "sell:item:" .. targetId, label = "RELATED", name = name, icon = itemIcon(targetId), to = "item:" .. targetId }
		items[#items + 1] = { kind = "door", key = "sell:chart:" .. targetId, name = "Price history", to = "chart:" .. targetId }
		return { address = "counter:sell:" .. targetId, title = "Sell " .. name, tab = "Counter", lines = lines, items = items, hasLive = true }
	end
	local plan = WC.AuctionPlan and WC.AuctionPlan() or {}
	local toPost, rest = {}, {}
	for _, e in ipairs(plan) do
		if e.post then toPost[#toPost + 1] = e else rest[#rest + 1] = e end
	end
	lines[#lines + 1] = { text = "Ready to post", value = #toPost > 0 and tostring(#toPost) or "none" }
	for i, e in ipairs(toPost) do
		local each = (WC.AuctionAsking and WC.AuctionAsking(e.key)) or e.p or 0
		local row = {
			kind = "door",
			key = "sell:post:" .. tostring(e.key or i),
			name = e.name or WC.ItemName(e.id) or ("Item " .. tostring(e.id)),
			detail = ("x%d"):format(e.q or 1),
			right = S.Money(each * (e.q or 1)),
			icon = itemIcon(e.id),
			to = e.id and ("item:" .. e.id) or nil,
		}
		if i == 1 then row.label = "TO POST" end
		items[#items + 1] = row
	end
	for i, e in ipairs(rest) do
		if i > 10 then break end
		local row = {
			kind = "door",
			key = "sell:hold:" .. tostring(e.key or i),
			name = e.name or WC.ItemName(e.id) or ("Item " .. tostring(e.id)),
			detail = e.why,
			icon = itemIcon(e.id),
			to = e.id and ("item:" .. e.id) or nil,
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
		local mk = WC.Has("market", "item") and WC.Use("market")
		local m = mk and mk.item and mk.item(targetId)
		local reads = mk and mk.history and mk.history(targetId) or {}
		local lines = { { kind = "head", text = "BUY", value = ah and "At house" or "Away" } }
		if m and m.floor then lines[#lines + 1] = { text = "Floor", value = S.Money(m.floor) } end
		if m and m.normal then lines[#lines + 1] = { text = "Usual", value = S.Money(m.normal) } end
		if m and m.listed then lines[#lines + 1] = { text = "Listed", value = S.Count(m.listed) } end
		local items = {
			{ kind = "door", key = "buy:item:" .. targetId, label = "RELATED", name = name, icon = itemIcon(targetId), to = "item:" .. targetId },
			{ kind = "door", key = "buy:chart:" .. targetId, name = "Price history", to = "chart:" .. targetId },
		}
		return {
			address = "counter:buy:" .. targetId,
			title = "Buy " .. name,
			tab = "Counter",
			chart = #reads > 0 and { reads = reads, line = m and m.normal or nil, span = 7 * 86400, words = "none" } or nil,
			lines = lines,
			items = items,
			hasLive = true,
		}
	end
	local wanted = WC.AuctionBuying and WC.AuctionBuying.wanted and WC.AuctionBuying.wanted() or {}
	local lines = {
		{ kind = "head", text = "BUY", value = ah and "At house" or "Away" },
		{ text = "Wanted by errands", value = #wanted > 0 and tostring(#wanted) or "none" },
	}
	local items = {}
	for i, w in ipairs(wanted) do
		local row = {
			kind = "door",
			key = "buy:want:" .. tostring(w.id or i),
			name = WC.ItemName(w.id) or ("Item " .. tostring(w.id)),
			right = w.units and ("x" .. S.Count(w.units)) or "",
			icon = itemIcon(w.id),
			to = w.id and ("counter:buy:" .. w.id) or nil,
		}
		if i == 1 then row.label = "WANTED" end
		items[#items + 1] = row
	end
	return { address = "counter:buy", title = "Buy", tab = "Counter", lines = lines, items = items, hasLive = true }
end

local function buildInbox()
	local letters, more, at = nil, 0, nil
	if WC.Mail and WC.Mail.Letters then letters, more, at = WC.Mail.Letters() end
	letters = letters or {}
	local lines = {
		{ kind = "head", text = at and "LAST CHECKED" or "INBOX", value = at and S.Ago(at) or nil },
	}
	if #letters == 0 then
		lines[#lines + 1] = { text = (WC.MailPlaces and WC.MailPlaces.inbox and WC.MailPlaces.inbox.summary and WC.MailPlaces.inbox.summary()) or "No mail", kind = "dim" }
	elseif (more or 0) > 0 then
		lines[#lines + 1] = { text = "Loaded", value = ("%d of %d"):format(#letters, #letters + more) }
	end
	local items = {}
	for i, m in ipairs(letters) do
		if i > 20 then break end
		local att = m.items and m.items[1]
		local id = att and tonumber(att.id)
		local right = (m.money and m.money > 0) and S.Money(m.money) or (att and ("x" .. S.Count(att.n or 1)) or "")
		local row = {
			kind = id and "door" or nil,
			key = "mail:" .. i,
			name = (m.subject and m.subject ~= "") and m.subject or "(No subject)",
			detail = m.sender,
			right = right,
			to = id and ("item:" .. id) or nil,
		}
		if i == 1 then row.label = "LETTERS" end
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
