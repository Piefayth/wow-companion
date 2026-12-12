-- dev-load: never (mailbox commands, draft and outstanding send belong to the session's event handlers)
-- The mailbox (WC.Mail): whether one is open, its mail as read, and taking from it, returning and
-- deleting, as Blizzard's mail window does them (Blizzard_MailFrame/MailFrame.lua). The Counter's
-- mailbox doors (WowCompanion_Bags' MailPlaces.lua) are its pages; the house's mail is what the trade record
-- (Trade.lua) owes and notes as collected.
--
-- Only a MailInfo interaction opens the mailbox. Its hide or MAIL_CLOSED ends the visit.
-- A send waits for its own reply across visits.
--
-- WC.Mail.Open() -> whether a mailbox is open.
-- WC.Mail.Inbox() -> mails, more, canLoadMore: every mail the game shows now, in its order, and how many the server
--   has not shown yet, and whether there is room to request those. A mail: { index, sender, subject, icon, money, cod, days, read, gm, canDelete,
--   attached (how many attachments), items = { { slot, id, n, name, icon } }, invoice ("seller", "buyer"...),
--   name and count (the invoice's item), other, bid, deposit, cut, etaHour, etaMin (the invoice's other
--   party, price, deposit, the house's cut and, for a sale pending, when its money comes), returned (an
--   auction's return), houseKind ("invoice", "expired", "canceled", "outbid") and house (the house's, by
--   the header alone: below) }.
-- WC.Mail.Text(mail) -> its letter's text, asked of the game once a mail (kept until the inbox changes):
--   reading it marks it read, as Blizzard's window does as a mail is opened (the Counter's Inbox preview: the
--   player's choice, 2026-12-06).
-- WC.Mail.Collect(pick, onDone, errand) takes, one thing at a time, every attachment and money
--   pick(mail, item, owed) says (item nil: its money; pick nil: everything), as Blizzard's Open All
--   takes: COD and GM mail passed over, the next only once the last command is done (C_Mail.
--   IsCommandPending) and 0.15 s on, a thing the game refused (MAIL_FAILED, or its mail still holding
--   it) not asked again. With no empty bag slots only money is taken; what is left is said with why. A house invoice whose invoice the
--   game has not given yet (GetInboxInvoiceInfo empty, as Blizzard's window guards) is not taken from,
--   said, until it is read: taken unread, its money left no line (2026-12-08, 23:47). What was the house's, an errand's
--   ("taken") or an item the record owes is noted in the trade record, never
--   before. onDone(why) as it ends. WC.Mail.Taking() -> the collect running ({ took }) | nil; the bus
--   says MAIL_TAKE at each change.
-- WC.Mail.Take(mail, item, onDone) one attachment (item nil: its money), taken inside the press that
--   asks (a COD's paid by it: the game's terms for a COD take from code are not measured yet); false,
--   why when it cannot (CanTake). onDone(why) once the game answered: why nil when it landed.
-- WC.Mail.House(mail, item, owed) whether a thing is the house's to collect.
-- WC.Mail.Return(mail), WC.Mail.Delete(mail): a press; false, why when it cannot (CanAct).
-- Whether a press may act now is one question beside each, asked by the page for its row and by the
--   press as its first line, so the two cannot disagree: WC.Mail.CanCollect(), CanTake(mail, item),
--   CanAct(mail) (Return, Delete), CanSend(), CanClick() (an attachment slot's) -> true | false, why in a word:
--   "Not here" (no mailbox), "Changed" (that mail is no longer at its place as read), "Loading" (a house
--   invoice not read yet), "Busy" (a
--   collect or a take running, a send out, a command the game has not finished), "Bags full", "Gold"...
--   The bus says MAIL_COMMAND as a return or a delete goes out and as the game is done with it.
-- WC.Mail.Letters() returns headers, overflow, snapshot time and status.
-- MAIL_CHANGED publishes a revision whenever a new observation invalidates the old one.
-- Sending (the Counter's Send page): WC.Mail.draft { to, subject, body, money, cod, kept }, Attached() ->
--   { { slot, id, name, icon, n } }, Click(i) (Blizzard's click on attachment slot i: put, swap or take
--   with the cursor), Postage(), Composing(on) (a bag item
--   used goes into the mail while on), Characters() (this account's others), Send() a press: false, why
--   when it cannot (CanSend); Sending() the last send's state, the bus's MAIL_SEND at each change and MAIL_SENT
--   { to, items, money, cod } as it is sent. After our own Send succeeds, the draft clears while `kept`
--   remembers the recipient for the next mail's To field (so the Send door reads "none").
-- WC.Mail.Compose(to, items, money, keep, by) prepares the remaining order in an empty envelope.
--   Items are quantities, keep gives the bag reserves. The player reviews and sends it on the Counter.
-- The bus says MAIL_CLOSED_ITEM(index) when the game closes the mail at that place (CLOSE_INBOX_ITEM:
-- taken empty, returned or deleted), as Blizzard's window closes its open mail on it.
local M = {}
WC.Mail = M

local open, revision = false, 0
-- A 0/0 before the first inbox update isn't evidence of an empty mailbox.
local inboxUpdated, readFailed, interrupted
local function changed()
	revision = revision + 1
	WC.Style.RedrawHeadIndicators()
	WC.Send("MAIL_CHANGED", revision)
end
local function newMail() return HasNewMail and HasNewMail() or false end
local function loading()
	local shown, total = GetInboxNumItems()
	return not shown or not total or total < shown or shown == 0 and (not inboxUpdated or total > 0 or newMail())
end
local sending -- the last send: { to, items, money, cod, state = "out" | "sent" | "failed", why, at }
local function me() return WC.Trade.Me() end

-- The house's mail, told from the header alone, so a mail is never opened to learn whose it is (opening
-- one, GetInboxText, marks it read: every mail of the player's was marked read by our reader until
-- 2026-12-06). Blizzard's own window never tells them apart unopened; the game's own words do: the
-- subject is one the game writes for the house (its AUCTION_*_MAIL_SUBJECT formats, "Auction won:
-- %s"...) and the mail cannot be replied to, which no letter a player sends is. Only the house's
-- mail that carries an invoice (a sale, a purchase, a sale pending) is opened, as Blizzard's window
-- opens it to show the invoice; a return (expired, canceled) and an outbid are known by their subject.
-- The returns are taken whether or not the record saw the post end (an expiry while logged out is
-- never noted, so the record owes nothing for it: 394 Tangy were left in the mail, 2026-12-04).
local HOUSE = { -- the game's subject format -> what the mail is
	{ AUCTION_SOLD_MAIL_SUBJECT, "invoice" }, { AUCTION_WON_MAIL_SUBJECT, "invoice" },
	{ AUCTION_INVOICE_MAIL_SUBJECT, "invoice" }, { AUCTION_EXPIRED_MAIL_SUBJECT, "expired" },
	{ AUCTION_REMOVED_MAIL_SUBJECT, "canceled" }, { AUCTION_OUTBID_MAIL_SUBJECT, "outbid" },
}
local houseSubjects = {}
for _, h in ipairs(HOUSE) do
	if type(h[1]) == "string" then
		local pat = h[1]:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
		houseSubjects[#houseSubjects + 1] = { "^" .. (pat:gsub("%%s", ".+")) .. "$", h[2] }
	end
end
-- what a mail of the house's is by its header ("invoice", "expired", "canceled", "outbid"), nil when it
-- is not one
local function houseKind(subject, canReply)
	if canReply or type(subject) ~= "string" then return nil end
	for _, h in ipairs(houseSubjects) do if subject:find(h[1]) then return h[2] end end
end

-- one mail as the game shows it at index; only the house's invoices opened
-- Core's gate, taken at load
local pressing = WC.Pressing

local function header(i)
	local packageIcon, stationeryIcon, sender, subject, money, cod, days, count, wasRead, _, _, canReply, isGM = GetInboxHeaderInfo(i)
	if not subject and not sender and not stationeryIcon and not packageIcon then return end
	local kind = houseKind(subject, canReply)
	return { index = i, sender = sender, subject = subject, money = money or 0, cod = cod or 0, days = days,
		read = wasRead, gm = isGM, attached = count, returned = kind == "expired" or kind == "canceled",
		houseKind = kind, house = kind ~= nil,
		icon = (packageIcon and not isGM) and packageIcon or stationeryIcon }
end
local function read(i)
	local m = header(i)
	if not m then return end
	m.revision = revision
	m.canDelete = InboxItemCanDelete(i)
	local kind, count = m.houseKind, m.attached
	m.items = {}
	-- Only a detailed reading needs invoice and attachment data.
	if kind == "invoice" and select(5, GetInboxText(i)) then
		local invoice, itemName, other, bid, _, deposit, cut, _, etaHour, etaMin, n = GetInboxInvoiceInfo(i)
		m.invoice, m.name, m.count = invoice, itemName, n
		m.expected = bid and deposit and cut and bid + deposit - cut
		m.other, m.bid, m.deposit, m.cut, m.etaHour, m.etaMin = other, bid, deposit, cut, etaHour, etaMin
	end
	for slot = 1, count and ATTACHMENTS_MAX_RECEIVE or 0 do
		local name, id, icon, n = GetInboxItem(i, slot)
		if id and n and n > 0 then m.items[#m.items + 1] = { slot = slot, id = id, n = n, name = name, icon = icon } end
	end
	return m
end

function M.Revision() return revision end
function M.Open() return open end
-- Blizzard_MailFrame's InboxMixin:Update asks for the overflow only below 100 shown.
local function canLoadMore(shown, total) return total and total > shown and shown < 100 end
function M.Inbox()
	local out = {}
	local shown, total = GetInboxNumItems()
	if loading() then return out, 0, false end
	for i = 1, shown do
		local m = read(i)
		if m then out[#out + 1] = m end
	end
	return out, total - #out, canLoadMore(shown, total)
end
local texts = {} -- a mail's place -> { sender, subject, text }: asked once, never at each draw
function M.Text(m)
	local t = texts[m.index]
	if t and t.sender == m.sender and t.subject == m.subject then return t.text end
	local text = GetInboxText(m.index)
	-- no answer yet is asked again at the next draw, never kept
	if text and text ~= "" then texts[m.index] = { sender = m.sender, subject = m.subject, text = text } end
	return text
end

-- the same mail still at its place: nothing taken, returned or deleted moved it
local function same(m)
	if not open or m.index > (GetInboxNumItems()) then return false end
	local _, _, sender, subject, money, cod, _, count = GetInboxHeaderInfo(m.index)
	return sender == m.sender and subject == m.subject and (money or 0) == m.money and (cod or 0) == m.cod
		and count == m.attached
end

-- units of each item the house owes this character by mail: bought, or a post cancelled or
-- expired, less what was collected
local function owed()
	local out = {}
	for _, t in ipairs(WC.Trade.Record()) do
		if t.ev == "bought" or t.ev == "cancelled" or t.ev == "expired" then out[t.id] = (out[t.id] or 0) + t.units
		elseif t.ev == "collected" and t.id then out[t.id] = (out[t.id] or 0) - t.count end
	end
	return out
end
function M.House(m, it, due)
	-- its money: an invoice's, and an outbid's refund (the house's by its subject, no invoice in it)
	if not it then return m.invoice ~= nil or m.houseKind == "outbid" end
	return m.invoice == "buyer" or m.returned or (due[it.id] or 0) > 0
end

-- Collecting -------------------------------------------------------------------------------------
-- Blizzard's Open All waits this long between takes, and while a command is out
local MIN_DELAY = 0.15
local SETTLE_TIMEOUT = 1.0
function M.Refusals()
	WowCompanionMarketDB.mailRefusals = WowCompanionMarketDB.mailRefusals or {}
	return WowCompanionMarketDB.mailRefusals
end
local job, result
function M.Collection() return result end
local loop = WC.KeptFrame("Market/Mail.loop")
loop:Hide()

local function finish(why)
	local c = job
	job = nil
	loop:Hide()
	if c.land then interrupted = c.land end
	result = { status = interrupted and "interrupted" or not why and "collected" or c.took > 0 and "partial" or "blocked",
		took = c.took, reason = why }
	if not c.one then WC.Say(("Mail: took %d.%s"):format(c.took, why and (" " .. why) or "")) end
	WC.Send("MAIL_TAKE")
	if c.onDone then c.onDone(why, result) end
end
-- a mail's money as a thing the game may refuse: its mail's sender, subject and sum (a commodity sold in
-- parts is a mail a part, alike but for their sums)
local function moneyKey(m) return "money\0" .. tostring(m.sender) .. "\0" .. tostring(m.subject) .. "\0" .. tostring(m.money) end

-- takes one thing of mail m (it nil: its money) and waits for its answer: what to note if it lands,
-- and where: the mail's place and slot, read again once the command is done
local function take(c, m, it, due)
	local shown, total = GetInboxNumItems()
	result = { status = "pending", took = c.took }
	local l = { index = m.index, sender = m.sender, subject = m.subject, shown = shown, total = total, at = GetTime() }
	if not it then
		l.key, l.rec = moneyKey(m), (m.invoice or m.houseKind == "outbid")
			and { kind = m.invoice or "outbid", name = m.name, count = m.count, money = m.money }
		c.land = l
		TakeInboxMoney(m.index)
	else
		l.key, l.id, l.slot, l.attached = it.id, it.id, it.slot, m.attached
		l.rec = (m.house or c.errand or (due[it.id] or 0) > 0)
			and { kind = m.invoice or (m.returned and "returned") or (c.errand and "taken") or "returned", id = it.id, count = it.n }
		c.land = l
		TakeInboxItem(m.index, it.slot)
	end
end

-- a house invoice the game has not given its invoice yet: what its take would be noted as is unknown
local function unreadInvoice(m) return m.houseKind == "invoice" and not m.invoice end

-- A single-letter tap is not permission for another envelope at the same index.
local function expected(letter, m)
	if (letter.attached or 0) ~= (m.attached or 0) or letter.sender ~= m.sender or letter.subject ~= m.subject or letter.cod ~= m.cod or letter.gm ~= m.gm
		or letter.money ~= m.money or #letter.items ~= #m.items then return false end
	for i, it in ipairs(letter.items) do
		local now = m.items[i]
		if it.slot ~= now.slot or it.id ~= now.id or it.n ~= now.n then return false end
	end
	return true
end
-- A refusal belongs to the content it blocks, not the inbox. What is left is said with why: bags full,
-- the game's refusal (its own red line says why), a COD (paid at its own row, the player's press) or a
-- GM's mail (opened by the player, as Blizzard's Open All leaves it), still loading.
local function takeNext(c)
	if readFailed or loading() then return false, "Inbox unavailable." end
	local due = owed()
	local shown = GetInboxNumItems()
	local letter = c.letter
	if letter and (c.closed or letter.index > shown) then return end
	local full = C_Container.CalculateTotalNumberOfFreeBagSlots() == 0
	local blocked, refused, missing, unread, cod, gm = 0, 0, false, 0, 0, 0
	for i = letter and letter.index or 1, letter and letter.index or shown do
		local m = read(i)
		if not m then return false, "Headers still loading." end
		if (m.attached or 0) > #m.items then missing = true end
		if letter and (letter.revision ~= revision or not expected(letter, m)) then return false, "Letter changed." end
		if unreadInvoice(m) then
			if m.money > 0 or (m.attached or 0) > 0 then unread = unread + 1 end
		elseif m.gm or m.cod > 0 then
			local wanted = m.money > 0 and c.pick(m, nil, due)
			for _, it in ipairs(m.items) do wanted = wanted or c.pick(m, it, due) end
			if wanted and m.gm then gm = gm + 1 elseif wanted then cod = cod + 1 end
		else
			if m.money > 0 and c.pick(m, nil, due) then
				if not c.failed[moneyKey(m)] then take(c, m, nil, due) return true end
				refused = refused + 1
			end
			for _, it in ipairs(m.items) do
				if c.pick(m, it, due) then
					if c.failed[it.id] then refused = refused + 1
					elseif full then blocked = blocked + 1
					else take(c, m, it, due) return true end
				end
			end
		end
	end
	local left = {}
	if blocked > 0 then left[#left + 1] = ("Bags full: %d attachment%s left."):format(blocked, blocked == 1 and "" or "s") end
	if refused > 0 then left[#left + 1] = ("Refused by the game: %d."):format(refused) end
	if cod > 0 then left[#left + 1] = ("COD: %d left to pay."):format(cod) end
	if gm > 0 then left[#left + 1] = ("From a GM: %d to open."):format(gm) end
	if missing then left[#left + 1] = "Attachment details still loading." end
	if unread > 0 then left[#left + 1] = ("Not collected: %d invoice%s still loading."):format(unread, unread == 1 and "" or "s") end
	return false, #left > 0 and table.concat(left, " ") or nil
end

-- Read the last take off the mail it was taken from, as the mailbox itself shows it (never
-- the bags' or the gold's count, which can update late): it landed when the game closed that mail
-- (CLOSE_INBOX_ITEM: emptied), when the inbox has fewer mails than it had less any other the game
-- closed, or when the mail at its place no longer holds it. Another mail closed while the take is out
-- (the mail a take before emptied, gone a moment late: Take all said "N refused" over the sale mails
-- of a commodity sold in parts, 2026-12-09; the cause as tools/test_mailbox.py reproduces it) moves the take's mail up a place if it was under it (CLOSE_INBOX_ITEM's handler
-- keeps the take's place and counts). A take the game refused (MAIL_FAILED, or the mail at its place
-- still holding it) is never noted and never asked again this collect.
local function landed(l)
	if l.failed then return false end
	if l.closed then return true end
	local shown, total = GetInboxNumItems()
	if not shown or not total or shown > total then return false end
	if shown < l.shown or total < l.total then return true end
	local _, _, sender, subject, money, _, _, attached = GetInboxHeaderInfo(l.index)
	if sender ~= l.sender or subject ~= l.subject then return false end
	if not l.id then return money == 0 end
	return l.attached and (attached or 0) < l.attached and select(2, GetInboxItem(l.index, l.slot)) ~= l.id
end
local function settle(c)
	local l = c.land
	c.land = nil
	if c.letter then
		local shown, total = GetInboxNumItems()
		if shown ~= l.shown or total ~= l.total then c.closed = true end
		c.letter.revision = revision
	end
	if not landed(l) then
		local shown, total = GetInboxNumItems()
		local _, _, s2, sub2, m2 = GetInboxHeaderInfo(l.index)
		local log = M.Refusals()
		log[#log + 1] = {
			at = time(), failed = l.failed == true, elapsed = GetTime() - (l.at or 0),
			index = l.index, subject = l.subject, id = l.id, slot = l.slot,
			shown = shown, lShown = l.shown, total = total, lTotal = l.total,
			nowSender = s2, nowSubject = sub2, nowMoney = m2,
		}
		if #log > 25 then table.remove(log, 1) end
		c.failed[l.key] = true
		return false
	end
	if c.letter then
		if not l.id then c.letter.money = 0
		else
			for i, it in ipairs(c.letter.items) do
				if it.slot == l.slot then
					table.remove(c.letter.items, i)
					c.letter.attached = c.letter.attached - 1
					break
				end
			end
		end
	end
	c.took = c.took + 1
	if l.rec then WC.Trade.Note("collected", l.rec) end
	WC.Send("MAIL_TAKE")
	return true
end

loop:SetScript("OnUpdate", function()
	local c = job
	if not c then return loop:Hide() end
	if GetTime() < c.next then return end
	if C_Mail.IsCommandPending() then
		if c.land and GetTime() - c.land.at >= SETTLE_TIMEOUT then return finish("Awaiting inbox confirmation.") end
		c.next = GetTime() + MIN_DELAY
		return
	end
	c.next = GetTime() + MIN_DELAY
	if c.land then
		if not c.land.failed and not landed(c.land) and GetTime() - c.land.at < SETTLE_TIMEOUT then
			return
		end
		local ok = settle(c)
		if c.one then return finish(not ok and "Failed" or nil) end
	end
	local sent, why = takeNext(c)
	if sent then c.checked = nil return end
	if c.letter then return finish(why) end
	local shown, total = GetInboxNumItems()
	if total > shown then
		-- Ask once for a given unchanged page, respecting the game's own cooldown.
		if canLoadMore(shown, total) and c.checked ~= shown then
			local can, delay = C_Mail.CanCheckInbox()
			if can then
				c.checked = shown
				CheckInbox()
				local _, wait = C_Mail.CanCheckInbox()
				if c.next ~= 0 and wait and wait > 0 then c.next = GetTime() + wait end
				return
			end
			if delay and delay > 0 then c.next = GetTime() + delay; return end
		end
		why = (why and why .. " " or "") .. ("%d more not shown."):format(total - shown)
	end
	finish(why)
end)

local function sendOut() return sending ~= nil and sending.state == "out" end
-- a command out (a return, a delete, any the game was found busy with): the bus told as the game is
-- done with it (nothing else says so)
local commands = WC.KeptFrame("Market/Mail.commands")
commands:Hide()
commands:SetScript("OnUpdate", function(self)
	if C_Mail.IsCommandPending() then return end
	self:Hide()
	WC.Send("MAIL_COMMAND")
end)
-- something of ours or the game's is out at the mailbox (a command of the game's found pending is
-- watched to its end, so a row drawn dim for it is drawn again)
local function busy()
	if job ~= nil or sendOut() then return true end
	if not C_Mail.IsCommandPending() then return false end
	commands:Show()
	return true
end
function M.CanCollect()
	if not open then return false, "Not here" end
	if job or sendOut() then return false, "Busy" end
	if interrupted then return false, "Awaiting inbox confirmation" end
	if readFailed then return false, "Reopen mailbox" end
	if loading() then return false, "Loading mail" end
	return true
end
local function collect(pick, onDone, errand, letter)
	local ok, why = M.CanCollect()
	if not ok then return WC.Say(("Mail: %s."):format(why)) end
	result = { status = "pending", took = 0 }
	job = { letter = letter, pick = pick or function() return true end, onDone = onDone, errand = errand,
		took = 0, failed = {}, next = 0 }
	loop:Show()
	WC.Send("MAIL_TAKE")
end
function M.Collect(pick, onDone, errand) collect(pick, onDone, errand) end
-- Same collector and receipts as the inbox, bounded to this one letter. Never continue at
-- a vacated index, even when the next letter looks identical.
function M.CollectLetter(m)
	if not open or m.revision ~= revision or m.gm or m.cod > 0 or m.index > GetInboxNumItems() then return end
	local live = read(m.index)
	if live and expected(m, live) then collect(nil, nil, nil, live) end
end
function M.Taking() return job and { took = job.took } or nil end
function M.CanTake(m, it)
	if not open then return false, "Not here" end
	if interrupted then return false, "Awaiting inbox confirmation" end
	if not same(m) then return false, "Changed" end
	if unreadInvoice(m) then return false, "Loading" end
	if busy() then return false, "Busy" end
	if it and m.cod > GetMoney() then return false, "Gold" end
	if it and C_Container.CalculateTotalNumberOfFreeBagSlots() == 0 then return false, "Bags full" end
	return true
end
function M.Take(m, it, onDone)
	local ok, why = M.CanTake(m, it)
	if not ok then return false, why end
	-- the mail at that place read once: what is taken is it, and whether taking pays is its word, never
	-- m's (a table can answer a second read differently). A COD's take pays: the player's press, or
	-- nothing (Core's gate)
	local live = read(m.index)
	if not live or unreadInvoice(live) then return false, "Loading" end
	if live.cod > 0 and not pressing() then return false, "Press" end
	-- taken now, inside the press; the loop waits for the game's answer
	job = { one = true, onDone = onDone, took = 0, failed = {}, next = GetTime() + MIN_DELAY }
	take(job, live, it and { slot = it.slot, id = it.id, n = it.n }, owed())
	loop:Show()
	WC.Send("MAIL_TAKE")
	return true
end

-- Sending: the outgoing mail, as Blizzard's Send tab makes it -----------------------------------------
-- The draft (M.draft: to, subject, body, money, cod (true: money is a COD)) is ours; its attachments are
-- the game's (ClickSendMailItemButton). SetSendMailMoney measured callable from addon code (from agent
-- code at ForceTaint_Strong, 2026-12-06); SendMail from our own held press measured (a letter to the
-- player's alt arrived, 2026-12-06); SetSendMailCOD not yet.
-- a fresh mail, as Blizzard's Send tab clears itself when the mailbox closes; kept remembers the
-- recipient after our own send succeeds without showing as an active draft on the Send door
local function fresh(to, kept) M.draft = { to = to or "", subject = "", body = "", money = 0, cod = false, kept = kept or nil } end
fresh()
function M.Attached()
	local out = {}
	for i = 1, ATTACHMENTS_MAX_SEND do
		if HasSendMailItem(i) then
			local name, id, icon, n = GetSendMailItem(i)
			out[#out + 1] = { slot = i, id = id, name = name, icon = icon, n = n }
		end
	end
	return out
end
-- a click on attachment slot i, Blizzard's (SendMailAttachmentButton_OnClick, its drop the same):
-- the item on the cursor goes in, swapping what was there onto the cursor; with nothing held, what is
-- there comes onto the cursor. Refused only while a send is out (what it carries is read as it goes)
function M.CanClick()
	if not open then return false, "Not here" end
	if sendOut() then return false, "Busy" end
	return true
end
function M.Click(i)
	local ok, why = M.CanClick()
	if not ok then return false, why end
	ClickSendMailItemButton(i)
	return true
end
function M.Postage() return GetSendMailPrice() or 0 end
-- while our Send page shows, a bag item used at the mailbox goes into the mail, as with Blizzard's Send tab
function M.Composing(on) if open then SetSendMailShowing(on and true or false) end end
-- this account's other characters the trade record names, the To field's choices
function M.Characters()
	local out = {}
	for name in pairs(WowCompanionMarketDB.gold or {}) do
		if name ~= me() then out[#out + 1] = name end
	end
	table.sort(out)
	return out
end
-- whether a press may send the draft now: true, nil, its items, its subject | false, why. Its subject
-- the first item's name when none is given, as Blizzard's
function M.CanSend()
	local d = M.draft
	if not open then return false, "Not here" end
	if busy() then return false, "Busy" end
	if d.to == "" then return false, "No name" end
	local items = M.Attached()
	local subject = d.subject
	if subject == "" and items[1] then subject = items[1].n > 1 and ("%s (%d)"):format(items[1].name, items[1].n) or items[1].name end
	if subject == "" then return false, "No subject" end
	if M.Postage() + (d.cod and 0 or d.money) > GetMoney() then return false, "Gold" end
	if d.cod and d.money > MAX_COD_AMOUNT * COPPER_PER_GOLD then return false, "COD too high" end
	return true, nil, items, subject
end
-- the draft sent: a press
function M.Send()
	-- a mail sent is the player's press, or nothing (Core's gate)
	if not pressing() then return false, "Press" end
	local d = M.draft
	local ok, why, items, subject = M.CanSend()
	if not ok then return false, why end
	SetSendMailCOD(0)
	SetSendMailMoney(0)
	if d.money > 0 then
		if d.cod then SetSendMailCOD(d.money) else SetSendMailMoney(d.money) end
	end
	local carried = {}
	for _, it in ipairs(items) do carried[it.id] = (carried[it.id] or 0) + it.n end
	sending = { to = d.to, items = carried, money = d.cod and 0 or d.money, cod = d.cod and d.money or 0, state = "out",
		at = GetTime(), draft = d, by = d.by }
	SendMail(d.to, subject, d.body)
	WC.Send("MAIL_SEND")
	return true
end
-- the last send: { to, items, money, cod, state ("out", "sent", "failed"), why, at } | nil
function M.Sending() return sending end
-- a send made in Blizzard's own Send tab (theirs shows while ours does not stand in: a fight, the agents
-- off) is the same send to the bus: a post-hook on their Lua, read off what it sends, never a hook on the API
if SendMailFrame_SendMail and SendMailNameEditBox then
	WC.KeptSecureHook(WC.Kept("Market/Mail"), "sendMail", nil, "SendMailFrame_SendMail", function()
		if sendOut() then return end
		local carried = {}
		for _, it in ipairs(M.Attached()) do carried[it.id] = (carried[it.id] or 0) + it.n end
		sending = { to = SendMailNameEditBox:GetText(), items = carried, money = GetSendMailMoney() or 0,
			cod = GetSendMailCOD() or 0, state = "out", at = GetTime() }
	end)
end
local function sendAnswered(state, why)
	if not sendOut() then return end
	local draft = sending.draft
	sending.draft = nil
	sending.state, sending.why, sending.at = state, why, GetTime()
	if state == "sent" then
		-- Closing and reopening can give the player a new draft before this answer.
		if draft == M.draft then fresh(sending.to, true) end
		WC.Send("MAIL_SENT", { to = sending.to, items = sending.items, money = sending.money, cod = sending.cod, by = sending.by })
	end
	WC.Send("MAIL_SEND")
end

-- An errand prepares at most its remaining quantities and money. Existing attachments belong to
-- their draft. Only the player's Send press commits the prepared envelope.
function M.CanCompose()
	if not open then return false, "Not here" end
	if busy() then return false, "Busy" end
	if CursorHasItem() then return false, "Cursor occupied" end
	for i = 1, ATTACHMENTS_MAX_SEND do if HasSendMailItem(i) then return false, "Mail attached" end end
	return true
end
function M.Compose(to, items, money, keep, by)
	if not pressing() then return end
	local ok, why = M.CanCompose()
	if not ok then return WC.Say("Mail: " .. why .. ".") end
	local bags, available = {}, {}
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local x = C_Container.GetContainerItemInfo(bag, slot)
			if x and (items[x.itemID] or 0) > 0 and not x.isLocked and not x.isBound then
				bags[#bags + 1] = { bag = bag, slot = slot, id = x.itemID, n = x.stackCount }
				available[x.itemID] = (available[x.itemID] or 0) + x.stackCount
			end
		end
	end
	for id, n in pairs(available) do available[id] = math.min(items[id], n - (keep and keep[id] or 0)) end
	table.sort(bags, function(a, b) return a.n < b.n end)
	local put = 0
	for _, st in ipairs(bags) do
		local n = math.min(st.n, available[st.id])
		if n > 0 then
			if n == st.n then C_Container.PickupContainerItem(st.bag, st.slot)
			else C_Container.SplitContainerItem(st.bag, st.slot, n) end
			if not CursorHasItem() then why = "Item unavailable" break end
			ClickSendMailItemButton(put + 1)
			if CursorHasItem() then ClearCursor(); why = "Refused" break end
			put = put + 1
			available[st.id] = available[st.id] - n
			if put == ATTACHMENTS_MAX_SEND then break end
		end
	end
	if put > 0 or money > 0 then
		fresh(to)
		M.draft.money, M.draft.by = money, by
		if put == 0 then M.draft.subject = "Money" end
		WC.Send("MAIL_COMPOSE", to)
	elseif not why then why = "Nothing left to send to " .. to end
	if why then WC.Say("Mail: " .. why .. ".") end
end

-- Returning and deleting: Blizzard's own calls, a press each -----------------------------------
function M.CanAct(m)
	if not open then return false, "Not here" end
	if interrupted then return false, "Awaiting inbox confirmation" end
	if not same(m) then return false, "Changed" end
	if busy() then return false, "Busy" end
	return true
end
local function act(m, fn)
	-- a mail returned or deleted is the player's press, or nothing (Core's gate)
	if not pressing() then return false, "Press" end
	local ok, why = M.CanAct(m)
	if not ok then return false, why end
	fn(m.index)
	commands:Show()
	WC.Send("MAIL_COMMAND")
	return true
end
function M.Return(m) return act(m, ReturnInboxItem) end
function M.Delete(m) return act(m, DeleteInboxItem) end

-- What waits ---------------------------------------------------------------------------------------
-- Only a verified live read may replace the snapshot. The arrival signal
-- supersedes its count while preserving its historical envelopes.
local function envelopes()
	if readFailed then return nil, nil, nil, "unavailable" end
	if loading() then return nil, nil, nil, "pending" end
	local shown, total = GetInboxNumItems()
	local letters = {}
	for i = 1, shown do
		local m = header(i)
		if m then letters[#letters + 1] = m end
	end
	local more = total - #letters
	return letters, more, nil, more > 0 and "partial" or total == 0 and "completed-empty" or "ready"
end
function M.Letters()
	if open then return envelopes() end
	local seen = (WowCompanionMarketDB.mailSeen or {})[me()]
	local new = newMail()
	if not seen then return nil, nil, nil, new and "new" or "unavailable" end
	return seen.letters, seen.more, seen.at, new and "new" or "snapshot"
end

local function keepReading()
	local letters, more = envelopes()
	if not letters or #letters ~= GetInboxNumItems() then return end
	WowCompanionMarketDB.mailSeen = WowCompanionMarketDB.mailSeen or {}
	WowCompanionMarketDB.mailSeen[me()] = { at = time(), letters = letters, more = more }
	if interrupted and not C_Mail.IsCommandPending() then
		local l = interrupted
		interrupted = nil
		if landed(l) and l.rec then WC.Trade.Note("collected", l.rec) end
	end
end

WC.KeptEvents("Market/Mail", {
	"PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
	"MAIL_CLOSED", "MAIL_INBOX_UPDATE", "MAIL_FAILED", "MAIL_SEND_SUCCESS", "SECURE_TRANSFER_CANCEL",
	"CLOSE_INBOX_ITEM", "UPDATE_PENDING_MAIL", "PLAYER_ENTERING_WORLD",
}, function(_, event, a)
	if event == "UPDATE_PENDING_MAIL" or event == "PLAYER_ENTERING_WORLD" then
		changed()
		return
	elseif event == "MAIL_INBOX_UPDATE" then
		inboxUpdated, readFailed = true, nil
		if job and job.checked then job.next = 0 end
		-- the letters kept are this reading's: a mail come in moves every place
		wipe(texts)
		if open then keepReading() end
		changed()
		return
	elseif event == "MAIL_SEND_SUCCESS" then
		sendAnswered("sent")
		return
	elseif event == "SECURE_TRANSFER_CANCEL" then
		-- money to a stranger asks Blizzard's secure transfer dialog; cancelled there, nothing went
		sendAnswered("failed", "Cancelled")
		return
	elseif event == "MAIL_FAILED" and sendOut() then
		-- the send refused; the game's own words for why are its red error line, as with Blizzard's button
		sendAnswered("failed", "Failed")
		return
	elseif event == "MAIL_FAILED" then
		-- the take out failed (Blizzard's Open All skips the item it names from then on); one naming
		-- another item is not this take's
		local l = job and job.land or interrupted
		if l and (a == nil or a == l.id) then l.failed = true
		elseif open and loading() then readFailed = true; changed() end
		return
	elseif event == "CLOSE_INBOX_ITEM" then
		wipe(texts)
		if job and job.letter and a <= job.letter.index then job.closed = true end
		-- the take out: its mail closed, or another gone (the mails under it each up a place, the inbox
		-- one fewer)
		local l = job and job.land or interrupted
		if l then
			if a == l.index then l.closed = true
			else
				if a < l.index then l.index = l.index - 1 end
				l.shown, l.total = l.shown - 1, l.total - 1
			end
		end
		WC.Send("MAIL_CLOSED_ITEM", a)
		changed()
		return
	end
	if event ~= "MAIL_CLOSED" and a ~= Enum.PlayerInteractionType.MailInfo then return end
	local showing = event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
	if not showing and not open then return end
	open = showing
	if not open then
		inboxUpdated, readFailed = false, nil
		if job then finish("The mailbox closed.") end
		wipe(texts)
		-- Only the game can settle an outstanding send.
		fresh()
	else
		if (GetInboxNumItems() or 0) > 0 then inboxUpdated = true end
		-- the mailbox read as it stands now: its own update may have come before this show (it is
		-- then the only reading of this opening, and without one what waits is "unknown")
		keepReading()
	end
	changed()
end)

-- Mailbox indicator in every tab's header band (Core's Style.HeadIndicator): lit while at a mailbox,
-- pending-mail mark while HasNewMail() holds, lit or dim alike
if WC.Style and WC.Style.HeadIndicator then
	WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]],
		state = function() return M.Open(), newMail() end })
end
