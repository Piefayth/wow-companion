FRAMES = {}
local FRAME_MT = { __index = function(_, k) if Widget(k) then return function() end end Unknown(k) end }
function CreateFrame()
	local f = setmetatable({ events = {}, scripts = {}, shown = true }, FRAME_MT)
	function f:RegisterEvent(e) self.events[e] = true end
	function f:UnregisterEvent(e) self.events[e] = nil end
	function f:SetScript(k, fn) self.scripts[k] = fn end
	function f:GetScript(k) return self.scripts[k] end
	function f:Show() self.shown = true end
	function f:Hide() self.shown = false end
	function f:CreateFontString()
		local text = ""
		local fs = { Hide = function() end }
		function fs:SetText(s) text = s or "" end
		function fs:GetText() return text end
		return fs
	end
	FRAMES[#FRAMES + 1] = f
	return f
end
-- a part of the game or of ours this test does not exercise: any name on it is a function doing nothing
local function quiet() return setmetatable({}, { __index = function() return function() end end }) end
WowCompanionMarketDB = {}
SAID, SENT, BUS = {}, {}, {}
WC = {
	Say = function(s) SAID[#SAID + 1] = s end, Send = function(m) SENT[#SENT + 1] = m end, Problem = function() end,
	Saved = function() end, Safely = function(_, f, ...) return f(...) end,
	Module = function() return { On = function(_, event, fn) BUS[event] = fn end } end,
	Style = quiet(), Use = function() end,
	Market = { Open = function() return MARKET_OPEN end, Version = function(link) return link end },
	House = { Here = function() return "Horde" end, Cut = function() return 0.05 end,
		Pays = function(total) return math.floor(total * 0.95) end },
}
C_AuctionHouse, C_Item, C_Timer = quiet(), quiet(), quiet()
-- this client's own subjects (read live 2026-12-06)
AUCTION_SOLD_MAIL_SUBJECT, AUCTION_WON_MAIL_SUBJECT = "Auction successful: %s", "Auction won: %s"
AUCTION_EXPIRED_MAIL_SUBJECT, AUCTION_REMOVED_MAIL_SUBJECT = "Auction expired: %s", "Auction canceled: %s"
AUCTION_OUTBID_MAIL_SUBJECT, AUCTION_INVOICE_MAIL_SUBJECT = "Outbid on %s", "Sale Pending: %s"
ATTACHMENTS_MAX_RECEIVE = 16
Enum = { PlayerInteractionType = { MailInfo = 17, Auctioneer = 21, Banker = 8 },
	AuctionStatus = { Active = 0, Sold = 1 }, AuctionHouseTimeLeftBand = {}, AuctionHouseError = {},
	AuctionHouseSortOrder = {}, AuctionHouseFilter = {}, ItemQuality = {} }
function UnitName() return "Tester", "Realm" end
NOW, MONEY, FREE = 0, 0, 10
function GetMoney() return MONEY end
function GetTime() return NOW end
function InCombatLockdown() return false end


-- the inbox: { sender, subject, money, cod, gm, invoice = { kind, name, count }, items = { [slot] = { id, n } } }
INBOX, BAGS, FAILS, CALLS, SILENT = {}, {}, {}, {}, {}
PENDING = nil -- the command the server has not answered yet: a function that answers it
local function call(s) CALLS[#CALLS + 1] = s end
function TAKECALLS() local s = table.concat(CALLS, " | ") CALLS = {} return s end
local function itemCount(m)
	local n = 0
	for _ in pairs(m.items or {}) do n = n + 1 end
	return n > 0 and n or nil
end
-- a mail emptied of what it carried, with no text of its own, goes (the house's do); LATE_CLOSE: it
-- goes a frame later, after the next take is already out (its close then names a place below that take's)
NO_CLOSE_EVENT, LATE_CLOSE, LATE = false, false, {}
local function emptied(i)
	local m = INBOX[i]
	if m.money == 0 and not itemCount(m) then
		if LATE_CLOSE then LATE[#LATE + 1] = m return end
		table.remove(INBOX, i)
		if not NO_CLOSE_EVENT then FIRE("CLOSE_INBOX_ITEM", i) end
	end
end
local function lateCloses()
	local late = LATE
	LATE = {}
	for _, m in ipairs(late) do
		for k, x in ipairs(INBOX) do
			if x == m then
				table.remove(INBOX, k)
				FIRE("CLOSE_INBOX_ITEM", k)
				break
			end
		end
	end
end
function GetInboxNumItems() return #INBOX, #INBOX end
function GetInboxHeaderInfo(i)
	local m = INBOX[i]
	if not m then return end
	return "pkg", "note", m.sender, m.subject, m.money, m.cod or 0, m.days or 3, itemCount(m), m.read == true, false, false, not m.system, m.gm == true
end
-- unloaded: the game has not given the invoice yet (Blizzard's window guards an empty invoiceType)
function GetInboxText(i)
	local m = INBOX[i]
	m.read = true
	return "text", nil, nil, nil, m.invoice ~= nil
end
function GetInboxInvoiceInfo(i)
	local v = not INBOX[i].unloaded and INBOX[i].invoice
	if v then return v.kind, v.name, v.other, v.bid, nil, v.deposit, v.cut, nil, v.etaHour, v.etaMin, v.count end
end
function GetInboxItem(i, slot)
	local it = INBOX[i] and INBOX[i].items and INBOX[i].items[slot]
	if it then return "item " .. it.id, it.id, "icon", it.n end
end
function GetInboxItemLink(i, slot)
	local it = INBOX[i] and INBOX[i].items and INBOX[i].items[slot]
	if it then return it.link or "item:" .. it.id end
end
function InboxItemCanDelete(i) return INBOX[i].invoice ~= nil end
function TakeInboxMoney(i)
	local m = INBOX[i]
	call("money " .. m.subject)
	PENDING = function()
		MONEY = MONEY + m.money
		m.money = 0
		for k, x in ipairs(INBOX) do if x == m then emptied(k) end end
		FIRE("MAIL_INBOX_UPDATE")
	end
end
function TakeInboxItem(i, slot)
	local m = INBOX[i]
	local it = m.items[slot]
	call(("item %s:%d"):format(m.subject, it.id))
	PENDING = function()
		if FAILS[it.id] then FIRE("MAIL_FAILED", it.id) return end
		if SILENT[it.id] then return end -- refused with no word
		MONEY = MONEY - (m.cod or 0)
		m.cod = 0
		BAGS[it.id] = (BAGS[it.id] or 0) + it.n
		m.items[slot] = nil
		for k, x in ipairs(INBOX) do if x == m then emptied(k) end end
		FIRE("MAIL_INBOX_UPDATE")
	end
end
function ReturnInboxItem(i) call("return " .. INBOX[i].subject) end
function DeleteInboxItem(i) call("delete " .. INBOX[i].subject) end
function CheckInbox() call("check") end
-- Blizzard's window asks the server for the inbox, once until an update comes (MailMixin:RefreshInbox)
MailFrame = {}
function MailFrame:RefreshInbox()
	if self.inboxBeingChecked or not C_Mail.CanCheckInbox() then return end
	CheckInbox()
	self.inboxBeingChecked = true
end
function hooksecurefunc(t, k, fn)
	local real = t[k]
	t[k] = function(...) real(...) fn(...) end
end
C_Item.GetItemCount = function(id) return BAGS[id] or 0 end
C_Container = { CalculateTotalNumberOfFreeBagSlots = function() return FREE end }
C_Mail = { IsCommandPending = function() return PENDING ~= nil end, CanCheckInbox = function() return true end }

-- the server answers the command out, and frames pass
function TICK(n)
	for _ = 1, n or 1 do
		if PENDING then local p = PENDING PENDING = nil p() end
		NOW = NOW + 0.2
		for _, f in ipairs(FRAMES) do
			if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.2) end
		end
		lateCloses()
	end
end
function UNTIL(cond, limit, what)
	for _ = 1, limit or 400 do
		TICK(1)
		if cond() then return end
	end
	error("mailbox timed out waiting for " .. (what or "condition"))
end
function SETTLE()
	debug.getregistry().settle.run({
		step = function() TICK() end,
		pending = function()
			if PENDING or #LATE > 0 or WC.Mail.Taking() then return "mail command" end
		end,
		state = function() return table.concat({ #INBOX, MONEY, #CALLS, #SAID }, ":") end,
	})
end
function EVENTS()
	for _, f in ipairs(FRAMES) do
		if f.events.PLAYER_INTERACTION_MANAGER_FRAME_SHOW and f.scripts.OnEvent then return f end
	end
end
function FIRE(event, a)
	if event == "MAIL_INBOX_UPDATE" then MailFrame.inboxBeingChecked = false end
	local f = EVENTS()
	f.scripts.OnEvent(f, event, a)
end
function COLLECTED()
	local out = {}
	for _, t in ipairs(WC.Trade.Record()) do
		if t.ev == "collected" then out[#out + 1] = ("%s %s x%s %s"):format(tostring(t.kind), tostring(t.id or t.name), tostring(t.count), tostring(t.money)) end
	end
	return table.concat(out, " | ")
end

-- the outgoing mail: twelve slots; the bags: one bag of stacks
SENDSLOTS, CURSOR, SENT_ARGS, SENDMONEY, SENDCOD, SHOWING = {}, nil, nil, 0, 0, nil
ATTACHMENTS_MAX_SEND, NUM_BAG_SLOTS, NUM_TOTAL_EQUIPPED_BAG_SLOTS = 12, 0, 0
MAX_COD_AMOUNT, COPPER_PER_GOLD = 10000, 10000
STACKS = {}
C_Container.GetContainerNumSlots = function() return #STACKS end
C_Container.GetContainerItemInfo = function(_, slot)
	local s = STACKS[slot]
	if s then s.hyperlink = s.hyperlink or "item:" .. s.itemID end
	return s
end
C_Container.PickupContainerItem = function(_, slot) CURSOR = STACKS[slot] end
C_Container.SplitContainerItem = function(_, slot, n)
	local x = STACKS[slot]
	assert(x.stackCount > n)
	CURSOR = { itemID = x.itemID, stackCount = n, hyperlink = x.hyperlink }
end
function GetCursorInfo()
	if CURSOR then return "item", CURSOR.itemID, CURSOR.hyperlink or "item:" .. CURSOR.itemID end
end
function GetSendMailItemLink(i)
	local s = SENDSLOTS[i]
	if s then return s.hyperlink or "item:" .. s.itemID end
end
function CursorHasItem() return CURSOR ~= nil end
function ClearCursor() CURSOR = nil end
function HasSendMailItem(i) return SENDSLOTS[i] ~= nil end
function GetSendMailItem(i) local x = SENDSLOTS[i] if x then return "item " .. x.itemID, x.itemID, "icon", x.stackCount end end
-- Blizzard's click on an attachment slot: the item held goes in, what was there onto the cursor; nothing
-- held, what is there onto the cursor; an item the mail refuses stays held
function ClickSendMailItemButton(i)
	if CURSOR and CURSOR.refuse then return end
	SENDSLOTS[i], CURSOR = CURSOR, SENDSLOTS[i]
end
function SEND_REVIEWED()
	local _, _, review = WC.Mail.CanSend()
	return WC.Mail.Send(review)
end
function GetSendMailPrice() return 30 end
function SetSendMailMoney(n) SENDMONEY = n end
function SetSendMailCOD(n) SENDCOD = n end
function SetSendMailShowing(on) SHOWING = on end
function SendMail(to, subject, body) SENT_ARGS = ("%s|%s|%s|%d|%d"):format(to, subject, body, SENDMONEY, SENDCOD) PENDING = function() end end
BUSHEARD = {}
WC.Send = function(m, x) SENT[#SENT + 1] = m if m == "MAIL_SENT" then BUSHEARD.sent = x end end
function FILL()
	INBOX = {
		{ sender = "House", system = true, subject = "Auction successful: Dew", money = 950,
			invoice = { kind = "seller", name = "Dew", count = 5, other = "Buyer Bo", bid = 1000, deposit = 20, cut = 50, etaHour = 14, etaMin = 5 } },
		{ sender = "Friend", subject = "COD", money = 0, cod = 500, items = { [1] = { id = 7, n = 1 } } },
		{ sender = "GM", subject = "Restored", money = 0, gm = true, items = { [1] = { id = 8, n = 1 } } },
		{ sender = "House", system = true, subject = "Auction won: Tangy", money = 0, invoice = { kind = "buyer", name = "Tangy", count = 20 },
			items = { [1] = { id = 5504, n = 20 } } },
		{ sender = "Alt", subject = "stuff", money = 100, items = { [2] = { id = 9, n = 3 }, [5] = { id = 10, n = 1 } } },
	}
	BAGS, FAILS, CALLS, SILENT, MONEY, FREE, PENDING = {}, {}, {}, {}, 1000, 10, nil
end
