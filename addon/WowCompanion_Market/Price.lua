-- The price capability (Core's Engine.lua, Capabilities) from the house's own reads (Market.lua):
-- the game's scans and Blizzard's hourly snapshots of every house, so prices exist without a scan
-- in the game. One source for every price of ours: the bags' verdict, the auction plan, Make Room,
-- the Haul, errands, the Auction tab and the Compendium read the same listings.
--
-- The house: the one open now, else the player's faction's (WC.Market.Open, Home).
-- auction(link): the cheapest listing each of that exact version in the house's newest read;
-- auction(itemID): the cheapest of any version. When the newest read lists none, the item's usual
-- price there (WC.Market.Evidence's normal, which every version shares: so only for an item ID or
-- an item with one version; a gear version unlisted has no price).
-- kind(link): the version, as the reads key it: "<id>" or, for equipment with bonus IDs (on Forever
-- its random suffix), "<id>:<bonus>:<bonus>"; nil, as auction(link), while the game has not said
-- whether the item is equipment (Market.Equipment).
local Mk = WC.Market
-- one listing with its bonuses: count, buyout, band, bonuses ("" when none)
local ROW = "([^,;]+),([^,;]+),[^,;]+,?([^;]*)"

local function idOf(item)
	if type(item) == "number" then return item end
	return tonumber(type(item) == "string" and item:match("item:(%d+)") or nil)
end
-- equipment's version: its bonuses ("" with none); nil for every other item, whose versions the reads
-- never tell apart; false while the game has not said whether it is equipment (Market.Equipment)
local function versionOf(id, link)
	local equipment = Mk.Equipment(id)
	if equipment == nil then return false end
	if not equipment then return nil end
	return Mk.Bonuses(link) or ""
end

-- each read's cheapest per item and version, worked out once per read (the auction plan asks every
-- bag item at every draw: 0.3 ms each, parsing the item's listings, 2026-12-04)
local lows = { scan = nil }
local function cheapest(latest, id, want)
	if lows.scan ~= latest then lows = { scan = latest } end
	local key = want and (id .. ":" .. want) or id
	local low = lows[key]
	if low == nil then
		low = false
		for count, buyout, bonuses in ((latest and latest.items[id]) or ""):gmatch(ROW) do
			count, buyout = tonumber(count), tonumber(buyout)
			if count and buyout and count > 0 and buyout > 0 and (want == nil or bonuses == want) then
				local each = math.floor(buyout / count)
				if not low or each < low then low = each end
			end
		end
		lows[key] = low
	end
	return low or nil
end

WC.Provide("price", "Market", {
	auction = function(item)
		local id = idOf(item)
		if not id then return nil end
		local want = nil
		if type(item) == "string" then
			want = versionOf(id, item)
			if want == false then return nil end -- not known yet whether it has versions: no price yet
		end
		local h = Mk.Open() or Mk.Home()
		local latest = h and Mk.Latest(h)
		local low = latest and cheapest(latest, id, want)
		if low then return low end
		if want and want ~= "" then return nil end
		local ev = h and Mk.Evidence(h, id)
		return ev and ev.normal or nil
	end,
	kind = function(link)
		local id = idOf(link)
		if not id then return nil end
		local v = versionOf(id, link)
		if v == false then return nil end -- not known yet whether it has versions
		return (v and v ~= "") and (id .. ":" .. v) or tostring(id)
	end,
}, { rank = 10 })
