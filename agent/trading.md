# Trading a fund at the auction house

Read before any trading request: buying to resell, posting what was bought,
repricing, scoring the fund. `agent/money.md`'s gate applies to every number here.
**The trading conversation's notes** (`player/notes-<conversation>.md`, sent with each of
its requests under "Your notes") hold the fund now, how to read this data, the state of
the game, each item seen and the trades: rewrite them whenever the plan changes.
**Only the character the player named trades** (their profile says which); never
another, whatever its gold. The design is `docs/proposals/ah-trading.md`; the
research is `docs/research/reports/Auction house trading playbook.md` and its
backtests (`docs/research/research_notes/Auction house trading playbook/backtests.md`).

## The tools (Market's Trade.lua, `WC.Trade`)

- **Read first, live:** `strip --send 'WowCompanion_Strip.Send(WC.Trade.Text())'`:
  gold, the listings (auction ID, units, price each, time left, sold or active) as
  the house last sent them, and the newest records (bought, posted with its deposit,
  cancelled, expired, sold, collected). The bags and mail: `WowCompanion_BagText()`,
  `WowCompanion_AltsText(id)`.
- **What to buy:** `python -I tools/market.py dips Horde <gold>`, from the archived
  scans: every item passing the dip rule, sized to the gold, with the buy limit, the
  relist price, the gain after the cut, and how much is listed at or under the relist
  (in days of buyers). It needs the newest scan young (it prints its age) and 12 h of
  scan pairs under 12 h apart.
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

## The rule (backtests, our own scans)

Measured in backtests, which are inferences about buyers, never observed sales:

- **Buy dips in liquid stackables**: the floor 20 to 30% under its 48 h median, 100+
  units a day leaving at the floor, at most a quarter of a day's buyers per buy,
  relisted at the median. The 10 g backtest ended at 20 to 32 g over 8 days, the low
  end once reposts were not counted as sales (the tool leaves them out).
- **What lost**: floors that keep falling (about one dip in five is lower a day
  later); markets that never clear (ammunition, Linen Bandage: the tool's "days of
  buyers" at or under the relist shows the wall); dips taken before the player gets
  there (36% gone within an hour of the scan); resets and gap-filling.
- Never buy what cannot be relisted in this visit's plan, and never more than the
  record says sells: the fund's whole value is its gold plus what it holds and has
  listed at each floor less the 5% cut.

## A visit

Every Horde scan kept (from any character) wakes the conversation `scan_watch` names
(settings.toml) with a companion note: read it against the notes, update them, and
tell the player only what needs them now ("log on Penny": why, and what to press).

1. At the house: the player runs a full scan (Auctionator, Replicate Scan on), then
   the Reload. Without a fresh scan, say so and stop: the dips are an hour old at most.
2. Read `WC.Trade.Text()` and run the dips tool with the fund's gold.
3. Choose, and say why each: the edge after the cut and the deposit, its days of
   buyers, how many of the gold it ties up. Offer the buys as a plan, each with its limit.
4. The mailbox: `WCMailCollect()`. Back at the house: post each at its relist price,
   2 h unless the record shows it does not sell in 2 h.
5. Next visit: the record says what sold, expired and was collected; reprice only what
   is no longer the floor, as a cancel and a post, counting the lost deposit.
6. Tell the score each visit: gold now, held and listed at floor less the cut, against
   the 10 g start.
