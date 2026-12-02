# Trading a fund at the auction house

Read before any trading request: buying to resell, posting what was bought,
repricing, scoring the fund. `agent/money.md`'s gate applies to every number here.
**Positions live in the trade record, never the notes:** each is planned before its buy
(`WC.Trade.Plan`), changed only by a revision with its reason, closed with one, and read
back as the ledger (`WC.Trade.Ledger`): the plan, every revision, and what happened, from
the record. **Your journal** (`player/journal-<conversation>.json`, only through
`python -I tools/journal.py`) is your own research into this market: what you believe,
each belief as the explanations you hold with their probabilities and the evidence for
them; the questions you are working on; and your predictions, each a line the scans or the
record settle, which only the tool scores (Brier, by probability band). Nobody else writes
it, and nothing in it is a rule: it is yours to grow, test and prune. A belief moves only
with a reason that cites what was seen or scored; a question closes with its answer and
evidence or is deferred with what it waits on. **The notes** (`player/notes-<conversation>.md`)
keep what the journal does not: how to read this data, how the tools behave, the player's
terms. A belief that contradicts a measured finding below, or the playbook's, goes to the
player with that measurement before you act on it.
**Only the character the player named trades** (their profile says which); never
another, whatever its gold. The design is `docs/proposals/ah-trading.md`; the
research is `docs/research/reports/Auction house trading playbook.md` and its
backtests (`docs/research/research_notes/Auction house trading playbook/backtests.md`).

## The tools (Market's Trade.lua, `WC.Trade`)

- **The fund's positions** (Ledger.lua), each a `lua` step reading back through the strip
  (`WowCompanion_Strip.Send(WC.Trade.Plan{...})`), the fund's character logged in:
  - `WC.Trade.Fund("First Last")` once: the character the player trades with. From then
    on its buys must fit an open plan (units and limit within it); nothing else is held
    to a plan, and no post, cancel or vendor is ever refused for one.
  - `WC.Trade.Plan{ id=, units=, limit=, target=, hours=, giveUp=, expect=, why=, tests= }`:
    units and the most you pay each (copper), the price each you mean to sell at, the
    hours by which it should be sold, the price each under which you stop holding out
    (list at the floor, or vendor), what you expect to happen (your prediction, in words
    you can check later), and why. Your own sizes and prices: decide them from the
    evidence, the fund and what you have learned; `tests` names the journal belief or
    prediction the position tests. A plan made after a buy adopts the item's buys since
    its last close (the salmon).
  - `WC.Trade.Revise(pos, { target=, hours=, giveUp=, units=, limit=, expect=, why= })`:
    the change and why; the earlier plan stays in the record.
  - `WC.Trade.Close(pos, why)`: sold out, or given up.
  - `WC.Trade.Ledger("First Last")`: the fund's gold, what its open positions hold at
    cost, its last buy and the newest scan's age; then every open position and the last 5
    closed, each with its plan, revisions, buys, posts (a post off the plan's target then
    says so), sales (a collected invoice is the sale), returns, what is on the house and
    in the bags, the net so far per day held, and its sell-by.
- **Your journal:** `python -I tools/journal.py show`, and its commands (its docstring):
  `belief`, `retire`, `question`, `close`, `defer`, `predict`, `brief`. `resolve` scores
  what is due (the wake runs it).

- **Read first, live:** `strip --send 'WowCompanion_Strip.Send(WC.Trade.Text(40, "<fund
  character, First Last>"))'`: that character's newest records (bought; posted with
  its each and deposit; cancelled and sold with the listing's `total`, so each is
  total / units; expired; collected), and while it is the one logged in its gold and
  listings (auction ID, units, price each, time left, sold or active). Without the
  name it reads whoever is logged in (a bank alt's record was read as the fund's,
  2026-11-29). The bags and mail: `WowCompanion_BagText()`,
  `WowCompanion_AltsText(id)`.
- **One item's history:** `python -I tools/market.py history <id> ...`: its floor and
  units listed at each of the last 30 scans, the book now, and the buyers between
  close scan pairs. Read it before calling a price high, low or a pattern.
- **The whole house:** `python -I tools/market.py board [house]` writes every item in the
  newest scan, one row each (a weapon or armour one row per version, its bonus IDs, once
  scans record them), to a file (it prints the path and the columns): its floor now
  and over 48 h and 7 days, units listed, buyers a day and their gold at the floor, days of
  buyers listed, the second price level. Read it with your own code.
- **What was bought, hour by hour:** `python -I tools/auctions.py sold <id|name> ...
  [--house Horde|Alliance|Neutral] [--hours N]` (the house defaults to the faction played: tools/game.py), from Blizzard's own auction data, fetched
  by the companion every few minutes without the game (since 2026-12-01; Blizzard's terms
  keep it 30 days). Each auction has its own ID there: one gone while its time-left band
  still had time is `early` (bought, or cancelled), with how many were relisted at once
  (a cancel and repost looks the same as a sale and a twin); `late` may have run out. By
  price, units and auctions, on all three houses. The scans' buyers above are guessed
  from listings without IDs; these are not. The raw store and its rules:
  `tools/auctions.py`'s docstring.
- **The backtested dip screen:** `python -I tools/market.py dips [house]`, from the
  archived scans: every item passing the dip rule below, with everything listed under its
  line (units, cost, and in days of buyers), its gain at the median after the cut, and
  how much more is listed between the line and the median. It needs the newest scan
  young and 12 h of scan pairs under 12 h apart. The archive itself (`market.py`'s
  `scans()`, `levels()`, `buyers()`) is there for any question of yours the tools do not
  ask.
