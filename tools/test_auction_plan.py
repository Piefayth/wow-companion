"""The auction plan, what Sell lists and what a press posts (python -I tools/guard.py tools/test_auction_plan.py;
needs lupa).

addon/WowCompanion_Bags/AuctionPost.lua on a stand-in of the bags, the house and Market's prices:
  - every unbound item the house takes is in the plan; one the reads have no price for is unpriced
    (no post) until the player asks a price for it, then it posts at that price;
  - a post lists all of a commodity and one of an item, or what the player set (WC.AuctionUnits),
    never more than the house's own count; its length is the plan's or the player's (WC.AuctionLasts);
  - a copy of an item up already is said (up) and never blocks the next post (the player, 2026-12-05:
    one copy at a time must not apply): the press posts the second copy;
  - the press is a quiet one, at the asking price, for the units and length shown;
  - what the plan holds back is not posted by a press; an unpriced kind is not posted by a press.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FILE = os.path.join(ROOT, "addon", "WowCompanion_Bags", "AuctionPost.lua")

GAME = r"""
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
	Market = { Open = function() return house end },
	House = { Pays = function(total) return math.floor(total * 0.95) end },
	Use = function() return {
		kind = function(link) return link end,
		auction = function(link) return PRICE[link] end,
		vendor = function(id) return VENDOR[id] end,
	} end,
	BagsEval = {
		Verdict = function(_, slot) return BAG[slot].verdict or "auction", "why" end,
		Worth = function(p, v) return p * 0.95 > v end,
		Rule = function() return { margin = 1.1, gain = 0, length = 1 } end,
		House = function() return house end, TITLE = {},
	},
	Trade = { Post = POST, Listings = function() return LISTINGS end, Lengths = function() return { "2 Hours", "8 Hours", "24 Hours" } end,
		LookKey = function(id) return nil, id end,
		LookFailed = function(id) return FAIL == id end,
		Fresh = function(id) if LOOK and id == LOOK.id then return LOOK end end,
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
"""


def main():
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s:\n    got    %r\n    wanted %r" % (name, got, expect))

    lua = luagame.runtime()
    lua.execute(GAME)
    luagame.gate(lua)
    lua.execute(open(FILE, encoding="utf-8").read())
    plan = lua.eval("PLAN")

    lua.execute("""
    BAG = {
        { id = 1, link = "Leather", name = "Leather", n = 20 },
        { id = 1, link = "Leather", name = "Leather", n = 5 },
        { id = 2, link = "Ring", name = "Ring", n = 1, item = true },
        { id = 2, link = "Ring", name = "Ring", n = 1, item = true },
        { id = 3, link = "Oddity", name = "Oddity", n = 1, item = true },
        { id = 4, link = "Heirloom", name = "Heirloom", n = 1, item = true, verdict = "keep" },
        { id = 5, link = "Bound", name = "Bound", n = 1, bound = true },
    }
    PRICE = { Leather = 100, Ring = 5000, Heirloom = 900 }
    VENDOR = { [1] = 10, [2] = 100, [3] = 1, [4] = 50 }
    HOUSE(true)
    """)
    want("the plan: all of a commodity, one of an item, the unpriced, the kept; nothing bound",
         plan(), "Ring q1 max2 post len2 | Leather q25 max25 post len2 | Heirloom q1 max1 keep len2 | Oddity q1 max1 no price len1")

    lua.execute('LOOK = { id=1, full=true, rows={{each=73}} }')
    assert lua.eval('WC.AuctionPlan()[2].p') == 73
    lua.execute('LOOK.rows={} WCAuctionPost("Leather")')
    assert not len(lua.eval("POSTS")) and "Leather q25 max25 no price" in plan()
    lua.execute('LOOK=nil FAIL=1 WCAuctionPost("Leather")')
    assert not len(lua.eval("POSTS")) and "Leather q25 max25 no price" in plan()
    lua.execute('FAIL=nil SAID={}')

    # the player's own: how many, how long, a price for what has none
    lua.execute('WC.AuctionUnits("Leather", 8) WC.AuctionUnits("Ring", 9) WC.AuctionLasts("Leather", 3) WC.AuctionAsking("Oddity", 250)')
    want("the player's units (never past the house's count), length and price",
         plan(), "Ring q2 max2 post len2 | Leather q8 max25 post len3 | Oddity q1 max1 post len1 | Heirloom q1 max1 keep len2")
    lua.execute('WCAuctionPost("Leather") WCAuctionPost("Oddity")')
    want("the press: quiet, the units, price and length shown",
         list(lua.eval("POSTS").values()), ["Leather x8 at 100 for 3 quiet", "Oddity x1 at 250 for 1 quiet"])

    # a copy up already: said, and the next copy still posts
    lua.execute('POSTS = {} WC.AuctionUnits("Ring", 1) LISTINGS = { { status = "active", link = "Ring", id = 2 } }')
    want("a copy up already is said, never a block",
         plan().split(" | ")[0], "Ring q1 max2 post up len2")
    lua.execute('WCAuctionPost("Ring")')
    want("the second copy posts", list(lua.eval("POSTS").values()), ["Ring x1 at 5000 for 2 quiet"])
    # a starting bid set on its Sell page goes with the post, and none again posts with none
    lua.execute('POSTS = {} WC.AuctionBid("Ring", 1200) WCAuctionPost("Ring") WC.AuctionBid("Ring", false) WCAuctionPost("Ring")')
    want("the kind's starting bid is the post's", list(lua.eval("POSTS").values()), ["Ring x1 at 5000 for 2 quiet bid 1200", "Ring x1 at 5000 for 2 quiet"])
    # no bid of nothing is ever kept (0 is a value in Lua: it stood as a bid of 0c and refused the post)
    want("a bid of nothing is none", lua.eval('WC.AuctionBid("Ring", 0)'), None)

    # held back and unpriced kinds are not posted by a press
    lua.execute('POSTS = {} HOUSE(true) WCAuctionPost("Heirloom") WCAuctionPost("Oddity")')
    want("a kept kind and an unpriced kind: no post", list(lua.eval("POSTS").values()), [])

    # the visit's own settings go when the house opens again
    want("a new visit: the plan's own units and lengths",
         plan().split(" | ")[1], "Leather q25 max25 post len2")

    # a non-Sell post (Errand/macro) records its own units/each from PostModel and never poisons Sell's failed set
    lua.execute('BUS.AUCTION_POST_ENDED("Leather", false, { link = "Leather", units = 3, each = 777 })')
    want("non-Sell failed post: records exact units/each without blocking Sell",
         lua.eval('WC.AuctionVisit()[1].q .. ":" .. WC.AuctionVisit()[1].each .. ":" .. (WC.AuctionPlan()[2].blocked or "ok")'),
         "3:777:ok")
    lua.execute('WCAuctionPost("Leather") BUS.AUCTION_POST_ENDED("Leather", false, { link = "Leather", units = 25, each = 100 })')
    want("Sell failed post: blocks item for this visit and records exact units/each",
         lua.eval('(function() local b for _, e in ipairs(WC.AuctionPlan()) do if e.key == "Leather" then b = e.blocked end end return WC.AuctionVisit()[2].q .. ":" .. WC.AuctionVisit()[2].each .. ":" .. (b or "ok") end)()'),
         "25:100:refused this visit")

    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("auction plan: everything sellable listed, the player's price, units and length posted, a copy up never a block")
    return 0


if __name__ == "__main__":
    sys.exit(main())
