# Trading at the auction house: one buy, one post, one record

Proposal, 2026-11-29. Built the same day (Market's `Trade.lua`), with the
differences under "As built". The case it is built for: the player gives an agent
10 gold on a new level 1 character with no professions, and the agent picks every
buy and sale. The research behind it (strategy, backtests on our scans, what the loop
lacks) is in the source repository only:
`player/research/reports/Auction house trading playbook.md`.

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
  It needs a post at a price the agent chooses, which nothing does today.
- **A level 1 Horde character has a 16-slot backpack** and reaches only Horde's
  house. A buy is relisted in the same visit, and what waits for a price waits in
  the mail (30 days).
- **The character is the fund.** Its gold and bags are its own, so no fund is
  kept apart inside the player's gold: the score is its gold, plus what it holds
  and has listed, valued at each floor less the cut.

## Today's pieces, and why they get replaced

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

All of it lives in `WowCompanion_Market` (the house's data already lives there);
the Agent, the Bags' plan, the Prices tab and the keyboard become its callers.

1. **One buy: `WC.Trade.Buy(itemID, units, limit)`.** The press starts the
   purchase; a commodity's quote is confirmed by code only if its unit price is at
   most `limit`, else cancelled and said. A per-listing item (gear) is one listing:
   the first press finds the cheapest buyout, the second bids if it is under
   `limit`. `WCAHBuy`, `WCPriceBuy` and the keyboard's buy are removed; their
   callers pass a limit (the keyboard's is the quote it showed).
2. **One post: the press `WCAHPost(item, units, unitPrice, length)`** (built:
   PostModel.lua, 2026-12-02). Exactly what the caller asks, after the checks
   Blizzard's sell frame makes, the deposit said first; sent once and outstanding
   until the house answers or closes; the house's warning waits for the same press
   again. The bags' plan keeps choosing what and at what price and presses it.
3. **Our listings and cancel.** `WC.Trade.Listings()` asks the house
   (`QueryOwnedAuctions`) and returns each listing with its price, units, time left
   and whether it is still the floor (from the last search or scan). A cancel press
   (`WC.Trade.Cancel(auctionID)`) says its cost first (`GetCancelCost`). A
   reprice is a cancel and a post.
4. **One mail press: `WCMailCollect()` (now `WC.Mail.Collect`, Mail.lua).** At an open mailbox it takes every
   auction house mail: sale gold (reading each invoice first), expired and
   cancelled returns, purchases if they come by mail. `WCMailTake` (Errands)
   becomes a filter on the same taking loop rather than a second one.
5. **One record: `WowCompanionMarketDB.trades[character]`**, forward only, one
   line per event: bought (units, total), posted (auction, units, unit price,
   hours, deposit), cancelled (units, cost), expired, sold (from the mail's
   invoice: price, cut). Everything else is read from it: what an item cost (its
   average), what has sold and for how much (the first real sale prices we will
   have, which check the scans' inferred sales), the score. It replaces the
   three records above: Market subtracts the player's own trades since a scan from
   it, `AuctionLength` reads sold and expired per length from it, and the
   `WCAHBuyEach` list asks it what was bought.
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
- `AUCTION_CANCELED`'s argument is not the auction ID (0 during a purchase, 114 on the
  real cancel of 278050293): the record keys a cancel on what was asked, not the event.
- `AUCTION_HOUSE_AUCTION_CREATED` gives the auction ID; money read in that handler has
  not yet dropped by the deposit.
- `TakeInboxMoney(i)` from a timer (no press behind it) took a mail's money (+1 copper,
  an alt's mail): Collect() needs no press for money. Mail indexes shift as mails go.
- Still open: the fill order (ours at 1 copper sat behind ~4,000 others): read from the
  record's first real sales, it does not hold up the build.

## As built, 2026-11-29

- The presses keep short global names (`WCAHBuy`, `WCAHBuyEach`, `WCAHPost`,
  `WCAHCancel`, `WCMailCollect`), all `WC.Trade`'s; `WCPriceBuy` stays as the Prices
  tab's press of a tier and calls `WC.Trade.Buy` with the deal's limit.
- `Post` takes the length as the house does, 1..3, not hours (lengths are 2 h/8 h/24 h).
- The keyboard's quantity buy stays its own: Simple Controller: Keyboard needs nothing
  of ours, and it buys the quote it showed. Its purchases reach the record through
  `OnBought(id, units, total)`.
- `Listings()` returns the house's last answer; it is asked as the house opens and
  after each post and cancel.
- Collect takes, beside every invoice's gold and items, only what the record says the
  house owes by mail (bought, cancelled, expired, less collected): nothing tells a
  returned post's mail apart but its sender's name.
- A purchase of a listing seen in a search is recorded whoever made it (Blizzard's
  window too); a cancel only when ours.
