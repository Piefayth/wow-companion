local M = WC.Market
local out = {}
-- a whole read of 400 items to begin with
FIRE("AUCTION_HOUSE_SHOW")
local function scan(at, price, late)
	NOW = at
	LIST = {}
	for id = 1, 400 do LIST[#LIST + 1] = { id, 1, price + id } end
	-- gear in two versions, each at its own price
	for id = 401, 420 do
		LIST[#LIST + 1] = { id, 1, price + id, 1003 }
		LIST[#LIST + 1] = { id, 1, 2 * price + id, 1004 }
	end
	-- the second read: gear whose link comes late
	if late then
		for id = 421, 425 do LIST[#LIST + 1] = { id, 1, price + id, 1003, 3 } end
	end
	assert(M.Scan())
	FIRE("REPLICATE_ITEM_LIST_UPDATE")
end
local function frames(watch)
	local n = 0
	while #TIMERS > 0 do
		local fn = table.remove(TIMERS, 1)
		fn()
		n = n + 1
		if watch then watch() end
	end
	return n
end
scan(NOW, 100)
frames()
WowCompanionMarketDB.scanAsked = 0
local first = M.Latest("Horde").taken
-- a second read, an hour on: at every frame of it the first read's, then all of the second's at once
local seen, frameCount, said = {}, 0, {}
local function triple()
	local t = {}
	for _, id in ipairs({ 1, 200, 400 }) do
		local e = M.Evidence("Horde", id)
		-- and the price every page reads (Price.lua's, the auction plan's: what puts a row under TO POST)
		t[#t + 1] = tostring(e and e.normal) .. "/" .. tostring(e and e.perDay) .. "/" .. tostring(PRICE.auction(id))
	end
	-- a bag item's price is its link's: that version's cheapest (Sell's path), each version its own
	for _, bonus in ipairs({ 1003, 1004, 1005 }) do t[#t + 1] = tostring(PRICE.auction(LINK(410, bonus))) end
	return table.concat(t, " ")
end
local was = triple()
scan(NOW + 3600, 300, true)
-- the history as it is saved: how many items hold a record of the new read, and whether its time is in
local newTaken = NOW
local function recorded()
	local h = WowCompanionMarketDB.history and WowCompanionMarketDB.history.Horde
	local n = 0
	for _, id in ipairs(M.ItemIDs(h.items)) do
		local raw = h.items[id]
		if raw:find(newTaken .. ",", 1, true) then n = n + 1 end
	end
	local timed = false
	for _, t in ipairs(h and h.times or {}) do if t == newTaken then timed = true end end
	return n, timed
end
local partial = 0
-- the bar as the Counter shows it: stage of 3, done of of within it
local bar = { back = 0, still = 0, over = 0, stages = "" }
local last
local function measure()
	local done, of, stage, stages = M.Reading()
	if not done then return end
	if not (stage and stages and of) then bar.unstaged = (bar.unstaged or 0) + 1 return end
	if done > of then bar.over = bar.over + 1 end
	local f = (stage - 1 + done / math.max(1, of)) / stages
	if last then
		if f < last.f then bar.back = bar.back + 1 end
		-- standing still is honest only while the game owes the gear's links (stage 2)
		if f == last.f and stage ~= 2 then bar.still = bar.still + 1 end
	end
	if not last or last.stage ~= stage then bar.stages = bar.stages .. stage end
	last = { f = f, stage = stage }
end
measure()
frameCount = frames(function()
	measure()
	local latest = M.Latest("Horde").taken
	seen[latest] = (seen[latest] or 0) + 1
	said[#said + 1] = { latest, triple() }
	-- the new read's records, its time and the read itself, all or none of them
	local n, timed = recorded()
	local kept = latest == newTaken
	if kept and not (timed and n > 0) or not kept and (timed or n > 0) then partial = partial + 1 end
end)
out.partial = partial
out.bar = bar
-- each frame the last whole read's (its newest and its history) or the new one's, never a part of each
local now, mixed = triple(), 0
for _, f in ipairs(said) do
	if f[1] == first and f[2] ~= was then mixed = mixed + 1 end
	if f[1] ~= first and f[2] ~= now then mixed = mixed + 1 end
end
out.mixed = mixed
out.frames = frameCount
out.firstFrames = seen[first] or 0
out.newest = M.Latest("Horde").taken - first
out.priced = PRICE.auction(200) == 500 and was:find("/300", 1, true) ~= nil
	and was:find(" 510 610 nil", 1, true) ~= nil and now:find(" 710 1010 nil", 1, true) ~= nil
local prior = M.Latest("Horde")
local function request(rows)
	NOW = NOW + 3600
	LIST = rows
	assert(M.Scan() and M.ScanState().state == "requested")
end
local function failed()
	frames()
	assert(not M.Reading() and M.ScanState().state == "failed" and M.Latest("Horde") == prior)
end
request({})
FIRE("AUCTION_HOUSE_SHOW_ERROR", 3)
failed()
FIRE("REPLICATE_ITEM_LIST_UPDATE")
assert(M.Latest("Horde") == prior)
for _, rows in ipairs({{}, {{1,1,100},{nil,1,50}}, {{2,1,nil}}}) do
	request(rows)
	FIRE("REPLICATE_ITEM_LIST_UPDATE")
	failed()
end
request({{401, 1, 50}})
FIRE("REPLICATE_ITEM_LIST_UPDATE")
assert(M.ScanState().state == "resolving")
TIMEOUT()
failed()
scan(NOW + 3600, 500)
FIRE("AUCTION_HOUSE_CLOSED")
frames()
assert(M.ScanState().state == "interrupted" and M.Latest("Horde") == prior)
FIRE("AUCTION_HOUSE_SHOW")
request({{1, 1, 100}})
local count = C_AuctionHouse.GetNumReplicateItems
C_AuctionHouse.GetNumReplicateItems = function() error("count unavailable") end
FIRE("REPLICATE_ITEM_LIST_UPDATE")
C_AuctionHouse.GetNumReplicateItems = count
failed()
assert(not M.CanScan() and M.ScanWait() > 0)
NOW = NOW + M.ScanWait()
TIMEOUT()
FIRE("REPLICATE_ITEM_LIST_UPDATE")
failed()
assert(M.CanScan() and M.Scan())
NOW = NOW + 3600
TIMEOUT()
assert(M.ScanState().state == "requested" and not M.CanScan())
FIRE("REPLICATE_ITEM_LIST_UPDATE")
frames()
assert(M.ScanState().state == "published" and M.Latest("Horde").taken == NOW)
assert(out.priced and out.frames>=3 and out.firstFrames>=out.frames-1)
assert((out.partial or 0)==0 and (out.mixed or 0)==0)
local bar=out.bar
assert((bar.unstaged or 0)==0 and bar.stages=="123")
assert((bar.back or 0)==0 and (bar.over or 0)==0 and (bar.still or 0)==0)
assert(out.newest==3600)
