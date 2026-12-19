assert(WC.Companion == nil, "WC.Companion must not exist without Agent")
assert(WC.Link == nil, "WC.Link must not exist without Link")
assert(WC.BagsEval == nil, "WC.BagsEval must not exist without Bags")
assert(WC.Use("bagsEval") == nil, "bagsEval capability must be nil without Bags")
assert(WC.Market and WC.Market.Rule and WC.Market.Worth, "Auction rule must live on WC.Market")
assert(WC.AuctionPlan and WC.AuctionPost and WC.AuctionBuying and WC.MailPlaces, "Counter API missing")

local win = assert(WC.Window.Built(), "Window did not build via StandIn")
assert(win:IsShown(), "Window must be shown via StandIn")
assert(#win.Tabs == 2, "Expected 2 tabs (Counter, Settings), got " .. tostring(#win.Tabs))
assert(win.Tabs[1].Text:GetText() == "Counter", "Tab 1 must be Counter")
assert(win.Tabs[2].Text:GetText() == "Settings", "Tab 2 must be Settings")
assert(win:GetAttribute("tab") == "Counter", "Initial tab must be Counter")

local frontPage = assert(WC.Pages.Resolve("counter"), "Counter front page did not resolve")
assert(#frontPage.items >= 6, "Expected AH + Mailbox doors on Counter front")
local inboxPage = assert(WC.Pages.Resolve("counter:inbox"), "Counter inbox page did not resolve")
assert(#inboxPage.items >= 1, "Expected seeded mail in Counter inbox")

local tool = assert(WC.AuctionBuying.Tool(), "Counter tool missing")
tool:Draw()

local loc = ItemLocation:CreateFromBagAndSlot(0, 1)
local _, as = WC.Trade.LookKey(8170, loc)
local origFresh = WC.Trade.Fresh
WC.Trade.Fresh = function(k)
    if k == as or k == 8170 then
        return { id = 8170, full = true, commodity = true, at = time(), total = 20,
            rows = { { each = 1400, units = 20, mine = false } } }
    end
    return origFresh(k)
end

local plan = WC.AuctionPlan()
assert(#plan == 1, "Expected exactly 1 eligible item in AuctionPlan (quest & locked excluded), got " .. tostring(#plan))
local e = plan[1]
assert(e.id == 8170 and e.q == 20 and e.post == true and e.verdict == "auction",
    "Unbound Rugged Leather must be postable standalone without Bags")

local canPost, why = WC.Trade.CanPost(e.link, e.q, e.p, e.length)
assert(canPost == true, "WC.Trade.CanPost must succeed without Bags: " .. tostring(why))

WCAuctionPost(e.key)
local posting = assert(WC.Trade.Posting(), "Standalone Counter post must enter PostModel sent state")
assert(posting.state == "sent" and posting.id == 8170 and posting.units == 20 and posting.each == 1400,
    "Unexpected standalone posting state: " .. tostring(posting.state))

tool:Push(WC.AuctionBuying.front)
tool:Draw()
assert(tool:Top() == WC.AuctionBuying.front, "Failed to push Buy front")
tool:Push(WC.AuctionBuying.BuyPlace(8170))
tool:Draw()
assert(tool:Top().id == "buy:8170", "Failed to push item BuyPlace")

GamepadMode.FrameControlsManager:SetFocus(win)
down("Triangle")
assert(WC.Drawer.Open(), "Triangle must open neutral WC.Drawer on standalone Counter")
assert(_G.WCConvMenu and _G.WCConvMenu.list and #_G.WCConvMenu.list > 0, "Drawer list empty")
down("Back")
assert(not WC.Drawer.Open(), "Circle must close neutral WC.Drawer")

tap("TabNext")
assert(win:GetAttribute("tab") == "Settings", "R1 must switch to Settings")
tap("TabPrev")
assert(win:GetAttribute("tab") == "Counter", "L1 must switch back to Counter")
