Resize("medium")
local E, show = WC.Errands, WC.Pages.ShowTab
local owners = WC.Kept("RowOwners")
local counter, errands = owners.Counter, owners.Errands
local function add(text, everyone, plan)
    return assert(E.Add{ text=text, everyone=everyone, plan=plan, done={level=80} })
end
local shared = add("Shared", true, "Trip")
local first = E.All()
local mine = add("Mine")
local all = E.All()
assert(all ~= first and all[1] == E.Get(mine) and all[2] == E.Get(shared))
assert(E.Plan("Trip")[1] == all[2] and #E.List() == 2 and E.All() == all)
WaitSettled(1/60)

local function visit(name)
    assert(show(name))
    TICK(1/60)
    assert(owners[name].page.scroll:IsVisible())
end
local draws, paints = 0, 0
for _, tool in ipairs({counter, errands}) do
    visit(tool.name)
    hooksecurefunc(tool, "Draw", function() draws = draws + 1 end)
    for _, row in pairs(tool.list.painted) do
        hooksecurefunc(row, "Paint", function() paints = paints + 1 end)
    end
end
for _, mouse in ipairs({true, false}) do
    SetMouseMode(mouse)
    FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
    visit("Counter")
    visit("Errands")
    assert(draws > 0 and paints > 0, "input mode did not redraw")
    assert((counter.chosen == nil) == mouse)
    draws, paints = 0, 0
    visit("Counter")
    assert(draws == 0 and paints == 0, "unchanged Counter repainted")
    visit("Errands")
    assert(draws == 0 and paints == 0, "unchanged Errands repainted")
    assert(E.All() == all)
end

-- The mailbox can request a different door before Counter is visible.
counter.chosen = "inbox"
assert(show("Counter"))
assert(counter.list:RowOf("inbox").chosen)
assert(show("Errands"))

WowCompanionMarketDB.scanAsked = time()
SetMoney(123456)
assert(show("Counter"))
assert(counter.header.state:GetText() == WC.Style.Money(GetMoney()))
local scan = counter.list:RowOf("scan")
local countdown = scan.entry.detail
local key = "errand:" .. mine
assert(E.Edit(mine, {text="Edited"}))
assert(show("Errands"))
assert(errands.list:RowOf(key).entry.name == "Edited" and E.All() == all)
assert(E.Edit(mine, {text="Pending"}))
assert(show("Counter"))
assert(show("Errands"))
local pending = errands.items
assert(errands.list:RowOf(key).entry.name == "Pending")
TICK(1/60)
assert(errands.items == pending, "queued refresh repeated after show")

TICK(1)
assert(show("Counter"))
assert(scan.entry.detail ~= countdown, "scan countdown froze while hidden")
local checked = time() - 89
WowCompanionMarketDB.mailSeen = { [WC.Trade.Me()] = { letters={}, more=0, at=checked } }
WC.Send("MAIL_CHANGED")
TICK(1/60)
local function checkAge()
    local words = counter.list:RowOf("inbox").entry.detail
    assert(words:find(WC.Style.Ago(checked), 1, true), words)
end
checkAge()
assert(show("Errands"))
TICK(1)
assert(show("Counter"))
checkAge()
-- A cached letter's panel shares the front door's age tracking. Returning
-- before the label changes must not even enumerate the saved letters.
local snapshot = WowCompanionMarketDB.mailSeen[WC.Trade.Me()]
snapshot.letters = {{ sender="Bank", subject="Delivery" }}
snapshot.at = time() - 89
WC.Send("MAIL_CHANGED")
local summary, reads
hooksecurefunc(counter, "Lines", function(_, lines) summary = lines[1] and lines[1].text end)
counter:Push(WC.MailPlaces.inbox)
assert(summary:find(WC.Style.Ago(snapshot.at), 1, true))
assert(show("Errands"))
reads = 0
hooksecurefunc(WC.Mail, "Letters", function() reads = reads + 1 end)
assert(show("Counter"))
assert(reads == 0, "unchanged Inbox re-read the letters")
assert(show("Errands"))
TICK(1)
assert(show("Counter"))
assert(summary:find(WC.Style.Ago(snapshot.at), 1, true), summary)
counter:Pop()
WC.Pages.Open("errands", {kind="errand", arg=mine})
assert(errands.list:RowOf(key).chosen)
local width = counter.detailWidth
Resize("large")
assert(show("Counter"))
assert(counter.detailWidth > width, "hidden resize lost")
assert(show("Errands"))
assert(errands.detailWidth == counter.detailWidth and errands.list:RowOf(key).chosen)
assert(show("Counter"))
assert(E.Remove(shared) and E.Remove(mine))
assert(show("Errands"))
assert(#errands.items == 0 and not errands.chosen and #E.All() == 0)
