# Trading a fund at the auction house

Read before any trading request: buying to resell, posting what was bought,
repricing, scoring the fund. `agent/money.md`'s gate applies to every number here.
**Positions live in the trade record, never the notes:** each is planned before its buy
(`WC.Trade.Plan`), changed only by a revision with its reason, closed with one, and read
back as the ledger (`WC.Trade.Ledger`): the plan, every revision, and what happened, from
the record. **The trading conversation's notes** (`player/notes-<conversation>.md`, sent
with each of its requests under "Your notes") hold what you have learned and are
watching: one dated line per lesson, each with its evidence (the position, the scans, the
measurement) and whether it was measured or inferred. Edit the lines a result changes,
add one, drop one shown wrong; never rewrite the file whole (a whole rewrite is how such
files lose what they knew). A lesson that contradicts a measured finding below, or the
playbook's, goes to the player with that measurement before you act on it.
**Only the character the player named trades** (their profile says which); never
another, whatever its gold. The design is `docs/proposals/ah-trading.md`; the
research is `docs/research/reports/Auction house trading playbook.md` and its
backtests (`docs/research/research_notes/Auction house trading playbook/backtests.md`).

## The tools (Market's Trade.lua, `WC.Trade`)

- **The fund's positions** (Ledger.lua), each a `lua` step reading back through the strip
  (`WowCompanion_Strip.Send(WC.Trade.Plan{...})`), Penny logged in:
  - `WC.Trade.Fund("First Last")` once: the character the player trades with. From then
    on its buys must fit an open plan (units and limit within it); nothing else is held
    to a plan, and no post, cancel or vendor is ever refused for one.
  - `WC.Trade.Plan{ id=, units=, limit=, target=, hours=, giveUp=, expect=, why= }`:
    units and the most you pay each (copper), the price each you mean to sell at, the
    hours by which it should be sold, the price each under which you stop holding out
    (list at the floor, or vendor), what you expect to happen (your prediction, in words
    you can check later), and why. Your own sizes and prices: decide them from the
    evidence, the fund and what you have learned. A plan made after a buy adopts the
    item's buys since its last close (the salmon).
  - `WC.Trade.Revise(pos, { target=, hours=, giveUp=, units=, limit=, expect=, why= })`:
    the change and why; the earlier plan stays in the record.
  - `WC.Trade.Close(pos, why)`: sold out, or given up.
  - `WC.Trade.Ledger("First Last")`: every open position and the last 5 closed, each
    with its plan, revisions, buys, posts (a post off the plan's target then says so),
    sales, returns, what is on the house and in the bags, and its sell-by. Your
    predictions beside what happened: read them before deciding anything about an item.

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
  there (36% gone within an hour of the scan); resets and gap-filling; **trading the
  clock** (buying evenings to sell mornings: median −3.3%, 41% of trades positive, in
  the playbook's backtest).
- **Listing**: same-price commodity listings are said to sell newest first, so the
  playbook lists at the trailing median matching the lowest ask there, not a copper
  under it (untested on Forever: the record's first sales will say).
- **Unsold at 48 h**: in 21% of dips the floor was still under the dip price 48 h
  later; the backtest valued what was left at the later floor (listed at the floor
  when that is above the vendor price, else vendored).
- Never buy what cannot be relisted in this visit's plan, and never more than the
  record says sells: the fund's whole value is its gold plus what it holds and has
  listed at each floor less the 5% cut.

## A visit

Every Horde scan kept (from any character) wakes the conversation `scan_watch` names
(settings.toml) with a companion note carrying `market.py visit`'s output: the newest
scan's age, the fund's gold, the dips sized to it, and each open position's item
history. Scans come only when the player is at the house (a Replicate scan, then the
Reload). A visit is any time the fund's gold or positions change while the newest scan is
under an hour old: the scan's wake, and as much a sale collected or a position closed
mid-visit (`market.py visit` runs again at any time; the ledger's first line gives the
fund's gold and the scan's age). Without a fresh scan, say so: dips are gone within the
hour.
1. Read the ledger (`WC.Trade.Ledger("<fund character>")` through the strip, from any
   character: the record is account wide, as of the fund's last session). For each
   position: what you expected against what happened.
2. Decide per position: hold, revise (with why), repost (a cancel and a post: count the
   lost deposit), mark down, close. Then new buys from the dips, each planned before it
   is offered, and say why each: the edge after the cut and the deposit, its days of
   buyers, how much of the fund it ties up.
3. The mailbox: `WCMailCollect()`, then the posts (the record says which lengths sell).
4. Edit the notes' lessons that this visit's results confirm or contradict.
5. Tell the player only what needs them now ("log on Penny": why, and what to press),
   and the fund: gold, plus what is held and listed at the floor less the cut, against
   the 10 g start.
