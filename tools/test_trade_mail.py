"""Whether the mailbox is open, where that truth lives: the real Trade.lua.

    python -I tools/test_trade_mail.py      (needs lupa)

Loads the Market addon's real Ledger, models and Trade.lua on a stand-in of the game and feeds
Trade's own event frame. The mailbox is open from the mail interaction's show to its hide, the
signal Blizzard's mail frame registers (PLAYER_INTERACTION_MANAGER_FRAME_SHOW and _HIDE with
Enum.PlayerInteractionType.MailInfo), and from nothing else: another interaction's show or hide
changes nothing, and MAIL_SHOW with no MAIL_CLOSED after it (the events our truth once followed:
it stayed open at the auction house with the mailbox long shut, read live 2026-12-05) never opens
it. Everything that asks whether the mailbox is open asks WC.Trade.MailOpen or Trade's own flag
behind it (the Auction tab's mailbox light, Collect's Take all, the collect's guards, and whether
Collect reads the inbox or the record).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MARKET = os.path.join(ROOT, "addon", "WowCompanion_Market")
FILES = ("Ledger.lua", "PostModel.lua", "PurchaseModel.lua", "MailModel.lua", "ReadModel.lua", "Trade.lua")

GAME = r"""
FRAMES = {}
function CreateFrame()
	local f = { events = {}, scripts = {} }
	function f:RegisterEvent(e) self.events[e] = true end
	function f:UnregisterEvent(e) self.events[e] = nil end
	function f:SetScript(k, fn) self.scripts[k] = fn end
	function f:GetScript(k) return self.scripts[k] end
	function f:Show() end
	function f:Hide() end
	FRAMES[#FRAMES + 1] = f
	return f
end
-- a part of the game or of ours this test does not exercise: any name on it is a function doing nothing
local function quiet() return setmetatable({}, { __index = function() return function() end end }) end
WowCompanionMarketDB = {}
WC = {
	Say = function() end, Send = function() end, Problem = function() end,
	Saved = function() end, Safely = function(_, f, ...) return f(...) end,
	Module = function() return { On = function() end } end,
	House = { Here = function() return "Horde" end, Cut = function() return 0.05 end,
		Pays = function(total) return math.floor(total * 0.95) end },
}
C_AuctionHouse, C_Item, C_Timer, C_Container, C_Mail = quiet(), quiet(), quiet(), quiet(), quiet()
Enum = { PlayerInteractionType = { MailInfo = 17, Auctioneer = 21, Banker = 8 },
	AuctionStatus = { Active = 0, Sold = 1 }, AuctionHouseTimeLeftBand = {}, AuctionHouseError = {},
	AuctionHouseSortOrder = {}, AuctionHouseFilter = {}, ItemQuality = {} }
function UnitName() return "Tester", "Realm" end
function GetMoney() return 0 end
function GetTime() return 0 end
function InCombatLockdown() return false end
function GetInboxNumItems() return 0, 0 end
time, date = os.time, os.date
"""

WALK = r"""
local frame
for _, f in ipairs(FRAMES) do
	if f.events.PLAYER_INTERACTION_MANAGER_FRAME_SHOW and f.scripts.OnEvent then frame = f end
end
local out = { heard = frame ~= nil }
if not frame then return out end
local MAIL, OTHER = Enum.PlayerInteractionType.MailInfo, Enum.PlayerInteractionType.Auctioneer
local function fire(event, a) frame.scripts.OnEvent(frame, event, a) end
local open = WC.Trade.MailOpen
out.start = open()
fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
out.shown = open()
-- the mailbox is read at that show itself (its own update may have come before it): with no
-- update after, what waits is still known
local seen = (WowCompanionMarketDB.mailSeen or {})["Tester Realm"]
out.readAtShow = seen ~= nil and seen.at ~= nil
fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
out.hidden = open()
out.knownAfter = WC.Trade.Waiting().unknown ~= true
-- another interaction opening and closing while the mailbox is shut, and while it is open
fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", OTHER)
out.otherShown = open()
fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", MAIL)
fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", OTHER)
out.otherHidden = open()
fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", MAIL)
out.shut = open()
-- the events it once followed: a show with no close after it must leave it shut
out.oldHeard = frame.events.MAIL_SHOW == true or frame.events.MAIL_CLOSED == true
fire("MAIL_SHOW")
out.oldShow = open()
-- at the auction house, the mailbox shut: the house opening changes nothing of the mailbox's
fire("AUCTION_HOUSE_SHOW")
out.atHouse = open()
return out
"""


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    for name in FILES:
        lua.execute(open(os.path.join(MARKET, name), encoding="utf-8").read())
    o = lua.execute(WALK)
    problems = []

    def want(what, got, expect):
        if got != expect:
            problems.append("%s: %r, wanted %r" % (what, got, expect))

    want("Trade hears the mail interaction", o["heard"], True)
    if o["heard"]:
        want("shut before any mailbox", o["start"], False)
        want("open at the mail interaction's show", o["shown"], True)
        want("shut at its hide", o["hidden"], False)
        want("the mailbox read at the show, with no inbox update after it", o["readAtShow"], True)
        want("so what waits is known once it is shut", o["knownAfter"], True)
        want("another interaction's show opens nothing", o["otherShown"], False)
        want("another interaction's hide shuts nothing", o["otherHidden"], True)
        want("shut again at the mail interaction's hide", o["shut"], False)
        want("MAIL_SHOW and MAIL_CLOSED are not what it follows", o["oldHeard"], False)
        want("a MAIL_SHOW with no close leaves it shut", o["oldShow"], False)
        want("the house opening leaves the mailbox shut", o["atHouse"], False)
    if problems:
        for p in problems:
            print("FAIL " + p)
        sys.exit(1)
    print("trade mail: open from the mail interaction's show to its hide, and from nothing else")


if __name__ == "__main__":
    main()
