POSTS, SAID, EVENTS, BUS = {}, {}, nil, {}
-- the bags: bag 0, each slot { id, link, name, n, bound, item (not a commodity), verdict }
BAG = {}
-- the reads' prices by link, the vendor's by id; the player's own auctions
PRICE, VENDOR, LISTINGS = {}, {}, {}
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 0
Enum = { ItemCommodityStatus = { Unknown = 0, Commodity = 1, Item = 2 } }
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function CopyTable(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end
function CreateFrame()
	local f = {}
	function f:RegisterEvent() end
	function f:SetScript(_, fn) EVENTS = fn end
	return f
end
ItemLocation = {}
function ItemLocation:CreateFromBagAndSlot(bag, slot) return { bag = bag, slot = slot } end
C_Container = {
	GetContainerNumSlots = function() return #BAG end,
	GetContainerItemInfo = function(_, slot)
		local s = BAG[slot]
		return s and { itemID = s.id, hyperlink = s.link, itemName = s.name, stackCount = s.n, isBound = s.bound }
	end,
}
local function count(loc)
	local s, n = BAG[loc.slot], 0
	for _, o in ipairs(BAG) do if o.link == s.link then n = n + o.n end end
	return n
end
C_AuctionHouse = {
	IsSellItemValid = function() return true end,
	GetItemCommodityStatus = function(loc) return BAG[loc.slot].item and 2 or 1 end,
	GetAvailablePostCount = function(loc) return count(loc) end,
	CalculateCommodityDeposit = function(_, length, n) return length * n end,
	CalculateItemDeposit = function(_, length, n) return 10 * length * n end,
}
function POST(link, units, each, length, quiet, bid)
	POSTS[#POSTS + 1] = ("%s x%d at %d for %d%s%s"):format(link, units, each, length, quiet and " quiet" or "", bid and (" bid " .. bid) or "")
end
local house
WC = {
	Module = function() return { On = function(_, ev, fn) BUS[ev] = fn end } end,
	Send = function() end, Say = function(t) SAID[#SAID + 1] = t end,
	Style = { Money = function(c) return c .. "c" end },
	Market = {
		Open = function() return house end,
		House = function() return house end,
		Rule = function() return { margin = 1.1, gain = 0, length = 1 } end,
		Worth = function(p, v) return p * 0.95 > v end,
	},
	House = { Pays = function(total) return math.floor(total * 0.95) end },
	Use = function() return {
		kind = function(link) return link end,
		auction = function(link) return PRICE[link] end,
		lowest = function(look) return look.rows[1] and look.rows[1].each end,
		vendor = function(id) return VENDOR[id] end,
	} end,
	Trade = { Post = POST, Listings = function() return LISTINGS, {complete = not PENDING} end, Lengths = function() return { "2 Hours", "8 Hours", "24 Hours" } end,
		ClassifyBag = function(_, slot)
			if WC.BagsEval then return WC.BagsEval.Classify(0, slot) end
			return BAG[slot].verdict or "auction", "why"
		end,
		EligibleBag = function(v)
			if WC.BagsEval then return WC.BagsEval.Eligible(v) end
			return v ~= "keep"
		end,
		VerdictTitle = function(v)
			if WC.BagsEval and WC.BagsEval.Title then return WC.BagsEval.Title(v) end
			return v
		end,
		LookKey = function(id) return nil, id end,
		LookFailed = function(id) return FAIL == id end,
		Looking = function(id) return id == PENDING end,
		Fresh = function(id)
			if UNCHECKED and UNCHECKED[id] then return nil end
			if LOOK and id == LOOK.id then return LOOK end
			if id ~= FAIL then
				for _, b in ipairs(BAG) do
					if b.id == id then return {full=true, rows={{each=PRICE[b.link]}}} end
				end
			end
		end,
		CanPost = function() return true end },
	AuctionLength = { For = function() return 2 end },
	SettingsPage = { Add = function() end },
}
function HOUSE(open)
	house = open and "Horde" or nil
	EVENTS(nil, open and "AUCTION_HOUSE_SHOW" or "AUCTION_HOUSE_CLOSED")
end
function PLAN()
	local out = {}
	for _, e in ipairs(WC.AuctionPlan()) do
		out[#out + 1] = ("%s q%d max%d %s%s%s len%d"):format(e.key, e.q, e.max, e.post and "post" or (e.why or "?"),
			e.up and " up" or "", e.blocked and " blocked" or "", e.length)
	end
	return table.concat(out, " | ")
end
