"""The Auction tab's Buying door, drawn (python -I tools/test_auction_buy.py; needs lupa).

Loads the real Style.lua, ScrollBar.lua, AuctionBuy.lua, AuctionTab.lua and AuctionBuyTab.lua (with
WC.ChildFrame cut from Engine.lua) on the Errands test's stand-in of the game's frames, with
stand-ins of the market (a read of three items: Heavy Leather by quantity, a belt in two versions,
Light Hide) and of Trade.lua's look and purchase. It holds the AH browse and buy design: the Counter's
Buying door opens the front (Find first); the read is catalogued and Find narrows it by typed words;
an item's row opens its Buy page; away from the house the page reads only (no cross, square guides,
the sum still reads "would be"); at the house the live read turns its rows live and cross is Price n,
left and right trimming n by one; the house's quote makes cross Buy n for its sum; without the gold
there is no cross; a gear item's rows are its listings, cross takes one and the next cross buys it at
its buyout; the house's named refusal is said in its row; and no frame is made with a parent while
drawing.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
BAGS = os.path.join(ROOT, "addon", "WowCompanion_Bags")

MARKET = r"""
NOW = 1800000000
time = function() return NOW end
date = function() return "Dec 04 12:00" end
GetMoney = function() return MONEY end
MONEY = 1000000
OPEN = nil
GetInventoryItemLink = function() return "item:900:worn" end
GetServerTime = function() return NOW end
debugprofilestop = function() return 0 end
Enum = { AuctionHouseError = { ItemNotFound = 3, NotEnoughMoney = 4 }, AuctionHouseTimeLeftBand = { Short = 0, Medium = 1, Long = 2, VeryLong = 3 } }
NAMES = { [2319] = "Medium Leather", [4234] = "Heavy Leather", [4305] = "Bolt of Silk Cloth", [6539] = "Bandit Cinch", [2318] = "Light Hide" }
C_Item = {
	GetItemNameByID = function(id) return NAMES[id] end, GetItemCount = function() return 0 end,
	GetItemInfoInstant = function(id)
		if type(id) == "string" then return 6539, nil, nil, "INVTYPE_WAIST", nil, 4, 2 end
		if id == 6539 then return id, nil, nil, "INVTYPE_WAIST", nil, 4, 2 end
		return id, nil, nil, "", nil, 7, 6
	end,
	GetItemClassInfo = function(c) return ({ [4] = "Armor", [7] = "Trade Goods" })[c] end,
	GetItemSubClassInfo = function(c, s) return "Kind " .. s end,
	GetItemStats = function(link) if link == "item:900:worn" then return { ITEM_MOD_AGILITY_SHORT = 2 } end return { ITEM_MOD_AGILITY_SHORT = 4 } end,
	GetItemInfo = function(link) if link == "item:900:worn" then return "Tough Belt" end return "Bandit Cinch of the Monkey" end,
	RequestLoadItemDataByID = function() end,
}
ITEM_MOD_AGILITY_SHORT = "Agility"
C_AuctionHouse = {
	MakeItemKey = function(id) return { itemID = id } end,
	GetItemKeyInfo = function(key) return { isCommodity = key.itemID ~= 6539 } end,
	GetQuoteDurationRemaining = function() return 9 end,
}
local items = {
	[4234] = "12,2148,3;20,3700,3;40,7440,3",
	[6539] = "1,9500,3,7:1;1,11000,3,7:1;1,12000,3,8:2",
	[2318] = "5,500,3",
}
local scan = { taken = NOW - 2400, items = items, house = "Horde" }
WC.Market = {
	LISTING = "([^,;]+),([^,;]+),([^,;]+)[^;]*",
	Open = function() return OPEN end, Home = function() return "Horde" end,
	Latest = function() return scan end, Evidence = function() return { perDay = 30, normal = 1600 } end,
	Series = function() return {} end, Where = function() return { map = 1454, x = 50, y = 60 } end,
	Bonuses = function(link) return link and link:match("bonus:(.*)") or "" end,
	Reading = function() return nil end, ScanWait = function() return 0 end,
}
LIVE = {}
PENDING, REFUSAL = nil, nil
WC.Trade = {
	Look = function(id, fn) fn("", LIVE[id]) end, Pending = function() return PENDING end,
	Refusal = function() return REFUSAL end, Listings = function() return {} end,
	Waiting = function() return { rows = {}, money = 0, live = false } end, MailOpen = function() return false end,
	CancelPurchase = function() PENDING = nil end,
}
WC.AuctionMoney = function(c) return tostring(math.floor(c)) .. "c" end
WC.AuctionPlan = function() return {} end
WC.AuctionAsking = function() return nil end
WC.AuctionVisit = function() return {} end
WC.BagsEval = { Cut = function() return 0.05 end, Mark = function() end }
WC.Chart = function(parent)
	local c = CreateFrame("Frame")
	c.Plot = function() end
	c.Range = function() end
	return c
