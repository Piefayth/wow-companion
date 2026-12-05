-- The Auction tab (player/research/window-information-design-2026-12-04.md, section 3): a counter,
-- then a conveyor. Its front is the Counter: doors in the order a visit goes, each with the count
-- that says whether it needs opening (Scan, Selling, Yours, Buying at the house; Collect at the
-- mailbox), and away from the house the same page answers "is it worth going", every number with its
-- age. Selling is the conveyor: the rows to post, cross posts the row (the player's press, the one
-- post path: WCAuctionPost, Trade.lua's WCAHPost), left and right move its price along the ladder of
-- the other sellers (AuctionBuy.lua's AskPlaces), square holds a row back or puts it back, and beside
-- the rows the reason for the price: the chart with the asking price through it, the ladder, how many
-- are ahead and how long they take to leave, the deposit and what the post pays. Yours is the player's
-- auctions with cancel (its cost said first); Collect what the mail holds of the house's (the mailbox's
-- own while it is open, MailModel.lua); Buying is AuctionBuying.lua. Every place is on the tab's
-- stack (WC.ToolPage), so the trail says where, circle says where it goes, and the cursor is the one
-- every press reads.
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

-- the ladder of one item as the house was last seen: a live look in the last minute, else the read
local function ladder(id)
	local l = open() and T().Fresh(id, 60)
	if l then return B.FromLook(l.rows), "live" end
	local scan = Mk().Latest(house())
	return B.FromScan(scan and scan.items[id]), ago(scan and scan.taken)
end
local function band(id)
	local e = Mk().Evidence(house(), id)
	if not e then return nil end
	local lo, hi = e.normal, e.sold or e.normal
	if lo and hi and lo > hi then lo, hi = hi, lo end
	return lo, hi, e
end

-- the chart and the ladder beside a row: the reason for its price
local function reason(id, asking, lines)
	local reads = {}
	for _, r in ipairs(Mk().Series(house(), id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
	tool:ShowChart(#reads > 0)
	if #reads > 0 then
		tool.chart:Plot(reads, asking)
		tool.chart:Range(14 * 86400, time(), false)
	end
	local rungs, age = ladder(id)
	lines[#lines + 1] = { text = "ON THE HOUSE", value = age, kind = "head" }
	local most = 1
	for i = 1, math.min(6, #rungs) do most = math.max(most, rungs[i].count) end
	local shown, placed = 0, false
	local function yoursLine() return { text = money(asking), count = "yours", lit = true, mark = MINE } end
	for _, r in ipairs(rungs) do
		if shown >= 6 then break end
		if asking and not placed and asking <= r.each then
			lines[#lines + 1] = yoursLine()
			placed, shown = true, shown + 1
		end
		lines[#lines + 1] = { text = money(r.each), count = "x" .. WC.Style.Count(r.count),
			bar = r.count / most, mark = r.mine and MINE or nil }
		shown = shown + 1
	end
	if asking and not placed then lines[#lines + 1] = yoursLine() end
	if #rungs == 0 then lines[#lines + 1] = { text = "None up", kind = "dim" } end
	if asking then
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

-- Selling ---------------------------------------------------------------------------------------
local selling = { id = "selling", title = "Selling", empty = "Nothing to sell",
	icon = function() return "Auctioneer", true end }
function selling.head()
	local n, total = 0, 0
	for _, e in ipairs(WC.AuctionPlan()) do
		if e.post then n, total = n + 1, total + (WC.AuctionAsking(e.key) or e.p) * e.q end
	end
	return gold(), n > 0 and ("%d to post   %s"):format(n, money(total)) or "None to post"
end
function selling.items()
	local plan = WC.AuctionPlan()
	local out, first = {}, { post = true, held = true }
	for _, e in ipairs(plan) do
		local asking = WC.AuctionAsking(e.key) or e.p
		local row = { key = "sell:" .. e.key, name = (e.q > 1 and "%s x%d" or "%s"):format(e.name or itemName(e.id) or WAIT, e.q),
			icon = C_Item.GetItemIconByID(e.id), e = e }
		if e.post then
			row.right = money(asking)
			row.label = first.post and "TO POST" or nil
			first.post = false
			if open() then
				row.press = { words = ("Post for %s"):format(money(asking * e.q)), secure = true, fn = function() WCAuctionPost(e.key) end }
			end
			row.square = { words = "Hold back", fn = function() WC.AuctionMark(e.key, "hold") end }
			row.step = function(dir)
				local rungs = ladder(e.id)
				local lo, hi = band(e.id)
				WC.AuctionAsking(e.key, B.AskStep(B.AskPlaces(rungs, lo, hi), asking, dir))
			end
			row.stepWords = "Price"
		else
			-- held back: one compact line, the reason beside the name
			row.detail = e.why
			row.inline = true
			row.dim = true
			row.label = first.held and "HELD BACK" or nil
			first.held = false
			if not e.blocked then
				row.press = { words = "Put back", fn = function() WC.AuctionMark(e.key, "post") end }
			end
		end
		out[#out + 1] = row
	end
	for i, v in ipairs(WC.AuctionVisit()) do
		out[#out + 1] = { key = "posted:" .. i, name = v.link or WAIT, detail = v.ok and ("posted x%d at %s"):format(v.q or 1, money(v.each))
			or "refused", dim = true, label = i == 1 and "POSTED THIS VISIT" or nil }
	end
	return out
end
function selling.panel(t, item)
	if not (item and item.e) then return t:Lines({}) end
	local e = item.e
	local asking = WC.AuctionAsking(e.key) or e.p
	local lines = reason(e.id, e.post and asking or nil, {})
	for _, l in ipairs(e.whyLines or {}) do lines[#lines + 1] = l end
	if e.deposit then lines[#lines + 1] = { text = "Deposit", value = money(e.deposit) } end
	if e.post then
		lines[#lines + 1] = { text = "You get", value = money(asking * e.q * (1 - (Mk().Cut(house()) or 0.05))) }
		local lengths = T().Lengths()
		if e.length and lengths[e.length] then lines[#lines + 1] = { text = ("Up for %s"):format(tostring(lengths[e.length]):lower()), kind = "dim" } end
	end
	t:Lines(lines)
end

-- Yours -------------------------------------------------------------------------------------------
local yours = { id = "yours", title = "Yours", empty = "None up",
	icon = function() return [[Interface\Icons\INV_Scroll_03]] end }
local function beaten(a)
	local rungs = ladder(a.id)
	for _, r in ipairs(rungs) do
		if not r.mine and r.each < a.each then return true end
	end
	return false
end
function yours.head()
	return gold(), open() and "live" or "as last read"
end
function yours.items()
	local runs = { beaten = {}, first = {}, out = {} }
	for _, a in ipairs(T().Listings()) do
		if a.status == "active" then
			local row = { key = "auction:" .. a.auction, name = (a.units > 1 and "%s x%d" or "%s"):format(itemName(a.id) or WAIT, a.units),
				right = money(a.each), icon = C_Item.GetItemIconByID(a.id), a = a }
			if open() then
				row.press = { words = "Cancel", secure = true, fn = function() WCAHCancel(a.auction) end }
			end
			local run = (a.left and a.left < 1800) and runs.out or (beaten(a) and runs.beaten or runs.first)
			run[#run + 1] = row
		end
	end
	local out = {}
	for _, r in ipairs({ { runs.beaten, "BEATEN" }, { runs.first, "FIRST IN LINE" }, { runs.out, "RUNNING OUT" } }) do
		for i, row in ipairs(r[1]) do
			if i == 1 then row.label = r[2] end
			out[#out + 1] = row
		end
	end
	return out
end
function yours.panel(t, item)
	if not (item and item.a) then return t:Lines({}) end
	local a = item.a
	local lines = reason(a.id, a.each, {})
	if a.left then
		lines[#lines + 1] = { text = "Left", value = a.left < 3600 and ("%d min"):format(math.floor(a.left / 60)) or ("%d h"):format(math.floor(a.left / 3600)) }
	end
	local cost = open() and C_AuctionHouse.GetCancelCost and C_AuctionHouse.GetCancelCost(a.auction)
	if cost then lines[#lines + 1] = { text = "Cancel costs", value = money(cost) } end
	t:Lines(lines)
end

-- Collect -------------------------------------------------------------------------------------------
local collect = { id = "collect", title = "Collect", empty = "Nothing waiting", layout = "full",
	icon = function() return "Mailbox", true end }
function collect.head()
	local w = T().Waiting()
	if w.unknown then return gold(), ("unknown   %s"):format(ago(w.asOf)) end
	return gold(), w.live and "live" or ago(w.asOf)
end
function collect.items()
	local w = T().Waiting()
	local out = {}
	if #w.rows > 0 then
		local row = { key = "all", name = "Take all", detail = ("%s and %d items"):format(money(w.money), #w.rows) }
		if T().MailOpen() then row.press = { words = "Take all", fn = function() WCMailCollect() end } end
		out[1] = row
	end
	local first = {}
	local LABEL = { sold = "SOLD", bought = "BOUGHT", back = "CAME BACK" }
	for i, r in ipairs(w.rows) do
		local row = { key = "mail:" .. i, name = (r.units and r.units > 1 and "%s x%d" or "%s"):format(r.name or (r.id and itemName(r.id)) or WAIT, r.units or 1),
			right = r.money and r.money > 0 and money(r.money) or nil, icon = r.id and C_Item.GetItemIconByID(r.id) or nil }
		if not first[r.kind] then row.label, first[r.kind] = LABEL[r.kind] or r.kind, true end
		out[#out + 1] = row
	end
	return out
end


-- The Counter -------------------------------------------------------------------------------------
local counter = { id = "counter", title = "Counter" }
-- the Scan door's words, and whether it presses now: the server's 15 minutes counted down to the
-- second (WC.Market.ScanWait, Market's own record of the last scan asked, across the account)
local function scanWords()
	local own = Mk().Latest(house(), true)
	local wait = math.ceil(Mk().ScanWait())
	local mine = own and ago(own.taken) or "never"
	if Mk().Reading() then return "reading", false end
	if wait > 0 then return ("%s   next in %d:%02d"):format(mine, math.floor(wait / 60), wait % 60), false end
	return mine, open()
end
local function scanRow()
	local row = { key = "scan", name = "Scan", icon = [[Interface\Icons\INV_Misc_Spyglass_02]] }
	local words, press = scanWords()
	row.detail = words
	if press then row.press = { words = "Scan", secure = true, fn = function() WCMarketScan() end } end
	return row
end
function counter.head()
	-- the house, and one age: its newest read, whoever made it (the Scan door says yours); at the
	-- house, that it is open
	local any = Mk().Latest(house())
	return gold(), ("%s   %s"):format(house(), open() and "open" or any and ago(any.taken) or "never read")
end
-- a scan being read: how far along
function counter.progress()
	local n, total = Mk().Reading()
	if n then return n, total or 0, total and ("%s of %s"):format(WC.Style.Count(n), WC.Style.Count(total)) or "Scan asked" end
end
function counter.items()
	local plan = WC.AuctionPlan()
	local post, about = 0, 0
	for _, e in ipairs(plan) do
		if e.post then post, about = post + 1, about + (WC.AuctionAsking(e.key) or e.p) * e.q end
	end
	local active, beat = 0, 0
	for _, a in ipairs(T().Listings()) do
		if a.status == "active" then
			active = active + 1
			if beaten(a) then beat = beat + 1 end
		end
	end
	local w = T().Waiting()
	local out = { scanRow() }
	out[1].label = "AT THE HOUSE"
	out[#out + 1] = { key = "selling", name = "Selling", detail = post > 0 and ("%d to post"):format(post) or "none",
		right = post > 0 and money(about) or nil, icon = "Auctioneer", atlas = true, go = selling, dim = post == 0 }
	out[#out + 1] = { key = "yours", name = "Yours", detail = active > 0 and ("%d up, %d beaten"):format(active, beat) or "none",
		right = active > 0 and tostring(active) or nil, icon = [[Interface\Icons\INV_Scroll_03]], go = yours, dim = active == 0 }
	out[#out + 1] = { key = "buying", name = "Buying",
		icon = [[Interface\Icons\INV_Misc_Bag_10]], go = X.front }
	out[#out + 1] = { key = "collect", name = "Collect", detail = w.unknown and ("unknown since %s"):format(ago(w.asOf)) or #w.rows > 0 and ("%d waiting"):format(#w.rows) or "none",
		right = w.money > 0 and money(w.money) or nil, icon = "Mailbox", atlas = true, go = collect, dim = #w.rows == 0, label = "AT THE MAILBOX" }
	return out
end
-- beside the doors, what is behind the one under the cursor (the Counter alone was barren, the
-- player, 2026-12-05): Scan's state, Selling's rows to post and their total, Yours' auctions up,
-- Buying's offers and wants, Collect's waiting mail; at most SHOWN of each
local SHOWN = 8
local behind = {}
local NONE = { selling = "None to post", yours = "None up", buying = "None offered or wanted", collect = "None waiting" }
function behind.scan(lines)
	local h = house()
	local own, any = Mk().Latest(h, true), Mk().Latest(h)
	lines[#lines + 1] = { text = "YOURS", value = own and ago(own.taken) or "never", kind = "head" }
	if own and own.items then
		local n = 0
		for _ in pairs(own.items) do n = n + 1 end
		lines[#lines + 1] = { text = "Items up", value = WC.Style.Count(n) }
	end
	if any and any ~= own then lines[#lines + 1] = { text = "Hourly prices", value = ago(any.taken) } end
end
function behind.selling(lines)
	local n, total = 0, 0
	for _, e in ipairs(WC.AuctionPlan()) do
		if e.post then
			local sum = (WC.AuctionAsking(e.key) or e.p) * e.q
			n, total = n + 1, total + sum
			if n == 1 then lines[#lines + 1] = { text = "TO POST", kind = "head" } end
			if n <= SHOWN then
				lines[#lines + 1] = { text = (e.q > 1 and "%s x%d" or "%s"):format(e.name or itemName(e.id) or WAIT, e.q), value = money(sum) }
			end
		end
	end
	if n > SHOWN then lines[#lines + 1] = { text = ("%d more"):format(n - SHOWN), kind = "dim" } end
	if n > 1 then lines[#lines + 1] = { text = "Total", value = money(total), kind = "title" } end
end
function behind.yours(lines)
	local n = 0
	for _, a in ipairs(T().Listings()) do
		if a.status == "active" then
			n = n + 1
			if n == 1 then lines[#lines + 1] = { text = "UP", kind = "head" } end
			if n <= SHOWN then
				lines[#lines + 1] = { text = (a.units > 1 and "%s x%d" or "%s"):format(itemName(a.id) or WAIT, a.units), value = money(a.each),
					kind = beaten(a) and "bad" or nil }
			end
		end
	end
	if n > SHOWN then lines[#lines + 1] = { text = ("%d more"):format(n - SHOWN), kind = "dim" } end
end
function behind.buying(lines)
	for _, run in ipairs({ { X.offered(), "OFFERED BY THE FUND", function(o) return ("x%d"):format(o.units), o.limit end },
		{ X.wanted(), "WANTED", function(w) return ("x%d"):format(w.units) end } }) do
		for i, o in ipairs(run[1]) do
			if i == 1 then lines[#lines + 1] = { text = run[2], kind = "head" } end
			if i <= SHOWN then
				local units, limit = run[3](o)
				lines[#lines + 1] = { text = ("%s %s"):format(itemName(o.id) or WAIT, units), value = limit and money(limit) or nil }
			end
		end
	end
end
function behind.collect(lines)
	local w = T().Waiting()
	local LABEL = { sold = "SOLD", bought = "BOUGHT", back = "CAME BACK" }
	local last
	for i, r in ipairs(w.rows) do
		if i > SHOWN then
			lines[#lines + 1] = { text = ("%d more"):format(#w.rows - SHOWN), kind = "dim" }
			break
		end
		if r.kind ~= last then
			lines[#lines + 1] = { text = LABEL[r.kind] or r.kind, kind = "head" }
			last = r.kind
		end
		lines[#lines + 1] = { text = (r.units and r.units > 1 and "%s x%d" or "%s"):format(r.name or (r.id and itemName(r.id)) or WAIT, r.units or 1),
			value = r.money and r.money > 0 and money(r.money) or nil }
	end
	if w.money > 0 and #w.rows > 1 then lines[#lines + 1] = { text = "Total", value = money(w.money), kind = "title" } end
end
function counter.panel(t, item)
	local lines = {}
	if item and behind[item.key] then behind[item.key](lines) end
	-- nothing behind it: said, never a blank column (it read as a failed load)
	if item and #lines == 0 then lines[1] = { text = NONE[item.key] or "None", kind = "dim" } end
	t:Lines(lines)
end

-- the tab lives in the Agent's window (OptionalDeps): with the Agent off there is no tab, never an error
if WC.Companion and WC.Companion.AddTab then
	WC.Companion.AddTab("Auction", function(p)
		tool = WC.ToolPage(p, counter, "Auction")
		X.tool = tool
		-- a link from the Compendium's item page into Selling with the cursor on that item
		if WC.Companion.Opens then
			WC.Companion.Opens("selling", function(key, came)
				tool:Linked(came, selling)
				tool.chosen = key and ("sell:" .. tostring(key)) or nil
				tool:Draw()
				WC.Companion.ShowTab("Auction")
			end)
			WC.Companion.Opens("buy", function(id, came)
				tool:Linked(came, X.BuyPlace(id))
				WC.Companion.ShowTab("Auction")
			end)
		end
	end)
end

-- the countdown: once a second while the Counter shows, the Scan row's words alone; a Draw only
-- when the door turns pressable (its press is the row's, laid by a Draw)
local countdown, since = CreateFrame("Frame"), 0
countdown:SetScript("OnUpdate", function(_, elapsed)
	since = since + elapsed
	if since < 1 then return end
	since = 0
	if not (tool and tool.page.scroll:IsVisible() and tool:Top() == counter) then return end
	for i, it in ipairs(tool.items or {}) do
		if it.key == "scan" then
			local words, press = scanWords()
			if press ~= (it.press ~= nil) then return tool:Later() end
			if words ~= it.detail then
				it.detail = words
				tool.list:Row(i):SetLines(it.name, words)
			end
			return
		end
	end
end)

local M = WC.Module("AuctionCounter")
for _, ev in ipairs({ "AUCTION_PLAN_CHANGED", "AH_BUY", "AH_BOUGHT", "AUCTION_POSTED", "AUCTION_POST_ENDED", "MARKET_SCAN" }) do
	M:On(ev, function() if tool then tool:Later() end end)
end
local events = CreateFrame("Frame")
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "OWNED_AUCTIONS_UPDATED", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE", "PLAYER_MONEY",
	"COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED" }) do
	events:RegisterEvent(e)
end
events:SetScript("OnEvent", function()
	if tool then tool:Later() end
end)
