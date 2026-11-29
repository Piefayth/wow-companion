# Advanced auction house trading strategy, and what transfers to WoW Forever's commodity house

Scope note: sibling notes in `docs/research/research_notes/Vanilla auction house gold making/` already cover the commodity mechanics (deposit = 15/30/60% of vendor price for 12/24/48 h, min 1 s; 5% faction cut, 15% neutral with triple deposit; the neutral break-even P_n > 1.118 x P_h; reset cost formula; scan-diff sale estimates). This file does not repeat them; it adds the trading rules expert sellers state, with sources. Source quality is marked: **[expert]** a known goldmaking writer or tool author, **[community]** a reddit/forum post by an anonymous player (single anecdote unless noted), **[commercial]** a gold-seller or boosting site (weak).

## 1. Pricing on a commodity house: match vs undercut, reposting, walls, premiums, sell-through

### Takeaway
On the post-8.3 commodity house, the newest listing at the lowest price sells first, so matching the floor (0c undercut) is enough and undercutting is wasted margin; what wins is being the newest at the floor when buyers arrive, which means reposting often on fast movers. For slow or capacity-limited goods the older expert rule still applies: pick the price that sells your weekly volume, ignore small undercuts, and keep part of the stock above the wall to catch buyers who clear it.

### Cited Findings
- On the commodity house, "a Last-In-First-Out system": a listing at or below the lowest price that is the most recent sells first; "you don't even have to undercut by a single copper." — [Blizzard forums, craftycrafts, 2022-06-10](https://us.forums.blizzard.com/en/wow/t/for-new-ah-sellers-a-reminder-about-how-the-auction-house-works/1260791) [community; corroborated by Icy Veins' 8.3 thread calling same-price sales "last in, first out", [Icy Veins](https://www.icy-veins.com/forums/topic/46092-auction-house-revamp-in-patch-83/)]. A Blizzard forum reply also notes that a whole older auction need not sell before a newer one at the same price gets filled (search snippet, [Blizzard forums, 8.3 changes](https://us.forums.blizzard.com/en/wow/t/auction-house-changes-8-3/330271/8)); not read in full.
- The Commerce Hub addon (Midnight era) offers "Match Lowest (0c)", described as ideal for high-velocity commodity markets — [CurseForge, Commerce Hub](https://www.curseforge.com/wow/addons/commerce-hub) (search snippet) [community tool].
- Fast movers: "list the items, scan after about 10 seconds, and relist yours if anyone is underpriced. Repeat until they sell. Listing and leaving overnight only moves a fraction." — [r/woweconomy comment, Detenator, score 10, 2026](https://arctic-shift.photon-reddit.com/api/comments/search?link_id=1s73umz&limit=100) [community]. Same thread: for high-volume commodities Auctionator's undercut/cancel scan is enough; for low-volume items, list and refresh to count sellers ahead of you (deskdemonnn).
- A larger trader's liquidity routine: repost "a few times a day rather than canceling on every undercut"; let others' listings expire before reposting bulk stacks — [r/woweconomy, cohenaj1941, 2026-09](https://arctic-shift.photon-reddit.com/api/comments/search?link_id=1wabyc8&limit=100) [community].
- Basil "Euripides" Berntsen (Gold Capped column) on undercutters: ignore them "because they aren't actually going to prevent you from selling your auctions"; what matters is how many units sit below you, not whether someone is below you. Undercutters often post small stacks. He posted ~60 belt buckles "well above the market price" in Wrath and most sold despite many undercuts. Rule: pick the price that sells the quantity you can make per week, and hold it. When competitors made more, he cut ~20%: per-item profit roughly halved but total profit rose. — [Engadget/WoW Insider, 2013-06-10](https://www.engadget.com/2013-06-10-gold-capped-how-to-handle-undercutters.html) [expert; pre-commodity house, per-listing].
- Berntsen on walls: split a wall into several; for MoP belt buckles he kept ~30% of stock about 50% above his wall price, so a buyer who clears the market (e.g. buys 300 at 750g when he normally sells 100 a week at 500g) pays the high tier. — [same](https://www.engadget.com/2013-06-10-gold-capped-how-to-handle-undercutters.html) [expert].
- Sygon_Paul's TSM auction operation: minimum `1.1 * max(smartavgbuy, vendorsell, crafting, 30% avg(dbmarket, dbregionmarketavg, dbregionsaleavg)) / 0.95`; normal uses 3 in place of 1.1, maximum 6. Divide by 0.95 for the cut (not x1.05: 100/0.95 = 105.26). Excludes dbminbuyout and dbrecent as too volatile, dbhistorical as too old. `vendorsell` in the floor means never list below vendor. — [r/woweconomy, Sygon_Paul, 2024-07-30, score 35](https://arctic-shift.photon-reddit.com/api/posts/ids?ids=1kerv5g,1efmzke,1lefl2h) [community, long-running series].
- Volume/price reading (kklzred): rising price with rising listed volume = weak buying pressure, unsustainable; rising price with falling volume = strong buying pressure; resetting during low buying pressure and high selling pressure is "almost a guaranteed loss"; low-volume items read unreliably. — [r/woweconomy, kklzred, 2024-10-11, score 16](https://arctic-shift.photon-reddit.com/api/posts/search?subreddit=woweconomy&query=resetting&limit=25) [community, single source].
- Saddlebag Exchange's market states, by current price vs TSM average: >+60% spiking, +15..+60 increasing, +-15 stable, -15..-60 decreasing, <-60% crashing; "avoid items that are bright red" in price or quantity; low-quantity commodities may rise when stock runs out (their shortage predictor tracks quantity remaining = current / average quantity). Market size = sales per day x min price. — [Saddlebag Exchange blog](https://saddlebagexchange.com/blog/wow/how-to-trade-using-our-wow-market-overview) [tool author].
- Classic-era advice: don't undercut by more than a copper; always do the math with deposit and cut first — [Warcraft Tavern, centurion](https://www.warcrafttavern.com/wow-classic/guides/gold-and-trading-guide/) [guide site; per-stack Classic house].

### Inferences
- On Forever (commodity house, LIFO at a price), the old "undercut by 1c" habit is strictly worse than matching: same queue position if you are newest, 1c less. Undercut only when you want to sell ahead of a newer matcher, i.e. a price war has started.
- Matching the floor makes you first only until the next seller posts. Expected fill therefore depends on buyer arrival rate vs competitor posting rate at that price. A thin vanilla market with few sellers favours matching plus periodic reposting; deposits on vanilla mats are tiny (vendor price is pennies), so reposting is nearly free for mats and costly for gear-like commodities with high vendor price.
- Berntsen's tiered-wall rule maps directly onto cheapest-first fill: a buyer asking a quantity larger than the floor tier is filled up through your higher tier automatically. On a thin market this is the commodity-house version of "post at a premium and wait": keep a small tier 30-50% above, it costs only its deposit.
- Price sources for an agent without TSM: our own scans give min price, listed quantity and scan-diff sales; the Saddlebag bands (+-15%, +-60%) and kklzred's volume/price rule can be computed from those directly.

### Gaps
- No primary Blizzard statement on the exact commodity fill order was found; the LIFO claim rests on player reports (several, consistent). Forever's behaviour should be measured on its own house.
- No sourced optimal reposting interval exists; sources give "every few hours", "a few times a day", or "every 10 s while selling" for fast movers.

## 2. Flipping (buy under a reference, relist): reference prices, thresholds, falling knives

### Takeaway
Serious flippers price against blended, slow references (TSM dbmarket = 14-day weighted, region averages, sale averages), not the current minimum, and avoid anything trending down sharply or with growing listed quantity. Published thresholds are personal settings, not standards; the one hard, repeated rule is that the markup must clear the cut (sell price at least cost/0.95) and the risk that the market corrects before you have sold enough to break even.

### Cited Findings
- TSM's default shopping operation uses dbmarket as max price; dbmarket is "a weighted 14-day average ... favoring the most recent 3 days"; dbhistorical is 60 days. Users note dbmarket can be volatile and manipulated, so some blend in crafting cost or regional prices. — search summary of [TSM support: price sources](https://support.tradeskillmaster.com/custom-strings/which-price-sources-can-i-use-and-what-do-they-mean) and [TSM: default operations](https://support.tradeskillmaster.com/en_US/addon/how-do-the-default-operations-work) [official; read via snippet, not full page]. The shopping operation doc confirms max price is a custom string and a max restock quantity caps holdings — [TSM shopping operations](https://support.tradeskillmaster.com/tsm-addon-documentation/tsm-addon-shopping-operations) [official].
- A Wowhead-hosted community flipping guide buys "almost anything under 100%" of market price in its shopping op and, for BoE flipping, targets only expensive items with a threshold built from dbmarket and regional averages — [Wowhead Economy Weekly 128, 2020-06-07](https://www.wowhead.com/news/wowhead-economy-weekly-wrap-up-128-tsm-4-10-alpha-flipping-guide-goblin-lingo-316366) (search snippet; the page body did not load) [community via expert column, single source].
- Break-even worked example: bought 61 Arcanoweave Bolts at avg 550g after a 580->700g move, sold 8 at 700g, then the market corrected. Commenter: at 550 cost / 700 sale "you'd need to sell 48 bolts to break even", too much risk; slow-moving commodity plus too small a markup is the flaw. Another: price flipped stock at about 105% to cover the cut; sell it "as quickly as possible". Another: look for gaps in the listing ladder (e.g. 120-135, 160-165, 185-210), buy the lower bracket, post at the higher, check price history first to see if the item is collapsing. — [r/woweconomy thread 1s73umz, 2026](https://arctic-shift.photon-reddit.com/api/comments/search?link_id=1s73umz&limit=100) [community]. (Note: the "48 to break even" arithmetic as reported does not obviously follow from 61 x 550 / (700 x 0.95) = 50.5; the commenter may have rounded or excluded the cut. Treat as approximate.)
- Supply is the hard side: "demand is easy to estimate ... supply is harder because the auction house shows only part of the market" (Graymyst); flip fast movers posted below crafting cost, avoid slow movers that are easy to obtain (JoshJorges). — [same thread](https://arctic-shift.photon-reddit.com/api/comments/search?link_id=1s73umz&limit=100) [community].
- Non-commodities: lower the sale-rate filter and raise minimum prices; local-realm items (random drops: recipes, BoAs) can't be mass-produced, so buy-low repost-high works better there, with "far less competition" but slower sales. — [Saddlebag Exchange](https://saddlebagexchange.com/blog/wow/how-to-trade-using-our-wow-market-overview) [tool author].
- Classic-era basic flip with expiry math: buy at 6g an item that normally sells at 10g, relist 48 h at the normal price, vendor it if it expires twice; for a 48 h listing it can expire twice before you lose, for 24 h four times. — [Wowpedia, Working the Auction House](https://wowpedia.fandom.com/wiki/Working_the_Auction_House) (search snippet; page not fetched) [wiki; per-stack house].
- "Resetting a price could double your gold on paper, but it rarely works out that way" — Wowhead economy column on flipping (search snippet, [Wowhead EW 128](https://www.wowhead.com/news/wowhead-economy-weekly-wrap-up-128-tsm-4-10-alpha-flipping-guide-goblin-lingo-316366)).

### Inferences
- Rule set an agent can apply (my synthesis, not a published operation): buy only if (a) price <= ~0.8 x a slow reference (14-day median of our scan minimums) and the target sell price x 0.95 minus deposit exceeds cost by a margin worth the holding risk; (b) listed quantity is not rising and price is not in the "decreasing/crashing" band; (c) the quantity bought is no more than what scan-diff sales say clears in one to two days at the target price. (c) is the direct lesson of the Arcanoweave post: size to sell-through, not to what is cheap.
- The ladder-gap trick (buy the lower bracket, post at the next) is the commodity-house form of flipping and suits Forever, where a thin vanilla market often shows a few cheap units under a wall. Profit = (next bracket x 0.95 - cost) x units; it fails when the gap was a falling market (check that the gap units are new, not the market moving down).

### Gaps
- I could not load the Wowhead flipping guide's body or any TSM-published flipping thresholds; the "<100% dbmarket" figure is one author's setting.
- No source gives a validated falling-knife filter beyond "check history / avoid red markets".

## 3. Resets: when they work, the math, thin markets

### Takeaway
Experts treat resets as high-risk and do them only where competition is near zero, supply is limited and inflow slow: buy out the few units below your target, relist a few (not all) slightly above your true minimum, late at night or when rivals are offline. On a large shared market (retail's region-wide commodities) player reports are nearly uniformly failures; on a single-server, thin market they used to work. Forever's per-faction houses on a vanilla game are the thin case, so resets are plausible there but must be sized so that one or two resales repay the buyout.

### Cited Findings
- Cold (Cold's Gold Factory, 2011): "highly risky"; rarely attempted unless competition is "next to none". Short-term reset = buy all units below target and relist higher; long-term reset (constant re-buying of undercuts) suits rare commodities and "is rarely sustainable". Tips: wait until only a few units need buying (low outlay, faster payback); reset late at night so you are the last poster; reset when main competitors are offline; post only a few at a time (flooding invites undercutting and cancel fees); price a bit above your true minimum to leave room. Example: Black Vitriol bought for "mere silvers", 2-3 relisted at 25g each, one sale repays the buyout. Reader reports: Eight of Stones bought <200g, reset to 1800g, held ~1k; a 48 h glyph/essence reset failed because "mats were posted faster than they could be bought", leaving surplus bought above market; ~380 Fortune Cards at 10g relisted ~20g sold out in an hour. — [Cold's Gold Factory, 2011-03-10](https://coldsgoldfactory.blogspot.com/2011/03/tips-for-resetting-market.html) [expert; per-stack, single-realm house].
- Berntsen: resets mostly hit cooldown- or material-limited items; keep stock priced higher to profit when someone resets you. — [Engadget 2013](https://www.engadget.com/2013-06-10-gold-capped-how-to-handle-undercutters.html) [expert].
- Retail commodity-era failures (all community, each a single anecdote, consistent with each other): ~1M spent resetting Deviled Eggs 12g->20g, undercut to 12g then 15.5g within 20 min by a seller with "big stocks"; glyphs reset to 299g relisted at ~50g by others; Essence of Fire 50s->50g undercut to 1g; Lynxfish reset to 140g collapsed within a day ("price spikes attract sellers who dump stock"); a whale exiting Lynxfish with 40k listed at 12.5g. One player: before region-wide commodities, buying out a reagent on one server and relisting often worked; after, too many sellers. — [r/woweconomy "resetting" search results, 2024-2026](https://arctic-shift.photon-reddit.com/api/posts/search?subreddit=woweconomy&query=resetting&limit=25) [community].
- "A true reset can take hundreds of thousands to millions of gold" on retail; resets work because "many buyers take the lowest listed price without checking the stable price"; if it moves against you, either take the loss or buy more. — [r/woweconomy thread 1s73umz](https://arctic-shift.photon-reddit.com/api/comments/search?link_id=1s73umz&limit=100) [community].
- Counter-play reported: sellers buy cheap stock and "dump it back when others try to reset" — [Blizzard forums reply, Reaper, 2022](https://us.forums.blizzard.com/en/wow/t/for-new-ah-sellers-a-reminder-about-how-the-auction-house-works/1260791) [community].

### Inferences
- Reset feasibility test for Forever (synthesis): cost C = sum of listed units below target P; reset pays if (units sellable at P before refill) x 0.95P - deposits > C - (residual value of unsold units). With Cold's rule, prefer markets where C <= ~1 to 3 resales at P, i.e. only a handful of units under the target. On a 10g bankroll this restricts resets to cheap, thin items (Cold's "mere silvers" case), never a material with many farmers (the Deviled Egg / Lynxfish failure: many holders with stock outside the AH).
- Three separate pools (Horde, Alliance, Neutral) mean a reset on one faction house faces only that faction's sellers, closer to the old single-realm house than to retail's region house. This is where the pre-9.2.7 "it often worked" report is the relevant evidence.
- The "only a few relisted" tip matters more under LIFO: whoever relists last at your price sells first, so a big wall invites a 0c matcher to sell ahead of you on your own reset.

### Gaps
- No source measured refill rate after a reset; it must come from our own scans (time for listed quantity under P to recover after a buyout).
- No Forever-specific reset reports were found.

## 4. Capital management for a tiny bankroll

### Takeaway
No credible documented "10g to X" Classic challenge with logged results was found; the sources that exist are commercial. What experts and experienced players do say: start with single cheap items, keep reserve gold, size each position to what sells in your liquidation window, diversify so one crash does not sink you, and treat the time held as risk. With a small bankroll, liquidity (fast sell-through) beats margin.

### Cited Findings
- Flipping can't be done "without already having enough gold to make it worthwhile"; start with single items, then buy whole item types once you can afford it; diversify so a single crash does not sink you; buy-and-hold when you expect a rise. — [Warcraft Tavern, centurion](https://www.warcrafttavern.com/wow-classic/guides/gold-and-trading-guide/) [guide site].
- Order size has no formula; it depends on risk tolerance, capital, and what you can afford to lose — [r/woweconomy, PlasticAngle](https://arctic-shift.photon-reddit.com/api/comments/search?link_id=1s73umz&limit=100) [community].
- At very large scale players still keep most gold idle: one with ~550M liquid "rarely invests more than few million here and there"; patch-cycle commodity bets returned "5-10% or something ... not really worth the risk" for one player and "didn't really work this cycle"; another compared 7 Jul to 8 Sep prices and found "almost nothing rose" except a few commodities. — [r/woweconomy thread 1wabyc8, 2026](https://arctic-shift.photon-reddit.com/api/comments/search?link_id=1wabyc8&limit=100) [community].
- A "10 gold to 25 gold" TBC Classic AH challenge exists (buy raw materials, sell processed goods) on a boosting site — [boostmatch.gg](https://boostmatch.gg/blog/wow-anniversary/articles/tbc-classic-ah-gold-challenge-10-to-25-gold) [commercial, not read; weak]. Timesaver claims 20-60g/hour active flipping with a 100-300g Classic Era bankroll — [timesaver.gg](https://timesaver.gg/blog/wow-classic-era-auction-house-flipping-gold) (search snippet) [commercial, weak, unverified]. Gigwise: list 5-10% above market value, start small, keep gold in reserve — [Gigwise](https://www.gigwise.com/?p=42523) (snippet) [weak].
- The "buy raw, sell processed" path is fragile: Forever's first vendor-price change made the Iron Grenade vendor shuffle lose money (inputs 5s vendor value, three grenades vendor 3s75c, -1s25c per craft) after a weekly reset; value bag materials at current prices, not cost. — [guided.news, 2026-11-11](https://guided.news/en/news/wow-forever-iron-grenade-vendor-shuffle-loss/) [news, citing Wowhead].

### Inferences
- With 10g where Thick Leather is ~6s, the bankroll is ~170 units of a mid material, so position count is limited by attention, not money; the binding constraint is sell-through and deposit loss, not capital. Compounding comes from turning the bankroll over many times (fast movers, small margins after cut) rather than from large spreads.
- A sizing rule consistent with all sources (synthesis): no single position over the units that scan-diff sales say clear in ~1 day at the target price; keep a reserve (some fraction unspent) to catch snipes; drop a position that has not sold after two expiries (Wowpedia's expiry math) or whose market enters a decreasing band.
- Black Lotus at ~8g is the ceiling item for this bankroll and should be avoided early: one bad buy is most of the capital.

### Gaps
- No first-hand logged small-bankroll challenge (blog or video with numbers) was found; The Lazy Goldmaker and other well-known goldmakers' challenge content was not located in this pass.

## 5. Vendor arbitrage

### Takeaway
Buying AH listings priced below vendor sell price is a risk-free floor trade and the standard first rung for a broke trader; it is competitive wherever sniping addons run but recurs because new players undercut blindly. Expert pricing strings put `vendorsell` in the minimum so they never sell below it. Limited-supply vendor items resold on the AH were not covered by any source found.

### Cited Findings
- Sellers who undercut can end up below vendor price; check vendor value and the listing fee — [Blizzard forums PSA](https://us.forums.blizzard.com/en/wow/t/psa-auctioning-and-vendor-price/275627) (snippet) [community]. Early on sellers may be "driving the price below vendor level" — [Warcraft Tavern](https://www.warcrafttavern.com/wow-classic/guides/gold-and-trading-guide/).
- Vendor a grey/non-gear item only when AH asks are less than double or triple vendor price — [Wowhead Classic forums](https://classic.wowhead.com/forums/topic/206422) (snippet) [community].
- `vendorsell` as a floor term in the minimum price — [Sygon_Paul, 2024](https://arctic-shift.photon-reddit.com/api/posts/ids?ids=1kerv5g,1efmzke,1lefl2h).
- Forever has already changed vendor prices once (weekly reset after launch), apparently to kill vendor shuffles; more changes possible — [guided.news, 2026-11-11](https://guided.news/en/news/wow-forever-iron-grenade-vendor-shuffle-loss/).

### Inferences
- On a commodity house the snipe is "ask for exactly the units priced below vendor"; the house fills cheapest first, so the buy is exact and riskless apart from vendor-price changes. No deposit is involved (you vendor, not relist). This is the safest use of a 10g bankroll and can run every scan.
- Forever's changing vendor prices mean the vendor price must be read from the client at the time, not from a table.

### Gaps
- No source on how often sub-vendor listings appear in Classic/Anniversary, or on limited-supply vendor items (e.g. vendor recipes) resold on the AH.

## 6. Crafting arbitrage and shuffles

### Takeaway
Evaluate a craft as (sale price x 0.95 - deposit expected to be lost) vs the higher of material market value and vendor value; experts floor prices at `max(cost, vendorsell, crafting)` x margin / 0.95. Crafting markets are limited by what sells per week, not what you can make.

### Cited Findings
- Base operation `1.1 * max(smartavgbuy, vendorsell, crafting) / 0.95`: 10% minimum profit, cut handled by /0.95 — [Sygon_Paul, 2024](https://arctic-shift.photon-reddit.com/api/posts/ids?ids=1kerv5g,1efmzke,1lefl2h).
- Price to sell your weekly crafting volume and hold; more competitors -> cut ~20% for more total profit — [Berntsen 2013](https://www.engadget.com/2013-06-10-gold-capped-how-to-handle-undercutters.html).
- Before investing in a craft, check market size (sales per day x price); a ~60k/day market is weak vs millions/day — [Saddlebag](https://saddlebagexchange.com/blog/wow/how-to-trade-using-our-wow-market-overview).
- Over-production loss: ~1,500 flasks crafted at 300-400g each, then mats dropped ~100g per flask and the market kept falling — [r/woweconomy, QueenBaluli, 2024-11](https://arctic-shift.photon-reddit.com/api/posts/search?subreddit=woweconomy&query=resetting&limit=25) [community].
- Crafting only pays for in-demand items; don't dump every craft at once — [Blizzard Watch, Matthew Rossi, 2019](https://blizzardwatch.com/2019/08/28/beginners-guide-grubbing-slaughtering-ruthless-ah-speculation-gold-wow-classic/) [games press; Classic].

### Inferences
- Under the commodity house the craft's input price is what the house fills for that quantity (walking the ladder), not the minimum price; an agent should cost a craft at the quantity-weighted fill price.

### Gaps
- No source on Forever's new recipes' economics.

## 7. Risk: how goldmakers lose money

### Takeaway
The losses sources report are: buying more than sells before the market corrects, resets into markets with outside stock or many farmers, over-production, patch/season-driven crashes, bots dumping, and (in per-stack days) deposits on repeated expiries. They size it out by limiting positions to sell-through, diversifying, and avoiding falling markets.

### Cited Findings
- Bots: "20-25 bot accounts with the same naming pattern in most markets", dumping large stacks — [r/woweconomy, NePeNeMi, 2026](https://arctic-shift.photon-reddit.com/api/comments/search?link_id=1wabyc8&limit=100) [community]. Patch/season: materials drop at patch release and recover; new content adds supply ("every M+ is 5-14 roots"). — same thread.
- Demand falls fast and unsold slow stock causes large losses — [r/woweconomy, Esploratore123, 2026-09](https://arctic-shift.photon-reddit.com/api/posts/search?subreddit=woweconomy&query=resetting&limit=25).
- Fake-demand and bait tactics reported: low-priced bait listings then reselling higher; second accounts bidding to fake demand — [Blizzard forums replies, 2022](https://us.forums.blizzard.com/en/wow/t/for-new-ah-sellers-a-reminder-about-how-the-auction-house-works/1260791) [community; bids don't exist on commodities].
- Vendor-price changes by the developer (Forever, Nov 2026) — [guided.news](https://guided.news/en/news/wow-forever-iron-grenade-vendor-shuffle-loss/).
- Rare items sell for a lot but slowly; expect to relist several times — [Warcraft Tavern](https://www.warcrafttavern.com/wow-classic/guides/gold-and-trading-guide/).

### Inferences
- On commodities, cancel cost is only the deposit, a fraction of vendor price; for vanilla mats risk is almost entirely price risk, not fee risk. For items with high vendor price, repeated 48 h deposits (60% of vendor price each time) become the main cost; prefer 12 h listings when reposting often.

### Gaps
- No quantified loss rates from any expert.

## 8. Gear/BoE flipping on per-listing items

### Takeaway
Per-listing (non-commodity) items behave like the old house: realm/faction-local, slow, less competition, random drops that can't be mass-produced. Experts use high minimums and low sale-rate filters, flip only high-value items, and expect multiple relists.

### Cited Findings
- Non-commodities: lower sale rate, raise minimum price; slow but "far less competition"; buy-low repost-high works because drops can't be mass-produced; use sniper alerts for very low prices — [Saddlebag](https://saddlebagexchange.com/blog/wow/how-to-trade-using-our-wow-market-overview).
- BoE flipping op targets only expensive items, threshold from dbmarket and regional averages — [Wowhead EW 128 (snippet)](https://www.wowhead.com/news/wowhead-economy-weekly-wrap-up-128-tsm-4-10-alpha-flipping-guide-goblin-lingo-316366).
- Sell by server type and buyer persona (RP servers for transmog/rares; raiding servers for gear; collectors) — [r/woweconomy, Unable_Tennis_7236, 2025-05, score 63](https://arctic-shift.photon-reddit.com/api/posts/ids?ids=1kerv5g,1efmzke,1lefl2h) [community; retail cross-realm].
- Pristine Black Diamond sold "for over 1,000 gold" in vanilla; rare items need several relists — [Warcraft Tavern](https://www.warcrafttavern.com/wow-classic/guides/gold-and-trading-guide/).

### Inferences
- With a 10g bankroll, gear flipping is a late rung: each listing's deposit is a share of a high vendor price, sales are slow, and pricing a random-suffix item needs per-suffix history that our scans must build first.

### Gaps
- No source on pricing random-suffix ("of the Bear" etc.) items specifically.

## 9. Competitive dynamics: undercut bots, price wars, walls, cartels

### Takeaway
Undercutters and price wars are mostly ignorable for patient sellers (Berntsen); walls signal a large holder and a price floor others will defend; resets are fought by stock holders dumping. Cartels are mentioned only vaguely.

### Cited Findings
- Ignore undercutters; count units below you — [Berntsen](https://www.engadget.com/2013-06-10-gold-capped-how-to-handle-undercutters.html).
- Holders with stock outside the AH defend prices within minutes ("I have big stocks") — [Deviled Egg post](https://arctic-shift.photon-reddit.com/api/posts/search?subreddit=woweconomy&query=resetting&limit=25).
- A whale exiting a reset: buying their wall "rewards the whale with an exit" ~20% above market; forecast floor below — [Lynxfish forecast post, 2026-06](https://arctic-shift.photon-reddit.com/api/posts/search?subreddit=woweconomy&query=resetting&limit=25) [community].
- Spreadsheet-driven cartels sharing control of commodity markets are mentioned in a search snippet without detail — [search result, unattributed](https://www.cgmagonline.com/articles/mastering-the-auction-house/) [weak, uncorroborated].
- Undercut "within the hour" by addon users on Anniversary servers — [boostmatch.gg](https://boostmatch.gg/blog/wow-anniversary/articles/tbc-classic-ah-gold-challenge-10-to-25-gold) (snippet) [commercial, weak].

### Inferences
- A wall on a thin Forever market is information: someone holds stock and has chosen that price. Matching it puts you in the LIFO queue ahead of them; going far below it invites their dump. Buying through a wall to reset is buying their exit.

### Gaps
- No documented Classic/Forever cartel or bot behaviour found.
