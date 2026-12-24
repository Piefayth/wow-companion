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
our own wrappers of them (`WC.Trade.Look`, `Browse`, `Buy`, `BuyListing`, `Post`,
`Cancel`, `WC.Market.Scan`) are refused there (Sandbox.lua): acting is the player's press,
and a query sent from agent code went unanswered and held the house's message throttle
until the game was quit, every press at the house refused (2026-12-05; the same query from
addon code was answered). `C_Mail` is refused.

**Live listings** (what the house lists now; a scan or Blizzard's hourly snapshot is a past
moment). Our pages read the house as the player uses them (Sell's row under the cursor,
a Buy page, Buy's shelves and Find, a recipe page's missing materials), one query at a time, and what they read is kept:
- `game_read` in `lua` mode with `WC.Trade.LiveText(itemID)` asks the house
  nothing: the newest look of that item at that house (default the house open, else the
  player's faction's), when it was read and how long ago, every unit the house listed, and its
  15 cheapest price levels as read (`3s10c x20`: each, in coins, and units; what only the player or
  their account sells marked `(ours)`, never an item's row with other sellers in it; a deep ladder is read a few
  batches deep, `full` false in the table); then what this visit's browses saw of it (units up,
  the cheapest each); "never read by our pages" when neither.
  A look is dropped once a purchase, post or cancel of ours changed that item's listings.
- `game_read` with `mode:"look"` and `items` (1-12 IDs) has Market read those
  items at the house now and prints the same text for each when its read has ended, with why
  first when it could not be read (the house closed, no answer in 5 s,
  or no dispatch within 10 s). These are caller deadlines. A timed-out
  send still owns its reply. Market sends one request at a time, with player
  holds ahead of waiting reads. A house error ends the current request.
  A reply that the client cannot read ends that read's callers. Market
  resumes its own refreshes and unused quote returns when restrictions lift.
  If the house never answers, close and reopen it. Avoid using another auction
  window or addon at the same time. Compatible replies carry no sender ID. The player's character must
  have the house open for a read.

**Trading is Market's Trade.lua (`WC.Trade`), one buy, post and cancel, each recorded,
and the mailbox Market's Mail.lua (`WC.Mail`, each auction take recorded)**. Use `game_read`
in `lua` mode with `WC.Trade.Text(40, "First Last")` for that character's record, gold and listings
while logged in. Use the same mode for the getters below.
Buying, posting and cancelling are errands (errands.md). The `bought`, `posted` and
`cancelled` conditions carry their terms, and each errand's own press acts on them (there is no buy, post
or cancel macro); a panel shows one by its address, `errand:<id>`. A buy's `limit` (copper each, the
mean of what one press buys) is checked against the house's quote at the press, else nothing and
why. A commodity (leather, cloth, herbs) takes any quantity; any other item (gear, revealed writs)
is one listing at a time, its cheapest buyout of every version, quoted by its own link; of like
auctions the house gives as one row, a press buys one at the price of one. A post
(length 1..3, 2 h/8 h/24 h) makes Blizzard's sell-frame checks first; its deposit and its price
against the cheapest other listing are shown. Sent trades can still be answered
while closed. Reopening ends unanswered trades as unknown. Check listings,
bids or mail before repeating one (trading.md).
A bid errand names one auction from a live look, e.g. `{"done":{"bid":{"auction":98765,"item":13760,"amount":310}}}`.
Its press shows the exact bid or, when the amount reaches the buyout, the buyout price. A matching
confirmed bid or a purchase of that auction within the amount completes it. The bids still open and their sum are `WC.Trade.OpenBids()` (from the record: a bid is over at a
`bidEnd`, outbid: only what names its auction ends it; one nothing names again is `over` once no auction
of its time can still run, its outcome not seen, or at a `bought` naming its auction, won); the house's own list of
them as last read, each the player's or another's high bid, is `WC.Trade.Bids()` (our files ask the
house for it as it opens and after each bid). At a mailbox, a `{"done":{"collected":{"source":"auction"}}}` errand takes the auction invoices, refunds and returned posts. Modules hear AH_BOUGHT (itemID and quantity for a confirmed purchase through Market) and
AUCTION_POSTED (the `posted` record with `auction`, `id`, `units`, `each`, `bid`, `length` and `by`), AH_GONE (auctionID, itemID, how: a listing of
the player's off the house, "cancelled" by our press, "sold", "expired" or "unlisted") and AUCTION_POST_ENDED (the post, with `how`
set to `created`, `failed`, `withdrawn` or `unknown`).
A sale of part of a stack leaves the rest active. Only sold rows covering
the known stack establish a sellout. Treat `unlisted` as gone with the
reason unknown.

