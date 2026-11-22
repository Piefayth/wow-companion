-- Every listing of a full auction house scan, saved per house, so what sold can
-- be worked out between two scans: a listing gone before it could expire was
-- bought or cancelled. Rides on whatever starts a replicate scan (Auctionator's
-- Full Scan with its Replicate Scan option on; its default summary scan hands
-- over no listings): it never asks the house for anything, it reads the list the game
-- hands over (C_AuctionHouse.GetReplicateItemInfo, as Auctionator reads it).
--
-- WowCompanionMarketDB.scans: the last KEEP per house, oldest first, each
--   { id = "<house>@<time>", house, taken, n listings, bands = { [band] =
--     its fewest seconds left }, owners = { names }, items = { [itemID] =
--     "count,buyout,band,owner;..." } }   (owner an index into owners, 0 unknown)
-- The PC copies each new one for good (src/market.rs, %LOCALAPPDATA%\
-- wow-companion\market), so the game keeps only enough for one comparison.

WC.Saved("WowCompanion_Market", "WowCompanionMarketDB")

local KEEP = 2
local STEP = 2000 -- listings read per frame

local house       -- the house open now: the player's faction, or "Neutral"
local reading     -- a scan being read
-- a scan asked for and not read yet: the list-update event fires again as the
-- list's item data loads, the same list each time, so only the first after
-- each ReplicateItems call is a scan
local asked
hooksecurefunc(C_AuctionHouse, "ReplicateItems", function() asked = true end)

local function finish(scan)
	local db = WowCompanionMarketDB
	db.scans = db.scans or {}
	table.insert(db.scans, scan)
	local mine = 0
	for i = #db.scans, 1, -1 do
		if db.scans[i].house == scan.house then
			mine = mine + 1
			if mine > KEEP then table.remove(db.scans, i) end
		end
	end
	WC.Say(("Market: saved %d listings at %s."):format(scan.n, scan.house))
	WC.Send("MARKET_SCAN", scan)
end

local function read(scan, from, total)
	local owners, ownerIndex, items = scan.owners, scan.ownerIndex, scan.items
	local last = math.min(from + STEP, total) - 1
	for i = from, last do
		local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
		if itemID then
			local o = 0
			if type(owner) == "string" and owner ~= "" then
				o = ownerIndex[owner]
				if not o then
					owners[#owners + 1] = owner
					o = #owners
					ownerIndex[owner] = o
				end
			end
			local band = C_AuctionHouse.GetReplicateItemTimeLeft(i) or -1
			-- %d is a 32-bit int in the game's format: a buyout over 214,748 g overflows it
			local row = ("%d,%.0f,%d,%d"):format(count or 0, buyout or 0, band, o)
			items[itemID] = items[itemID] and (items[itemID] .. ";" .. row) or row
			scan.n = scan.n + 1
		end
	end
	if last + 1 < total then
		C_Timer.After(0, function() read(scan, last + 1, total) end)
	else
		scan.ownerIndex = nil
		reading = nil
		finish(scan)
	end
end

local f = CreateFrame("Frame")
f:RegisterEvent("AUCTION_HOUSE_SHOW")
f:RegisterEvent("AUCTION_HOUSE_CLOSED")
f:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
f:SetScript("OnEvent", function(_, event)
	if event == "AUCTION_HOUSE_SHOW" then
		house = WC.House.Here()
	elseif event == "AUCTION_HOUSE_CLOSED" then
		house = nil
	elseif event == "REPLICATE_ITEM_LIST_UPDATE" and asked and house and not reading then
		local total = C_AuctionHouse.GetNumReplicateItems()
		if not total or total < 1 then return end
		asked = nil
		local taken = time()
		local bands = {}
		for band = 0, 3 do bands[band] = (C_AuctionHouse.GetTimeLeftBandInfo(band)) end
		reading = { id = house .. "@" .. taken, house = house, taken = taken, n = 0, bands = bands,
			owners = {}, ownerIndex = {}, items = {} }
		read(reading, 0, total)
	end
end)

-- For readers in other addons (the Deals tab), who parse a scan's items
-- themselves: Latest(house) the newest scan of a house, by the names
-- Home() (the player's faction's) and Neutral() (the goblins'); Open() the
-- house open now, nil when none; Cut(house) its share of a sale.
WC.Market = {
	Home = function() return UnitFactionGroup("player") end,
	Neutral = function() return "Neutral" end,
	Open = function() return house end,
	Cut = WC.House.Cut,
	Latest = function(h)
		local best
		for _, s in ipairs(WowCompanionMarketDB.scans or {}) do
			if s.house == h and (not best or s.taken > best.taken) then best = s end
		end
		return best
	end,
}
