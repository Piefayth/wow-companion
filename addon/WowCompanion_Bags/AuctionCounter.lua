-- The Counter tab, the place of every service (player/research/window-information-design-2026-12-04.md,
-- section 3; the player, 2026-12-06: "no Mail tab"): a counter, then a conveyor. Its front is doors in
-- the order a visit goes, each with the count that says whether it needs opening: AT THE HOUSE Scan,
-- Sell, Posts, Bids, Buy; AT THE MAILBOX Inbox and Send (MailPlaces.lua); Errands. Doors that open
-- to read (Sell, Posts, Bids, Buy, Inbox) stay normal and usable stops even when their service is
-- away; doors that can do nothing (Scan away/cooling down, Send away from a mailbox, Errands when
-- none are open) are dim and skipped, never hidden, so the list keeps its shape. Every action row
-- that presses asks its press's own question whether it can act now (WC.AuctionCanPost,
-- WC.Trade.CanCancel, WC.Market.CanScan, WC.Errands.CanPress) and is given the answer's word when it
-- cannot (ToolPage's cant: dim and skipped unless the row still opens a place to read); never a
-- check of its own. Away the same page answers "is it worth going", every number with its age. Sell is the conveyor: the rows to post, cross posts the row (the player's press, the one
-- post path: WCAuctionPost, Trade.lua's WCAHPost), left and right move its price along the ladder of
-- the other sellers (AuctionBuy.lua's AskPlaces), square holds a row back or puts it back, and beside
-- the rows the reason for the price: the chart with the asking price through it, the ladder, how many
-- are ahead and how long they take to leave, the deposit and what the post pays. A gear version the
-- read lists none of says "none up" on its row. Posts is the player's
-- auctions with cancel (its cost said first), the item of the listing beside the rows looked at live as
-- Sell's row's is (its exact version; square asks again); Buy is AuctionBuying.lua;
-- Errands, last, the open errands done at the house (a buy, a post, a scan), each its own press and
-- its state or why it failed. Every place is on the tab's
-- stack (WC.ToolPage), so the trail says where, circle says where it goes, and the cursor is the one
-- every press reads. Every row that is an item carries it (ToolPage's tip): lit or hovered, the item as
-- the game shows it under the panel's facts, a listing's own link where the house gave one. A row's Sell page (triangle on Sell's row; cross on one the reads have no
-- price for) is the post's own values, each a row: the price (stepped along the sellers, or set
-- coin by coin in its money field), how many, how
-- long, then the post; a post's states (reading the house, posting, the house's warning, its
-- refusal) are said on the row, never in chat.
-- Sell's rows are every unbound item the house takes, one the reads have no price for under NO PRICE;
-- square holds a row back and a held row's cross only puts it back (WC.AuctionMark). The money field
-- (Style.MoneyField) is gold, silver and copper side by side in the row, the d-pad the row's own until
-- circle (tool:Edit): left and right the coin, up and down one fewer or more, cross types its number;
-- never three rows for one value. A post's press is a quiet one (WC.Trade.Posting, Posted,
-- PostRefusal): its own word and the wait light while what it began is out (Reading while the house's
-- listings of the cursor's row are asked, Posting), House warns (cross posts anyway), No answer (cross
-- asks again). Controller holds wait on the house's throttle; mouse transaction controls commit on a
-- deliberate click beside the terms. Clicking a stock row or selecting an active post never commits.
local B = WC.AuctionBuy
local X = WC.AuctionBuying
local ago = X.ago
local function T() return WC.Trade end
local function Mk() return WC.Market end
local function money(c) return WC.AuctionMoney(c or 0) end
local function open() return Mk().Open() ~= nil end
-- every place's header says the player's gold, as Blizzard's window always shows it: the band's
-- state, the place's own word before it
local function gold() return money(GetMoney()) end
local function house() return Mk().Open() or Mk().Home() end
local itemName, WAIT = X.itemName, X.WAIT
local tool
local MINE = WC.Style.GOLD -- the player's own auction on a ladder: gold, never a colour box
-- the doors' pictures are all icon art (Style.IconKind: a set never mixes pictures and glyphs)
local SELLING_ICON, COLLECT_ICON = [[Interface\Icons\INV_Misc_Coin_01]], [[Interface\Icons\INV_Letter_15]]
-- a house by its faction's banner, the band's (the word "Horde" was the band's longest)
local HOUSE_ICON = { Horde = [[Interface\Icons\INV_BannerPVP_01]], Alliance = [[Interface\Icons\INV_BannerPVP_02]],
	Neutral = [[Interface\Icons\INV_Misc_Coin_02]] }

-- a link's version (Market.Version, the one definition: its bonus IDs, "" with none); nil with no link
local function versionOf(link) return link and Mk().Version(link) or nil end
-- the ladder of one item as the house was last seen: a live look in the last minute, else the read;
-- and how many units are up with no buyout (bid only). version (a gear version's bonuses, "" the
-- plain one): that version's alone (its price is that version's: other versions' rungs beside it
-- read as its competition, the player, 2026-12-06)
-- as: a version's own look (Sell's: T.As of its bag item's key), read before the item's
local function ladder(id, version, as)
	local l = open() and (as and T().Fresh(as, 60) or T().Fresh(id, 60))
	if l then
		local bids = 0
		for _, b in ipairs(l.bids or {}) do bids = bids + b.units end
		local rows = l.rows
		if version then
			rows = {}
			for _, r in ipairs(l.rows) do
				if (r.link and Mk().Version(r.link) or "") == version then rows[#rows + 1] = r end
			end
		end
		return B.FromLook(rows), "live", bids
	end
	local scan = Mk().Latest(house())
	return B.FromScan(scan and scan.items[id], nil, version), ago(scan and scan.taken), B.BidOnly(scan and scan.items[id])
end
local function band(id)
	local e = Mk().Evidence(house(), id)
	if not e then return nil end
	local lo, hi = e.normal, e.sold or e.normal
	if lo and hi and lo > hi then lo, hi = hi, lo end
	return lo, hi, e
end

-- the chart and the ladder beside a row: the reason for its price
-- bare: the ladder alone (a page that sets the post: no heading, nothing worked out from it)
local function reason(id, asking, lines, bare, version, as)
	local reads = {}
	for _, r in ipairs(Mk().Series(house(), id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
	tool:ShowChart(#reads > 0)
	if #reads > 0 then
		tool.chart:Plot(reads, asking, nil, 14 * 86400, time(), false)
	end
	local rungs, age, bidOnly = ladder(id, version, as)
	if not bare then lines[#lines + 1] = { text = "ON THE HOUSE", value = age, kind = "head" } end
	-- six rungs where the panel has the lines for them and the facts under them (its label, yours,
	-- up to six facts); in a lower panel the far rungs go first, never the facts
	local RUNGS = math.max(1, math.min(6, tool:LinesFit() - 8))
	local most = 1
	for i = 1, math.min(RUNGS, #rungs) do most = math.max(most, rungs[i].units) end
	local shown, placed = 0, false
	local function yoursLine() return { text = money(asking), count = "yours", lit = true, mark = MINE } end
	for _, r in ipairs(rungs) do
		if shown >= RUNGS then break end
		if asking and not placed and asking <= r.each then
			lines[#lines + 1] = yoursLine()
			placed, shown = true, shown + 1
		end
		lines[#lines + 1] = { text = money(r.each), count = "x" .. WC.Style.Count(r.units),
			bar = r.units / most, mark = r.mine and MINE or nil }
		shown = shown + 1
	end
	if asking and not placed then lines[#lines + 1] = yoursLine() end
	if #rungs == 0 then lines[#lines + 1] = { text = "None up", kind = "dim" } end
	if bidOnly > 0 then lines[#lines + 1] = { text = "Bid only", count = "x" .. WC.Style.Count(bidOnly) } end
	if asking and not bare then
		local ahead = B.Ahead(rungs, asking)
		local _, _, e = band(id)
		local perDay = e and e.perDay or 0
		lines[#lines + 1] = { text = "Ahead", value = WC.Style.Count(ahead) }
		if perDay > 0 then
			lines[#lines + 1] = { text = "Leaving a day", value = WC.Style.Count(perDay) }
			local hours = math.max(1, math.floor(ahead / perDay * 24 + 0.5))
			lines[#lines + 1] = { text = "Wait", value = hours < 24 and ("%d h"):format(hours) or ("%d d"):format(math.floor(ahead / perDay + 0.5)) }
		end
	end
	return lines
end

-- The house's listings of the item the cursor reads (Sell's row, a listing of yours), asked by both
-- pages here: at the house, its look aged past fresh (T.Fresh), and no look of ours out (one at a time:
-- looks sent together lose answers, Trade.lua); one that read nothing this visit (T.LookFailed) only
-- when the player asks again (again: square's Refresh). The page draws again as it is asked (Sell's row,
-- Posts' band say reading) and as it answers.
-- key: the exact version's item key, the look kept as T.As(key); nil, the item's.
local function wantLook(id, key, as, again)
	if not open() or T().Looking() or (not again and (T().Fresh(as) or T().LookFailed(as))) then return end
	T().Look(id, function()
		if tool then tool:Later() end
	end, key)
	if tool then tool:Later() end
end

-- Sell ---------------------------------------------------------------------------------------
-- a kind's look: its bag item's exact item key (the house's buy search of that version: Blizzard's Sell
-- tab's sell search is never answered on Forever), kept as T.As(key); away, none
local function lookOf(e)
	if not (open() and e.bag and e.slot) then return nil, e.id end
	return T().LookKey(e.id, ItemLocation:CreateFromBagAndSlot(e.bag, e.slot))
end
local function wantSell(e, again)
	local key, as = lookOf(e)
	wantLook(e.id, key, as, again)
end
-- where a kind's post stands, said on the page it is pressed on (never in chat: the press is a
-- quiet one) -> words (the press's, while a press would do something now), state (its row's own
-- word), wait (what the row began is out: its post, the read of its listings), cant (why a press
-- cannot act now: the press's own question, WC.AuctionCanPost).
-- Only the row under the cursor asks the house for its listings (a list of rows each asking would
-- send a search a row as it opened), and never again by itself once a look read nothing (No answer:
-- Refresh, or the press, asks again).
-- a kind's own post out, in its row's word; nil when it is not
local function postingWords(e)
	local p = T().Posting()
	if p and p.link == e.link and p.state ~= "warned" then
		return p.total and ("Posting %d of %d"):format(p.made or 0, p.total) or "Posting"
	end
end
local function postState(e, asking, chosen)
	local p = T().Posting()
	local posting = postingWords(e)
	if posting then return nil, posting, true end
	local _, as = lookOf(e)
	local unread = open() and not T().Fresh(as)
	if unread and not (p and p.link == e.link and p.state == "warned") then
		if chosen then wantSell(e) end
		if T().LookFailed(as) and not T().Looking(as) then return nil, "No answer" end
		return nil, "Reading", true
	end
	local can, why = WC.AuctionCanPost(e)
	if not can then return nil, nil, nil, why end
	local sum = money(asking * e.q)
	if p and p.link == e.link then return ("Post anyway for %s"):format(sum), "House warns" end
	return ("Post for %s"):format(sum)
end
local RETRY_LOOK = { words = "Retry listings", fn = function(row) wantSell(row.e, true) end }
local function postTerms(e, each)
	return table.concat({ e.key, e.q, each, e.length, WC.AuctionBid(e.key) or 0, e.deposit or 0 }, ":")
end
-- the house's last word on a kind's post, while it is news: a press that sent nothing, a post refused
local function postNews(e, lines)
	local r, last = T().PostRefusal(), T().Posted()
	if r and (r.item == e.link or r.item == e.id) and time() - r.at < 30 then
		lines[#lines + 1] = { text = r.text, kind = "bad" }
	elseif last and last.link == e.link and last.how == "failed" and last.said and time() - (last.ended or 0) < 60 then
		lines[#lines + 1] = { text = last.said, kind = "bad" }
	end
end
-- Other versions with a buyout in the last scan, cheapest first. Never use their prices as the
-- item's own asking price unless the player explicitly picks one.
-- Worked out once an item a read (Sell drew them at every draw: 2.5 to 5.7 ms, 2026-12-06), and a
-- version's name the game had not sent asked again as it arrives.
local versionsOf = { scan = nil }
local function otherVersions(e)
	local scan = Mk().Latest(house())
	if versionsOf.scan ~= scan then versionsOf = { scan = scan } end
	local key = e.link or e.id
	local got = versionsOf[key]
	if got == nil then
		local mine = e.link and Mk().Version(e.link)
		got = false
		if mine then
			local others = {}
			for _, v in ipairs(B.Versions(scan and scan.items[e.id])) do
				if v.bonus ~= mine then others[#others + 1] = v end
			end
			if #others > 0 then got = others end
		end
		versionsOf[key] = got
	end
	return got or nil
end
local versionName = X.VersionName
-- the reason beside a kind: the chart and the ladder with its price in them, what the post costs
-- and pays; nothing that only repeats them (the player, 2026-12-05: "I dare you not to spam every
-- panel with text")
local function sellPanel(t, e)
	local asking = WC.AuctionAsking(e.key) or e.p
	local lines = reason(e.id, (e.post or e.unpriced) and asking or nil, {}, true, versionOf(e.link), select(2, lookOf(e)))
	postNews(e, lines)
	for _, l in ipairs(e.whyLines or {}) do lines[#lines + 1] = l end
	if e.up then lines[#lines + 1] = { text = "One up already", kind = "dim" } end
	if e.deposit then lines[#lines + 1] = { text = "Deposit", value = money(e.deposit) } end
	if asking and (e.post or e.unpriced) then
		lines[#lines + 1] = { text = "You get", value = money(WC.House.Pays(asking * e.q, house())) }
	end
	t:Lines(lines)
end
local function planEntry(key)
	for _, e in ipairs(WC.AuctionPlan()) do
		if e.key == key then return e end
	end
end
-- the price a step from another (0: none yet) along the other sellers and the usual band
local function stepPrice(e, from, dir)
	local lo, hi = band(e.id)
	return B.AskStep(B.AskPlaces((ladder(e.id, versionOf(e.link), select(2, lookOf(e)))), lo, hi), from, dir)
end

-- One kind's Sell page: what its post is, each a row with its value (left and right change it; cross
-- on Price sets it coin by coin, on Quantity types its number), then the post itself. The page of a row whose cross
-- is taken (Sell's row posts): triangle there; and the only way to post what the reads have no
-- price for.
-- Pad browses comparisons as a level; mouse copies a price on the form itself.
local function versionsPlace(key)
	local place = { id = "versions:" .. key, title = "Other versions", empty = "None up", layout = "full", head = gold }
	function place.items(tool_)
		local e = planEntry(key)
		local rows = {}
		for _, v in ipairs(e and otherVersions(e) or {}) do
			local pick = function()
				WC.AuctionAsking(key, v.cheapest)
				tool_:Pop()
			end
			rows[#rows + 1] = { key = "version:" .. v.bonus, name = versionName(e.id, v.bonus), right = money(v.cheapest),
				detail = ("%s up"):format(WC.Style.Count(v.count)), inline = true, tip = B.VersionLink(e.id, v.bonus),
				mouseOpen = pick, press = { words = "Price", fn = pick } }
		end
		return rows
	end
	return place
end
-- The mouse sale is prepared on one item's page. Controls stay in the form as it scrolls.
-- The quote on mouse-down and the one at release must both be the one actually shown.
local mouseSale = {}
local playerPress = WC.Press
local function saleQuote(e, each, words)
	if not (words and each and e.link and open() and e.deposit ~= nil and T().Ready() and not InCombatLockdown()) then return end
	return table.concat({ house(), e.link, postTerms(e, each), words }, "|")
end
local function clearSale()
	for _, b in pairs(mouseSale) do b.down, b.item = nil, nil; b:Hide() end
end
local function saleControls(t)
	local place = t:Top()
	if not WC.Mouse() then return clearSale() end
	local function control(k)
		local b = mouseSale[k]
		if not b then
			b = WC.Style.Button(t.page.content)
			WC.MarkIgnored(b)
			b:HookScript("OnLeave", function(self) self.down = nil end)
			b:HookScript("OnHide", function(self) self.down = nil end)
			mouseSale[k] = b
		end
		return b
	end
	local function bind(k, it, i, label, fn, token)
		local b = control(k)
		if b.token ~= token or b.place ~= place then
			if b.down and k == "post" and b.place == place then place.notice = "Terms changed. Review the order." end
			b.down = nil
		end
		b.token, b.place, b.item = token, place, it
		b:SetLabel(label)
		b:SetEnabled(token ~= nil)
		b:ClearAllPoints()
		local top = t.list.tops[i]
		b:SetPoint("RIGHT", t.page.content, "TOPRIGHT", -8, top.y - top.h / 2)
		b:SetFrameLevel(t.page.content:GetFrameLevel() + 12)
		b:SetScript("OnMouseDown", function(self, button)
			self.down = button == "LeftButton" and self.token or nil
		end)
		b:SetScript("OnClick", function(self, button)
			local down = self.down
			self.down = nil
			if button == "LeftButton" and down and down == self.token and t:Top() == self.place and WC.Mouse()
				and t.page.scroll:IsVisible() and not InCombatLockdown() then fn(self, down) end
		end)
		b:Show()
	end
	local seen = {}
	for i, it in ipairs(t.items) do
		if it.key == "length" then
			seen.length = true
			bind("length", it, i, it.duration, function(button)
				MenuUtil.CreateContextMenu(button, function(_, menu)
					for j, text in ipairs(T().Lengths()) do
						menu:CreateRadio(text, function() return it.e.length == j end, function()
							if t:Top() == place then WC.AuctionLasts(it.e.key, j); t:Draw() end
						end)
					end
				end)
			end, place.id)
		elseif it.key == "ladder" then
			seen.ladderUp = true
			bind("ladderUp", it, i, "Higher", function()
				WC.AuctionAsking(it.e.key, it.hi)
				for j = 1, 3 do place.errors["price" .. j] = nil end
				place.notice = nil
				t:Draw()
			end, it.hi and (place.id .. ":hi:" .. it.hi) or nil)
			seen.ladderDown = true
			bind("ladderDown", it, i, "Lower", function()
				WC.AuctionAsking(it.e.key, it.lo)
				for j = 1, 3 do place.errors["price" .. j] = nil end
				place.notice = nil
				t:Draw()
			end, it.lo and (place.id .. ":lo:" .. it.lo) or nil)
			local up = mouseSale.ladderUp
			mouseSale.ladderDown:ClearAllPoints()
			mouseSale.ladderDown:SetPoint("RIGHT", up, "LEFT", -6, 0)
		elseif it.key == "refresh" then
			seen.refresh = true
			bind("refresh", it, i, "Refresh", function() wantSell(it.e, true); t:Draw() end, place.id)
		elseif it.key == "inclusion" then
			seen.inclusion = true
			local mark = it.e.post and "hold" or "post"
			bind("inclusion", it, i, it.e.post and "Hold back" or "Put back", function()
				WC.AuctionMark(it.e.key, mark); t:Draw()
			end, place.id .. mark)
		elseif it.key == "post" then
			seen.post = true
			bind("post", it, i, it.submit or "Post", function(_, down)
				if it.retry then wantSell(it.e, true); t:Draw(); return end
				local e = planEntry(it.e.key)
				local each = e and (WC.AuctionAsking(e.key) or e.p)
				local words = each and e.post and postState(e, each, false)
				if e and not next(place.errors) and (not place.units or tonumber(place.units) == e.q) and saleQuote(e, each, words) == down then
					place.sentLink, place.prior = e.link, T().Posted()
					playerPress("Post auction", WC.AuctionPost, e.key)
					place.notice, place.units = nil, nil
				else place.notice = "Terms changed. Review the order." end
				t:Draw()
			end, it.retry and "retry" or it.quote)
		end
	end
	for k, b in pairs(mouseSale) do if not seen[k] then b.down, b.item = nil, nil; b:Hide() end end
end
local function sellPlace(key)
	local place = { id = "sell:" .. key, title = WAIT, empty = "None left in your bags", head = gold }
	place.decorate, place.undecorate, place.errors = saleControls, clearSale, {}
	local function check(field, ok, reason)
		place.errors[field] = not ok and reason or nil
		place.notice = nil
		return ok
	end
	local function priceCheck(i, n, to)
		return check("price"..i, n and (i == 1 or n < 100) and to > 0 and to < 2^53, "Enter a positive unit price; silver and copper are 0-99.")
	end
	local coin, bidCoin = { 3 }, { 3 } -- the coin chosen while the price, the starting bid, is being set (X.MoneyRow's)
	local icon
	place.icon = function() return icon end
	-- the page is one item's: its rows are the post's values, the item under the panel's facts
	function place.tip()
		local e = planEntry(key)
		return e and (e.link or "item:" .. e.id) or nil
	end
	function place.items(tool_)
		local e = planEntry(key)
		local last = place.sentLink and T().Posted()
		local result = last and last ~= place.prior and last.link == place.sentLink and
			(last.how == "created" and "Posted" or last.how == "failed" and (last.said or "Post failed"))
		if not e then
			local pending = place.sentLink and T().Posting()
			if pending and pending.link == place.sentLink then return { { key = "sending", name = "Posting", wait = true } } end
			return result and { { key = "result", name = result, inline = true } } or {}
		end
		-- square at the house: the other sellers asked again now, what is shown kept whole until the new
		-- look has ended
		place.square = not WC.Mouse() and open() and not asked and { words = "Refresh", fn = function() wantSell(e, true) end } or nil
		place.title, icon = e.name or itemName(e.id) or WAIT, C_Item.GetItemIconByID(e.id)
		local asking = WC.AuctionAsking(key) or e.p
		local rows = {}
		-- the price (X.MoneyRow): along the other sellers with left and right; pressed, set coin by coin
		local have = asking or 0
		local price = X.MoneyRow(tool_, "price", WC.Mouse() and "Unit price" or "Price", have, function(to) WC.AuctionAsking(key, to) end, coin, {
			direct = WC.Mouse(), validate = WC.Mouse() and priceCheck, done = WC.Mouse() and function(i) place.errors["price" .. i] = nil end or nil,
			right = asking and money(asking) or "none", stepWords = "Price",
			step = function(dir)
				local to = stepPrice(e, have, dir)
				if to > 0 then WC.AuctionAsking(key, to) end
			end })
		if WC.Mouse() then price.label, price.name, price.minHeight, price.money.active = "Unit price", "", 32, nil end
		price.e = e
		rows[#rows + 1] = price
		if WC.Mouse() then
			local lo, hi = stepPrice(e, have, -1), stepPrice(e, have, 1)
			lo = (lo > 0 and lo ~= have) and lo or nil
			hi = (hi > 0 and hi ~= have) and hi or nil
			if lo or hi then
				rows[#rows + 1] = { key = "ladder", name = "Step price", inline = true, minHeight = 32, e = e, lo = lo, hi = hi }
			end
		end
		local max = e.max or e.q
		if WC.Mouse() or max > 1 then
			local function quantity()
				WC.ToolType(tool_, "units", WC.Mouse() and (place.units or tostring(e.q)) or "", function(text)
					local n = tonumber(text)
					if WC.Mouse() then
						place.units = text
						local fresh = planEntry(key)
						local limit = fresh and (fresh.max or fresh.q) or 0
						if not check("units", text:match("^%d+$") and n and n >= 1 and n <= limit, ("Enter a quantity from 1 to %d."):format(limit)) then return end
						WC.AuctionUnits(key, n)
					elseif n and n >= 1 then WC.AuctionUnits(key, math.min(max, math.floor(n))) end
				end, function(r) return WC.Mouse() and r.number or nil end)
			end
			local function step(dir)
				local n = math.max(1, math.min(max, e.q + dir))
				place.errors.units, place.units = nil, WC.Mouse() and tostring(n) or nil
				WC.AuctionUnits(key, n)
			end
			rows[#rows + 1] = { key = "units", name = "Quantity",
				right = not WC.Mouse() and ("%d of %d"):format(e.q, max) or nil,
				detail = WC.Mouse() and ("of %d"):format(max) or nil,
				inline = true, e = e, stepWords = "Fewer / more", step = not WC.Mouse() and step or nil,
				number = WC.Mouse() and { text = place.units or tostring(e.q), onClick = quantity, onWheel = function(dir) step(dir); tool_:Draw() end } or nil,
				press = not WC.Mouse() and WC.CanType() and { words = "Type", fn = quantity } or nil }
		end
		-- an item sold a listing at a time may take bids: its starting bid, none unless set (pressed, set
		-- coin by coin as the price is, from the buyout's coins down: set, it is under the buyout, as the
		-- house wants it; left, none again). A price brought down to it afterwards is the post's to
		-- refuse ("No bid"), never a bid changed or dropped unasked.
		if e.commodity == false and asking then
			local bid = WC.AuctionBid(key)
			local start = X.MoneyRow(tool_, "bid", "Starting bid", bid or (WC.Mouse() and 0 or asking), function(to)
				-- under the buyout; a buyout of one copper leaves no bid under it
				if to == 0 then WC.AuctionBid(key, false)
				elseif asking > 1 then WC.AuctionBid(key, math.min(to, asking - 1)) end
			end, bidCoin, {
				direct = WC.Mouse(), zero = WC.Mouse(), below = asking, validate = WC.Mouse() and function(i, n, to)
					return check("bid"..i, n and (i == 1 or n < 100) and to >= 0 and to < asking, "Enter a bid below the buyout, or zero for no bid.")
				end, done = WC.Mouse() and function(i) place.errors["bid" .. i] = nil end or nil, right = bid and money(bid) or "none", stepWords = "None",
				step = function(dir) if dir < 0 then WC.AuctionBid(key, false) end end })
			if WC.Mouse() then start.label, start.name, start.minHeight, start.money.active = { text = "Starting bid", right = "0 for none" }, "", 32, nil end
			start.e = e
			rows[#rows + 1] = start
		end
		local lengths = T().Lengths()
		rows[#rows + 1] = { key = "length", name = "Length", right = tostring(lengths[e.length] or ""):lower(), inline = true, e = e,
			stepWords = "Length",
			step = function(dir) WC.AuctionLasts(key, math.max(1, math.min(#lengths, e.length + dir))) end }
		local post = { key = "post", name = "Post", inline = true, e = e }
		if WC.Mouse() then
			local length = rows[#rows]
			length.duration, length.right, length.step = length.right, nil, nil
			rows[#rows + 1] = { key = "deposit", name = "Deposit", right = e.deposit and money(e.deposit) or "Unknown", inline = true }
			rows[#rows + 1] = { key = "total", name = "Total buyout", right = asking and money(asking * e.q) or "No price", inline = true }
			local words, state, wait, cant
			if e.post then words, state, wait, cant = postState(e, asking, true)
			else
				if open() then
					local _, as = lookOf(e)
					if not T().Fresh(as) then
						wantSell(e)
						if T().LookFailed(as) and not T().Looking(as) then state = "No answer"
						else state, wait = "Reading", true end
					end
				end
				cant = e.why or select(2, WC.AuctionCanPost(e))
			end
			if place.units and (not place.units:match("^%d+$") or tonumber(place.units) ~= e.q) then
				place.errors.units = ("Enter a quantity from 1 to %d."):format(max)
			end
			local _, invalid = next(place.errors)
			post.quote = not invalid and saleQuote(e, asking, words) or nil
			post.name = state or cant or (InCombatLockdown() and "In combat") or (e.deposit == nil and "Waiting for deposit")
				or (not T().Ready() and "Waiting for house") or ""
			if invalid or place.notice or result or post.name ~= "" then
				rows[#rows + 1] = { key = "state", name = invalid or place.notice or (post.name ~= "" and post.name) or result,
					inline = false, wait = wait, e = e }
			end
			post.name, post.minHeight = "", 32
			post.submit = state == "House warns" and "Post anyway" or "Post"
			if state == "No answer" then post.retry = true; post.submit = "Retry listings" end
			if (not state or state == "House warns") and open() and not asked then
				rows[#rows + 1] = { key = "refresh", e = e, inline = true, name = "Listings" }
			end
			if not e.blocked and not e.unpriced then
				rows[#rows + 1] = { key = "inclusion", name = "Sell list", e = e, inline = true }
			end
		elseif e.post then
			local words, state, wait, cant = postState(e, asking, true)
			post.right, post.wait, post.cant = state or money(asking * e.q), wait, cant
			if words then
				post.press = { words = words, expect = postTerms(e, asking), secure = true, hold = WC.HOLD, ready = T().Ready, fn = function() WC.AuctionPost(key) end }
			elseif state == "No answer" then post.press = RETRY_LOOK end
		elseif not e.blocked and not e.unpriced then
			post.detail, post.right = e.why, "held"
			post.press = { words = "Put back", fn = function() WC.AuctionMark(key, "post") end }
		else
			post.detail, post.cant = e.why, select(2, WC.AuctionCanPost(e))
		end
		rows[#rows + 1] = post
		local others = (e.unpriced or (WC.Mouse() and e.commodity ~= true)) and otherVersions(e)
		if others and #others > 0 then
			if WC.Mouse() then
				rows[#rows + 1] = { key = "which", name = "Selling: " .. versionName(e.id, versionOf(e.link)), inline = true,
					label = "COMPARE UNIT PRICES · LAST SCAN", dim = true }
				for _, v in ipairs(others) do
					rows[#rows + 1] = { key = "version:" .. v.bonus, name = versionName(e.id, v.bonus),
						right = "Use " .. money(v.cheapest), detail = ("%s up"):format(WC.Style.Count(v.count)), inline = true,
						tip = B.VersionLink(e.id, v.bonus), mouseOpen = function(_, t)
							if t:Top() ~= place or not planEntry(key) then return end
							WC.AuctionAsking(key, v.cheapest)
							for i = 1, 3 do place.errors["price"..i] = nil end
							place.notice = nil
							t:Draw()
						end }
				end
			else
				place.versions = place.versions or versionsPlace(key)
				rows[#rows + 1] = { key = "versions", name = "Other versions", right = tostring(#others), inline = true, e = e,
					go = place.versions }
			end
		end
		return rows
	end
	function place.panel(t, item)
		local e = item and item.e or planEntry(key)
		if not e then return t:Lines({}) end
		sellPanel(t, e)
	end
	return place
end

-- Sell's rows share what they can (a bag of 120 kinds made three closures and three tables a row
-- at every draw: the collector's pauses, 9 ms, came from them): one press, one hold, one "Set up" for
-- every row, each given the row it is pressed on; only the row under the cursor has words of its own
local function postRow(it) WC.AuctionPost(it.e.key) end
-- a post is held, as a buy and a cancel are (one press at the house, never a tap), and its hold
-- waits on the house's throttle
local POST = { secure = true, hold = WC.HOLD, ready = function() return T().Ready() end, fn = postRow }
-- A row to post that is not the cursor's: where its post stands (postState) asked as the row is
-- drawn (ToolPage's late: asked for every row of a bag of 120 kinds at every draw otherwise)
local function standing(row)
	local words, _, wait, cant = postState(row.e, row.asking, false)
	row.wait, row.cant, row.press = wait, cant, words and POST or nil
end
local HOLD = { words = "Hold back", fn = function(it) WC.AuctionMark(it.e.key, "hold") end }
local PUT_BACK = { words = "Put back", fn = function(it) WC.AuctionMark(it.e.key, "post") end }
local SET_UP

local selling = { id = "selling", title = "Sell", empty = "Nothing to sell",
	icon = function() return SELLING_ICON end }
local function stockMenu(row, t, owner)
	local key, held = row.e.key, not row.e.post
	MenuUtil.CreateContextMenu(owner, function(_, m)
		m:CreateTitle(row.name)
		m:CreateButton(held and "Put back" or "Hold back", function()
			local e = planEntry(key)
			if t:Top() ~= selling or not WC.Mouse() or not t.page.scroll:IsVisible() or not owner:IsVisible()
				or not owner.entry or owner.entry.key ~= row.key or not e or e.blocked or e.unpriced or (not e.post) ~= held then return end
			WC.AuctionMark(key, held and "post" or "hold")
			t:Draw()
		end)
	end)
end
-- the plan a draw of Sell reads: built for the band (drawn first) and handed to the rows of the same
-- draw, which build their own when none was (one build a draw)
local sellPlan
function selling.head()
	sellPlan = WC.AuctionPlan()
	local n, total = 0, 0
	for _, e in ipairs(sellPlan) do
		if e.post then n, total = n + 1, total + (WC.AuctionAsking(e.key) or e.p) * e.q end
	end
	return gold(), n > 0 and ("%d to post   %s"):format(n, money(total)) or "None to post"
end
function selling.items()
	local plan = sellPlan or WC.AuctionPlan()
	sellPlan = nil
	-- each row under its own heading: grouped by what the heading says (the plan's order is by post,
	-- worth and value, in which a blocked kind with no price stood among the unpriced, under NO PRICE)
	local runs = { post = {}, unpriced = {}, held = {} }
	-- the row the cursor is on: the one chosen, else the first (the page's own choice when none is)
	local chosen = tool and tool.chosen or (plan[1] and "sell:" .. plan[1].key)
	for _, e in ipairs(plan) do
		local asking = WC.AuctionAsking(e.key) or e.p
		local row = { key = "sell:" .. e.key, name = (e.q > 1 and "%s x%d" or "%s"):format(e.name or itemName(e.id) or WAIT, e.q),
			icon = C_Item.GetItemIconByID(e.id), tip = e.link or "item:" .. e.id, e = e }
		if WC.Mouse() and not e.unpriced and not e.blocked then row.mouseMenu = stockMenu end
		if e.post then
			runs.post[#runs.post + 1] = row
			if WC.Mouse() or not open() then
				-- Open an editable order; away from the house its Post is disabled.
				row.right = money(asking)
				row.go = sellPlace(e.key)
			elseif row.key == chosen then
				-- the cursor's row: where its post stands, in its own words
				local words, state, wait, cant = postState(e, asking, true)
				row.right, row.wait, row.cant = state or money(asking), wait, cant
				if words then row.press = { words = words, expect = postTerms(e, asking), secure = true, hold = WC.HOLD, ready = POST.ready, fn = postRow }
				elseif state == "No answer" then row.press = RETRY_LOOK end
			else
				row.asking, row.right, row.late = asking, postingWords(e) or money(asking), standing
			end
			row.square = HOLD
			row.step = function(dir) WC.AuctionAsking(e.key, stepPrice(e, asking, dir)) end
			row.stepWords = "Price"
			if WC.Mouse() then
				row.step, row.stepWords, row.square = nil, nil, nil
			elseif open() then row.more = SET_UP end
		elseif e.unpriced then
			-- the reads have no price for it: its Sell page is where it gets one
			runs.unpriced[#runs.unpriced + 1] = row
			-- a version: none of it in the read, whatever its other versions are
			if otherVersions(e) then row.right = "none up" end
			row.go = sellPlace(e.key)
		else
			-- held back: one compact line, the reason beside the name; cross puts it back (a row
			-- that acts is never dim), one the house does not take cannot be
			row.detail = e.why
			row.inline = true
			runs.held[#runs.held + 1] = row
			if WC.Mouse() then row.go = sellPlace(e.key)
			elseif e.blocked then row.cant = select(2, WC.AuctionCanPost(e)) else row.right, row.press = "held", PUT_BACK end
		end
	end
	local out = {}
	for _, r in ipairs({ { runs.post, "TO POST" }, { runs.unpriced, "NO PRICE" }, { runs.held, "HELD BACK" } }) do
		for i, row in ipairs(r[1]) do
			if i == 1 then row.label = r[2] end
			out[#out + 1] = row
		end
	end
	-- each named as a row to post is, its price, or that the house refused it
	for i, v in ipairs(WC.AuctionVisit()) do
		local id = v.link and tonumber(v.link:match("item:(%d+)"))
		local q = v.q or 1
		out[#out + 1] = { key = "posted:" .. i, name = (q > 1 and "%s x%d" or "%s"):format(v.link and C_Item.GetItemInfo(v.link) or WAIT, q),
			icon = id and C_Item.GetItemIconByID(id), tip = v.link, right = v.ok and money(v.each) or "refused", dim = true,
			label = i == 1 and "POSTED THIS VISIT" or nil }
	end
	return out
end
function selling.panel(t, item)
	if not (item and item.e) then return t:Lines({}) end
	sellPanel(t, item.e)
end
SET_UP = { words = "Set up", fn = function(it) tool:Push(sellPlace(it.e.key)) end }

-- Posts -------------------------------------------------------------------------------------------
local function inspect() end -- the mouse selects the row without taking an action
local yours = { id = "yours", title = "Posts", empty = "None up", mouseInspect = true,
	icon = function() return [[Interface\Icons\INV_Scroll_03]] end }
-- a listing's look: its auction's own item key, the exact version up -> key, as
local function auctionLook(a) return a.key, a.key and T().As(a.key) or a.id end
local function beaten(a)
	local rungs = ladder(a.id, versionOf(a.link), select(2, auctionLook(a)))
	for _, r in ipairs(rungs) do
		if not r.mine and r.each < a.each then return true end
	end
	return false
end
-- The selected active listing's latest market read.
local reading
function yours.head()
	if open() and reading then
		if T().Looking(reading) then return gold(), "reading" end
		if T().LookFailed(reading) and not T().Fresh(reading) then return gold(), "no answer" end
	end
	return gold(), open() and "live" or "as last read"
end
local REFRESH = { words = "Refresh", fn = function(it)
	local key, as = auctionLook(it.a)
	wantLook(it.a.id, key, as, true)
end }
function yours.mouseHeader(t)
	return { label = "Refresh", token = house(), disabled = not open() and "Not at the auction house" or nil,
		run = function()
			if not open() then return end
			T().AskOwned()
			for _, row in ipairs(t.items) do
				if row.key == t.nav:Top().inspected and row.a and row.a.status == "active" then REFRESH.fn(row); break end
			end
		end }
end
-- a sold listing's money is on its way by mail: what the sale pays (WC.House.Pays, as the Inbox counts
-- it), and how long the house says is left
local function pays(a) return WC.House.Pays(a.total, house()) end
local function span(s) return s < 3600 and ("%d min"):format(math.floor(s / 60)) or ("%d h"):format(math.floor(s / 3600)) end
local function named(a) return (a.units > 1 and "%s x%d" or "%s"):format(itemName(a.id) or WAIT, a.units) end
function yours.items()
	local runs = { beaten = {}, first = {}, out = {}, sold = {} }
	for _, a in ipairs(T().Listings()) do
		if a.status == "sold" then
			runs.sold[#runs.sold + 1] = { key = "auction:" .. a.auction, name = named(a), detail = a.left and span(a.left) or nil,
				right = money(pays(a)), icon = C_Item.GetItemIconByID(a.id), tip = a.link or "item:" .. a.id, a = a, mouseOpen = inspect }
		elseif a.status == "active" then
			local row = { key = "auction:" .. a.auction, name = named(a),
				right = money(a.each), icon = C_Item.GetItemIconByID(a.id), tip = a.link or "item:" .. a.id, a = a, mouseOpen = inspect }
			-- The pad's hold cancels. A mouse click only inspects the listing.
			if open() and not WC.Mouse() then
				local can, why = T().CanCancel(a.auction)
				if can then
					row.press = { words = "Cancel", secure = true, hold = WC.HOLD, fn = function() T().Cancel(a.auction) end }
				else
					row.cant = why
				end
				-- square: its item's listings asked again now (the one way after a look that read nothing)
				if not T().Looking(select(2, auctionLook(a))) then row.square = REFRESH end
			end
			local run = (a.left and a.left < 1800) and runs.out or (beaten(a) and runs.beaten or runs.first)
			run[#run + 1] = row
		end
	end
	local out = {}
	for _, r in ipairs({ { runs.beaten, "BEATEN" }, { runs.first, "FIRST IN LINE" }, { runs.out, "RUNNING OUT" }, { runs.sold, "SOLD" } }) do
		for i, row in ipairs(r[1]) do
			if i == 1 then row.label = r[2] end
			out[#out + 1] = row
		end
	end
	return out
end
local function cancelToken(a, fee)
	if a and a.status == "active" and type(fee) == "number" then
		return table.concat({ house(), a.auction, a.id, a.link or "", a.units, a.each, a.deposit or "?", fee }, ":")
	end
end
function yours.leave() reading = nil end
function yours.panel(t, item)
	local was = reading
	reading = nil
	if not (item and item.a) then
		if was ~= reading then t:Later() end
		return t:Lines(WC.Mouse() and #t.items > 0 and { { text = "Select a listing." } } or {})
	end
	local a = item.a
	if a.status == "sold" then
		if was ~= reading then t:Later() end
		local lines = { { text = "Sold", value = money(a.total) }, { text = "Cut", value = money(a.total - pays(a)) },
			{ text = "Pays", value = money(pays(a)), kind = "title" } }
		if a.left then lines[#lines + 1] = { text = "Left", value = span(a.left) } end
		return t:Lines(lines)
	end
	local key, as = auctionLook(a)
	reading = as
	if was ~= reading then t:Later() end
	wantLook(a.id, key, as)
	local cost = open() and C_AuctionHouse.GetCancelCost(a.auction)
	local lines = {}
	if WC.Mouse() then
		local token = cancelToken(a, cost)
		local can, why = T().CanCancel(a.auction)
		t:MouseDetailAction({ label = "Cancel auction", token = token, disabled = not can and why or not token and "Fee unavailable" or nil, run = function()
				local ready, _, live, fee = T().CanCancel(a.auction)
				if ready and token and cancelToken(live, fee) == token then T().Cancel(a.auction) end
			end }, item.key)
		lines[#lines + 1] = { text = named(a), value = money(a.each) .. " each" }
		lines[#lines + 1] = { text = "Total", value = money(a.total or a.each * a.units) }
	end
	-- The cancellation fee is separate from the deposit lost; never estimate the latter.
	if cost and cost > 0 then lines[#lines + 1] = { text = "Cancel fee", value = money(cost) } end
	if a.deposit ~= nil then lines[#lines + 1] = { text = "Deposit forfeited", value = money(a.deposit) }
	elseif WC.Mouse() and open() then lines[#lines + 1] = { text = "Cancelling forfeits the deposit." } end
	reason(a.id, a.each, lines, nil, versionOf(a.link), as)
	if a.left then lines[#lines + 1] = { text = "Left", value = span(a.left) } end
	t:Lines(lines)
end

-- Bids ----------------------------------------------------------------------------------------------
-- The player's bids as the house last listed them (WC.Trade.Bids: Market asks the house as it opens
-- and after each bid taken; away, the list as last read, its age in the band): the auctions the
-- player's bid still leads under LEADING, those another's bid is over under OUTBID, each the item
-- with the high bid. Cross is the item's Buy page, where its auction is bid on again or bought.
-- Beside a row: whose the high bid is, the least the next may be, the buyout, the time left, and the
-- item itself.
local BID_ICON = [[Interface\Icons\INV_Misc_Coin_04]]
local bidsPlace = { id = "bids", title = "Bids", empty = "None", mouseInspect = true, icon = function() return BID_ICON end }
function bidsPlace.mouseHeader()
	return {label="Refresh", token=house(), disabled=not open() and "At the auction house only", run=function() if open() then T().AskBids() end end}
end
local function bidsRead() return T().Bids(house()) end
-- the list's rows that name their item, the player's first; then the record's bids at this house the
-- list does not name and that may still run (made through our press, their auction ended or outbid
-- while away, or the list not asked since): what became of them is not known, and they are said so,
-- never guessed ended. -> leading, outbid, unseen
local function bidRuns()
	local read = bidsRead()
	local leading, outbid, unseen, named = {}, {}, {}, {}
	for _, b in ipairs(read and read.rows or {}) do
		named[b.auctionID] = true
		if b.id then
			local run = b.mine and leading or outbid
			run[#run + 1] = b
		end
	end
	for _, o in ipairs(T().OpenBids().rows) do
		if o.house == house() and not o.over and not named[o.auction] then
			unseen[#unseen + 1] = { auctionID = o.auction, id = o.id, bid = o.total, unseen = true, at = o.at }
		end
	end
	return leading, outbid, unseen
end
function bidsPlace.head()
	local read = bidsRead()
	return gold(), read and ago(read.at) or "never read"
end
local BID_LABEL = { "LEADING", "OUTBID", "NOT SEEN" }
local bidPages = {} -- Pad opens the item's market. Mouse inspects only the selected auction.
local bidID, bidItem, bidHouse, bidOrder
function bidsPlace.items()
	-- square at the house: the house's list asked again (Market's one query at a time)
	bidsPlace.square = open() and { words = "Refresh", fn = function() T().AskBids() end } or nil
	local out = {}
	for k, run in ipairs({ bidRuns() }) do
		for i, b in ipairs(run) do
			if not WC.Mouse() then bidPages[b.id] = bidPages[b.id] or X.BuyPlace(b.id) end
			-- its own version's name where the house gave its link (two versions of one item read alike)
			out[#out + 1] = { key = "bid:" .. b.auctionID, name = b.link and C_Item.GetItemInfo(b.link) or itemName(b.id) or WAIT,
				right = money(b.bid or 0), icon = C_Item.GetItemIconByID(b.id), tip = b.link or "item:" .. b.id, b = b,
				go = not WC.Mouse() and bidPages[b.id] or nil, mouseOpen = inspect,
				label = i == 1 and BID_LABEL[k] or nil }
		end
	end
	return out
end
function bidsPlace.panel(t, item)
	local b = item and item.b
	if not b then return t:Lines({}) end
	if b.unseen then
		-- a bid of the record the house's list does not name: its sum and age, and that no more is known
		return t:Lines({ { text = "Your bid", value = money(b.bid or 0) }, { text = "Made", value = ago(b.at) },
			{ text = "Outcome", value = "not seen" } })
	end
	if WC.Mouse() and open() then
		if bidID ~= b.auctionID or bidItem ~= b.id or bidHouse ~= house() then
			bidID,bidItem,bidHouse,bidOrder = b.auctionID,b.id,house(),X.ListingOrder(b.id,b.auctionID)
		end
		return bidOrder(t, (b.mine and "Leading: " or "Outbid: ") .. money(b.bid or 0))
	end
	local lines = { { text = "High bid", value = money(b.bid or 0) },
		{ text = b.mine and "Yours" or "Another's", kind = b.mine and "good" or "bad" } }
	if b.minBid then lines[#lines + 1] = { text = "Least bid", value = money(b.minBid) } end
	if (b.buyout or 0) > 0 then lines[#lines + 1] = { text = "Buyout", value = money(b.buyout) } end
	local band = b.left and _G["AUCTION_TIME_LEFT" .. (b.left + 1)]
	if band then lines[#lines + 1] = { text = "Left", value = band } end
	t:Lines(lines)
end

-- Errands -------------------------------------------------------------------------------------------
-- Each queue entry owns its terms and confirmation; selecting one never opens a shop page.
local ERRAND_ICON = [[Interface\Icons\INV_Misc_Note_01]]
local errands = { id = "errands", title = "Errands", empty = "None open", mouseInspect = true,
	icon = function() return ERRAND_ICON end }
-- an errand's state, in its own words: "2 of 5 bought"
local function progressWords(p)
	return ("%d of %d %s"):format(p.got, p.of, p.kind)
end
local function houseErrands() return WC.Errands and WC.Errands.AtHouse() or {} end
function errands.head() return gold(), nil, HOUSE_ICON[house()] end
function errands.items()
	local out = {}
	for _, e in ipairs(houseErrands()) do
		local p = WC.Errands.Progress(e)
		local row = { key = "errand:" .. e.id, name = e.text or WAIT, detail = WC.Errands.FailedWords(e) or progressWords(p),
			icon = C_Item.GetItemIconByID(p.item), tip = "item:" .. p.item, item = p.item, e = e }
		if WC.Mouse() then row.mouseOpen = inspect
		else
			local can, why, press = WC.Errands.CanPress(e, true)
			row.press, row.cant = can and (press or WC.Errands.PressOf(e)) or nil, why
		end
		out[#out + 1] = row
	end
	return out
end
function errands.panel(t, item)
	if WC.Mouse() and item then return X.ErrandDetails(t,item.e,item.key) end
	if item then
		local _, terms = WC.Errands.PressOf(item.e, true)
		if terms then return t:Lines({ { text = terms } }) end
	end
	X.Preview(t, item and item.item)
end

-- The Counter -------------------------------------------------------------------------------------
local counter = { id = "counter", title = "Counter" }
-- the auction plan as the front's draw built it (its doors are laid, then its panel: one build a draw,
-- where the door and the panel's two runs each walked the bags and asked the house their own)
local frontPlan = {}
-- the Scan door's words: the server's 15 minutes counted down to the second (WC.Market.ScanWait,
-- Market's own record of the last scan asked, across the account); whether it presses now is
-- Market's to say (CanScan)
local function scanWords()
	local own = Mk().Latest(house(), true)
	local wait = math.ceil(Mk().ScanWait())
	local mine = own and ago(own.taken) or "never"
	if Mk().Reading() then return "reading" end
	if wait > 0 then return ("%s   next in %d:%02d"):format(mine, math.floor(wait / 60), wait % 60) end
	return mine
end
local SCAN = { words = "Scan", secure = true, fn = function() Mk().Scan() end }
local function scanRow()
	return { key = "scan", name = "Scan", icon = [[Interface\Icons\INV_Misc_Spyglass_02]], detail = scanWords(),
		press = SCAN, cant = select(2, Mk().CanScan()), mouseOpen = function()
			if Mk().CanScan() and not InCombatLockdown() then playerPress("Scan",SCAN.fn) end
		end }
end
function counter.head()
	-- the house by its banner; away from it, the age of its newest read, whoever made it (that the
	-- house is open is the band's light)
	local any = Mk().Latest(house())
	return gold(), not open() and (any and ago(any.taken) or "never") or nil, HOUSE_ICON[house()]
end
-- a scan being read: how far along
function counter.progress()
	local n, total = Mk().Reading()
	if n then return n, total or 0, total and ("%s of %s"):format(WC.Style.Count(n), WC.Style.Count(total)) or "Scan asked" end
end
function counter.items()
	-- Sell's rows by where they stand there: to post, with no price, held back (a door that said
	-- "none" over two rows held back read as the bags' items missing from Sell, the player, 2026-12-06)
	frontPlan = WC.AuctionPlan()
	local post, about, unpriced, held = 0, 0, 0, 0
	for _, e in ipairs(frontPlan) do
		if e.post then post, about = post + 1, about + (WC.AuctionAsking(e.key) or e.p) * e.q
		elseif e.unpriced then unpriced = unpriced + 1
		else held = held + 1 end
	end
	local sells = {}
	if post > 0 then sells[#sells + 1] = ("%d to post"):format(post) end
	if unpriced > 0 then sells[#sells + 1] = ("%d no price"):format(unpriced) end
	if held > 0 then sells[#sells + 1] = ("%d held back"):format(held) end
	local active, sold = 0, 0
	for _, a in ipairs(T().Listings()) do
		if a.status == "active" then
			active = active + 1
		elseif a.status == "sold" then
			sold = sold + 1
		end
	end
	local mine = {}
	if active > 0 then mine[#mine + 1] = ("%d up"):format(active) end
	if sold > 0 then mine[#mine + 1] = ("%d sold"):format(sold) end
	-- a door that opens to read (Sell, Posts, Bids, Buy, Inbox) is usable (not dim, a stop) even
	-- away from its service; Scan (when it cannot scan), Send away from a mailbox, and Errands with
	-- none open can do nothing and are dim and skipped
	local box = WC.Mail.Open()
	local out = { scanRow() }
	out[1].label = "AT THE HOUSE"
	out[#out + 1] = { key = "selling", name = "Sell", detail = #sells > 0 and table.concat(sells, ", ") or "none",
		right = post > 0 and money(about) or nil, icon = SELLING_ICON, go = selling }
	out[#out + 1] = { key = "yours", name = "Posts", detail = #mine > 0 and table.concat(mine, ", ") or "none",
		right = active > 0 and tostring(active) or nil, icon = [[Interface\Icons\INV_Scroll_03]], go = yours }
	-- the player's bids as the house last listed them: how many lead, how many are outbid, the gold on
	-- those that lead
	local leading, outbid, unseen = bidRuns()
	local bidding, onBids = {}, 0
	for _, b in ipairs(leading) do onBids = onBids + (b.bid or 0) end
	if #leading > 0 then bidding[#bidding + 1] = ("%d leading"):format(#leading) end
	if #outbid > 0 then bidding[#bidding + 1] = ("%d outbid"):format(#outbid) end
	if #unseen > 0 then bidding[#bidding + 1] = ("%d not seen"):format(#unseen) end
	out[#out + 1] = { key = "bids", name = "Bids", detail = #bidding > 0 and table.concat(bidding, ", ") or "none",
		right = onBids > 0 and money(onBids) or nil, icon = BID_ICON, go = bidsPlace }
	-- its count as its siblings': what other addons offer and what errands want (a door with no line
	-- under its name stood thinner than the rest, the player, 2026-12-05)
	local offered, wanted, asks = 0, #X.wanted(), {}
	for _, run in ipairs(X.offered()) do offered = offered + #run.rows end
	if offered > 0 then asks[#asks + 1] = ("%d offered"):format(offered) end
	if wanted > 0 then asks[#asks + 1] = ("%d wanted"):format(wanted) end
	out[#out + 1] = { key = "buying", name = "Buy", detail = #asks > 0 and table.concat(asks, ", ") or "none",
		icon = [[Interface\Icons\INV_Misc_Bag_10]], go = X.front }
	-- the mailbox's doors (MailPlaces.lua): the one inbox (live at a mailbox, as last read away) and Send
	local MP = WC.MailPlaces
	if MP then
		out[#out + 1] = { key = "inbox", name = "Inbox", label = "AT THE MAILBOX", icon = COLLECT_ICON, go = MP.inbox,
			detail = MP.inbox.summary() }
		-- every door has its line of state: Send's is its active draft, who it is to and what it carries;
		-- after our own Send succeeds (d.kept with nothing else entered), it reads "none"
		local d, draft = WC.Mail.draft, {}
		local carried = box and #WC.Mail.Attached() or 0
		local started = d and (not d.kept or d.subject ~= "" or d.body ~= "" or d.money > 0 or carried > 0)
		if started and d.to ~= "" then draft[#draft + 1] = d.to end
		if carried > 0 then draft[#draft + 1] = ("%d attached"):format(carried) end
		out[#out + 1] = { key = "send", name = "Send", icon = [[Interface\Icons\INV_Letter_17]], go = box and MP.send or nil, dim = not box,
			detail = #draft > 0 and table.concat(draft, "   ") or "none" }
	end
	-- the errands done at the house, last (the player, 2026-12-06: "can the last option be an errands
	-- integration?"); none without Errands
	if WC.Errands then
		local list, failed = houseErrands(), 0
		for _, e in ipairs(list) do if WC.Errands.FailedWhy(e) then failed = failed + 1 end end
		local says = {}
		if #list - failed > 0 then says[#says + 1] = ("%d open"):format(#list - failed) end
		if failed > 0 then says[#says + 1] = ("%d failed"):format(failed) end
		out[#out + 1] = { key = "errands", name = "Errands", detail = #says > 0 and table.concat(says, ", ") or "none", icon = ERRAND_ICON,
			go = #list > 0 and errands or nil, dim = #list == 0, label = "ERRANDS" }
	end
	return out
end
-- beside the doors, what is behind the one under the cursor (the Counter alone was barren, the
-- player, 2026-12-05): Scan's state, Sell's rows to post and their total, Posts' auctions up,
-- Buy's offers and wants, the Inbox's waiting mail; at most SHOWN of each, and no more than the
-- panel's rows hold (layRuns)
local SHOWN = 8
-- Each panel's label stands whether or not anything is under it; an empty run says so in one word.
local behind = {}
local function none(lines) lines[#lines + 1] = { text = "none", kind = "dim" } end
-- A door's panel is runs of lines, each under its label, and all of it keeps to the panel's rows (the
-- panel cuts what runs past its foot: a second run stood under it whenever the first was long, and a
-- fixed eight a run overran a low panel): each run as many as SHOWN, or as few as lets them all
-- fit; a run cut says how many more, an empty one "none". The one part of
-- every door's panel (Sell, Buy, the Inbox, Errands): layRuns(lines, runs), runs = { { label, items,
-- line = fn(item) -> its line, pictured (its lines carry a picture: taller than a row), total (a
-- line after it: a sum on its rule) } ... }. In the table's rows (ToolPage's TableFit): the first
-- label 2 with a table's titles under it, each later label 1.75, a total 1 and its rule's room.
-- The most lines a run shows is one number for all of them, the largest (eight at most) at which the
-- panel holds every run: found in one pass down from eight. A panel too low for every label with a
-- line under it (the window at its least) says each run as its label and how many it holds, one
-- line a run, as many runs as it has room for labels (ToolPage's HeadsFit).
local function layRuns(lines, runs)
	local fits, gap, pictured = tool:TableFit()
	local function rows(most)
		local sum = 0
		for i, r in ipairs(runs) do
			local shown = math.min(#r.items, most)
			sum = sum + (i > 1 and 1.75 or lines.cols and 2 or 1) + (#r.items == 0 and 1 or shown * (r.pictured and pictured or 1))
				+ (shown < #r.items and 1 or 0) + (r.total and 1 + gap or 0)
		end
		return sum
	end
	local most = SHOWN
	while most > 0 and rows(most) > fits do most = most - 1 end
	if rows(most) > fits then
		lines.cols, lines.striped = nil, nil
		for i = 1, math.min(#runs, tool:HeadsFit()) do
			lines[#lines + 1] = { text = runs[i].label, kind = "head", value = WC.Style.Count(#runs[i].items) }
		end
		return
	end
	for i, r in ipairs(runs) do
		local shown = math.min(#r.items, most)
		lines[#lines + 1] = { text = r.label, kind = "head", cols = i == 1 and lines.cols ~= nil or nil }
		if #r.items == 0 then none(lines) end
		for k = 1, shown do lines[#lines + 1] = r.line(r.items[k]) end
		if shown < #r.items then lines[#lines + 1] = { text = ("%d more"):format(#r.items - shown), kind = "dim" } end
		if r.total then lines[#lines + 1] = r.total end
	end
end
-- The local calendar day a time falls on, as a count of days (two times on one day give one number)
local function dayOf(t)
	local here, utc = date("*t", t), date("!*t", t)
	local ahead = (here.hour - utc.hour) * 3600 + (here.min - utc.min) * 60
	if here.yday ~= utc.yday then
		-- the local date is the day after UTC's (or before it), across a year's end too
		local later = (here.year > utc.year) or (here.year == utc.year and here.yday > utc.yday)
		ahead = ahead + (later and 86400 or -86400)
	end
	return math.floor((t + ahead) / 86400)
end
-- The house's reads the history holds, newest first. Today's each on a line: when, whose (a scan
-- made in the game, or Blizzard's hourly), how many items it listed. The earlier ones by their
-- calendar day, how many reads each: Yesterday, then the weekday, past a week the date. Grouped by
-- the day itself, never by an age's words ("35 h ago" and "2 d ago" were one day in two lines, the
-- player, 2026-12-06), each saying how many of its reads were hourly and how many scans. It lists
-- every read there is a record of (Market's Reads): a list named READS that left some out was untrue.
function behind.scan(lines)
	-- two tables on the same columns: when (a day, or today the time of day), whose (today's reads), the
	-- hourly reads and the scans of an earlier day, each count under its title; today's items stand
	-- in the last
	lines.striped, lines.cols = true, { { title = "", side = "left", align = "left" }, { title = "", side = "left", align = "left" },
		{ title = "" }, { title = "" } }
	lines[#lines + 1] = { text = "TODAY", kind = "head", cols = { nil, nil, nil, "items" } }
	local reads = Mk().Reads(house())
	local today, older = dayOf(time()), {}
	for _, r in ipairs(reads) do
		local day = dayOf(r.taken)
		if day == today then
			lines[#lines + 1] = { text = "", cells = { WC.Style.Clock(r.taken), r.hourly and "hourly" or "scan", nil,
				r.items and WC.Style.Count(r.items) or nil } }
		else
			local last = older[#older]
			if not (last and last.day == day) then
				last = { day = day, at = r.taken, hourly = 0, scans = 0 }
				older[#older + 1] = last
			end
			if r.hourly then last.hourly = last.hourly + 1 else last.scans = last.scans + 1 end
		end
	end
	if #lines == 1 then none(lines) end
	-- every kept read is counted: the days the panel has no line for are one last line, their
	-- reads summed in the same columns (it had ended "5 more", a list cut short)
	-- (the room in the table's rows: today's label and its titles are two, EARLIER's with the gap
	-- over it three)
	local room = math.floor((tool:TableFit())) - (#lines + 1) - 3
	-- today's reads have filled the panel: no label of EARLIER cut off at the well's foot (seen
	-- live, late in a day of sixteen reads)
	if room < 1 then return end
	local function day(g)
		local back = today - g.day
		return back == 1 and "Yesterday" or back < 7 and date("%A", g.at) or date("%b %d", g.at)
	end
	local function count(n) return n > 0 and WC.Style.Count(n) or nil end
	for i, g in ipairs(older) do
		if i == 1 then lines[#lines + 1] = { text = "EARLIER", kind = "head", cols = { nil, nil, "hourly", "scans" } } end
		if i >= room and i < #older then
			local hourly, scans = 0, 0
			for k = i, #older do hourly, scans = hourly + older[k].hourly, scans + older[k].scans end
			lines[#lines + 1] = { text = "", cells = { ("%s to %s"):format(date("%b %d", older[#older].at), date("%b %d", g.at)), nil, count(hourly), count(scans) } }
			break
		end
		lines[#lines + 1] = { text = "", cells = { day(g), nil, count(g.hourly), count(g.scans) } }
	end
end
-- A panel that lists items is one table (ToolPage's lines.cols: in a container, each line an item
-- with its picture and name, its units and its money in columns, every other line banded, a total
-- on a rule), the same part for every door: TO POST, what addons offer, what errands want, what
-- waits in the mail. `last` names the money column. -> the line for an item.
local function itemTable(lines, last)
	lines.striped, lines.cols = true, { { title = "units" }, { title = last } }
end
local function itemLine(id, name, units, value)
	return { text = name or (id and itemName(id)) or WAIT, icon = id and C_Item.GetItemIconByID(id) or nil,
		cells = { units and WC.Style.Count(units) or nil, value } }
end
function behind.selling(lines)
	itemTable(lines, "asking")
	-- what is to post, then what Sell holds that is not, each with why: every bag item the house takes
	-- is under one of Sell's headings, and the door says so
	local posts, rest, total = {}, {}, 0
	for _, e in ipairs(frontPlan) do
		if e.post then
			posts[#posts + 1] = e
			total = total + (WC.AuctionAsking(e.key) or e.p) * e.q
		else
			rest[#rest + 1] = e
		end
	end
	local runs = { { label = "TO POST", items = posts, pictured = true,
		line = function(e) return itemLine(e.id, e.name, e.q, money((WC.AuctionAsking(e.key) or e.p) * e.q)) end,
		total = #posts > 1 and { text = "Total", value = money(total), kind = "title" } or nil } }
	if #rest > 0 then
		runs[2] = { label = "NOT TO POST", items = rest, pictured = true, line = function(e)
			return { text = e.name or itemName(e.id) or WAIT, icon = C_Item.GetItemIconByID(e.id), value = e.why }
		end }
	end
	layRuns(lines, runs)
end
-- How many units other sellers have up cheaper than a price of ours: the queue in front of it (the
-- house fills the cheapest first). Being undercut is this player's way of posting, so it is said as
-- a count, never as a fault. From the house's live look where there is one (ours told apart), else
-- the newest read, which cannot tell our own cheaper lines from another's.
local function ahead(id, each)
	local n = 0
	for _, r in ipairs((ladder(id))) do
		if r.each < each and not r.mine then n = n + r.units end
	end
	return n
end
-- Beside Posts, a table read, never a stop (the player's pick, 2026-12-05, after eight rounds: "that
-- first one is fine"): UP, each item a header of its own (its picture, its whole name; its sum when
-- it is up at several prices), under it a full row for each price: how many are up at it and how
-- many cheaper units are ahead of it ("first" when none: being undercut is this player's way of
-- posting, so a count, never a fault), then the price and what the row asks in all. Units stand at
-- the left, money at the right. The rows are banded afresh under each header, the first banded, so
-- a band only ever says "a price of this item". SOLD apart, each sale with what it pays: one is
-- asked, the other coming. A row gathers every auction of ours at that price; one auction is
-- cancelled on the Posts page, where each is a row of its own and the cursor's.
local UP_COLS = { { title = "up", side = "left" }, { title = "ahead", side = "left" }, { title = "each", dim = true }, { title = "asking" } }
local FIRST = { 0.89, 0.77, 0.47 } -- "first": pale gold, the one mark in the table
function behind.yours(lines)
	lines.cols = UP_COLS
	local items, by, sold = {}, {}, {}
	for _, a in ipairs(T().Listings()) do
		if a.status == "sold" then
			sold[#sold + 1] = a
		elseif a.status == "active" then
			local of = by[a.id]
			if not of then
				of = { id = a.id, at = {} }
				by[a.id], items[#items + 1] = of, of
			end
			local p = of.at[a.each]
			if not p then
				p = { each = a.each, units = 0 }
				of.at[a.each], of[#of + 1] = p, p
			end
			p.units = p.units + a.units
		end
	end
	-- what the panel has room for, in the table's rows: the label and its titles, the total and a
	-- line for what is left out, the sold run; a header after the first costs its room too
	local fits, gap = tool:TableFit()
	local room, up, left = fits - 4 - (#sold > 0 and 2 * #sold + (#sold > 1 and 2 or 1) + gap * #sold or 0), 0, 0
	local used = 1
	lines[#lines + 1] = { text = "UP", kind = "head", cols = true }
	if #items == 0 then none(lines) end
	local headers = 0
	for _, of in ipairs(items) do
		table.sort(of, function(a, b) return a.each < b.each end)
		local shown = used + 1 + #of + gap <= room
		local sum = 0
		for _, p in ipairs(of) do sum = sum + p.each * p.units end
		up = up + sum
		if shown then
			headers = headers + 1
			used = used + 1 + #of + (headers > 1 and gap or 0)
			lines[#lines + 1] = { text = itemName(of.id) or WAIT, icon = C_Item.GetItemIconByID(of.id),
				value = #of > 1 and money(sum) or nil, rule = headers > 1, band = false }
			for i, p in ipairs(of) do
				local before = ahead(of.id, p.each)
				lines[#lines + 1] = { text = "", band = i % 2 == 1,
					cells = { WC.Style.Count(p.units), before == 0 and { "first", FIRST } or WC.Style.Count(before), money(p.each), money(p.each * p.units) } }
			end
		else
			left = left + #of
		end
	end
	if left > 0 then lines[#lines + 1] = { text = ("%d more"):format(left), kind = "dim", band = false } end
	if #items > 0 then lines[#lines + 1] = { text = "Total", value = money(up), kind = "title" } end
	local coming = 0
	for i, a in ipairs(sold) do
		if i == 1 then lines[#lines + 1] = { text = "SOLD", value = "pays", kind = "head" } end
		coming = coming + pays(a)
		lines[#lines + 1] = { text = itemName(a.id) or WAIT, icon = C_Item.GetItemIconByID(a.id), rule = i > 1, band = false }
		lines[#lines + 1] = { text = "", band = true, cells = { WC.Style.Count(a.units), nil, nil, money(pays(a)) } }
	end
	if #sold > 1 then lines[#lines + 1] = { text = "Total", value = money(coming), kind = "title" } end
end
function behind.bids(lines)
	-- one column, the bid (an auction is one of its item)
	lines.striped, lines.cols = true, { { title = "bid" } }
	local function line(b)
		return { text = b.link and C_Item.GetItemInfo(b.link) or itemName(b.id) or WAIT, icon = C_Item.GetItemIconByID(b.id), cells = { money(b.bid or 0) } }
	end
	local leading, outbid, unseen = bidRuns()
	local sum = 0
	for _, b in ipairs(leading) do sum = sum + (b.bid or 0) end
	local runs = { { label = "LEADING", items = leading, pictured = true, line = line,
		total = #leading > 1 and { text = "Total", value = money(sum), kind = "title" } or nil } }
	if #outbid > 0 then runs[#runs + 1] = { label = "OUTBID", items = outbid, pictured = true, line = line } end
	if #unseen > 0 then runs[#runs + 1] = { label = "NOT SEEN", items = unseen, pictured = true, line = line } end
	layRuns(lines, runs)
end
function behind.buying(lines)
	itemTable(lines, "limit")
	local function line(o) return itemLine(o.id, nil, o.units, o.limit and money(o.limit) or nil) end
	local runs = {}
	for _, run in ipairs(X.offered()) do runs[#runs + 1] = { label = run.label, items = run.rows, pictured = true, line = line } end
	runs[#runs + 1] = { label = "WANTED", items = X.wanted(), pictured = true, line = line }
	layRuns(lines, runs)
end
function behind.inbox(lines)
	local letters, more, at = WC.Mail.Letters()
	if not letters or #letters == 0 then
		lines[1] = { text = WC.MailPlaces.inbox.summary(), kind = "dim" }
		return
	end
	lines.striped, lines.cols = true, { { title = "from" } }
	layRuns(lines, { { label = at and "LAST CHECKED" or "INBOX", items = letters, line = function(m)
		return { text = m.subject ~= "" and m.subject or "(No subject)", cells = { m.sender or "?" }, wrap = false }
	end } })
	if more > 0 then lines[1].value = ("%d of %d loaded"):format(#letters, #letters + more) end
end
function behind.errands(lines)
	layRuns(lines, { { label = "OPEN", items = houseErrands(), line = function(e)
		local why = WC.Errands.FailedWhy(e)
		-- one line an errand (its words cut where they are long: the errand's own row says them whole)
		return { text = e.text or WAIT, value = why or progressWords(WC.Errands.Progress(e)), kind = why and "bad" or nil, wrap = false }
	end } })
end
function counter.panel(t, item)
	local lines = {}
	if item and behind[item.key] then behind[item.key](lines) end
	t:Lines(lines)
end

-- the tab lives in the Agent's window (OptionalDeps): with the Agent off there is no tab, never an error
if WC.Companion and WC.Companion.AddTab then
	WC.Companion.AddTab("Counter", function(p)
		-- what the tab's places show changes with the plans, the purchases and posts, the reads, the
		-- errands (Buy's wanted), the house, the mail, the bags (Sell's rows) and the gold
		tool = WC.ToolPage(p, counter, "Counter",
			{ "INPUT_MODE", "AUCTION_PLAN_CHANGED", "AH_BUY", "AH_BOUGHT", "AH_LOOK", "AH_BIDS", "AH_CANCEL", "AUCTION_POSTED", "AUCTION_POST_ENDED", "AUCTION_POST", "MARKET_SCAN",
				"ERRANDS_CHANGED", "MAIL_TAKE", "MAIL_SEND", "MAIL_COMMAND" },
			{ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "OWNED_AUCTIONS_UPDATED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "MAIL_INBOX_UPDATE", "PLAYER_MONEY",
				"BAG_UPDATE_DELAYED", "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
				-- (what an item is, come from the game: a row waiting on it, "Loading")
				"ITEM_KEY_ITEM_INFO_RECEIVED",
				-- (what the cursor holds: the Send slots' press, Attach, Swap or Take)
				"MAIL_SEND_INFO_UPDATE", "CURSOR_CHANGED" })
		X.tool = tool
		X.MouseControls(p,tool)
		-- a link from the Compendium's item page into Sell with the cursor on that item
		if WC.Companion.Opens then
			WC.Companion.Opens("selling", function(key, came)
				tool:Linked(came, selling)
				if WC.Mouse() and key and planEntry(key) then
					tool:Push(sellPlace(key))
				else
					tool.chosen = key and ("sell:" .. tostring(key)) or nil
					tool:Draw()
				end
				WC.Companion.ShowTab("Counter")
			end)
			WC.Companion.Opens("buy", function(id, came)
				tool:Linked(came, X.BuyPlace(id))
				WC.Companion.ShowTab("Counter")
			end)
		end
	end)
end

-- the countdown: once a second while the Counter shows, the Scan row's words alone (and why it
-- cannot press, the wait's seconds, for the legend); a Draw only when the door turns pressable
local countdown, since = CreateFrame("Frame"), 0
countdown:SetScript("OnUpdate", function(_, elapsed)
	since = since + elapsed
	if since < 1 then return end
	since = 0
	if not (tool and tool.page.scroll:IsVisible() and tool:Top() == counter) then return end
	for _, it in ipairs(tool.items or {}) do
		if it.key == "scan" then
			local words = scanWords()
			local can, why = Mk().CanScan()
			if can ~= (it.cant == nil) then return tool:Later() end
			it.cant = why
			if words ~= it.detail then
				it.detail = words
				local row = tool.list:RowOf("scan")
				if row then row:SetLines(it.name, words) end
			end
			return
		end
	end
end)

