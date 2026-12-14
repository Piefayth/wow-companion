-- dev-load: never (the mounted counter owns the trading controls and their listeners)
-- The Counter tab, the place of every service (player/research/window-information-design-2026-12-04.md,
-- section 3). Scan is a command. Sell and Buy open at the house, Send at the mailbox.
-- Posts, Bids and Inbox can also show the last read away. Refresh asks for posts and bids.
-- Sell keeps the stock list beside the selected item's form. Cross holds to post, left and
-- right step the asking price, and More offers Set up, Hold back and Refresh. The form
-- edits the price, quantity, starting bid and length. Returning to the list keeps the item.
-- The live ladder, deposit and proceeds are shown beside the stock. A warning from the
-- house requires another press with its own terms.
local B = WC.AuctionBuy
local X = WC.AuctionBuying
local ago = X.ago
local function T() return WC.Trade end
local function Mk() return WC.Market end
local function money(c) return WC.Style.Money(c or 0) end
local function open() return Mk().Open() ~= nil end
-- every place's header says the player's gold, as Blizzard's window always shows it: the band's
-- state, the place's own word before it
local function gold() return money(GetMoney()) end
local function house() return Mk().Open() or Mk().Home() end
local itemName = WC.ItemName
local K = WC.Kept("AuctionCounter")
local MINE = WC.Style.GOLD -- the player's own auction on a ladder: gold, never a colour box
-- the doors' pictures: icon art
local SELLING_ICON, COLLECT_ICON = [[Interface\Icons\INV_Misc_Coin_01]], [[Interface\Icons\INV_Letter_15]]

-- a link's version (Market.Version, the one definition: its bonus IDs, "" with none); nil with no link
local function versionOf(link) return link and Mk().Version(link) or nil end
-- Only a completed search supplies the competition at the counter. Away, Posts
-- can show the dated scan. Exact keys already identify the version.
local function ladder(id, version, as, l, status)
	if open() then
		if not status and not T().Looking(as) then l = T().Fresh(as, WC.ReadModel.FRESH) end
		if not l then return {}, status or "Not checked", 0, "unavailable" end
		X.Expires(l)
		local bids = 0
		for _, b in ipairs(l.bids or {}) do bids = bids + b.units end
		return B.FromLook(l.rows), l.full and "live" or "incomplete", bids, l.full and "ready" or "partial"
	end
	local scan = Mk().Latest(house())
	if not scan or as ~= id and not version then return {}, "Not checked", 0, "unavailable" end
	local rungs, bids = B.FromScan(scan.items[id], nil, version)
	return rungs, ago(scan.taken), bids, "snapshot"
end
local function band(id)
	local e = Mk().Evidence(house(), id)
	if not e then return nil end
	local lo, hi = e.normal, e.sold or e.normal
	if lo and hi and lo > hi then lo, hi = hi, lo end
	return lo, hi, e
end

