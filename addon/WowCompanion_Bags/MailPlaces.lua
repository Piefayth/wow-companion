-- Counter mailbox: the pad opens a letter; a mouse click reads it beside the inbox.
-- Compose edits the actual outgoing mail; only the named Send press submits it.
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
-- the letter the mouse selected, as it stood when it was selected (its envelope): its actions act on
-- that letter only, never another that took its place
local selectedLetter
local selectedAt, selectedKey -- the click (ToolPage's tool.selection) and the row that selected it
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
		if id then showChart(t, id, math.floor(bid / n)) end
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
local letterDetails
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
		local stamp = envelope(m)
		local terms = stamp and (stamp .. "\0" .. WC.Mail.Revision())
		local function answered(row) return function(why) if why then say(key(row), why) end end end
		if m.money > 0 then
			out[#out + 1] = { kind = "command", key = "money", name = "Money", right = money(m.money), icon = [[Interface\Icons\INV_Misc_Coin_01]],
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
			out[#out + 1] = { kind = "command", key = row, name = itemWords(it.name, it.n), icon = it.icon, tip = "item:" .. it.id,
				detail = saying(key(row)), label = i == 1 and "ATTACHED" or nil, right = m.cod > 0 and money(m.cod) or nil,
				cant = select(2, WC.Mail.CanTake(m, it)) or (m.cod > 0 and not terms and "Reading"),
				press = { words = m.cod > 0 and ("Pay %s"):format(money(m.cod)) or "Take", secure = m.cod > 0 or nil,
					hold = m.cod > 0 and WC.HOLD or nil, expect = terms,
					fn = function()
						local ok, why = WC.Mail.Take(m, it, answered(row))
						if not ok then say(key(row), why) end
					end } }
		end
		-- Blizzard's own word for what the mail allows: delete, or return to its sender
		local word = m.canDelete and "Delete" or "Return"
		out[#out + 1] = { kind = "command", key = "end", name = word, detail = saying(key("end")), label = "MAIL",
			icon = [[Interface\Icons\INV_Misc_Note_02]], cant = select(2, WC.Mail.CanAct(m)) or not terms and "Reading",
			press = { words = word, secure = true, hold = WC.HOLD, expect = terms, fn = function()
				local ok, why = (m.canDelete and WC.Mail.Delete or WC.Mail.Return)(m)
				if ok then tool():Pop() else say(key("end"), why) end
			end } }
		return out
	end
	function place.panel(t)
		local m = current(place)
		if not m then return t:Lines({}) end
		if WC.Mouse() then
			local rev = WC.Mail.Revision()
			local tok = envelope(m)
			selectedLetter = { index = m.index, token = tok, revision = rev }
			return letterDetails(t, { key = place.id, m = m })
		end
		t:Lines(mailLines(t, m))
	end
	return place
end
-- the game closed the mail at index: a page on it closes, a page on one after it moves up
WC.Module("MailPlacesClosed"):On("MAIL_CLOSED_ITEM", function(index)
	if selectedLetter and index <= selectedLetter.index then selectedLetter = nil end
	local t = tool()
	local row = t and t:Chosen()
	if row and row.m and index <= row.m.index then t:LetGo(nil) end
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
local function inboxChanged()
	if selectedLetter and selectedLetter.duplicate then selectedLetter = nil end
end
local mailEvents = WC.Module("MailMouseReview")
mailEvents:Event("MAIL_INBOX_UPDATE", inboxChanged)
mailEvents:Event("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
	if kind == Enum.PlayerInteractionType.MailInfo then selectedLetter = nil end
end)
inbox.leave = function() selectedLetter = nil end
-- Live headers or this character's last reading. A pending-mail flag is not a count.
function inbox.summary()
	local letters, more, at = WC.Mail.Letters()
	local new = not WC.Mail.Open() and HasNewMail and HasNewMail()
	if not letters and WC.Mail.Open() then return "Loading mail" end
	if not letters then return new and "New mail - visit mailbox" or "Not checked yet" end
	local n, unread = #letters + (more or 0), 0
	for _, m in ipairs(letters) do if not m.read then unread = unread + 1 end end
	local words = n == 0 and "No mail" or ("%d %s"):format(n, n == 1 and "letter" or "letters")
	if unread > 0 then words = words .. (", %d unread%s"):format(unread, more > 0 and " shown" or "") end
	if at then return (new and "New mail; " or "") .. "Last checked " .. WC.Style.Ago(at) .. ": " .. words end
	return words
end
-- the band's summary of what was read; mail still loading is Take all's to say, alone
function inbox.head()
	if WC.Mail.Open() and not WC.Mail.Letters() then return gold() end
	return gold(), inbox.summary()
end
-- the runs, each mail in the first it fits, the house's first; MAIL every other
local KINDS = { { "SOLD", function(m) return m.invoice == "seller" or m.invoice == "seller_temp_invoice" end }, { "BOUGHT", function(m) return m.invoice == "buyer" end },
	{ "CAME BACK", function(m) return m.returned and not m.invoice end }, { "OUTBID", function(m) return m.houseKind == "outbid" end },
	{ "MAIL", function() return true end } }
local function mailRow(m, duplicate)
	local first = m.items[1]
	-- every mail in the inbox opens to read (and Return/Delete): usable stop even for a COD past the gold
	-- a letter is a thing: with the mouse its panel holds all of it (no page of its own)
	local row = { kind = "thing", key = keyOf(m), icon = first and first.icon or m.icon, m = m, duplicate = duplicate }
	if WC.Mouse() then row.mouseToken = WC.Mail.Revision() else row.go = mailPlace(m) end
	if not m.gm and m.cod == 0 and (m.money > 0 or first) and WC.Mail.CanCollect() then
		row.square = { words = "Take letter", fn = function() WC.Mail.CollectLetter(m) end }
	end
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
		-- the errands done at a mailbox, each a state row (Style.StateRow) saying its one state (WC.Errands.State),
		-- never dim: away its verb greys with its word and Guide here takes it there
		for _, e in ipairs(E.List()) do
			if not e.doneAt and e.press and e.place and e.place.nearest == "mailbox" then
				local st = E.State(e)
				out[#out + 1] = { kind = "thing", key = "errand:" .. e.id, name = e.text or "A step", mouseToken = e.id, e = e,
					state = { words = st.words, tone = st.tone, count = st.count, away = "" }, wait = st.wait, cant = st.cant,
					press = st.press or (st.cant and { words = st.verb }) or nil,
					square = E.Where(e) and { words = "Guide here", fn = function() E.Aim(e) end } or nil,
					menu = { { "Remove errand", function() if E.Get(e.id) == e then E.Remove(e.id) end end, hold = WC.HOLD } },
					icon = [[Interface\Icons\INV_Misc_Note_01]], label = #out == 0 and "ERRANDS" or nil }
			end
		end
	end
	if not WC.Mail.Open() then
		inbox.empty = inbox.summary()
		for i, m in ipairs(WC.Mail.Letters() or {}) do
			out[#out + 1] = { kind = "thing", key = "letter:" .. i, name = m.sender or "?", detail = m.subject,
				icon = m.icon, label = i == 1 and "LAST CHECKED" or nil }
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
	local detail = more > 0 and "More mail not shown" or #mails == 0 and "No mail" or "No free contents"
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
	out[#out + 1] = { kind = "command", key = "all", name = "Take all", icon = MAIL_ICON, wait = taking ~= nil or nil,
		detail = taking and ("Taking   %d"):format(taking.took) or (cant == "Loading mail" and cant or detail),
		right = coins > 0 and money(coins) or nil, cant = cant,
		press = { words = "Take all", fn = collect },
		mouseToken = table.concat({ revision, things, coins, cant or "", tostring(full), tostring(missing) }, ":"),
		mails = mails, full = full, unshown = more, missing = missing }
	local runs, names = {}, {}
	for _, m in ipairs(mails) do
		if WC.Mouse() then
			local id = (m.sender or "") .. "\0" .. (m.subject or "")
			names[id] = (names[id] or 0) + 1
		end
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
			local row = mailRow(m, WC.Mouse() and names[(m.sender or "") .. "\0" .. (m.subject or "")] > 1)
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
local function detailLines(lines)
	local details = {}
	for _, line in ipairs(lines) do
		local text = line.text or ""
		if line.value then text = text .. ": " .. line.value end
		if line.cells then
			for i, col in ipairs(lines.cols or {}) do
				if line.cells[i] then text = text .. "   " .. col.title .. ": " .. line.cells[i] end
			end
		end
		details[#details + 1] = { text = text }
	end
	return details
end
letterDetails = function(t, row)
	local m = row.m
	local selected, revision = selectedLetter, WC.Mail.Revision()
	local function changed()
		t:Details({ { text = "The mailbox changed. Select the letter again." } }, row.key)
	end
	local env = envelope(m)
	if selected and selected.index == m.index and not (row.duplicate and selected.revision ~= revision)
		and selected.sender == m.sender and selected.subject == m.subject and selected.cod == m.cod then
		if selected.token == nil and env ~= nil then
			selected.token, selected.revision = env, revision
		elseif selected.took then
			selected.token, selected.revision, selected.took = env, revision, nil
		end
	end
	if not selected or selected.index ~= m.index or selected.token ~= env
		or row.duplicate and selected.revision ~= revision then return changed() end
	local graph
	local details = detailLines(mailLines(t, m, false, function(_, id, each)
		graph = function() chart(t, id, each) end
	end))
	local subject = m.subject and m.subject ~= "" and m.subject or "(No subject)"
	-- Auction invoices also need to identify the actual envelope before it can be removed.
	if m.house then table.insert(details, 1, { text = (m.sender or "?") .. ": " .. subject }) end
	local function action(label, id, disabled, run, context)
		details[#details + 1] = { label = label, secure = true, context = context, disabled = disabled or not selected.token and "Waiting for attachment details.",
			token = selected.token and table.concat({ selected.token, revision, id }, "\0"), run = function()
				local now = WC.Mail.Open() and WC.Mail.Inbox()[selected.index]
				if not selected.token or selected ~= selectedLetter or revision ~= WC.Mail.Revision() or not now or envelope(now) ~= selected.token then
					selectedLetter = nil
					return changed()
				end
				local ok, why = run(now)
				if ok == false then say(row.key, why) end
			end }
	end
	local function answered(why) if why then say(row.key, why) end end
	if m.money > 0 then
		action("Take " .. money(m.money), "money", select(2, WC.Mail.CanTake(m)), function(now)
			local ok, why = WC.Mail.Take(now, nil, answered)
			if ok ~= false then selected.took = true end
			return ok, why
		end)
	end
	for _, it in ipairs(m.items) do
		local item = it
		local name = itemWords(GetInboxItemLink and GetInboxItemLink(m.index, it.slot) or it.name, it.n)
		local slot = #m.items > 1 and ("#" .. it.slot .. " ") or ""
		details[#details + 1] = { text = slot .. name }
		action(slot .. (m.cod > 0 and ("Pay " .. money(m.cod)) or "Take item"), it.slot, select(2, WC.Mail.CanTake(m, it)),
			function(now)
				local ok, why = WC.Mail.Take(now, item, answered)
				if ok ~= false then selected.took = true end
				return ok, why
			end, name)
	end
	if not m.gm and m.cod == 0 and (#m.items > 1 or #m.items > 0 and m.money > 0) then
		action("Take letter contents", "letter", select(2, WC.Mail.CanCollect()), WC.Mail.CollectLetter)
	end
	local word = m.canDelete and "Delete" or "Return"
	action(word .. " letter", word, select(2, WC.Mail.CanAct(m)), function(now)
		local ok, why = (now.canDelete and WC.Mail.Delete or WC.Mail.Return)(now)
		if ok then selectedLetter = nil end
		return ok, why
	end)
	local note = saying(row.key)
	if note then details[#details + 1] = { text = note } end
	t:Details(details, row.key, graph)
end
function inbox.panel(t, item)
	local m = item and item.m
	if WC.Mouse() then
		if m then
			-- selected now (a click, again too: t.selection): the letter as it stands; a letter the
			-- mailbox changed under its selection stays unselected until it is clicked again
			if selectedAt ~= t.selection or selectedKey ~= item.key then
				selectedAt, selectedKey = t.selection, item.key
				selectedLetter = { index = m.index, token = envelope(m), revision = WC.Mail.Revision(),
					duplicate = item.duplicate, sender = m.sender, subject = m.subject, cod = m.cod }
			end
			return letterDetails(t, item)
		end
		if item and item.e then return WC.AuctionBuying.ErrandDetails(t, item.e, item.key) end
		if item and item.key == "all" then return t:Details(detailLines(takeAllLines(item)), item.key) end
		return t:Details({ { text = WC.Mail.Open() and "Select a letter to read it." or inbox.summary() } }, nil)
	end
	if item and item.key == "all" then return t:Lines(takeAllLines(item)) end
	if item and item.e then return t:Lines({ { text = item.e.text or "", kind = "title" } }) end
	if not m then return t:Lines({}) end
	t:Lines(mailLines(t, m, item.tip ~= nil))
end

-- Send ---------------------------------------------------------------------------------------------
-- Compose keeps Blizzard's attachment slots. Mouse edits the fields directly and sends beside
-- the outgoing terms; the pad uses the same draft, with its usual coin editor and held Send.
local SEND_WORDS = "Send"
sendPlace = { id = "send", title = "Send", layout = "split", closed = function() return not WC.Mail.Open() end }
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
	local to = { kind = "field", key = "to", name = d.to ~= "" and d.to or "Name", hint = d.to == "", field = true,
		label = "TO", mouseToken = d, stepWords = #alts > 0 and "Yours" or nil }
	if #alts > 0 then
		to.step = function(dir)
			local at = 0
			for i, n in ipairs(alts) do if n == d.to then at = i end end
			d.to, d.kept = alts[(at - 1 + dir) % #alts + 1], nil
		end
	end
	if WC.CanType() then to.press = { words = "Type", fn = typed("to", "to") } end
	out[#out + 1] = to
	-- with the mouse the player's characters are a dropdown under the name (the d-pad's left and right)
	if WC.Mouse() and #alts > 0 then
		local chosen
		for i, n in ipairs(alts) do if n == d.to then chosen = i end end
		out[#out + 1] = { kind = "field", key = "recipients", name = "My characters", right = chosen and alts[chosen] or nil, mouseToken = d,
			choices = { names = alts, chosen = chosen, pick = function(i)
				if WC.Mail.Open() and d == WC.Mail.draft then d.to, d.kept = alts[i], nil end
			end } }
	end
	for _, f in ipairs({ { "subject", "SUBJECT" }, { "body", "BODY" } }) do
		local row = { kind = "field", key = f[1], name = d[f[1]] ~= "" and d[f[1]] or "None", hint = d[f[1]] == "", field = true, label = f[2],
			area = f[1] == "body" or nil, mouseToken = d }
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
	local lit, held = bySlot[slotAt], CursorHasItem()
	-- the item shown stays through a take or a put (the slot reads empty a moment between them)
	if lit then shownItem = { at = slotAt, tip = lit.id and ("item:" .. lit.id) or nil } elseif shownItem.at ~= slotAt then shownItem = {} end
	local words = held and (lit and "Swap" or "Attach") or lit and "Take" or nil
	local shownSlots = {}
	local function attachmentKey(it)
		local link = it and GetSendMailItemLink and GetSendMailItemLink(it.slot)
		return not it and "empty" or link and it.n and (link .. "\0" .. it.n) or nil
	end
	if WC.Mouse() then
		for i = 1, ATTACHMENTS_MAX_SEND do shownSlots[i] = attachmentKey(bySlot[i]) end
	end
	out[#out + 1] = { kind = "field", key = "slots", name = "", label = "ATTACHED", tip = shownItem.tip,
		cant = select(2, WC.Mail.CanClick()),
		-- a click or a drop on a slot is its press, as on Blizzard's (the row dim: its slots take no mouse)
		slots = { items = items, active = slotAt, token = function(i)
			if t:Top() ~= sendPlace or WC.Mail.draft ~= d or not WC.Mouse() or not WC.Mail.CanClick() then return end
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
		press = words and { words = words, fn = function() WC.Mail.Click(slotAt) end } or nil }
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
	local how = { kind = "field", key = "how", name = d.cod and "COD" or "Money", label = "MONEY", inline = true, dim = not canCOD, mouseToken = d,
		stepWords = canCOD and "Money / COD" or nil, step = canCOD and function() d.cod = not d.cod end or nil }
	-- with the mouse, Blizzard's two choices as a dropdown at the row
	if WC.Mouse() and canCOD then
		how.choices = { names = { "Send money", "Cash on delivery" }, chosen = d.cod and 2 or 1, pick = function(i)
			if WC.Mail.Open() and d == WC.Mail.draft then d.cod, notice = i == 2, nil end
		end }
	end
	out[#out + 1] = how
	local amount = WC.AuctionBuying.MoneyRow(t, "amount", "Amount", d.money, function(n) d.money, notice = n, nil end, coin, {
		zero = true, direct = WC.Mouse(), done = WC.Mouse() and function(i) invalid[i] = nil end or nil, validate = WC.Mouse() and function(i, n, total)
			local ok = n and n >= 0 and (i == 1 or n < 100) and total and total < 2^53
			invalid[i] = not ok or nil
			return ok
		end })
	if WC.Mouse() then amount.label, amount.name, amount.money.active = "Amount", "", nil end
	out[#out + 1] = amount
	if WC.Mouse() then return out end
	-- the send: the player's press; its sum what leaves the bags now (a COD's money is asked of the
	-- receiver, never paid here)
	local terms = sendTerms()
	local cost = WC.Mail.Postage() + (d.cod and 0 or d.money)
	local s = WC.Mail.Sending()
	local state = s and GetTime() - s.at < SAID_FOR and (s.state == "out" and "Sending" or s.state == "sent" and "Sent" or s.why) or nil
	out[#out + 1] = { kind = "command", key = "send", name = SEND_WORDS, right = money(cost), detail = state or saying("send:send"), label = "SEND",
		-- the send out and unanswered, then answered (the row's own light for each: Style.Charge)
		wait = s and s.state == "out" or nil, landed = state == "Sent" and s.at or nil,
		cant = select(2, WC.Mail.CanSend()) or not terms and "Reading",
		-- held, as every spend is (WC.HOLD)
		press = { words = SEND_WORDS, secure = true, hold = WC.HOLD, expect = terms, fn = function()
			local ok, why = WC.Mail.Send()
			if not ok then say("send:send", why) end
		end } }
	return out
end
function sendPlace.panel(t)
	local d = WC.Mail.draft
	if WC.Mouse() then
		if not WC.Mail.Open() then return t:Details({ { text = "Visit a mailbox to send mail." } }, nil) end

		local shown = sendTerms()
		local at = WC.Mail.Attached()
		local subject = d.subject ~= "" and d.subject or at[1] and itemWords(at[1].name, at[1].n)
		local details = { { text = "To: " .. (d.to ~= "" and d.to or "(no recipient)") }, { text = "Subject: " .. (subject or "(no subject)") } }
		for _, it in ipairs(at) do
			details[#details + 1] = { text = itemWords(GetSendMailItemLink and GetSendMailItemLink(it.slot) or it.name, it.n) }
		end
		details[#details + 1] = { text = "Postage: " .. money(WC.Mail.Postage()) }
		if d.money > 0 then details[#details + 1] = { text = (d.cod and "Collect on delivery: " or "Send money: ") .. money(d.money) } end
		local s = WC.Mail.Sending()
		local state = s and (s.state == "out" and "Sending" or GetTime() - s.at < SAID_FOR and (s.state == "sent" and "Sent" or s.why))
		local feedback = notice or state or saying("send:send")
		if feedback then details[#details + 1] = { text = feedback } end
		details[#details + 1] = { label = "Send mail", secure = true, token = shown,
			disabled = not shown and "Waiting for attachment details." or next(invalid) and "Enter a whole coin amount; silver and copper must be 0-99." or select(2, WC.Mail.CanSend()), run = function()
				if not shown or not WC.Mail.Open() or next(invalid) or shown ~= sendTerms() then return say("send:send", "Draft changed. Review before sending.") end
				local ok, why = WC.Mail.Send()
				if not ok then say("send:send", why) end
			end }
		return t:Details(details, nil)
	end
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
