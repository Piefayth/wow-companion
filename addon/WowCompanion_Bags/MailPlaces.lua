-- The mailbox's places on the Counter (AuctionCounter.lua: the Counter is every service's place; the
-- player, 2026-12-06: "no Mail tab"), as Blizzard's mail window offers them (Blizzard_MailFrame), on
-- Core's tool page (WC.ToolPage): its two doors AT THE MAILBOX, Inbox and Send. At a mailbox they are the
-- mailbox (Mailbox.lua stands the Counter in for Blizzard's window); away Inbox still opens to read
-- (normal stop: what waits as last read, and what the record says came since: WC.Mail.Waiting) while
-- Send can do nothing and is dim and skipped.
--   WC.MailPlaces.inbox, WC.MailPlaces.send the doors' places, pushed on the Counter's tool.
-- The Inbox at a mailbox:
--   ERRANDS: the open errands done at a mailbox (place nearest "mailbox") with a button, cross their own
--     press (WC.Errands.PressOf), or why its last press failed;
--   Take all: Blizzard's Open All (WC.Mail.Collect: COD and GM mail left for their own presses);
--   the house's mail first, by kind (SOLD, BOUGHT, CAME BACK), then every other mail, each in the game's
--     order; cross opens it.
-- A mail's place: its money and each attachment a row, cross takes it (a COD's row pays it: the
-- player's press, held, on the secure button, so the take runs inside it; no press while the gold is short);
-- last, Return or Delete (Blizzard's word for that mail), held as Posts' cancel is, the hold standing in
-- for Blizzard's confirmation. Beside the rows, the whole mail, its letter too (mailLines). The page closes as the game closes
-- that mail (taken empty, returned, deleted), or when its place no longer holds it; every press asks
-- the mailbox again (WC.Mail's "Changed"), so none acts on another mail. Every row that presses asks
-- its press's own question whether it can act now (WC.Mail.CanCollect, CanTake, CanAct, CanSend,
-- CanAttach; an errand's, WC.Errands.CanPress) and is given the answer's word when it cannot
-- (ToolPage's cant: dim and skipped). A press the game failed, or one
-- refused because the mailbox changed under it, says why on its row a moment, never in chat.
if not WC.Mail then return end
-- the Counter's tool (AuctionCounter.lua's, WC.AuctionBuying.tool), asked where it is used: the window
-- may be built before or after this file loads
local function tool() return WC.AuctionBuying and WC.AuctionBuying.tool end
local sendPlace -- the Send page (below), the Send door's
local mailLines -- a mail as the side shows it (below)
local MAIL_ICON = [[Interface\Icons\INV_Letter_15]]
local SAID_FOR = 4 -- seconds a press's answer stays on its row
local function money(c) return WC.AuctionMoney(c or 0) end
local function gold() return money(GetMoney()) end

-- a press's answer on its row, a moment
local said = {}
local function say(key, words)
	said[key] = { words = words, at = GetTime() }
	if tool() then tool():Draw() end
	C_Timer.After(SAID_FOR, function() if tool() then tool():Later() end end)
end
local function saying(key)
	local s = said[key]
	return s and GetTime() - s.at < SAID_FOR and s.words or nil
end

local function days(d)
	if not d then return nil end
	return d >= 1 and ("%d d"):format(math.floor(d)) or ("%d h"):format(math.max(1, math.floor(d * 24)))
end
local function itemWords(name, n) return (n and n > 1 and "%s x%d" or "%s"):format(name or "?", n or 1) end
local function keyOf(m) return ("mail:%d:%s:%s"):format(m.index, tostring(m.sender), tostring(m.subject)) end

-- A mail as the side shows it, whole (the player, 2026-12-06: "probably could preview the whole mail";
-- "right side needs work": redesigned with a Fable critic), in the Counter's own table part (units and
-- worth, striped, in its container), headed by what the mail is, its days left at the head's right:
--   (In the inbox a mail of the house's with one item is that item's row, the panel's block naming
--   it: its side then says the item's Units and Worth as facts, no table and never its name again.)
--   BOUGHT: the item, its units and worth; Seller; Each (more than one); Paid, ruled.
--   SOLD: the item; Buyer; Sale; Deposit; Cut (red); Received, ruled. A sale pending: Coming and At in
--     place of Received. Blizzard's own invoice, in its order (MailFrame.lua's OpenMail_Update).
--   EXPIRED, CANCELED: each item with its units and worth; a Total for more than one.
--   OUTBID: the subject; Returned, ruled.
--   A letter (MAIL): From; its subject, a line of its own that wraps; Money; COD (red when the gold is
--     short); ATTACHED with units and worth and a Total; LETTER, its text, a paragraph.
-- Over the house's mail stands the item's chart (Sell's part), the price a unit marked on it. A sold
-- item is named by its invoice alone: its id is the one the item table gives that exact name
-- (WowCompanion_Items' Named), and where none or more than one has it the line is its name and units.
-- Worth is the house's usual price a unit (Market's evidence). Reading the letter marks it read, as
-- Blizzard's window does as a mail is opened: the player's choice, for the preview.
local function house() return WC.Market.Open() or WC.Market.Home() end
local function usual(id)
	local e = id and WC.Market.Evidence(house(), id)
	return e and e.normal or nil
end
-- an item named only by its invoice: the one id with that exact name, or nil
local function namedId(name)
	if not (name and WowCompanionItems and WowCompanionItems.Named) then return nil end
	local locale = GetLocale()
	if locale ~= "enUS" and locale ~= "enGB" then return nil end
	local ids = WowCompanionItems.Named(name)
	return #ids == 1 and ids[1] or nil
end
local function itemLine(id, name, icon, n)
	local each = usual(id)
	return { text = name or (id and C_Item.GetItemNameByID(id)) or "?", icon = icon or (id and C_Item.GetItemIconByID(id)) or nil,
		cells = { WC.Style.Count(n or 1), each and money(each * (n or 1)) or nil } }, each and each * (n or 1) or 0
end
-- the item's chart over the lines, the price a unit marked (Sell's part, AuctionCounter's reason)
local function chart(t, id, each)
	local reads = {}
	for _, r in ipairs(id and WC.Market.Series(house(), id) or {}) do
		reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone }
	end
	t:ShowChart(#reads > 0)
	if #reads > 0 then t.chart:Plot(reads, each, nil, 14 * 86400, time(), false) end
end
-- one item's count and worth as facts: a mail of one item, which the panel's block names (its row's tip)
local function oneItem(lines, id, n)
	local each = usual(id)
	if n > 1 then lines[#lines + 1] = { text = "Units", value = WC.Style.Count(n) } end
	if each then lines[#lines + 1] = { text = "Worth", value = money(each * n) } end
end
local function items(lines, m, head, named)
	if named then
		if head then lines[#lines + 1] = { text = head, kind = "head" } end
		return oneItem(lines, m.items[1].id, m.items[1].n or 1)
	end
	local sum = 0
	for i, it in ipairs(m.items) do
		local line, worth = itemLine(it.id, it.name, it.icon, it.n)
		if i == 1 and head then lines[#lines + 1] = { text = head, kind = "head", cols = true } end
		lines[#lines + 1] = line
		sum = sum + worth
	end
	if #m.items > 1 and sum > 0 then lines[#lines + 1] = { text = "Total", value = money(sum), kind = "title" } end
end
-- named: the mail is one item's and the panel's item block names it (the inbox's row: its tip), so
-- its lines say its count and worth as facts and never its name again; else its items are a table
function mailLines(t, m, named)
	local lines = named and {} or { striped = true, cols = { { title = "units" }, { title = "worth" } } }
	local left = days(m.days)
	local first = m.items[1]
	if m.invoice == "buyer" then
		local n = (m.count and m.count > 0 and m.count) or (first and first.n) or 1
		lines[1] = { text = "BOUGHT", kind = "head", cols = not named, value = left }
		if named then oneItem(lines, first.id, n) else lines[2] = (itemLine(first and first.id, m.name, first and first.icon, n)) end
		lines[#lines + 1] = { text = "Seller", value = m.other or AUCTION_HOUSE_MAIL_MULTIPLE_SELLERS or "?" }
		if n > 1 and m.bid then lines[#lines + 1] = { text = "Each", value = money(math.floor(m.bid / n)) } end
		if m.bid then lines[#lines + 1] = { text = "Paid", value = money(m.bid), kind = "title" } end
		if first then chart(t, first.id, m.bid and math.floor(m.bid / n)) end
	elseif m.invoice == "seller" or m.invoice == "seller_temp_invoice" then
		local n, id = (m.count and m.count > 0) and m.count or 1, namedId(m.name)
		lines[1] = { text = "SOLD", kind = "head", cols = true, value = left }
		lines[2] = (itemLine(id, m.name, nil, n))
		if m.other then lines[#lines + 1] = { text = "Buyer", value = m.other } end
		local bid, deposit, cut = m.bid or 0, m.deposit or 0, m.cut or 0
		lines[#lines + 1] = { text = "Sale", value = money(bid) }
		lines[#lines + 1] = { text = "Deposit", value = money(deposit) }
		lines[#lines + 1] = { text = "Cut", value = cut > 0 and ("-" .. money(cut)) or money(0), kind = cut > 0 and "bad" or nil }
		if m.invoice == "seller" then
			lines[#lines + 1] = { text = "Received", value = money(bid + deposit - cut), kind = "title" }
		else
			lines[#lines + 1] = { text = "Coming", value = money(bid + deposit - cut), kind = "title" }
			-- in the player's own clock (Blizzard's GameTime_GetFormattedTime), as every time of ours
			if m.etaHour then lines[#lines + 1] = { text = "At", value = WC.Style.ClockAt(m.etaHour, m.etaMin or 0) } end
		end
		if id then chart(t, id, math.floor(bid / n)) end
	elseif m.returned then
		items(lines, m, m.houseKind == "canceled" and "CANCELED" or "EXPIRED", named)
		if lines[1] then lines[1].value = left end
		if first then chart(t, first.id, usual(first.id)) end
	elseif m.houseKind == "outbid" then
		lines[1] = { text = "OUTBID", kind = "head", value = left }
		lines[2] = { text = m.subject or "", wrap = true }
		if m.money > 0 then lines[3] = { text = "Returned", value = money(m.money), kind = "title" } end
	else
		lines[1] = { text = "MAIL", kind = "head", value = left }
		lines[2] = { text = "From", value = m.sender or "?" }
		if (m.subject or "") ~= "" then lines[3] = { text = m.subject, wrap = true } end
		if m.money > 0 then lines[#lines + 1] = { text = "Money", value = money(m.money) } end
		if m.cod > 0 then lines[#lines + 1] = { text = "COD", value = money(m.cod), kind = m.cod > GetMoney() and "bad" or nil } end
		items(lines, m, "ATTACHED", named)
		local text = WC.Mail.Text(m)
		if text and text ~= "" then
			lines[#lines + 1] = { text = "LETTER", kind = "head" }
			lines[#lines + 1] = { text = text, wrap = true }
		end
	end
	return lines
end

-- A mail --------------------------------------------------------------------------------------------
-- The mail a page is about is followed by its place: the game says which place it closes
-- (MAIL_CLOSED_ITEM, Mail.lua), and a place closed before it moves it up one. Its own closing closes
-- the page; at each draw it must still be the mail read there (sender and subject), else the page
-- closes too (a mail come in at the top moves every place, and the game says nothing of it).
local pages = setmetatable({}, { __mode = "k" }) -- place -> the mail it follows
local function closePage(place)
	-- back to the inbox, a frame on (never inside a draw)
	C_Timer.After(0, function() if tool() and tool():Top() == place then tool():Pop() end end)
end
local function current(place)
	local first = pages[place]
	if not (first and first.index) then return nil end
	local now = WC.Mail.Open() and WC.Mail.Inbox()[first.index]
	if now and now.sender == first.sender and now.subject == first.subject then return now end
end
local function mailPlace(first)
	local place = { id = keyOf(first), title = first.house and first.name or first.sender or "Mail", layout = "split",
		icon = function() return first.icon end }
	pages[place] = { index = first.index, sender = first.sender, subject = first.subject }
	-- a press's answer, on its row of this mail's page
	local function key(row) return place.id .. ":" .. row end
	function place.head()
		local m = current(place)
		return gold(), m and days(m.days) or nil
	end
	function place.items()
		local m = current(place)
		if not m then
			closePage(place)
			return {}
		end
		local out = {}
		local function answered(row) return function(why) if why then say(key(row), why) end end end
		if m.money > 0 then
			out[#out + 1] = { key = "money", name = "Money", right = money(m.money), icon = [[Interface\Icons\INV_Misc_Coin_01]],
				detail = saying(key("money")), cant = select(2, WC.Mail.CanTake(m)),
				press = { words = "Take", fn = function()
					local ok, why = WC.Mail.Take(m, nil, answered("money"))
					if not ok then say(key("money"), why) end
				end } }
		end
		for i, it in ipairs(m.items) do
			local row = "item:" .. it.slot
			-- a COD's take spends: held, as every buy at the house is (WC.HOLD), on the secure button, so
			-- the take runs inside the player's press
			out[#out + 1] = { key = row, name = itemWords(it.name, it.n), icon = it.icon, tip = "item:" .. it.id,
				detail = saying(key(row)), label = i == 1 and "ATTACHED" or nil, right = m.cod > 0 and money(m.cod) or nil,
				cant = select(2, WC.Mail.CanTake(m, it)),
				press = { words = m.cod > 0 and ("Pay %s"):format(money(m.cod)) or "Take", secure = m.cod > 0 or nil,
					hold = m.cod > 0 and WC.HOLD or nil,
					fn = function()
						local ok, why = WC.Mail.Take(m, it, answered(row))
						if not ok then say(key(row), why) end
					end } }
		end
		-- Blizzard's own word for what the mail allows: delete, or return to its sender
		local word = m.canDelete and "Delete" or "Return"
		out[#out + 1] = { key = "end", name = word, detail = saying(key("end")), label = "MAIL",
			icon = [[Interface\Icons\INV_Misc_Note_02]], cant = select(2, WC.Mail.CanAct(m)),
			press = { words = word, secure = true, hold = WC.HOLD, fn = function()
				local ok, why = (m.canDelete and WC.Mail.Delete or WC.Mail.Return)(m)
				if ok then tool():Pop() else say(key("end"), why) end
			end } }
		return out
	end
	function place.panel(t)
		local m = current(place)
		if not m then return t:Lines({}) end
		t:Lines(mailLines(t, m))
	end
	return place
end
-- the game closed the mail at index: a page on it closes, a page on one after it moves up
WC.Module("MailPlacesClosed"):On("MAIL_CLOSED_ITEM", function(index)
	for place, mail in pairs(pages) do
		if mail.index == index then
			mail.index = nil
			closePage(place)
		elseif mail.index and mail.index > index then
			mail.index = mail.index - 1
		end
	end
end)

-- The inbox -------------------------------------------------------------------------------------------
local inbox = { id = "inbox", title = "Inbox", layout = "split", icon = function() return MAIL_ICON end }
function inbox.head()
	if not WC.Mail.Open() then
		local w = WC.Mail.Waiting()
		local age = w.asOf and WC.Style.Ago(w.asOf) or "never read"
		return gold(), w.unknown and ("unknown   %s"):format(age) or age
	end
	local list, more = WC.Mail.Inbox()
	return gold(), more > 0 and ("%d of %d"):format(#list, #list + more) or "live"
end
-- away: what waits of the house's, as the mailbox was last read and the record says came since; read only
local WAITING = { sold = "SOLD", bought = "BOUGHT", back = "CAME BACK", outbid = "OUTBID" }
local function waitingRows(out)
	local first = {}
	for i, r in ipairs(WC.Mail.Waiting().rows) do
		local name = r.name or (r.id and C_Item.GetItemNameByID(r.id)) or "?"
		local row = { key = "waiting:" .. i, name = itemWords(name, r.units), right = r.money and r.money > 0 and money(r.money) or nil,
			icon = r.id and C_Item.GetItemIconByID(r.id) or nil, tip = r.id and "item:" .. r.id or nil }
		if not first[r.kind] then row.label, first[r.kind] = WAITING[r.kind] or r.kind, true end
		out[#out + 1] = row
	end
	return out
end
-- the runs, each mail in the first it fits, the house's first; MAIL every other
local KINDS = { { "SOLD", function(m) return m.invoice == "seller" or m.invoice == "seller_temp_invoice" end }, { "BOUGHT", function(m) return m.invoice == "buyer" end },
	{ "CAME BACK", function(m) return m.returned and not m.invoice end }, { "OUTBID", function(m) return m.houseKind == "outbid" end },
	{ "MAIL", function() return true end } }
local function mailRow(m)
	local first = m.items[1]
	-- every mail in the inbox opens to read (and Return/Delete): usable stop even for a COD past the gold
	local row = { key = keyOf(m), icon = first and first.icon or m.icon, m = m, go = mailPlace(m) }
	-- the house's by what it carries; an outbid's refund (no item) by its sender and subject
	if m.house and (m.name or first) then
		row.name = itemWords(m.name or first.name, m.count or first.n)
		-- a mail of the house's with one item is that item's row: named by it, its block in the panel
		-- (and so its side never names it again); a letter, or a mail of several, is no one item's
		if #m.items == 1 then row.tip = "item:" .. first.id end
	else
		row.name, row.detail = m.sender or "?", m.subject
	end
	row.right = m.cod > 0 and ("COD %s"):format(money(m.cod)) or m.money > 0 and money(m.money) or nil
	return row
end
function inbox.items()
	local out = {}
	local E = WC.Errands
	if E and E.List then
		for _, e in ipairs(E.List()) do
			if e.place and e.place.nearest == "mailbox" and E.PressOf(e) then
				out[#out + 1] = { key = "errand:" .. e.id, name = e.text or "A step", press = E.PressOf(e), cant = select(2, E.CanPress(e)),
					detail = E.FailedWords(e),
					icon = [[Interface\Icons\INV_Misc_Note_01]], label = #out == 0 and "ERRANDS" or nil, e = e }
			end
		end
	end
	if not WC.Mail.Open() then
		inbox.empty = "Nothing waiting"
		return waitingRows(out)
	end
	inbox.empty = "No mail"
	local mails = WC.Mail.Inbox()
	if #mails == 0 then return out end
	-- what Take all would take: Blizzard's Open All leaves a COD's and a GM's mail
	local coins, things = 0, 0
	for _, m in ipairs(mails) do
		if not (m.gm or m.cod > 0) then coins, things = coins + m.money, things + #m.items end
	end
	-- (taking: its own press is out, the row's wait; nothing it would take: no press, "Empty")
	local taking = WC.Mail.Taking()
	out[#out + 1] = { key = "all", name = "Take all", icon = MAIL_ICON, wait = taking ~= nil or nil,
		detail = taking and ("Taking   %d"):format(taking.took) or (things == 1 and "1 item" or ("%d items"):format(things)),
		right = coins > 0 and money(coins) or nil,
		cant = coins == 0 and things == 0 and "Empty" or select(2, WC.Mail.CanCollect()),
		press = { words = "Take all", fn = function() WC.Mail.Collect() end } }
	local runs = {}
	for _, m in ipairs(mails) do
		for i, k in ipairs(KINDS) do
			if k[2](m) then
				runs[i] = runs[i] or {}
				table.insert(runs[i], m)
				break
			end
		end
	end
	for i, k in ipairs(KINDS) do
		for j, m in ipairs(runs[i] or {}) do
			local row = mailRow(m)
			if j == 1 then row.label = k[1] end
			out[#out + 1] = row
		end
	end
	return out
end
-- beside Take all, what it would take (the player, 2026-12-06: "could preview what you'd take"): each item
-- with its units and the money, in the table part, then what it leaves for their own presses (a COD's
-- and a GM's mail, as Blizzard's Open All leaves them)
local function takeAllLines()
	local lines = { striped = true, cols = { { title = "units" }, { title = "money" } } }
	local units, order, coins, left = {}, {}, 0, {}
	for _, m in ipairs(WC.Mail.Inbox()) do
		if m.gm or m.cod > 0 then
			left[#left + 1] = m
		else
			coins = coins + m.money
			for _, it in ipairs(m.items) do
				if not units[it.id] then
					units[it.id] = { n = 0, name = it.name, icon = it.icon }
					order[#order + 1] = it.id
				end
				units[it.id].n = units[it.id].n + (it.n or 1)
			end
		end
	end
	lines[#lines + 1] = { text = "TAKES", kind = "head", cols = true }
	for _, id in ipairs(order) do
		local u = units[id]
		lines[#lines + 1] = { text = u.name or "?", icon = u.icon, cells = { WC.Style.Count(u.n), nil } }
	end
	if coins > 0 then lines[#lines + 1] = { text = "Money", cells = { nil, money(coins) } } end
	if #order == 0 and coins == 0 then lines[#lines + 1] = { text = "none", kind = "dim" } end
	for i, m in ipairs(left) do
		if i == 1 then lines[#lines + 1] = { text = "LEAVES", kind = "head", cols = true } end
		lines[#lines + 1] = { text = m.sender or "?", cells = { nil, m.gm and "GM" or ("COD %s"):format(money(m.cod)) } }
	end
	return lines
end
function inbox.panel(t, item)
	local m = item and item.m
	if item and item.key == "all" then return t:Lines(takeAllLines()) end
	if item and item.e then return t:Lines({ { text = item.e.text or "", kind = "title" } }) end
	if not m then return t:Lines({}) end
	t:Lines(mailLines(t, m, item.tip ~= nil))
end

-- Send ---------------------------------------------------------------------------------------------
-- The outgoing mail as Blizzard's Send tab makes it, each value a row under its own label: To (left and
-- right step through this account's other characters; cross types any name), Subject, Body (typed:
-- WC.ToolType), the attachments as Blizzard's twelve slots (Style.SlotGrid; the player, 2026-12-06:
-- "the Blizzard slots approach instead of a dedicated screen"), each slot a stop the d-pad walks: cross
-- on a filled one takes it back, on an empty one picks from the bags into it (or a bag item used
-- goes into the mail, WC.Mail.Composing, as with Blizzard's Send tab); Money or COD (left and right;
-- COD only with something attached, as Blizzard's), the amount (set coin by coin, as a Sell page's
-- price), then Send: the player's press, held (WC.HOLD), on the tab's secure button, its sum the
-- postage and the money.
-- Measured: a letter sent to one of the player's own characters through Send's held press on the secure button arrived
-- (2026-12-06, the player at the mailbox). A COD send is not measured yet.
local WORTH = { 10000, 100, 1 } -- a gold, a silver, a copper
local SEND_WORDS = "Send"
-- the bags' unbound items, cross puts one into the slot picked (into: its slot)
local into
local bagsPlace = { id = "attach", title = "Attach", empty = "Nothing to send", layout = "full" }
function bagsPlace.head() return gold() end
function bagsPlace.items()
	if not WC.Mail.Open() then return {} end
	WC.Mail.Composing(true)
	local out = {}
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local x = C_Container.GetContainerItemInfo(bag, slot)
			if x and not x.isBound then
				local key = ("bag:%d:%d"):format(bag, slot)
				out[#out + 1] = { key = key, name = itemWords(x.itemName or C_Item.GetItemNameByID(x.itemID), x.stackCount),
					icon = x.iconFileID, tip = x.hyperlink or ("item:" .. x.itemID), detail = saying(key),
					cant = select(2, WC.Mail.CanAttach(bag, slot)),
					press = { words = "Attach", fn = function()
						local ok, why = WC.Mail.Attach(bag, slot, into)
						if ok then tool():Pop() else say(key, why) end
					end } }
			end
		end
	end
	return out
end
sendPlace = { id = "send", title = "Send", layout = "split" }
local coin = 1
local slotAt = 1 -- the slot lit
function sendPlace.head() return gold() end
-- composing while the page or its Attach shows; not once it is left or the window hidden
local function away() WC.Mail.Composing(false) end
sendPlace.leave, sendPlace.hidden, bagsPlace.hidden = away, away, away
function sendPlace.items(t)
	local d = WC.Mail.draft
	WC.Mail.Composing(true)
	if not WC.Mail.Open() then
		sendPlace.empty = "No mailbox"
		return {}
	end
	local out = {}
	-- a body takes Blizzard's 500 letters
	local function typed(key, field)
		return function() WC.ToolType(t, key, d[field], function(text) d[field] = text d.kept = nil end, nil, nil, field == "body" and 500 or nil) end
	end
	local alts = WC.Mail.Characters()
	local to = { key = "to", name = d.to ~= "" and d.to or "Name", hint = d.to == "", field = true,
		label = "TO", stepWords = #alts > 0 and "Yours" or nil }
	if #alts > 0 then
		to.step = function(dir)
			local at = 0
			for i, n in ipairs(alts) do if n == d.to then at = i end end
			d.to, d.kept = alts[(at - 1 + dir) % #alts + 1], nil
		end
	end
	if WC.CanType() then to.press = { words = "Type", fn = typed("to", "to") } end
	out[#out + 1] = to
	for _, f in ipairs({ { "subject", "SUBJECT" }, { "body", "BODY" } }) do
		local row = { key = f[1], name = d[f[1]] ~= "" and d[f[1]] or "None", hint = d[f[1]] == "", field = true, label = f[2],
			area = f[1] == "body" or nil }
		if WC.CanType() then row.press = { words = "Type", fn = typed(f[1], f[1]) } end
		out[#out + 1] = row
	end
	-- the twelve slots, each a stop of the row's own
	local attached, bySlot = WC.Mail.Attached(), {}
	for _, it in ipairs(attached) do bySlot[it.slot] = it end
	local items = {}
	for i = 1, ATTACHMENTS_MAX_SEND do
		local it = bySlot[i]
		items[i] = it and { icon = it.icon, count = it.n } or false
	end
	local function act(i)
		if bySlot[i] then return WC.Mail.Detach(i) end
		into = i
		t:Push(bagsPlace)
	end
	local lit = bySlot[slotAt]
	out[#out + 1] = { key = "slots", name = "", label = "ATTACHED", tip = lit and lit.id and "item:" .. lit.id or nil,
		-- a click chooses the slot (the row with it); what it does is the foot's button, as every row's
		slots = { items = items, active = slotAt, onCell = function(i)
			slotAt = i
			t.chosen = "slots"
			t:Draw()
		end },
		grid = function(dx, dy)
			-- as many to a line as the grid lays (Style.SlotGrid)
			local row = t.list:RowOf("slots")
			local a = row and row.slots and row.slots.aLine or 7
			local to = slotAt + dx + dy * a
			if dx ~= 0 and math.floor((to - 1) / a) ~= math.floor((slotAt - 1) / a) then return false end
			-- down onto the short last line from past its end: its last slot
			if dy > 0 and to > ATTACHMENTS_MAX_SEND and math.floor((slotAt - 1) / a) < math.floor((ATTACHMENTS_MAX_SEND - 1) / a) then
				to = ATTACHMENTS_MAX_SEND
			end
			if to < 1 or to > ATTACHMENTS_MAX_SEND then return false end
			slotAt = to
			return true
		end,
		press = { words = lit and "Remove" or "Attach", fn = function() act(slotAt) end } }
	-- money, or a COD with something attached (Blizzard's radio buttons, as one row's two values)
	local canCOD = #attached > 0 and C_Mail.IsCODEnabled()
	if d.cod and not canCOD then d.cod = false end
	out[#out + 1] = { key = "how", name = d.cod and "COD" or "Money", label = "MONEY", inline = true, dim = not canCOD,
		stepWords = canCOD and "Money / COD" or nil, step = canCOD and function() d.cod = not d.cod end or nil }
	local have = d.money
	local amount = { key = "amount", name = "Amount", right = money(have), inline = true }
	local function part(i) return i == 1 and math.floor(have / 10000) or math.floor(have / WORTH[i]) % 100 end
	local function set(i, n)
		local v = have + (n - part(i)) * WORTH[i]
		if v >= 0 then d.money = v end
	end
	local function typeCoin()
		WC.ToolType(t, "amount", "", function(text)
			local n = tonumber(text)
			if n and n >= 0 and n == math.floor(n) then set(coin, n) end
		end, function(row) return row.money and row.money.cells[coin] end)
	end
	if t.editing == "amount" then
		amount.money = { copper = have, active = coin,
			onCell = function(i) coin = i t:Draw() typeCoin() end,
			onWheel = function(i, dir) coin = i set(i, part(i) + dir) t:Draw() end }
		amount.edit = { leftRight = "Coin", upDown = "Fewer / more", move = function(dx, dy)
			if dx ~= 0 then coin = math.max(1, math.min(3, coin + dx)) else set(coin, part(coin) - dy) end
		end }
		if WC.CanType() then amount.press = { words = "Type", fn = typeCoin } end
	else
		amount.press = { words = "Set", fn = function()
			coin = have >= 10000 and 1 or have >= 100 and 2 or 3
			t:Edit("amount")
		end }
	end
	out[#out + 1] = amount
	-- the send: the player's press; its sum what leaves the bags now (a COD's money is asked of the
	-- receiver, never paid here)
	local cost = WC.Mail.Postage() + (d.cod and 0 or d.money)
	local s = WC.Mail.Sending()
	local state = s and GetTime() - s.at < SAID_FOR and (s.state == "out" and "Sending" or s.state == "sent" and "Sent" or s.why) or nil
	out[#out + 1] = { key = "send", name = SEND_WORDS, right = money(cost), detail = state or saying("send:send"), label = "SEND",
		-- the send out and unanswered, then answered (the row's own light for each: Style.Charge)
		wait = s and s.state == "out" or nil, landed = state == "Sent" and s.at or nil,
		cant = select(2, WC.Mail.CanSend()),
		-- held, as every spend is (WC.HOLD)
		press = { words = SEND_WORDS, secure = true, hold = WC.HOLD, fn = function()
			local ok, why = WC.Mail.Send()
			if not ok then say("send:send", why) end
		end } }
	return out
end
function sendPlace.panel(t)
	local d = WC.Mail.draft
	local lines = { { text = "Postage", value = money(WC.Mail.Postage()) } }
	if d.money > 0 then lines[#lines + 1] = { text = d.cod and "COD" or "Money", value = money(d.money) } end
	t:Lines(lines)
end

WC.MailPlaces = { inbox = inbox, send = sendPlace }
-- WCMailSend filled the mail: the Send page, on the Counter
WC.Module("MailPlaces"):On("MAIL_COMPOSE", function()
	if not tool() then return end
	if tool():Top() ~= sendPlace then
		tool():Home()
		tool():Push(sendPlace)
	end
	if WC.Companion and WC.Companion.ShowTab then WC.Companion.ShowTab("Counter") end
end)
