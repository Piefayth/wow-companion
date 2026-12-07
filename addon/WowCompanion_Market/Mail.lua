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
-- WC.Mail.Inbox() -> mails, more: every mail the game shows now, in its order, and how many the server
--   has not shown yet. A mail: { index, sender, subject, icon, money, cod, days, read, gm, canDelete,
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
--   it) not asked again, stopped at full bags. A take landed when the game closed its mail or the mail
--   no longer holds it: what was the house's, an errand's
--   (MailTake.lua: "taken") or an item the record owes is noted in the trade record then, never
--   before. onDone(why) as it ends. WC.Mail.Taking() -> the collect running ({ took }) | nil; the bus
--   says MAIL_TAKE at each change.
-- WC.Mail.Take(mail, item, onDone) one attachment (item nil: its money), taken inside the press that
--   asks (a COD's paid by it: the game's terms for a COD take from code are not measured yet); false,
--   why when it cannot (CanTake). onDone(why) once the game answered: why nil when it landed.
-- WC.Mail.House(mail, item, owed) whether a thing is the house's to collect (WCMailCollect's pick).
-- WC.Mail.Return(mail), WC.Mail.Delete(mail): a press; false, why when it cannot (CanAct).
-- Whether a press may act now is one question beside each, asked by the page for its row and by the
--   press as its first line, so the two cannot disagree: WC.Mail.CanCollect(), CanTake(mail, item),
--   CanAct(mail) (Return, Delete), CanSend(), CanAttach(bag, slot) -> true | false, why in a word:
--   "Not here" (no mailbox), "Changed" (that mail is no longer at its place as read), "Busy" (a
--   collect or a take running, a send out, a command the game has not finished), "Bags full", "Gold"...
--   The bus says MAIL_COMMAND as a return or a delete goes out and as the game is done with it.
-- WC.Mail.Waiting() what the mail holds of the house's (MailModel.lua): the mailbox's own while it is
--   open, else its last reading and what the record says came since.
-- Sending (the Counter's Send page): WC.Mail.draft { to, subject, body, money, cod, kept }, Attached() ->
--   { { slot, id, name, icon, n } }, Attach(bag, slot), Detach(i), Postage(), Composing(on) (a bag item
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

local open = false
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

local function read(i)
	local packageIcon, stationeryIcon, sender, subject, money, cod, days, count, wasRead, _, _, canReply, isGM = GetInboxHeaderInfo(i)
	local kind = houseKind(subject, canReply)
	local m = { index = i, sender = sender, subject = subject, money = money or 0, cod = cod or 0, days = days,
		read = wasRead, gm = isGM, attached = count, items = {}, returned = kind == "expired" or kind == "canceled",
		houseKind = kind, house = kind ~= nil,
		icon = (packageIcon and not isGM) and packageIcon or stationeryIcon, canDelete = InboxItemCanDelete(i) }
	-- as Blizzard's mail window reads an invoice: its text first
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

function M.Open() return open end
function M.OpenedAt(who) return (WowCompanionMarketDB.mailAt or {})[who or me()] end
function M.Inbox()
	local out = {}
	local shown, total = GetInboxNumItems()
	for i = 1, shown do out[i] = read(i) end
	return out, math.max(0, (total or shown) - shown)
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
local job -- { pick, onDone, errand, took, failed = { [itemID or money key] = true }, land, refreshes, refresh, told, next }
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
local function moneyKey(m) return "money\0" .. tostring(m.sender) .. "\0" .. tostring(m.subject) end

-- takes one thing of mail m (it nil: its money) and waits for its answer: what to note if it lands,
-- and where: the mail's place and slot, read again once the command is done
local function take(c, m, it, due)
	local l = { index = m.index, sender = m.sender, subject = m.subject }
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

-- the next thing to take, and takes it: true when it did
local function takeNext(c)
	local due = owed()
	local shown = GetInboxNumItems()
	for i = 1, shown do
		local m = read(i)
		-- Blizzard's Open All leaves GM mail to be opened by hand, and a COD to be paid by a press
		if not (m.gm or m.cod > 0) then
			if m.money > 0 and not c.failed[moneyKey(m)] and c.pick(m, nil, due) then
				take(c, m, nil, due)
				return true
			end
			for _, it in ipairs(m.items) do
				if not c.failed[it.id] and c.pick(m, it, due) then
					if C_Container.CalculateTotalNumberOfFreeBagSlots() == 0 then
						finish("Your bags are full.")
						return false
					end
					take(c, m, it, due)
					return true
				end
			end
		end
	end
end

-- the last take answered, read off the mail it was taken from, as the mailbox itself shows it (never
-- the bags' or the gold's count, which can update late): it landed when the game closed that mail
-- (CLOSE_INBOX_ITEM: emptied), or when the mail still at its place no longer holds it. A take the game
-- refused, whether it said MAIL_FAILED or not, or one whose mail is not where it was (not known), is
-- never noted and never asked again this collect, so Take all cannot take one thing forever. Mail the
-- server shows meanwhile comes after the shown ones, so no place before it moves.
local function landed(l)
	if l.failed then return false end
	if l.closed then return true end
	local _, _, sender, subject, money = GetInboxHeaderInfo(l.index)
	if sender ~= l.sender or subject ~= l.subject then return false end
	if not l.id then return (money or 0) == 0 end
	return select(2, GetInboxItem(l.index, l.slot)) ~= l.id
end
local function settle(c)
	local l = c.land
	c.land = nil
	if not landed(l) then
		c.failed[l.key] = true
		return false
	end
	c.took = c.took + 1
	if l.rec then WC.Trade.Note("collected", l.rec) end
	WC.Send("MAIL_TAKE")
	return true
end

loop:SetScript("OnUpdate", function()
	local c = job
	if not c then return loop:Hide() end
	if not open then
		-- a take not yet read back as the mailbox closed is not known to have landed, and is not noted
		return finish("The mailbox closed.")
	end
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
	if takeNext(c) then c.refreshes = 0 return end
	if job ~= c then return end
	-- nothing to take in the shown mails: more past them, once the server lets us ask
	-- (twice found nothing new: what is left is not in the mail)
	local shown, total = GetInboxNumItems()
	if total > shown and c.refreshes < 2 then
		if not c.told then c.told = true WC.Say("Mail: waiting for the server to show the mail past the first 50.") end
		if C_Mail.CanCheckInbox() and GetTime() - (c.refresh or 0) > 5 then
			c.refresh, c.refreshes = GetTime(), c.refreshes + 1
			CheckInbox()
		end
		return
	end
	finish()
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
	return true
end
function M.Collect(pick, onDone, errand)
	local ok, why = M.CanCollect()
	if not ok then return WC.Say(("Mail: %s."):format(why)) end
	job = { pick = pick or function() return true end, onDone = onDone, errand = errand,
		took = 0, failed = {}, refreshes = 0, next = 0 }
	loop:Show()
	WC.Send("MAIL_TAKE")
end
function M.Taking() return job and { took = job.took } or nil end
function M.CanTake(m, it)
	if not open then return false, "Not here" end
	if not same(m) then return false, "Changed" end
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
-- the first attachment slot free
local function freeSlot()
	for i = 1, ATTACHMENTS_MAX_SEND do
		if not HasSendMailItem(i) then return i end
	end
end
function M.CanAttach(bag, slot)
	if not open then return false, "Not here" end
	if InCombatLockdown() then return false, "Fight" end
	if not freeSlot() then return false, "Full" end
	local x = C_Container.GetContainerItemInfo(bag, slot)
	if not x then return false, "Gone" end
	if x.isLocked then return false, "Locked" end
	return true
end
-- a bag item into an attachment slot (at: that one, else the first free): true, the slot taken; false,
-- why when it cannot be
function M.Attach(bag, slot, at)
	local ok, why = M.CanAttach(bag, slot)
	if not ok then return false, why end
	-- the slot asked filled meanwhile (a bag item used while the bags were open): the first free
	if not at or HasSendMailItem(at) then at = freeSlot() end
	C_Container.PickupContainerItem(bag, slot)
	ClickSendMailItemButton(at)
	if CursorHasItem() then
		ClearCursor()
		return false, "Refused"
	end
	return true, at
end
-- an attachment back into the bags (Blizzard's right click on it)
function M.Detach(i) ClickSendMailItemButton(i, true) end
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
		local ok, no = M.Attach(st.bag, st.slot, free[k])
		if not ok then
			why = no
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
local function keepReading()
	local inbox, more = M.Inbox()
	WowCompanionMarketDB.mailSeen = WowCompanionMarketDB.mailSeen or {}
	WowCompanionMarketDB.mailSeen[me()] = { at = time(), rows = WC.MailModel.Read(inbox).rows, more = more }
end
function M.Waiting()
	local db = WowCompanionMarketDB
	return WC.MailModel.Waiting(open and (M.Inbox()) or nil, WC.Trade.Record(), (db.mailSeen or {})[me()],
		M.OpenedAt(), WC.House.Pays)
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
		WC.Send("HEAD_INDICATORS")
		return
	elseif event == "MAIL_INBOX_UPDATE" then
		-- the letters kept are this reading's: a mail come in moves every place
		wipe(texts)
		if open then keepReading() end
		WC.Send("HEAD_INDICATORS")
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
		wipe(texts)
		local l = job and job.land
		if l and l.index == a then l.closed = true end
		WC.Send("MAIL_CLOSED_ITEM", a)
		WC.Send("HEAD_INDICATORS")
		return
	end
	if a ~= Enum.PlayerInteractionType.MailInfo then return end
	open = event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
	if not open then
		wipe(texts)
		-- a send out as the mailbox closes is not known to have gone; the mail starts fresh, as Blizzard's
		sendAnswered("failed", "Mailbox closed")
		fresh()
	end
	if open then
		-- the mailbox read as it stands now: its own update may have come before this show (it is
		-- then the only reading of this opening, and without one what waits is "unknown")
		keepReading()
		WowCompanionMarketDB.mailAt = WowCompanionMarketDB.mailAt or {}
		WowCompanionMarketDB.mailAt[me()] = time()
	end
	WC.Send("HEAD_INDICATORS")
end)

-- Mailbox indicator in every tab's header band (Core's Style.HeadIndicator): lit while at a mailbox,
-- pending-mail mark while HasNewMail() holds, lit or dim alike
if WC.Style and WC.Style.HeadIndicator then
	WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]],
		state = function() return M.Open(), (HasNewMail and HasNewMail()) and true or false end })
end
