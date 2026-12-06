-- The mailbox (WC.Mail): whether one is open, its mail as read, and taking from it, returning and
-- deleting, as Blizzard's mail window does them (Blizzard_MailFrame/MailFrame.lua). The Mail tab
-- (WowCompanion_Bags' MailTab.lua) is its page; the house's mail in it is what the trade record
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
--   name and count (the invoice's item), returned (an auction's return by its subject), house (the
--   house's: an invoice or a return) }.
-- WC.Mail.Text(mail) -> its letter's text (Blizzard reads it as the mail is opened, which marks it read).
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
--   "Changed" when that mail is no longer at its place as read, false, "Busy" while a command or a
--   collect is out. onDone(why) once the game answered: why nil when it landed.
-- WC.Mail.House(mail, item, owed) whether a thing is the house's to collect (WCMailCollect's pick).
-- WC.Mail.Return(mail), WC.Mail.Delete(mail): a press; false, "Changed" or "Busy" as Take.
-- WC.Mail.Waiting() what the mail holds of the house's (MailModel.lua): the mailbox's own while it is
--   open, else its last reading and what the record says came since.
-- WCMailCollect(): at a mailbox, every auction invoice's money and items, and the items of this
--   character's cancelled or expired posts.
-- The bus says MAIL_CLOSED_ITEM(index) when the game closes the mail at that place (CLOSE_INBOX_ITEM:
-- taken empty, returned or deleted), as Blizzard's window closes its open mail on it.
local M = {}
WC.Mail = M

local open = false
local function me() return WC.Trade.Me() end

-- the house's own returns ("Auction expired: %s", "Auction cancelled: %s"), by the game's own
-- subjects: taken whether or not the record saw the post end (an expiry while logged out is never
-- noted, so the record owes nothing for it: 394 Tangy were left in the mail, 2026-12-04)
local returnSubjects = {}
for _, fmt in ipairs({ AUCTION_EXPIRED_MAIL_SUBJECT, AUCTION_REMOVED_MAIL_SUBJECT }) do
	if type(fmt) == "string" then
		local pat = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
		returnSubjects[#returnSubjects + 1] = "^" .. (pat:gsub("%%s", ".+"))
	end
end
local function isReturn(subject)
	if type(subject) ~= "string" then return false end
	for _, p in ipairs(returnSubjects) do if subject:find(p) then return true end end
	return false
end

-- one mail as the game shows it at index
local function read(i)
	local packageIcon, stationeryIcon, sender, subject, money, cod, days, count, wasRead, _, _, _, isGM = GetInboxHeaderInfo(i)
	local m = { index = i, sender = sender, subject = subject, money = money or 0, cod = cod or 0, days = days,
		read = wasRead, gm = isGM, attached = count, items = {}, returned = isReturn(subject),
		icon = (packageIcon and not isGM) and packageIcon or stationeryIcon, canDelete = InboxItemCanDelete(i) }
	-- as Blizzard's mail window reads an invoice: its text first
	if select(5, GetInboxText(i)) then
		local kind, itemName, _, _, _, _, _, _, _, _, n = GetInboxInvoiceInfo(i)
		m.invoice, m.name, m.count = kind, itemName, n
	end
	m.house = m.invoice ~= nil or m.returned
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
function M.Text(m) return (GetInboxText(m.index)) end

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
	if not it then return m.invoice ~= nil end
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
		l.key, l.rec = moneyKey(m), m.house and { kind = m.invoice, name = m.name, count = m.count, money = m.money }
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

function M.Collect(pick, onDone, errand)
	if not open then return WC.Say("Mail: open a mailbox first.") end
	if job then return end
	job = { pick = pick or function() return true end, onDone = onDone, errand = errand,
		took = 0, failed = {}, refreshes = 0, next = 0 }
	loop:Show()
	WC.Send("MAIL_TAKE")
end
function M.Taking() return job and { took = job.took } or nil end
function M.Take(m, it, onDone)
	if not same(m) then return false, "Changed" end
	if job or C_Mail.IsCommandPending() then return false, "Busy" end
	if it and C_Container.CalculateTotalNumberOfFreeBagSlots() == 0 then return false, "Bags full" end
	-- taken now, inside the press; the loop waits for the game's answer
	job = { one = true, onDone = onDone, took = 0, failed = {}, next = GetTime() + MIN_DELAY }
	take(job, read(m.index), it and { slot = it.slot, id = it.id, n = it.n }, owed())
	loop:Show()
	WC.Send("MAIL_TAKE")
	return true
end
function WCMailCollect() M.Collect(M.House) end

-- Returning and deleting: Blizzard's own calls, a press each -----------------------------------
local function act(m, fn)
	if not same(m) then return false, "Changed" end
	if job or C_Mail.IsCommandPending() then return false, "Busy" end
	fn(m.index)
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
f:RegisterEvent("CLOSE_INBOX_ITEM")
f:SetScript("OnEvent", function(_, event, a)
	if event == "MAIL_INBOX_UPDATE" then
		if open then keepReading() end
		return
	elseif event == "MAIL_FAILED" then
		-- the take out failed (Blizzard's Open All skips the item it names from then on); one naming
		-- another item is not this take's
		local l = job and job.land
		if l and (a == nil or a == l.id) then l.failed = true end
		return
	elseif event == "CLOSE_INBOX_ITEM" then
		local l = job and job.land
		if l and l.index == a then l.closed = true end
		WC.Send("MAIL_CLOSED_ITEM", a)
		return
	end
	if a ~= Enum.PlayerInteractionType.MailInfo then return end
	open = event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
	if open then
		-- the mailbox read as it stands now: its own update may have come before this show (it is
		-- then the only reading of this opening, and without one what waits is "unknown")
		keepReading()
		WowCompanionMarketDB.mailAt = WowCompanionMarketDB.mailAt or {}
		WowCompanionMarketDB.mailAt[me()] = time()
	end
end)