**Auctioning the bags: `WCAuctionPost()`** (addon/WowCompanion_Counter/AuctionPost.lua),
one item per press at the auction house, using the scanned price, configured duration and bags' Auction verdict. Junk, upgrades, items marked to keep and quest items
are held back. An advised stack must beat the vendor value by the configured margin
and gain after the house cut (default margin 1.25, gain 2 silver, shortest duration
(2 h), set on the settings page's Auction rows). Give `/run WCAuctionPost()` as a
panel action to offer the first advised item. `WCAuctionPost(key)` selects one
kind, advised or not. Each press checks the current bags and prices. A missing
book needs a read first. If the house is busy, wait for its answer and press
again. A posting warning requires confirmation on the same offer during
that visit. A warning received after closing withdraws the offer. Check
the post's recorded outcome before advising another press.

**The Companion window's Counter tab** opens on its Counter; its Sell is the same plan live
(`WC.AuctionPlan()`: to post, held back with why, posted this visit), beside each item its price
history, the sellers up now with the asking price standing among them, how many units are ahead of
it and how long they take to leave. Hold cross to post at the displayed terms. The next item takes the cursor.
Left and right step the asking price along the sellers. Triangle offers
Set up and Hold back. Set up focuses the pane's price, quantity and length. Cross on an unpriced
item opens its form, and cross on a held item puts it back. With the mouse, select the item, edit
the pane and click the named Post button. A post pressed there says its states on the row,
and `WC.Trade.PostTrace()` gives the last post's record. Posts lists the player's auctions (beaten,
first in line, running out; hold cross to cancel for the displayed fee), Buy the house's items to browse and
what was bought this visit, and the Inbox what the mail holds of the house's. The player can press an errand
on the Errands tab or on its row in an agent panel.

**Prices in the Compendium** (the Companion window's Compendium tab): an item's page shows its
price at the player's faction's house (the cheapest now and how many are up, its usual band: the
middle half of its cheapest prices over the last 14 days, how many leave a day), and History opens
its reads as a chart, one house at a time (up and down switch to the neutral one). Home's Market
row lists the player's own (bags, auctions up) and the house's items by units
leaving a day, under or over their usual band. Use `game_read` in `market_evidence` mode
with `house` and `item` for typical prices and estimated departures per day. The player's
own buys and cancellations are excluded. Use `market_query` with `history` for scans.

**The scans** (WowCompanion_Market): the player's Scan press on the Counter tab's Counter, or
one an agent gives as a panel action (`/run WCMarketScan()`: at the house, one in 15 minutes across the account, the
server's; `WC.Market.ScanWait()` the seconds left; it says why when it can't) saves each listing per house
(count, buyout, time band 1 short..4 very long); the game keeps the last 2 per house, and
the companion copies each new scan for good to %LOCALAPPDATA%\wow-companion\market\ (a
save, so after a reload or logout; read offline with `market_query`). A
listing gone between two scans of a house before its time band could end was bought or
cancelled: an estimate of what sells, always said as one. Only listings whose time band
outlasts the gap count: two scans of a house under 2 h apart count the long and very
long ones (about 80% of listings), under 12 h the very long ones (about 20%), longer
apart nothing. Modules hear MARKET_SCAN when one is saved.