- **The presses** (the player's; `send` nothing for them):
  - `/run WCAHBuy(itemID, units, limit)`, `limit` copper each: one press, bought only
    while the house's price is within it, else nothing and the notice says why.
    Always pass the limit for a trade.
  - `/run WCAHPost(itemID, units, each, length)`: length 1 = 2 h, 2 = 8 h (inferred),
    3 = 24 h. The notice says the deposit. It checks the price first against a look
    under 3 minutes old and refuses when anyone else lists under `each`; with none
    fresh, its first press looks and the second posts (offer it `times` 2, or look
    first yourself so one press posts).
- **One item now, no press** (while the player's character has the house open):
  `strip --send 'WC.Trade.Look(13760, function(t) WowCompanion_Strip.Send(t, 8) end)' 15`
  prints `LOOK <house> <time> <id> (<name>) ...: N listed, cheapest first: each xunits
  (ours), ...` from one search. Look before every post and buy; it is the fresh
  price, the scans are the history. Closed house: it says so.
- **Quick scans:** Auctionator's Full Scan without Replicate is kept too (QuickScan.lua;
  archived with ids ending `/quick`, under `["quick"]`): each item's floor and units
  listed, no listings, so never departures. Fine for floors between replicate scans.
  - `/run WCAHCancel(auctionID)`: says the cost; the deposit is lost; the item comes
    back by mail.
  - `/run WCMailCollect()` at a mailbox: every auction invoice's gold and items, and
    the returned posts, each recorded.
- **Several presses are an errands plan** (one press per answer): each buy an errand
  with `press={label=, macro='/run WCAHBuy(...)'}` and `done={bought={item=,count=}}`,
  the collect and each post after it (`needs=`), routed.

## Measured on Forever (2026-11-29, docs/proposals/ah-trading.md)

- **A bought commodity comes by mail** (~13 s), never the bags: buy, mailbox, post.
- A cancelled listing comes back by mail; its deposit is lost (cancel cost was 0).
- **The deposit differs per item and length**: the house names it at posting, the
  record keeps it. Score a post with that deposit, never a guess or another item's.
- Odd-copper and 1-copper unit prices post with no warning.
- Not measured: which of equal prices sells first. Read it from the record's first
  sales; until then a relist at a price others share is said to compete with them.

## What the backtests measured (our own scans, before the fund traded)

Inferences about buyers from scans, never observed sales; each is a belief to test, as
much as any of yours:

- **Dips in liquid stackables**: the floor 20 to 30% under its 48 h median, 100+ units a
  day leaving at the floor, relisted at the median: a 10 g fund ended at 20 to 32 g over
  8 days, the low end once reposts were not counted as sales. From 100 g over the same
  scans, buying a quarter, one or two days of buyers per dip, every copper put in: 107 to
  122 g, 111 to 113 g and 94 to 107 g, valued at the last floor less the cut (strict count
  first); the larger sizes made fewer, larger buys and held more unsold at the end. Within it, about
  one dip in five was lower a day later; markets that never clear (ammunition, Linen
  Bandage) showed as days of buyers at or under the relist; 36% of dips were gone
  within an hour of the scan; resets and gap-filling lost; buying evenings to sell
  mornings had a median of −3.3%, 41% of trades positive.
- **Listing**: same-price commodity listings are said to sell newest first, so the
  playbook lists at the trailing median matching the lowest ask there, not a copper
  under it (untested on Forever: the record's first sales will say).
- **Unsold at 48 h**: in 21% of dips the floor was still under the dip price 48 h
  later; the backtest valued what was left at the later floor (listed at the floor
  when that is above the vendor price, else vendored).
- The fund's whole value is its gold plus what it holds and has listed at each floor
  less the 5% cut.

## A visit

Every scan kept (from any character) wakes the conversation `scan_watch` names
(settings.toml), after its thinking time on the scan, with a companion note; `python -I
tools/market.py visit` gives your predictions now due, scored; the fund's ledger as of
the reload; your journal with the brief the thinking left. Scans
come only when the player is at the house (a Replicate scan, then the Reload). A visit is
any time the fund's gold or positions change while the newest scan is under an hour old:
the scan's wake, and as much a sale collected or a position closed mid-visit (`visit`
runs again at any time). An old scan is an old market: say so. A buy needs no scan:
`WCAHBuy`'s limit is checked against the house at the press, and a Look gives the live
price. To have the player at the house when you judge the time right, an errand with a
`due` window (agent/errands.md) puts it on their tracker, on every character (`everyone=true`).
1. What was scored and what the ledger shows against what you expected: update the
   journal from it (a belief's probabilities, with why; a question closed or deferred).
2. Then the work your questions call for, with any tool or the archive itself. Positions:
   hold, revise (with why), repost (a cancel and a post: count the lost deposit), mark
   down, close. A new position is planned before it is offered, with `tests=`, and says
   why: the edge after the cut and the deposit, its days of buyers, how much of the fund
   it puts to work (gold in no position earns nothing).
3. Before you answer, whatever you did, put what you now expect into the journal as
   predictions the next scans settle. A visit that buys nothing makes a claim about the
   market too, and it is scored like any other.
4. The mailbox: `WCMailCollect()`, then the posts (the record says which lengths sell).
5. Tell the player only what needs them now ("log on <the fund's character>": why, and what to press),
   and the fund: gold, plus what is held and listed at the floor less the cut, against
   its start.
