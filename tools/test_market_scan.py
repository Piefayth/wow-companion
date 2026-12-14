"""A scan being read never shows a part of itself (python -I tools/guard.py tools/test_market_scan.py; needs lupa):
WowCompanion_Market's Market.lua reading a house's list (REPLICATE_ITEM_LIST_UPDATE, then its listings
a slice a frame, then its history worked out a slice a frame) on a stand-in of the game. At every frame
of it the newest read (Latest) and what the history says of each item (Evidence) are the last whole
read's, and at the frame it ends they are the new one's, every item at once: Sell's rows moved to NO
PRICE and went during a scan as Evidence was read off a history whose newest time had only some
items' records (the player, 2026-12-06).
And its bar (WC.Market.Reading, the Counter's): its stages in order, each from nothing to its whole,
moving at every frame the scan's own work moves (gear whose link the game
sends late), never standing while the history is worked out (it counted listings kept, so it stopped
short and stood through the history's frames, 2026-12-09).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auction_catalogue
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
STANDIN = r"""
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
local frame = setmetatable({ RegisterEvent = function() end, SetScript = function(self, _, fn) EVENT = fn end }, { __index = any })
CreateFrame = function() return frame end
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
"""

CHECK = r"""
local M = WC.Market
local out = {}
-- a whole read of 400 items to begin with
EVENT(nil, "AUCTION_HOUSE_SHOW")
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
	EVENT(nil, "REPLICATE_ITEM_LIST_UPDATE")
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
TIMEOUT()
failed()
EVENT(nil, "REPLICATE_ITEM_LIST_UPDATE")
assert(M.Latest("Horde") == prior)
for _, rows in ipairs({{}, {{1,1,100},{nil,1,50}}, {{2,1,nil}}}) do
	request(rows)
	EVENT(nil, "REPLICATE_ITEM_LIST_UPDATE")
	failed()
end
request({{401, 1, 50}})
EVENT(nil, "REPLICATE_ITEM_LIST_UPDATE")
assert(M.ScanState().state == "resolving")
TIMEOUT()
failed()
scan(NOW + 3600, 500)
EVENT(nil, "AUCTION_HOUSE_CLOSED")
frames()
assert(M.ScanState().state == "interrupted" and M.Latest("Horde") == prior)
return out
"""


def codec(lua):
    lua.globals().ENCODE = lambda text, _: auction_catalogue.encode(text)
    lua.globals().DECODE = auction_catalogue.decode
    lua.execute("""Enum.CompressionMethod={Zlib=1}
        InCombatLockdown=function() return false end
        C_EncodingUtil={EncodeBase64=function(v) return v end, DecodeBase64=function(v) return v end,
            CompressString=ENCODE, DecompressString=DECODE}""")


def main():
    lua = luagame.runtime(unpack_returned_tuples=False)
    lua.execute(STANDIN)
    codec(lua)
    for name in ("HouseLog.lua", "Market.lua"):
        lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", name), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", "Price.lua"), encoding="utf-8").read())
    r = lua.execute(CHECK)
    if not r.priced:
        print("FAIL the price moved with neither read: the test reads none")
        return 1
    fails = []
    if r.frames < 3:
        fails.append(f"the second read took {r.frames} frames: too few to see it being read")
    if r.firstFrames < r.frames - 1:
        fails.append(f"the newest read moved on before the read ended ({r.firstFrames} of {r.frames} frames the last whole read's)")
    if r.partial:
        fails.append(f"{r.partial} frames held some of the new read's records, its time or the read without the others")
    if r.mixed:
        fails.append(f"{r.mixed} frames read a history part this read's, part the last")
    b = r.bar
    if b.unstaged:
        fails.append(f"the bar: {b.unstaged} frames with no stage or whole")
    if b.stages != "123":
        fails.append(f"the bar's stages came as {b.stages!r}, not 1, 2, 3")
    if b.back or b.over or b.still:
        fails.append(f"the bar: {b.back} frames back, {b.over} past its whole, {b.still} standing while the work moved")
    if r.newest != 3600:
        fails.append("the second read never became the newest")
    for f in fails:
        print("FAIL", f)
    print("market scan: a read being read shows the last whole read until it ends: " + ("ok" if not fails else f"{len(fails)} problems"))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
