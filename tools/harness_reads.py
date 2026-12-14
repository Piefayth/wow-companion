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

