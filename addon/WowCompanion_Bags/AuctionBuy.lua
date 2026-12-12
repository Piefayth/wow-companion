-- The Counter's buying side, its rules (the AH browse and buy design,
-- player/research/ah-browse-buy-design-2026-12-04.md): pure, held by tools/test_auction_counter.py.
-- AuctionBuying.lua and AuctionCounter.lua draw them; the presses are Market's (Trade.lua).
--
-- A ladder uses the same cheapest-first units as a live market read.
local B = WC.AuctionBuy or {}
WC.AuctionBuy = B

-- The snapshot baker and the in-game catalogue use these same reductions and orders.
function B.Stock(text)
	local up, low = 0, nil
	for count, buyout in (text or ""):gmatch("([^,;]+),([^,;]+),[^;]*") do
		count, buyout = tonumber(count), tonumber(buyout)
		if count and buyout and count > 0 and buyout >= 0 then
			up = up + count
			if buyout > 0 then
				local each = math.floor(buyout / count)
				if not low or each < low then low = each end
			end
		end
	end
	return up, low
end
local function byName(a, b)
	if (a.name or "~") ~= (b.name or "~") then return (a.name or "~") < (b.name or "~") end
	return a.id < b.id
end
local function bySold(a, b)
	if (a.perDay or 0) ~= (b.perDay or 0) then return (a.perDay or 0) > (b.perDay or 0) end
	return byName(a, b)
end
local function under(it) return it.normal and it.low and it.low < it.normal end
B.Orders = {
	{ "name", byName },
	{ "sold", bySold },
	-- cheapest buyout first; bid only (no buyout) last
	{ "cheap", function(a, b)
		local la, lb = a.low or math.huge, b.low or math.huge
		if la ~= lb then return la < lb end
		return byName(a, b)
	end },
	-- the level it needs, lowest first (one whose level the game has not sent last), then by name
	{ "needs", function(a, b)
		local la, lb = a.level or math.huge, b.level or math.huge
		if la ~= lb then return la < lb end
		return byName(a, b)
	end },
	-- most units up first, then by name
	{ "up", function(a, b)
		if a.up ~= b.up then return a.up > b.up end
		return byName(a, b)
	end },
	{ "under", function(a, b)
		local ra, rb = a.low / a.normal, b.low / b.normal
		if ra ~= rb then return ra < rb end
		return byName(a, b)
	end, under },
}
B.Under = under

