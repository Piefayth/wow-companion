# What the in-game agent can do on the auction house today, and what a 10 g trading loop still needs

Researched 2026-11-29 by reading code (branch `probe-windows-findings`, working tree as found), with the web used only for Forever's game mechanics. "The agent trades" means the agent decides and offers a `press`, and the player presses it (CLAUDE.md, "The player": "the step that spends or sends are their press"). Paths are relative to `S:\github\wow-companion\`. Line numbers are the working tree's on 2026-11-29. **[unverified]** marks a claim I did not check in code or a primary source.

## Q1. The trading loop today, step by step: works, partial or missing

### Takeaway
Seeing the market works well, through archived full scans, a price history, and live reads through the strip. Buying works as a two-press quote and confirm. Selling works only as "post this bag item at Auctionator's scanned price, for a length the code picks", so the agent cannot choose the price, the length or a partial quantity. Repricing, cancelling, collecting gold from the mail and every kind of accounting are missing.

### Cited Findings

**1. Seeing the market: works, with known biases**
- **Full scans: works.** The player starts them with Auctionator's Full Scan, with its Replicate Scan option on. Our code never asks the house itself ("it never asks the house for anything"). It learns a scan was asked for through a `hooksecurefunc` on `C_AuctionHouse.ReplicateItems`, which carries a `rules: ok` exemption. — `addon/WowCompanion_Market/Market.lua:1-6, 55`
  - That hook sits awkwardly with CLAUDE.md's rule "never `hooksecurefunc` on the game's API (`C_AuctionHouse.*`...)" (CLAUDE.md, "Nothing of ours in Blizzard's shared state"). The rule's precedent was a hook on `ConfirmCommoditiesPurchase`, which led the server to refuse purchases for days (commit 2fda051).
