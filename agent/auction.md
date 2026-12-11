# The auction house

Read before anything at the auction house: searching, prices, buying, posting, the
scans. Any number that spends or values gold also passes `agent/money.md`'s gate;
trading for the player (buying to resell) is `agent/trading.md`.

**Never drive another addon's auction window from code.** Driving Auctionator's from a `lua` step
(MultiSearch, CreateShoppingList, a tab `:Click()`) left the controller cursor
failing on every move ("Interface action failed") until a reload (2026-11-15).
What changes a window is the player's press of a panel action. Nothing of
ours may type into Blizzard's search box: text our code puts in a box is tainted, the
player's search then ran tainted and the cursor failed in the results (measured
2026-11-15). Agent code
(`lua`, `module`) reads what the house has answered (results, deposits, item status,
the throttle); its calls that act (post, confirm, bid, buy, cancel, close, favourites),
its queries (searches, browses, owned auctions, more results), the presses' globals and
our own wrappers of them (`WC.Trade.Look`, `Browse`, `Buy`, `BuyListing`, `BuyEach`,
`Cancel`, `WC.Market.Scan`) are refused there (Sandbox.lua): acting is the player's press,
and a query sent from agent code went unanswered and held the house's message throttle
until the game was quit, every press at the house refused (2026-12-05; the same query from
addon code was answered). `C_Mail` is refused.
`WCAHResults()` returns the last search's rows (name, item key, count, price).

