# Trading at the auction house

Read before any trading request: buying to resell, posting what was bought,
repricing, scoring what trading made. `agent/money.md`'s gate applies to every number here.
**What happened lives in the trade record, never the notes:** every buy, post, cancel,
sale and collected invoice (`WC.Trade.Text`). **Your journal** (`player/journal-<conversation>.json`, only through
`python -I tools/guard.py tools/journal.py`) is your own research into this market: what you believe,
each belief as the explanations you hold with their probabilities and the evidence for
them; the questions you are working on; and your predictions, each a line the scans or the
record settle, which only the tool scores (Brier, by probability band). Nobody else writes
it, and nothing in it is a rule: it is yours to grow, test and prune. A belief moves only
with a reason that cites what was seen or scored; a question closes with its answer and
evidence or is deferred with what it waits on. What you learn about making gold goes in
the money journal too, every conversation's (`--of money`, `money.md`). **The notes** (`player/notes-<conversation>.md`)
keep what the journal does not: how to read this data, how the tools behave, the player's
terms. A belief that contradicts a measured finding below, or one in this player's
findings (player/findings.md, Trading), goes to the player with that measurement before
you act on it.
**Only the character the player named trades** (their profile says which); never
another, whatever its gold.

## The tools (Market's Trade.lua, `WC.Trade`)

