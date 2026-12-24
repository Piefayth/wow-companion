-- dev-load: never (mailbox commands, draft and outstanding send belong to the session's event handlers)
-- Every command re-reads its envelope. A visit owns unsent commands only.
-- An unanswered take waits for the inbox to settle it. A send is answered until the mailbox opens
-- again; still out then, it ends unknown, and no answer heard after is credited to it.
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
local sending -- the last send: { to, items, money, cod, state = "out" | "sent" | "failed" | "unknown", why, at }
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
	if type(subject) ~= "string" or type(sender) ~= "string" or type(money) ~= "number" or money < 0 or money % 1 ~= 0
		or type(cod) ~= "number" or cod < 0 or cod % 1 ~= 0 or not days or count and (count < 0 or count % 1 ~= 0) then return end
	local kind = houseKind(subject, canReply)
	return { index = i, sender = sender, subject = subject, money = money, cod = cod, days = days,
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
		if id and name and n and n > 0 and n % 1 == 0 then
			local link = GetInboxItemLink(i, slot)
			if link then m.items[#m.items + 1] = { slot = slot, id = id, n = n, name = name, icon = icon, link = link } end
		end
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

local function sameSlots(a, b)
	if #a ~= #b then return false end
	for i, it in ipairs(a) do
		local now = b[i]
		if it.slot ~= now.slot or it.id ~= now.id or it.n ~= now.n or not it.link or it.link ~= now.link then return false end
	end
	return true
end
local function expected(letter, m)
	return m and letter.revision == revision and not m.gm and letter.gm == m.gm
		and letter.sender == m.sender and letter.subject == m.subject and letter.cod == m.cod and letter.money == m.money
		and letter.invoice == m.invoice and letter.houseKind == m.houseKind and letter.bid == m.bid and letter.other == m.other
		and letter.canDelete == m.canDelete and (m.attached or 0) == #m.items and letter.attached == m.attached
		and sameSlots(letter.items, m.items)
end
local function same(m)
	return open and not InCombatLockdown() and m.index <= (GetInboxNumItems() or 0) and expected(m, read(m.index))
end

function M.House(m, it)
	if not it then return m.invoice ~= nil or m.houseKind == "outbid" end
	return m.invoice == "buyer" or m.returned
end

-- Collecting -------------------------------------------------------------------------------------
-- Blizzard's Open All waits this long between takes, and while a command is out
local MIN_DELAY = 0.15
local SETTLE_TIMEOUT = 1.0
function M.Refusals()
	WowCompanionMarketDB.mailRefusals = WowCompanionMarketDB.mailRefusals or {}
	return WowCompanionMarketDB.mailRefusals
end
local job
local loop = WC.KeptFrame("Market/Mail.loop")
loop:Hide()

local commands = WC.KeptFrame("Market/Mail.commands")
commands:Hide()
local function finish(why)
	local c = job
	job = nil
	loop:Hide()
	if c.land then
		interrupted = c.land
		if C_Mail.IsCommandPending() then commands:Show() end
	end
	local result = { status = interrupted and "interrupted" or not why and "collected" or c.took > 0 and "partial" or "blocked",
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
local function take(c, m, it)
	if not same(m) or C_Mail.IsCommandPending() then return false, "Letter changed." end
	if it and m.cod > 0 and (not c.one or not pressing() or m.cod > GetMoney()) then return false, "COD" end
	local shown, total = GetInboxNumItems()
	local l = { index = m.index, sender = m.sender, subject = m.subject, shown = shown, total = total, at = GetTime() }
	if not it then
		l.key, l.rec = moneyKey(m), (m.invoice or m.houseKind == "outbid")
			and { kind = m.invoice or "outbid", name = m.name, count = m.count, money = m.money }
		c.land = l
		TakeInboxMoney(m.index)
	else
		l.key, l.id, l.slot, l.attached = it.id, it.id, it.slot, m.attached
		l.rec = (M.House(m, it) or c.errand)
			and { kind = m.invoice or (m.returned and "returned") or "taken", id = it.id, count = it.n }
		c.land = l
		TakeInboxItem(m.index, it.slot)
	end
	return true
end

-- a house invoice the game has not given its invoice yet: what its take would be noted as is unknown
local function unreadInvoice(m) return m.houseKind == "invoice" and not m.invoice end

-- A refusal belongs to the content it blocks, not the inbox. What is left is said with why: bags full,
-- the game's refusal (its own red line says why), a COD (paid at its own row, the player's press) or a
-- GM's mail (opened by the player, as Blizzard's Open All leaves it), still loading.
local function takeNext(c)
	if readFailed or loading() then return false, "Inbox unavailable." end
	local shown = GetInboxNumItems()
	local letter = c.letter
	if letter and (c.closed or letter.index > shown) then return end
	local full = C_Container.CalculateTotalNumberOfFreeBagSlots() == 0
	local blocked, refused, missing, unread, cod, gm = 0, 0, false, 0, 0, 0
	for i = letter and letter.index or 1, letter and letter.index or shown do
		local m = read(i)
		if not m then return false, "Headers still loading." end
		if letter and (letter.revision ~= revision or not expected(letter, m)) then return false, "Letter changed." end
		if (m.attached or 0) ~= #m.items then missing = true
		elseif unreadInvoice(m) then
			if m.money > 0 or (m.attached or 0) > 0 then unread = unread + 1 end
		elseif m.gm or m.cod > 0 then
			local wanted = m.money > 0 and c.pick(m, nil)
			for _, it in ipairs(m.items) do wanted = wanted or c.pick(m, it) end
			if wanted and m.gm then gm = gm + 1 elseif wanted then cod = cod + 1 end
		else
			if m.money > 0 and c.pick(m, nil) then
				if not c.failed[moneyKey(m)] then return take(c, m, nil) end
				refused = refused + 1
			end
			for _, it in ipairs(m.items) do
				if c.pick(m, it) then
					if c.failed[it.id] then refused = refused + 1
					elseif full then blocked = blocked + 1
					else return take(c, m, it) end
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

-- A shorter inbox can be an unrelated expiry.
local function landed(l)
	if l.failed then return false end
	if l.closed then return true end
	local shown, total = GetInboxNumItems()
	if not shown or not total or shown > total then return false end
	if shown ~= l.shown or total ~= l.total then return false end
	local _, _, sender, subject, money, _, _, attached = GetInboxHeaderInfo(l.index)
	if sender ~= l.sender or subject ~= l.subject then return false end
	if not l.id then return money == 0 end
	return l.attached and (attached or 0) < l.attached and select(2, GetInboxItem(l.index, l.slot)) ~= l.id
end
-- WoW fires CLOSE_INBOX_ITEM before the emptied envelope actually disappears from GetInboxNumItems():
-- for ~50-160ms the closed mail remains at l.index as an empty ghost (money=0, attached=nil) until
-- the removal MAIL_INBOX_UPDATE shifts later mails up. Wait for that shift before starting the next
-- take so the next take records its true post-shift index and inbox counts.
local function ghostPresent(l)
	if not l.closed then return false end
	local shown, total = GetInboxNumItems()
	if shown ~= l.shown or total ~= l.total then return false end
	local _, _, sender, subject, money, _, _, attached = GetInboxHeaderInfo(l.index)
	return sender == l.sender and subject == l.subject and (money or 0) == 0 and (attached or 0) == 0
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
	if not open or InCombatLockdown() then return finish("Collection stopped.") end
	if GetTime() < c.next then return end
	if C_Mail.IsCommandPending() then
		if c.land and GetTime() - c.land.at >= SETTLE_TIMEOUT then return finish("Awaiting inbox confirmation.") end
		c.next = GetTime() + MIN_DELAY
		return
	end
	c.next = GetTime() + MIN_DELAY
	if c.land then
		if not c.land.failed and not landed(c.land) then
			if GetTime() - c.land.at >= SETTLE_TIMEOUT then return finish("Awaiting inbox confirmation.") end
			return
		end
		if not c.land.failed and ghostPresent(c.land) and GetTime() - (c.land.closedAt or c.land.at) < SETTLE_TIMEOUT then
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
local function resolveInterrupted()
	if not interrupted or C_Mail.IsCommandPending() then return end
	local l = interrupted
	interrupted = nil
	if not l.failed and landed(l) and l.rec then WC.Trade.Note("collected", l.rec) end
end
local function settleInterrupted()
	if not interrupted then return end
	if not C_Mail.IsCommandPending() then
		resolveInterrupted()
	else
		interrupted.confirmed = true
		commands:Show()
	end
end
commands:SetScript("OnUpdate", function(self)
	if C_Mail.IsCommandPending() then return end
	self:Hide()
	if interrupted and open and (interrupted.confirmed or interrupted.closed or interrupted.failed) then
		resolveInterrupted()
		changed()
	end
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
	if not open or InCombatLockdown() then return false, "Not here" end
	if job or sendOut() then return false, "Busy" end
	if interrupted then return false, "Awaiting inbox confirmation" end
	if readFailed then return false, "Reopen mailbox" end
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
	if live and expected(m, live) then collect(nil, nil, nil, live) end
end
function M.Taking() return job and { took = job.took } or nil end
function M.CanTake(m, it)
	if not open or InCombatLockdown() then return false, "Not here" end
	if interrupted then return false, "Awaiting inbox confirmation" end
	if not same(m) then return false, "Changed" end
	if it then
		local found
		for _, slot in ipairs(m.items) do
			if sameSlots({it}, {slot}) then found = true break end
		end
		if not found then return false, "Changed" end
	elseif m.money <= 0 then return false, "Empty" end
	if unreadInvoice(m) then return false, "Loading" end
	if busy() then return false, "Busy" end
	if it and m.cod > GetMoney() then return false, "Gold" end
	if it and C_Container.CalculateTotalNumberOfFreeBagSlots() == 0 then return false, "Bags full" end
	return true
end
function M.Take(m, it, onDone)
	local ok, why = M.CanTake(m, it)
	if not ok then return false, why end
	local live = read(m.index)
	if not expected(m, live) then return false, "Changed" end
	local target
	if it then
		for _, row in ipairs(live.items) do
			if sameSlots({it}, {row}) then target = row break end
		end
		if not target then return false, "Changed" end
	end
	job = { one = true, onDone = onDone, took = 0, failed = {}, next = GetTime() + MIN_DELAY }
	local sent, reason = take(job, live, target)
	if not sent then job = nil return false, reason end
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
			out[#out + 1] = { slot = i, id = id, name = name, icon = icon, n = n, link = GetSendMailItemLink(i) }
		end
	end
	return out
end
-- a click on attachment slot i, Blizzard's (SendMailAttachmentButton_OnClick, its drop the same):
-- the item on the cursor goes in, swapping what was there onto the cursor; with nothing held, what is
-- there comes onto the cursor. Refused only while a send is out (what it carries is read as it goes)
function M.CanClick()
	if not open or InCombatLockdown() then return false, "Not here" end
	if busy() then return false, "Busy" end
	return true
end
function M.Click(i)
	local ok, why = M.CanClick()
	if not ok then return false, why end
	ClickSendMailItemButton(i)
	return true
end
function M.Postage() return GetSendMailPrice() end
-- while our Send page shows, a bag item used at the mailbox goes into the mail, as with Blizzard's Send tab
function M.Composing(on) if open then SetSendMailShowing(on and true or false) end end
-- this account's other characters the trade record names, the To field's choices
function M.Characters() return WC.Trade.Characters() end
-- whether a press may send the draft now: true, nil, its items, its subject | false, why. Its subject
-- the first item's name when none is given, as Blizzard's
function M.CanSend()
	local d = M.draft
	if not open or InCombatLockdown() then return false, "Not here" end
	if busy() then return false, "Busy" end
	if type(d.to) ~= "string" or not d.to:find("%S") then return false, "No name" end
	if type(d.money) ~= "number" or d.money < 0 or d.money % 1 ~= 0 or type(d.cod) ~= "boolean"
		or type(d.subject) ~= "string" or type(d.body) ~= "string" then return false, "Check draft" end
	local items, postage = M.Attached(), M.Postage()
	if not postage or postage < 0 or postage % 1 ~= 0 then return false, "Postage" end
	for _, it in ipairs(items) do
		if not (it.id and it.link and it.name and it.n and it.n > 0 and it.n % 1 == 0) then return false, "Reading" end
	end
	if d.cod and (#items == 0 or d.money == 0) then return false, "Check COD" end
	local subject = d.subject
	if subject == "" and items[1] then subject = items[1].n > 1 and ("%s (%d)"):format(items[1].name, items[1].n) or items[1].name end
	if subject == "" then return false, "No subject" end
	if postage + (d.cod and 0 or d.money) > GetMoney() then return false, "Gold" end
	if d.cod and d.money > MAX_COD_AMOUNT * COPPER_PER_GOLD then return false, "COD too high" end
	return true, nil, {draft = d, to = d.to, subject = subject, body = d.body, money = d.money, cod = d.cod,
		postage = postage, items = items, by = d.by}
end
-- the draft sent: a press
function M.Send(review)
	-- a mail sent is the player's press, or nothing (Core's gate)
	if not pressing() then return false, "Press" end
	local ok, why, d = M.CanSend()
	if not ok then return false, why end
	if not review or review.draft ~= d.draft or review.to ~= d.to or review.subject ~= d.subject or review.body ~= d.body
		or review.money ~= d.money or review.cod ~= d.cod or review.by ~= d.by or review.postage ~= d.postage
		or not sameSlots(review.items, d.items) then return false, "Draft changed" end
	SetSendMailCOD(0)
	SetSendMailMoney(0)
	if d.money > 0 then
		if d.cod then SetSendMailCOD(d.money) else SetSendMailMoney(d.money) end
	end
	local carried = {}
	for _, it in ipairs(d.items) do carried[it.id] = (carried[it.id] or 0) + it.n end
	sending = { to = d.to, items = carried, money = d.cod and 0 or d.money, cod = d.cod and d.money or 0, state = "out",
		at = GetTime(), draft = d.draft, by = d.by }
	SendMail(d.to, d.subject, d.body)
	WC.Send("MAIL_SEND")
	return true
end
-- the last send: { to, items, money, cod, state ("out", "sent", "failed", "unknown"), why, at } | nil
function M.Sending() return sending end
-- a send made in Blizzard's own Send tab (theirs shows while ours does not stand in: a fight, the agents
-- off) is the same send to the bus: a post-hook on their Lua, read off what it sends, never a hook on the API
if SendMailFrame_SendMail and SendMailNameEditBox then
	WC.KeptSecureHook(WC.Kept("Market/Mail"), "sendMail", nil, "SendMailFrame_SendMail", function()
		if sendOut() then return end
		local carried = {}
		for _, it in ipairs(M.Attached()) do
			if not it.id or not it.n then return end
			carried[it.id] = (carried[it.id] or 0) + it.n end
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
	if not open or InCombatLockdown() then return false, "Not here" end
	if busy() then return false, "Busy" end
	if CursorHasItem() then return false, "Cursor occupied" end
	for i = 1, ATTACHMENTS_MAX_SEND do if HasSendMailItem(i) then return false, "Mail attached" end end
	return true
end
function M.Compose(to, items, money, keep, by)
	if not pressing() then return end
	local ok, why = M.CanCompose()
	if not ok then return WC.Say("Mail: " .. why .. ".") end
	local bags, available, versions = {}, {}, {}
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local x = C_Container.GetContainerItemInfo(bag, slot)
			if x and (items[x.itemID] or 0) > 0 and not x.isLocked and not x.isBound then
				if not x.hyperlink or not x.stackCount then return WC.Say("Mail: item details missing.") end
				local v = WC.Market.Version(x.hyperlink)
				if versions[x.itemID] and versions[x.itemID] ~= v then return WC.Say("Mail: select the version manually.") end
				versions[x.itemID] = v
				bags[#bags + 1] = { bag = bag, slot = slot, id = x.itemID, n = x.stackCount, link = x.hyperlink }
				available[x.itemID] = (available[x.itemID] or 0) + x.stackCount
			end
		end
	end
	for id, n in pairs(items) do
		if (available[id] or 0) - (keep and keep[id] or 0) < n then
			return WC.Say(("Mail: need %d of item %d after reserves."):format(n, id))
		end
		available[id] = n
	end
	table.sort(bags, function(a, b) return a.n > b.n end)
	local plan = {}
	for _, st in ipairs(bags) do
		local n = math.min(st.n, available[st.id])
		if n > 0 then
			st.take = n
			plan[#plan+1] = st
			available[st.id] = available[st.id] - n
		end
	end
	local put = #plan
	if put > ATTACHMENTS_MAX_SEND then return WC.Say("Mail: too many attachments.") end
	for i, st in ipairs(plan) do
		local x = C_Container.GetContainerItemInfo(st.bag, st.slot)
		if InCombatLockdown() or GetCursorInfo() or not x or x.isLocked or x.isBound
			or x.hyperlink ~= st.link or x.stackCount ~= st.n then return WC.Say("Mail: items changed. Review attachments.") end
		if st.take == st.n then C_Container.PickupContainerItem(st.bag, st.slot)
		else C_Container.SplitContainerItem(st.bag, st.slot, st.take) end
		local kind, id, link = GetCursorInfo()
		if kind ~= "item" or id ~= st.id or link ~= st.link or HasSendMailItem(i) then return WC.Say("Mail: review the cursor.") end
		ClickSendMailItemButton(i)
		if GetCursorInfo() or GetSendMailItemLink(i) ~= st.link or select(4, GetSendMailItem(i)) ~= st.take then
			return WC.Say("Mail: attachment refused. Review the draft.")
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
	if not open or InCombatLockdown() then return false, "Not here" end
	if interrupted then return false, "Awaiting inbox confirmation" end
	if not same(m) or m.canDelete == nil then return false, "Changed" end
	if busy() then return false, "Busy" end
	return true
end
local function act(m, fn)
	-- a mail returned or deleted is the player's press, or nothing (Core's gate)
	if not pressing() then return false, "Press" end
	local ok, why = M.CanAct(m)
	if not ok then return false, why end
	if (fn == DeleteInboxItem) ~= m.canDelete then return false, "Changed" end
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

-- Units bought at the house by item, whose letter no reading has shown yet. That letter ends the wait, or
-- its absence from an inbox the server gave after the purchase, all of it shown and no new mail pending:
-- it was emptied unseen. The client opens a mailbox on the inbox it last held, and shows only part of a
-- full one, so any other reading without the letter says nothing. That a letter still on its way has the
-- new-mail mark lit is assumed, not measured. No longest delay is known: of 156 purchases in a trade
-- record half were taken from the mail within 37 s, the soonest after 8 s (2026-12-24), but a player
-- reports one they could not collect, the mark lit (Blizzard's US forum, topic 2402732).
local function coming()
	local all = WowCompanionMarketDB.mailComing or {}
	WowCompanionMarketDB.mailComing = all
	all[me()] = all[me()] or {}
	return all[me()]
end
local function await(id, units)
	local wait = coming()
	local n = (wait[id] or 0) + units
	wait[id] = n > 0 and n or nil
end
-- The server's inbox asked for since the last purchase: "asked", then "answered" at the update after;
-- "outdated" while an ask from before the purchase is still out. The game does not say which update is
-- the answer: the first is taken for it. Blizzard's window asks at each opening, as soon as the game
-- allows; its flag is up once it has.
local check
hooksecurefunc(MailFrame, "RefreshInbox", function()
	if MailFrame.inboxBeingChecked and not check then check = "asked" end
end)
local function checkAnswered()
	if check == "asked" then check = "answered" elseif check == "outdated" then check = nil end
end
WC.Module("Market/Mail"):On("AH_BOUGHT", function(id, units)
	check = MailFrame.inboxBeingChecked and "outdated" or nil
	await(id, units)
end)
-- a letter's units by item; nil while the game has not given every attachment
local function attachments(m)
	local units, left = {}, m.attached or 0
	for slot = 1, left > 0 and ATTACHMENTS_MAX_RECEIVE or 0 do
		local _, id, _, n = GetInboxItem(m.index, slot)
		if id and n then units[id], left = (units[id] or 0) + n, left - 1 end
	end
	return left == 0 and units or nil
end
-- whether letter a, read before, can be letter b now: a letter's days and units only fall
local function sameLetter(a, b)
	if a.subject ~= b.subject or a.days < b.days then return false end
	for id, n in pairs(b.units) do if (a.units and a.units[id] or 0) < n then return false end end
	return true
end
-- the purchases' letters among those read (the house's, carrying items)
local function purchases(letters)
	local out = {}
	for _, m in ipairs(letters) do
		if m.houseKind == "invoice" and m.units and next(m.units) then out[#out + 1] = m end
	end
	table.sort(out, function(a, b) return a.days > b.days end)
	return out
end
-- a reading's purchases against the last one's: a letter not there before is one awaited; one that
-- newer mail pushed out of the part shown is awaited again; what a fresh, whole inbox lacks is not
local function settleLetters(seen, letters, more)
	local before = purchases(seen and seen.letters or {})
	for _, m in ipairs(purchases(letters)) do
		local known
		for i, old in ipairs(before) do
			if sameLetter(old, m) then known = table.remove(before, i) break end
		end
		if not known then for id, n in pairs(m.units) do await(id, -n) end end
	end
	if seen and more > 0 and #letters + more > #seen.letters + seen.more then
		for _, old in ipairs(before) do for id, n in pairs(old.units) do await(id, n) end end
	end
	if check == "answered" and more == 0 and not newMail() then wipe(coming()) end
end
local function keepReading()
	local letters, more = envelopes()
	if not letters or #letters ~= GetInboxNumItems() then return end
	for _, m in ipairs(letters) do
		m.units = attachments(m)
		if not m.units then return end
	end
	local all = WowCompanionMarketDB.mailSeen or {}
	WowCompanionMarketDB.mailSeen = all
	settleLetters(all[me()], letters, more)
	all[me()] = { at = time(), letters = letters, more = more }
end
-- Units of item id the mail holds for the player: in the letters last read (a COD's are not the
-- player's until paid), and bought since with their letter not seen.
function M.Waiting(id)
	local seen = (WowCompanionMarketDB.mailSeen or {})[me()]
	local n = coming()[id] or 0
	for _, m in ipairs(seen and seen.letters or {}) do
		if m.cod == 0 and m.units then n = n + (m.units[id] or 0) end
	end
	return n
end

WC.KeptEvents("Market/Mail", {
	"PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
	"MAIL_CLOSED", "MAIL_INBOX_UPDATE", "MAIL_FAILED", "MAIL_SEND_SUCCESS", "SECURE_TRANSFER_CANCEL",
	"CLOSE_INBOX_ITEM", "UPDATE_PENDING_MAIL", "PLAYER_ENTERING_WORLD",
}, function(_, event, a)
	if event == "UPDATE_PENDING_MAIL" or event == "PLAYER_ENTERING_WORLD" then
		-- the new-mail mark gone out can end a wait
		if open then keepReading() end
		changed()
		return
	elseif event == "MAIL_INBOX_UPDATE" then
		inboxUpdated, readFailed = true, nil
		checkAnswered()
		if job and (job.checked or (job.land and job.land.closed)) then job.next = 0 end
		-- the letters kept are this reading's: a mail come in moves every place
		wipe(texts)
		if open then
			keepReading()
			settleInterrupted()
		end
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
			if a == l.index then l.closed, l.closedAt = true, GetTime()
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
	-- a send still out from the last opening ends unknown: an answer heard now could be this opening's
	if showing and not open then sendAnswered("unknown", "Delivery unknown") end
	open = showing
	if not open then
		inboxUpdated, readFailed = false, nil
		if job then finish("The mailbox closed.") end
		wipe(texts)
		fresh()
	else
		if (GetInboxNumItems() or 0) > 0 then inboxUpdated = true end
		-- the mailbox read as it stands now: its own update may have come before this show (it is
		-- then the only reading of this opening, and without one what waits is "unknown")
		keepReading()
		if inboxUpdated then settleInterrupted() end
	end
	changed()
end)

-- Mailbox indicator in every tab's header band (Core's Style.HeadIndicator): lit while at a mailbox,
-- pending-mail mark while HasNewMail() holds, lit or dim alike
if WC.Style and WC.Style.HeadIndicator then
	WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]],
		state = function() return M.Open(), newMail() end })
end
