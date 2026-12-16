"""The auction plan, what Sell lists and what a press posts (python -I tools/guard.py tools/test_auction_plan.py;
needs lupa).

addon/WowCompanion_Counter/AuctionPost.lua on a stand-in of the bags, the house and Market's prices:
  - only eligible stock is offered, at the price and quantity shown
  - gear requires complete ownership and no active copy of the same version
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FILE = os.path.join(ROOT, "addon", "WowCompanion_Counter", "AuctionPost.lua")
BAGS_EVAL = os.path.join(ROOT, "addon", "WowCompanion_Bags", "BagsEvaluate.lua")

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
"""


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    luagame.gate(lua)
    lua.execute("""
        WC.Saved = function() end
        WC.Has = function() return true end
        WC.Market.Rule = function() return { margin = 1.25, gain = 200, length = 1 } end
        WC.Market.Worth = function(p, v, q)
            local r = WC.Market.Rule()
            local net = WC.House.Pays(p)
            return net >= r.margin * v and q * (net - v) >= r.gain
        end
        C_Item = {GetItemInfoInstant=function() return 1,nil,nil,"",nil,7 end}
        C_Container.GetContainerItemEquipmentSetInfo=function() return false end
        C_Container.GetContainerItemQuestInfo=function() return {} end
    """)
    lua.execute(open(BAGS_EVAL, encoding="utf-8").read())
    lua.execute(open(FILE, encoding="utf-8").read())
    from wowsim.market import post_world
    lua.execute("WC.Send = function(e, ...) if BUS[e] then BUS[e](...) end end")
    for reset_first in (True, False):
        _, seller = post_world(lua)
        seller.press(2672, 2, 100, 1, True)
        seller.event("AUCTION_HOUSE_CLOSED")
        lua.globals().HOUSE(False)
        if reset_first:
            lua.globals().HOUSE(True)
        seller.event("AUCTION_HOUSE_SHOW")
        assert seller.m.last.how == "unknown" and not seller.outstanding()
        assert [s for s in seller.said.values() if "unconfirmed" in s] == [
            "Post of |cff[Wing]|r unconfirmed. Check your listings."
        ]
        assert lua.eval("#WC.AuctionVisit()") == 0
        if not reset_first:
            lua.globals().HOUSE(True)
    lua.execute("""
        HOUSE(true)
        PRICE.Leather, VENDOR[1] = 200, 90
        for i=1,2 do
            BAG={{id=1,link="Leather",n=i},{id=1,link="Leather",n=3-i}}
            assert(WC.BagsEval.Verdict(0,i) == "mats")
            local e=WC.AuctionPlan()[1]
            assert(e.post and e.q==3 and e.verdict=="auction")
        end
    """)

    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s:\n    got    %r\n    wanted %r" % (name, got, expect))

    lua = luagame.runtime()
    lua.execute(GAME)
    luagame.gate(lua)
    lua.execute(open(FILE, encoding="utf-8").read())
    from wowsim.market import post_world
    lua.execute("WC.Send = function(e, ...) if BUS[e] then BUS[e](...) end end")
    for reset_first in (True, False):
        _, seller = post_world(lua)
        seller.press(2672, 2, 100, 1, True)
        seller.event("AUCTION_HOUSE_CLOSED")
        lua.globals().HOUSE(False)
        if reset_first:
            lua.globals().HOUSE(True)
        seller.event("AUCTION_HOUSE_SHOW")
        assert seller.m.last.how == "unknown" and not seller.outstanding()
        assert [s for s in seller.said.values() if "unconfirmed" in s] == [
            "Post of |cff[Wing]|r unconfirmed. Check your listings."
        ]
        assert lua.eval("#WC.AuctionVisit()") == 0
        if not reset_first:
            lua.globals().HOUSE(True)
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
         plan(), "Ring q1 max1 post len2 | Leather q25 max25 post len2 | Oddity q1 max1 no price len1")

    lua.execute('LOOK = { id=1, full=true, rows={{each=73}} }')
    assert lua.eval('WC.AuctionPlan()[2].p') == 73
    lua.execute('LOOK.rows={} WCAuctionPost("Leather")')
    assert not len(lua.eval("POSTS")) and "Leather q25 max25 no price" in plan()
    lua.execute('LOOK=nil FAIL=1 WCAuctionPost("Leather")')
    assert not len(lua.eval("POSTS")) and "Leather q25 max25 no answer" in plan()
    # Unchecked live stock is "checking" (not "no price"), partial live look is "no answer",
    # and refreshing an already-verified item keeps its section stable until the refresh lands.
    lua.execute('FAIL=nil UNCHECKED={[1]=true} POSTS={}')
    assert "Leather q25 max25 checking" in plan()
    lua.execute('local p=WC.AuctionPlan(); for _,e in ipairs(p) do if e.key=="Leather" then assert(e.checking and not e.unpriced and not e.failed and not e.blocked) end end')
    lua.execute('WCAuctionPost("Leather")')
    assert not len(lua.eval("POSTS"))
    lua.execute('UNCHECKED=nil LOOK={id=1, full=false, rows={{each=73}}}')
    assert "Leather q25 max25 no answer" in plan()
    lua.execute('local p=WC.AuctionPlan(); for _,e in ipairs(p) do if e.key=="Leather" then assert(e.failed and not e.unpriced and not e.checking) end end')
    # Gear waiting on owned listings is checking, not a hard block
    lua.execute('LOOK=nil PENDING=999')
    lua.execute('local p=WC.AuctionPlan(); for _,e in ipairs(p) do if e.key=="Ring" then assert(e.checking and e.why=="reading listings" and not e.blocked) end end')
    lua.execute('PENDING=nil')
    # Already-verified item keeps its price/section while a refresh look is in flight
    lua.execute('assert(WC.AuctionPlan()[2].post and WC.AuctionPlan()[2].p == 100)')
    lua.execute('UNCHECKED={[1]=true} PENDING=1')
    lua.execute('local p=WC.AuctionPlan(); for _,e in ipairs(p) do if e.key=="Leather" then assert(e.post and e.p==100 and not e.checking) end end')
    lua.execute('UNCHECKED=nil PENDING=nil SAID={}')

    # the player's own: how many, how long, a price for what has none
    lua.execute('WC.AuctionUnits("Leather", 8) WC.AuctionUnits("Ring", 9) WC.AuctionLasts("Leather", 3) WC.AuctionAsking("Oddity", 250)')
    want("the player's units (never past the house's count), length and price",
         plan(), "Ring q1 max1 post len2 | Leather q8 max25 post len3 | Oddity q1 max1 post len2")
    lua.execute('WCAuctionPost("Leather") WCAuctionPost("Oddity")')
    want("the press: quiet, the units, price and length shown",
         list(lua.eval("POSTS").values()), ["Leather x8 at 100 for 3 quiet", "Oddity x1 at 250 for 2 quiet"])

    lua.execute('POSTS = {} LISTINGS = { { status = "active", link = "Ring", id = 2 } }')
    assert "one up already" in plan()
    lua.execute('WCAuctionPost("Ring"); LISTINGS={}; PENDING=2; WCAuctionPost("Ring"); PENDING=nil')
    lua.execute('WC.AuctionAsking("Heirloom", 9000); WC.AuctionMark("Heirloom","post"); WCAuctionPost("Heirloom")')
    lua.execute('WC.AuctionAsking("Leather", 1); WCAuctionPost("Leather")')
    assert "vendor pays more" in plan() and not len(lua.eval("POSTS"))
    lua.execute('BAG[2].verdict="keep"; WC.AuctionAsking("Leather", 100)')
    assert "Leather q8 max20" in plan()
    lua.execute('BAG[2].verdict=nil')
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
    lua.execute('BUS.AUCTION_POST_ENDED({ how = "failed", link = "Leather", units = 3, each = 777 })')
    want("non-Sell failed post: records exact units/each without blocking Sell",
         lua.eval('WC.AuctionVisit()[1].q .. ":" .. WC.AuctionVisit()[1].each .. ":" .. (WC.AuctionPlan()[2].blocked or "ok")'),
         "3:777:ok")
    lua.execute('WCAuctionPost("Leather") BUS.AUCTION_POST_ENDED({ link = "Leather", units = 25, each = 100, quiet = true, how = "failed" })')
    want("Sell failed post: blocks item for this visit and records exact units/each",
         lua.eval('(function() local b for _, e in ipairs(WC.AuctionPlan()) do if e.key == "Leather" then b = e.blocked end end return WC.AuctionVisit()[2].q .. ":" .. WC.AuctionVisit()[2].each .. ":" .. (b or "ok") end)()'),
         "25:100:refused this visit")

    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("auction plan: everything sellable listed, the player's price, units and length posted, one gear copy per version")
    return 0


if __name__ == "__main__":
    sys.exit(main())
