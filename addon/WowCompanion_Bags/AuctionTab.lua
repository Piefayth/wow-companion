-- The Auction tab in the Companion window (with the Agent loaded): a counter, then a conveyor (the
-- window design, section 3, player/research/window-information-design-2026-12-04.md). Its front is
-- the Counter: a door for each job at the house in the order a visit goes, each with the count that
-- says whether it needs opening (Scan, Selling, Yours, Buying at the house, Collect at the mailbox), then
-- what happened since the player was last at the house, as lines. Scan: the house's newest read
-- (the player's own scan, or Blizzard's hourly data the watcher fetches) and the server's wait;
-- its press reads every listing of the house (WC.Market.Scan), the row counting as it goes. Yours: the player's auctions as
-- the house last sent them (beaten, first in line, running out), the same ladder beside them, cross
-- cancels (a secure button) and the panel says what that costs before it is pressed. Collect: what
-- the mail holds of the house's (sold, came back, since the last collect), Take all first. Buying
-- is AuctionBuyTab.lua's (finding from the newest read, buying from the live one), drawn on this
-- page's parts (WC.AuctionTabParts). Selling is the conveyor of WC.AuctionPlan
-- (AuctionPost.lua): TO POST (what is advised), HELD BACK (what the player's terms or the facts hold
-- back, each with its reason), POSTED THIS VISIT; beside the rows the reason for the price: the item's
-- reads as a chart (Core's WC.Chart) with the asking price drawn through it, the ladder of what is up
-- now (Market's newest read of the house) with the asking price standing in it, how many units are
-- ahead of it and how long they take to leave at the item's own rate, the deposit and what the post
-- pays. The pad (WindowKeys.lua): cross posts the row (a secure button, posting needs the player's
-- press; the cursor stays, so the next row is under the thumb), left and right move the asking price
-- along the ladder (just under the next seller up or down, past its ends the item's usual band),
-- square holds a row back or puts it back (the player's mark, WC.BagsEval.Mark), triangle the menu
-- (its page in the Compendium, the length, Refresh), circle back to the Counter.
if not (WC.Companion and WC.Companion.AddTab) then return end

local S = WC.Style
local M = WC.Module("AuctionTab")
local LIST, HEAD = 250, 30
local USUAL_DAYS = 14
-- the ladder beside a row's chart: its rows, a row's height, the price column's width
local LADDER, LADDER_ROW, PRICE_W = 6, 15, 78
-- each door's icon (the game's own)
local DOOR_ICON = { scan = [[Interface\Icons\INV_Misc_Spyglass_02]], selling = [[Interface\Icons\INV_Misc_Bag_08]],
	yours = [[Interface\Icons\INV_Misc_Note_01]], buying = [[Interface\Icons\INV_Misc_Coin_02]],
	collect = [[Interface\Icons\INV_Letter_15]] }
local money = WC.AuctionMoney
local page, list, content, detail, rows
local at = "counter" -- the place shown: "counter" or "selling"
local from -- a link's place under Selling (the Compendium's page that opened it), circle back to it
local plan, chosen, chosenRow, chosenEntry = {}, nil, nil, nil
local CANCEL = "WCAuctionCancelButton"
local cancelButton = CreateFrame("Button", CANCEL, UIParent, "SecureActionButtonTemplate")
cancelButton:SetAttribute("type", "macro")
cancelButton:SetAttribute("macrotext", "/run WCAHCancel(WCAuctionTabAuction())")
cancelButton:RegisterForClicks("AnyDown")
local POST = "WCAuctionPostButton"
local postButton = CreateFrame("Button", POST, UIParent, "SecureActionButtonTemplate")
postButton:SetAttribute("type", "macro")
postButton:SetAttribute("macrotext", "/run WCAuctionPost(WCAuctionTabChosen())")
postButton:RegisterForClicks("AnyDown")

local draw, newPlace
function WCAuctionTabChosen() return chosenEntry and chosenEntry.key end
function WCAuctionTabAuction() return chosenEntry and chosenEntry.auction end

-- an item's facts at the player's faction's house: the ladder of what is up in the newest read
-- ({ { each, count } } cheapest first), the usual band (the middle half of its cheapest prices over
-- USUAL_DAYS: the reads' 25th to 75th), units leaving a day, the reads for the chart
local function facts(id)
	local Mk = WC.Market
	local house = Mk.Home()
	local f = { ladder = {}, reads = {} }
	local latest = Mk.Latest(house)
	if latest then
		f.read = latest.taken
		local by = {}
		for count, buyout in (latest.items[id] or ""):gmatch(Mk.LISTING) do
			count, buyout = tonumber(count), tonumber(buyout)
			if count and buyout and count > 0 and buyout > 0 then
				local each = math.floor(buyout / count)
				by[each] = (by[each] or 0) + count
			end
		end
		for each, count in pairs(by) do f.ladder[#f.ladder + 1] = { each = each, count = count } end
		table.sort(f.ladder, function(a, b) return a.each < b.each end)
	end
	local lows, since = {}, (f.read or time()) - USUAL_DAYS * 86400
	for _, r in ipairs(Mk.Series(house, id)) do
		f.reads[#f.reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone }
		if r.taken >= since and r.low > 0 then lows[#lows + 1] = r.low end
	end
	table.sort(lows)
	if #lows > 0 then
		f.usualLo, f.usualHi = lows[math.floor((#lows - 1) * 0.25) + 1], lows[math.floor((#lows - 1) * 0.75) + 1]
	end
	local ev = Mk.Evidence(house, id)
	f.perDay = ev and ev.perDay
	return f
end

-- the asking prices left and right step through: just under each seller's price on the ladder,
-- and the usual band's ends past the ladder's; ascending, each once
local function steps(f)
	local out, seen = {}, {}
	local function add(v)
		v = math.max(1, math.floor(v))
		if not seen[v] then seen[v] = true out[#out + 1] = v end
	end
	if f.usualLo then add(f.usualLo) end
	for _, l in ipairs(f.ladder) do add(l.each - 1) end
	if f.usualHi then add(f.usualHi) end
	table.sort(out)
	return out
end
-- the next asking price from each in direction dir (1 up, -1 down), each itself at the ends
local function stepFrom(f, each, dir)
	local s = steps(f)
	if dir > 0 then
		for _, v in ipairs(s) do if v > each then return v end end
	else
		for i = #s, 1, -1 do if s[i] < each then return s[i] end end
	end
	return each
end
WC.AuctionSteps = { steps = steps, stepFrom = stepFrom } -- tools/test_auction_tab.py holds them

-- the units listed under the asking price (ahead of it in the queue of sellers)
local function ahead(f, each)
	local n = 0
	for _, l in ipairs(f.ladder) do if l.each < each then n = n + l.count end end
	return n
end

local function build(p)
	local parts = S.ListPage(p, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	rows = S.List(content, function(e)
		if at == "buying" then return WC.AuctionBuyTab.Enter(e) end
		if chosen ~= e.key then chosen = e.key draw() end
	end, function(e)
		if at == "buying" then return WC.AuctionBuyTab.Press(e) end
		if e.scan then
			M.scan()
		elseif e.door then
			at = e.door
			newPlace()
			if at == "buying" then WC.AuctionBuyTab.open() end
			draw()
		elseif e.take then
			WCMailCollect()
		end
	end, function() if WC.Window then WC.Window.Menu() end end)
	S.DetailHead(detail)
	detail.chart = WC.Chart(detail)
	detail.chart:SetPoint("TOPLEFT", detail.state, "BOTTOMLEFT", 0, -6)
	detail.chart:SetPoint("RIGHT", detail, "RIGHT", -4, 0)
	detail.chart:SetHeight(110)
	detail.lines = {}
	for i = 1, 10 do
		local fs = S.Font(detail, "GameFontHighlightSmall")
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
		detail.lines[i] = fs
	end
	-- the ladder: a heading, then the sellers up now in two columns (each price right-aligned, the
	-- units after it), the asking price's row lit across in bronze; under it the consequences as
	-- facts, their names in the labels' bronze
	local lad = { head = S.Heading(detail), rows = {}, facts = {} }
	lad.head:SetText("On the house now")
	lad.head:SetPoint("TOPLEFT", detail.chart, "BOTTOMLEFT", 2, -8)
	for i = 1, LADDER do
		local r = { price = S.Font(detail, "GameFontHighlight"), units = S.Font(detail, "GameFontHighlightSmall"),
			who = S.Font(detail, "GameFontHighlightSmall"), lit = detail:CreateTexture(nil, "BACKGROUND", nil, 2) }
		local y = -2 - (i - 1) * LADDER_ROW
		r.price:SetPoint("TOPRIGHT", lad.head, "BOTTOMLEFT", PRICE_W, y)
		r.price:SetJustifyH("RIGHT")
		r.units:SetPoint("TOPLEFT", lad.head, "BOTTOMLEFT", PRICE_W + 10, y - 1)
		r.who:SetPoint("TOPLEFT", lad.head, "BOTTOMLEFT", PRICE_W + 52, y - 1)
		r.lit:SetPoint("TOPLEFT", lad.head, "BOTTOMLEFT", -4, y + 2)
		r.lit:SetPoint("RIGHT", detail, "RIGHT", -2, 0)
		r.lit:SetHeight(LADDER_ROW)
		r.lit:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.22)
		lad.rows[i] = r
	end
	for i = 1, 4 do
		local f = { label = S.Font(detail, "GameFontNormalSmall", S.LABEL), value = S.Font(detail, "GameFontHighlightSmall") }
		f.label:SetJustifyH("RIGHT")
		f.label:SetWidth(PRICE_W)
		f.value:SetPoint("TOPLEFT", f.label, "TOPRIGHT", 10, 0)
		f.value:SetPoint("RIGHT", detail, "RIGHT", -4, 0)
		lad.facts[i] = f
	end
	detail.ladder = lad
end

-- the ladder block: the sellers up now with the asking price standing where it falls among them (its
-- row lit, words beside it), then the facts { { name, value } }; f nil hides it
local function ladder(f, each, units, words, facts_)
	local lad = detail.ladder
	lad.head:SetShown(f ~= nil)
	if not f then
		for _, r in ipairs(lad.rows) do r.price:Hide() r.units:Hide() r.who:Hide() r.lit:Hide() end
		for _, x in ipairs(lad.facts) do x.label:Hide() x.value:Hide() end
		return
	end
	local list_, mine = {}, false
	for _, l in ipairs(f.ladder) do
		if not mine and each <= l.each then
			mine = true
			list_[#list_ + 1] = { each = each, count = units, mine = true }
		end
		list_[#list_ + 1] = { each = l.each, count = l.count }
	end
	if not mine then list_[#list_ + 1] = { each = each, count = units, mine = true } end
	-- LADDER rows at most, always holding the asking price's, it as near their middle as the ends allow
	local at = 1
	for i, l in ipairs(list_) do if l.mine then at = i end end
	local from = math.max(1, math.min(at - math.floor(LADDER / 2), #list_ - LADDER + 1))
	local shownRows = 0
	for i, r in ipairs(lad.rows) do
		local l = list_[from + i - 1]
		r.price:SetShown(l ~= nil)
		r.units:SetShown(l ~= nil)
		r.who:SetShown(l ~= nil and l.mine)
		r.lit:SetShown(l ~= nil and l.mine)
		if l then
			shownRows = i
			r.price:SetText(money(l.each))
			r.units:SetText(S.GREY .. "x" .. l.count .. "|r")
			r.price:SetTextColor(unpack(l.mine and S.NAME_LIT or { 0.85, 0.85, 0.85 }))
			r.who:SetText(l.mine and words or "")
			r.who:SetTextColor(unpack(S.BRONZE_LIT))
		end
	end
	-- the facts under it, each its name right-aligned in the price column, its value beside
	local y = -2 - shownRows * LADDER_ROW - 8
	for i, x in ipairs(lad.facts) do
		local fact = facts_[i]
		x.label:SetShown(fact ~= nil)
		x.value:SetShown(fact ~= nil)
		if fact then
			x.label:ClearAllPoints()
			x.label:SetPoint("TOPRIGHT", lad.head, "BOTTOMLEFT", PRICE_W, y)
			x.label:SetText(fact[1])
			x.value:SetText(fact[2])
			y = y - math.max(x.value:GetStringHeight(), 12) - 5
		end
	end
end

local function say(lines)
	ladder(nil)
	-- under the chart when it shows, else straight under the head: never a gap where it would be
	local over = detail.chart:IsShown() and detail.chart or detail.state
	for i, fs in ipairs(detail.lines) do
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", over, "BOTTOMLEFT", over == detail.chart and 2 or 0, -6 - (i - 1) * 15)
		fs:SetPoint("RIGHT", detail, "RIGHT", -4, 0)
		fs:SetText(lines[i] or "")
		fs:SetShown(lines[i] ~= nil)
	end
end

-- what happened since the player was last at the house: what sold, ran out and was cancelled in
-- the trade record after the last close of the house (WowCompanionBagsDB.lastHouse)
local function since()
	local db = WowCompanionMarketDB
	local first, last = UnitName("player")
	local me = last and last ~= "" and (first .. " " .. last) or first
	local list_ = db and db.trades and db.trades[me] or {}
	local t0 = WowCompanionBagsDB and WowCompanionBagsDB.lastHouse or 0
	local sold, soldFor, expired, cancelled = 0, 0, 0, 0
	for _, t in ipairs(list_) do
		if (t.at or 0) > t0 then
			if t.ev == "sold" then sold, soldFor = sold + 1, soldFor + (t.total or 0)
			elseif t.ev == "expired" then expired = expired + 1
			elseif t.ev == "cancelled" then cancelled = cancelled + 1 end
		end
	end
	return sold, soldFor, expired, cancelled, t0
end

-- The Scan door: the house's newest read and the server's wait, one press scans the house open
-- now (WC.Market.Scan: every listing, read a slice a frame, the counter redrawn as it goes)
local function ago(t)
	local m = math.max(0, time() - (t or time())) / 60
	if m < 60 then return ("%d min ago"):format(math.floor(m + 0.5)) end
	if m < 48 * 60 then return ("%d h ago"):format(math.floor(m / 60 + 0.5)) end
	return ("%d days ago"):format(math.floor(m / 1440 + 0.5))
end
function M.scanLine()
	local Mk = WC.Market
	local n, total = Mk.Reading()
	if n then return total and ("reading, %s of %s"):format(S.Count(n), S.Count(total)) or "asked, waiting for the list" end
	local latest = Mk.Latest(Mk.Open() or Mk.Home())
	if not Mk.Open() then return latest and "scan at the house" or "never read; scan at the house" end
	local wait = Mk.ScanWait()
	if wait > 0 then return ("next scan in %d min"):format(math.ceil(wait / 60)) end
	return "scan now"
end
function M.scanFacts()
	local Mk = WC.Market
	local h = Mk.Open() or Mk.Home()
	local own, any = Mk.Latest(h, true), Mk.Latest(h)
	local lines = { ("The %s house"):format(h) }
	lines[#lines + 1] = own and ("Your newest scan %s, %s listings"):format(ago(own.taken), S.Count(own.n or 0)) or "No scan of yours kept"
	if any and any ~= own then
		lines[#lines + 1] = ("Blizzard's hourly prices %s, fetched on your PC even with the game closed"):format(ago(any.taken))
	end
	lines[#lines + 1] = "A scan reads every listing: prices now, and what sold since the last."
	lines[#lines + 1] = "The server allows one in 15 minutes across your characters."
	return lines
end
local function follow()
	if not WC.Market.Reading() then return draw() end
	draw()
	C_Timer.After(0.5, follow)
end
function M.scan()
	if WCMarketScan() then follow() end
end

local function drawCounter()
	list.header:SetText("Counter")
	local n, total = 0, 0
	for _, e in ipairs(plan) do
		if e.post then n, total = n + 1, total + e.q * (WC.AuctionAsking(e.key) or e.p) end
	end
	local up, beaten, asked = 0, 0, 0
	for _, a in ipairs(M.mine()) do
		up, asked = up + 1, asked + a.total
		if a.beaten then beaten = beaten + 1 end
	end
	local offers, spend = 0, 0
	for _, o in ipairs(M.offers()) do offers, spend = offers + 1, spend + o.room * o.limit end
	local wanted = WC.AuctionBuyTab and #WC.AuctionBuyTab.wanted() or 0
	local mail, mailMoney = M.mail()
	local newest = WC.Market.Latest(WC.Market.Open() or WC.Market.Home())
	local doors = { { scan = true, key = "door:scan", name = "Scan", icon = "scan", line = M.scanLine(),
		count = newest and ago(newest.taken):gsub(" ago", "") or "never", work = true },
		{ door = "selling", key = "door:selling", name = "Selling", icon = "selling", count = n,
		line = n > 0 and ("to post, about %s"):format(money(total)) or "nothing to post" },
		{ door = "yours", key = "door:yours", name = "Yours", icon = "yours", count = up,
		line = up > 0 and ("up, %d beaten, %s asked"):format(beaten, money(asked)) or (WC.Market.Open() and "none up" or "read at the house") },
		{ door = "buying", key = "door:buying", name = "Buying", icon = "buying", count = offers + wanted, work = offers + wanted == 0,
		line = offers + wanted > 0 and ("%d offered by the fund, %d wanted"):format(offers, wanted) or "find and buy anything on the house" },
		{ door = "collect", key = "door:collect", name = "Collect", icon = "collect", count = #mail,
		line = #mail > 0 and ("to take, %s"):format(money(mailMoney)) or "nothing waiting" } }
	local keys = {}
	for i, d in ipairs(doors) do keys[i] = d.key end
	local at_ = rows:Pick(keys, chosen)
	chosen = doors[at_].key
	local found
	for i, d in ipairs(doors) do
		local b = rows:Row(i)
		b.entry = d
		-- a door with nothing behind it is still a stop, dimmed (the design, 3.2)
		local idle = not d.work and d.count == 0
		b:SetIcon(DOOR_ICON[d.icon])
		if b.icon then b.icon:SetDesaturated(idle) b.icon:SetAlpha(idle and 0.6 or 1) end
		b:SetLines(idle and (S.GREY .. d.name .. "|r") or d.name, S.GREY .. d.line .. "|r")
		b:SetRight(d.work and (S.GREY .. d.count .. "|r") or (idle and "" or tostring(d.count)))
		b:SetChosen(chosen == d.key)
		if chosen == d.key then found = b end
	end
	rows:Label(1, "At the house")
	rows:Label(5, "At the mailbox")
	content:SetHeight(math.max(1, -rows:Lay(#doors, 0, 2)))
	chosenRow, chosenEntry = found, nil
	detail.chart:Hide()
	detail:ShowHead(true)
	local latest = WC.Market.Latest(WC.Market.Home())
	detail.title:SetText(WC.Market.Open() and "You are at the house" or "Away from the house")
	detail.state:SetText(S.GREY .. (latest and ("Prices read %s"):format(date("%b %d %H:%M", latest.taken) or "") or "No read of the house yet") .. "|r")
	if (chosen or "door:scan") == "door:scan" then return say(M.scanFacts()) end
	local sold, soldFor, expired, cancelled, t0 = since()
	if t0 > 0 then
		say({ "Since you were last here", ("Sold %d for %s    Ran out %d    Cancelled %d"):format(sold, money(soldFor), expired, cancelled),
			S.GREY .. (date("%b %d %H:%M", t0) or "") .. "|r" })
	else
		say({ "Nothing recorded from an earlier visit yet." })
	end
end

local function drawSelling()
	list.header:SetText(from and ("%s  >  Selling"):format(from.trail[#from.trail]) or "Counter  >  Selling")
	-- the runs: to post, held back, posted this visit; each a label, never a stop
	local toPost, held, done = {}, {}, {}
	for _, e in ipairs(plan) do
		if e.post then toPost[#toPost + 1] = e else held[#held + 1] = e end
	end
	for k = #WC.AuctionVisit(), 1, -1 do
		local v = WC.AuctionVisit()[k]
		done[#done + 1] = { key = "posted:" .. k, link = v.link, name = v.link, posted = v }
	end
	-- the rows in their order, the choice by key, else by position (one cursor)
	local order, keys = {}, {}
	for _, run in ipairs({ toPost, held, done }) do
		for _, e in ipairs(run) do order[#order + 1] = e keys[#keys + 1] = e.key end
	end
	local found = order[rows:Pick(keys, chosen) or 0]
	chosen = found and found.key
	chosenRow, chosenEntry = nil, found
	local i = 0
	local function row(e, line)
		i = i + 1
		local b = rows:Row(i)
		b.entry = e
		b:SetLines(e.name or e.link or "?", line)
		b:SetChosen(e == found)
		if e == found then chosenRow = b end
	end
	local first = i + 1
	for _, e in ipairs(toPost) do
		local each = WC.AuctionAsking(e.key) or e.p
		row(e, S.WHITE .. (e.q > 1 and ("x%d  %s each"):format(e.q, money(each)) or money(each)) .. "|r")
	end
	if i >= first then rows:Label(first, "To post") end
	first = i + 1
	for _, e in ipairs(held) do row(e, S.GREY .. (e.why or "") .. "|r") end
	if i >= first then rows:Label(first, "Held back") end
	first = i + 1
	for _, e in ipairs(done) do
		local v = e.posted
		row(e, (v.ok and S.GOOD .. "posted|r " or S.BAD .. "refused|r ") .. S.GREY .. ("x%d  %s"):format(v.q or 0, money(v.each or 0)) .. "|r")
	end
	if i >= first then rows:Label(first, "Posted this visit") end
	content:SetHeight(math.max(1, -rows:Lay(i, 0, 2)))
	local e = found
	detail:ShowHead(e ~= nil)
	if not e then
		detail.chart:Hide()
		detail.empty:SetText("Nothing left to post.")
		say({})
		return
	end
	detail.title:SetText(e.link)
	if e.posted then
		detail.chart:Hide()
		detail.state:SetText(S.GREY .. "Posted this visit|r")
		say({})
		return
	end
	local f = facts(e.id)
	local each = WC.AuctionAsking(e.key) or e.p
	detail.state:SetText(e.blocked and (S.BAD .. "Can't post: " .. e.blocked .. "|r") or e.post and (S.GOOD .. "To post|r") or (S.GREY .. "Held back: " .. (e.why or "") .. "|r"))
	detail.chart:Show()
	detail.chart:Plot(f.reads, each, nil)
	detail.chart:Range(USUAL_DAYS * 86400)
	local n = ahead(f, each)
	local wait
	if f.perDay and f.perDay > 0 then
		local hours = n / f.perDay * 24
		wait = ("%d units, about %s at %d a day"):format(n,
			hours < 48 and ("%d hours"):format(math.floor(hours + 0.5)) or ("%d days"):format(math.floor(hours / 24 + 0.5)), math.floor(f.perDay + 0.5))
	else
		wait = ("%d units; how fast it leaves is not known"):format(n)
	end
	say({})
	ladder(f, each, e.q, "yours", { { "Ahead", wait }, { "Deposit", e.deposit and money(e.deposit) or "known at the house" },
		{ "You get", money(e.q * each * (1 - WC.BagsEval.Cut())) } })
end

-- a page of rows in runs beside a panel: runs { { label, rows = { entry } } }, panel(e) its lines
local function drawRuns(title, runs, empty, panel)
	list.header:SetText(title)
	local order, keys = {}, {}
	for _, run in ipairs(runs) do
		for _, e in ipairs(run.rows) do order[#order + 1] = e keys[#keys + 1] = e.key end
	end
	local found = order[rows:Pick(keys, chosen) or 0]
	chosen, chosenEntry, chosenRow = found and found.key, found, nil
	local i = 0
	for _, run in ipairs(runs) do
		if #run.rows > 0 then
			rows:Label(i + 1, run.label)
			for _, e in ipairs(run.rows) do
				i = i + 1
				local b = rows:Row(i)
				b.entry = e
				b:SetLines(e.name, e.line)
				b:SetChosen(e == found)
				if e == found then chosenRow = b end
			end
		end
	end
	content:SetHeight(math.max(1, -rows:Lay(i, 0, 2)))
	detail:ShowHead(found ~= nil)
	if not found then
		detail.chart:Hide()
		detail.empty:SetText(empty)
		say({})
		return
	end
	detail.title:SetText(found.link or found.name)
	panel(found)
end

-- the player's auctions up, as the house last sent them: { key, auction, id, link, units, total,
-- each, left, beaten (units listed cheaper in the newest read), deposit (its post's) }
function M.mine()
	local out = {}
	local deposits = {}
	local db = WowCompanionMarketDB
	for _, list_ in pairs(db and db.trades or {}) do
		for _, t in ipairs(list_) do if t.ev == "posted" and t.auction then deposits[t.auction] = t.deposit end end
	end
	for _, a in ipairs(WC.Trade.Listings()) do
		if a.status == "active" then
			local f = facts(a.id)
			local under = ahead(f, a.each)
			out[#out + 1] = { key = "auction:" .. a.auction, auction = a.auction, id = a.id, link = a.link, name = a.link or ("item " .. a.id),
				units = a.units, total = a.total, each = a.each, left = a.left, beaten = under > 0 and under or nil, deposit = deposits[a.auction] }
		end
	end
	return out
end
-- the fund's open plans with room to buy: { key, id, room (units), limit (each), plan }
function M.offers()
	local out = {}
	local L, T = WC.TradeLedger, WC.Trade
	local who = T.Fund and T.Fund()
	local list_ = who and WowCompanionMarketDB.trades and WowCompanionMarketDB.trades[who]
	if not (L and list_) then return out end
	for _, pos in ipairs(L.Positions(list_)) do
		local room = not pos.closed and (pos.plan.units or 0) - ((pos.facts and pos.facts.bought) or 0) or 0
		if room > 0 and pos.plan.limit then
			out[#out + 1] = { key = "offer:" .. pos.pos, buy = true, id = pos.id, room = room, limit = pos.plan.limit, plan = pos.plan,
				name = select(2, C_Item.GetItemInfo(pos.id)) or ("item " .. pos.id) }
		end
	end
	return out
end
-- what the mail holds of the house's (WC.Trade.Waiting: the mailbox's own while it is open, else
-- the record's): { { key, kind, name, units, total } }, its money, whether it is the mailbox's own
function M.mail()
	local w = WC.Trade.Waiting()
	local out = {}
	for k, r in ipairs(w.rows) do
		local name_ = r.name or (r.id and select(2, C_Item.GetItemInfo(r.id))) or ("item " .. tostring(r.id))
		out[#out + 1] = { key = "mail:" .. k, kind = r.kind, name = name_, units = r.units, total = r.money or 0, at = w.asOf }
	end
	return out, w.money, w.live
end

local function drawYours()
	local beaten, first, ending = {}, {}, {}
	for _, a in ipairs(M.mine()) do
		local words = a.units > 1 and ("x%d  %s each"):format(a.units, money(a.each)) or money(a.each)
		a.line = S.GREY .. words .. "|r"
		if (a.left or 0) > 0 and a.left < 1800 then
			a.line = S.GREY .. words .. "  under 30 min|r"
			ending[#ending + 1] = a
		elseif a.beaten then beaten[#beaten + 1] = a else first[#first + 1] = a end
	end
	drawRuns("Counter  >  Yours", { { label = "Beaten", rows = beaten }, { label = "First in line", rows = first }, { label = "Running out", rows = ending } },
		WC.Market.Open() and "None of yours is up." or "Your auctions are read at the house: open it to see them.", function(a)
		local f = facts(a.id)
		detail.state:SetText(S.GREY .. (a.beaten and ("%d listed cheaper"):format(a.beaten) or "first in line") .. "|r")
		detail.chart:Show()
		detail.chart:Plot(f.reads, a.each, nil)
		detail.chart:Range(USUAL_DAYS * 86400)
		local n = ahead(f, a.each)
		local facts_ = {}
		if f.perDay and f.perDay > 0 then
			local hours = n / f.perDay * 24
			facts_[#facts_ + 1] = { "Ahead", ("%d units, about %s"):format(n, hours < 48 and ("%d hours"):format(math.floor(hours + 0.5)) or ("%d days"):format(math.floor(hours / 24 + 0.5))) }
		else
			facts_[#facts_ + 1] = { "Ahead", ("%d units"):format(n) }
		end
		if a.left then facts_[#facts_ + 1] = { "Left", ("%d hours"):format(math.floor(a.left / 3600 + 0.5)) } end
		facts_[#facts_ + 1] = { "Cancel", a.deposit and ("returns it by mail, keeps the %s deposit"):format(money(a.deposit))
			or "returns it by mail, keeps its deposit" }
		say({})
		ladder(f, a.each, a.units, "yours", facts_)
	end)
end

local function drawCollect()
	local sold, back = {}, {}
	local mail, total = M.mail()
	for _, m in ipairs(mail) do
		if m.kind == "sold" then
			m.line = S.GREY .. ("x%d  %s  %s"):format(m.units or 0, money(m.total), ago(m.at)) .. "|r"
			sold[#sold + 1] = m
		else
			m.line = S.GREY .. (m.kind == "bought" and ("bought x%d"):format(m.units or 0) or ("came back x%d"):format(m.units or 0)) .. "|r"
			back[#back + 1] = m
		end
	end
	local all = {}
	if #mail > 0 then all[1] = { key = "take", take = true, name = "Take all", line = S.WHITE .. ("%s and %d more"):format(money(total), #back) .. "|r" } end
	drawRuns("Counter  >  Collect", { { label = nil, rows = all }, { label = "Sold", rows = sold }, { label = "Came back", rows = back } },
		"Nothing of the house's waits in the mail.", function(m)
		detail.chart:Hide()
		detail.state:SetText(S.GREY .. (m.take and "At a mailbox: everything the house sent" or m.kind) .. "|r")
		say({ m.take and "Cross takes every auction invoice's money and items." or ("%s %s"):format(m.name, ago(m.at)) })
	end)
end

local function drawPlace()
	if at == "counter" then return drawCounter() end
	if at == "yours" then return drawYours() end
	if at == "collect" then return drawCollect() end
	if at == "buying" then return WC.AuctionBuyTab.Draw() end
	drawSelling()
end
draw = function()
	if not (page and page:IsVisible()) then return end
	plan = WC.AuctionPlan()
	for _, r in ipairs(rows.rows) do
		r.entry = nil
		r:SetIcon(nil)
		r:SetRight(nil)
	end
	drawPlace()
	-- the choice moved without the cursor (its row left, a new place): the pointer follows it, so
	-- cross is only ever the press of the row it is on
	if rows.moved then
		rows.moved = nil
		if WC.Window and WC.Window.AimPage then WC.Window.AimPage() end
	end
end
-- a new place: its first row chosen, the pointer sent there
newPlace = function()
	chosen = nil
	rows:Reset()
end

-- the asking price along the ladder (left and right on Selling)
local function step(dir)
	if at == "buying" then return WC.AuctionBuyTab.Step(dir) end
	local e = chosenEntry
	if at ~= "selling" or not e or e.posted then return end
	WC.AuctionAsking(e.key, stepFrom(facts(e.id), WC.AuctionAsking(e.key) or e.p, dir))
	draw()
end

-- where a link came from is told, and circle goes back to it
local function back()
	if at == "buying" and WC.AuctionBuyTab.pop() then return draw() end
	if at == "selling" and from then
		local f = from
		from, at = nil, "counter"
		return f.back()
	end
	at = "counter"
	newPlace()
	draw()
end

-- the Compendium (an item's page's "in your bags") opens Selling on that item, itself beneath
if WC.Companion.Opens then
	WC.Companion.Opens("selling", function(id, came)
		at, from = "selling", came
		newPlace()
		for _, e in ipairs(WC.AuctionPlan()) do if e.id == id then chosen = e.key break end end
		if WC.Companion.ShowTab then WC.Companion.ShowTab("Auction") end
		draw()
	end)
end

-- Triangle: its page in the Compendium, its mark, Refresh
local function menu()
	if at == "buying" then return WC.AuctionBuyTab.Menu() end
	local out = {}
	local e = chosenEntry
	if e and not e.posted and WC.Companion.CanOpen and WC.Companion.CanOpen("thing") then
		out[#out + 1] = { "Its page", function()
			WC.Companion.Open("thing", "item:" .. e.id, { key = "auction:selling", tab = "Auction", trail = { "Auction", "Selling" },
				back = function() at = "selling" if WC.Companion.ShowTab then WC.Companion.ShowTab("Auction") end draw() end })
		end }
	end
	out[#out + 1] = { "Refresh", function() draw() end }
	return out
end

-- square: a row held back, or put back (the player's mark)
local function hold()
	if at == "buying" then return WC.AuctionBuyTab.Square() end
	local e = chosenEntry
	if at ~= "selling" or not e or e.posted then return end
	if e.post then WC.BagsEval.Mark(e.id, "keep") elseif e.worth then WC.BagsEval.Mark(e.id, "auction") end
	draw()
end

function M:Enable()
	for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "OWNED_AUCTIONS_UPDATED", "QUEST_LOG_UPDATE" }) do
		self:Event(ev, function() draw() end)
	end
	self:Event("AUCTION_HOUSE_CLOSED", function()
		WowCompanionBagsDB.lastHouse = time()
		draw()
	end)
	self:On("AUCTION_PLAN_CHANGED", function() draw() end)
	self:On("MARKET_SCAN", function() draw() end)
end

WC.Companion.AddTab("Auction", function(p)
	page = p
	build(p) -- while hidden, where making frames costs the cursor nothing
	p.pad = {
		spot = detail,
		step = step,
		crossButton = function()
			local e = chosenEntry
			-- only a row to post, and only at the house: a held row's cross puts it back (pad.cross)
			if at == "selling" then return e and e.post and not e.posted and not e.blocked and WC.Market.Open() and POST or nil end
			if at == "yours" then return e and e.auction and CANCEL or nil end
			if at == "buying" then return WC.AuctionBuyTab.CrossButton() end
		end,
		square = hold,
		squareLabel = function()
			if at == "buying" then return WC.AuctionBuyTab.SquareLabel() end
			local e = chosenEntry
			if at ~= "selling" or not e or e.posted then return nil end
			return e.post and "Hold back" or (e.worth and "Put back") or nil
		end,
		menu = menu,
		first = function() return chosenRow end,
		prompts = function()
			if WC.Mouse() then return {} end
			local out = {}
			local e = chosenEntry
			if at == "selling" then
				if e and e.post and not e.posted and not e.blocked and WC.Market.Open() then out[#out + 1] = { "PAD1", "Post" }
				elseif e and not e.post and not e.posted and not e.blocked and e.worth then out[#out + 1] = { "PAD1", "Put back" } end
				out[#out + 1] = { "PAD2", from and from.trail[#from.trail] or "Counter" }
				if e and not e.posted then out[#out + 1] = { "PADDLEFT", "Price" } end
			elseif at == "yours" then
				if e then out[#out + 1] = { "PAD1", "Cancel" } end
				out[#out + 1] = { "PAD2", "Counter" }
			elseif at == "buying" then
				return WC.AuctionBuyTab.Prompts()
			elseif at == "counter" then
				if (chosen or "door:scan") == "door:scan" and WC.Market.Open() then out[#out + 1] = { "PAD1", "Scan" } end
			elseif at == "collect" then
				if e and e.take and WC.Trade.MailOpen() then out[#out + 1] = { "PAD1", "Take all" } end
				out[#out + 1] = { "PAD2", "Counter" }
			end
			return out
		end,
	}
	-- circle back off the Counter; cross on a held row puts it back, never posts it (one press
	-- never posts what Selling holds back)
	local function putBack()
		local e = chosenEntry
		if at == "selling" and e and not e.post and not e.posted and not e.blocked and e.worth then hold() end
	end
	local function setCircle()
		p.pad.circle = at ~= "counter" and back or nil
		local e = chosenEntry
		p.pad.cross = at == "selling" and e and not e.post and not e.posted and not e.blocked and e.worth and putBack or nil
	end
	p:HookScript("OnShow", function() draw() end)
	-- the page left (the window closed, another tab): a price held is let go at the house
	p:HookScript("OnHide", function()
		local b = WC.Trade.Pending and WC.Trade.Pending()
		if b and b.hold then WC.Trade.CancelPurchase("left the page") end
	end)
	p:HookScript("OnUpdate", setCircle)
end)

-- the page's parts, for the Buying door's places (AuctionBuyTab.lua) drawn on them
WC.AuctionTabParts = setmetatable({
	say = function(lines) say(lines) end, ago = ago, facts = facts, offers = function() return M.offers() end,
	draw = function() draw() end, at = function() return at end, setAt = function(v) at = v end,
	chosen = function() return chosen end, entry = function() return chosenEntry end,
	choose = function(k) chosen = k if k == nil then rows:Reset() end end, pick = function(keys, key) return rows:Pick(keys, key) end,
	-- the cursor moved off the row the page holds (a taken listing, a held price): the pointer goes back to it
	reaim = function() rows.moved = true end,
	setChosen = function(e, b) chosenEntry, chosenRow = e, b if e then chosen = e.key end end,
}, { __index = function(_, k)
	if k == "rows" then return rows elseif k == "list" then return list elseif k == "content" then return content
	elseif k == "detail" then return detail end
end })