**Money is coins, each named** (3s10c, 6g20s46c, 75c) in every text of ours and every tool's
output: the record, a Look, the notices, `market.py`, `auctions.py`, `journal.py`'s floors. A number with no coin on it is never money. The numbers our Lua and the
presses take and give are copper (a press's `limit` and `each`, a Look's
rows' `each`, the record's fields, a scan's `buyout`), and a file's column of copper ends in
`_copper`. `WC.Trade.Coins(copper)` says copper in coins in a `lua` step, `game.money(copper)`
in Python (tools/game.py).

- **Your journal:** `python -I tools/guard.py tools/journal.py show`, and its commands (its docstring):
  `belief`, `retire`, `question`, `close`, `defer`, `predict`, `brief`. `resolve` scores
  what is due (the wake runs it).

- **Read first, live:** `strip --send 'WowCompanion_Strip.Send(WC.Trade.Text(40, "<the trading
  character, First Last>"))'`: that character's newest records (bought; posted with
  its each and deposit; cancelled and sold with the listing's `total`, so each is
  total / units; expired; unlisted, a listing a later list of the house's no longer had:
  sold out or cancelled in Blizzard's window; collected), and while it is the one logged in its gold and
  listings (auction ID, units, price each, time left, sold or active). Without the
  name it reads whoever is logged in, which may not be the one that trades. The bags: `WowCompanion_ExportText("bag contents")`.
- **One item's history:** `python -I tools/guard.py tools/market.py history <id> ...`: its floor and
  units listed at each of the last 30 scans, the book now, and the buyers between
  close scan pairs. Read it before calling a price high, low or a pattern.
- **The whole house:** `python -I tools/guard.py tools/market.py board [house]` writes every item in the
  newest scan, one row each (a weapon or armour one row per version, its bonus IDs, once
  scans record them), to a file (it prints the path and the columns; money in copper, those
  columns ending `_copper`): its floor now and over 48 h and 7 days, units listed, buyers a
  day and their copper a day at the floor, days of
  buyers listed, the second price level, and from Blizzard's data (below) the last 24 h's
  units a day by side, `filled_day`, `cheap_day`, `dear_day`, `alone_day`, and the mean and
  median price of filled and cheap (`bc_mean_copper`, `bc_median_copper`). Read it with your own code.
- **What left, hour by hour:** `python -I tools/guard.py tools/auctions.py gone <id|name> ...
  [--house Horde|Alliance|Neutral] [--hours N]` (the house defaults to the faction played: tools/game.py), from Blizzard's own auction data, fetched
  by the companion every few minutes without the game (since 2026-12-01; Blizzard's terms
  keep it 30 days). Each auction has its own ID there: one gone while its time-left band
  still had time is `early` (bought, or cancelled), split by side: `filled`, units bought
  out of an auction that stayed (its quantity falls only by a purchase); `cheap`, gone at
  or under the cheapest auction of the item that stayed through the pair (buy-consistent:
  the house fills the cheapest first, though a cancel at the floor looks the same);
  `dear`, gone above a cheaper one that stayed (a commodity's was cancelled, never bought;
  an item that is not a commodity is picked by its buyer, so it proves nothing there);
  `alone`, gone with none of the item staying to compare; `late` may have run out. By price, units and
  auctions, on all three houses. The scans' buyers above are guessed
  from listings without IDs; these are not. The raw store and its rules:
  `tools/auctions.py`'s docstring.
- **Dips under the median:** `python -I tools/guard.py tools/market.py dips [house]`, from the
  archived scans: every item passing the dip rule (its floor well under its 48 h
  median, with enough units a day leaving at the floor; the numbers are in
  `market.py`), with everything listed under its line (units, cost, and in days of
  buyers), its gain at the median after the cut, and
  how much more is listed between the line and the median. It needs the newest scan
  young and 12 h of scan pairs under 12 h apart. The archive itself (`market.py`'s
  `scans()`, `levels()`, `buyers()`) is there for any question of yours the tools do not
  ask.
- **The scans include Blizzard's snapshots** (ids `api:<house>@<time>`), about hourly,
  for the 48 h before each house's newest: every tool above reads them beside the game's
  scans. Each is the house at some moment between the fetch before it and its own
  (`taken`); its bands table holds each band's least time left less that lag.
- **The presses** (the player's; `send` nothing for them). Bids, buys, posts, cancellations and mail are errands
  (errands.md), each pressed by its own press, made from its terms; there is no macro for them:
  - A buy, `done={bought={item=,count=,limit=}}`, `limit` copper each: one press, bought only
    while the house's price is within it, else nothing and the step says why.
    Always give the limit for a trade.
  - A post, `done={posted={item=,count=,each=,length=}}`, the one way to post: length 1 = 2 h,
    2 = 8 h (inferred), 3 = 24 h. It first checks what Blizzard's sell frame checks
    (the house takes the item; the game says whether it sells by quantity; units within
    `C_AuctionHouse.GetAvailablePostCount`; the deposit named and affordable; the
    throttle ready) and sends nothing when one fails, saying which. The notice says the
    deposit and the price against the cheapest other listing in a look under 3 minutes
    old ("1s24c each, above the cheapest at 69c (x40)"); the step reads the listings as it is
    selected, and its press posts against a look under 3 minutes old. A post is sent once and stays outstanding until the house answers or closes:
    presses meanwhile send nothing. A warning from the house (the coming maintenance)
    waits for the same press again.
  - A bid, `done={bid={auction=auctionID,item=id,amount=copper}}`, names the listing and the
    amount. Its press shows the buyout price if the amount reaches it.
  - Cancelling is a cancel errand's own press (errands.md; no macro): it says the cost; the
    deposit is lost; the item comes back by mail. The record's `cancelled` line carries `by`
    as a buy's and a post's do.
  - `done={collected={source='auction'}}` at a mailbox: every auction invoice's gold and items, and
    the returned posts, each recorded.
  - **The record of each post:** `post` lines with its number and `step` (sent, with
    the facts it was sent with; pressed; event: what the house, the throttle, UI errors
    and system lines said; confirmed; then created, failed or closed), and a `posted`
    line per auction made. `WC.Trade.PostTrace()` reads the last post's lines.
- **Items now, no press** (while the player's character has the house open):
  `strip --look 13760 13932` prints, a line each, `LOOK <house> <time> <id> (<name>) ...:
  N listed, ...; each, cheapest first: 3s10c x20 (ours), ... (read N s ago)` from Market's own
  read of the house (auction.md, Live listings). What our pages already read, with no new
  read: `strip --send 'WowCompanion_Strip.Send(WC.Trade.LiveText(13760))'`. Look before every
  post and buy; it is the fresh price, the scans are the history. Closed house: it says so.
- **Several presses are an errands plan**: each buy an errand with
  `done={bought={item=,count=,limit=}}`, the collect (`done={have=...}`) and each post
  (`done={posted={item=,count=,each=,length=}}`) after it (`needs=`), routed; listings to take
  down, `done={cancelled={item=,auctions={...}}}` (errands.md).

## Measured on Forever (2026-11-29)

- **A bought commodity comes by mail** (~13 s), never the bags: buy, mailbox, post.
- A cancelled listing comes back by mail; its deposit is lost (cancel cost was 0).
- **The deposit differs per item and length, and is read, never inferred**: while the
  house is open it quotes one live for any item, units and length
  (`C_AuctionHouse.CalculateCommodityDeposit(itemID, length, units)`, or
  `CalculateItemDeposit(itemLocation, length, units)` for an item that is not a
  commodity), and every post through `WC.Trade` keeps the deposit charged in the trade
  record (`posted ... deposit`). Score a post with those, never a guess or another item's.
- Odd-copper and 1-copper unit prices post with no warning.
- Not measured: which of equal prices sells first. Read it from the record's first
  sales; until then a relist at a price others share is said to compete with them.

## What trading is worth

The trading character's gold plus what it holds and has listed at each floor less the house's cut.

## A visit

Blizzard's hourly snapshot reaches the conversation `scan_watch` names (settings.toml):
a planning session (thinking time, then a turn) when 6 hours have passed since the last,
else only the peek (`player/tools/scanpeek.py`, when the player has one), which wakes the
conversation with a plain note naming why (a buy worth a trip, a lot gone or lapsing, a
time planned in its wake_at file) or not at all. On a planning visit, `python -I tools/guard.py
tools/market.py visit` gives your predictions now due, scored, and your journal with the
brief the thinking left. Scans
come only when the player is at the house (a Replicate scan, then the Reload). A visit is
any time the trading character's gold or holdings change while the newest scan is under an
hour old: the scan's wake, and as much a sale collected mid-visit (`visit`
runs again at any time). An old scan is an old market: say so. A buy needs no scan:
a buy errand's limit is checked against the house at the press, and a Look gives the live
price. To have the player at the house when you judge the time right, an errand with a
`due` window (agent/errands.md) puts it on their tracker, on every character (`everyone=true`).
1. What was scored and what the record shows against what you expected: update the
   journal from it (a belief's probabilities, with why; a question closed or deferred).
2. Then the work your questions call for, with any tool or the archive itself. What is
   held: hold, repost (a cancel and a post: count the lost deposit), mark down. A new buy
   says why: the edge after the cut and the deposit, its days of buyers, how much of the
   gold it puts to work (gold held idle earns nothing).
3. Before you answer, whatever you did, put what you now expect into the journal as
   predictions the next scans settle. A visit that buys nothing makes a claim about the
   market too, and it is scored like any other.
4. Collect auction mail at the mailbox, then post (the record says which lengths sell).
5. Tell the player only what needs them now ("log on <the trading character>": why, and what to
   press), and what trading is worth: gold, plus what is held and listed at the floor less the
   cut.