**Live listings** (what the house lists now; a scan or Blizzard's hourly snapshot is a past
moment). Our pages read the house as the player uses them (Sell's row under the cursor,
a Buy page, Buy's shelves and Find), one query at a time, and what they read is kept:
- `WC.Trade.LiveText(itemID[, house])` (agent Lua, through the strip), asking the house
  nothing: the newest look of that item at that house (default the house open, else the
  player's faction's), when it was read and how long ago, every unit the house listed, and its
  15 cheapest price levels as read (`3s10c x20`: each, in coins, and units; the player's own marked
  `(ours)`; a deep ladder is read a few batches deep, `full` false in the table); then what this visit's
  browses saw of it (units up, the cheapest each); "never read by our pages" when neither.
  `WC.Trade.Live(itemID[, house])` returns the look's table and the browse's.
  A look is dropped once a purchase, post or cancel of ours changed that item's listings.
- `& $env:WOW_COMPANION_EXE strip --look <itemID> [<itemID> ...]` has Market read those
  items at the house now and prints the same text for each when its read has ended, with why
  first when it could not be read (the house closed, no answer in 5 s, the house's throttle
  not ready for 10 s). The query is sent by Market's own file, never agent code: queued behind
  any read of ours already out, and sent only while the house's message throttle is ready.
  Several items are read one after another, a few seconds each. The player's character must
  have the house open for a read.

**Trading is Market's Trade.lua (`WC.Trade`), one buy, post and cancel, each recorded,
and the mailbox Market's Mail.lua (`WC.Mail`: `WCMailCollect()` takes the house's, each take recorded)** (`WC.Trade.Text(n, "First Last")` through the strip: that character's record, and its gold and listings
while it is logged in).
Buying: a panel action, `/run WCAHBuy(itemID, quantity, limit)`: with `limit` (copper each) one
press, bought only if the house's price is within it, else nothing and why; without,
the first press shows the price, the second buys. A commodity (leather,
cloth, herbs) takes any quantity; any other item (gear, revealed writs) is one listing,
quantity 1, its cheapest buyout of every version, quoted by its own link (refused over `limit`).
A bid on one auction (one with no buyout, or one that takes bids: a look's `bids` and rows' `minBid`):
a press, `/run WCAHBid(auctionID, amount, itemID)`, at least its `minBid`; at or over its buyout
(as the item's look read it) it buys outright; the house's word that it took it is recorded as `bid`.
The bids still open and their sum are `WC.Trade.OpenBids()` (from the record: a bid is over at a
`bidEnd`, outbid: only what names its auction ends it; one nothing names again is `over` once no auction
of its time can still run, its outcome not seen, or at a `bought` naming its auction, won); the house's own list of
them as last read, each the player's or another's high bid, is `WC.Trade.Bids()` (our files ask the
house for it as it opens and after each bid; agent code never does, and every press here, `WCAHBid`,
`WCAHBuyListing` and `WCAHPrice` too, is the player's: a panel action whose macro calls it as a statement, never `/run return ...`, refused to agent code). A post of an item that is not
a commodity may carry a starting bid: `WCAHPost(item, units, each, length, quiet, bid)`. One of each of several items (a
quest's pages): a panel action, `/run WCAHBuyEach({id, ...})`: each press prices the
next one not owned, the next buys it. Posting one item: `/run WCAHPost(itemID, units,
each, length)`, the one way to post (length 1..3, 2 h/8 h/24 h; Blizzard's sell-frame
checks first; its deposit and its price against the cheapest other listing are said;
sent once and outstanding until the house answers or closes; trading.md;
`strip --look <itemID>` reads one item's listings now with no press); cancelling listings: a cancel
errand (errands.md), whose own press cancels for the house's fee, and which a panel shows by its address,
`errand:<id>` (there is no cancel macro); at
a mailbox, `/run WCMailCollect()` takes every auction invoice's money and items and the
returned posts. Modules hear AH_BOUGHT (itemID, quantity: any purchase the trade record
saw, ours or Blizzard's window's; the game's COMMODITY_PURCHASED never fires here) and
AUCTION_POSTED (auctionID, itemID, length), AH_GONE (auctionID, itemID, how: a listing of
the player's off the house, "cancelled" by our press, "expired" or "unlisted") and AUCTION_POST_ENDED (item link, true
when posted).

**Auctioning the bags: `WCAuctionPost()`** (addon/WowCompanion_Bags/AuctionPost.lua),
one item per press at the auction house, at the price scan's price for the length set:
exactly what the bags' verdict puts in Auction (`WC.BagsEval.Verdict(bag, slot) ==
'auction'`: never junk, keep, an upgrade, or held for a quest in the log
(`WC.BagsEval.ForQuest`)), still worth it if it sells (the
deposit comes back then; lost on expiry or cancel): price - the open house's cut
(`WC.BagsEval.Cut()`, 5% or 15%) >= margin x vendor and the stack gains at least `gain`
over vendoring it (`WC.BagsEval.Worth`; a no-vendor item counts vendor 0; the player's
terms in `WC.BagsEval.Rule()`, default 1.25, 2 silver and the game's shortest length
(2 h), set on the settings page's Auction rows). Give `/run WCAuctionPost()` as a
panel action (each press posts the plan's first advised item through
`WCAHPost`;
`WCAuctionPost(key)` one kind, advised or not). Each press reads the bags and prices
now: no reload. **The Companion window's Counter tab** opens on its Counter; its Sell is the same plan live
(`WC.AuctionPlan()`: to post, held back with why, posted this visit), beside each item its price
history, the sellers up now with the asking price standing among them, how many units are ahead of
it and how long they take to leave. Hold cross to post at the displayed terms. The next item takes the cursor.
Left and right step the asking price along the sellers (`WC.AuctionAsking(key)`). Triangle offers
Set up and Hold back. Set up focuses the pane's price, quantity and length. Cross on an unpriced
item opens its form, and cross on a held item puts it back. With the mouse, select the item, edit
the pane and click the named Post button. A post pressed there says its states on the row,
not in chat (`WC.Trade.Posting()`, `WC.Trade.Posted()`, `WC.Trade.PostRefusal()` read them). Its Posts lists the player's auctions (beaten,
first in line, running out; hold cross to cancel for the displayed fee), Buy what errands want (a buy
errand's limit is its own: `WCAHBuy`'s units and mean cap), the Inbox what the mail holds of the house's: point the player there
instead of reading it for them.

**Prices in the Compendium** (the Companion window's Compendium tab): an item's page shows its
price at the player's faction's house (the cheapest now and how many are up, its usual band: the
middle half of its cheapest prices over the last 14 days, how many leave a day), and History opens
its reads as a chart, one house at a time (up and down switch to the neutral one). Home's Market
row lists the player's own (bags, auctions up) and the house's items by units
leaving a day, under or over their usual band. All from Market.lua: the newest replicate scan or
snapshot of each house (`WC.Market.Latest(WC.Market.Home())` / `(WC.Market.Neutral())`,
`WC.Market.Cut(house)` 5% or 15%, `WC.House` in Engine.lua), `WC.Market.Evidence(house, id)`
(normal, sold: the typical price of units proven gone, what the player's characters bought or
cancelled left out; per day; a day of listings covered at least), `WC.Market.Series(house, id)`
and `Times(house)`. Point the player at an item's page for its history.

**The scans** (WowCompanion_Market): the player's Scan press on the Counter tab's Counter, or
one an agent gives as a panel action (`/run WCMarketScan()`: at the house, one in 15 minutes across the account, the
server's; `WC.Market.ScanWait()` the seconds left; it says why when it can't) saves each listing per house
(count, buyout, time band 1 short..4 very long); the game keeps the last 2 per house, and
the companion copies each new scan for good to %LOCALAPPDATA%\wow-companion\market\ (a
save, so after a reload or logout; read offline with `python -I tools/guard.py tools/market.py`). A
listing gone between two scans of a house before its time band could end was bought or
cancelled: an estimate of what sells, always said as one. Only listings whose time band
outlasts the gap count: two scans of a house under 2 h apart count the long and very
long ones (about 80% of listings), under 12 h the very long ones (about 20%), longer
apart nothing. Modules hear MARKET_SCAN when one is saved.