- **What a scan saves.** For every listing it keeps count, buyout and time band. It is read 2,000 listings per frame. The game keeps the last 2 scans per house, and the PC archives each one for good (`src/market.rs`, `%LOCALAPPDATA%\wow-companion\market\`). — `Market.lua:8-14, 44-45, 213-234`
- **Seller names: not settled.** The scan counts how many listings name a seller (`scan.owners`) but does not keep the names. — `Market.lua:219-221`
  - On retail, `owner` has been nil for other players' auctions since 9.0.2. — [Warcraft Wiki, ReplicateItems](https://warcraft.wiki.gg/wiki/API_C_AuctionHouse.ReplicateItems), via `docs/research/research_notes/Vanilla auction house gold making/commodity_mechanics.md` §1
- **Scan throttle: measured.** Full scans are throttled for 15 minutes across the whole account. A scan at a second house, from another character, inside 15 minutes "got no list and no error". — commit 15a1024; `integrations/Auctionator.md:18-20`
- **Price history.**
  - One record per scan per house, never trimmed. Each record holds the lowest price, the units proven gone at each price, eligible stock, total stock and the gap since the scan before. — `Market.lua:16-31, 155-189`
  - `WC.Market.Evidence(house, id)` gives days covered, normal price, sold price, units gone and `perDay`. — `Market.lua:356-385`
  - `WC.Market.Demand(house, id, price)` gives `perHour`, `ahead` (units listed at or under the price) and `age`. — `Market.lua:386-412`
  - The other readers are `Latest`, `Series`, `Times` and `Scans`. — `Market.lua:343-429`
- **The player's own trades are subtracted from the estimate.** Their buys and cancels are taken out of "gone" (`bought`, `cancelled`). — `Market.lua:36-40, 70-110, 236-307`
  - Those tables are erased at the next scan of the house, so they are not a record of anything. — `Market.lua:160-163`
- **Known biases** (`docs/research/market/signals.md`):
  - 81% to 91% of listings that vanish between scans could simply have expired, so they prove nothing (§1).
  - `perDay` and `perHour` divide by clock time, not by the stock exposed to proof. That makes them about 5x higher across the 2-hour gap line, an artifact rather than demand (§1, lines 50-59). The code is `Market.lua:311-324`, which scales by stock/eligible over the gap seconds.
  - 56% of vanished Horde listings were matched by a new listing of the same stack at another price. That is cancel-and-repost, and it is counted as a sale (§1, lines 61-69).
- **The Prices tab.** It shows trends tested with Benjamini-Hochberg, stock drying up, deals between houses net of the cut, and spikes, each with a price chart. — `addon/WowCompanion_Agent/PricesTab.lua:1-26`; `agent/rules.md:337-345`
- **Price provider.** `price.auction(link or id)` comes from Auctionator's database, one price per exact version. `price.vendor` comes from the game. — `addon/WowCompanion/Providers/Price.lua:1-46`
  - Which statistic Auctionator stores (lowest buyout at the last scan, or something else) is **[unverified]** in its code.
- **The last search.** `WCAHResults()` reads the player's own last browse: name, item key, count and minimum price. Our code never types into Blizzard's search box. — `addon/WowCompanion_Agent/AuctionSearch.lua:1-21`
- **Mid-session reads.** Any Lua result can be read live through the data strip, with no reload: `strip --send '<lua>'` within a turn, or `WowCompanion_Strip.Send` plus a detached `strip --watch`. — `agent/rules.md:169-200`; CLAUDE.md, "The channel"
  - So the agent can call `WC.Market.Evidence`, `WC.Market.Demand` or `WC.AuctionPlan()` in the game and read the answer.
  - Offline, the agent (Claude Code, with Bash, at the repo root) can run `python -I tools/market.py sales|gaps` on the archive. — `tools/market.py:1-18`
- **The export: partial.** After a reload it carries only `copper: GetMoney()`, with no market or auction state. — `addon/WowCompanion_Agent/Export.lua:303`

**2. Buying: works, two presses, with weak protection against a price jump**
- **`WCAHBuy(itemID, quantity)`** is offered as a press with `times` 2. The first press quotes and the second buys. It refuses unless Blizzard's `AuctionHouseFrame` is shown. — `AuctionSearch.lua:107-140`; `agent/rules.md:316-321`
  - **Commodity:** the first press calls `StartCommoditiesPurchase(itemID, quantity)` and the quote arrives on `COMMODITY_PRICE_UPDATED`. The second press calls `ConfirmCommoditiesPurchase` only while `GetQuoteDurationRemaining() > 0`. — `AuctionSearch.lua:74-78, 100-105, 117-127`
  - **Any other item:** quantity must be 1. It searches with `SendSearchQuery` sorted by buyout, takes the cheapest buyout that is not the player's own listing, then calls `PlaceBid(auctionID, total)`. — `AuctionSearch.lua:50-70, 118-119, 129-138`
  - Quantity over 1 is refused for these items. — `AuctionSearch.lua:53-56`
- **No price cap in `WCAHBuy`.** The protection is only that the player sees the quote before pressing again, and that the quote expires.
  - If the house sends a second `COMMODITY_PRICE_UPDATED`, `quote.total` is simply overwritten and the price announced again. Nothing compares it with the first quote. — `AuctionSearch.lua:74-78`
  - A per-listing buy is pinned to one `auctionID` at its buyout, so its price cannot jump. If someone else buys that listing first, the buy just fails.
- **`WCPriceBuy()` (the Prices tab's Buy) has a real cap.** It buys commodities only, one tier per press. The press calls `StartCommoditiesPurchase`, and the event handler then confirms only if `paid / n <= e.limit`. Otherwise it calls `CancelCommoditiesPurchase` and says the deal is gone. — `PricesTab.lua:371-445`
  - `limit = net - MIN`: the sale net of the cut, less 10 copper per item. — `PricesTab.lua:33, 239`
  - It buys no more than sells in `SELL_DAYS` = 3 days. — `PricesTab.lua:36`
- **`ConfirmCommoditiesPurchase` does not need the player's press.** It is tier `change`, not hardware, and `WCPriceBuy` calls it from an event handler. So "one press with a cap" works today for commodities. — `docs/api-surface.tsv` (ConfirmCommoditiesPurchase: change; StartCommoditiesPurchase and PlaceBid: hardware); `PricesTab.lua:400-401`
- **`WCAHBuyEach({ids})`** buys one of each listed item not already owned. — `AuctionSearch.lua:142-154`
- **The record of a buy.**
  - `WowCompanionAgentDB.bought[id] = true` (a flag) and `AH_BOUGHT(id, n)`. — `AuctionSearch.lua:34-40`
  - Market's per-scan `bought` counts. — `Market.lua:236-247, 274-278, 431-437`
  - No price paid is kept anywhere.

**3. Selling: partial (fixed price, fixed length, all-or-one quantity); repricing and cancelling missing**
- **`WCAuctionPost(key)`** posts one kind per press. With `nil` it posts the plan's first advised item. With a key it posts that kind, "advised or not". — `addon/WowCompanion_Bags/AuctionPost.lua:6-11, 166-196`
- **The price is not the agent's.** It is always `math.floor(price.auction(link))`, Auctionator's scanned price, with no undercut or match. — `AuctionPost.lua:110, 115, 184, 187`
- **The quantity is not the agent's.**
  - A commodity posts everything the house will take (`GetAvailablePostCount`). — `AuctionPost.lua:130-133`
  - Any other item posts one stack (`info.stackCount`), and only one listing per kind at a time. — `AuctionPost.lua:13-16, 115, 145-146`
- **The length is not the agent's.** `WC.AuctionLength.For` picks it:
  - the settings floor;
  - longer only on demand evidence (`MIN_SALES` 3, `MAX_AGE` 24 h, `COVER` 2);
  - longer again after the item expired twice at a length;
  - never a length whose deposit would eat the gain.
  - — `addon/WowCompanion_Bags/AuctionLength.lua:1-47`
- **The game's price warning stops a post.** If `PostCommodity`/`PostItem` asks for confirmation, the item is skipped with "post it by hand". — `AuctionPost.lua:189-193`
- **One post at a time,** waiting up to 5 s for the house's answer. — `AuctionPost.lua:18-20, 167-172`
- **Presses.** Posting needs a hardware event, so the callers are a `/run` macro press and the Auction tab's secure Post button. — `AuctionPost.lua:6-10`; `addon/WowCompanion_Bags/AuctionTab.lua:21-27`; `docs/api-surface.tsv` (PostItem and PostCommodity: hardware)
- **Owned auctions: read only.**
  - `listed()` reads `GetOwnedAuctionInfo` "as the house last sent them (it does when its Auctions tab opens)", only to avoid double-listing. — `AuctionPost.lua:61-75`
  - `Market.lua` caches owned auctions on `OWNED_AUCTIONS_UPDATED` so a cancel can be priced. — `Market.lua:267-273, 279-289`
  - Nothing calls `QueryOwnedAuctions`. — grep over `addon/`
  - It is tier `change`, tagged `wiki:noscript`, which "is not" addon code. — `docs/api-surface.md:31`
- **Cancelling: missing.**
  - Nothing calls `C_AuctionHouse.CancelAuction` (tier hardware) or `GetCancelCost` (read). — grep over `addon/`; `docs/api-surface.tsv`
  - Only cancels the player makes are recorded. — `Market.lua:279-289`
- **Repricing (cancel, then repost at a chosen price): missing.**
- **Outcomes of our own posts: partial.**
  - `WowCompanionBagsDB.results` counts sold or expired per item and length. It has no prices. — `addon/WowCompanion_Bags/AuctionResults.lua:1-50`
  - Sold is seen only while the house is open (`OWNED_AUCTIONS_UPDATED` with status Sold). Expired comes from `AUCTION_HOUSE_AUCTIONS_EXPIRED`. Posts never settled are dropped after 7 days. — `AuctionResults.lua:15-25, 35-50`

**4. Getting paid: missing for money; items partial**
- **Taking items from the mail: partial.** `WCMailTake(errandID)` takes the items an errand's list names, one attachment at a time, at a mailbox the player opened. A press starts it, and `TakeInboxItem` then runs from `OnUpdate`, so no press is needed per item. — `addon/WowCompanion_Errands/MailTake.lua:1-83` (TakeInboxItem at 53)
  - It cannot take arbitrary mail: bought goods outside an errand, expired auctions coming back, or gold.
- **Taking gold: missing.** `TakeInboxMoney` is tier `change` (no hardware event), as is `TakeInboxItem`. `GetInboxInvoiceInfo`, `GetInboxHeaderInfo` and `CheckInbox` are `read`. — `docs/api-surface.tsv`
  - **[unverified in game]** On that evidence, our code could collect sale gold at an open mailbox with no press per mail, the same way `MailTake.lua` takes items.
- **Mail already read.** Alts reads the inbox's money and items for its counts on `MAIL_INBOX_UPDATE`. — `addon/WowCompanion_Alts/Alts.lua:162-166`
- **Opening the mailbox is always the player's own interaction.**

**5. Accounting: missing**
- **Nothing keeps prices for anything:**
  - purchases: flag only — `AuctionSearch.lua:34-36`
  - posts: the deposit appears in the notice only, never stored — `AuctionPost.lua:51-53`
  - sales: a count only — `AuctionResults.lua:15-25`
  - cancels: kept per scan only — `Market.lua:160-163, 279-289`
- **What exists is unrelated to trading.** `Loot.lua` tracks coin from openings (`PLAYER_MONEY` against `GetMoney`). — `addon/WowCompanion_Loot/Loot.lua:452, 586-592`
- **The sources a ledger would need all exist in the API:**
  - `COMMODITY_PURCHASE_SUCCEEDED` with the quoted total — `PricesTab.lua:408-410`
  - `AUCTION_HOUSE_PURCHASE_COMPLETED` with the listing's buyout — `Market.lua:274-278`
  - `AUCTION_HOUSE_AUCTION_CREATED` with the deposit — `AuctionPost.lua:49-53`
  - `AUCTION_CANCELED` with the owned info — `Market.lua:279-289`
  - `AUCTION_HOUSE_AUCTIONS_EXPIRED` — `AuctionResults.lua:43`
  - `GetInboxInvoiceInfo`, the sale invoice (read tier) — `docs/api-surface.tsv`

### Inferences
- **A full loop with the player only pressing needs, at minimum, these six pieces:**
  - **(a)** A post press with an agent-chosen unit price, quantity and length, rounded to what the house accepts. Today a module could define such a function and a press could run it. Whether a module's ForceTaint_Strong code may call a hardware AH function from a press is **[unverified]**.
  - **(b)** An owned-auctions read: `QueryOwnedAuctions` from code at an open house, then `GetOwnedAuctionInfo`, exposed for the strip.
  - **(c)** A cancel press (`CancelAuction`, hardware) with `GetCancelCost` shown first. A "reprice" is then cancel and repost, two presses.
  - **(d)** A mail collector for gold, expired returns and bought goods (`TakeInboxMoney` and `TakeInboxItem`, change tier), started by one press at a mailbox.
  - **(e)** A forward-only trade ledger (below).
  - **(f)** A price cap on `WCAHBuy`, the same rule `WCPriceBuy` already uses, so a quote that moved is cancelled instead of announced.
- **Why (e) has to be one forward-only ledger.** Kept in `WowCompanionMarketDB` or its own saved table, it would log each buy (units, total paid), post (auction, units, unit price, length, deposit), cancel (units back, deposit lost), sale (invoice: price, cut) and expiry (deposit lost).
  - The current pieces (`bought` flag, per-scan `bought`/`cancelled`, `results` counts) are three partial records of the same events. CLAUDE.md's "one truth per thing" principle (memory: one-truth-per-thing) points to one ledger replacing them, not a fourth record beside them.
- **A 10 g fund inside one gold pool and shared bags.**
  - The fund's cash is 10 g, plus realized proceeds, less purchases, deposits and cancel costs, all from the ledger. It is never read from `GetMoney()`.
  - The fund's stock is units per item id: bought, less posted, plus returned, less sold.
  - Items of one id are fungible, so the fund owns a count, not slots. Before every post, `count(fund, id) <= C_Item.GetItemCount(id, true) +` mail must be checked.
  - If the player sells, uses or vendors units of the same id, the fund is short, and that should show as a loss, not be hidden.
  - Cost basis per id can be FIFO or average. Average is simpler and exact enough, since a fund buy is one press.

### Gaps
- Whether `GetReplicateItemInfo`'s `owner` is filled on Forever is unmeasured. The counter exists and its result was not read. — `Market.lua:219-221`; `docs/research/market/signals.md` §1
- Whether a module (ForceTaint_Strong) can make hardware AH calls from a press was not checked.
- Whether `TakeInboxMoney` from code works on Forever was not checked. The tier comes from `api-surface.tsv`'s static analysis.

## Q2. Which missing pieces are impossible under the API or the taint rules, and why

### Takeaway
None of the six pieces is impossible. What is impossible is the agent acting with no press and no visit:

- every post, cancel and purchase start is a hardware event;
- every action needs the player standing at an open auction house or mailbox;
- a full scan is throttled to once per 15 minutes per account.

The project's own rules then forbid a few shortcuts: hooking the house's functions, driving Auctionator's window from code, typing into Blizzard's search box, and favorites.

### Cited Findings
- **Hardware event required** ("only inside the player's own press... Route: a secure button"): `PostItem`, `PostCommodity`, `CancelAuction`, `PlaceBid`, `StartCommoditiesPurchase`. — `docs/api-surface.tsv`; `docs/api-surface.md:14`
- **No press required:** `ConfirmCommoditiesPurchase`, `QueryOwnedAuctions`, `SendSearchQuery`, `SendBrowseQuery`, `TakeInboxMoney`, `TakeInboxItem` (all change); `GetOwnedAuctionInfo`, `GetCancelCost`, `CalculateCommodityDeposit`, `CalculateItemDeposit`, `GetInboxInvoiceInfo` (all read). — `docs/api-surface.tsv`
  - `ReplicateItems` is `dormant`: no Blizzard caller, and no hardware tag recorded. — `docs/api-surface.tsv`
  - Our code never calls it, by design. — `Market.lua:3-6`
  - **[unverified]** Whether code may call it at an open house.
- **One action per press, cheapest first.** `WCAHBuy` and `WCAuctionPost` each do one action per press. `WCPriceBuy` shows that one press can start a purchase and code can confirm it under a cap. — `PricesTab.lua:371-445`
- **The 15-minute scan throttle is the server's, across the account (measured).** — commit 15a1024; `integrations/Auctionator.md:18-20`
- **What the project's rules forbid:**
  - Hooking the game's AH functions: "never `hooksecurefunc` on the game's API (`C_AuctionHouse.*`: the server refused our button's purchases for days, 2026-11-25; read its events)". — CLAUDE.md, "Nothing of ours in Blizzard's shared state"; commit 2fda051
  - Driving Auctionator's window from a `lua` step (MultiSearch, CreateShoppingList, a tab's `:Click()`). It left the controller cursor failing until a reload (2026-11-15). — `agent/rules.md:305-308`
  - Typing into Blizzard's search box. Our text taints it, and the player's search then ran tainted. — `agent/rules.md:309-313`; `AuctionSearch.lua:3-8`
  - Favorites, for anything (the player's ban, 2026-11-20). — `agent/rules.md:313-314`
  - Playing for the player. — CLAUDE.md, "The player"
  - Changing saved settings without asking. — memory: ask-before-touching-player-state
- **Blizzard's frame must be open.** `WCAHBuy`/`WCPriceBuy` need `AuctionHouseFrame:IsShown()`, and `WCAuctionPost` needs `AUCTION_HOUSE_SHOW` to have fired. — `AuctionSearch.lua:108-111`; `PricesTab.lua:422-425`; `AuctionPost.lua:36-45, 167`
- **The game's price warning.** A post that asks for confirmation is skipped rather than confirmed. — `AuctionPost.lua:189-193`
  - No confirm call is wired. Whether one exists without a press is **[unverified]** (not checked in `docs/wow-ui-source`).
- **Copper prices exist on Forever's houses** (measured): 24% of Horde items' second price is within 1 copper of the lowest. — `docs/research/market/signals.md` §1, lines 73-81
  - Retail 8.3 had dropped copper prices for commodities, and the wiki says `PostCommodity` "silently fails for non-zero copper". — `commodity_mechanics.md` §1, citing [Warcraft Wiki, PostCommodity](https://warcraft.wiki.gg/wiki/API_C_AuctionHouse.PostCommodity)
  - That wiki rule plainly does not hold on Forever. Whether posting at a copper price works from our press is **[unverified]**.
  - The same wiki page says it is protected from macro scripts since 9.1.5. This project's `/run WCAuctionPost()` press is the documented route and has no recorded failure, so the wiki's retail claim is probably not Forever's **[unverified]**.

### Inferences
- **The agent can never set up a trade while the player is away from the house.** Every buy, post, cancel and reprice happens during a visit, press by press. So "fair chance" is bounded by visit frequency, not by code.
- **The protected-call rules allow one press to do more than one thing.**
  - A single press could start a commodity purchase, and code could confirm it under a cap. That exists today in `WCPriceBuy`.
  - A single press per cancel, plus a code-side repost queue the next presses work through, gives a reprice in about two presses per listing.

### Gaps
- Whether Forever's server accepts `QueryOwnedAuctions` and `TakeInboxMoney` from addon code was not checked in game, and the brief forbade touching the game.

## Q3. Forever's mechanics that matter for an agent

### Takeaway
- **Durations** appear to be 2, 8 and 24 hours, not retail's 12/24/48.
- **Fees.** The faction cut is 5% and the Neutral cut 15%. The deposit is a share of vendor price by length, and the minimum was to drop from 1 silver to 1 copper at the Nov 17 maintenance. That drop is not confirmed live in any source I read.
- **Delivery.** Sale gold comes by mail, with a 60-minute delay intended. Whether bought items arrive in the bags or by mail conflicts between a guide and our code.

### Cited Findings
- **Durations.** "The selling tab offers 2, 8 and 24 hours." — [Conquest Capped, WoW Forever auction house](https://conquestcapped.com/guides/wow-forever/wow-forever-auction-house/)
  - Consistent with our rules' "the game's shortest length (2 h)". — `agent/rules.md:329`
  - Our code reads the names from `AUCTION_DURATION_ONE/TWO/THREE` and parses the hours. — `AuctionLength.lua:14-15`
  - Retail's wiki gives 1/2/3 = 12/24/48 h. — `commodity_mechanics.md` §1
- **Time bands** are the same at all three houses: short 0 s, medium 1,800 s, long 7,200 s, very long 43,200 s (measured). — `docs/research/market/signals.md:31-32`
- **Deposit.** "5% of the vendor price for 2 hours, 20% for 8 hours and 60% for 24 hours" at a faction house, five times that at a neutral one. This is Classic's rule, and the guide says it still needs checking after Nov 17. — [Conquest Capped](https://conquestcapped.com/guides/wow-forever/wow-forever-auction-house/)
  - Another source says Blizzard has published no formula or commission for Forever. — [kami-labs](https://kami-labs.fr/en/wow-forever/hotel-des-ventes-wow-forever-depot-1-cuivre/)
  - The older wiki gives three times the deposit at Neutral. — `commodity_mechanics.md` §1
  - So the sources conflict on the Neutral multiplier: 3x or 5x.
  - Our code asks the house for the exact deposit (`CalculateCommodityDeposit`/`CalculateItemDeposit`) while it is open, so the formula does not need to be known. — `AuctionPost.lua:134-141`
- **Minimum deposit.**
  - "Always incurs a deposit of at least 1 silver" (Wowhead, Nov 5).
  - The 1-copper change was removed from the Nov 10 hotfixes, to "go live with scheduled weekly maintenance on November 17" (Blizzard's Kaivax, Nov 12). — [Timesaver](https://timesaver.gg/blog/wow-forever-auction-house-prices-week-1); [kami-labs](https://kami-labs.fr/en/wow-forever/hotel-des-ventes-wow-forever-depot-1-cuivre/)
  - A search snippet from ezg.com reads "still 1 silver deposit". The page was not fetched, and its date is unknown.
  - **Not confirmed live.** The deposit the house names in game is the authority.
  - Our default "least gain" of 2 silver per post assumes the old floor. — `agent/rules.md:329`; `AuctionPost.lua:208-213`
- **Cut.** 5% at a faction house, 15% at Neutral. — `addon/WowCompanion/Engine.lua:588-595`; [Conquest Capped](https://conquestcapped.com/guides/wow-forever/wow-forever-auction-house/)
- **The deposit** is returned only on a sale and lost on expiry or cancel. — [Conquest Capped](https://conquestcapped.com/guides/wow-forever/wow-forever-auction-house/); `agent/rules.md:326`
- **Delivery.**
  - "The buyer gets the item at once" and "the seller's gold arrives by mail". "Blizzard's intended delay is 60 minutes." Some payments came in about 2 minutes, a bug said to be fixed on Nov 17. — [Conquest Capped](https://conquestcapped.com/guides/wow-forever/wow-forever-auction-house/)
  - **This conflicts with our code,** which tells the player a purchase "comes by mail". — `AuctionSearch.lua:32-38`; `PricesTab.lua:410`
  - Errands also wait for bought goods in the mail. — `agent/rules.md:105-106`
  - Our code reflects the project's own play and is likely the better evidence for purchases on this client **[unverified]**. The guide's "at once" may mean instant mail rather than the bags.
- **Neutral houses:** Gadgetzan, Booty Bay and Everlook (the Blackwater Auction House), "the only way to sell to the other side". — [Conquest Capped](https://conquestcapped.com/guides/wow-forever/wow-forever-auction-house/)
- **Mail does not cross factions.** — `docs/research/research_notes/Vanilla auction house gold making/our_scans.md:262` [inference there]
- **Posting throttle.** One post at a time is enforced because "a press before the answer would be dropped by its throttle". — `AuctionPost.lua:18-20`
  - `IsThrottledMessageSystemReady` exists (read tier) and is unused by us. — `docs/api-surface.tsv`
  - I found no published Forever posting limit.
- **Each house is its own pool** (measured): near-simultaneous Horde and Alliance scans share about 10% of their stackable listings. — `our_scans.md:24`
- **How often a visit is needed.** Scan reminders ask for a scan by the 2 h mark, else two scans under 2 h apart, because only those prove sales. — `addon/WowCompanion_Market/Remind.lua`; `agent/rules.md:273-275`

### Inferences
- **A 2-hour post at 5% of vendor price makes deposits trivial** on vanilla materials, whose vendor prices are low. With a 1 copper minimum, losing a deposit on a cancel or expiry costs almost nothing, so frequent repricing is cheap.
  - Under a 1 silver minimum, a 10 g fund pays 1 silver per relist, so 100 relists are 10% of the bankroll. The minimum is the single fee that most decides whether repricing pays for a 10 g fund.
- **Short durations (2 h) and a 60-minute mail delay set the agent's clock.**
  - A post placed on one visit expires before the next visit unless the player plays near the house.
  - Its gold reaches the mailbox about 1 hour after the sale.
  - So the loop is roughly: visit the house (scan, buy, post), then within a few hours visit the house and mailbox again (collect, read sold and expired, reprice).
  - That suggests the loop fits a session-based player who passes a capital city's house and mailbox a few times a session, not idle 24-hour trading.

### Gaps
- No primary Blizzard source gives Forever's durations, deposit formula or Neutral multiplier, and whether the 1-copper minimum is live is unconfirmed.
- The Icy Veins article on the deposit change returned 403.
- Whether bought commodities arrive in the bags or the mail on Forever: the guide and our code conflict. A single read of the bags and mail after a buy would settle it.
