"""One cursor (Style.List:Pick), drawn on the Auction tab (python -I tools/test_one_cursor.py; needs lupa).

The Auction critique (2026-12-04) drew cross acting on a row the pointer was not on: after a cancel the
choice fell to the first row while the pointer stayed. The rule, in the shared list part: a chosen row
that leaves gives the choice to the row now at its position, and the page sends the controller's
pointer there (WC.Window.AimPage); the row cross presses is always the one chosen and pointed at. Also
held: a held row's cross never posts (it puts the row back), and WCAuctionPost refuses a held kind.
Loads the real Style.lua, ScrollBar.lua, AuctionBuy.lua, AuctionTab.lua and AuctionBuyTab.lua on the
Errands test's stand-in (the market of tools/test_auction_buy.py).
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
BAGS = os.path.join(ROOT, "addon", "WowCompanion_Bags")

DRIVE = r"""
local out = {}
TAB(PAGE)
AIMED = 0
WC.Window = { AimPage = function() AIMED = AIMED + 1 end }
local function fire(f, k) for _, h in ipairs(f.hooks[k] or {}) do h(f) end end
local function rowsShown()
	local t = {}
	for _, r in ipairs(REGIONS) do if r.kind == "Button" and r.entry and r.shown then t[#t + 1] = r end end
	return t
end
local function rowWith(text)
	for _, r in ipairs(rowsShown()) do if (r.text and r.text.text or ""):find(text, 1, true) then return r end end
end
local function click(r) r.scripts.OnClick(r, "LeftButton") end
local function enter(r) r.scripts.OnEnter(r) end
-- Yours: four auctions, the cursor on the second; the house takes it away (cancelled)
OPEN = "Horde"
AUCTIONS = {
	{ auction = 3, id = 4234, link = "Heavy Leather", units = 40, total = 7400, each = 185, status = "active", left = 40000 },
	{ auction = 4, id = 6539, link = "Bandit Cinch", units = 1, total = 9500, each = 9500, status = "active", left = 40000 },
	{ auction = 5, id = 2318, link = "Light Hide", units = 5, total = 500, each = 100, status = "active", left = 40000 },
	{ auction = 6, id = 2319, link = "Medium Leather", units = 10, total = 900, each = 90, status = "active", left = 40000 },
}
WC.Trade.Listings = function() return AUCTIONS end
fire(PAGE, "OnShow")
click(rowWith("Yours"))
local second = rowWith("Bandit Cinch")
enter(second)
out.before = WCAuctionTabAuction()
local aimed = AIMED
table.remove(AUCTIONS, 2)
WC.AuctionTabParts.draw()
out.after = WCAuctionTabAuction()
out.aimed = AIMED > aimed
local first = PAGE.pad.first()
out.pointed = first and first.entry and first.entry.auction
-- a row that stayed keeps the choice and does not move the pointer
aimed = AIMED
WC.AuctionTabParts.draw()
out.still = WCAuctionTabAuction()
out.quiet = AIMED == aimed
-- Selling: two to post and one held; both posted, the choice falls on the held row: no post press
PLAN = {
	{ key = "4234", id = 4234, link = "[Heavy Leather]", name = "Heavy Leather", q = 20, p = 107, v = 10, post = true, worth = true },
	{ key = "2318", id = 2318, link = "[Light Hide]", name = "Light Hide", q = 5, p = 100, v = 10, post = true, worth = true },
	{ key = "2319", id = 2319, link = "[Medium Leather]", name = "Medium Leather", q = 40, p = 90, v = 10, worth = true, why = "keep: you marked it" },
}
WC.AuctionPlan = function() return PLAN end
local function tick() for _, h in ipairs(PAGE.hooks.OnUpdate or {}) do h(PAGE, 0.1) end end
tick()
PAGE.pad.circle()
click(rowWith("Selling"))
tick()
out.postCross = PAGE.pad.crossButton()
table.remove(PLAN, 1)
WC.AuctionTabParts.draw()
table.remove(PLAN, 1)
WC.AuctionTabParts.draw()
tick()
out.heldChosen = WCAuctionTabChosen()
out.heldCross = PAGE.pad.crossButton()
out.heldPrompt = ""
for _, p in ipairs(PAGE.pad.prompts()) do if p[1] == "PAD1" then out.heldPrompt = p[2] end end
out.heldPutBack = PAGE.pad.cross ~= nil
-- away from the house there is no post press at all
OPEN = nil
PLAN = { { key = "4234", id = 4234, link = "[Heavy Leather]", name = "Heavy Leather", q = 20, p = 107, v = 10, post = true, worth = true } }
WC.AuctionTabParts.draw()
out.awayCross = PAGE.pad.crossButton()
return out
"""

POST = r"""
SAID = {}
WC = { Module = function() return { On = function() end } end, Say = function(t) SAID[#SAID + 1] = t end, Send = function() end,
	BagsEval = {}, House = { Here = function() return "Horde" end }, Trade = { Lengths = function() return {} end },
	SettingsPage = { Add = function() end } }
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function(self, k, fn) self[k] = fn end } end
C_CurrencyInfo = { GetCoinTextureString = function(c) return tostring(c) end }
POSTED = {}
function WCAHPost(link, q, each, length) POSTED[#POSTED + 1] = link end
""" + open(os.path.join(BAGS, "AuctionPost.lua"), encoding="utf-8").read() + r"""
"""


def main():
    problems = []

    def want(cond, what):
        if not cond:
            problems.append(what)

    buy = open(os.path.join(ROOT, "tools", "test_auction_buy.py"), encoding="utf-8").read()
    market = re.search(r'MARKET = r"""(.*?)"""', buy, re.S).group(1)
    errands = open(os.path.join(ROOT, "tools", "test_errands_tab.py"), encoding="utf-8").read()
    game = re.search(r'GAME = r"""(.*?)"""', errands, re.S).group(1)
    game = game.split("-- the Compendium's map art, standing in")[0]
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(game)
    lua.execute(market)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(BAGS, "AuctionBuy.lua"),
                 os.path.join(BAGS, "AuctionTab.lua"), os.path.join(BAGS, "AuctionBuyTab.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("PAGE = CreateFrame('Frame')")
    o = dict(lua.execute(DRIVE).items())
    want(o.get("before") == 4, "the cursor was not on the second auction (%s)" % o.get("before"))
    want(o.get("after") == 5, "after the second auction left, cross cancels auction %s, not 5 (the row now at its place)" % o.get("after"))
    want(o.get("aimed"), "the choice moved and the pointer was not sent to it")
    want(o.get("pointed") == o.get("after"), "the row pointed at (%s) is not the row chosen (%s)" % (o.get("pointed"), o.get("after")))
    want(o.get("still") == 5 and o.get("quiet"), "a redraw with nothing gone moved the choice or the pointer")
    want(o.get("postCross") == "WCAuctionPostButton", "a row to post at the house has cross %r" % o.get("postCross"))
    want(o.get("heldChosen") == "2319", "after posting the rest the choice is %r" % o.get("heldChosen"))
    want(o.get("heldCross") is None, "a held row's cross is the post button (%r)" % o.get("heldCross"))
    want(o.get("heldPrompt") == "Put back" and o.get("heldPutBack"), "a held row's cross is %r, not Put back" % o.get("heldPrompt"))
    want(o.get("awayCross") is None, "away from the house a row to post has a post press")

    # the model's rule: WCAuctionPost refuses a held kind (the house opened through the addon's own event)
    lua2 = luagame.runtime()
    lua2.execute(POST.replace('CreateFrame = function() return', 'MADE = {}\nCreateFrame = function() local f = {}\nMADE[#MADE + 1] = f\nreturn setmetatable(f, { __index = ').replace(
        '{ RegisterEvent = function() end, SetScript = function(self, k, fn) self[k] = fn end } end',
        '{ RegisterEvent = function() end, SetScript = function(self, k, fn) self[k] = fn end } }) end'))
    lua2.execute("""
		WC.AuctionPlan = function() return { { key = "2319", link = "[Medium Leather]", why = "keep: you marked it", q = 40, p = 90 },
			{ key = "4234", link = "[Heavy Leather]", post = true, q = 20, p = 107 } } end
		for _, f in ipairs(MADE) do if f.OnEvent then
			E_house = nil
			local ok = pcall(f.OnEvent, f, "AUCTION_HOUSE_SHOW")
		end end
		WCAuctionPost("2319")
		WCAuctionPost("4234")
	""")
    posted = [lua2.globals().POSTED[i + 1] for i in range(len(lua2.globals().POSTED))]
    want(posted == ["[Heavy Leather]"], "WCAuctionPost posted %s (a held kind must not post)" % posted)
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("one cursor: a row gone gives the choice to the row at its place and the pointer follows; "
          "a held row's cross puts it back; WCAuctionPost refuses a held kind")
    return 0


if __name__ == "__main__":
    sys.exit(main())