end
WC.Say = function() end
WC.Send = function() end
WC.Companion.Opens = function() end
WC.Companion.CanOpen = function() return false end
WowCompanionBagsDB = {}
WowCompanionMarketDB = {}
C_Timer = { After = function() end }
UnitName = function() return "Tester" end
"""

DRIVE = r"""
local out = {}
TAB(PAGE)
DRAWING = true
local function fire(f, k) for _, h in ipairs(f.hooks[k] or {}) do h(f) end end
local function updates()
	for round = 1, 20 do
		for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 1.5) end end
	end
end
local function rowsShown()
	local t = {}
	for _, r in ipairs(REGIONS) do
		if r.kind == "Button" and r.entry and r.shown then t[#t + 1] = r end
	end
	return t
end
local function rowWith(text)
	for _, r in ipairs(rowsShown()) do
		if (r.text and r.text.text or ""):find(text, 1, true) then return r end
	end
end
local function prompts()
	local t = {}
	for _, p in ipairs(PAGE.pad.prompts()) do t[#t + 1] = p[1] .. "=" .. p[2] end
	return table.concat(t, " ")
end
local function click(r) r.scripts.OnClick(r, "LeftButton") end
local function enter(r) r.scripts.OnEnter(r) end
fire(PAGE, "OnShow")
local door = rowWith("Buying")
assert(door, "no Buying door on the Counter")
click(door)
updates()
out.front = rowWith("Find on the house") ~= nil
out.house = rowWith("Shelves") ~= nil
-- Find, typed
click(rowWith("Find on the house"))
WC.AuctionBuyTab.typing = true
WowCompanionAuctionFindBox.text = "heavy"
WowCompanionAuctionFindBox.scripts.OnTextChanged(WowCompanionAuctionFindBox)
out.found = rowWith("Heavy Leather") ~= nil
out.notFound = rowWith("Light Hide") == nil
WC.AuctionBuyTab.done()
-- its Buy page, away from the house
click(rowWith("Heavy Leather"))
out.awayCross = PAGE.pad.crossButton() == nil
out.awayPrompts = prompts()
out.awaySum = false
for _, r in ipairs(REGIONS) do if r.kind == "FontString" and r.shown and (r.text or ""):find("would be", 1, true) then out.awaySum = true end end
-- at the house: the live read
OPEN = "Horde"
LIVE[4234] = { id = 4234, at = NOW, commodity = true, rows = { { each = 180, units = 12 }, { each = 185, units = 20 }, { each = 186, units = 40 } } }
WC.AuctionBuyTab.read(WC.AuctionBuyTab.nav[#WC.AuctionBuyTab.nav])
PAGE.pad.circle = nil
WC.AuctionTabParts.draw()
out.live = false
for _, r in ipairs(REGIONS) do if r.kind == "FontString" and r.shown and (r.text or ""):find("live", 1, true) then out.live = true end end
local first = rowWith("180")
enter(first)
out.priceCross = PAGE.pad.crossButton()
out.prompt1 = prompts()
PAGE.pad.step(1) PAGE.pad.step(1) PAGE.pad.step(1)
out.prompt4 = prompts()
out.args = { WCAuctionBuyArgs() }
-- through the second rung: all 32
enter(rowWith("185"))
out.through = select(2, WCAuctionBuyArgs())
-- the house's quote
PENDING = { id = 4234, n = 32, total = 5900 }
out.quoted = prompts()
PENDING = nil
-- not the gold
MONEY = 100
out.poorCross = PAGE.pad.crossButton()
MONEY = 1000000
-- a gear item: back to the front, the belt
WC.AuctionBuyTab.nav = {}
WC.AuctionBuyTab.open()
LIVE[6539] = { id = 6539, at = NOW, commodity = false, rows = {
	{ each = 9500, units = 1, auctionID = 501, link = "item:6539::bonus:7:1", left = 2 },
	{ each = 12000, units = 1, auctionID = 502, link = "item:6539::bonus:8:2", left = 3 } } }
WC.AuctionBuyTab.buy(6539)
local listing = rowWith("9500")
assert(listing, "no listing row for the belt")
enter(listing)
out.takePrompt = prompts()
click(listing)
out.listingCross = PAGE.pad.crossButton()
out.buyPrompt = prompts()
out.listingArgs = { WCAuctionListingArgs() }
out.against = false
for _, r in ipairs(REGIONS) do if r.kind == "FontString" and r.shown and (r.text or ""):find("+2 Agility", 1, true) then out.against = true end end
REFUSAL = { auctionID = 501, id = 6539, err = 3, at = NOW }
WC.AuctionTabParts.draw()
out.refused = rowWith("Gone: sold or cancelled") ~= nil or false
for _, r in ipairs(REGIONS) do if r.kind == "FontString" and r.shown and (r.text or ""):find("Gone: sold or cancelled", 1, true) then out.refused = true end end
return out, MADE
"""


def main():
    errands = open(os.path.join(ROOT, "tools", "test_errands_tab.py"), encoding="utf-8").read()
    game = re.search(r'GAME = r"""(.*?)"""', errands, re.S).group(1)
    game = game.split("-- the Compendium's map art, standing in")[0]
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(game)
    lua.execute(MARKET)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(BAGS, "AuctionBuy.lua"),
                 os.path.join(BAGS, "AuctionTab.lua"), os.path.join(BAGS, "AuctionBuyTab.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("PAGE = CreateFrame('Frame')")
    out, made = lua.execute(DRIVE)
    o = dict(out.items())
    problems = []

    def want(cond, what):
        if not cond:
            problems.append(what)

    want(o.get("front") and o.get("house"), "the Buying door did not open its front (Find, the house)")
    want(o.get("found") and o.get("notFound"), "Find 'heavy' did not narrow the read to Heavy Leather")
    want(o.get("awayCross"), "away from the house the Buy page offers a press")
    want("PAD1" not in (o.get("awayPrompts") or "") and "Guide to the house" in (o.get("awayPrompts") or ""),
         "away from the house the legend is %r (no cross, square guides)" % o.get("awayPrompts"))
    want(o.get("awaySum"), "away from the house the sum does not read 'would be'")
    want(o.get("live"), "the live read did not turn the rows live")
    want(o.get("priceCross") == "WCAuctionPriceButton", "cross on a live rung is %r, not the Price button" % o.get("priceCross"))
    want("Price 1" in (o.get("prompt1") or ""), "the legend on the first rung is %r, not Price 1" % o.get("prompt1"))
    want("Price 4" in (o.get("prompt4") or ""), "three units more gave %r, not Price 4" % o.get("prompt4"))
    args = list((o.get("args") or {}).values())
    want(args[:2] == [4234, 4], "the Price press would send %s" % args)
    want(o.get("through") == 32, "through the second rung chose %s units, not 32" % o.get("through"))
    want("Buy 32 for 5900c" in (o.get("quoted") or ""), "the house's quote made the legend %r" % o.get("quoted"))
    want(o.get("poorCross") is None, "without the gold cross still presses")
    want("Take" in (o.get("takePrompt") or ""), "a gear listing's legend is %r, not Take" % o.get("takePrompt"))
    want(o.get("listingCross") == "WCAuctionListingButton", "a taken listing's cross is %r" % o.get("listingCross"))
    want("Buy for 9500c" in (o.get("buyPrompt") or ""), "a taken listing's legend is %r" % o.get("buyPrompt"))
    want(list((o.get("listingArgs") or {}).values()) == [501, 9500, 6539], "the listing press would send %s" % list((o.get("listingArgs") or {}).values()))
    want(o.get("against"), "the gear listing is not set against what is worn (+2 Agility)")
    want(o.get("refused"), "the house's refusal (ItemNotFound) is not said in the row")
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("auction buying: front, find, read-only away, live ladder, Price and Buy, the gold, a listing taken and bought, "
          "a refusal said; %d frames made while drawing, none with a parent" % made)
    return 0


if __name__ == "__main__":
    sys.exit(main())
