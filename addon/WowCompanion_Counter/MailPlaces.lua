-- Counter mailbox. Selecting a letter reads it. Cross takes free contents, or holds
-- to pay COD, return or delete it. Its pane and the outgoing draft use shared command rows.
if not WC.Mail then return end
-- the Counter's tool (WC.AuctionBuying.Tool()), asked where it is used: the window
-- may be built before or after this file loads
local function tool() return WC.AuctionBuying and WC.AuctionBuying.Tool and WC.AuctionBuying.Tool() end
local sendPlace -- the Send page (below), the Send door's
local mailLines -- a mail as the side shows it (below)
local MAIL_ICON = [[Interface\Icons\INV_Letter_15]]
local SAID_FOR = 4 -- seconds a press's answer stays on its row
local function money(c) return WC.Style.Money(c or 0) end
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
local closed = 0
local function contents(parts, attachments, link)
	for _, it in ipairs(attachments) do
		local exact = link and link(it.slot)
		if not (exact and it.id and it.n) then return nil end
		parts[#parts + 1] = ("%d:%d:%d:%s"):format(it.slot, it.id, it.n, exact)
	end
	return table.concat(parts, "\0")
end
local function envelope(m)
	if m.attached and m.attached ~= #m.items then return nil end
	return contents({ keyOf(m), tostring(m.money), tostring(m.cod), tostring(m.canDelete), tostring(m.gm),
		tostring(m.invoice), tostring(m.bid), tostring(m.other), tostring(m.name), tostring(m.count) }, m.items,
		GetInboxItemLink and function(slot) return GetInboxItemLink(m.index, slot) end)
end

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
	return { text = name or WC.ItemName(id), icon = icon or (id and C_Item.GetItemIconByID(id)) or nil,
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
function mailLines(t, m, named, showChart)
	showChart = showChart or chart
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
		if first then showChart(t, first.id, m.bid and math.floor(m.bid / n)) end
	elseif m.invoice == "seller" or m.invoice == "seller_temp_invoice" then
		local n, id = (m.count and m.count > 0) and m.count or 1, namedId(m.name)
		lines[1] = { text = "SOLD", kind = "head", cols = true, value = left }
		lines[2] = (itemLine(id, m.name, nil, n))
		if m.other then lines[#lines + 1] = { text = "Buyer", value = m.other } end
		local bid, deposit, cut = m.bid, m.deposit, m.cut
		lines[#lines + 1] = { text = "Sale", value = bid and money(bid) or "Unknown" }
		lines[#lines + 1] = { text = "Deposit", value = deposit and money(deposit) or "Unknown" }
		lines[#lines + 1] = { text = "Cut", value = not cut and "Unknown" or cut > 0 and ("-" .. money(cut)) or money(0), kind = cut and cut > 0 and "bad" or nil }
		if m.invoice == "seller" then
			lines[#lines + 1] = { text = "Received", value = money(m.money), kind = "title" }
		else
			lines[#lines + 1] = { text = "Coming", value = m.expected and money(m.expected) or "Unknown", kind = "title" }
			-- in the player's own clock (Blizzard's GameTime_GetFormattedTime), as every time of ours
			if m.etaHour then lines[#lines + 1] = { text = "At", value = WC.Style.ClockAt(m.etaHour, m.etaMin or 0) } end
		end
		if id then showChart(t, id, bid and math.floor(bid / n)) end
	elseif m.returned then
		items(lines, m, m.houseKind == "canceled" and "CANCELED" or "EXPIRED", named)
		if lines[1] then lines[1].value = left end
		if first then showChart(t, first.id, usual(first.id)) end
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

-- The game identifies mail by index. An action also needs its original envelope,
-- attachment links and mailbox revision. A closed letter disarms any outstanding press.
WC.Module("MailPlacesClosed"):On("MAIL_CLOSED_ITEM", function(index)
	closed = closed + 1
	local t = tool()
	local row = t and t:Chosen()
	if not (row and row.m) then return end
	t:LetGo(nil)
	if index < row.m.index then
		local m = row.m
		t.chosen = ("mail:%d:%s:%s"):format(m.index-1, tostring(m.sender), tostring(m.subject))
		if t.formFocus then t.formSubject = t.chosen end
	elseif index == row.m.index then
		t.formFocus = nil
	end
	t:Later()
end)
local function letterActions(row)
	local m, epoch, revision = row.m, closed, WC.Mail.Revision()
	local stamp = envelope(m)
	local terms = stamp and table.concat({ stamp, epoch, revision }, "\0")
	local function command(key, name, words, cant, costs, run)
		local note = row.key .. ":" .. key
		return WC.Row.Command { key = key, name = name, detail = saying(note),
			action = { cant = cant or not terms and "Reading", words = words, expect = terms, secure = costs, hold = costs and WC.HOLD or nil, fn = function()
				if not terms or closed ~= epoch or revision ~= WC.Mail.Revision() or not WC.Mail.Open() then return end
				local now = WC.Mail.Inbox()[m.index]
				if not now or envelope(now) ~= stamp then return end
				local function answer(why) if why then say(note, why) end end
				local ok, why = run(now, answer)
				if ok == false then answer(why) end
			end } }
	end
	local fields = {}
	if m.money > 0 then
		fields[1] = command("money", "Take " .. money(m.money), "Take", select(2, WC.Mail.CanTake(m)), false,
			function(now, answer) return WC.Mail.Take(now, nil, answer) end)
	end
	local pay = m.cod > 0 and ("Pay " .. money(m.cod))
	for i, it in ipairs(m.items) do
		local slot = it.slot
		local take = command("item:" .. slot, pay and (pay .. " for " .. itemWords(it.name, it.n)) or ("Take " .. itemWords(it.name, it.n)),
			pay or "Take", select(2, WC.Mail.CanTake(m, it)), pay and true or false, function(now, answer)
				for _, live in ipairs(now.items) do if live.slot == slot then return WC.Mail.Take(now, live, answer) end end
			end)
		take.icon, take.tip, take.label = { file = it.icon }, "item:" .. it.id, i == 1 and "ATTACHED" or nil
		fields[#fields + 1] = take
	end
	local word = m.canDelete and "Delete" or "Return"
	local last = command("end", word, word, select(2, WC.Mail.CanAct(m)), true,
		m.canDelete and WC.Mail.Delete or WC.Mail.Return)
	last.action.confirm = ("%s %s from %s?"):format(word, m.subject, m.sender)
	last.label = "MAIL"
	fields[#fields+1] = last
	local primary
	if pay then
		primary = m.items[1] and fields[m.money > 0 and 2 or 1] or { action = { words = pay, cant = "Reading" } }
	elseif m.money > 0 or #m.items > 0 or (m.attached or 0) > 0 then
		local why = m.gm and "GM" or select(2, WC.Mail.CanCollect()) or
			(m.money == 0 and #m.items > 0 and C_Container.CalculateTotalNumberOfFreeBagSlots() == 0 and "Bags full")
		primary = command("take", "Take", "Take", why, false, WC.Mail.CollectLetter)
	else primary = last end
	row.fields, row.action = fields, primary.action
	-- Return or Delete in the menu unless it is the letter's cross already
	row.menu = { { "Open", function() tool():EnterForm() end, form = true } }
	if primary ~= last then row.menu[2] = { word, command = last } end
end

-- The inbox -------------------------------------------------------------------------------------------
local inbox = { id = "inbox", title = "Inbox", layout = "split", icon = function() return MAIL_ICON end }
-- Live headers or this character's last reading. A pending-mail flag is not a count.
function inbox.summary(ago)
	local letters, more, at, status = WC.Mail.Letters()
	if status == "new" then return "New mail — visit a mailbox" end
	if not letters then
		if not WC.Mail.Open() then return "Not checked yet" end
		return status == "unavailable" and "Could not read inbox — reopen mailbox" or "Loading mail"
	end
	local n, unread = #letters, 0
	for _, m in ipairs(letters) do if not m.read then unread = unread + 1 end end
	local words = n == 0 and "No mail" or ("%d %s"):format(n, n == 1 and "letter" or "letters")
	if more > 0 then words = ("%d of %d letters loaded"):format(n, n + more)
	elseif unread > 0 then words = words .. (", %d unread"):format(unread) end
	if at then return words .. " (checked " .. ago(at) .. ")" end
	return words
end
inbox.head = gold
-- the runs, each mail in the first it fits, the house's first; MAIL every other
local KINDS = { { "SOLD", function(m) return m.invoice == "seller" or m.invoice == "seller_temp_invoice" end }, { "BOUGHT", function(m) return m.invoice == "buyer" end },
	{ "CAME BACK", function(m) return m.returned and not m.invoice end }, { "OUTBID", function(m) return m.houseKind == "outbid" end },
	{ "MAIL", function() return true end } }
local function mailRow(m)
	local first = m.items[1]
	local row = WC.Row.Thing { verbRows = 2, key = keyOf(m), icon = { file = first and first.icon or m.icon }, m = m,
		mouseToken = WC.Mail.Revision(), resolve = letterActions }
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
function inbox.stale()
	return not WC.Mail.Open() and inbox.empty ~= inbox.summary(WC.Style.Ago)
end
function inbox.items()
	local out = {}
	if not WC.Mail.Open() then
		inbox.empty = inbox.summary(WC.Style.Ago)
		for i, m in ipairs(WC.Mail.Letters() or {}) do
			out[#out + 1] = WC.Row.Thing { key = "letter:" .. i, cached = m, name = m.sender or "?", detail = m.subject,
				icon = { file = m.icon }, label = i == 1 and "LAST CHECKED" or nil }
		end
		return out
	end
	local mails, more, canLoadMore = WC.Mail.Inbox()
	local coins, things, missing = 0, 0, false
	for _, m in ipairs(mails) do
		if not (m.gm or m.cod > 0) then
			coins, things = coins + m.money, things + #m.items
			if (m.attached or 0) > #m.items then missing = true end
		end
	end
	local full = things > 0 and C_Container.CalculateTotalNumberOfFreeBagSlots() == 0
	local taking, cant = WC.Mail.Taking(), select(2, WC.Mail.CanCollect())
	local detail = more > 0 and "More mail not shown" or #mails == 0 and inbox.summary(WC.Style.Ago) or "No free contents"
	if full then detail = "Bags full: items stay"
	elseif missing then detail = "Loading attachments"
	elseif things == 0 and coins > 0 then detail = "Money only"
	elseif things > 0 then detail = things == 1 and "1 item" or ("%d items"):format(things) end
	if not cant and coins == 0 and (full or things == 0) and not canLoadMore then
		cant = full and "Bags full" or missing and "Loading attachments" or "Empty"
	end
	local revision = WC.Mail.Revision()
	local function collect()
		if not cant and revision == WC.Mail.Revision() and WC.Mail.CanCollect() then WC.Mail.Collect() end
	end
	out[#out + 1] = WC.Row.Command { key = "all", name = "Take all", icon = { file = MAIL_ICON },
		detail = taking and ("Taking   %d"):format(taking.took) or (cant == "Loading mail" and cant or detail),
		right = coins > 0 and money(coins) or nil,
		action = { cant = cant, wait = taking ~= nil, words = "Take all", fn = collect },
		mouseToken = table.concat({ revision, things, coins, cant or "", tostring(full), tostring(missing) }, ":"),
		mails = mails, full = full, unshown = more, missing = missing }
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
-- Detail uses the same reading as the row, including what will stay in the mailbox.
local function takeAllLines(row)
	local lines = { striped = true, cols = { { title = "units" }, { title = "money" } } }
	local units, order, coins, left = {}, {}, 0, {}
	for _, m in ipairs(row.mails) do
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
	local cash = coins > 0 and { text = "Money", cells = { nil, money(coins) } }
	if row.full then
		if cash then lines[#lines + 1] = cash end
		lines[#lines + 1] = { text = "BAGS FULL - ITEMS STAY", kind = "head", cols = true }
	end
	for _, id in ipairs(order) do
		local u = units[id]
		lines[#lines + 1] = { text = u.name or "?", icon = u.icon, cells = { WC.Style.Count(u.n), nil } }
	end
	if not row.full and cash then lines[#lines + 1] = cash end
	if row.unshown > 0 then lines[#lines + 1] = { text = ("%d more not shown"):format(row.unshown), kind = "dim" } end
	if #order == 0 and coins == 0 and not row.missing then lines[#lines + 1] = { text = row.detail, kind = "dim" } end
	for i, m in ipairs(left) do
		if i == 1 then lines[#lines + 1] = { text = "LEAVES", kind = "head", cols = true } end
		lines[#lines + 1] = { text = m.sender or "?", cells = { nil, m.gm and "GM" or ("COD %s"):format(money(m.cod)) } }
	end
	return lines
end
function inbox.panel(t, item)
	local summary = { text = inbox.summary(WC.Style.Ago), wrap = true }
	if item and item.key == "all" then
		local lines = takeAllLines(item)
		if item.detail ~= summary.text then table.insert(lines, 1, summary) end
		return t:Lines(lines)
	end
	if item and item.cached then
		local saved = item.cached
		local lines = { summary, { text = saved.subject or "", wrap = true }, { text = saved.sender or "?", value = saved.read and "Read" or "Unread" } }
		if (saved.money or 0) > 0 then lines[#lines + 1] = { text = "Money", value = money(saved.money) } end
		if (saved.cod or 0) > 0 then lines[#lines + 1] = { text = "COD", value = money(saved.cod) } end
		if (saved.attached or 0) > 0 then lines[#lines + 1] = { text = "Attachments", value = tostring(saved.attached) } end
		return t:Lines(lines)
	end
	local m = item and item.m
	if not m then return t:Lines({}) end
	t:Form(item.ident, m.subject or m.sender or "Mail", item.fields)
	local lines = mailLines(t, m, item.tip ~= nil)
	table.insert(lines, 1, summary)
	t:Lines(lines)
end

-- Send ---------------------------------------------------------------------------------------------
-- Compose keeps Blizzard's attachment slots.
sendPlace = { id = "send", title = "Send", layout = "split", closed = function() return not WC.Mail.Open() end }
-- Send door's line of state: its active draft, who it is to and what it carries;
-- after our own Send succeeds (d.kept with nothing else entered), it reads "none"
function sendPlace.summary()
	if not WC.Mail.Open() then return "At a mailbox" end
	local d, draft = WC.Mail.draft, {}
	local carried = #WC.Mail.Attached()
	local started = d and (not d.kept or d.subject ~= "" or d.body ~= "" or d.money > 0 or carried > 0)
	if started and d.to ~= "" then draft[#draft + 1] = d.to end
	if carried > 0 then draft[#draft + 1] = ("%d attached"):format(carried) end
	return #draft > 0 and table.concat(draft, "   ") or "none"
end
local coin = { 1 }
local invalid, validatedDraft, notice = {}, nil, nil
local slotAt = 1 -- the slot lit
local shownItem = {} -- the panel's item: { at (the slot), tip }
function sendPlace.head() return gold() end
-- composing while the page shows; not once it is left or the window hidden
local function away() WC.Mail.Composing(false); shownItem = {} end
sendPlace.leave, sendPlace.hidden = away, away
local function sendTerms()
	local live = WC.Mail.draft
	return contents({ live.to, live.subject, live.body, tostring(live.cod), tostring(live.money),
		tostring(WC.Mail.Postage()) }, WC.Mail.Attached(), GetSendMailItemLink)
end
function sendPlace.items(t)
	local d = WC.Mail.draft
	if validatedDraft ~= d then validatedDraft, invalid, notice, shownItem = d, {}, nil, {} end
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
	local to = WC.Row.Field { key = "to", name = d.to ~= "" and d.to or "Name", tone = d.to == "" and "hint" or nil, widget = { type = "field" },
		label = "TO", mouseToken = d, stepWords = #alts > 0 and "Yours" or nil }
	if #alts > 0 then
		local chosen
		for i, name in ipairs(alts) do if name == d.to then chosen = i end end
		local function pick(i)
			if WC.Mail.Open() and WC.Mail.draft == d then d.to, d.kept = alts[i], nil end
		end
		to.widget.choices = { label = "Yours", names = alts, chosen = chosen, pick = pick }
		to.step = function(dir) pick(chosen and (chosen - 1 + dir) % #alts + 1 or dir > 0 and 1 or #alts) end
	end
	if WC.CanType() then to.action = { words = "Type", fn = typed("to", "to") } end
	out[#out + 1] = to
	for _, f in ipairs({ { "subject", "SUBJECT" }, { "body", "BODY" } }) do
		local row = WC.Row.Field { key = f[1], name = d[f[1]] ~= "" and d[f[1]] or "None", tone = d[f[1]] == "" and "hint" or nil, label = f[2],
			widget = { type = f[1] == "body" and "area" or "field" }, mouseToken = d }
		if WC.CanType() then row.action = { words = "Type", fn = typed(f[1], f[1]) } end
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
	local lit, held = bySlot[slotAt], CursorHasItem()
	-- the item shown stays through a take or a put (the slot reads empty a moment between them)
	if lit then shownItem = { at = slotAt, tip = lit.id and ("item:" .. lit.id) or nil } elseif shownItem.at ~= slotAt then shownItem = {} end
	local cant = select(2, WC.Mail.CanClick())
	local words = held and (lit and "Swap" or "Attach") or lit and "Take" or nil
	local shownSlots = {}
	local function attachmentKey(it)
		local link = it and GetSendMailItemLink and GetSendMailItemLink(it.slot)
		return not it and "empty" or link and it.n and (link .. "\0" .. it.n) or nil
	end
	for i = 1, ATTACHMENTS_MAX_SEND do shownSlots[i] = attachmentKey(bySlot[i]) end
	out[#out + 1] = WC.Row.Field { key = "slots", name = "", label = "ATTACHED", tip = shownItem.tip,
		-- a click or a drop on a slot is its press, as on Blizzard's (the row dim: its slots take no mouse)
		widget = { type = "slots", items = items, active = slotAt, token = function(i)
			if t:Top() ~= sendPlace or WC.Mail.draft ~= d or not WC.Mail.CanClick() then return end
			local now
			for _, it in ipairs(WC.Mail.Attached()) do if it.slot == i then now = it break end end
			local at = attachmentKey(now)
			if not at or at ~= shownSlots[i] then return end
			local kind, _, link = GetCursorInfo()
			if kind and (kind ~= "item" or not link) or not kind and not now then return end
			return table.concat({ tostring(d), i, at, link or "empty" }, "\0")
		end, onCell = function(i)
			slotAt = i
			t.chosen = "slots"
			WC.Mail.Click(i)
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
		action = (words or cant) and { cant = cant, words = words, fn = words and function() WC.Mail.Click(slotAt) end } }
	-- money, or a COD with something attached (Blizzard's radio buttons, as one row's two values)
	local canCOD = #attached > 0 and C_Mail.IsCODEnabled()
	if d.cod and not canCOD then
		d.cod = false
		if d.money > 0 then
			d.money = 0
			notice = "No COD attachment. No money will be sent."
			say("send:send", notice)
		end
	end
	local how = WC.Row.Field { key = "how", name = d.cod and "COD" or "Money", label = "MONEY", inline = true, disabled = not canCOD, mouseToken = d,
		stepWords = canCOD and "Money / COD" or nil, step = canCOD and function() d.cod = not d.cod end or nil }
	-- with the mouse, Blizzard's two choices as a dropdown at the row
	if canCOD then
		how.widget = { type = "choices", names = { "Send money", "Cash on delivery" }, chosen = d.cod and 2 or 1, pick = function(i)
			if WC.Mail.Open() and d == WC.Mail.draft then d.cod, notice = i == 2, nil end
		end }
	end
	out[#out + 1] = how
	local amount = WC.MoneyRow(t, "amount", "Amount", d.money, function(n) d.money, notice = n, nil end, coin, {
		zero = true, done = function(i) invalid[i] = nil end, validate = function(i, n, total)
			local ok = n and n >= 0 and (i == 1 or n < 100) and total and total < 2^53
			invalid[i] = not ok or nil
			return ok
		end })
	out[#out + 1] = amount
	-- the send: the player's press; its sum what leaves the bags now (a COD's money is asked of the
	-- receiver, never paid here)
	local terms = sendTerms()
	local _, reason, review = WC.Mail.CanSend()
	local postage = WC.Mail.Postage()
	local cost = postage and postage + (d.cod and 0 or d.money)
	local words = cost and "Send for " .. money(cost) or "Reading postage"
	local summary = { words, "to " .. d.to, d.subject }
	for _, it in ipairs(attached) do summary[#summary + 1] = itemWords(it.name, it.n) end
	if d.cod then summary[#summary + 1] = "COD " .. money(d.money) end
	local s = WC.Mail.Sending()
	local state = s and s.state == "unknown" and s.why or s and GetTime() - s.at < SAID_FOR and (s.state == "out" and "Sending" or s.state == "sent" and "Sent" or s.why) or nil
	local cant = next(invalid) and "Check amount" or reason or not terms and "Reading"
	local row = cant and WC.Row.Command or WC.Row.Thing
	out[#out + 1] = row { key = "send", verbRows = 2, name = words, right = cost and money(cost), detail = state or saying("send:send"), label = "SEND",
		-- the send out and unanswered, then answered (the row's own light for each: Style.Charge)
		landed = state == "Sent" and s.at or nil,
		action = { wait = s and s.state == "out", cant = cant,
			words = words, confirm = table.concat(summary, " ") .. "?", secure = true, hold = WC.HOLD, expect = terms, fn = function()
			if not terms or d ~= WC.Mail.draft or next(invalid) or terms ~= sendTerms() then return end
			local ok, why = WC.Mail.Send(review)
			if not ok then say("send:send", why) end
		end } }
	return out
end
function sendPlace.panel(t)
	local d = WC.Mail.draft
	local lines = { { text = "Postage", value = WC.Mail.Postage() and money(WC.Mail.Postage()) or "Reading" } }
	if d.money > 0 then lines[#lines + 1] = { text = d.cod and "COD" or "Money", value = money(d.money) } end
	if notice then lines[#lines+1] = { text = notice } end
	t:Lines(lines)
end

WC.MailPlaces = { inbox = inbox, send = sendPlace }
-- Review the envelope an errand prepared on the Counter’s Send page.
WC.Module("MailPlaces"):On("MAIL_COMPOSE", function()
	if not tool() then return end
	if tool():Top() ~= sendPlace then
		tool():Home()
		tool():Push(sendPlace)
	end
	if WC.Pages and WC.Pages.ShowTab then WC.Pages.ShowTab("Counter") end
end)
