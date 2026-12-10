-- The mailbox (WC.Mail): whether one is open, its mail as read, and taking from it, returning and
-- deleting, as Blizzard's mail window does them (Blizzard_MailFrame/MailFrame.lua). The Counter's
-- mailbox doors (WowCompanion_Bags' MailPlaces.lua) are its pages; the house's mail is what the trade record
-- (Trade.lua) owes and notes as collected.
--
-- The mailbox is open from the mail interaction's show to its hide (PLAYER_INTERACTION_MANAGER_FRAME_
-- SHOW/HIDE with MailInfo, what Blizzard's mail frame registers), and from nothing else: on MAIL_SHOW
-- and MAIL_CLOSED our truth stayed open at the auction house with the mailbox long shut (read live
-- 2026-12-05). Taking works from code (measured 2026-11-29); returning, deleting and a COD's payment
-- are the player's presses.
--
-- WC.Mail.Open() -> whether a mailbox is open; WC.Mail.OpenedAt() when this character's last opened.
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
--   (MailTake.lua: "taken") or an item the record owes is noted in the trade record, never
--   before. onDone(why) as it ends. WC.Mail.Taking() -> the collect running ({ took }) | nil; the bus
--   says MAIL_TAKE at each change.
-- WC.Mail.Take(mail, item, onDone) one attachment (item nil: its money), taken inside the press that
--   asks (a COD's paid by it: the game's terms for a COD take from code are not measured yet); false,
--   why when it cannot (CanTake). onDone(why) once the game answered: why nil when it landed.
-- WC.Mail.House(mail, item, owed) whether a thing is the house's to collect (WCMailCollect's pick).
-- WC.Mail.Return(mail), WC.Mail.Delete(mail): a press; false, why when it cannot (CanAct).
-- Whether a press may act now is one question beside each, asked by the page for its row and by the
--   press as its first line, so the two cannot disagree: WC.Mail.CanCollect(), CanTake(mail, item),
--   CanAct(mail) (Return, Delete), CanSend(), CanClick() (an attachment slot's) -> true | false, why in a word:
--   "Not here" (no mailbox), "Changed" (that mail is no longer at its place as read), "Loading" (a house
--   invoice not read yet), "Busy" (a
--   collect or a take running, a send out, a command the game has not finished), "Bags full", "Gold"...
--   The bus says MAIL_COMMAND as a return or a delete goes out and as the game is done with it.
-- WC.Mail.Waiting() what the mail holds of the house's (MailModel.lua): the mailbox's own while it is
--   open, else its last reading and what the record says came since.
-- Sending (the Counter's Send page): WC.Mail.draft { to, subject, body, money, cod, kept }, Attached() ->
--   { { slot, id, name, icon, n } }, Click(i) (Blizzard's click on attachment slot i: put, swap or take
--   with the cursor), Postage(), Composing(on) (a bag item
--   used goes into the mail while on), Characters() (this account's others), Send() a press: false, why
--   when it cannot (CanSend); Sending() the last send's state, the bus's MAIL_SEND at each change and MAIL_SENT
--   { to, items, money, cod } as it is sent. After our own Send succeeds, the draft clears while `kept`
--   remembers the recipient for the next mail's To field (so the Send door reads "none"). WCMailSend(to, keep) fills the mail with stacks (below).
-- WCMailCollect(): at a mailbox, every auction invoice's money and items, and the items of this
--   character's cancelled or expired posts.
-- The bus says MAIL_CLOSED_ITEM(index) when the game closes the mail at that place (CLOSE_INBOX_ITEM:
-- taken empty, returned or deleted), as Blizzard's window closes its open mail on it.
local M = {}
WC.Mail = M

local open, revision = false, 0
-- A 0/0 before the first inbox update isn't evidence of an empty mailbox.
local inboxUpdated = false
local function loading()
	local shown, total = GetInboxNumItems()
	return shown == 0 and (not inboxUpdated or (total or 0) > 0)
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
	local kind = houseKind(subject, canReply)
	return { index = i, sender = sender, subject = subject, money = money or 0, cod = cod or 0, days = days,
		read = wasRead, gm = isGM, attached = count, returned = kind == "expired" or kind == "canceled",
		houseKind = kind, house = kind ~= nil,
		icon = (packageIcon and not isGM) and packageIcon or stationeryIcon }
end
local function read(i)
	local m = header(i)
	m.revision = revision
	m.canDelete = InboxItemCanDelete(i)
	local kind, count = m.houseKind, m.attached
	m.items = {}
	-- Only a detailed reading needs invoice and attachment data.
	if kind == "invoice" and select(5, GetInboxText(i)) then
		local invoice, itemName, other, bid, _, deposit, cut, _, etaHour, etaMin, n = GetInboxInvoiceInfo(i)
		m.invoice, m.name, m.count = invoice, itemName, n
		m.other, m.bid, m.deposit, m.cut, m.etaHour, m.etaMin = other, bid, deposit, cut, etaHour, etaMin
	end
	for slot = 1, count and ATTACHMENTS_MAX_RECEIVE or 0 do
		local name, id, icon, n = GetInboxItem(i, slot)
		if id then m.items[#m.items + 1] = { slot = slot, id = id, n = n, name = name, icon = icon } end
	end
	return m
end

function M.Revision() return revision end
function M.Open() return open end
function M.OpenedAt(who) return (WowCompanionMarketDB.mailAt or {})[who or me()] end
-- Blizzard_MailFrame's InboxMixin:Update asks for the overflow only below 100 shown.
local function canLoadMore(shown, total) return total and total > shown and shown < 100 end
function M.Inbox()
	local out = {}
	local shown, total = GetInboxNumItems()
	for i = 1, shown do out[i] = read(i) end
	return out, math.max(0, (total or shown) - shown), canLoadMore(shown, total)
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
local job
local loop = CreateFrame("Frame")
loop:Hide()

local function finish(why)
	local c = job
	job = nil
	loop:Hide()
	if not c.one then WC.Say(("Mail: took %d.%s"):format(c.took, why and (" " .. why) or "")) end
	WC.Send("MAIL_TAKE")
	if c.onDone then c.onDone(why) end
end
-- a mail's money as a thing the game may refuse: its mail's sender, subject and sum (a commodity sold in
-- parts is a mail a part, alike but for their sums)
local function moneyKey(m) return "money\0" .. tostring(m.sender) .. "\0" .. tostring(m.subject) .. "\0" .. tostring(m.money) end

-- takes one thing of mail m (it nil: its money) and waits for its answer: what to note if it lands,
-- and where: the mail's place and slot, read again once the command is done
local function take(c, m, it, due)
	local shown, total = GetInboxNumItems()
	local l = { index = m.index, sender = m.sender, subject = m.subject, shown = shown, total = total }
	if not it then
		l.key, l.rec = moneyKey(m), (m.invoice or m.houseKind == "outbid")
			and { kind = m.invoice or "outbid", name = m.name, count = m.count, money = m.money }
		c.land = l
		TakeInboxMoney(m.index)
	else
		l.key, l.id, l.slot = it.id, it.id, it.slot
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
	local due = owed()
	local shown = GetInboxNumItems()
	local letter = c.letter
	if letter and (c.closed or letter.index > shown) then return end
	local full = C_Container.CalculateTotalNumberOfFreeBagSlots() == 0
	local blocked, refused, missing, unread, cod, gm = 0, 0, false, 0, 0, 0
	for i = letter and letter.index or 1, letter and letter.index or shown do
		local m = read(i)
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
			if (m.attached or 0) > #m.items then missing = true end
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
	if shown < l.shown or total < l.total then return true end
	local _, _, sender, subject, money = GetInboxHeaderInfo(l.index)
	if sender ~= l.sender or subject ~= l.subject then return false end
	if not l.id then return (money or 0) == 0 end
	return select(2, GetInboxItem(l.index, l.slot)) ~= l.id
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
		c.next = GetTime() + MIN_DELAY
		return
	end
	c.next = GetTime() + MIN_DELAY
	if c.land then
		local landed = settle(c)
		if c.one then return finish(not landed and "Failed" or nil) end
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
local commands = CreateFrame("Frame")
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
	if loading() then return false, "Loading mail" end
	return true
end
local function collect(pick, onDone, errand, letter)
	local ok, why = M.CanCollect()
	if not ok then return WC.Say(("Mail: %s."):format(why)) end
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
	if expected(m, live) then collect(nil, nil, nil, live) end
end
function M.Taking() return job and { took = job.took } or nil end
function M.CanTake(m, it)
	if not open then return false, "Not here" end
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
	if unreadInvoice(live) then return false, "Loading" end
	if live.cod > 0 and not pressing() then return false, "Press" end
	-- taken now, inside the press; the loop waits for the game's answer
	job = { one = true, onDone = onDone, took = 0, failed = {}, next = GetTime() + MIN_DELAY }
	take(job, live, it and { slot = it.slot, id = it.id, n = it.n }, owed())
	loop:Show()
	WC.Send("MAIL_TAKE")
	return true
end
function WCMailCollect() M.Collect(M.House) end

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
		at = GetTime(), ours = true }
	SendMail(d.to, subject, d.body)
	WC.Send("MAIL_SEND")
	return true
end
-- the last send: { to, items, money, cod, state ("out", "sent", "failed"), why, at } | nil
function M.Sending() return sending end
-- a send made in Blizzard's own Send tab (theirs shows while ours does not stand in: a fight, the agents
-- off) is the same send to the bus: a post-hook on their Lua, read off what it sends, never a hook on the API
if SendMailFrame_SendMail and SendMailNameEditBox then
	hooksecurefunc("SendMailFrame_SendMail", function()
		local carried = {}
		for _, it in ipairs(M.Attached()) do carried[it.id] = (carried[it.id] or 0) + it.n end
		sending = { to = SendMailNameEditBox:GetText(), items = carried, money = GetSendMailMoney() or 0,
			cod = GetSendMailCOD() or 0, state = "out", at = GetTime() }
	end)
end
local function sendAnswered(state, why)
	if not (sending and sending.state == "out") then return end
	sending.state, sending.why, sending.at = state, why, GetTime()
	if state == "sent" then
		-- our send's mail starts fresh (recipient remembered for the next To field, draft done); one
		-- from Blizzard's own tab leaves a draft of ours alone
		if sending.ours then fresh(M.draft.to, true) end
		WC.Send("MAIL_SENT", { to = sending.to, items = sending.items, money = sending.money, cod = sending.cod })
	end
	WC.Send("MAIL_SEND")
end

-- WCMailSend(to, keep): a press that fills the outgoing mail with whole stacks of the items keep names,
-- smallest first, leaving at least keep[itemID] of each in the bags, and opens the Counter's Send page
-- on it (the bus's MAIL_COMPOSE); the send is that page's press. As many as one mail holds; what is left
-- is said, for the next.
--   WCMailSend("First Last", { [4304] = 120, [4291] = 0 })
local function stacks(keep)
	local by = {}
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local x = C_Container.GetContainerItemInfo(bag, slot)
			if x and keep[x.itemID] and not x.isLocked and not x.isBound then
				by[x.itemID] = by[x.itemID] or {}
				table.insert(by[x.itemID], { bag = bag, slot = slot, n = x.stackCount, id = x.itemID })
			end
		end
	end
	local out = {}
	for id, list in pairs(by) do
		local left = 0
		for _, st in ipairs(list) do left = left + st.n end
		table.sort(list, function(a, b) return a.n < b.n end)
		for _, st in ipairs(list) do
			if left - st.n >= keep[id] then
				out[#out + 1] = st
				left = left - st.n
			end
		end
	end
	return out
end
function WCMailSend(to, keep)
	if not open then return WC.Say("Mail: open a mailbox first.") end
	if sending and sending.state == "out" then return WC.Say("Mail: the last mail is still sending.") end
	local all = stacks(keep or {})
	if #all == 0 then return WC.Say("Mail: nothing left to send to " .. to .. ".") end
	-- the free slots as they are now, each used once (the server shows an attachment a moment after
	-- it is clicked in: a slot asked again could be one just filled)
	local free = {}
	for i = 1, ATTACHMENTS_MAX_SEND do if not HasSendMailItem(i) then free[#free + 1] = i end end
	if #free == 0 then return WC.Say("Mail: the mail is full; send it first.") end
	-- a fresh mail first: what is attached here never rides under an older draft's name, money or COD
	fresh(to)
	local put, why = 0, nil
	for k, st in ipairs(all) do
		if not free[k] then break end
		C_Container.PickupContainerItem(st.bag, st.slot)
		ClickSendMailItemButton(free[k])
		-- what the mail refused stays on the cursor: back to its bag
		if CursorHasItem() then
			ClearCursor()
			why = "Refused"
			break
		end
		put = put + 1
	end
	if put > 0 then WC.Send("MAIL_COMPOSE", to) end
	if why then WC.Say("Mail: " .. why .. ".")
	elseif put < #all then WC.Say(("Mail: %d stacks more for %s after this one."):format(#all - put, to)) end
end

-- Returning and deleting: Blizzard's own calls, a press each -----------------------------------
function M.CanAct(m)
	if not open then return false, "Not here" end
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
-- each reading of the open mailbox kept, this character's: what is left in it when it closes is the
-- last one (MailModel.Waiting's seen)
-- The Inbox lists envelopes, not auction transactions or individual attachments.
function M.Letters()
	if open then
		if loading() then return end
		local shown, total = GetInboxNumItems()
		local letters = {}
		for i = 1, shown do letters[i] = header(i) end
		return letters, math.max(0, (total or shown) - shown)
	end
	local seen = (WowCompanionMarketDB.mailSeen or {})[me()]
	if seen and seen.letters then return seen.letters, seen.more, seen.at end
end
local function keepReading()
	if loading() then return end
	local shown, total = GetInboxNumItems()
	local letters = {}
	for i = 1, shown do letters[i] = header(i) end
	WowCompanionMarketDB.mailSeen = WowCompanionMarketDB.mailSeen or {}
	WowCompanionMarketDB.mailSeen[me()] = { at = time(), letters = letters, more = math.max(0, (total or shown) - shown) }
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
f:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
f:RegisterEvent("MAIL_INBOX_UPDATE")
f:RegisterEvent("MAIL_FAILED")
f:RegisterEvent("MAIL_SEND_SUCCESS")
f:RegisterEvent("SECURE_TRANSFER_CANCEL")
f:RegisterEvent("CLOSE_INBOX_ITEM")
f:RegisterEvent("UPDATE_PENDING_MAIL")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:SetScript("OnEvent", function(_, event, a)
	if event == "UPDATE_PENDING_MAIL" or event == "PLAYER_ENTERING_WORLD" then
		WC.Style.RedrawHeadIndicators()
		return
	elseif event == "MAIL_INBOX_UPDATE" then
		revision = revision + 1
		inboxUpdated = true
		if job and job.checked then job.next = 0 end
		-- the letters kept are this reading's: a mail come in moves every place
		wipe(texts)
		if open then keepReading() end
		WC.Style.RedrawHeadIndicators()
		return
	elseif event == "MAIL_SEND_SUCCESS" then
		sendAnswered("sent")
		return
	elseif event == "SECURE_TRANSFER_CANCEL" then
		-- money to a stranger asks Blizzard's secure transfer dialog; cancelled there, nothing went
		sendAnswered("failed", "Cancelled")
		return
	elseif event == "MAIL_FAILED" and sending and sending.state == "out" then
		-- the send refused; the game's own words for why are its red error line, as with Blizzard's button
		sendAnswered("failed", "Failed")
		return
	elseif event == "MAIL_FAILED" then
		-- the take out failed (Blizzard's Open All skips the item it names from then on); one naming
		-- another item is not this take's
		local l = job and job.land
		if l and (a == nil or a == l.id) then l.failed = true end
		return
	elseif event == "CLOSE_INBOX_ITEM" then
		revision = revision + 1
		wipe(texts)
		if job and job.letter and a <= job.letter.index then job.closed = true end
		-- the take out: its mail closed, or another gone (the mails under it each up a place, the inbox
		-- one fewer)
		local l = job and job.land
		if l then
			if a == l.index then l.closed = true
			else
				if a < l.index then l.index = l.index - 1 end
				l.shown, l.total = l.shown - 1, l.total - 1
			end
		end
		WC.Send("MAIL_CLOSED_ITEM", a)
		WC.Style.RedrawHeadIndicators()
		return
	end
	if a ~= Enum.PlayerInteractionType.MailInfo then return end
	open = event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
	if not open then
		revision = revision + 1
		inboxUpdated = false
		if job then finish("The mailbox closed.") end
		wipe(texts)
		-- a send out as the mailbox closes is not known to have gone; the mail starts fresh, as Blizzard's
		sendAnswered("failed", "Mailbox closed")
		fresh()
	end
	if open then
		if GetInboxNumItems() > 0 then inboxUpdated = true end
		-- the mailbox read as it stands now: its own update may have come before this show (it is
		-- then the only reading of this opening, and without one what waits is "unknown")
		keepReading()
		WowCompanionMarketDB.mailAt = WowCompanionMarketDB.mailAt or {}
		WowCompanionMarketDB.mailAt[me()] = time()
	end
	WC.Style.RedrawHeadIndicators()
end)

-- Mailbox indicator in every tab's header band (Core's Style.HeadIndicator): lit while at a mailbox,
-- pending-mail mark while HasNewMail() holds, lit or dim alike
if WC.Style and WC.Style.HeadIndicator then
	WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]],
		state = function() return M.Open(), (HasNewMail and HasNewMail()) and true or false end })
end
