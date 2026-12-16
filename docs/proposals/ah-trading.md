# Trading at the auction house

Proposal, 2026-11-29. Built the same day (Market's `Trade.lua`), with the
differences under "As built". The case it is built for: the player gives an agent
10 gold on a new level 1 character with no professions, and the agent picks every
buy and sale. The research behind it (strategy, backtests on our scans, what the loop
lacks) is in the source repository only:
`player/research/reports/Auction house trading playbook.md`.

## One queue per visit

Market owns the requests to the house in `HouseQueue.lua`. This includes full
scans, the controller keyboard's searches and buys, lookups and their next
batches, owned auctions, bids, quotes and their confirmation or return, posts
and their confirmation, buyouts, bids and cancellations.

- Pressing down on a Counter or Errands trade reserves the next turn. An
  already sent request must finish. While the player holds, no waiting read
  can go first. Release checks the displayed terms again. Releasing early,
  changing terms or abandoning the hold spends nothing. An ordinary click or
  macro that cannot send on release needs another press. The client requires
  hardware input for `PlaceBid`, `StartCommoditiesPurchase`, posting and cancelling
  ([API inventory](../api-surface.tsv)). Saving one of those calls for a
  later event would lose the hardware input.
- Returning a commodity quote expects no response. A withdrawn price request
  still owns its reply. A confirmation under already authorized terms runs
  before reads, only while the quote is valid. A warning answers the post.
  Confirmation needs a new press on the same offer in the same visit.
  A warning after close or after confirmation withdraws the offer.
  If the terms fail the check before confirmation, Market returns the quote.
- Scan and keyboard Search can wait for dispatch ahead of background reads.
  The scan cooldown starts at dispatch. The ordinary read order is owned
  auctions, bids, further item search batches, item searches and browses.
  A request for more item or commodity results can return a complete list
  immediately. No event is required in that case.
- Readiness of the throttle cannot settle a send. A matching answer, a
  reported drop or `AUCTION_HOUSE_SHOW_ERROR` settles the one outstanding
  request. Waiting callers can get a timeout while that request still owns
  the next reply. An expired search cannot supply a new order's book.
  Once a reply settles a request, a client read error ends its callers
  immediately. They can retry the same item.
  The last bids query to fail or time out restores the saved list's
  completeness and notifies readers if the list was complete.
  Reopen the house if it stays silent.
- A full bids list can confirm a pending bid by auction, item, bidder and
  amount. A full owned list can prove that a listing has gone. Without a
  matching cancellation receipt its disappearance alone proves neither a
  cancellation nor a fee. A listing still up cannot prove a refusal.
  Only explicit sold rows add sales. Market records increases over the
  quantity already observed for that auction. Sold rows can disappear
  when proceeds are mailed, so this can undercount sales. A sellout needs
  sold rows covering the whole known stack, including earlier sales.
  An unchanged sold row beside a vanished remainder leaves it `unlisted`.
- Combat blocks new sends. Market invalidates listings on a post, cancel
  or expiry and resumes its refreshes and quote returns when Core reports
  the restrictions lifted. Closing discards that visit's deferred work.
  Market can still read a full list of the same
  character's auctions at the same house. If restrictions hide the rows,
  Posts shows “Not checked” and Market asks again when restrictions lift.
  With a cancellation or bid outstanding, Market checks the client's
  list again because the press still owns the next reply. A restricted
  completeness check leaves an owned query outstanding until a full
  result, an error or close, even if the caller times out.
- Closing discards waiting work and reads. Sent buys, bids, posts and
  cancellations still accept replies while closed. Reopening ends any left
  as unconfirmed, releases Busy and requests fresh listings and bids.
  Check listings, bids or mail before repeating a trade. An unknown outcome
  earns no receipt or press failure. Sell reports it even after its rows reset.

### Traffic outside Market

Counter's `AuctionHouse.lua` uses `StandIn` to hide the still-shown Blizzard
window outside combat. Blizzard's scripts still run. In
`Blizzard_AuctionHouseUI/Shared`, the auction frame issues searches, refreshes,
owned and bids queries. The results lists and buy and sell frames can fetch
more rows. Using a bag item can reach the Sell slot before Counter unlocks
the item and opens Sell. In combat or without the replacement, the player
can use Blizzard's window directly. Its dialogs, sell frames and other
addons can all call the house outside Market.

The standalone controller keyboard sends
directly only when Market is absent. Closing the interaction itself goes
straight to Blizzard so it can end a visit even with a request out.

The [event signatures](../api-1.60.1-signatures.txt) provide no sender or
request serial. Market ignores mismatched keys and auction IDs, treats
unsolicited lists as observations and never infers a purchase from an
unmatched completion. A completion can also mean a bid. An outside, duplicate or late
reply compatible with a new request, including a generic error or drop, is
indistinguishable from its own reply. It will reach that request. Avoid
using another auction client concurrently. HouseLog keeps the raw timeline
and the queue's settlements for comparison.

## What is true

- **The agent decides; the player presses.** Starting a purchase, posting and
  cancelling need a hardware press (`docs/api-surface.tsv`). Confirming a commodity
  purchase, asking for our own listings and taking mail do not. Each needs the
  house or the mailbox open, so the agent trades only during the player's visits.
- **A full scan is once per 15 minutes per account** (measured, commit 15a1024).
  A scan reaches the PC at a reload. About a third of the dips the backtest
  bought were gone within the hour, so a visit is: scan, reload, the agent
  reads, the player presses.
- **The one strategy that paid in every variant is buying dips** (backtests.md):
  a floor 20 to 30% under its 48-hour median, on items with 100 or more units a
  day leaving, at most a quarter of a day's sales per buy, relisted at the median.
- **A level 1 Horde character has a 16-slot backpack** and reaches only Horde's
  house. A buy is relisted in the same visit, and what waits for a price waits in
  the mail (30 days).
- **The character is the fund.** Its gold and bags are its own, so no fund is
  kept apart inside the player's gold: the score is its gold, plus what it holds
  and has listed, valued at each floor less the cut.

## Before the trading record

Three buy paths: `WCAHBuy` (Agent's `AuctionSearch.lua`; two presses, no cap),
`WCPriceBuy` (`PricesTab.lua`; one press, code confirms under a cap), and the
keyboard's quantity box (`SimpleController_Keyboard/Keyboard.lua`, "Done prices,
Done again buys"). One post path at a price that is not the caller's
(`WCAuctionPost`, Auctionator's price). Three partial records of the same events,
none with a price: `WowCompanionAgentDB.bought` (flags), Market's per-scan
`bought`/`cancelled` (erased at the next scan), and `WowCompanionBagsDB.results`
(sold/expired counts per length). Each is one more copy of "what happened at the
house", which is how they came to disagree about prices: none kept one.

## The design

Market supplies the trading operations used by Counter, Errands and the
controller keyboard.

1. **Purchases and bids.** `WC.Trade.Buy` starts a commodity purchase. A
   displayed total authorizes only that total. A limit caps average unit
   cost. A different quote within the cap needs a new press if the player
   reviewed a specific total. `BuyListing` buys one reviewed auction.
   `Bid` pays at most the buyout if the bid reaches it.
2. **Posting.** `WC.Trade.Post` checks the item, quantity, listing data and
   deposit, then sends once. A warning requires another press on the same
   offer. A submitted post stays outstanding until answered or the next opening.
3. **Listings and cancellation.** `WC.Trade.AskOwned()` queues the request.
   `WC.Trade.Listings()` returns the last rows and their completeness.
   A cancellation rechecks the active listing and fee at release. Repricing
   requires a cancel and a post.
4. **One mail collection loop.** At an open mailbox an auction collection errand takes sale gold
   after reading each invoice, outbid refunds, returns and purchases. A carry errand filters the
   same loop to attachments its bags still need.
5. **One record: `WowCompanionMarketDB.trades[character]`**, forward only, one
   line per event: bought (units, total), posted (auction, units, unit price,
   hours, deposit), cancelled (units, cost), expired, sold (from the mail's
   invoice: price, cut). Everything else is read from it: what an item cost (its
   average), what has sold and for how much (the first real sale prices we will
   have, which check the scans' inferred sales), the score. It replaces the
   three records above: Market subtracts the player's own trades since a scan from
   it and `AuctionLength` reads sold and expired per length from it.
6. **The agent's eyes: `python -I tools/guard.py tools/market.py dips [house]`**, the backtest's
   dip rule and its sales measure (the cheapest-first test, units that provably
   left) moved from the scratchpad into the tool. The agent runs it after the
   visit's reload and offers the buys as presses, each with its limit.
7. **The agent's playbook: `agent/trading.md`**, the report's rules as the agent
   follows them, read only on a trading request (one line in `rules.md` points to
   it; it is not sent with every request). It names what was measured and what is
   a source's claim, so the agent knows which rules to test.

## To measure first, at the house, before building

Each changes the design if it comes out the other way:

- **The minimum deposit**: 1 copper (Wowhead, Nov 17) or 1 silver. At 1 silver a
  lost deposit is most of a small dip's edge, and reposting stops paying.
  Measured 2026-11-29: Sunscale Feather (vendor 0) asks 1 copper at every length.
  **Deposits differ per item** (the player, 2026-11-29: they scale with the item's
  vendor price and the length), so one item's floor is not a rule: the trader asks
  `CalculateCommodityDeposit` / `CalculateItemDeposit` for each item and length,
  every time, and scores a trade with that deposit.
- **Where a bought commodity goes**: the bags or the mail. A guide and our own
  notice disagree. By mail, a buy cannot be relisted in the same visit without
  the mailbox.
- **Where a cancelled listing goes**: on retail, the mail. Then a reprice is
  cancel, mailbox, post.
- **Whether our code can `QueryOwnedAuctions` and `TakeInboxMoney`** on Forever
  (`api-surface.tsv` says neither needs a press; never run).
- **Whether a copper unit price posts** (retail refused them; Forever's scans
  have them).
- **Fill order**: cheapest first, and newest first at one price. The backtest
  assumed it; one buy of a few units against a wall of ours settles it.

Each is one small throwaway trial on the challenge character, with the taint log
on, read from its result and `taint.log`.

## Left out

Crafting, cooldowns and the Neutral house (a level 1 has none and cannot reach
it); resets (lost 4 to 31% in the backtest); vendor flips (about 2.6g a day for
the whole house). The agent may still find them; nothing is built for them.

## Measured, 2026-11-29 (the fund's character, level 1, Orgrimmar; Sunscale Feather, vendor 0)

- Deposit: 1 copper per post at every length (money 99997 to 99994 over three posts);
  `CalculateCommodityDeposit` said 1 beforehand. Per item, so asked every time.
- A bought commodity comes **by mail** (pending mail at once, in the inbox ~13 s later),
  never the bags: a buy is relisted only after a mailbox visit.
- A cancelled commodity goes **to the mail** too (pending mail at the cancel; the bags
  did not get it back). `GetCancelCost` 0 here; the deposit is not returned.
- Odd-copper (7) and 1-copper unit prices post with no warning.
- `QueryOwnedAuctions` from a timer (no press behind it) answers with
  `OWNED_AUCTIONS_UPDATED` (each fires twice): Listings() needs no press.
- Lengths 1 and 3 gave 7199 s and 86399 s left: **2 h and 24 h** (2 presumably 8 h),
  not 12/24/48.
- `AUCTION_CANCELED` gave 0 during a purchase and 114 when cancelling auction
  278050293. The [API signature](../api-1.60.1-signatures.txt) calls the argument
  `auctionID`. Trade records a cancellation and its cost only when the argument
  matches the pending auction. A missing listing alone leaves the cause unknown.
- `AUCTION_HOUSE_AUCTION_CREATED` gives the auction ID; money read in that handler has
  not yet dropped by the deposit.
- `TakeInboxMoney(i)` from a timer (no press behind it) took a mail's money (+1 copper,
  an alt's mail): Collect() needs no press for money. Mail indexes shift as mails go.
- Still open: the fill order (ours at 1 copper sat behind ~4,000 others): read from the
  record's first real sales, it does not hold up the build.

## As built, 2026-11-29

- `Post` takes the length as the house does, 1..3, not hours (lengths are 2 h/8 h/24 h).
- `Listings()` returns the house's last answer; it is asked as the house opens and
  after each post and cancel.
- Collect takes, beside every invoice's gold and items, only what the record says the
  house owes by mail (bought, cancelled, expired, less collected): nothing tells a
  returned post's mail apart but its sender's name.
- A completion for a listing records the terms of the pending bid or buyout
  on that auction. A win notification naming an open bid records a win.
