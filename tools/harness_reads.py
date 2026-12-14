"""Shared fake C_AuctionHouse harness for ReadModel.lua tests."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "ReadModel.lua"), encoding="utf-8").read()

FAKE = r"""
local S = { calls = {}, ended = {}, sent = {}, violations = {} }
local m
local house, ready = "Horde", true
local now, timers = 1000, {}
local db = {}
-- the house's answers as the test sets them: commodity[id] = { rows = { {unitPrice, quantity} }, full };
-- items[id] = { rows = { {buyout, suffix} }, full }: the buy search answers the rows of its key's suffix
-- (the bare key's: those with none)
local commodity, items, browse = {}, {}, { rows = {}, full = true }
local ah = {}
local function query(name, ...)
	S.calls[#S.calls + 1] = { name = name, args = { ... } }
	if not house then S.violations[#S.violations + 1] = name .. " with the house closed" end
	if not ready then S.violations[#S.violations + 1] = name .. " while the throttle was not ready" end
	ready = false
end
function ah.IsThrottledMessageSystemReady() return ready end
-- the game's key for an item holds the item's own level once its data is loaded (LEVELS), 0 before
LEVELS, HELD_DATA = {}, {}
function ah.MakeItemKey(id) return { itemID = id, itemLevel = HELD_DATA[id] ~= false and LEVELS[id] or 0 } end
function S_release(id) local fn = HELD_DATA[id] HELD_DATA[id] = nil fn() end
-- 11970 (a ring) is equipment
function ah.GetItemKeyInfo(key) return { isCommodity = commodity[key.itemID] ~= nil, isEquipment = key.itemID == 11970 or key.itemID == 11971 } end
S.cached = {}
local as = WC.ReadModel.As
function ah.HasSearchResults(key) return S.cached[as(key)] == true end
local asked -- the key of the last item search
function ah.RefreshCommoditySearchResults(id) query("RefreshCommoditySearchResults", id) end
function ah.RefreshItemSearchResults(key) asked = key query("RefreshItemSearchResults", as(key)) end
function ah.SendSearchQuery(key, sorts, separate) asked = key ASKED_LEVEL = key.itemLevel query("SendSearchQuery", key.itemID) end
local function answered(key)
	local out = {}
	local suffix = (asked and asked.itemID == key.itemID and asked.itemSuffix) or 0
	for _, r in ipairs((items[key.itemID] or { rows = {} }).rows) do if (r[2] or 0) == suffix then out[#out + 1] = r end end
	return out
end
function ah.SendBrowseQuery(q) S.browseSent = q query("SendBrowseQuery", q.searchString) end
function ah.RequestMoreCommoditySearchResults(id) query("RequestMoreCommoditySearchResults", id) end
function ah.RequestMoreItemSearchResults(key)
	local it = items[key.itemID]
	if it and it.batches then it.batches = it.batches - 1 end
	query("RequestMoreItemSearchResults", key.itemID)
end
function ah.RequestMoreBrowseResults() query("RequestMoreBrowseResults") end
function ah.GetCommoditySearchResultsQuantity(id) local c = commodity[id] or { rows = {} } local n = 0 for _, r in ipairs(c.rows) do n = n + r[2] end return n end
function ah.GetNumCommoditySearchResults(id) return #((commodity[id] or { rows = {} }).rows) end
function ah.GetCommoditySearchResultInfo(id, i) local r = commodity[id].rows[i] return { unitPrice = r[1], quantity = r[2], numOwnerItems = r[3] or 0, containsOwnerItem = (r[3] or 0) > 0 } end
function ah.HasFullCommoditySearchResults(id) return (commodity[id] or {}).full ~= false end
function ah.GetItemSearchResultsQuantity(key) return #answered(key) end
function ah.GetNumItemSearchResults(key) return #answered(key) end
function ah.GetItemSearchResultInfo(key, i)
	local r = answered(key)[i]
	-- { buyout, suffix, minBid, bid }: a buyout of 0 an auction with none (bid only), as the game's nil
	return { buyoutAmount = r[1] ~= 0 and r[1] or nil, quantity = 1, auctionID = i, minBid = r[3], bidAmount = r[4],
		itemLink = r[2] and ("item:%d:suffix%d"):format(key.itemID, r[2]) or ("item:%d"):format(key.itemID) }
end
-- a listing of several batches: items[id].batches more ADDED answers before it is whole
function ah.HasFullItemSearchResults(key)
	local it = items[key.itemID] or {}
	if it.batches and it.batches > 0 then return false end
	return it.full ~= false
end
function S.batches(id, n) items[id].batches = n end
function ah.GetBrowseResults()
	local out = {}
	-- { itemID, quantity, minPrice, suffix }: a row an item key, a version its own
	for i, r in ipairs(browse.rows) do out[i] = { itemKey = { itemID = r[1], itemLevel = 0, itemSuffix = r[4] or 0 }, totalQuantity = r[2], minPrice = r[3] } end
	return out
end
function ah.HasFullBrowseResults() return browse.full end
-- the player's bids as the house lists them: { auctionID, itemID, bid, bidder }; the IDs each query gave
local bidList = {}
function ah.QueryBids(sorts, ids) S.bidIDs = ids query("QueryBids") end
function ah.QueryOwnedAuctions() query("QueryOwnedAuctions") end
function S.owned() m.Owned() end
function ah.GetNumBids() return #bidList end
function ah.HasFullBidResults() return bidList.partial ~= true end
function ah.GetBidInfo(i)
	local r = bidList[i]
	return { auctionID = r[1], itemKey = { itemID = r[2] }, bidAmount = r[3], bidder = r[4], minBid = r[3] + 5, timeLeft = 2 }
end
function S.bidList(rows) bidList = rows end
function S.bids(ids)
	S.bidsEnded = S.bidsEnded or {}
	m.Bids(ids, function(why) S.bidsEnded[#S.bidsEnded + 1] = why or "in" end)
end
function S.bidsRead(h) return m.BidsRead(h) end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function date() return "12-05 20:00:00" end

m = WC.ReadModel.New({
	ah = ah, order = { Price = 0, Name = 1 },
	house = function() return house end,
	home = function() return "Horde" end,
	looks = function(h) db[h] = db[h] or {} return db[h] end,
	now = function() return now end, clock = function() return now end,
	after = function(s, fn) timers[#timers + 1] = { at = now + s, fn = fn } end,
	name = function(id) return "item " .. id end, coins = function(c) return c .. "c" end,
	-- its plain name: the ring's; any other item's not sent yet
	plainName = function(id) return id == 11970 and "Spinel Ring" or nil end,
	loaded = function(id, fn) if HELD_DATA and HELD_DATA[id] == false then HELD_DATA[id] = fn else fn() end end,
	send = function(msg) S.sent[#S.sent + 1] = msg end,
	fail = function(err) error(err) end,
	bids = function(h) db.bids = db.bids or {} db.bids[h] = db.bids[h] or {} return db.bids[h] end,
	me = function() return "Player-1" end,
})
S.m, S.ah = m, ah
function S.set(k, v)
	if k == "house" then house = v elseif k == "ready" then ready = v end
end
function S.ready() return ready end
function S.commodity(id, rows, full) commodity[id] = { rows = rows, full = full } end
function S.listings(id, rows, full) items[id] = { rows = rows, full = full } end
function S.browse(rows, full) browse = { rows = rows, full = full } end
-- time passes: every timer due runs, in order
function S.tick(dt)
	local to = now + dt
	while true do
		local first, at
		for i, t in ipairs(timers) do if t.at <= to and (not at or t.at < at) then first, at = i, t.at end end
		if not first then break end
		local t = table.remove(timers, first)
		now = t.at
		t.fn()
	end
	now = to
end
-- the house's events, the throttle ready again with its answer, as the game's
function S.answer(event, a)
	ready = true
	m.Event("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
	m.Event(event, a)
end
function S.event(e, a) m.Event(e, a) end
function S.look(id, suffix)
	local n = #S.ended + 1
	S.ended[n] = { id = id, times = 0 }
	m.Look(id, function(text, l) S.ended[n].times = S.ended[n].times + 1 S.ended[n].text = text S.ended[n].look = l end,
		suffix and { itemID = id, itemLevel = 0, itemSuffix = suffix } or nil)
	return n
end
function S.read(ids, fn) m.Read(ids, fn) end
function S.out() local o, waiting = m.Out() return o, waiting end
function S.lastQuery() local c = S.calls[#S.calls] return c and c.name, c and c.args[1] end
function S.store(h) return db[h] or {} end
return S
"""


def fresh_world():
    lua = luagame.runtime()
    lua.execute("WC = { }")
    lua.execute(MODEL)
    return lua, lua.execute(FAKE)


POST_MODEL = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "PostModel.lua"), encoding="utf-8").read()

POST_GAME = r"""
local calls, record, said, sent = {}, {}, {}, {}
local house, ready, status, available, money, fresh = true, true, 2, 300, 1e9, true
local busy, looking = false, false
local STATUS = { Unknown = 0, Item = 1, Commodity = 2 }
local ah = {}
local function log(name, ...) calls[#calls + 1] = { name = name, args = { ... } } end
local needs = false
function ah.IsSellItemValid() return true end
function ah.GetItemCommodityStatus() return status end
function ah.GetItemKeyFromItem() return {} end
function ah.GetItemKeyInfo() log("GetItemKeyInfo") end
function ah.GetAvailablePostCount() return available end
function ah.SupportsCopperValues() return true end
function ah.CalculateCommodityDeposit(id, length, units) return 3 * units * length end
function ah.CalculateItemDeposit(loc, length, units) return 5 * units * length end
function ah.IsThrottledMessageSystemReady() return ready end
function ah.PostCommodity(...) log("PostCommodity", ...) return needs end
function ah.PostItem(...) log("PostItem", ...) return needs end
function ah.ConfirmPostCommodity(...) log("ConfirmPostCommodity", ...) end
function ah.ConfirmPostItem(...) log("ConfirmPostItem", ...) end
local now = 1000
local by, guid = nil, "copy1"
PLAYERS = true
local m = WC.PostModel.New({
	players = function() return PLAYERS end,
	trade = TRADE,
	ah = ah, status = STATUS,
	open = function() return house end,
	busy = function() return busy end,
	looking = function() return looking end,
	find = function(item) if item == 2672 or item == "[Wing]" then return { slot = 1 }, { itemID = 2672, hyperlink = "|cff[Wing]|r", stackCount = available }, guid end end,
	gold = function() return money end,
	coins = function(c) return c .. "c" end,
	now = function() return now end,
	note = function(ev, t) t.ev = ev t.at = now record[#record + 1] = t return t end,
	serial = function() return #record + 1 end,
	-- the item's own look, by its place in the bags (Sell reads the same): where it was asked for kept
	fresh = function(id, loc)
		FRESH_AT = loc
		if fresh then return { full = true, at = now, rows = { { each = 69, units = 40 }, { each = 80, units = 5, mine = true } } } end
	end,
	look = function(id, fn, loc) LOOK_AT = loc log("look", id) end,
	say = function(text) said[#said + 1] = text end,
	send = function(msg, ...) sent[#sent + 1] = { msg, ... } end,
	owned = function() log("owned") end,
	lengths = function() return { "2 h", "8 h", "24 h" } end,
	warning = function() return "Maintenance soon." end,
	error = function() return "Posting failed." end,
})
local S = {}
function S.set(k, v)
	if k == "guid" then guid = v elseif k == "house" then house = v elseif k == "ready" then ready = v elseif k == "status" then status = v
	elseif k == "available" then available = v elseif k == "money" then money = v elseif k == "fresh" then fresh = v
	elseif k == "needs" then needs = v elseif k == "by" then by = v
	elseif k == "busy" then busy = v elseif k == "looking" then looking = v end
end
function S.tick(dt) now = now + dt end
S.m, S.calls, S.record, S.said, S.sent = m, calls, record, said, sent
function S.press(item, units, each, length, quiet, bid) m.Press(item, units, each, length, quiet, bid, by) end
function S.can(item, units, each, length, bid) local ok, why = m.Can(item, units, each, length, bid) return ok, why end
function S.event(e, a, b) return m.Event(e, a, b) end
function S.outstanding() return m.post and m.post.state or nil end
return S
"""


def post_world(lua=None):
    if lua is None:
        lua = luagame.runtime()
        lua.execute("WC = {}")
    lua.execute(POST_MODEL)
    return lua, lua.execute(POST_GAME)


PURCHASE_MODEL = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "PurchaseModel.lua"), encoding="utf-8").read()

PURCHASE_GAME = r"""
WC = {}
CALLS, RECORD, SAID, FAILED = {}, {}, {}, {}
function ANSWER(rows)
	local done = SEARCHED
	SEARCHED = nil
	if done then done(rows or { { auctionID = 77, each = 900, units = 1, mine = false } }) end
end
GOLD, CLOCK, HELD, COMMODITY, OPEN, BY = 100000, 0, 10, true, true, nil
local function log(name, a, total)
	local b = M and M.Pending()
	CALLS[#CALLS + 1] = {
		name = name,
		a = a,
		total = total ~= nil and total or (b and b.total),
		gold = GOLD,
		ready = READY,
		open = OPEN,
	}
end
local ah = {}
function ah.MakeItemKey(id) return { itemID = id } end
function ah.GetItemKeyInfo(key) if not UNKNOWN then return { isCommodity = COMMODITY } end end
function ah.StartCommoditiesPurchase(id, n) log("Start", id) end
function ah.ConfirmCommoditiesPurchase(id, n) log("Confirm", id) end
function ah.CancelCommoditiesPurchase() log("Cancel") end
function ah.PlaceBid(auction, total) log("Bid", auction, total) BID_SUMS[#BID_SUMS + 1] = total end
BID_SUMS, READY = {}, true
function ah.IsThrottledMessageSystemReady() return READY end
function ah.GetQuoteDurationRemaining() return HELD end
G = {
	stale = function(id) end,
	ah = ah, clock = function() return CLOCK end, gold = function() return GOLD end, open = function() return OPEN end,
	by = function() local b = BY BY = nil return b end,
	busy = function() return BUSY end,
	name = function(id) return "item" .. id end, coins = function(c) return tostring(math.floor(c)) .. "c" end,
	note = function(ev, t) t.ev = ev RECORD[#RECORD + 1] = t return t end,
	say = function(text) SAID[#SAID + 1] = text end,
	send = function(msg, by, why) if msg == "AH_PRESS_FAILED" then FAILED[#FAILED + 1] = { by = by, why = why } end end,
	-- an item's listings, every version's: the search's answer given by ANSWER(rows) (rows as the reads
	-- read them: { each, units, mine, auctionID, link }), else one at 900
	search = function(id, done) log("Search", id) SEARCHED = done end,
	after = function(s, fn) AFTER = fn end,
}
"""

PURCHASE_DRIVER = PURCHASE_MODEL + r"""
M = WC.PurchaseModel.New(G)
"""


def scan_world(**kwargs):
    lua = luagame.ui(**kwargs)
    lua.execute(r"""
local any = setmetatable({}, { __index = function() return function() end end })
CLOCK, NOW = 0, 1800000000
debugprofilestop = function() CLOCK = CLOCK + 0.5 return CLOCK end
time = function() return NOW end
WC = { Saved = function() end, House = { Here = function() return "Horde" end, Cut = function() return 0.05 end },
	Say = function() end, Send = function() end, Style = any, Stats = { Middle = function() return nil end },
	Trade = { Mine = function() return {}, {} end }, Provide = function(_, _, t) PRICE = t end,
	-- Core's item ask (ItemNames.lua): every item's data on its way
	ItemAsk = function() return true end,
	-- every scan here is the player's press
	Pressing = function() return true end }
WowCompanionMarketDB = {}
TIMERS = {}
C_Timer = { After = function(s, fn) if s > 1 then TIMEOUT = fn else TIMERS[#TIMERS + 1] = fn end end }
function InCombatLockdown() return false end
function UnitName() return "Tester" end
C_Map = { GetBestMapForUnit = function() return nil end }
Enum = { ItemClass = { Weapon = 2, Armor = 4 } }
-- items over 400 are armour, each listing a version (its link's bonus)
C_Item = { GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, id > 400 and 4 or 7 end, RequestLoadItemDataByID = function() end }
function LINK(id, bonus) return "item:" .. table.concat({ id, "", "", "", "", "", "", "", "", "", "", "", "1", bonus }, ":") end
UnitFactionGroup = function() return "Horde" end
LIST = {}
C_AuctionHouse = setmetatable({
	ReplicateItems = function() end,
	GetNumReplicateItems = function() return #LIST end,
	GetTimeLeftBandInfo = function(band) return band * 1800 end,
	GetReplicateItemTimeLeft = function() return 3 end,
	-- a listing's link: gear whose data the game has not sent (r[5]: asks left) has none until then
	GetReplicateItemLink = function(i)
		local r = LIST[i + 1]
		if r[5] and r[5] > 0 then r[5] = r[5] - 1 return nil end
		return r[4] and LINK(r[1], r[4]) or nil
	end,
	GetReplicateItemInfo = function(i)
		local r = LIST[i + 1]
		return nil, nil, r[2], nil, nil, nil, nil, nil, nil, r[3], nil, nil, nil, nil, nil, nil, r[1]
	end,
}, { __index = any })
""")
    codec(lua)
    return lua


def codec(lua):
    import auction_catalogue
    lua.globals().ENCODE = lambda text, _: auction_catalogue.encode(text)
    lua.globals().DECODE = auction_catalogue.decode
    lua.execute("""Enum.CompressionMethod={Zlib=1}
        C_EncodingUtil={EncodeBase64=function(v) return v end, DecodeBase64=function(v) return v end,
            CompressString=ENCODE, DecompressString=DECODE}""")
