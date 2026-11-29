# Trading vanilla items on the modern (8.3+) commodity auction house: mechanics and the goldmaking toolkit

Researched 2026-11-28. Correction to the brief's premise, found during research: commodities became
region-wide in **Shadowlands patch 9.2.7 (2022-08-16)**, not in Dragonflight 10.0 or The War Within.
Dragonflight and TWW inherited the region-wide commodity market.

## 1. What changed for traders at 8.3 (commodities) and 9.2.7 (region-wide commodities); which strategies died or strengthened

### Takeaway
8.3 (2020-01-14) replaced stacks with a pooled, buyout-only unit-price market where buyers ask for a quantity and the house fills from the cheapest units, and ties at one price go to the newest listing (last in, first out), which made 1-copper undercutting pointless (and copper prices impossible) and made "matching" the price the competitive move. 9.2.7 pooled every realm's commodities into one regional market, which made single-player market control far more expensive and pulled raw-material prices down; gear stayed per-realm.

### Cited Findings
**8.3 rules (Visions of N'Zoth, announced 2020-01-09, live 2020-01-14)**
- Commodities are stackable items that "will no longer be sold in individual stacks"; sellers choose a unit price "rather than setting a price for stacks of items, allowing buyers the ability to choose how many of an item they wish to purchase"; the house "will automatically locate the lowest priced auctions to sell to you". Items "will no longer be listed for copper" (priced in gold and silver only). — [Blizzard, Visions of N'Zoth: Auction House Update Preview](https://worldofwarcraft.blizzard.com/en-gb/news/23236723)
- A seller whose listing partly sells gets the unsold remainder back by mail; the update also included "another fix to try to dissuade people from posting all those single stacks". — [Blizzard Watch, 2020-01-09](https://blizzardwatch.com/2020/01/09/wow-patch-8-3-auction-house-update/)
- At the 8.3 transition Blizzard pulled every unsold commodity listing a few hours before maintenance and returned it, with no deposit refund. — [Blizzard preview](https://worldofwarcraft.blizzard.com/en-gb/news/23236723); [Blizzard forums repost, 2020-01-09](https://us.forums.blizzard.com/en/wow/t/news-visions-of-n%E2%80%99zoth-auction-house-update-preview/405423)
- Same-price ordering: when two identical commodity listings share a price, the last one posted sells first (LIFO), a rule from 8.3. TSM dropped its default undercut because "it is also no longer necessary to Undercut with the new 'last-in-first-out' system"; since 8.3, "undercutting" can mean matching the lowest price. — summarised from the Wowhead Economy Weekly 112th edition, "What to do now in patch 8.3" ([wowhead](https://www.wowhead.com/fr/news/wow-economy-weekly-wrap-up-112th-edition-what-to-do-now-in-patch-8-3-311210)), by search snippet. The full page did not load (redirect), so this is unverified against the full text. Players stated the same LIFO rule on Blizzard's forums at launch ([forum thread](https://us.forums.blizzard.com/en/wow/t/news-visions-of-n%E2%80%99zoth-auction-house-update-preview/405423)).
- The API: `C_AuctionHouse.PostCommodity(item, duration, quantity, unitPrice)` has **no bid argument** (commodities are buyout only). Durations are 1/2/3 = 12/24/48 h. It "silently fails for non-zero copper counts", needs a hardware event, and has been protected from macro scripts since 9.1.5. — [Warcraft Wiki, PostCommodity](https://warcraft.wiki.gg/wiki/API_C_AuctionHouse.PostCommodity)
- `C_AuctionHouse.ReplicateItems()` (the full scan) was added in 8.3 to replace the old "getall" query, which disconnected clients on servers with more than 80k auctions. It has a **15-minute account-wide throttle**, and since 9.0.2 `owner` is nil for anyone else's auctions, so **scans cannot see who posted what**. — [Warcraft Wiki, ReplicateItems](https://warcraft.wiki.gg/wiki/API_C_AuctionHouse.ReplicateItems)
- 9.0.1 (2020-10-13): commodities sell from the stacks you select before your other stacks. — [Warcraft Wiki, Auction House](https://warcraft.wiki.gg/wiki/Auction_House)

**Fees (general AH rules, from the wiki page, which is marked outdated)**
- Deposit is a share of the vendor sell price, set by duration: 12 h = 15%, 24 h = 30%, 48 h = 60%, minimum 1 silver. It is lost if the item doesn't sell or is cancelled. The cut is 5% of the sale. Cancelling with a bid also costs the cut on the current bid (commodities have no bids). — [Warcraft Wiki, Auction House](https://warcraft.wiki.gg/wiki/Auction_House)
- The neutral house's cut is 15% and its deposit is three times a faction house's. — [Engadget Gold Capped, 2010-04-07](https://www.engadget.com/2010-04-07-gold-capped-cross-faction-arbitrage.html)

**9.2.7 region-wide commodities (live 2022-08-16)**
- "Auction Houses across all realms on a given region will share commodity listings (gems, herbs, flasks, consumables, etc.)"; armor and weapons stay realm-specific. — [Warcraft Wiki, Auction House](https://warcraft.wiki.gg/wiki/Auction_House); [PC Gamer](https://pcgamer.com/world-of-warcraft-is-changing-how-the-auction-house-works-to-benefit-smaller-servers)
- Blizzard's web API split commodities onto a regional endpoint `/data/wow/auctions/commodities`, updated hourly, with per-realm auctions staying on `/connected-realm/{id}/auctions`. — [Blizzard API forum, 2022-08-18](https://us.forums.blizzard.com/en/blizzard/t/immediate-change-to-auction-apis-for-commodities-with-927/31522)
- Community expectations at the time: the r/woweconomy view, as summarised on Icy Veins, was that gold makers "won't be able to reset the market" when one player controlled a good. A dissenting forum poster thought only the richest players could dominate a region, and put buying out the region's Laestrite Ore at about 8.7 million gold. Prices were expected to "normalize across the region". — [Icy Veins forum](https://www.icy-veins.com/forums/topic/66631-possible-implications-of-region-wide-auction-house-commodities-in-patch-927); [Blizzard forums](https://us.forums.blizzard.com/en/wow/t/region-wide-ah-in-927/1272554?page=2)
- Wowhead's economy column later named "the severe drop in most commodity values due to region-wide auction house pools" as a factor in WoW Token prices. — [Wowhead, token above 400k](https://www.wowhead.com/news/wow-token-price-breaks-400k-all-time-high-in-north-america-335416) (search snippet)
- A TWW guide (weak sourcing, no data) says Herbalism and Mining paid at launch but fell faster than in earlier expansions, and crafted goods held value better than raw materials. — [epiccarry / method.gg via search](https://www.method.gg/guides/best-ways-to-make-gold-in-the-war-within)
- One gold-making guide holds that one player cannot reset a whole region, but gold-makers together can slowly reset markets. — search snippet attributed to [grahranswowgold, Commodity Flipping](https://grahranswowgold.com/commodity-flipping) (the site is now private, so this is unverified)

### Inferences
- **What died:** fighting with 1-copper undercuts (copper is impossible and ties go to the newest post); stack-size arbitrage (buying big stacks and reselling singles, and the reverse: buyers take any quantity at the unit price); single-stack spam to sit at the top; the posting-duration and stack games; seeing a rival's name in a scan, and so tracking a rival by name.
- **What got stronger:** matching rather than undercutting (a tie at your price sells your units first while you are the newest); careful thought about walls (below); scan-based sales estimates, since the full scan is cheap and anyone can run it. A buyer pays a pooled price that rises as the cheapest units sell, so a fat-finger cheap post is filled at once by whoever asks for quantity first, which is sniping by the buyer's quantity request.
- **For the player's Forever setup:** this assumes the client's houses are per-realm with no regional pool, and three houses (Horde, Alliance, Neutral). On that assumption, the right comparison is retail 8.3 to 9.2.6, a realm-wide commodity market, not region-wide DF or TWW. Resets and walls are within one player's reach there, as they were in 2020 to 2022 retail. Whether Forever's commodity market is per-house, per-realm or regional should be checked from the player's own scans (compare the same item's commodity listings across the three houses).
- Because `owner` is nil, a scan cannot tell one seller's wall from many sellers posting at one price. The posting pattern (quantity per listing, how fast a level refills after it is bought) is the only signal.

### Gaps
- I found no Blizzard text on commodity posting throttles (the client's own posting rate) or on a cancel fee specific to commodities beyond the lost deposit.
- The full text of Wowhead's 8.3 "what to do now" column could not be fetched. The LIFO rule rests on its snippet and on forum posts, and no Blizzard patch note was found stating it.
- I found no data post measuring how undercut and price behaviour changed after 8.3 (only commentary).

## 2. TSM price sources and how goldmakers estimate sales from scans

### Takeaway
DBMarket is a trimmed, time-weighted mean of the cheapest listings (the lowest 15 to 30%, outliers removed, 14 days, about a 2-day half-life). DBHistorical is the 60-day average of DBMarket. DBMinBuyout is the current lowest price. The region "sale" sources (SaleAvg, SaleRate, SoldPerDay) do **not** come from scans: they come from TSM users' uploaded Accounting data, actual sales recorded in their mail. Scans alone show listings, not sales.

### Cited Findings
- **DBMarket**: "a weighted 14-day average of the auctions listed for a particular item on your realms Auction House", favouring the latest 3 days. It "does not indicate what an item will sell for, only what the item is currently being listed for". — [TSM, Which Price Sources (updated 2024-11-19)](https://support.tradeskillmaster.com/custom-strings/which-price-sources-can-i-use-and-what-do-they-mean)
- **The algorithm** — [TSM, AuctionDB Market Value (updated 2021-08-22)](https://support.tradeskillmaster.com/tsm-addon-documentation/auctiondb-market-value):
  1. It assumes buyers buy in proportion to the quantity listed. It considers at most the lowest 30% of auctions. After the first 15%, a jump of 20% or more from one auction to the next drops that auction and every higher one.
  2. It drops points "more than 1.5 times the standard deviation away from the average".
  3. It averages the rest into that snapshot's value. A day's scans are averaged into one daily value.
  4. Market value is a weighted average of the last 14 days plus today, heavily weighted to recent days: "a 'half-life' of a little over 2 days". The weights are shown only as a graph.
- **DBRecent**: steps 1 to 3 on the latest snapshot only, not averaged over time. **DBMinBuyout**: the lowest auction at the last update (up to about 30 minutes old). **DBHistorical**: a 60-day average of DBMarket. **DBRegionMarketAvg**: the mean of every realm's DBMarket. **DBRegionHistorical**: a 60-day average of RegionMarketAvg. **DBRegionSaleAvg**: "the average sale and purchase price ... in your region", from TSM Accounting data through the TSM Desktop App. — [TSM price sources](https://support.tradeskillmaster.com/custom-strings/which-price-sources-can-i-use-and-what-do-they-mean)
- **DBRegionSaleRate**: "the Sale Rate of a particular item averaged across all Auction Houses in your Region" (0.4 means it sells about 40% of the times it is posted). **DBRegionSoldPerDay**: "the volume of an item that is sold on average per Auction House per day". **SaleRate** (personal) and **NumExpires** ("the number of times an item has expired or been cancelled ... since the last time it was sold") come from your own Accounting. — [TSM, Which Value Sources (updated 2021-08-01)](https://tradeskillmaster.helpjuice.com/custom-strings/which-value-sources-can-i-use-and-what-do-they-mean)
- TSM's blog suggests gating crafting with a logic function on DBRegionSaleRate above a threshold. — [TSM blog, search snippet](https://blog.tradeskillmaster.com/2020/06/)
- A third-party addon describes a sale rate of 1.000 as "basically always sells" and 0.002 as "almost never". — [PBS Sales Rate, CurseForge](https://www.curseforge.com/wow/addons/pbs-sales-rate-tsm-regionsalerateavg)

### Inferences
- With hourly-to-few-times-daily replicate scans of your own houses you can rebuild DBMarket, DBRecent, DBMinBuyout and DBHistorical exactly, since they are pure listing statistics. You cannot get SaleAvg, SaleRate or SoldPerDay without sale records. The player's own mail and Accounting give a personal SaleRate. For the market as a whole, the scan-only estimate is a diff of consecutive scans: units that disappeared before their time ran out were bought or cancelled. Cancels are cheap for commodities (deposit only), so this diff overstates sales. Listings that vanish while showing a "Short" time left are probably expiries. This is what the project's `tools/market.py sales` already approximates.
- A sale-rate analogue from scans would be units gone (not at expiry) divided by units posted over a window. Without owner names, re-posts after a cancel inflate both sides of that ratio.
- TSM's 15/30%-and-1.5σ trimming was tuned for stacked, per-auction lists. On commodities, weight by **units**, not listings: one 500-unit listing and 500 one-unit listings are the same market. The TSM doc already assumes proportionality to quantity.

### Gaps
- I found no published, sourced set of TSM operation thresholds that "serious goldmakers" use (for example a minimum of 70% of DBMarket and a maximum of 300% of DBHistorical, or sniper "below 30% of DBMarket"). The common community presets I recall cannot be cited here, so treat any such numbers as unsourced.
- TSM's exact definitions of how SaleRate and SoldPerDay are computed (what counts as a post, the time window) are not public in the pages read.

## 3. Undercutting on commodities, walls, buying out walls to reset

### Takeaway
On commodities a "wall" is a large quantity at one price level. Under LIFO and cheapest-first fill, a seller below the wall sells first, and a seller matching the wall sells first among that level while they are the newest post. A reset (buying everything up to a price and relisting higher) pays only if the units bought can be resold above cost, cut and lost deposits before the market refills. Realm-wide that is reachable; region-wide (retail since 9.2.7) it was judged mostly out of reach for one player.

### Cited Findings
- Community commentary after 8.3: undercutting by one copper on commodities "only lowers your earnings"; price for margin and demand instead. — [U4N, WoW Forever AH guide (2026-10-05)](https://www.u4n.com/news/wow-forever-auction-house-guide-commodities-auctionator-and-why-undercutting-has-changed.html) (opinion piece, no data)
- Region-wide, one player cannot reset a region, but many gold-makers together can move a market slowly. — [grahranswowgold](https://grahranswowgold.com/commodity-flipping) (search snippet only)
- An estimated cost of about 8.7 million gold to buy out a region's Laestrite Ore market (a forum poster's figure, unverified). — [Icy Veins forum summary](https://www.icy-veins.com/forums/topic/66631-possible-implications-of-region-wide-auction-house-commodities-in-patch-927)
- Classic Era addons now offer "Match Lowest (0c)" posting, "ideal for high-velocity commodity markets". — [Commerce Hub, CurseForge](https://www.curseforge.com/wow/addons/commerce-hub)

### Inferences (reasoning from the mechanics; no data post found)
- **Cost of a reset to price P**: the sum over listed units below P of price, plus the cut on what you later resell (5% faction, 15% neutral), plus the deposits on your relists, which are lost on every unsold relist. **It pays when** the units sold at the new level, times (new price × (1 − cut)), exceed that cost. It also needs inflow (new posts below P) slower than demand during your holding period. The scan-diff sales estimate (section 2) and the refill rate after past buyouts are the two numbers this needs.
- Commodities' lost-deposit-only cancel makes repricing cheap for low-vendor-value goods (deposit = 15 to 60% of vendor price, minimum 1 s). Vanilla materials have tiny vendor prices, so cancel and repost wars cost almost nothing, while gear with a high vendor price is expensive to churn.
- Matching beats undercutting until the wall is thick relative to daily sales. If the wall in front of you is N units and the market sells S units a day, a match waits about N/S days unless you are newest (LIFO). Going one silver under jumps the whole wall.

### Gaps
- No published retail study of reset profitability, refill times or wall-buying with numbers was found. The r/woweconomy glossary (gumdropsEU, 2020-05-31) that would define "wall" and "reset" returned 503.

## 4. Neutral auction house arbitrage between factions (15% cut)

### Takeaway
Classically the neutral house moved goods across factions (an alt lists cheaply, a friend or second account on the other faction buys), and arbitrage paid only when the faction price gap beat the extra 10 points of cut plus the triple deposit and sniping losses. On a commodity market a cheap neutral listing cannot be aimed at your buyer: anyone asking for that quantity takes the cheapest units first.

### Cited Findings
- Method (2010): buy cheaply on one faction's house, list on neutral at about 1 s per stack to minimise the 15% cut, and have a friend or second account on the other faction buy it. Build a float on both sides, then move items, not gold. The neutral cut and deposit are both three times the faction house's. The break-even: if you lose less than 15% of the stock to snipers, it beats listing at value. Countermeasures: a canary listing, one valuable listing at a time, cancelling on seeing a sniper. — [Engadget Gold Capped, 2010-04-07](https://www.engadget.com/2010-04-07-gold-capped-cross-faction-arbitrage.html)
- Neutral-house sniping of transfers was a known risk. — [Engadget, 2011-08-19](https://www.engadget.com/2011-08-19-neutral-auction-house-sniping.html)
- The 15% cut can turn "a massively profitable trade into a somewhat profitable one"; flip at neutral only when the cross-faction gap is bigger than the extra cut. — [Engadget](https://www.engadget.com/2010/04/07/gold-capped-cross-faction-arbitrage/); [timesaver.gg (commercial blog, weak sourcing)](https://timesaver.gg/blog/wow-classic-era-auction-house-flipping-gold)

### Inferences
- **Selling at the neutral house**: you net (1 − 0.15) × P_n − deposit_n. Selling at home you net 0.95 × P_h − deposit_h. Arbitrage from faction A to faction B through neutral needs P_B × 0.95 > cost_A + transfer loss + neutral fees. Neutral as a market in its own right pays when P_n × 0.85 > P_h × 0.95, that is when **P_n > 1.118 × P_h**, before deposits.
- The project's `tools/market.py gaps` compares the two faction houses. The neutral house should enter as a third price with its 15% cut.
- On the modern API a low-priced neutral **commodity** listing is filled cheapest-first by any buyer, so the 1-silver transfer trick is sniped by design. **Gear** (per-item listings) still lets a chosen buyer pick a specific auction, though anyone else can too.

### Gaps
- I found no source on how Forever's neutral house handles commodities, or on Forever's neutral deposit (outside my scope per the brief).

## 5. Is any official vanilla-era game on the modern AH?

### Takeaway
I found no evidence that Classic Era, Season of Discovery or Anniversary realms use the 8.3 commodity AH. Their addon ecosystem still targets the old browse and post UI, and Blizzard's 8.3 announcements are retail-only. Forever appears to be the first vanilla content on the modern system (from the brief; not verified by me).

### Cited Findings
- Blizzard's 8.3 preview describes retail only. — [Blizzard](https://worldofwarcraft.blizzard.com/en-gb/news/23236723)
- Classic Era (1.15.x) and Anniversary addons (Guild Found AH, Auctionator Insights, Commerce Hub, aux) are still built around per-auction undercut posting. — [CurseForge: Guild Found AH](https://www.curseforge.com/wow/addons/guild-found-ah), [Auctionator Insights](https://www.curseforge.com/wow/addons/auctionator-insights), [aux](https://www.curseforge.com/wow/addons/aux)
- A 2026 article on WoW Forever describes commodities (choose a quantity, cheapest first) and per-item gear there, and says Forever launched 2026-11-04. — [U4N, 2026-10-05](https://www.u4n.com/news/wow-forever-auction-house-guide-commodities-auctionator-and-why-undercutting-has-changed.html)

### Inferences
- Retail's 2020 to 2022 experience (realm-wide commodities) is the closest precedent for a vanilla item set on this AH. No Blizzard-run vanilla precedent exists to learn from.

### Gaps
- I found no Blizzard statement on bringing the modern AH to Classic Era, SoD or Anniversary, and no explicit statement that they lack it. The conclusion rests on the absence of announcements and on how their addons are built.