-- the rungs of one item's listings in a read ("count,buyout,band[,bonuses];..."): each listing's
-- price a unit, like prices together; mineAt (optional) a set of unit prices that are the player's;
-- version (optional) a gear version's bonuses ("" the plain one): that version's listings alone
function B.FromScan(raw, mineAt, version)
	local by = {}
	for count, buyout, _, bonuses in (raw or ""):gmatch("([^,;]+),([^,;]+),([^,;]+),?([^;]*)") do
		count, buyout = tonumber(count), tonumber(buyout)
		if count and buyout and count > 0 and buyout > 0 and (version == nil or (bonuses or "") == version) then
			local each = math.floor(buyout / count)
			by[each] = (by[each] or 0) + count
		end
	end
	local out = {}
	for each, count in pairs(by) do out[#out + 1] = { each = each, units = count, mine = mineAt and mineAt[each] or nil } end
	table.sort(out, function(a, b) return a.each < b.each end)
	return out
end

-- how many units of a read's listings have no buyout (bid only: the read keeps their buyout 0)
function B.BidOnly(raw)
	local n = 0
	for count, buyout in (raw or ""):gmatch("([^,;]+),([^,;]+),[^;]*") do
		count, buyout = tonumber(count), tonumber(buyout)
		if count and buyout and count > 0 and buyout == 0 then n = n + count end
	end
	return n
end

-- the rungs of a live read (Trade.lua's look rows: { each, units, mine }, cheapest first)
function B.FromLook(rows)
	local out = {}
	for _, r in ipairs(rows or {}) do
		local last = out[#out]
		if last and last.each == r.each and (last.mine or false) == (r.mine or false) then
			last.units = last.units + r.units
		else
			out[#out + 1] = { each = r.each, units = r.units, mine = r.mine or nil }
		end
	end
	return out
end

-- a version's item link (bonus as B.Versions gives it, "b:b"; "" the plain one): the bonus count in
-- the link's 13th field and the bonuses after it, as the game writes a version (Market.lua's bonusesOf)
function B.VersionLink(id, bonus)
	if not bonus or bonus == "" then return "item:" .. id end
	local n = select(2, bonus:gsub("[^:]+", ""))
	return ("item:%d%s%d:%s"):format(id, (":"):rep(12), n, bonus)
end

-- An item's versions in a read: the listings grouped by their bonus IDs ("" the plain one),
-- { { bonus, count, cheapest } } cheapest first
function B.Versions(raw)
	local by, out = {}, {}
	for count, buyout, _, rest in (raw or ""):gmatch("([^,;]+),([^,;]+),([^,;]+),?([^;]*)") do
		count, buyout = tonumber(count), tonumber(buyout)
		if count and buyout and count > 0 and buyout > 0 then
			local bonus = rest or ""
			local v = by[bonus]
			if not v then
				v = { bonus = bonus, count = 0 }
				by[bonus] = v
				out[#out + 1] = v
			end
			v.count = v.count + count
			local each = math.floor(buyout / count)
			if not v.cheapest or each < v.cheapest then v.cheapest = each end
		end
	end
	table.sort(out, function(a, b) return a.cheapest < b.cheapest end)
	return out
end

-- Finding: a name's words, lowercased, and joined, the whole they make (what an exact match is)
local function words(s)
	local out = {}
	for w in (s or ""):lower():gmatch("[%w']+") do out[#out + 1] = w end
	out.joined = table.concat(out, " ")
	return out
end
B.Words = words

-- how a name's words n answer the typed words q (both B.Words'; exact: every typed word is the start
-- of one of the name's words, in any order, no typo forgiven): 1 the whole name, 2 the name's first
-- word starts with the first typed one, 3 every word matches somewhere; nil not at all (nothing
-- typed: nil). Words, never texts: a name's are made once, never at each letter.
function B.Match(n, q)
	if #q == 0 or #n == 0 then return nil end
	for _, w in ipairs(q) do
		local hit = false
		for _, v in ipairs(n) do
			if v:sub(1, #w) == w then hit = true break end
		end
		if not hit then return nil end
	end
	if q.joined == n.joined then return 1 end
	if n[1]:sub(1, #q[1]) == q[1] then return 2 end
	return 3
end
-- whether everything typed words q match is among what typed words was matched (each of was a
-- prefix of one of q): more letters or more words only narrow, so the matches of was are where q's are
function B.Narrows(was, q)
	for _, w in ipairs(was) do
		local held = false
		for _, v in ipairs(q) do
			if v:sub(1, #w) == w then held = true break end
		end
		if not held then return false end
	end
	return true
end

-- the order of a found list: best match, then most sold (units a day), then name, then ID
function B.Before(a, b)
	if (a.match or 9) ~= (b.match or 9) then return (a.match or 9) < (b.match or 9) end
	if (a.perDay or 0) ~= (b.perDay or 0) then return (a.perDay or 0) > (b.perDay or 0) end
	if (a.name or "") ~= (b.name or "") then return (a.name or "") < (b.name or "") end
	return a.id < b.id
end

-- Blizzard's shelves for this game, in its order (item class IDs: weapons, armour, containers,
-- consumables, trade goods, projectiles, recipes, quest items, miscellaneous); a class not named
-- here comes after them, by ID
B.SHELVES = { 2, 4, 1, 0, 7, 6, 9, 12, 15 }
function B.ShelfOrder(a, b)
	local ia, ib
	for i, c in ipairs(B.SHELVES) do
		if c == a then ia = i end
		if c == b then ib = i end
	end
	return (ia or 100 + a) < (ib or 100 + b)
end

-- An order read backwards: at(i) -> the place in ids of its i-th, the ones unknown(id) cannot place
-- (the order puts them last, together) still last, in their own order. A slice of thousands is walked
-- from the end to find where they begin.
function B.Backwards(ids, unknown)
	local n = #ids
	local placed = n
	if unknown then
		while placed > 0 and unknown(ids[placed]) do placed = placed - 1 end
	end
	return function(i)
		if i <= placed then return placed + 1 - i end
		return i
	end
end

-- A shelf's slot (an item's equip location, GetItemInfoInstant's): a robe is a chest, as Blizzard's
-- shelves put it (Blizzard_AuctionData: each armour kind's Chest takes the robe's filter too)
function B.SlotKey(equipLoc)
	if equipLoc == "INVTYPE_ROBE" then return "INVTYPE_CHEST" end
	return equipLoc
end
-- the inventory type (Enum.InventoryType) of each equip location, as the house's filters name them
local INVENTORY = {
	INVTYPE_HEAD = "IndexHeadType", INVTYPE_NECK = "IndexNeckType", INVTYPE_SHOULDER = "IndexShoulderType",
	INVTYPE_BODY = "IndexBodyType", INVTYPE_CHEST = "IndexChestType", INVTYPE_WAIST = "IndexWaistType",
	INVTYPE_LEGS = "IndexLegsType", INVTYPE_FEET = "IndexFeetType", INVTYPE_WRIST = "IndexWristType",
	INVTYPE_HAND = "IndexHandType", INVTYPE_FINGER = "IndexFingerType", INVTYPE_TRINKET = "IndexTrinketType",
	INVTYPE_WEAPON = "IndexWeaponType", INVTYPE_SHIELD = "IndexShieldType", INVTYPE_RANGED = "IndexRangedType",
	INVTYPE_CLOAK = "IndexCloakType", INVTYPE_2HWEAPON = "Index2HweaponType", INVTYPE_BAG = "IndexBagType",
	INVTYPE_TABARD = "IndexTabardType", INVTYPE_ROBE = "IndexRobeType", INVTYPE_WEAPONMAINHAND = "IndexWeaponmainhandType",
	INVTYPE_WEAPONOFFHAND = "IndexWeaponoffhandType", INVTYPE_HOLDABLE = "IndexHoldableType", INVTYPE_AMMO = "IndexAmmoType",
	INVTYPE_THROWN = "IndexThrownType", INVTYPE_RANGEDRIGHT = "IndexRangedrightType", INVTYPE_QUIVER = "IndexQuiverType",
	INVTYPE_RELIC = "IndexRelicType",
}
-- A shelf's ask of the house, as Blizzard's category's (its itemClassFilters): { class, sub, slot }
-- (a slot as B.SlotKey gives it) -> the filters, one a kind; a chest's takes the robe's too; nil for
-- the shelves' front (no class: Blizzard's list asks nothing until a category is chosen)
function B.Filters(ask, inventory)
	if not (ask and ask.class) then return nil end
	local function one(loc)
		local name = INVENTORY[loc]
		return { classID = ask.class, subClassID = ask.sub, inventoryType = name and inventory[name] or nil }
	end
	if not ask.slot then return { { classID = ask.class, subClassID = ask.sub } } end
	local out = { one(ask.slot) }
	if ask.slot == "INVTYPE_CHEST" then out[2] = one("INVTYPE_ROBE") end
	return out
end

-- The house's named refusals (Enum.AuctionHouseError's names), in the row's words
B.REFUSED = {
	ItemNotFound = "Gone: sold or cancelled",
	NotEnoughMoney = "Not enough gold",
	HigherBid = "Someone bid more", BidIncrement = "Someone bid more", MinBid = "Someone bid more",
	BidOwn = "That is your own auction",
	IsBusy = "The house is busy: cross asks again", Unavailable = "The house is busy: cross asks again",
	DatabaseError = "The house is busy: cross asks again",
	ItemHasQuote = "Its price is held for another purchase", DoubleBid = "Already bid",
	RestrictedAccountTrial = "Not on a trial account", HasRestriction = "Your account cannot trade here",
	NotEnoughItems = "Not that many in your bags", RepairItem = "Repair it first", UsedCharges = "It has charges used",
	QuestItem = "A quest item", BoundItem = "It is bound to you", ConjuredItem = "A conjured item",
	LimitedDurationItem = "It runs out", IsBag = "The bag is not empty", EquippedBag = "The bag is worn",
	WrappedItem = "It is wrapped", LootItem = "It holds loot", ItemBoundToAccountUntilEquip = "It is bound to your account",
}
-- an error number the house sent, in words (nil names: the house's own number)
function B.Refused(err, names)
	local key = names and names[err]
	return key and B.REFUSED[key] or (key and ("The house says %s"):format(key)) or ("The house refused (%s)"):format(tostring(err))
end

-- Sell's price along the ladder (the window design, 3.3: left and right put "yours" just under the
-- next seller up or down, past the ladder's ends onto the bottom and top of the usual band). The
-- places a price can take: a copper under each other seller's price, and the usual band's two ends;
-- sorted, distinct, over nothing.
function B.AskPlaces(rungs, lo, hi)
	local set, out = {}, {}
	for _, r in ipairs(rungs or {}) do
		if not r.mine and r.each > 1 then set[r.each - 1] = true end
	end
	if lo and lo > 0 then set[math.floor(lo)] = true end
	if hi and hi > 0 then set[math.floor(hi)] = true end
	for v in pairs(set) do out[#out + 1] = v end
	table.sort(out)
	return out
end
-- the next place up (dir 1) or down (dir -1) from the asking price; the asking price at an end
function B.AskStep(places, asking, dir)
	if dir > 0 then
		for _, v in ipairs(places) do
			if v > asking then return v end
		end
	else
		for i = #places, 1, -1 do
			if places[i] < asking then return places[i] end
		end
	end
	return asking
end
-- The read and the open commitments describe different points in time.
function B.Bids(house)
	local t = WC.Trade
	local read = t.Bids(house)
	local open = t.OpenBids()
	local leading, outbid, pending, by = {}, {}, {}, {}
	local total = 0
	for _, o in ipairs(open.rows) do
		if o.house == house and not o.over then by[o.auction] = o end
	end
	for _, b in ipairs(read and read.rows or {}) do
		local id = b.auctionID
		local o, last = by[id], open.ended and open.ended[id]
		if last and last.house ~= house then last = nil end
		if b.id and not o and last and last.ev == "bidEnd" and b.mine then
			outbid[#outbid + 1] = { id = b.id, auctionID = id, link = b.link, ended = true }
		elseif b.id and (not o and not last or o and o.leading or last and not b.mine and last.ev == "bidEnd") then
			local run = b.mine and leading or outbid
			run[#run + 1] = b
			if b.mine then total = total + b.bid end
			by[id] = nil
		end
	end
	for _, o in ipairs(open.rows) do
		if by[o.auction] == o then
			pending[#pending + 1] = { auctionID = o.auction, id = o.id, bid = o.total, unseen = true, at = o.at }
		end
	end
	local count = #leading + #outbid + #pending
	local status = not read and "Not checked" or not read.full and "Incomplete" or nil
	return { leading = leading, outbid = outbid, pending = pending, total = total, count = count,
		status = status, at = read and read.at, runs = { leading, outbid, pending } }
end
B.BID_LABEL = { "LEADING", "OUTBID", "NOT SEEN" }

-- Separate auction terms from proceeds. The house supplies the sale total,
-- which need not divide into an integral number of copper per unit.
function B.Posts(house)
	local active, sold, asking, expected = {}, {}, 0, 0
	local rows, read = WC.Trade.Listings()
	if read and not read.complete then
		return active, sold, read.status == "pending" and "Reading" or "Not checked"
	end
	for _, a in ipairs(rows) do
		if a.status == "sold" then
			local net = WC.House.Pays(a.total, house)
			sold[#sold + 1] = { auction = a.auction, id = a.id, link = a.link, units = a.units,
				total = a.total, each = a.total % a.units == 0 and a.total / a.units or nil,
				status = "sold", left = a.left, expected = net }
			expected = expected + net
		else
			active[#active + 1] = a
			asking = asking + (a.total or a.each * a.units)
		end
	end
	return active, sold, nil, asking, expected, read
end

function B.PostSummary(house)
	local up, sold, status, _, _, read = B.Posts(house)
	if status then return status end
	local parts = {}
	if #up > 0 then parts[#parts + 1] = ("%d up"):format(#up) end
	if #sold > 0 then parts[#parts + 1] = ("%d sold"):format(#sold) end
	local words = #parts > 0 and table.concat(parts, ", ") or "none"
	if read and not WC.Market.Open() then words = words .. " (" .. WC.Style.Ago(read.at) .. ")" end
	return words, #up
end

function B.Depth(rungs, each)
	local cheaper, equal = 0, 0
	for _, r in ipairs(rungs) do
		if not r.mine then
			if r.each < each then cheaper = cheaper + r.units
			elseif r.each == each then equal = equal + r.units end
		end
	end
	return cheaper, equal
end
