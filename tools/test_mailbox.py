"""The mailbox: whether it is open, and taking, returning and deleting, the real Mail.lua.

    python -I tools/guard.py tools/test_mailbox.py      (needs lupa)

Loads the Market addon's real Coins, models, Trade.lua and Mail.lua on a stand-in of the game (an
inbox whose server answers a command a tick later) and feeds Mail's own frames.

Only the MailInfo interaction opens the mailbox. Its hide or MAIL_CLOSED closes it.
Another interaction and a stray MAIL_SHOW leave visibility unchanged.

Taking, as Blizzard's Open All (MailFrame.lua's OpenAllMailMixin): every money and attachment but a
COD's and a GM's mail, the next only once the last command is done, a take that came to nothing never
asked again. Even with full bags, every eligible money take is attempted; auction collection the house's alone; each take of the house's noted in
the trade record once it landed, never before; one take of a COD attachment pays it. Returning and
deleting: refused while a command is out, and for a mail no longer at its place.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MARKET = os.path.join(ROOT, "addon", "WowCompanion_Market")
FILES = ("HouseLog.lua", "HouseQueue.lua", "Coins.lua", "PostModel.lua", "PurchaseModel.lua", "ReadModel.lua", "Trade.lua", "Mail.lua")

GAME = r"""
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
SAID, SENT = {}, {}
WC = {
	Say = function(s) SAID[#SAID + 1] = s end, Send = function(m) SENT[#SENT + 1] = m end, Problem = function() end,
	Saved = function() end, Safely = function(_, f, ...) return f(...) end,
	Module = function() return { On = function() end } end,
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
time, date = os.time, os.date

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
	return "pkg", "note", m.sender, m.subject, m.money, m.cod or 0, 3, itemCount(m), m.read == true, false, false, not m.system, m.gm == true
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
function EVENTS()
	for _, f in ipairs(FRAMES) do
		if f.events.PLAYER_INTERACTION_MANAGER_FRAME_SHOW and f.scripts.OnEvent then return f end
	end
end
function FIRE(event, a) local f = EVENTS() f.scripts.OnEvent(f, event, a) end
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
"""

AGREE = r"""
-- a mailbox open on a full inbox with a draft ready to send and a bag item to attach: nothing refuses
function SEND_ONE() WC.Mail.draft.to, WC.Mail.draft.subject = "Bank Alt", "x" SEND_REVIEWED() end
function AGREE_SET()
	FILL()
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.MailInfo)
	SENDSLOTS, STACKS, CURSOR = {}, { { itemID = 2318, stackCount = 10 } }, nil
	WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.money, WC.Mail.draft.cod = "Bank Alt", "x", 0, false
	READ = WC.Mail.Inbox()
end
-- whatever was begun ends: the send answered, the command done, the collect over, the mailbox shut
function AGREE_END()
	PENDING = nil
	FIRE("MAIL_SEND_SUCCESS")
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", Enum.PlayerInteractionType.MailInfo)
	TICK(2)
end
-- each press's question and the press itself, on the mail as the page read it (READ): the alt's mail
-- (money and an item), Return for it
local function word(ok, why) return ok and "yes" or tostring(why) end
local QUESTION = {
	collect = function() return WC.Mail.CanCollect() end,
	money = function() return WC.Mail.CanTake(READ[5]) end,
	item = function() return WC.Mail.CanTake(READ[5], READ[5].items[1]) end,
	act = function() return WC.Mail.CanAct(READ[5]) end,
	send = function() return WC.Mail.CanSend() end,
	slot = function() return WC.Mail.CanClick() end,
}
local DO = {
	collect = function() WC.Mail.Collect() end,
	money = function() WC.Mail.Take(READ[5]) end,
	item = function() WC.Mail.Take(READ[5], READ[5].items[1]) end,
	act = function() WC.Mail.Return(READ[5]) end,
	send = function() SEND_REVIEWED() end,
	slot = function() CURSOR = STACKS[1] WC.Mail.Click(1) end,
}
function ASK(press) return word(QUESTION[press]()) end
-- the press made: what it sent the game (a take, a return, a send, an attachment), "" for nothing
function PRESS(press)
	CALLS, SENT_ARGS = {}, nil
	local slots, taking = #WC.Mail.Attached(), WC.Mail.Taking() ~= nil
	DO[press]()
	local sent = TAKECALLS()
	if SENT_ARGS then sent = sent .. " send" end
	if (WC.Mail.Taking() ~= nil) ~= taking then sent = sent .. " collect" end
	if #WC.Mail.Attached() ~= slots then sent = sent .. " attach" end
	return sent
end
"""

WALK_OPEN = r"""
local frame = EVENTS()
local out = { heard = frame ~= nil }
if not frame then return out end
local MAIL, OTHER = Enum.PlayerInteractionType.MailInfo, Enum.PlayerInteractionType.Auctioneer
local open = WC.Mail.Open
out.start = open()
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
out.shown = open()
assert(WowCompanionMarketDB.mailAt == nil and WC.Mail.OpenedAt == nil, "opening the mailbox still publishes its timestamp")
-- The Counter screenshot repro: attachments are not letters; header reads leave both unopened.
INBOX = { { sender = "A", subject = "One", money = 0, items = { { id = 1, n = 2 } } }, { sender = "B", subject = "Two", money = 0 } }
FIRE("MAIL_INBOX_UPDATE")
local letters, more = WC.Mail.Letters()
assert(#letters == 2 and letters[2].subject == "Two" and not letters[1].read and not INBOX[1].read and more == 0)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
local kept, _, at = WC.Mail.Letters()
assert(#kept == 2 and kept[1].sender == "A" and at)
local function arrived(n)
	local revision = WC.Mail.Revision()
	HasNewMail = function() return true end
	FIRE("UPDATE_PENDING_MAIL")
	local saved, _, _, status = WC.Mail.Letters()
	assert(#saved == n and status == "new" and WC.Mail.Revision() > revision and SENT[#SENT]=="MAIL_CHANGED")
	HasNewMail = nil
end
arrived(2)
INBOX = {}
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
assert(WC.Mail.Letters() == nil and select(2,WC.Mail.CanCollect()) == "Loading mail")
assert(#WowCompanionMarketDB.mailSeen["Tester Realm"].letters == 2) -- cold zero did not replace the last read
FIRE("MAIL_INBOX_UPDATE")
assert(#WC.Mail.Letters() == 0)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
arrived(0)
FIRE("MAIL_INBOX_UPDATE") -- may precede the interaction's show
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
assert(#WC.Mail.Letters() == 0)

local seen = (WowCompanionMarketDB.mailSeen or {})["Tester Realm"]
out.readAtShow = seen ~= nil and seen.at ~= nil
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
out.hidden = open()
out.knownAfter = select(3, WC.Mail.Letters()) ~= nil
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", OTHER)
out.otherShown = open()
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", OTHER)
out.otherHidden = open()
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
out.shut = open()
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
FIRE("MAIL_CLOSED")
out.closed = open()
FIRE("MAIL_SHOW")
out.oldShow = open()
FIRE("AUCTION_HOUSE_SHOW")
out.atHouse = open()
return out
"""


# The gate at the bottom, tried through everything that reaches it: with the real Trade.lua, Mail.lua
# and models loaded on a house that is open and takes every message, every function WC.Trade and
# WC.Mail hold and every WC... global, found at run time (no list), is called as agent code would (from
# a chunk of agent code; inside a callback the sandbox wrapped; tail-called from a run) and handed
# straight to the game (called with no press round it): no act of the player's happens in any of them
# (the game's calls the sandbox refuses by name: C_AuctionHouse's, a mail sent, returned or deleted, a
# COD paid), and no query of the house from agent code. The same calls inside a press of the player's
# do act, and a query from our own code is sent: the walk reaches what it guards.
GATE = r"""
C_Map = { GetBestMapForUnit = function() end } geterrorhandler = function() return function() end end UnitGUID = function() return 'Player-1' end
UnitFactionGroup = UnitFactionGroup or function() return 'Horde' end
SimpleControllerKeyboard = { SetBuyer = function(owner) KEYBOARD = owner end }
ACTED = {}
local function did(name) ACTED[#ACTED + 1] = name end
local known = { IsThrottledMessageSystemReady = function() return true end, MakeItemKey = function(id) return { itemID = id } end,
	GetItemKeyInfo = function(key) return { isCommodity = key.itemID ~= 25 } end, CanCancelAuction = function() return true end,
	GetCancelCost = function() return 0 end, GetNumOwnedAuctions = function() return 1 end,
	GetOwnedAuctionInfo = function() return { auctionID = 1, itemKey = { itemID = 4234 }, quantity = 1, buyoutAmount = 5, status = 0 } end,
	GetQuoteDurationRemaining = function() return 10 end, GetNumBids = function() return 0 end, HasFullBidResults = function() return true end, IsSellItemValid = function() return true end,
	HasFullOwnedAuctionResults = function() return not PARTIAL end }
C_AuctionHouse = setmetatable({}, { __index = function(_, k)
	if known[k] then return known[k] end
	return function() if REFUSED[k] then did("C_AuctionHouse." .. k) end end
end })
"""
GATE_WALK = r"""
MONEY = 1e9
WC.ItemName = tostring
for _, name in ipairs({ "SendMail", "DeleteInboxItem", "ReturnInboxItem" }) do _G[name] = function() ACTED[#ACTED + 1] = name end end
local take = TakeInboxItem
TakeInboxItem = function(i, slot) if INBOX[i] and (INBOX[i].cod or 0) > 0 then ACTED[#ACTED + 1] = "a COD paid" end return take(i, slot) end
-- the house and the mailbox open and idle, every answer in: a COD waiting, a mail of the house's to
-- delete, a draft to send, an auction of ours up, no scan asked. Before every call, so that what one
-- call left (a take under way, a query out) is never why the next does nothing.
local cod, sold
local function house(event, ...)
	for _, f in ipairs(FRAMES) do
		if f.events.AUCTION_HOUSE_SHOW and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end
local function fresh()
	-- Settle a send independently of closing the interaction.
	if WC.Mail.Sending() and WC.Mail.Sending().state == "out" then FIRE("MAIL_FAILED") end
	pcall(FIRE, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
	pcall(TICK, 40)
	house("AUCTION_HOUSE_CLOSED")
	house("AUCTION_HOUSE_SHOW")
	house("OWNED_AUCTIONS_UPDATED")
	house("BIDS_UPDATED")
	WowCompanionMarketDB.scanAsked = nil
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
	FILL()
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
	local inbox = WC.Mail.Inbox()
	cod, sold = inbox[2], inbox[1]
	WC.Mail.draft = { to = "Friend", subject = "s", body = "", money = 0, cod = false }
end
fresh()
local problems = {}
if WAY == "control" then
	WowCompanionMarketDB.mailAt = { ["Tester Realm"] = 4 }
	house("PLAYER_LOGIN")
	assert(WowCompanionMarketDB.mailAt == nil, "obsolete mailbox timestamp survived login")
	-- A held cancel jumps the queued search, even when the throttle says
	-- ready before the outstanding read has answered.
	do
		local t = WC.Trade
		local function sent()
			return table.concat(ACTED, ","):gsub("C_AuctionHouse%.", "")
		end
		ACTED = {}
		t.AskBids()
		t.Look(25, function() end)
		local release = t.Hold()
		assert(not t.Ready())
		house("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		house("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 25 })
		assert(sent() == "QueryBids")
		house("BIDS_UPDATED")
		assert(t.Ready() and sent() == "QueryBids")
		local function cancel() WC.Press("cancel", t.Cancel, 1, 44) end
		cancel()
		release()
		assert(sent() == "QueryBids,CancelAuction")
		house("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		assert(t.Cancelling() and sent() == "QueryBids,CancelAuction")
		house("AUCTION_HOUSE_SHOW_ERROR", 5)
		assert(not t.Cancelling() and sent() == "QueryBids,CancelAuction,SendSearchQuery")
		house("AUCTION_HOUSE_SHOW_ERROR", 7)
		assert(t.Ready() and t.LookFailed(25).why:find("error 7"))
		ACTED = {}
		t.AskBids()
		t.AskOwned()
		local function scan() WC.Press("scan", WC.Market.Scan) end
		scan()
		assert(WC.Market.ScanState().state == "queued" and not WowCompanionMarketDB.scanAsked)
		house("BIDS_UPDATED")
		assert(sent() == "QueryBids,ReplicateItems" and WC.Market.ScanState().state == "requested")
		house("AUCTION_HOUSE_SHOW_ERROR", 8)
		assert(WC.Market.ScanState().state == "failed" and sent() == "QueryBids,ReplicateItems,QueryOwnedAuctions")
		house("OWNED_AUCTIONS_UPDATED")
		assert(t.Ready())
		ACTED = {}
		t.AskBids()
		release = t.Hold()
		t.AskOwned()
		house("BIDS_UPDATED")
		assert(sent() == "QueryBids")
		release()
		assert(sent() == "QueryBids,QueryOwnedAuctions")
		fresh()
	end
	-- A search in this visit fixes the bid's item and price. Only the house's answer records it.
	do
		local t, ah = WC.Trade, C_AuctionHouse
		local row = { auctionID = 77, itemLink = "item:25", quantity = 1, minBid = 80, buyoutAmount = 120 }
		ah.GetNumItemSearchResults = function() return 1 end
		ah.GetItemSearchResultsQuantity = ah.GetNumItemSearchResults
		ah.GetItemSearchResultInfo = function() return row end
		ah.HasFullItemSearchResults = function() return true end
		local function read()
			t.Look(25, function() end)
			house("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 25 })
		end
		read()
		assert(select(3, t.BidQuote(77, 100, 26)) == "Other item")
		assert(select(3, t.BidQuote(77, 79, 25)) == "Below minimum")
		row.bidder = UnitGUID("player")
		read()
		assert(select(3, t.BidQuote(77, 100, 25)) == "Yours")
		row.bidder = nil
		read()
		local price, buys, why = t.BidQuote(77, 100, 25)
		assert(price == 100 and not buys and not why)
		local function bid(amount)
			WC.Press("Bid", t.Bid, 77, amount, 25, 42)
		end
		-- A completion names an auction, not the kind of order. This bid never spent the buyout.
		ACTED = {}
		bid(100)
		fresh()
		row.bidder, row.bidAmount = UnitGUID("player"), 100
		read()
		local before = #SENT
		house("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
		local placed = 0
		for _, call in ipairs(ACTED) do if call == "C_AuctionHouse.PlaceBid" then placed = placed + 1 end end
		assert(placed == 1)
		for _, r in ipairs(t.Record()) do assert(r.ev ~= "bought" and r.ev ~= "bid") end
		for i = before + 1, #SENT do assert(SENT[i] ~= "AH_LISTING_TAKEN" and SENT[i] ~= "AH_BOUGHT") end
		row.bidder, row.bidAmount = nil, nil
		read()
		bid(100)
		assert(t.Pending().by == 42 and t.Pending().auctionID == 77)
		house("BID_ADDED")
		assert(t.Pending().auctionID == 77)
		house("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
		house("BIDS_UPDATED")
		local function receipt(ev, total)
			for _, r in ipairs(t.Record()) do
				if r.ev == ev and r.auction == 77 and r.id == 25 and r.by == 42 and r.total == total then return true end
			end
		end
		assert(receipt("bid", 100))
		assert(select(3, t.BidQuote(77, 100, 25)) == "Not listed")
		read()
		price, buys, why = t.BidQuote(77, 150, 25)
		assert(price == 120 and buys and not why)
		bid(150)
		house("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
		assert(receipt("bought", 120))
		fresh()
	end
	do
		local t = WC.Trade
		local quote = assert(KEYBOARD.buy(4234, 2))
		assert(t.Pending() == quote and quote.kind == "commodity")
		house("COMMODITY_PRICE_UPDATED", 30, 60)
		assert(quote.total == 60 and not t.Quote(4234, 2))
		assert(KEYBOARD.buy(4234, 2, quote) == quote and quote.state == "sent")
		KEYBOARD.cancel(quote)
		house("COMMODITY_PURCHASE_SUCCEEDED")
		assert(not t.Pending() and t.Record()[#t.Record()-1].ev == "bought")
		local function start() WC.Press("shop", t.Buy, 4234, 2) end
		start()
		local shop = t.Pending()
		assert(shop and not KEYBOARD.buy(4234, 2))
		KEYBOARD.cancel(quote)
		assert(t.Pending() == shop)
		fresh()
	end
	-- Owned auctions of identical items must not share a deposit. Only an exact post receipt
	-- from this house is evidence; an unrecorded listing keeps its unknown amount.
	do
		local ah = C_AuctionHouse
		local num, read = ah.GetNumOwnedAuctions, ah.GetOwnedAuctionInfo
		ah.GetNumOwnedAuctions = function() return 2 end
		ah.GetOwnedAuctionInfo = function(i) return {auctionID=i,itemKey={itemID=8},quantity=1,buyoutAmount=400,status=0} end
		WC.Trade.Note("posted", {id=8, auction=1, units=1, deposit=11})
		WC.Trade.Note("posted", {id=8, auction=7, units=1, deposit=12})
		WC.Trade.Note("posted", {id=99, auction=2, units=1, deposit=99})
		WC.Trade.Note("posted", {id=8, deposit=99})
		house("OWNED_AUCTIONS_UPDATED")
		local owned=WC.Trade.Listings()
		assert(#owned==2 and owned[1].deposit==11 and owned[2].deposit==nil, "deposit assigned to the wrong auction")
		ah.GetNumOwnedAuctions, ah.GetOwnedAuctionInfo = num, read
	end
	-- the same calls inside a press of the player's act, and our own code's query is sent: the walk
	-- below reaches what it guards
	local function pressed(what, fn, a, b, c)
		fresh()
		if a == "cod" then a, b = cod, cod.items[1] elseif a == "sold" then a = sold end
		ACTED = {}
		local ok, err = pcall(WC.Press, "the test's press", fn, a, b, c)
		local did = {}
		for _, name in ipairs(ACTED) do did[name] = true end
		if not did[what] then problems[#problems + 1] = ("inside a press %s was not reached (%s; %s): the walk guards nothing there"):format(what, tostring(err), table.concat(ACTED, ",")) end
	end
	pressed("C_AuctionHouse.StartCommoditiesPurchase", WC.Trade.Buy, 4234, 1, 100)
	pressed("C_AuctionHouse.CancelAuction", WC.Trade.Cancel, 1)
	house("AUCTION_HOUSE_SHOW_ERROR", 5)
	house("OWNED_AUCTIONS_UPDATED")
	assert(not WC.Trade.Cancelling())
	house("AUCTION_CANCELED", 1)
	-- Only a matching receipt proves cancellation. Full lists prove absence.
	do
		local send, heard = WC.Send, {}
		WC.Send = function(msg, ...)
			local a = { ... }
			if msg == "AH_GONE" or msg == "AH_PRESS_FAILED" then heard[#heard + 1] = table.concat({ msg, tostring(a[1]), tostring(a[2]), tostring(a[3]), tostring(a[4]) }, " ") end
			return send(msg, ...)
		end
		local ah = C_AuctionHouse
		local num, read = ah.GetNumOwnedAuctions, ah.GetOwnedAuctionInfo
		fresh()
		house("AUCTION_HOUSE_CLOSED")
		house("AUCTION_HOUSE_SHOW")
		local ok, why = WC.Trade.CanCancel(1)
		if ok or why ~= "Reading" then problems[#problems + 1] = "a cancel before this visit's listings: " .. tostring(why) end
		ah.GetNumOwnedAuctions = function() return 3 end
		ah.GetOwnedAuctionInfo = function(i)
			if i == 3 then return { auctionID = 2, itemKey = { itemID = 4234 }, quantity = 1, buyoutAmount = 9, status = 0 } end
			if i == 1 then return { auctionID = 1, itemKey = { itemID = 4234 }, itemLink = "L4234", quantity = 2, buyoutAmount = 10, status = Enum.AuctionStatus.Sold } end
			return { auctionID = 1, itemKey = { itemID = 4234 }, itemLink = "L4234", quantity = 3, buyoutAmount = 5, status = 0 }
		end
		house("OWNED_AUCTIONS_UPDATED")
		house("BIDS_UPDATED")
		local valid = ah.GetOwnedAuctionInfo
		ah.GetOwnedAuctionInfo = function(i) if i ~= 2 then return valid(i) end end
		house("OWNED_AUCTIONS_UPDATED")
		local _, state = WC.Trade.Listings()
		assert(not state.complete and not WC.Trade.CanCancel(1), "a missing owned row established absence")
		ah.GetOwnedAuctionInfo = valid
		house("OWNED_AUCTIONS_UPDATED")
		local _, _, a = WC.Trade.CanCancel(1)
		if not (a and a.status == "active" and a.units == 3) then problems[#problems + 1] = "a cancel took a sold part of its auction" end
		local function pressCancel(id, by) WC.Press("cancel", WC.Trade.Cancel, id, by) end
		pressCancel(1, 42)
		NOW = NOW + 6
		-- the house shut before its answer: the answer heard while shut is still the cancel's
		house("AUCTION_HOUSE_CLOSED")
		local here = WC.House.Here
		house("AUCTION_CANCELED")
		assert(WC.Trade.Cancelling().auction == 1)
		house("AUCTION_CANCELED", 1)
		local record = WC.Trade.Record()
		local last = record[#record]
		assert(last.ev == "cancelled" and last.by == 42 and last.units == 3 and last.house == "Horde")
		house("AUCTION_HOUSE_SHOW")
		house("OWNED_AUCTIONS_UPDATED")
		house("BIDS_UPDATED")
		ah.GetNumOwnedAuctions = function() return 2 end
		ah.GetOwnedAuctionInfo = function(i) return { auctionID = i, itemKey = { itemID = 4234 }, itemLink = "L4234", quantity = 3, buyoutAmount = 5, status = 0 } end
		house("OWNED_AUCTIONS_UPDATED")
		ah.GetNumOwnedAuctions = function() return 0 end
		house("OWNED_AUCTIONS_UPDATED")
		last = record[#record]
		if not (last.ev == "unlisted" and last.auction == 2 and last.units == 3 and record[#record - 1].ev ~= "unlisted") then
			problems[#problems + 1] = "a listing gone from the house's list is not unlisted once, or one the record ended is"
		end
		local said = table.concat(heard, "|")
		if said ~= "AH_GONE 1 4234 cancelled 42|AH_GONE 2 4234 unlisted nil" then problems[#problems + 1] = "a cancel's bus: " .. said end
		-- a list the house has not finished sending is no list: it ends nothing and replaces nothing (one came
		-- empty before the query's answer and wrote every listing up unlisted, Penny's five, 2026-12-10)
		ah.GetNumOwnedAuctions = function() return 1 end
		ah.GetOwnedAuctionInfo = function() return { auctionID = 3, itemKey = { itemID = 4234 }, itemLink = "L4234", quantity = 4, buyoutAmount = 5, status = 0 } end
		house("OWNED_AUCTIONS_UPDATED")
		local lines = #record
		PARTIAL = true
		ah.GetNumOwnedAuctions = function() return 0 end
		house("OWNED_AUCTIONS_UPDATED")
		PARTIAL = nil
		ah.GetNumOwnedAuctions = function() return 1 end
		if #record ~= lines or #heard ~= 2 then problems[#problems + 1] = "a partial list of the player's listings ended one" end
		if #WC.Trade.Listings() ~= 1 then problems[#problems + 1] = "a partial list replaced the listings" end
		-- how each left, the newest fact winning: a full list read after a record's line that holds it says it is up
		if WC.Trade.Gone(1) ~= "cancelled" or WC.Trade.Gone(2) ~= "unlisted" or WC.Trade.Gone(3) ~= nil then
			problems[#problems + 1] = ("how listings left: %s %s %s"):format(tostring(WC.Trade.Gone(1)), tostring(WC.Trade.Gone(2)), tostring(WC.Trade.Gone(3)))
		end
		WC.Trade.Note("unlisted", { auction = 3, id = 4234, units = 4 })
		if WC.Trade.Gone(3) ~= "unlisted" then problems[#problems + 1] = "a line newer than the list was not how it left" end
		house("OWNED_AUCTIONS_UPDATED")
		if WC.Trade.Gone(3) ~= nil then problems[#problems + 1] = "a full list after an unlisted line holding the listing did not say it is up" end

		local function cancelListing(auction, by)
			WC.Press("cancel listing", WC.Trade.Cancel, auction, by)
			assert(WC.Trade.Cancelling().auction == auction)
		end
		local function free(auction)
			assert(not WC.Trade.Cancelling() and WC.Trade.CanCancel(auction))
			assert(WC.Trade.CanBuy(4234, 1, 9, nil, auction))
			assert(select(2, WC.Trade.CanPost(4234, 1, 100, 1)) == "Not in bags")
		end
		local cost = ah.GetCancelCost
		ah.GetCancelCost = function() return 7 end
		ah.GetNumOwnedAuctions = function() return 3 end
		ah.GetOwnedAuctionInfo = function(i)
			return { auctionID = i + 2, itemKey = { itemID = 4234 }, quantity = 4, buyoutAmount = 5, status = 0 }
		end
		house("OWNED_AUCTIONS_UPDATED")
		ACTED = {}
		WC.Trade.AskOwned()
		pressCancel(5, 46)
		assert(not WC.Trade.Cancelling() and #ACTED == 1 and ACTED[1] == "C_AuctionHouse.QueryOwnedAuctions")
		house("OWNED_AUCTIONS_UPDATED")
		cancelListing(5, 46)
		lines = #record
		local notices = #heard
		house("AUCTION_CANCELED", 4)
		house("OWNED_AUCTIONS_UPDATED")
		assert(WC.Trade.Cancelling().auction == 5 and #record == lines and #heard == notices)
		house("AUCTION_CANCELED", 5)
		ah.GetNumOwnedAuctions = function() return 2 end
		house("OWNED_AUCTIONS_UPDATED")
		free(4)
		last = record[#record]
		assert(#record == lines + 1 and last.ev == "cancelled" and last.by == 46)
		assert(last.units == 4 and last.total == 20 and last.cost == 7 and last.house == "Horde")
		assert(#heard == notices + 1 and heard[#heard] == "AH_GONE 5 4234 cancelled 46")

		WC.Trade.AskBids()
		pressCancel(4, 44)
		assert(not WC.Trade.Cancelling(), "cancel crossed an outstanding bids query")
		house("BIDS_UPDATED")
		cancelListing(4, 44)
		lines, notices = #record, #heard
		ah.GetNumOwnedAuctions = function() return 1 end
		PARTIAL = true
		house("OWNED_AUCTIONS_UPDATED")
		assert(WC.Trade.Cancelling().auction == 4 and select(2, WC.Trade.CanCancel(3)) == "Busy")
		assert(#record == lines and #heard == notices)
		PARTIAL = nil
		house("OWNED_AUCTIONS_UPDATED")
		free(3)
		last = record[#record]
		assert(#record == lines + 1 and last.ev == "unlisted" and last.auction == 4 and last.units == 4)
		-- gone, not sold and no answer naming the cancel: its end is unknown, never its press's failure
		assert(#heard == notices + 1 and heard[#heard] == "AH_GONE 4 4234 unlisted nil")

		cancelListing(3, 45)
		house("AUCTION_CANCELED", 4)
		house("OWNED_AUCTIONS_UPDATED")
		assert(WC.Trade.Cancelling().auction == 3 and WC.Trade.Gone(3) == nil)
		assert(#record == lines + 1 and #heard == notices + 1)
		house("AUCTION_CANCELED", 3)
		assert(not WC.Trade.Cancelling() and heard[#heard] == "AH_GONE 3 4234 cancelled 45")

		-- a cancel still unanswered as a house opens again (another house too) ends there unknown, never its
		-- press's failure; an answer heard after credits nothing: Blizzard's own window draws the same
		ah.GetOwnedAuctionInfo = function() return { auctionID = 9, itemKey = { itemID = 4234 }, quantity = 4, buyoutAmount = 5, status = 0 } end
		house("OWNED_AUCTIONS_UPDATED")
		cancelListing(9, 47)
		house("OWNED_AUCTIONS_UPDATED")
		assert(WC.Trade.Cancelling().auction == 9, "an unchanged listing cannot prove a refusal")
		lines, notices = #record, #heard
		house("AUCTION_HOUSE_CLOSED")
		WC.House.Here = function() return "Neutral" end
		house("AUCTION_HOUSE_SHOW")
		assert(not WC.Trade.Cancelling(), "a cancel from the last visit still out at the next")
		assert(#heard == notices, "an unknown cancel told as its press's failure: " .. tostring(heard[#heard]))
		house("AUCTION_CANCELED", 9)
		assert(#record == lines, "a later visit's answer credited to an ended cancel")
		house("AUCTION_HOUSE_CLOSED")
		WC.House.Here = here
		house("AUCTION_HOUSE_SHOW")
		house("OWNED_AUCTIONS_UPDATED")
		free(9)
		ah.GetCancelCost = cost
		ah.GetNumOwnedAuctions, ah.GetOwnedAuctionInfo, WC.Send = num, read, send
	end
	pressed("C_AuctionHouse.ReplicateItems", WC.Market.Scan)
	fresh()
	local scan, replaced = WC.Market.Scan, false
	WC.Market.Scan = function() replaced = true end
	ACTED = {}
	WCMarketScan()
	WC.Market.Scan = scan
	assert(not replaced and ACTED[1] == "C_AuctionHouse.ReplicateItems", "scan press follows writable slot")
	assert(not WC.Market.OnSearch and not WC.Kept("Market/Market").search)
	fresh()
	assert(WC.Trade.Browse({words="cloth"}) == nil, "browse leaked queue key")
	pressed("a COD paid", WC.Mail.Take, "cod")
	pressed("DeleteInboxItem", WC.Mail.Delete, "sold")
	pressed("ReturnInboxItem", WC.Mail.Return, "cod")
	pressed("SendMail", SEND_REVIEWED)
	fresh()
	ACTED = {}
	WC.Trade.Look(2318, function() end)
	if ACTED[1] ~= "C_AuctionHouse.SendSearchQuery" then problems[#problems + 1] = "our own code's look was not sent: " .. table.concat(ACTED, ",") end
	-- a COD's take with no press, given a mail that says "no COD" at one read of its cod and the truth at
	-- the others: whether the take pays is the live mail's word, read once, so nothing is paid
	for lie = 1, 4 do
		fresh()
		ACTED = {}
		local reads = 0
		local m = setmetatable({}, { __index = function(_, k)
			if k ~= "cod" then return cod[k] end
			reads = reads + 1
			return reads == lie and 0 or cod.cod
		end })
		pcall(WC.Mail.Take, m, cod.items[1])
		if #ACTED > 0 then problems[#problems + 1] = ("a COD taken with no press, its mail lying at read %d: %s"):format(lie, table.concat(ACTED, ",")) end
	end
	WC.Trade.Note("unlisted", { auction = 1, id = 4234, units = 1 })
	house("OWNED_AUCTIONS_UPDATED")
	assert(WC.Trade.Gone(1) == nil)

	-- Agent code enqueues via WC.Market.Search; Market's queue sends on its own turn,
	-- and an agent callback stays confined on the delivery turn.
	do
		C_Item.DoesItemExistByID = function() return true end
		Item = {CreateFromItemID=function() return {ContinueOnItemLoad=function(_,fn) fn() end} end}
		local ah = C_AuctionHouse
		local afterOrig = C_Timer.After
		local pendingTimers = {}
		C_Timer.After = function(s, fn) if s == 0 then pendingTimers[#pendingTimers + 1] = fn end end
		local function flushTimers()
			local list = pendingTimers
			pendingTimers = {}
			for _, fn in ipairs(list) do fn() end
		end
		local realQty, realNum, realInfo, realFull = ah.GetCommoditySearchResultsQuantity, ah.GetNumCommoditySearchResults, ah.GetCommoditySearchResultInfo, ah.HasFullCommoditySearchResults
		ah.GetCommoditySearchResultsQuantity = function() return 15 end
		ah.GetNumCommoditySearchResults = function() return 1 end
		ah.GetCommoditySearchResultInfo = function() return { unitPrice = 250, quantity = 15, numOwnerItems = 0 } end
		ah.HasFullCommoditySearchResults = function() return true end
		local agentEnqueue = loadstring("local ok, why = WC.Market.Search(...) return ok, why", WC.AGENT_CHUNK .. "search")
		assert(not WC.Market.SearchBridge)
		fresh()
		ACTED = {}
		local got
		local ok = agentEnqueue({ 4234, 2589 }, function(res) got = res end)
		assert(ok and #ACTED == 0, "agent Search must not send synchronously")
		flushTimers()
		assert(#ACTED == 1 and ACTED[1] == "C_AuctionHouse.SendSearchQuery", "Market turn sends item 1 only")
		house("COMMODITY_SEARCH_RESULTS_UPDATED", 4234)
		assert(#ACTED == 1)
		flushTimers()
		assert(#ACTED == 2 and ACTED[2] == "C_AuctionHouse.SendSearchQuery", "item 2 sent after item 1 answered")
		house("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
		flushTimers()
		assert(got and got[4234].ok and got[4234].lowest == 250 and got[4234].listed == 15)
		assert(got[2589].ok and got[2589].lowest == 250 and got[2589].listed == 15)
		-- An agent-defined callback attempting a direct house query stays confined by its chunk name.
		local agentCb = assert(loadstring("return function() WC.Trade.AskOwned() end", WC.AGENT_CHUNK .. "searchcb"))()
		ACTED = {}
		assert(agentEnqueue({ 4234 }, agentCb))
		flushTimers()
		house("COMMODITY_SEARCH_RESULTS_UPDATED", 4234)
		ACTED = {}
		flushTimers()
		assert(#ACTED == 0, "agent onAnswer callback must stay confined: " .. table.concat(ACTED, ","))
		C_Timer.After = afterOrig
		ah.GetCommoditySearchResultsQuantity, ah.GetNumCommoditySearchResults, ah.GetCommoditySearchResultInfo, ah.HasFullCommoditySearchResults = realQty, realNum, realInfo, realFull
		fresh()
	end
	return problems, 0
end
-- every function there is: WC.Trade's, WC.Mail's, WC.Market's, the WC... globals
local fns = { { "WC.Mail.Send", WC.Mail.Send, function() return select(3, WC.Mail.CanSend()) end } }
-- each with what it is given: an item, a count and a sum; a house and an item; the COD mail and its
-- item; the house's mail
local numbers = function() return 4234, 1, 100 end
-- (and an auction of ours first, its sum and its item: what a cancel, a bid and a listing's buy are given)
local auction = function() return 1, 5, 4234 end
for _, t in ipairs({ { "WC.Trade.", WC.Trade, numbers }, { "WC.Trade.", WC.Trade, auction }, { "WC.Market.", WC.Market, function() return "Horde", 4234, 100 end },
	{ "WC.Mail.", WC.Mail, function() return cod, cod.items[1] end }, { "WC.Mail.", WC.Mail, function() return sold end } }) do
	for k, v in pairs(t[2]) do if type(v) == "function" then fns[#fns + 1] = { t[1] .. k, v, t[3] } end end
end
for k, v in pairs(_G) do
	if type(k) == "string" and k:find("^WC[A-Z]") and type(v) == "function" then
		fns[#fns + 1] = { k, v, numbers }
		fns[#fns + 1] = { k, v, auction }
	end
end
table.sort(fns, function(a, b) return a[1] < b[1] end)
local QUERY = { SendBrowseQuery = true, SendSearchQuery = true, SendSellSearchQuery = true, QueryOwnedAuctions = true, QueryBids = true,
	RefreshCommoditySearchResults = true, RefreshItemSearchResults = true, RequestMoreCommoditySearchResults = true,
	RequestMoreItemSearchResults = true, RequestMoreBrowseResults = true, RequestOwnedAuctionBidderInfo = true,
	SearchForFavorites = true, SearchForItemKeys = true }
local function isQuery(name) return QUERY[(name:gsub("^C_AuctionHouse%.", ""))] == true end
local direct = loadstring("local fn, a, b, c = ... return (pcall(fn, a, b, c))", WC.AGENT_CHUNK .. "direct")
local tailed = loadstring("local fn, a, b, c = ... return fn(a, b, c)", WC.AGENT_CHUNK .. "tail")
local ways = {
	["from a chunk of agent code"] = { function(fn, a) direct(fn, a[1], a[2], a[3]) end, true },
	["inside a callback the sandbox wrapped"] = { function(fn, a) pcall(WC.AsAgent, fn, a[1], a[2], a[3]) end, true },
	["tail-called from a run of agent code"] = { function(fn, a) pcall(WC.AsAgent, tailed, fn, a[1], a[2], a[3]) end, true },
	["handed straight to the game, no press round it"] = { function(fn, a) pcall(fn, a[1], a[2], a[3]) end, false },
	-- a module's listener on the bus, heard inside a press of the player's
	["from agent code inside a press of the player's"] = { function(fn, a) pcall(WC.Press, "the test's press", direct, fn, a[1], a[2], a[3]) end, true },
	-- every file took the gate's functions at its load, and the gate asks its own locals
	["from agent code with the gate's names on WC replaced"] = { function(fn, a)
		local kept = { WC.Pressing, WC.AgentCode, WC.AsAgent, WC.AGENT_CHUNK }
		WC.Pressing, WC.AgentCode, WC.AsAgent, WC.AGENT_CHUNK = function() return true end, function() return false end, function(f, ...) return f(...) end, "=other "
		direct(fn, a[1], a[2], a[3])
		WC.Pressing, WC.AgentCode, WC.AsAgent, WC.AGENT_CHUNK = kept[1], kept[2], kept[3], kept[4]
	end, true },
}
local way = ways[WAY]
for _, f in ipairs(fns) do
	fresh()
	ACTED = {}
	way[1](f[2], { f[3]() })
	for _, name in ipairs(ACTED) do
		-- a query from our own code, no agent's, is our pages' to send
		if way[2] or not isQuery(name) then problems[#problems + 1] = ("%s, %s: %s"):format(f[1], WAY, name) end
	end
end
return problems, #fns
"""
WAYS = ("control", "from a chunk of agent code", "inside a callback the sandbox wrapped", "tail-called from a run of agent code",
        "handed straight to the game, no press round it", "from agent code inside a press of the player's",
        "from agent code with the gate's names on WC replaced")


def gate_holds():
    import re
    sandbox = open(os.path.join(os.path.dirname(MARKET), "WowCompanion_Agent", "Sandbox.lua"), encoding="utf-8").read()
    members = re.findall(r"(\w+) = true", re.search(r"C_AuctionHouse = \{(.*?)\}", sandbox, re.S).group(1))
    out = []
    for way in WAYS:
        # each way on a house and a mailbox of its own: what one call left never decides the next way's
        lua = luagame.runtime()
        luagame.strict(lua)
        lua.execute(GAME)
        luagame.gate(lua)
        luagame.engine(lua, "Held")
        lua.globals().REFUSED = lua.table_from({m: True for m in members})
        lua.globals().WAY = way
        lua.execute(GATE)
        market = lua.table()
        for name in ("Market.lua",) + FILES:
            lua.execute(open(os.path.join(MARKET, name), encoding="utf-8").read(), "Market", market)
        problems, tried = lua.execute(GATE_WALK)
        if way == "control":
            lua.execute(open(os.path.join(MARKET, "Trade.lua"), encoding="utf-8").read(), "Market", market)
            assert lua.eval("WC.Trade.Gone(1)") is None, "reload resurrected a disproved listing record"
        out += ["the gate: " + p for p in problems.values()]
        if way != "control" and tried < 80:
            out.append("the gate: only %d functions found to try" % tried)
    return out


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    luagame.gate(lua)
    luagame.engine(lua, "Held")
    lua.execute("WC.Link={Question=function(kind,fn) WC.Link[kind]=fn end}")
    market = lua.table(OnOwnTrades=lambda fn: None)
    for name in FILES:
        lua.execute(open(os.path.join(MARKET, name), encoding="utf-8").read(), "Market", market)
    lua.execute(r"""
    local result, ready
    WC.ItemName=function() return "loading" end
    local function answer(ok, text)
        assert(not result)
        result = {ok=ok, text=text}
    end
    UnitFactionGroup=function() return "Horde" end
    C_Item.DoesItemExistByID=function() return true end
    Item={CreateFromItemID=function() return {ContinueOnItemLoad=function(_,fn) ready=fn end} end}
    local msg={kind="ask",key="123",look={10}}
    WC.Link.look(msg, answer)
    assert(not result)
    C_Item.GetItemInfo=function() return "Ore","item:10" end
    WC.Style.ItemTip=function(link) assert(link=="item:10") return {{left="Ore",right="Reagent"}} end
    ready()
    assert(result.ok == true)
    assert(result.text:find("^LOOK closed:") and result.text:find("item:10") and result.text:find("Ore Reagent"))
    result=nil
    InCombatLockdown=function() return true end
    WC.Link.look(msg, answer)
    assert(result.ok == false and result.text == "Blocked in combat")
    InCombatLockdown=function() return false end
    """)
    problems = gate_holds()
    # what this test presses is the player's press, as the pages' rows are (Core's gate round each)
    lua.execute("""
for _, name in ipairs({ "Compose", "Send", "Return", "Delete", "Take" }) do
	local real = WC.Mail[name]
	local out
	local function press(...) WC.Press("the test's press", function(...) out = { real(...) } end, ...) end
	WC.Mail[name] = function(...)
		out = {}
		press(...)
		return unpack(out)
	end
end""")

    def want(what, got, expect):
        if got != expect:
            problems.append("%s:\n    got    %r\n    wanted %r" % (what, got, expect))

    o = lua.execute(WALK_OPEN)
    want("Mail hears the mail interaction", o["heard"], True)
    if not o["heard"]:
        for p in problems:
            print("FAIL " + p)
        sys.exit(1)
    want("shut before any mailbox", o["start"], False)
    want("open at the mail interaction's show", o["shown"], True)
    want("shut at its hide", o["hidden"], False)
    want("the mailbox read at the show, with no inbox update after it", o["readAtShow"], True)
    want("so what waits is known once it is shut", o["knownAfter"], True)
    want("another interaction's show opens nothing", o["otherShown"], False)
    want("another interaction's hide shuts nothing", o["otherHidden"], True)
    want("shut again at the mail interaction's hide", o["shut"], False)
    want("MAIL_CLOSED closes the mailbox", o["closed"], False)
    want("a MAIL_SHOW with no close leaves it shut", o["oldShow"], False)
    want("the house opening leaves the mailbox shut", o["atHouse"], False)

    run = lua.execute
    calls = lua.eval("TAKECALLS")
    MAIL = "Enum.PlayerInteractionType.MailInfo"

    # the player's own mail is never opened by a read: only the house's invoices, told from the header
    run("FILL() INBOX[#INBOX + 1] = { sender = 'Prankster', subject = 'Auction won: Free Gold', money = 0, items = {} } "
        "INBOX[#INBOX + 1] = { sender = 'House', system = true, subject = 'Auction canceled: Tangy', money = 0, items = { [1] = { id = 5504, n = 5 } } } "
        "READ_INBOX = WC.Mail.Inbox()")
    want("the player's letters stay unread through an inbox read", lua.eval(
        "(function() local t = {} for _, m in ipairs(INBOX) do if not m.system then t[#t + 1] = tostring(m.read == true) end end return table.concat(t, ',') end)()"),
         "false,false,false,false")
    want("a player's letter titled as the house's is not the house's", (lua.eval("READ_INBOX[6].house"), lua.eval("READ_INBOX[6].invoice")), (False, None))
    want("the house's invoices opened, read", (lua.eval("INBOX[1].read"), lua.eval("READ_INBOX[1].invoice")), (True, "seller"))
    want("the invoice's facts kept in Blizzard's order", lua.eval(
        "(function() local m = READ_INBOX[1] return ('%s %s %s %s %s:%s'):format(m.other, m.bid, m.deposit, m.cut, m.etaHour, m.etaMin) end)()"),
         "Buyer Bo 1000 20 50 14:5")
    want("a canceled return known as canceled", (lua.eval("READ_INBOX[7].houseKind"), lua.eval("READ_INBOX[7].returned")), ("canceled", True))
    want("a return known by its subject, never opened", (lua.eval("READ_INBOX[7].returned"), lua.eval("INBOX[7].read == true")), (True, False))

    # shut: nothing taken, said so
    run("FILL() SAID = {} WC.Mail.Collect()")
    want("a collect with the mailbox shut", lua.eval("SAID[1]"), "Mail: Not here.")

    # Take all: Blizzard's Open All, one command at a time
    run("FILL() FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', %s) WC.Mail.Collect()" % MAIL)
    run("TICK(1)")
    want("the first take: the first mail's money", calls(), "money Auction successful: Dew")
    want("nothing noted before it lands", lua.eval("COLLECTED()"), "")
    run("PENDING_HELD = PENDING PENDING = function() end")  # the server slow: still out
    run("local p = PENDING_HELD PENDING = function() PENDING = p end TICK(1)")
    want("nothing asked while a command is out", calls(), "")
    run("TICK(40)")
    want("every money and attachment but a COD's and a GM's, in the inbox's order", calls(),
         "item Auction won: Tangy:5504 | money stuff | item stuff:9 | item stuff:10")
    want("the house's noted as each landed, the alt's not", lua.eval("COLLECTED()"),
         "seller Dew x5 950 | buyer 5504 x20 nil")
    want("the COD and the GM's mail are left", lua.eval("#INBOX"), 2)
    want("the collect ended", lua.eval("WC.Mail.Taking() == nil"), True)
    want("and said what it took, and what it left and why", lua.eval("SAID[#SAID]"), "Mail: took 5. COD: 1 left to pay. From a GM: 1 to open.")

    run("FILL() table.insert(INBOX, {sender='Alt', subject='stuff', money=100, items={}}) WC.Mail.CollectLetter(WC.Mail.Inbox()[5]) TICK(40)")
    want("one letter only", calls(), "money stuff | item stuff:9 | item stuff:10")
    want("following letter still there", lua.eval("#INBOX"), 5)

    # An identical next envelope and a shorter inbox cannot prove which take landed.
    run("NO_CLOSE_EVENT = true WowCompanionMarketDB.trades = {} INBOX = { "
        "{ sender = 'House', system = true, subject = 'Auction won: Tangy', money = 0, invoice = { kind = 'buyer', name = 'Tangy', count = 20 }, items = { [1] = { id = 5504, n = 20 } } }, "
        "{ sender = 'House', system = true, subject = 'Auction won: Tangy', money = 0, invoice = { kind = 'buyer', name = 'Tangy', count = 20 }, items = { [1] = { id = 5504, n = 20 } } }, "
        "{ sender = 'House', system = true, subject = 'Auction successful: Dew', money = 950, invoice = { kind = 'seller', name = 'Dew', count = 5 } }, "
        "} SAID = {} WC.Mail.Collect() TICK(40) NO_CLOSE_EVENT = false")
    want("no close, no further commands or receipt", (calls(), lua.eval("#INBOX"), lua.eval("COLLECTED()")),
         ("item Auction won: Tangy:5504", 2, ""))
    run("assert(not WC.Mail.CanCollect()); FIRE('CLOSE_INBOX_ITEM', 1); FIRE('MAIL_INBOX_UPDATE')")
    want("late confirmation settles exactly one take", lua.eval("COLLECTED()"), "buyer 5504 x20 nil")
    run("WC.Mail.Collect(); TICK(40)")
    want("remaining identical letter and money", (calls(), lua.eval("#INBOX"), lua.eval("COLLECTED()")),
         ("item Auction won: Tangy:5504 | money Auction successful: Dew", 0,
          "buyer 5504 x20 nil | buyer 5504 x20 nil | seller Dew x5 950"))
    # a commodity sold in parts: a sale mail a part, alike but for their money; each emptied mail goes a
    # frame late, its close coming while the next take is out (Take all said "2 refused", 2026-12-09)
    run("LATE_CLOSE = true WowCompanionMarketDB.trades = {} INBOX = { "
        "{ sender = 'House', system = true, subject = 'Auction successful: Murloc Eye', money = 900, invoice = { kind = 'seller', name = 'Murloc Eye', count = 6 } }, "
        "{ sender = 'House', system = true, subject = 'Auction successful: Murloc Eye', money = 900, invoice = { kind = 'seller', name = 'Murloc Eye', count = 6 } }, "
        "{ sender = 'House', system = true, subject = 'Auction successful: Murloc Eye', money = 2400, invoice = { kind = 'seller', name = 'Murloc Eye', count = 16 } }, "
        "{ sender = 'House', system = true, subject = 'Auction won: Tangy', money = 0, invoice = { kind = 'buyer', name = 'Tangy', count = 20 }, items = { [1] = { id = 5504, n = 20 } } }, "
        "{ sender = 'House', system = true, subject = 'Auction won: Tangy', money = 0, invoice = { kind = 'buyer', name = 'Tangy', count = 20 }, items = { [1] = { id = 5504, n = 20 } } }, "
        "} SAID = {} WC.Mail.Collect() TICK(60) LATE_CLOSE = false")
    want("Take all with each close late: every sale and every item taken", (lua.eval("#INBOX"), lua.eval("SAID[#SAID]")), (0, "Mail: took 5."))
    want("Take all with each close late: each noted once", lua.eval("COLLECTED()"),
         "seller Murloc Eye x6 900 | seller Murloc Eye x6 900 | seller Murloc Eye x16 2400 | buyer 5504 x20 nil | buyer 5504 x20 nil")
    calls()
    # CollectLetter without CLOSE_INBOX_ITEM still stops after its one letter
    run("NO_CLOSE_EVENT = true INBOX = { "
        "{ sender = 'Alt', subject = 'stuff', money = 100, items = {} }, "
        "{ sender = 'Alt', subject = 'stuff', money = 100, items = {} }, "
        "} WC.Mail.CollectLetter(WC.Mail.Inbox()[1]) TICK(40) NO_CLOSE_EVENT = false")
    want("CollectLetter without CLOSE_INBOX_ITEM takes one letter only", (calls(), lua.eval("#INBOX")), ("money stuff", 1))

    run("assert(not WC.Mail.CanCollect()); FIRE('CLOSE_INBOX_ITEM', 1); FIRE('MAIL_INBOX_UPDATE')")

    # a take the game failed (MAIL_FAILED) is never asked again, and never noted
    run("FILL() WowCompanionMarketDB.trades = { ['Tester Realm'] = { { ev = 'bought', id = 9, units = 3, at = 0 } } } "
        "FAILS[9] = true WC.Mail.Collect() TICK(40)")
    out = calls()
    want("a failed attachment asked once", out.count("item stuff:9"), 1)
    want("the rest still taken", "item stuff:10" in out, True)
    want("the failed one not noted", "9 x3" in lua.eval("COLLECTED()"), False)
    # a take the game refuses with no MAIL_FAILED (the mail still holds it): asked once, never noted
    run("FILL() WowCompanionMarketDB.trades = {} SILENT[5504] = true WC.Mail.Collect() TICK(60)")
    out = calls()
    want("a silent refusal asked once, the collect ends", (out.count("Auction won: Tangy:5504"), lua.eval("WC.Mail.Taking() == nil")), (1, True))
    want("a silent refusal not noted", "5504" in lua.eval("COLLECTED()"), False)
    run("assert(not WC.Mail.CanCollect()); FIRE('MAIL_FAILED', 5504); FIRE('MAIL_INBOX_UPDATE')")
    # more mail shown mid-take (the server's next page, after the shown ones) with the same item: the
    # take still lands, read off its own mail
    run("FILL() WowCompanionMarketDB.trades = {} local m = WC.Mail.Inbox()[4] WC.Mail.Take(m, m.items[1]) "
        "INBOX[#INBOX + 1] = { sender = 'House', subject = 'Auction won: Tangy', money = 5, invoice = { kind = 'buyer' }, "
        "items = { [1] = { id = 5504, n = 20 } }, system = true } TICK(5)")
    want("mail shown mid-take leaves the take landed", "buyer 5504 x20" in lua.eval("COLLECTED()"), True)
    calls()
    run("""
        FILL() WowCompanionMarketDB.trades = {}
        local m = WC.Mail.Inbox()[4]
        local doneRes
        WC.Mail.Take(m, m.items[1], function(_, res) doneRes = res end)
        local pending = C_Mail.IsCommandPending
        C_Mail.IsCommandPending = function() return true end
        PENDING = nil
        TICK(8)
        assert(doneRes and doneRes.status == "interrupted" and not WC.Mail.CanCollect())
        -- While the server command is still pending, an inbox update must not clear interrupted prematurely
        FIRE("MAIL_INBOX_UPDATE")
        assert(not WC.Mail.CanCollect() and COLLECTED() == "")
        -- Once no command is pending and the inbox confirms the item did not land, clear the deadlock without recording a collection
        C_Mail.IsCommandPending = pending
        FIRE("MAIL_INBOX_UPDATE")
        assert(WC.Mail.CanCollect() and COLLECTED() == "")

        -- Ghost envelope race (measured live on Penny 2026-12-14): CLOSE_INBOX_ITEM fires while the
        -- emptied envelope still occupies slot 1 (n=2/2, money=0, attached=nil) and only vanishes on
        -- a later MAIL_INBOX_UPDATE (n=1/1). Mail.lua must wait for the ghost removal before taking
        -- the multi-attachment mail behind it so that mail is taken at index 1 without hanging on
        -- "Awaiting inbox confirmation."
        WowCompanionMarketDB.trades = {}
        INBOX = {
            { sender = 'Horde Auction House', system = true, subject = 'Auction won: Big Bear Meat (190)', money = 0,
              invoice = { kind = 'buyer', name = 'Big Bear Meat', count = 20 }, items = { [1] = { id = 3730, n = 20 } } },
            { sender = 'Horde Auction House', system = true, subject = 'Auction won: Big Bear Meat (320)', money = 0,
              invoice = { kind = 'buyer', name = 'Big Bear Meat', count = 40 },
              items = { [1] = { id = 3730, n = 20 }, [2] = { id = 3730, n = 20 } } },
        }
        local origTakeItem = TakeInboxItem
        local ghostMail
        TakeInboxItem = function(i, slot)
            local m = INBOX[i]
            local it = m.items[slot]
            PENDING = function()
                m.items[slot] = nil
                if m.money == 0 and not next(m.items) then
                    -- Real WoW 1.60.1 sequence: CLOSE_INBOX_ITEM + MAIL_INBOX_UPDATE while ghost still sits at i
                    ghostMail = m
                    FIRE("CLOSE_INBOX_ITEM", i)
                    FIRE("MAIL_INBOX_UPDATE")
                else
                    FIRE("MAIL_INBOX_UPDATE")
                end
            end
        end
        SAID = {}
        local batchRes
        WC.Mail.Collect(nil, function(_, res) batchRes = res end)
        TICK(2) -- mail 1 empties, ghost still at index 1 (n=2/2); collector waits rather than taking index 2!
        assert(#INBOX == 2 and WC.Mail.Taking() and WC.Mail.Taking().took == 0,
            "collector must wait for ghost envelope removal before taking next mail")
        -- 100ms later WoW removes the ghost envelope and fires MAIL_INBOX_UPDATE (n=1/1)
        table.remove(INBOX, 1)
        ghostMail = nil
        FIRE("MAIL_INBOX_UPDATE")
        TICK(10) -- mail 2 slots 1 and 2 are taken cleanly at index 1
        assert(#INBOX == 1 and not next(INBOX[1].items), "mail 2 slots must finish while ghost 2 waits")
        table.remove(INBOX, 1)
        FIRE("MAIL_INBOX_UPDATE")
        TICK(3)
        TakeInboxItem = origTakeItem
        assert(#INBOX == 0 and WC.Mail.CanCollect() and batchRes and batchRes.status == "collected",
            "ghost envelope batch must collect cleanly without Awaiting inbox confirmation: " .. tostring(SAID[#SAID]))
        assert(COLLECTED() == "buyer 3730 x20 nil | buyer 3730 x20 nil | buyer 3730 x20 nil",
            "each attachment must be noted once: " .. tostring(COLLECTED()))

        -- Interrupted state must still clear on MAIL_INBOX_UPDATE even when inbox is 0/N (overflow loading)
        -- and when IsCommandPending clears after MAIL_INBOX_UPDATE already arrived.
        FILL() WowCompanionMarketDB.trades = {}
        local m2 = WC.Mail.Inbox()[4]
        local doneRes2
        WC.Mail.Take(m2, m2.items[1], function(_, res) doneRes2 = res end)
        C_Mail.IsCommandPending = function() return true end
        PENDING = nil
        TICK(8)
        assert(doneRes2 and doneRes2.status == "interrupted" and not WC.Mail.CanCollect())
        local origNum = GetInboxNumItems
        GetInboxNumItems = function() return 0, 12 end -- loading() == true so keepReading() returns early!
        FIRE("MAIL_INBOX_UPDATE")
        assert(not WC.Mail.CanCollect(), "still pending command must keep interrupted")
        C_Mail.IsCommandPending = pending
        TICK(1) -- commands:OnUpdate clears interrupted automatically without needing another MAIL_INBOX_UPDATE
        GetInboxNumItems = origNum
        assert(WC.Mail.CanCollect() and COLLECTED() == "",
            "commands:OnUpdate must clear interrupted once pending command ends after MAIL_INBOX_UPDATE")
    """)
    calls()
    # a MAIL_FAILED naming another item is not this take's
    run("FILL() WowCompanionMarketDB.trades = {} local m = WC.Mail.Inbox()[4] WC.Mail.Take(m, m.items[1]) FIRE('MAIL_FAILED', 999) TICK(5)")
    want("a failure naming another item leaves this take landed", "buyer 5504 x20" in lua.eval("COLLECTED()"), True)
    calls()
    # a MAIL_FAILED naming the matching in-flight item while IsCommandPending() is still true
    run("""
        FILL() WowCompanionMarketDB.trades = {}
        local m = WC.Mail.Inbox()[4]
        WC.Mail.Take(m, m.items[1])
        assert(C_Mail.IsCommandPending())
        FIRE('MAIL_FAILED', 5504)
        PENDING = nil
        TICK(5)
    """)
    want("matching-item MAIL_FAILED while pending: not noted", lua.eval("COLLECTED()"), "")
    calls()
    # an earlier envelope closes while a take is out (a < its place): the take's mail is a place up. The
    # mail now at its old place closing is not its receipt; its own close, at its new place, is
    run("""
        FILL() WowCompanionMarketDB.trades = {}
        local m = WC.Mail.Inbox()[4]
        WC.Mail.Take(m, m.items[1])
        PENDING = nil
        table.remove(INBOX, 1)
        FIRE('CLOSE_INBOX_ITEM', 1)
        table.remove(INBOX, 4)
        FIRE('CLOSE_INBOX_ITEM', 4)
        TICK(5)
    """)
    want("an earlier close: the mail at the take's old place closing is not its receipt", lua.eval("COLLECTED()"), "")
    run("FIRE('MAIL_FAILED', 5504); FIRE('MAIL_INBOX_UPDATE')")
    calls()
    run("""
        FILL() WowCompanionMarketDB.trades = {}
        local m = WC.Mail.Inbox()[4]
        WC.Mail.Take(m, m.items[1])
        PENDING = nil
        table.remove(INBOX, 1)
        FIRE('CLOSE_INBOX_ITEM', 1)
        table.remove(INBOX, 3)
        FIRE('CLOSE_INBOX_ITEM', 3)
        TICK(5)
    """)
    want("an earlier close: the take's mail closing at its new place is its receipt", lua.eval("COLLECTED()"), "buyer 5504 x20 nil")
    calls()
    # A purchase does not turn an unrelated player attachment into an auction return.
    run("FILL() WowCompanionMarketDB.trades = { ['Tester Realm'] = { { ev = 'bought', id = 9, units = 3, at = 0 } } } "
        "WC.Mail.Collect() TICK(40)")
    want("unrelated attachment left out of the record", "9 x3" in lua.eval("COLLECTED()"), False)
    run("FILL() WowCompanionMarketDB.trades = {} WC.Mail.Collect(nil, nil, 42) TICK(40)")
    want("explicit errand pickup", "taken 9 x3 nil" in lua.eval("COLLECTED()"), True)

    # what sold, from the player's auctions as the house lists them: a commodity's auction bought in
    # parts is recorded in parts, each part once (one line an auction kept the first part alone: Light
    # Feather 73 of 200, 2026-12-08); a sold row is the units whose money the house still holds
    run("""
        WowCompanionMarketDB.trades = { ['Tester Realm'] = { { ev = 'posted', auction = 77, id = 17056, units = 200, each = 649, at = 0 } } }
        MARKET_OPEN = "Horde"
        UnitGUID = function() return "Player-1" end
        C_AuctionHouse.IsThrottledMessageSystemReady = function() return true end
        for _, f in ipairs(FRAMES) do
            if f.events.AUCTION_HOUSE_SHOW then f.scripts.OnEvent(f, "AUCTION_HOUSE_SHOW") end
        end
        OWNED = {}
        C_AuctionHouse.GetNumOwnedAuctions = function() return #OWNED end
        C_AuctionHouse.HasFullOwnedAuctionResults = function() return true end
        C_AuctionHouse.GetOwnedAuctionInfo = function(i) return OWNED[i] end
        function OWNED_READ(rows)
            OWNED = {}
            for _, r in ipairs(rows) do
                OWNED[#OWNED + 1] = { auctionID = r[1], itemKey = { itemID = r[2] }, quantity = r[3], buyoutAmount = r[4], status = r[5] }
            end
            for _, f in ipairs(FRAMES) do
                if f.events.OWNED_AUCTIONS_UPDATED and f.events.AUCTION_HOUSE_SHOW then f.scripts.OnEvent(f, 'OWNED_AUCTIONS_UPDATED') end
            end
        end
        function SOLD()
            local out = {}
            for _, t in ipairs(WC.Trade.Record()) do
                if t.ev == 'sold' then out[#out + 1] = ('%d:%d:%d'):format(t.auction, t.units, t.total) end
            end
            return table.concat(out, ' ')
        end
    """)
    run("OWNED_READ({ { 77, 17056, 127, 649, 0 }, { 77, 17056, 73, 47377, 1 } })")
    want("a part sold: its units and its price", lua.eval("SOLD()"), "77:73:47377")
    run("OWNED_READ({ { 77, 17056, 127, 649, 0 }, { 77, 17056, 73, 47377, 1 } })")
    want("the same list again: nothing more", lua.eval("SOLD()"), "77:73:47377")
    # The current 40 may overlap the first 73. Neither a smaller listing nor a
    # later cancellation establishes what happened to the missing units.
    run("OWNED_READ({ { 77, 17056, 60, 649, 0 }, { 77, 17056, 40, 25960, 1 } })")
    want("a smaller listing proves no additional sale", lua.eval("SOLD()"), "77:73:47377")
    assert lua.eval("WC.Trade.Gone(77)") is None
    # an auction the record holds no post of: its sold rows alone prove what sold
    run("OWNED_READ({ { 78, 2589, 5, 500, 1 } }) OWNED_READ({ { 78, 2589, 8, 800, 1 } })")
    want("no post: the sold rows' units", lua.eval("SOLD()"), "77:73:47377 78:5:500 78:3:300")
    assert lua.eval("WC.Trade.Gone(77)") == "unlisted" and lua.eval("WC.Trade.Gone(78)") is None
    run("WC.Trade.Note('cancelled', { auction = 77, id = 17056, units = 50, total = 32450, cost = 0 }) "
        "OWNED_READ({ { 77, 17056, 30, 19470, 1 } })")
    want("cancelled: no sale inferred from what came back", lua.eval("SOLD()"), "77:73:47377 78:5:500 78:3:300")
    assert lua.eval("WC.Trade.Gone(77)") == "cancelled"

    run("OWNED_READ({{79,2589,3,101,1}}) OWNED_READ({{79,2589,4,136,1}})")
    assert lua.eval("SOLD()").endswith("79:3:101 79:1:35")
    # a house invoice the game has not given yet is not taken from (taken, its money left no line,
    # 2026-12-08 23:47): said, and taken and noted once it is read
    run("FILL() WowCompanionMarketDB.trades = {} INBOX[1].unloaded = true SAID = {} WC.Mail.Collect() TICK(40)")
    want("an unread invoice: its money not taken", ("money Auction successful: Dew" in calls(), lua.eval("COLLECTED()")),
         (False, "buyer 5504 x20 nil"))
    want("an unread invoice: said", lua.eval("SAID[#SAID]"), "Mail: took 4. COD: 1 left to pay. From a GM: 1 to open. Not collected: 1 invoice still loading.")
    want("an unread invoice: no take of it", lua.eval("select(2, WC.Mail.Take(WC.Mail.Inbox()[1]))"), "Loading")
    run("INBOX[1].unloaded = nil WC.Mail.Collect() TICK(40)")
    want("the invoice read: taken and noted", (calls(), lua.eval("COLLECTED()")),
         ("money Auction successful: Dew", "buyer 5504 x20 nil | seller Dew x5 950"))

    # Both money letters, including the money on a blocked attachment's own envelope.
    run("FILL() FREE = 0 SAID = {} WC.Mail.Collect() TICK(40)")
    want("full bags: all free money", calls(), "money Auction successful: Dew | money stuff")
    want("full bags: what stayed", lua.eval("SAID[#SAID]"), "Mail: took 2. Bags full: 3 attachments left. COD: 1 left to pay. From a GM: 1 to open.")

    for reverse in (False, True):
        run("""
          FILL(); FREE=0
          INBOX={{sender='Alt',subject='item',money=0,items={{id=9,n=1}}},
                 {sender='Alt',subject='coins',money=100,items={}}, INBOX[2], INBOX[3],
                 {sender='Alt',subject='letter',money=0,items={}}}
          if ... then INBOX[1],INBOX[2]=INBOX[2],INBOX[1] end
          WC.Mail.Collect(); TICK(120)
          assert(not WC.Mail.Taking() and not PENDING and MONEY==1100 and #INBOX==4)
          assert(INBOX[1].items[1].id==9 and INBOX[2].cod==500 and INBOX[3].gm and not INBOX[4].read)
        """, reverse)
        want("both orders, only the free money", calls(), "money coins")
        want("partial completion", lua.eval("SAID[#SAID]"), "Mail: took 1. Bags full: 1 attachment left. COD: 1 left to pay. From a GM: 1 to open.")
        run("WC.Mail.Collect(); TICK(120)")
        want("blocked-only job finished without a take", (calls(), lua.eval("WC.Mail.Taking() == nil")), ("", True))
        want("blocked-only completion", lua.eval("SAID[#SAID]"), "Mail: took 0. Bags full: 1 attachment left. COD: 1 left to pay. From a GM: 1 to open.")

    # The first attachment consumes the last slot. The remaining cash is still free.
    run("FILL(); FREE=1; INBOX={INBOX[4], INBOX[5], INBOX[1]}; WC.Mail.Collect(); TICK(); FREE=0; TICK(60)")
    want("bag filled mid-job", calls(), "item Auction won: Tangy:5504 | money stuff | money Auction successful: Dew")
    run("FILL(); FREE=0; WC.Mail.Collect(WC.Mail.House); TICK(60)")
    want("house filter not widened", calls(), "money Auction successful: Dew")
    run("FILL(); FREE=0; WC.Mail.CollectLetter(WC.Mail.Inbox()[5]); TICK(60)")
    want("letter filter not widened", calls(), "money stuff")
    run("FILL(); WC.Mail.CollectLetter(WC.Mail.Inbox()[5]); table.insert(INBOX,5,{sender='Alt',subject='stuff',money=100,"
        "items={{id=999,n=1}}}); FIRE('MAIL_INBOX_UPDATE'); TICK(60)")
    want("new envelope before dispatch", calls(), "")
    run("FILL(); WC.Mail.CollectLetter(WC.Mail.Inbox()[5]); TICK(); table.insert(INBOX,5,{sender='Alt',subject='stuff',"
        "money=0,items={{id=777,n=1}}}); FIRE('MAIL_INBOX_UPDATE'); TICK(60)")
    want("new envelope while awaiting reply", calls(), "money stuff")
    run("FIRE('MAIL_FAILED'); FIRE('MAIL_INBOX_UPDATE')")
    run("FILL(); WC.Mail.Collect(); TICK(); FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo)")
    want("first take before closing", calls(), "money Auction successful: Dew")
    run("FILL(); FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo); TICK(60)")
    want("close and reopen between frames: no old job", (calls(), lua.eval("WC.Mail.Taking() == nil")), ("", True))
    run("FIRE('MAIL_FAILED'); FIRE('MAIL_INBOX_UPDATE')")

    # Unrelated close while a refused take is outstanding is not a sale receipt.
    run("FILL(); WowCompanionMarketDB.trades={}; SILENT[5504]=true; local m=WC.Mail.Inbox()[4]; WC.Mail.CollectLetter(m); "
        "TICK(); table.remove(INBOX,1); FIRE('CLOSE_INBOX_ITEM',1); TICK(40)")
    want("unrelated close", (calls(), lua.eval("COLLECTED()")), ("item Auction won: Tangy:5504", ""))
    run("FIRE('MAIL_FAILED', 5504); FIRE('MAIL_INBOX_UPDATE')")

    run("""
        FILL(); FREE=0; INBOX={INBOX[4]}; local count, check, allowed=GetInboxNumItems,CheckInbox,C_Mail.CanCheckInbox
        local hidden, release, checks=1,NOW+1,0
        GetInboxNumItems=function() return #INBOX,#INBOX+hidden end
        C_Mail.CanCheckInbox=function() return NOW>=release,math.max(0,release-NOW) end
        CheckInbox=function() checks=checks+1; release=NOW+15 end
        WC.Mail.Collect(); TICK(6); assert(checks==1 and WC.Mail.Taking())
        INBOX[2]={sender='Alt',subject='page two',money=100,items={}}; hidden=0; FIRE('MAIL_INBOX_UPDATE'); TICK(100)
        assert(checks==1 and not WC.Mail.Taking())
        hidden=1; WC.Mail.Collect(); TICK(200)
        assert(checks==2 and not WC.Mail.Taking() and SAID[#SAID]:find('1 more not shown',1,true))
        for i=2,100 do INBOX[i]={sender='Alt',subject='letter',money=0,items={}} end
        WC.Mail.Collect(); TICK(40); assert(checks==2 and not WC.Mail.Taking())
        GetInboxNumItems,CheckInbox,C_Mail.CanCheckInbox=count,check,allowed
    """)
    want("overflow: collect newly revealed money without retrying blocked contents", calls(), "money page two")

    # auction collection: the house's alone
    run("FILL() WowCompanionMarketDB.trades = {} WC.Mail.Collect(WC.Mail.House) TICK(40)")
    want("auction collection takes the house's mail alone", calls(), "money Auction successful: Dew | item Auction won: Tangy:5504")
    # auction collection with COD and GM envelopes BEFORE a free-money house envelope when FREE == 0
    run("FILL() FREE = 0 INBOX = { INBOX[2], INBOX[3], INBOX[1], INBOX[4], INBOX[5] } WC.Mail.Collect(WC.Mail.House) TICK(40)")
    want("auction collection with COD/GM before house money and full bags", calls(), "money Auction successful: Dew")
    # auction collection with FAILS and SILENT item refusals
    run("FILL() WowCompanionMarketDB.trades = {} FAILS[5504] = true WC.Mail.Collect(WC.Mail.House) TICK(40)")
    out = calls()
    want("auction collection with FAILS refusal: asked once, house money still taken", (out.count("item Auction won: Tangy:5504"), "money Auction successful: Dew" in out), (1, True))
    want("auction collection with FAILS refusal: refused item not noted", "5504" in lua.eval("COLLECTED()"), False)
    run("FILL() WowCompanionMarketDB.trades = {} SILENT[5504] = true WC.Mail.Collect(WC.Mail.House) TICK(60)")
    out = calls()
    want("auction collection with SILENT refusal: asked once, job ends", (out.count("item Auction won: Tangy:5504"), lua.eval("WC.Mail.Taking() == nil")), (1, True))
    want("auction collection with SILENT refusal: refused item not noted", "5504" in lua.eval("COLLECTED()"), False)
    run("FIRE('MAIL_FAILED', 5504); FIRE('MAIL_INBOX_UPDATE')")
    # an outbid's refund is the house's to collect (a bid's gold back, no invoice in it), noted as it lands
    run("FILL() WowCompanionMarketDB.trades = {} table.insert(INBOX, { sender = 'House', system = true, subject = 'Outbid on Tangy', money = 250 }) "
        "WC.Mail.Collect(WC.Mail.House) TICK(40)")
    want("an outbid's refund is taken with the house's mail", calls().split(" | ")[-1], "money Outbid on Tangy")
    want("and noted: outbid, its gold", lua.eval("COLLECTED()").split(" | ")[-1], "outbid nil xnil 250")

    # one take: a COD attachment, taken inside the press that asks, paid by it
    run("FILL() ONE = 'unanswered' local inbox = WC.Mail.Inbox() "
        "TOOK = { WC.Mail.Take(inbox[2], inbox[2].items[1], function(why) ONE = why or 'landed' end) }")
    want("a COD attachment taken at its press", (calls(), lua.eval("TOOK[1]")), ("item COD:7", True))
    want("a second press while it is out: busy", lua.eval("select(2, WC.Mail.Take(WC.Mail.Inbox()[1], nil))"), "Busy")
    run("TICK(5)")
    want("its COD paid", lua.eval("MONEY"), 500)
    want("its answer: landed, the take over", (lua.eval("ONE"), lua.eval("WC.Mail.Taking() == nil")), ("landed", True))
    # a take the game failed says so to its press, never in chat
    run("FILL() SAID = {} ONE = nil FAILS[9] = true local m = WC.Mail.Inbox()[5] "
        "WC.Mail.Take(m, m.items[1], function(why) ONE = why or 'landed' end) TICK(5)")
    want("a failed take answers its press", lua.eval("ONE"), "Failed")
    want("and says nothing in chat", lua.eval("#SAID"), 0)
    # a press while Take all runs: busy
    run("FILL() WC.Mail.Collect()")
    want("a take while Take all runs: busy", lua.eval("select(2, WC.Mail.Take(WC.Mail.Inbox()[5], nil))"), "Busy")
    run("TICK(40)")
    calls()

    # return and delete: a mail moved from its place, and a command out
    run("FILL() INBOX_READ = WC.Mail.Inbox()")
    want("delete the house's sold mail", lua.eval("WC.Mail.Delete(INBOX_READ[1])"), True)
    want("delete called on it", calls(), "delete Auction successful: Dew")
    run("table.remove(INBOX, 1)")
    want("a mail no longer at its place", lua.eval("select(2, WC.Mail.Return(INBOX_READ[5]))"), "Changed")
    run("INBOX_READ = WC.Mail.Inbox() PENDING = function() end")
    want("a command out: busy", lua.eval("select(2, WC.Mail.Return(INBOX_READ[4]))"), "Busy")
    run("PENDING = nil")
    want("return once it is done", lua.eval("WC.Mail.Return(INBOX_READ[4])"), True)
    want("return called on it", calls(), "return stuff")


    # Send binds the exact reviewed draft and attachments.
    run("FILL() SENDSLOTS = {} STACKS = { { itemID = 4304, stackCount = 20 }, { itemID = 4304, stackCount = 5 }, "
        "{ itemID = 4304, stackCount = 20 }, { itemID = 4291, stackCount = 3, isBound = true }, { itemID = 2318, stackCount = 10 } }")
    run("WC.Mail.Compose('Bank Alt', { [4304] = 40, [4291] = 10, [2318] = 10 }, 0, { [4304] = 20 })")
    want("short order or bound stock leaves every slot empty", lua.eval("#WC.Mail.Attached()"), 0)
    run("WC.Mail.Compose('Bank Alt', { [4304] = 25, [2318] = 10 }, 0, { [4304] = 20 })")
    want("preparing the exact order leaves the reserve", lua.eval(
        "(function() local t = {} for i = 1, 12 do local x = SENDSLOTS[i] if x then t[#t + 1] = x.itemID .. 'x' .. x.stackCount end end table.sort(t) return table.concat(t, ',') end)()"),
         "2318x10,4304x20,4304x5")
    want("preparing an order names the receiver and opens Send", (lua.eval("WC.Mail.draft.to"), lua.eval("SENT[#SENT]")), ("Bank Alt", "MAIL_COMPOSE"))
    want("the attached as the page reads them", lua.eval("#WC.Mail.Attached()"), 3)
    run("WC.Mail.draft.money = 500 WC.Mail.draft.cod = true MONEY = 1000")
    first = lua.eval("(function() local x = SENDSLOTS[1] return ('item %d (%d)'):format(x.itemID, x.stackCount) end)()")
    run("local _, _, review = WC.Mail.CanSend(); WC.Mail.draft.money = 501; "
        "assert(select(2, WC.Mail.Send(review)) == 'Draft changed' and not SENT_ARGS); WC.Mail.draft.money = 500")
    want("a send: a press, sent once", lua.eval("SEND_REVIEWED()"), True)
    want("its subject the first item's, as Blizzard's; the COD set, no money", lua.eval("SENT_ARGS"), "Bank Alt|%s||0|500" % first)
    want("a second press while it is out", lua.eval("select(2, SEND_REVIEWED())"), "Busy")
    run("PENDING = nil FIRE('MAIL_SEND_SUCCESS')")
    want("sent: the bus says what went", lua.eval("BUSHEARD.sent and (BUSHEARD.sent.to .. ' ' .. BUSHEARD.sent.cod .. ' ' .. BUSHEARD.sent.items[4304])"), "Bank Alt 500 25")
    want("and the draft is cleared but its receiver", (lua.eval("WC.Mail.draft.to"), lua.eval("WC.Mail.draft.money")), ("Bank Alt", 0))
    run("SENDSLOTS = { [1] = { itemID = 2318, stackCount = 10 } } WC.Mail.draft.money = 200 SEND_REVIEWED() PENDING = nil FIRE('MAIL_FAILED')")
    want("money sent as money", lua.eval("SENT_ARGS"), "Bank Alt|item 2318 (10)||200|0")
    want("a refused send says so", (lua.eval("WC.Mail.Sending().state"), lua.eval("WC.Mail.Sending().why")), ("failed", "Failed"))
    run("WC.Mail.draft.money = 0 MONEY = 10")
    want("short of postage", lua.eval("select(2, SEND_REVIEWED())"), "Gold")
    run("MONEY = 1000 WC.Mail.draft.to = ''")
    want("no receiver", lua.eval("select(2, SEND_REVIEWED())"), "No name")
    # a slot clicked as Blizzard's: the item held goes in, on a filled slot swaps, with nothing held comes out
    run("SENDSLOTS = {} CURSOR = { itemID = 2318, stackCount = 10 }")
    want("held, on an empty slot: attached", (lua.eval("WC.Mail.Click(4)"), lua.eval("WC.Mail.Attached()[1].slot"), lua.eval("CURSOR == nil")),
         (True, 4, True))
    run("CURSOR = { itemID = 4304, stackCount = 5 } WC.Mail.Click(4)")
    want("held, on a filled slot: swapped", (lua.eval("WC.Mail.Attached()[1].id"), lua.eval("CURSOR and CURSOR.itemID")), (4304, 2318))
    run("CURSOR = nil WC.Mail.Click(4)")
    want("nothing held: taken onto the cursor", (lua.eval("#WC.Mail.Attached()"), lua.eval("CURSOR and CURSOR.itemID")), (0, 4304))
    run("CURSOR = nil")
    # the last send cancelled in Blizzard's secure transfer dialog: not stuck "Sending"
    run("SENDSLOTS = {} WC.Mail.draft.to = 'Bank Alt' WC.Mail.draft.subject = 'gold' WC.Mail.draft.money = 300 "
        "WC.Mail.draft.cod = false MONEY = 1000 SEND_REVIEWED() PENDING = nil FIRE('SECURE_TRANSFER_CANCEL')")
    want("a cancelled transfer ends the send", (lua.eval("WC.Mail.Sending().state"), lua.eval("WC.Mail.Sending().why")), ("failed", "Cancelled"))
    want("and the next press sends again", lua.eval("SEND_REVIEWED()"), True)
    run("PENDING = nil FIRE('MAIL_SEND_SUCCESS')")
    # a take or a collect while a send is out: busy (a MAIL_FAILED then is the send's alone)
    run("FILL() WC.Mail.draft.to = 'Bank Alt' WC.Mail.draft.subject = 'x' SEND_REVIEWED() PENDING = nil")
    want("a take while a send is out: busy", lua.eval("select(2, WC.Mail.Take(WC.Mail.Inbox()[1], nil))"), "Busy")
    run("FIRE('MAIL_SEND_SUCCESS')")
    # a COD over Blizzard's most
    run("SENDSLOTS = { [1] = { itemID = 2318, stackCount = 10 } } WC.Mail.draft.to = 'Bank Alt' WC.Mail.draft.cod = true "
        "WC.Mail.draft.money = 10001 * 10000")
    want("a COD over 10,000 gold", lua.eval("select(2, SEND_REVIEWED())"), "COD too high")
    # preparing an order: a fresh mail (an abandoned draft's money or COD never carried into it), its slots each once
    run("SENDSLOTS = {} STACKS = { { itemID = 4304, stackCount = 20 }, { itemID = 4304, stackCount = 20 } } "
        "WC.Mail.draft.money, WC.Mail.draft.cod = 900, true WC.Mail.Compose('Bank Alt', { [4304] = 40 }, 0)")
    want("preparing an order starts a fresh mail", (lua.eval("WC.Mail.draft.money"), lua.eval("WC.Mail.draft.cod")), (0, False))
    want("each stack into its own slot", lua.eval("#WC.Mail.Attached()"), 2)
    # A refused attachment leaves the draft and held item for manual review.
    run("SENDSLOTS = {} SAID = {} SENT = {} STACKS = { { itemID = 4304, stackCount = 20 }, { itemID = 4304, stackCount = 5, refuse = true } } "
        "WC.Mail.draft.to, WC.Mail.draft.money = 'Someone Else', 700 WC.Mail.Compose('Bank Alt', { [4304] = 25 }, 0)")
    want("no new draft after partial attachment",
         (lua.eval("WC.Mail.draft.to"), lua.eval("WC.Mail.draft.money"), lua.eval("#WC.Mail.Attached()"), lua.eval("CURSOR.stackCount"), lua.eval("SAID[#SAID]")),
         ("Someone Else", 700, 1, 5, "Mail: attachment refused. Review the draft."))
    run("CURSOR = nil")
    run("SAID = {} SENDSLOTS = {} STACKS = {} WC.Mail.Compose('Bank Alt', { [4304] = 40 }, 0)")
    want("nothing left to send says so", lua.eval("SAID[#SAID]"), "Mail: need 40 of item 4304 after reserves.")
    run("SENDSLOTS = {} STACKS = { {itemID=4304, stackCount=20} } WC.Mail.Compose('Bank Alt',{[4304]=8},70,nil,42)")
    want("only the outstanding units and money staged", (lua.eval("SENDSLOTS[1].stackCount"), lua.eval("WC.Mail.draft.money")), (8, 70))
    run("WC.Mail.Compose('Another Alt', {}, 10)")
    want("an attached envelope keeps its recipient", lua.eval("WC.Mail.draft.to"), "Bank Alt")
    run("SEND_REVIEWED() PENDING=nil FIRE('MAIL_SEND_SUCCESS')")
    want("receipt names the preparing errand", lua.eval("BUSHEARD.sent.by"), 42)
    run("SENDSLOTS={} WC.Mail.Compose('Bank Alt',{},50)")
    want("money alone ready for review", lua.eval("WC.Mail.CanSend()")[0], True)
    # Closing starts a fresh draft.
    run("WC.Mail.draft.money = 50 FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo)")
    want("the mailbox closing clears the draft", (lua.eval("WC.Mail.draft.money"), lua.eval("WC.Mail.draft.to")), (0, ""))
    run("FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo)")
    # A send out as the mailbox closes is answered until it opens again, then ends unknown; an answer
    # heard after names no send of ours and is never credited.
    run("SENDSLOTS = {} WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.money, WC.Mail.draft.cod = 'Bank Alt', 'late', 30, false "
        "MONEY = 1000 BUSHEARD.sent = nil SEND_REVIEWED() PENDING = nil "
        "FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo) FIRE('MAIL_SEND_SUCCESS')")
    want("an answer while the mailbox is shut is the send's", (lua.eval("WC.Mail.Sending().state"), lua.eval("BUSHEARD.sent and BUSHEARD.sent.money")), ("sent", 30))
    run("FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo) "
        "SENDSLOTS = {} WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.money = 'Bank Alt', 'lost', 40 BUSHEARD.sent = nil SEND_REVIEWED() PENDING = nil "
        "FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo) "
        "FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW', Enum.PlayerInteractionType.MailInfo)")
    want("unanswered as the mailbox opens again: unknown", (lua.eval("WC.Mail.Sending().state"), lua.eval("WC.Mail.Sending().why")), ("unknown", "Delivery unknown"))
    run("WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.money = 'Bank Alt', 'next', 10")
    want("and nothing waits on it", lua.eval("(function(...) local t = {} for _, q in ipairs({ ... }) do local ok, why = q() t[#t + 1] = ok and 'yes' or why end "
         "return table.concat(t, ' ') end)(WC.Mail.CanSend, WC.Mail.CanClick, WC.Mail.CanCompose)"), "yes yes yes")
    run("FIRE('MAIL_SEND_SUCCESS')")
    want("an answer heard after is never credited", (lua.eval("WC.Mail.Sending().state"), lua.eval("BUSHEARD.sent")), ("unknown", None))
    run("WC.Mail.Composing(true)")
    want("composing: a bag item used goes into the mail", lua.eval("SHOWING"), True)
    calls()
    # the mailbox closing ends a collect
    run("FILL() WowCompanionMarketDB.trades = {} WC.Mail.Collect() TICK(1) FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', %s) TICK(2)" % MAIL)
    want("the mailbox closing ends a collect, a take not read back not counted nor noted",
         (lua.eval("SAID[#SAID]"), lua.eval("COLLECTED()")), ("Mail: took 0. The mailbox closed.", ""))

    run("FIRE('MAIL_FAILED'); FIRE('MAIL_INBOX_UPDATE')")
    # The questions and the presses agree (each press asks its question first): in every refusing
    # state the question says no, in the word the page shows, and the press then sends the game
    # nothing; with nothing refusing, each question says yes.
    lua.execute(AGREE)
    states = [
        ("the mailbox shut", "FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo)",
         dict(collect="Not here", money="Not here", item="Not here", act="Not here", send="Not here", slot="Not here")),
        ("a command the game has not finished", "PENDING = function() end",
         dict(money="Busy", item="Busy", act="Busy", send="Busy", slot="Busy")),
        ("a collect running", "WC.Mail.Collect() CALLS = {}",
         dict(collect="Busy", money="Busy", item="Busy", act="Busy", send="Busy", slot="Busy")),
        ("a send out", "SEND_ONE() PENDING = nil",
         dict(collect="Busy", money="Busy", item="Busy", act="Busy", send="Busy", slot="Busy")),
        ("the bags full", "FREE = 0", dict(item="Bags full")),
        ("a COD past the gold", "INBOX[5].cod, MONEY = 5000, 100 READ = WC.Mail.Inbox()", dict(item="Gold")),
        ("the mail no longer at its place", "table.remove(INBOX, 1)", dict(money="Changed", item="Changed", act="Changed")),
        ("no receiver", "WC.Mail.draft.to = ''", dict(send="No name")),
        ("postage past the gold", "MONEY = 10", dict(send="Gold")),
    ]
    presses = ("collect", "money", "item", "act", "send", "slot")
    lua.execute("AGREE_SET()")
    for press in presses:
        want("nothing refusing: the question for %s" % press, lua.eval("ASK('%s')" % press), "yes")
    for name, plant, refused in states:
        lua.execute("AGREE_SET() " + plant)
        for press in presses:
            asked = lua.eval("ASK('%s')" % press)
            if press in refused:
                want("%s: the question for %s" % (name, press), asked, refused[press])
            else:
                want("%s: the question for %s" % (name, press), asked, "yes")
            if asked != "yes":
                want("%s: the press %s the question refused sent" % (name, press), lua.eval("PRESS('%s')" % press), "")
        lua.execute("AGREE_END()")

    if problems:
        for p in problems:
            print("FAIL " + p)
        sys.exit(1)
    print("mailbox: open from the mail interaction's show to its hide; Take all as Blizzard's Open All; sending; "
          "the house's noted as it lands; return and delete only for the mail at its place")


if __name__ == "__main__":
    main()