-- the chart and the ladder beside a row: the reason for its price
local function reason(id, asking, lines, version, as, l, status, stock)
	local reads = {}
	for _, r in ipairs(Mk().Series(house(), id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
	if l and l.full then WC.ChartQuote(reads, l, house(), id) end
	X.tool:ShowChart(#reads > 0)
	if #reads > 0 then
		X.tool.chart:Plot(reads, asking, nil, 14 * 86400, time(), false)
	end
	local rungs, age, bidOnly, source = ladder(id, version, as, l, status)
	lines[#lines + 1] = { text = "ON THE HOUSE", value = age, kind = "head" }
	if source == "unavailable" then return lines end
	-- six rungs where the panel has the lines for them and the facts under them (its label, yours,
	-- up to six facts); in a lower panel the far rungs go first, never the facts
	local RUNGS = math.max(1, math.min(6, X.tool:LinesFit() - 8))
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
			bar = r.units / most, mark = r.mine and MINE or nil,
			pick = stock and { key = stock .. ":" .. r.each, run = function()
				if X.tool.chosen == "sell:" .. stock then WC.AuctionAsking(stock, r.each); X.tool:Draw() end
			end } }
		shown = shown + 1
	end
	if asking and not placed then lines[#lines + 1] = yoursLine() end
	if #rungs == 0 and bidOnly == 0 then
		local words = source == "partial" and "No buyout seen" or "None up"
		lines[#lines + 1] = { text = words, kind = "dim" }
	end
	if bidOnly > 0 then lines[#lines + 1] = { text = "Bid only", count = "x" .. WC.Style.Count(bidOnly) } end
	if asking and not stock then
		local cheaper, equal = B.Depth(rungs, asking)
		local suffix = source == "snapshot" and " at scan (all sellers)" or source == "partial" and " seen" or ""
		lines[#lines + 1] = { text = "Cheaper" .. suffix, value = WC.Style.Count(cheaper) }
		if equal > 0 then lines[#lines + 1] = { text = "At your price" .. suffix, value = WC.Style.Count(equal) } end
	end
	return lines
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
	return X.Inspect("sell:" .. e.key, e.id, key, as, again)
end
-- where a kind's post stands, said on the page it is pressed on (never in chat: the press is a
-- quiet one) -> words (the press's, while a press would do something now), state (its row's own
-- word), wait (what the row began is out: its post, the read of its listings), cant (why a press
-- cannot act now: the press's own question, WC.AuctionCanPost).
-- A queued selection waits even if its previous check was seconds ago.
local function postState(row, chosen)
	local e, asking = row.e, row.asking
	local p = row.posting
	if p and p.state ~= "warned" then return nil, row.right, true end
	local _, as = lookOf(e)
	local fresh = T().Fresh(as)
	if fresh and fresh.full == false and not T().Looking(as) then return nil, "No answer" end
	local unread = open() and (row.check == "reading" or T().Looking(as) or not fresh)
	if unread and not p then
		if row.check ~= "reading" and T().LookFailed(as) and not T().Looking(as) then return nil, "No answer" end
		if chosen or T().Looking(as) then return nil, "Reading", true end
		return nil
	end
	local can, why = WC.AuctionCanPost(e)
	if not can then return nil, nil, nil, why end
	local sum = money(asking * e.q)
	if p then return ("Post %d anyway for %s"):format(e.q, sum), "House warns" end
	return ("Post %d for %s"):format(e.q, sum)
end
local RETRY_LOOK = { words = "Retry listings", fn = function(row) wantSell(row.e, true) end }
local function postTerms(e, each)
	return table.concat({ house() or "", e.key, e.link or "", e.identity or "", e.bag or "", e.slot or "", e.q, each, e.length, WC.AuctionBid(e.key) or 0, e.deposit or "?" }, "\0")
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
local function sellPanel(t, row)
	local e = row.e
	local asking = WC.AuctionAsking(e.key) or row.look and e.p
	local lines = reason(e.id, (e.post or e.unpriced) and asking or nil, {}, versionOf(e.link), select(2, lookOf(e)), row.look, row.check, e.key)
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

-- Each stock item owns its draft. Both inputs edit the same price, bid, quantity and length.
K.sales = K.sales or {}
local sales = K.sales
local function draft(key)
	local d = sales[key]
	if not d then
		d = { price = { 3 }, bid = { 3 }, errors = {} }
		sales[key] = d
	end
	return d
end
local function saleFields(t, row)
	local e, key = row.e, row.e.key
	local sale = draft(key)
	local asking = WC.AuctionAsking(key) or row.look and e.p or 0
	local function amount(id, name, have, set, options)
		options.validate = function(i, n, total)
			local ok = n and n == math.floor(n) and n >= 0 and (i == 1 or n < 100)
				and total >= (options.zero and 0 or 1) and total < 2 ^ 53 and (not options.below or total < options.below)
			sale.errors[id .. i] = not ok and ("Check " .. name:lower()) or nil
			return ok
		end
		return WC.MoneyRow(t, id, name, have, set, sale[id], options)
	end
	local fields = { amount("price", "Price", asking, function(to) WC.AuctionAsking(key, to) end,
		{ stepWords = "Price", step = row.step }) }
	local max = e.max or e.q
	local function setUnits(n)
		sale.units, sale.errors.units = tostring(n), nil
		WC.AuctionUnits(key, n)
	end
	local function typeUnits()
		WC.ToolType(t, "units", sale.units or tostring(e.q), function(text)
			local now = planEntry(key)
			local n = text:match("^%d+$") and tonumber(text)
			if now and n and n >= 1 and n <= (now.max or now.q) then setUnits(n)
			else sale.units, sale.errors.units = text, "Check quantity" end
		end)
	end
	local function stepUnits(dir) setUnits(math.max(1, math.min(max, e.q + dir))) end
	fields[#fields + 1] = WC.Row.Field { key = "units", name = "Quantity", right = ("of %d"):format(max),
		widget = { type = "number", text = sale.units or tostring(e.q), onClick = typeUnits, onWheel = function(dir) stepUnits(dir); t:Draw() end },
		stepWords = "Quantity", step = stepUnits, action = WC.CanType() and { words = "Type", fn = typeUnits } }
	if e.commodity == false and asking > 0 then
		local bid = WC.AuctionBid(key)
		fields[#fields + 1] = amount("bid", "Starting bid", bid or asking, function(n) WC.AuctionBid(key, n > 0 and n or false) end,
			{ right = bid and money(bid) or "none", zero = true, below = asking, stepWords = "None",
				step = function(dir) if dir < 0 then WC.AuctionBid(key, false) end end })
	end
	local lengths = T().Lengths()
	fields[#fields + 1] = WC.Row.Field { key = "length", name = "Length", right = tostring(lengths[e.length] or ""):lower(),
		widget = { type = "choices", names = lengths, chosen = e.length, pick = function(i) WC.AuctionLasts(key, i) end },
		stepWords = "Length", step = function(dir) WC.AuctionLasts(key, math.max(1, math.min(#lengths, e.length + dir))) end }
	for _, v in ipairs(e.commodity ~= true and otherVersions(e) or {}) do
		local label = versionName(e.id, v.bonus)
		fields[#fields + 1] = WC.Row.Field { key = "version:" .. v.bonus, name = label, right = "Scan: " .. money(v.cheapest) }
	end
	fields[#fields + 1] = WC.Row.Command { key = "post", name = row.action and row.action.hold and row.action.words or "Post",
		e = e, action = row.action and row.action.hold and row.action or row.action and row.action.cant and { cant = row.action.cant } }
	return fields
end
local function setUp() X.tool:EnterForm() end
local function holdBack(it) WC.AuctionMark(it.e.key, "hold") end
local PUT_BACK = { words = "Put back", fn = function(it) WC.AuctionMark(it.e.key, "post") end }
local SET_UP = { words = "Set up", fn = setUp }
local SELL_MENU = { { "Set up", setUp, form = true }, { "Hold back", holdBack } }
local function postRow(it) WC.AuctionPost(it.e.key) end
local function standing(row, chosen)
	local e, asking = row.e, row.asking
	local words, state, wait, cant = postState(row, chosen)
	local sale = sales[e.key]
	local invalid
	if sale then
		local max = e.max or e.q
		invalid = sale.units and (not tonumber(sale.units) or tonumber(sale.units) > max) and "Check quantity" or select(2, next(sale.errors))
	end
	cant = invalid or cant or (words and not e.deposit and "Deposit") or (words and not e.link and "Reading")
	row.right = state or money(asking)
	if state == "No answer" then
		row.action = RETRY_LOOK
	else
		cant = cant or (not words and not wait and "Reading")
		row.action = { words = words or "Post", wait = wait, cant = cant, expect = postTerms(e, asking) .. tostring(row.posting and row.posting.n or ""), secure = true, hold = WC.HOLD, ready = T().Ready, fn = postRow }
	end
end

-- what a door of the house says away from it
local AWAY = "At the auction house"
local selling = K.selling or { id = "selling", title = "Sell", empty = "Nothing to sell",
	icon = function() return SELLING_ICON end, closed = function() return not open() end,
	hidden = X.StopInspecting }
-- The header totals the stock already read for this draw.
local sellPlan = {}
local function checkNextSell()
	if not (open() and not T().Looking()) then return end
	local tool = X.tool
	if not (tool and tool:Top() == selling and tool.page.scroll:IsVisible()) then return end
	for _, e in ipairs(sellPlan) do
		if e.checking then
			local key, as = lookOf(e)
			if as and not T().Fresh(as) and not T().LookFailed(as) and not T().Looking(as) then
				T().Look(e.id, function() if X.tool then X.tool:Later() end end, key)
				return as
			end
		end
	end
end
function selling.head()
	local n, total, checking, failed = 0, 0, 0, 0
	for _, e in ipairs(sellPlan) do
		if e.post then n, total = n + 1, total + (WC.AuctionAsking(e.key) or e.p) * e.q
		elseif e.checking then checking = checking + 1
		elseif e.failed then failed = failed + 1 end
	end
	if n > 0 and checking > 0 then
		return gold(), ("%d to post   %s   %d checking"):format(n, money(total), checking)
	elseif n > 0 then
		return gold(), ("%d to post   %s"):format(n, money(total))
	elseif checking > 0 then
		return gold(), ("Checking %d"):format(checking)
	elseif failed > 0 then
		return gold(), ("%d no answer"):format(failed)
	end
	return gold(), "None to post"
end
function selling.items()
	sellPlan = WC.AuctionPlan()
	local posting = T().Posting()
	-- each row under its own heading: grouped by what the heading says (unchecked stock stays under
	-- CHECKING and unanswered queries under NO ANSWER, never under NO PRICE or HELD BACK)
	local runs = { post = {}, checking = {}, failed = {}, unpriced = {}, held = {} }
	for _, e in ipairs(sellPlan) do
		local asking = WC.AuctionAsking(e.key) or e.p
		-- The stock row and its form share the same post terms.
		local row = WC.Row.Thing { verbRows = 2, key = "sell:" .. e.key, name = (e.q > 1 and "%s x%d" or "%s"):format(e.name or itemName(e.id), e.q),
			icon = { file = C_Item.GetItemIconByID(e.id) }, tip = e.link or "item:" .. e.id, e = e }
		if e.post then
			runs.post[#runs.post + 1] = row
			row.asking, row.right = asking, money(asking)
			row.posting = posting and posting.link == e.link and posting or nil
			if row.posting and posting.state ~= "warned" then
				local total = posting.total
				row.right = "Posting"
				if total then
					-- A 1 is narrower than the other digits. Reserve the full digit count.
					local suffix = " of " .. total
					row.right = "Posting " .. (posting.made or 0) .. suffix
					row.rightSample = "Posting " .. ("9"):rep(#tostring(total)) .. suffix
				end
			end
			row.step = function(dir) WC.AuctionAsking(e.key, stepPrice(e, asking, dir)) end
			row.stepWords, row.menu = "Price", SELL_MENU
		elseif e.checking then
			runs.checking[#runs.checking + 1] = row
			local _, as = lookOf(e)
			row.right = (e.why == "reading listings" or T().Looking(as)) and "Reading" or "Waiting"
			row.action = { words = "Post", wait = true }
		elseif e.failed then
			runs.failed[#runs.failed + 1] = row
			row.right = "No answer"
			row.action = RETRY_LOOK
		elseif e.unpriced then
			-- Start on the price field when the house has no price.
			runs.unpriced[#runs.unpriced + 1] = row
			-- a version: none of it in the read, whatever its other versions are
			if otherVersions(e) then row.right = "none up" end
			row.action = SET_UP
			row.step = function(dir) WC.AuctionAsking(e.key, stepPrice(e, asking or 0, dir)) end
		else
			-- held back: one compact line, the reason beside the name; cross puts it back (a row
			-- that acts is never dim), one the house does not take cannot be
			row.detail = e.why
			row.inline = true
			runs.held[#runs.held + 1] = row
			if e.blocked then row.action = { cant = select(2, WC.AuctionCanPost(e)) } else row.right, row.action = "held", PUT_BACK end
		end
	end
	local out = {}
	for _, r in ipairs({ { runs.post, "TO POST" }, { runs.checking, "CHECKING" }, { runs.failed, "NO ANSWER" }, { runs.unpriced, "NO PRICE" }, { runs.held, "HELD BACK" } }) do
		for i, row in ipairs(r[1]) do
			if i == 1 then row.label = r[2] end
			out[#out + 1] = row
		end
	end
	-- each named as a row to post is, its price, or that the house refused it
	for i, v in ipairs(WC.AuctionVisit()) do
		local id = v.link and tonumber(v.link:match("item:(%d+)"))
		local q = v.q or 1
		out[#out + 1] = WC.Row.Fact { key = "posted:" .. i, name = (q > 1 and "%s x%d" or "%s"):format(itemName(v.link), q),
			icon = { file = id and C_Item.GetItemIconByID(id) }, tip = v.link, right = v.ok and money(v.each) or "refused", disabled = true,
			label = i == 1 and "POSTED THIS VISIT" or nil }
	end
	return out
end
function selling.resolve(row, chosen)
	if chosen and row.e then
		local _, as = lookOf(row.e)
		if row.e.failed and not T().Looking(as) then
			row.look, row.check = nil, "no answer"
			row.step = false
			row.right, row.action = "No answer", RETRY_LOOK
		else
			row.look, row.check = wantSell(row.e)
			if row.e.checking then
				row.step = false
				row.right = (row.check == "reading" or row.e.why == "reading listings" or T().Looking(as)) and "Reading" or "Waiting"
			elseif row.e.failed then
				row.step = false
				row.right, row.action = "Reading", { words = "Retry listings", wait = true }
			elseif not row.look then
				row.step = false
				if row.e.unpriced then row.right = row.check == "reading" and "Reading" or "No answer" end
			end
		end
	elseif row.e and row.e.checking then
		local key, as = lookOf(row.e)
		if open() and not T().Looking() and as and not T().Fresh(as) and not T().LookFailed(as) then
			local tool = X.tool
			if tool and tool:Top() == selling and tool.page.scroll:IsVisible() then
				T().Look(row.e.id, function() if X.tool then X.tool:Later() end end, key)
			end
		end
		row.right = (row.e.why == "reading listings" or T().Looking(as)) and "Reading" or "Waiting"
	end
	if row.asking then standing(row, chosen) end
end
function selling.panel(t, item)
	checkNextSell()
	if not (item and item.e) then
		X.StopInspecting()
		return t:Lines({})
	end
	if item.e.post or item.e.unpriced then
		t:Form(item.ident, item.e.name or itemName(item.e.id), saleFields(t, item))
	end
	sellPanel(t, item)
end
-- what was typed for a kind's post is the panel's while Sell is shown
function selling.leave() X.StopInspecting(); wipe(sales) end
function selling.verbs(t)
	return { { label = "Refresh", disabled = not t:Chosen() and "Select an item" or nil, run = function()
		local it = t:Chosen()
		if it and it.e then wantSell(it.e, true) end
	end } }
end

-- Posts -------------------------------------------------------------------------------------------
local yours = K.yours or { hidden = X.StopInspecting, leave = X.StopInspecting, id = "yours", title = "Posts", empty = "None up",
	icon = function() return [[Interface\Icons\INV_Scroll_03]] end }
-- a listing's look: its auction's own item key, the exact version up -> key, as
local function auctionLook(a) return a.key, a.key and T().As(a.key) or a.id end
function X.PostDepth(a, request)
	local key, as = auctionLook(a)
	if request and open() and not T().Looking() and not T().Fresh(as) and not T().LookFailed(as) then
		T().Look(a.id, function() X.tool:Later() end, key)
	end
	local rungs, age, _, source = ladder(a.id, versionOf(a.link), as)
	if source == "unavailable" then
		if T().Looking(as) then return "Checking" end
		return T().LookFailed(as) and "Retry" or "Unchecked"
	end
	local n, equal = B.Depth(rungs, a.each)
	local words = WC.Style.Count(n)
	if source == "snapshot" then return words .. " at scan", age .. " (all sellers)" end
	if source == "partial" then return words .. " seen", "Incomplete" end
	return words, equal > 0 and (WC.Style.Count(equal) .. " at your price") or nil
end
function yours.head() return gold() end
function yours.verbs(t)
	return { { label = "Refresh", disabled = not open() and "Not at the auction house" or nil,
		run = function()
			if not open() then return end
			T().AskOwned()
			local it = t:Chosen()
			if it and it.a and it.a.status == "active" then
				local key, as = auctionLook(it.a)
				X.Inspect(it.key, it.a.id, key, as, true)
			end
		end } }
end
local function span(s) return s < 3600 and ("%d min"):format(math.floor(s / 60)) or ("%d h"):format(math.floor(s / 3600)) end
local function named(a) return (a.units > 1 and "%s x%d" or "%s"):format(itemName(a.link or a.id), a.units) end
local function cancelToken(a, fee)
	if a and a.status == "active" and type(fee) == "number" then
		return table.concat({ house(), a.auction, a.id, a.link or "", a.units, a.each, a.deposit or "?", fee }, ":")
	end
end
-- A row's key is its own: an auction is one listing up, but every part of it sold is a row of the
-- house's list under the same auctionID (a commodity bought in parts: five sold rows of one Murloc
-- Eye auction shared a key and the cursor could not step past the first, 2026-12-09). A sale is its
-- auction, units and total, and its count among sales the same in all three.
function yours.items()
	local up, sold, status = B.Posts(house())
	yours.empty = status or "None up"
	local out, sales = {}, {}
	for i, a in ipairs(up) do
		local row = WC.Row.Thing { key = "auction:" .. a.auction, name = named(a),
			right = money(a.each), icon = { file = C_Item.GetItemIconByID(a.id) }, tip = a.link or "item:" .. a.id, a = a }
		local can, why, live, fee = T().CanCancel(a.auction)
		local terms = can and cancelToken(live, fee)
		local cant = not open() and "Away" or not terms and (why or "Fee unavailable") or nil
		row.action = { cant = cant, words = fee and ("Cancel for " .. money(fee)) or "Cancel", hold = WC.HOLD, secure = true,
			expect = terms, fn = function()
				local ready, _, current, cost = T().CanCancel(a.auction)
				if ready and terms and cancelToken(current, cost) == terms then T().Cancel(a.auction) end
			end }
		local cheaper, note = X.PostDepth(a)
		row.detail = "Cheaper: " .. cheaper
		if note then row.detail = row.detail .. " · " .. note end
		row.label = i == 1 and "ACTIVE" or nil
		out[#out + 1] = row
	end
	for i, a in ipairs(sold) do
		local sale = ("sold:%d:%d:%d"):format(a.auction, a.units, a.total)
		sales[sale] = (sales[sale] or 0) + 1
		out[#out + 1] = WC.Row.Thing { key = sale .. ":" .. sales[sale], name = named(a), label = i == 1 and "SOLD" or nil,
			detail = money(a.total) .. " gross", right = money(a.expected), icon = { file = C_Item.GetItemIconByID(a.id) },
			tip = a.link or "item:" .. a.id, a = a }
	end
	return out
end

function yours.panel(t, item)
	if not (item and item.a) then
		X.StopInspecting()
		return t:Lines(#t.items > 0 and { { text = "Select a listing." } } or {})
	end
	local a = item.a
	if a.status == "sold" then
		X.StopInspecting()
		local lines = { { text = "Sold", value = money(a.total) }, { text = "Cut", value = money(a.total - a.expected) },
			{ text = "Expected", value = money(a.expected), kind = "title" } }
		if a.each then lines[#lines + 1] = { text = "Each", value = money(a.each) } end
		if a.left then lines[#lines + 1] = { text = "Left", value = span(a.left) } end
		return t:Lines(lines)
	end
	local key, as = auctionLook(a)
	local look, status = X.Inspect(item.key, a.id, key, as)
	local cost = open() and C_AuctionHouse.GetCancelCost(a.auction)
	local lines = { { text = "Total", value = money(a.total or a.each * a.units) } }
	-- The cancellation fee is separate from the deposit lost; never estimate the latter.
	if cost and cost > 0 then lines[#lines + 1] = { text = "Cancel fee", value = money(cost) } end
	if a.deposit ~= nil then lines[#lines + 1] = { text = "Deposit forfeited", value = money(a.deposit) }
	elseif open() then lines[#lines + 1] = { text = "Cancelling forfeits the deposit." } end
	reason(a.id, a.each, lines, versionOf(a.link), as, look, status)
	if a.left then lines[#lines + 1] = { text = "Left", value = span(a.left) } end
	t:Lines(lines)
end

-- Bids ----------------------------------------------------------------------------------------------
-- The player's bids as the house last listed them (WC.Trade.Bids: Market asks the house as it opens
-- and after each bid taken; away, the list as last read, its age in the band): the auctions the
-- player's bid still leads under LEADING, those another's bid is over under OUTBID, each the item
-- with the high bid. Cross on an outbid auction enters its bid form.
-- Beside a row: whose the high bid is, the least the next may be, the buyout, the time left, and the
-- item itself.
local BID_ICON = [[Interface\Icons\INV_Misc_Coin_04]]
local bidsPlace = K.bidsPlace or { id = "bids", title = "Bids", empty = "None", icon = function() return BID_ICON end }
function bidsPlace.head()
	local read = T().Bids(house())
	return gold(), read and ago(read.at) or "never read"
end
local bidID, bidItem, bidHouse, bidOrder
function bidsPlace.verbs()
	return { { label = "Refresh", disabled = not open() and "Away" or nil, run = function() if open() then T().AskBids() end end } }
end
function bidsPlace.items()
	local out = {}
	local bids = B.Bids(house())
	bidsPlace.empty = bids.status or "None"
	for k, run in ipairs(bids.runs) do
		for i, b in ipairs(run) do
			-- its own version's name where the house gave its link (two versions of one item read alike)
			out[#out + 1] = WC.Row.Thing { key = "bid:" .. b.auctionID, name = itemName(b.link or b.id),
				right = b.bid and money(b.bid) or WC.Style.UNKNOWN, icon = { file = C_Item.GetItemIconByID(b.id) }, tip = b.link or "item:" .. b.id, b = b,
				action = not b.mine and not b.unseen and not b.ended and { words = "Bid", cant = not open() and "Away" or nil, fn = function() X.tool:EnterForm() end } or nil,
				label = i == 1 and B.BID_LABEL[k] or nil }
		end
	end
	return out
end
function bidsPlace.panel(t, item)
	local b = item and item.b
	if not b then return t:Lines({}) end
	if b.ended then return t:Lines({ { text = "Outbid" } }) end
	if b.unseen then
		-- a bid of the record the house's list does not name: its sum and age, and that no more is known
		return t:Lines({ { text = "Your bid", value = b.bid and money(b.bid) or WC.Style.UNKNOWN }, { text = "Made", value = ago(b.at) },
			{ text = "Outcome", value = "not seen" } })
	end
	if open() and not b.mine then
		if bidID ~= b.auctionID or bidItem ~= b.id or bidHouse ~= house() then
			bidID, bidItem, bidHouse, bidOrder = b.auctionID, b.id, house(), X.ListingOrder(b.id, b.auctionID)
		end
		bidOrder.form(t, item, b)
	end
	local lines = { { text = "High bid", value = b.bid and money(b.bid) or WC.Style.UNKNOWN },
		{ text = b.mine and "Yours" or "Another's", kind = b.mine and "good" or "bad" } }
	if b.minBid then lines[#lines + 1] = { text = "Least bid", value = money(b.minBid) } end
	if (b.buyout or 0) > 0 then lines[#lines + 1] = { text = "Buyout", value = money(b.buyout) } end
	local band = b.left and _G["AUCTION_TIME_LEFT" .. (b.left + 1)]
	if band then lines[#lines + 1] = { text = "Left", value = band } end
	t:Lines(lines)
end

-- The Counter -------------------------------------------------------------------------------------
local counter = K.counter or { id = "counter", title = "Counter" }
-- the auction plan as the front's draw built it (its doors are laid, then its panel: one build a draw,
-- where the door and the panel's two runs each walked the bags and asked the house their own)
local frontPlan = {}
-- the Scan row's words: the server's 15 minutes counted down to the second (WC.Market.ScanWait,
-- Market's own record of the last scan asked, across the account); whether it presses now is
-- Market's to say (CanScan). A scan being read is the page's bar alone (counter.progress), never this
-- row's words too.
local function scanWords()
	local own = Mk().Latest(house(), true)
	local wait = math.ceil(Mk().ScanWait())
	local mine = own and ago(own.taken) or "never"
	local state = Mk().ScanState and Mk().ScanState()
	if state and state.house == house() and state.reason then mine = state.reason end
	if wait > 0 then return ("%s   next in %d:%02d"):format(mine, math.floor(wait / 60), wait % 60) end
	return mine
end
local function scan() Mk().Scan() end
function counter.verbs()
	return { { label = "Refresh", disabled = not open() and "At the auction house" or nil, run = function()
		T().AskOwned()
		T().AskBids()
	end } }
end
function counter.head()
	-- away from the house, the age of its newest read, whoever made it (which house, and that it is
	-- open, is the band's house light: Market's banner)
	local any = Mk().Latest(house())
	return gold(), not open() and (any and ago(any.taken) or "never") or nil
end
-- a scan being read: how far along, in Market's stages (its listings, its gear's links, its records);
-- asked and not answered yet, said so on an empty bar
function counter.progress()
	local done, total, stage, stages = Mk().Reading()
	if done and not total then return 0, 1, "Scan asked" end
	if done then return done, total, nil, stage, stages end
end
function counter.items()
	-- Sell's rows by where they stand there: to post, with no price, held back (a door that said
	-- "none" over two rows held back read as the bags' items missing from Sell, the player, 2026-12-06)
	frontPlan = WC.AuctionPlan()
	local post, about, checking, failed, unpriced, held = 0, 0, 0, 0, 0, 0
	for _, e in ipairs(frontPlan) do
		if e.post then post, about = post + 1, about + (WC.AuctionAsking(e.key) or e.p) * e.q
		elseif e.checking then checking = checking + 1
		elseif e.failed then failed = failed + 1
		elseif e.unpriced then unpriced = unpriced + 1
		else held = held + 1 end
	end
	local sells = {}
	if post > 0 then sells[#sells + 1] = ("%d to post"):format(post) end
	if checking > 0 then sells[#sells + 1] = ("%d to check"):format(checking) end
	if failed > 0 then sells[#sells + 1] = ("%d no answer"):format(failed) end
	if unpriced > 0 then sells[#sells + 1] = ("%d no price"):format(unpriced) end
	if held > 0 then sells[#sells + 1] = ("%d held back"):format(held) end
	local posts, active = B.PostSummary(house())
	-- the player's records (Posts, Bids, Inbox) open to read anywhere; Sell and Buy only at the house and
	-- Send only at a mailbox (the player, 2026-12-08: away "a bunch of labels just change to 'not here'";
	-- an item looked up away is the Compendium's): away they are dim doors, saying where they open, as
	-- is Scan when it cannot scan (dim: no stop, no click)
	local box, atHouse = WC.Mail.Open(), open()
	local out = { WC.Row.Command { key = "scan", name = "Scan", label = "AT THE HOUSE",
		icon = { file = [[Interface\Icons\INV_Misc_Spyglass_02]] }, detail = scanWords(), action = { words = "Scan", secure = true, fn = scan, cant = select(2, Mk().CanScan()) } } }
	out[#out + 1] = WC.Row.Door { key = "selling", name = "Sell", detail = not atHouse and AWAY or #sells > 0 and table.concat(sells, ", ") or "none",
		right = atHouse and post > 0 and money(about) or nil, icon = { file = SELLING_ICON }, dest = atHouse and { place = selling } or nil, disabled = not atHouse }
	out[#out + 1] = WC.Row.Door { key = "yours", name = "Posts", detail = posts,
		right = active and active > 0 and tostring(active) or nil, icon = { file = [[Interface\Icons\INV_Scroll_03]] }, dest = { place = yours } }
	local bids, bidding = B.Bids(house()), {}
	if #bids.leading > 0 then bidding[#bidding + 1] = ("%d leading"):format(#bids.leading) end
	if #bids.outbid > 0 then bidding[#bidding + 1] = ("%d outbid"):format(#bids.outbid) end
	if #bids.pending > 0 then bidding[#bidding + 1] = ("%d not seen"):format(#bids.pending) end
	if bids.status then bidding[#bidding + 1] = bids.status end
	out[#out + 1] = WC.Row.Door { key = "bids", name = "Bids", detail = #bidding > 0 and table.concat(bidding, ", ") or "None",
		right = bids.total > 0 and money(bids.total) or nil, icon = { file = BID_ICON }, dest = { place = bidsPlace } }
	-- its count as its siblings': what was bought this visit (a door with no line under its name stood
	-- thinner than the rest, the player, 2026-12-05)
	local bought = #X.boughtThisVisit()
	out[#out + 1] = WC.Row.Door { key = "buying", name = "Buy", detail = not atHouse and AWAY or bought > 0 and ("%d bought"):format(bought) or "none",
		icon = { file = [[Interface\Icons\INV_Misc_Bag_10]] }, dest = atHouse and { place = X.front } or nil, disabled = not atHouse }
	-- the mailbox's doors (MailPlaces.lua): the one inbox (live at a mailbox, as last read away) and Send
	local MP = WC.MailPlaces
	if MP then
		out[#out + 1] = WC.Row.Door { key = "inbox", name = "Inbox", label = "AT THE MAILBOX", icon = { file = COLLECT_ICON }, dest = { place = MP.inbox },
			detail = MP.inbox.summary() }
		-- every door has its line of state: Send's is its active draft, who it is to and what it carries;
		-- after our own Send succeeds (d.kept with nothing else entered), it reads "none"
		local d, draft = WC.Mail.draft, {}
		local carried = box and #WC.Mail.Attached() or 0
		local started = d and (not d.kept or d.subject ~= "" or d.body ~= "" or d.money > 0 or carried > 0)
		if started and d.to ~= "" then draft[#draft + 1] = d.to end
		if carried > 0 then draft[#draft + 1] = ("%d attached"):format(carried) end
		out[#out + 1] = WC.Row.Door { key = "send", name = "Send", icon = { file = [[Interface\Icons\INV_Letter_17]] }, dest = box and { place = MP.send } or nil, disabled = not box,
			detail = not box and "At a mailbox" or #draft > 0 and table.concat(draft, "   ") or "none" }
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
-- every door's panel (Sell, Posts, Bids, Buy, the Inbox): layRuns(lines, runs), runs = { { label,
-- value (beside the label), items, line = fn(item, k) -> its lines (one, or several: Posts' item over
-- its prices), pictured (its line carries a picture: taller than a row), high (fn(item, k) -> the
-- rows an item's lines take, where they are not one line), total (a line after it: a sum on its
-- rule) } ... }. In the table's rows (ToolPage's TableFit): the first label 2 with a table's titles
-- under it, each later label 1.75, a total 1 and its rule's room.
-- The most items a run shows is one number for all of them, the largest (eight at most) at which the
-- panel holds every run: found in one pass down from eight. A panel too low for every label with a
-- line under it (the window at its least) says each run as its label and how many it holds, one
-- line a run, as many runs as it has room for labels (ToolPage's HeadsFit).
local function layRuns(lines, runs)
	local fits, gap, pictured = X.tool:TableFit()
	-- When the first item would not fit, put the total on its heading.
	local compact
	local function rows(most)
		local sum = 0
		for i, r in ipairs(runs) do
			local shown = math.min(#r.items, most)
			sum = sum + (i > 1 and 1.75 or 1) + (shown > 0 and (r.cols or i == 1 and lines.cols) and 1 or 0) + (#r.items == 0 and 1 or 0)
				+ (shown < #r.items and 1 or 0) + (r.total and not compact and 1 + gap or 0)
			for k = 1, shown do sum = sum + (r.high and r.high(r.items[k], k) or r.pictured and pictured or 1) end
		end
		return sum
	end
	compact = rows(1) > fits
	local most = SHOWN
	while most > 0 and rows(most) > fits do most = most - 1 end
	if rows(most) > fits then
		lines.cols, lines.striped = nil, nil
		for i = 1, math.min(#runs, X.tool:HeadsFit()) do
			lines[#lines + 1] = { text = ("%s (%s)"):format(runs[i].label, WC.Style.Count(#runs[i].items)), kind = "head" }
		end
		return
	end
	for i, r in ipairs(runs) do
		local shown = math.min(#r.items, most)
		lines[#lines + 1] = { text = r.label, value = compact and r.total and r.total.value or r.value, kind = "head", cols = shown > 0 and (r.cols or i == 1 and lines.cols ~= nil) or nil }
		if #r.items == 0 then none(lines) end
		for k = 1, shown do
			for _, l in ipairs({ r.line(r.items[k], k) }) do lines[#lines + 1] = l end
		end
		if shown < #r.items then lines[#lines + 1] = { text = ("%d more"):format(#r.items - shown), kind = "dim" } end
		if r.total and not compact then lines[#lines + 1] = r.total end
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
	local room = math.floor((X.tool:TableFit())) - (#lines + 1) - 3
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
-- on a rule), the same part for Sell's door (TO POST) and Buy's (bought this visit). `last` names
-- the money column (nil: none). -> the line for an item.
local function itemTable(lines, last)
	lines.striped, lines.cols = true, { { title = "units" }, last and { title = last } or nil }
end
local function itemLine(id, name, units, value)
	return { text = name or itemName(id), icon = id and C_Item.GetItemIconByID(id) or nil,
		cells = { units and WC.Style.Count(units) or nil, value } }
end
function behind.selling(lines)
	itemTable(lines, "asking")
	-- what is to post, what still needs a live check, then what Sell holds that is not
	local posts, checking, rest, total = {}, {}, {}, 0
	for _, e in ipairs(frontPlan) do
		if e.post then
			posts[#posts + 1] = e
			total = total + (WC.AuctionAsking(e.key) or e.p) * e.q
		elseif e.checking then
			checking[#checking + 1] = e
		else
			rest[#rest + 1] = e
		end
	end
	local runs = { { label = "TO POST", items = posts, pictured = true,
		line = function(e) return itemLine(e.id, e.name, e.q, money((WC.AuctionAsking(e.key) or e.p) * e.q)) end,
		total = #posts > 1 and { text = "Total", value = money(total), kind = "title" } or nil } }
	if #checking > 0 then
		runs[#runs + 1] = { label = "TO CHECK", items = checking, pictured = true, line = function(e)
			return { text = e.name or itemName(e.id), icon = C_Item.GetItemIconByID(e.id), value = e.why == "reading listings" and "reading" or "open Sell" }
		end }
	end
	if #rest > 0 then
		runs[#runs + 1] = { label = "NOT TO POST", items = rest, pictured = true, line = function(e)
			return { text = e.name or itemName(e.id), icon = C_Item.GetItemIconByID(e.id), value = e.why }
		end }
	end
	layRuns(lines, runs)
end
-- Shared column widths, with a separate header for each financial state.
local UP_COLS = { { title = "up", side = "left" }, { title = "cheaper", side = "left" }, { title = "each", dim = true }, { title = "asking" } }
function behind.yours(lines)
	local active, sold, status, up, coming = B.Posts(house())
	if status then lines[1] = { text = status, kind = "dim" } return end
	lines.cols = UP_COLS
	local items, by = {}, {}
	for _, a in ipairs(active) do
		local _, as = auctionLook(a)
		local group = tostring(as) .. ":" .. (versionOf(a.link) or "")
		local of = by[group]
		if not of then
			of = { id = a.id, link = a.link, at = {} }
			by[group], items[#items + 1] = of, of
		end
		local p = of.at[a.each]
		if not p then
			p = { each = a.each, units = 0, auction = a }
			of.at[a.each], of[#of + 1] = p, p
		end
		p.units = p.units + a.units
	end
	for _, of in ipairs(items) do
		table.sort(of, function(a, b) return a.each < b.each end)
		of.sum = 0
		for _, p in ipairs(of) do of.sum = of.sum + p.each * p.units end
	end
	-- the panel's one part (layRuns): an item's lines are its header (a picture) and its rows, a
	-- header after the first on its rule
	local _, gap, pictured = X.tool:TableFit()
	local runs = { { label = "UP", items = items,
		high = function(of, k) return pictured + #of + (k > 1 and gap or 0) end,
		line = function(of, k)
			local out = { { text = itemName(of.link or of.id), icon = C_Item.GetItemIconByID(of.id),
				value = #of > 1 and money(of.sum) or nil, rule = k > 1, band = false } }
			for i, p in ipairs(of) do
				local before = X.PostDepth(p.auction, true)
				out[#out + 1] = { text = "", band = i % 2 == 1,
					cells = { WC.Style.Count(p.units), before, money(p.each), money(p.each * p.units) } }
			end
			return unpack(out)
		end,
		total = #items > 0 and { text = "Total", value = money(up), kind = "title" } or nil } }
	if #sold > 0 then
		runs[2] = { label = "SOLD", cols = { "sold", "each", "gross", "expected" }, items = sold,
			high = function(_, k) return pictured + 1 + (k > 1 and gap or 0) end,
			line = function(a, k)
				return { text = itemName(a.id), icon = C_Item.GetItemIconByID(a.id), rule = k > 1, band = false },
					{ text = "", band = true, cells = { WC.Style.Count(a.units), a.each and money(a.each) or "Not exact", money(a.total), money(a.expected) } }
			end,
			total = #sold > 1 and { text = "Total", value = money(coming), kind = "title" } or nil }
	end
	layRuns(lines, runs)
end
function behind.bids(lines)
	-- one column, the bid (an auction is one of its item)
	lines.striped, lines.cols = true, { { title = "bid" } }
	local function line(b)
		return { text = itemName(b.link or b.id), icon = C_Item.GetItemIconByID(b.id), cells = { b.bid and money(b.bid) or WC.Style.UNKNOWN } }
	end
	local bids = B.Bids(house())
	if bids.count == 0 then lines[1] = { text = bids.status or "None", kind = "dim" } return end
	local runs = {}
	for k, items in ipairs(bids.runs) do
		if #items > 0 then
			runs[#runs + 1] = { label = B.BID_LABEL[k], items = items, pictured = true, line = line,
				total = items == bids.leading and #items > 1 and { text = "Total", value = money(bids.total), kind = "title" } or nil }
		end
	end
	layRuns(lines, runs)
end
function behind.buying(lines)
	itemTable(lines, "paid")
	layRuns(lines, { { label = "BOUGHT THIS VISIT", items = X.boughtThisVisit(), pictured = true,
		line = function(t) return itemLine(t.id, nil, t.units or 1, money(t.total)) end } })
end
function behind.inbox(lines)
	local letters, more, at, status = WC.Mail.Letters()
	if status == "new" or not letters or #letters == 0 then
		lines[1] = { text = WC.MailPlaces.inbox.summary(), kind = "dim" }
		return
	end
	lines.striped, lines.cols = true, { { title = "from" } }
	layRuns(lines, { { label = at and "LAST CHECKED" or "INBOX", items = letters, line = function(m)
		return { text = m.subject ~= "" and m.subject or "(No subject)", cells = { m.sender or "?" }, wrap = false }
	end } })
	if more > 0 then lines[1].value = ("%d of %d loaded"):format(#letters, #letters + more) end
end
function counter.panel(t, item)
	local lines = {}
	if item and behind[item.key] then behind[item.key](lines) end
	t:Lines(lines)
end

-- Rebind the places above in place. The tab, its stack and its listeners live for the session.
K.selling, K.yours, K.bidsPlace = selling, yours, bidsPlace
if WC.Companion and WC.Companion.AddTab and not K.counter then
	K.counter = counter
	WC.Companion.AddTab("Counter", function(p)
		-- what the tab's places show changes with the plans, the purchases and posts, the reads, the
		-- house, the mail, the bags (Sell's rows) and the gold
		local tool = WC.ToolPage(p, counter, "Counter",
			{ "INPUT_MODE", "AUCTION_PLAN_CHANGED", "AH_BUY", "AH_BOUGHT", "AH_LOOK", "AH_BIDS", "AH_CANCEL", "AUCTION_POSTED", "AUCTION_POST_ENDED", "AUCTION_POST", "MARKET_SCAN",
				"MAIL_CHANGED", "MAIL_TAKE", "MAIL_SEND", "MAIL_COMMAND", "AH_OWNED", "MARKET_SCAN_STATE" },
			{ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "OWNED_AUCTIONS_UPDATED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "MAIL_INBOX_UPDATE", "PLAYER_MONEY",
				"BAG_UPDATE_DELAYED", "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
				-- (what an item is, come from the game: a row waiting on it, "Loading")
				"ITEM_KEY_ITEM_INFO_RECEIVED",
				-- (what the cursor holds: the Send slots' press, Attach, Swap or Take)
				"MAIL_SEND_INFO_UPDATE", "CURSOR_CHANGED" })
		X.tool = tool
		-- a link from the Compendium's item page into Sell with the cursor on that item, or into an item's
		-- Buy page: each only while the place can be stood in (its own closed())
		if WC.Companion.Opens then
			WC.Companion.Opens("selling", function(key, came)
				tool:Linked(came, selling)
				tool.chosen = key and ("sell:" .. tostring(key)) or nil
				tool:Draw()
				WC.Companion.ShowTab("Counter")
			end, function() return not selling.closed() end)
			WC.Companion.Opens("buy", function(id, came)
				tool:Linked(came, X.BuyPlace(id))
				WC.Companion.ShowTab("Counter")
			end, open) -- an item's Buy page stands only at the house (its closed())
			WC.Companion.Opens("counter", function(parsed, came)
				local kind = type(parsed) == "table" and parsed.kind or parsed
				local arg = type(parsed) == "table" and parsed.arg or nil
				if kind == "posts" then tool:Linked(came, yours)
				elseif kind == "bids" then tool:Linked(came, bidsPlace)
				elseif kind == "sell" and not selling.closed() then
					tool:Linked(came, selling)
					if arg then tool.chosen = "sell:" .. tostring(arg); tool:Draw() end
				elseif kind == "buy" and open() then
					tool:Linked(came, tonumber(arg) and X.BuyPlace(tonumber(arg)) or X.front)
				elseif kind == "inbox" and WC.MailPlaces and WC.MailPlaces.inbox then
					tool:Linked(came, WC.MailPlaces.inbox)
				elseif kind == "send" and WC.MailPlaces and WC.MailPlaces.send and not WC.MailPlaces.send.closed() then
					tool:Linked(came, WC.MailPlaces.send)
				else
					tool:Linked(came)
				end
				WC.Companion.ShowTab("Counter")
			end)
		end
	end, { combat = true })
end

-- Update the displayed countdown each second. Crossing the availability boundary
-- redraws the list so its cursor and command surface move together.
local since = 0
WC.KeptUpdate("AuctionCounter", function(_, elapsed)
	local tool = X.tool
	since = since + elapsed
	if since < 1 then return end
	since = 0
	if not (tool and tool.page.scroll:IsVisible()) then return end
	if X.expires and time() > X.expires then
		X.expires = nil
		tool:Later()
	end
	if tool:Top() ~= counter then return end
	for _, it in ipairs(tool.items or {}) do
		if it.key == "scan" then
			local words = scanWords()
			local _, why = Mk().CanScan()
			if (why == nil) ~= (it.action.cant == nil) then return tool:Later() end
			if words ~= it.detail or why ~= it.action.cant then
				-- Replace the displayed terms together. The source spec stays a snapshot.
				it.action = { words = "Scan", secure = true, fn = scan, cant = why }
				it.detail = words
				local row = tool.list:RowOf(it.ident)
				if row then row:SetLines(it.name, words) end
			end
			return
		end
	end
end)

