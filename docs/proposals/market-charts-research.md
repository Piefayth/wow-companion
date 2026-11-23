# Market charts and deal finding: research

Surveyed 2026-11-21. Nothing was downloaded, run or tested in game. Source tags in `[brackets]` are listed with URLs in the last section.

**Labels.** **H** = a heuristic, needs the player's approval before adoption. **Not H** = arithmetic, an observed value, a proof from the game's rules, or display. **Fit** = Direct, Adapt, or No for our data. **Checked** = the formula was read a second time in the primary file. "Ours" = our own derivation, done by no surveyed tool.

## The 15 best ideas for us

1. **Count only what the scans prove left.** At each price, at least `max(0, safe - now)` units left before they could expire. Today's `min(safe, was - now)` can count a short listing's natural expiry as a sale (worked example in 2.2). Not H. Ours, built on Auctioneer's Stat-Purchased band test `[auc-purchased, Checked]`.

2. **Measure rate against hours actually watched.** Rate = proven units / hours in intervals where some listing could not have expired. Show the evidence: "12 left in 31 watched hours (est.)". A long gap then reads as "unknown", never "no demand". Not H for the arithmetic, H if read as demand. Ours, correcting the trap in Universalis's fixed-window velocity `[universalis-stats, Checked]`.

3. **Take our own activity out of the market's numbers.** Our own purchases and cancels currently count as market demand, so using Deals inflates the next estimate. Remove them with the ledger and the owner field. Not H. Ours.

4. **Cost to buy N, by walking the listings.** Every deal quotes the true blended cost and the price of the last unit, and a depth ladder shows it. This is the best chart our data can draw exactly. Not H. Undermine Exchange `[shatari-detail]`, KillSync `[killsync]`, EVE tools `[eve-depth-post]`.

5. **Days to clear.** `(units listed at or below our price + our units) / rate`. Deals caps a buy at 3 days of sales but ignores the stock already ahead of us at the destination, which this fixes. H, because the rate is an estimate. Little's law `[little]`, EVE-derived.

6. **Read the bid fields we currently drop.** The replicate list gives `minBid`, `bidAmount` and `highBidder` `[blizz-ah-doc, Checked]`. A listing that ended with a bid is a second kind of evidence, and bid-won sales are invisible to us today. Not H to store, H to count as sold.

7. **Replace "seen leaving at or above this price" as proof.** One cancelled overpriced listing currently satisfies the gate in `DealsTab.lua:106`. Keep removed units by price and use their unit-weighted median or a chosen percentile. H. AHDB's weighted median `[ahdb-history, Checked]`, Aux `[aux-history, Checked]`.

8. **Chart the floor plus a typical-ask band, not candles.** Draw the lowest ask as the line, and the cheapest-15% price to the unit-weighted median as a band. We have asks, not trades, so candles would imply data we lack. Band choice H. TUJ `[newsstand-parse, Checked]`, AHDB `[ahdb-graph]`.

9. **Net-of-cut arbitrage chart.** Plot house A's ask against house B's price after B's cut, and shade where buying A pays. It turns the Deals calculation into one picture. Not H. Ours, from the EVE break-even `[eve-book]`.

10. **Tiered history built on the PC.** Keep raw scans on the PC, and ship a compact rollup that the game reads at reload: recent scans raw, then daily `{min, median, quantity, scans}`. This lifts the 60-hour limit without growing SavedVariables. Retention values H. AHDB `[ahdb-history, Checked]`, Oribos's packed data `[oribos-fork]`.

11. **Inflow beside outflow.** Show new units listed next to units that left. Rising listings with flat removals is a market filling up. Not H for inflow. gw2bltc `[gw2bltc-help]`.

12. **A strict personal ledger.** Record buys, deposits, sales, expiries and cancels from mail and events. Match lots first-in, first-out, and leave sales with unknown cost out of profit, shown as "unmatched". Not H, the matching policy is the player's choice. BeanCounter `[beancounter]`, Journalator `[journalator-mail]`, Flipping Utilities `[fu-history]`.

13. **A controller chart mode with a fixed readout.** Confirm enters the chart, d-pad steps scan by scan, triggers change range, shoulders switch house, back leaves. The values sit in a fixed panel, so nothing depends on hover. Not H. Adapted from Microsoft's gamepad guidance `[ms-gamepad]`.

14. **Sparkline in each Deals row, with a grey normal band and the latest value.** It answers "cheap compared to what?" without opening the item. Band width H. Tufte `[tufte-spark]`.

15. **Weekday and hour heatmap with empty cells left blank.** It shows when an item is cheap or moves, once scans cover those hours. TUJ fills empty cells from neighbours, which makes unobserved hours look observed, so do not copy that part. Not H for cell values, colour clamp H. TUJ `[newsstand-item]`, Undermine Exchange `[shatari-detail]`.

## What limits this report

- **TSM's site says it does not allow AI agents or automated tools** `[tsm-news]`. We stopped reading it on seeing that, and did not use archive copies. Support pages read before then are cited; the TSM blog is unread. Exact TSM constants come from a third-party WotLK-era port on GitHub, so current TSM may differ.
- **Reddit and web.archive.org were unreachable.** r/woweconomy is missing from the practice findings, and dead sites were read from their source code only.
- **Most quotes passed through a summarising fetch tool.** Those marked **Checked** were re-read in the primary file. Check any other formula against its link before porting it.
- **Closed or unpublished:** TSM's sale rate and sold per day, Saddlebag's best-deals and shortage formulas, WoWAuctions' bands and market value, GE Tracker, gw2efficiency, and Market Watcher's indicators.
- **Unmeasured on our client:** the time-left floors, whether `owner` is filled for other sellers, what `saleStatus` means, safe `Line` counts, and whether rows can arrive without item data.

## 1. Chart design

| Idea | Who | Why it is good | Fit | H? | Source |
|---|---|---|---|---|---|
| Range buttons 2w, 1m, 3m, 6m, 1y, All | TUJ, Undermine Exchange | Fast navigation | Direct as history grows | Not H | `[shatari-detail]` |
| Short ranges 1W, 2W, 3W, 1M | WoWAuctions | Suits a short history | Direct, start here | Not H | `[wowauctions]` |
| Resolution tied to range: 24h at 5m, 7d at 1h, 6m at 6h, 1y at 24h | OSRS Wiki | Readable, bounded storage | Direct, limited by scan frequency | Not H | `[osrs-prices]` |
| Price area plus quantity line | TUJ, Undermine Exchange | Shows whether supply backs a move | Direct | Not H | `[shatari-detail]` |
| Daily min, median, quantity band | Adam4EVE, AHDB | Shows supply shocks without claiming sales | Direct | Not H | `[adam4eve]` `[ahdb-history]` |
| Min-to-median range bars with a median cap | AHDB | Honest per-day spread | Direct, a good long-range view | Not H | `[ahdb-graph]` |
| Candles from scan floors | AHPriceGraph, TUJ's unfinished code | Familiar | **Poor.** No open or close trades, and evidence for candles is thin `[candle-study]` `[marshall]` | H | `[ahpricegraph]` `[newsstand-item]` |
| Moving averages and Donchian channel | EVE client | Trend and range | Adapt to asks, label as asks. Needs daily data | Window H | `[brave-wiki]` |
| Cumulative depth chart | Steam, KillSync | Shows price against quantity | Direct, sell side only | Not H | `[steam-market-js]` `[killsync]` |
| Depth heatmap (price by time, shaded by units) | Nobody surveyed | Would show walls forming and clearing | Direct from scans, needs PC rollup. Ours | Binning H | none |
| Weekday and hour heatmaps | TUJ, WoWAuctions, Undermine Exchange | When to buy or post | Direct, once hours are covered | Not H | `[newsstand-item]` |
| Heatmap colour clamped to p15 to p85 | Undermine Exchange | Outliers do not wash it out | Direct | H (display) | `[shatari-detail]` (read only in summary) |
| Y-axis clamp at `p95 * 1.1` | Undermine Exchange | One spike cannot flatten the chart | Direct, must mark clipped points | H (display) | `[shatari-detail, Checked]` |
| Y-axis at `q3 + 1.5 * iqr` | TUJ | Same goal | Direct | H (display) | `[newsstand-item]` |
| Shared readout at a vertical line | Undermine Exchange, TSM | Reads all series at one time | Direct, moved by d-pad | Not H | `[shatari-detail]` `[tsm-graph]` |
| Drag to zoom, 4-hour minimum | TUJ | Prevents meaningless zoom | Adapt to trigger steps | Not H | `[newsstand-item]` |
| Selected span drives the stats | Warcraft Logs | One view answers "what about this week?" | Direct | Not H | `[archon-wcl]` (excerpt only) |
| Per-house bars | Undermine Exchange | Compact comparison | Direct for two houses | Not H | `[shatari-detail]` |
| House price as a percentage of the other | TUJ | Instant relative read | Direct | Colour bands H | `[newsstand-category]` |
| Small multiples on one scale | Tufte | Fair comparison | Direct | Not H | `[small-multiple]` |
| Weekly % change from a chosen start | Saddlebag | Compares items on one scale | Direct after weeks of data | Not H | `[saddlebag-deltas]` |
| Five market-state labels | Saddlebag | Scannable in lists | Direct on our baseline. Its WoW and FFXIV docs use different cutoffs (60% and 66%) | H | `[saddlebag-wow]` `[saddlebag-ffxiv]` |
| "Last seen" when out of stock | TUJ, Undermine Exchange | Separates no stock from no data | Direct | Not H | `[shatari-api]` |
| Data-age colours | Oribos, Steam Dashboard, TSM | Vital with reload-only data | Direct | Thresholds H | `[oribos-fork]` `[steamdash]` |
| Annotations | Not found on any surveyed price chart | Patch, reset and own-trade marks explain moves | Own buys and sells are exact. Ours | Not H | none |

**Fixes for `PriceChart.lua`.** Bars show raw units per record, so a long gap looks like a demand spike; plot a rate. Lines join across long gaps, implying prices nobody observed. Where to break a line is a threshold, so H.

### Drawing it in WoW

`CreateLine`, `SetStartPoint`, `SetEndPoint` and `SetThickness` are in Blizzard's 1.60.1 API docs `[blizz-line-160]`. We already use them, as does Details! `[details-charts]`. LibGraph r49 and the TSM mirror we read rotate textures instead `[libgraph]` `[tsm-graph]`, which we do not need.

| Element | Build | Regions | Precedent |
|---|---|---|---|
| Line or sparkline | One pooled `Line` per segment | N-1 | Details! |
| Filled area | Rectangle plus `SetVertexOffset` on the top corners | N-1 | Untested; TSM uses rectangle plus triangle |
| Range bar | Texture plus a 2 px cap | 2N | AHDB |
| Heatmap | One `SetColorTexture` cell each | 168 for 24x7 | None found |
| Crosshair | Two 1 px textures, a dot, a label | about 4 | TSM |
| Depth bar | Plain texture | 1 per row | AHDB |

- **Budget:** TSM caps a plot at 300 points with a step of at least 3 px `[tsm-graph]`. Details! draws 50 points a frame `[details-charts]`. No measured limit exists for 11.x, so ours must be profiled. Any cap is H.
- **Redraw only on data or size change.** During navigation, move only the crosshair. Moving many visible regions is the main reported cost `[wowi-fps]`.
- **Pools:** use `CreateUnsecuredObjectPool` for lines. Plain `CreateTexturePool` aliases the secure version `[blizz-pools]`.
- **Do not pass StatusBar's `interpolation` argument**, which is 12.0 only `[wiki-statusbar]`.

## 2. Metrics

### 2.1 Price formulas

| Metric | Exact formula | Who | Fit | H? |
|---|---|---|---|---|
| Market value | Sort units. Keep at least the first 15%, stop at 30% or at a jump of `>= 1.2x`. Drop values `>= 1.5` SD from the mean, average the rest. Average each day, then weight 15 days | TSM `[tsm-port]` `[tsm-mv]` | Direct | H |
| TSM day weights | Day 0 to 14: `132,125,100,75,45,34,33,38,28,21,15,10,7,5,4` | TSM port | Direct | H |
| Historical | 60-day average of market value | TSM `[tsm-sources]` | After 60 days | H |
| Cheapest-15% price | Buy `ceil(total * 0.15)` units cheapest first; `ceil(spent / bought)`, last auction pro rata | TUJ `[newsstand-parse, Checked]` | Direct | H |
| Unit-weighted median | First price where `acc * 2 >= total` | AHDB `[ahdb-history, Checked]` | **Best typical ask** | Statistic Not H, its use as fair price H |
| Aux value | Weighted median of the last 11 daily minimums, weight `.99 ^ days` | Aux `[aux-history, Checked]` | Direct, add a maximum age | H |
| Oribos market | Median of daily lowest over 4 days | Oribos `[shatari-addon]` | Direct per house | H |
| Recursive averages | `(avg3*2 + day)/3`, `(avg7*6 + day)/7`, `(avg14*13 + day)/14` | Auctioneer `[auc-simple]` | Tiny storage, no outlier filter | H |
| Histogram quartiles | 300 buckets, step `ceil(buyout/100)`, read at count/4, /2, 3/4 | Auctioneer `[auc-histogram]` | Direct, heavier | H |
| StdDev trim and confidence | Keep `abs(p - mean) < 1.5*sd`; `z = .15*avg*sqrt(n)/sd` | Auctioneer `[auc-stddev]` | Weak for small n | H |
| Fuzzwork price | Weighted average of the cheapest 5% of units, excluding prices over 100x the lowest | Fuzzwork `[fuzzwork]` | Direct | H |
| Modified z-score | `0.6745 (x - median) / MAD`, flag `abs > 3.5` | NIST `[nist-outliers]` | Direct, but MAD is 0 when most listings share a price | Threshold H |
| Hampel filter | Outlier outside `median +/- h * 1.4826 * MAD`, commonly `h = 3` | `[sas-hampel]` `[mad]` | Good on a per-scan series | H |

**Details to get right.**
- TSM's docs and its port disagree on the standard deviation (sample in the example, population in code) `[tsm-mv]` `[tsm-port]`.
- SD filters cannot reject an outlier in very small samples: one extreme point among n has z = sqrt(n-1), under 1.5 for n <= 3. Use medians there.
- Auctionator's `GetMeanPrice` looks wrong in the fork read, mixing numeric and string keys `[auctionator-db]`.
- CraftSim's profit probability has a tail error and an unweighted variance. Do not copy it `[craftsim-stats]`.

### 2.2 Separating sales from cancels and expiries

**No tool surveyed separates bought from cancelled using scans.** WoWAuctions says outright that "Cancelled and relisted auctions count as sales" `[wowauctions]`. gw2bltc defines Sold as "filled or cancelled" and calls the figures estimations `[gw2bltc-help]`. Our label should be "left early (est.)", and "sold" only for the player's own sales.

| Method | Who | Fit | H? |
|---|---|---|---|
| Vanished sooner than the band's minimum | Auctioneer `[auc-purchased, Checked]`, Market Watcher `[market-watcher]` | **Ours already** | Proof that it did not expire: Not H. Calling it bought: H |
| Diff by auction ID | TUJ, Undermine Exchange, EVE | **No.** The replicate list has no auction ID `[blizz-ah-doc, Checked]` | |
| Partial fill as sure evidence of a trade | EVE Market Strategies `[eve-book]` | No, needs stable IDs | |
| Count a removal only if it is at most 4% of mean daily volume | EveKit `[evekit, Checked]` | No. It calibrates on true volume, and its author calls the 4% weakly supported | H |
| Same count reappears at a new price: a reprice | Ours | Direct | H |
| Confirm absence over two scans | EVE book, adapted | Direct, delays data by one scan | H |
| Calibrate on the player's own listings | Ours | Biased to how the player prices | H |

**Scale of the error:** in the EVE backtest, counting every vanished order as a trade overshot real volume by "almost 200%" `[eve-book]`.

**Band floors.** Sources disagree on Very Long. Auctioneer's Classic table says `43200 -- 8 hours`, which is 12 hours in seconds and so contradicts its own comment `[auc-const, Checked]`. We avoid this by asking the game: `C_AuctionHouse.GetTimeLeftBandInfo` returns minimum and maximum seconds `[blizz-ah-doc, Checked]`, and `Market.lua:200` stores it per scan. Keep doing that.

**Problems this research exposed in our estimator (`Market.lua`, `DealsTab.lua`).**

1. **`goneBetween` is not a proof** (`Market.lua:73`). Example at one price: 5 units Short and 5 units Very Long, then 5 units remain. It reports 5 gone, yet the Short stack may have simply expired and the Very Long stack may be the 5 remaining. The proven count is `max(0, safe - now)` = 0.
2. **`perDay` mismatches its window** (`Market.lua:231-242`). The first record's units came from the interval before the window starts, and intervals too long to prove anything still count as days.
3. **Our own trades count as demand** (idea 3).
4. **A partial scan would look like a sell-off.** `Market.lua:160` skips rows with no `itemID` and never checks `hasAllInfo`, and reading starts at the first list event, while item data may still be loading. Whether rows actually arrive empty is unverified. Universalis warns of the same failure `[universalis-listings]`.
5. **UI wording.** The Deals history line says "sold up to" with no "est." (`DealsTab.lua:401`).

### 2.3 Rate and honest uncertainty

- **Velocity:** Universalis uses `sum(quantity in window) / window days` `[universalis-stats, Checked]`. We should divide by watched time instead.
- **Interval:** for k events in exposure T, the exact Poisson interval is `chi2(a/2; 2k)/2 <= mu <= chi2(1-a/2; 2k+2)/2`, divided by T `[poisson]`. With zero events the 95% upper bound is about `3/T` `[rule-of-three]`. Not H as statistics, but assuming Poisson is H.
- **Count events, not units.** One buyer taking 10 stacks is one decision, so an interval on units is too narrow. Ours.
- **The bought share cannot be identified from scans.** `removed = bought + cancelled`, and no data here splits them. Any share is H.
- **Hide statistics under a minimum sample.** Undermine Exchange hides below 5 to 6 samples `[shatari-detail]`; Auctionator's trend addon says "Not enough scans" `[auctionator-trends]`. H.
- **Say it in counts:** "4 removals in 31 h". For chances, "about 7 in 10" reads better than a density `[kay-bus]`.
- **Volatility flag:** TUJ warns when `std / mean > 0.33` `[newsstand-item]`. H.

### 2.4 What does not exist for us

DBRegion values, TSM's sale rate and sold per day, and TUJ's global statistics all need other players' or realms' data. See "Ideas that do not fit".

## 3. Deal finding

### Fees

| Fact | Value | Status |
|---|---|---|
| Cut | 5% faction, 15% neutral | Agreed by guides, and Auctioneer's arbitrage searcher uses `0.95` and `0.85`. Read it from the client (`WC.House.Cut`) |
| Deposit | Vendor price x count x duration multiple x house percent | Emulator source `[cmangos-ah, Checked]`, not Blizzard's |
| Neutral deposit rate | Sources say 3x, 5x, or a table fitting neither | **Unverified.** Read the real deposit from the client |
| On sale | Deposit returned | `[wiki-ah]` `[wowx5]` |
| On expiry or cancel | Deposit lost | `[wiki-ah]` `[wowx5]` |

Do not use the main wiki's 15/30/60% rates, which that page marks outdated `[wiki-ah]`.

### Formulas (Not H unless marked)

```text
Break-even, buy Neutral, sell Horde:  P_horde   > P_neutral / 0.95
Break-even, buy Horde, sell Neutral:  P_neutral > P_horde / 0.85     (about 17.6% above)
Margin:        sell * (1 - cut) - buy
Return:        margin / buy                     (on cost; print the definition)
Target price:  p = (1 + r) * buy / (1 - (1 + r) * cut)        [eve-book, algebra ours]
Cost of N:     sum of the cheapest N units
Days to clear: (units at or below our price + our units) / rate     (H)
Deposit risk:  D * (1 - q) / q, q = chance a listing sells          (H)
```

### Ideas

| Idea | Who | Why it is good | Fit | H? | Source |
|---|---|---|---|---|---|
| Walk the book, show shortfall | EVE tools, gw2-arbitrage | Ignoring your own impact overstates profit | Direct, Deals' tiers half do this | Not H | `[eve-depth-post]` `[gw2-arb]` |
| `min()` of hard limits for size | FredFlips | Caps by cash and exit liquidity | Adapt: `min(affordable, units under limit, H days of rate)` | H | `[fredflips]` |
| Newsvendor sizing, `F(Q*) = Cu / (Cu + Co)` | Inventory theory | The principled answer to "how much" | Needs a demand distribution we only estimate | H | `[newsvendor]` |
| Participation cap (10% of daily volume) | EVE book | Avoids flooding the destination | Adapt, our volume is an estimate | H | `[eve-book]` |
| Rank by `volume * sqrt(profit)` | Trading Matrix | One illiquid huge margin cannot dominate | Direct | H | `[trading-matrix]` |
| TUJ deal score: `(median - price) / max(500g, price) * share of realms above` | TUJ | Better than raw discount | Partial, built for many realms | H | `[newsstand-category]` |
| Simple deal %: `(market - min) / min` | NexusHub | Easy to explain | Direct | H | `[nexushub-deals]` |
| Lone cheap ask gap: `(median - lowest) / median` | SteamAnalyst | Detects bait | Direct | H | `[steamanalyst]` (unverified) |
| Upper cap on ingest, 200 to 300% of market by quality | Auctioneer | Keeps troll prices out of history | Direct, high side only | H | `[auc-outlier]` |
| Spike filter, `> 2.5x` 30-day average | EVE tool | Catches suspect prices | Adapt. Our Spiked section is the same idea | H | `[eve-depth-post]` |
| Reprice churn as a competition score | EVE book | Busy items are hard to hold | Adapt from scan diffs | H | `[eve-book]` |
| Collapse repeat appearances of one deal | EVE book | Prevents repeat alerts | Direct | H | `[eve-book]` |
| Composite confidence (0 to 100) | FredFlips, Pricempire | One gate | **Avoid.** Weights are unpublished and hide why. Show the factors | H | `[fredflips]` `[pricempire]` |

### Undercutting and posting

- **Units ahead of me**, rather than any undercut at all: Auctionator `[auctionator-undercut]`. H.
- **Undercut with a market-relative floor**, so one bait listing cannot drag the price down: Auctioneer `[auc-appraiser]`. H.
- **Min, normal and max price, with separate below-min and above-max actions:** TSM `[tsm-auctioning]`. H.
- **Ignore competitors by time-left band:** TSM `[tsm-auctioning]`. H. Suits our data.
- **Post above a wall** and wait for it to break: `[engadget-walls]`. H.
- **Bait floor warning:** a tiny, very cheap listing pulls down what others post `[meinmmo-bait]`. Price from depth, not the minimum. H.
- **Confirm before posting far below reference or vendor price:** Auctionator `[auctionator-saleitem]`. Threshold H.
- **Vendor floor:** never list under `vendor / (1 - cut)` `[lazy-classic]`. Not H.

Seasonality advice conflicts across guides (Tuesday, Monday, midweek, weekend) `[engadget-days]` `[engadget-timing]` `[almar]` `[timesaver]`. Learn it per item from our scans.

## 4. Personal ledger

| Idea | Who | Why it is good | Fit | H? | Source |
|---|---|---|---|---|---|
| Read sales from mail invoices | BeanCounter, Journalator, MarketLens | Real prices, the only true sales we have | Direct | Not H | `[beancounter]` `[journalator-mail]` |
| Consume each post record once when reconciling mail | BeanCounter | No double counting | Direct. It has no mail ID, so guard duplicates | Matching H | `[beancounter]` |
| Types: sale, buy, expired, cancelled | TSM Accounting | Real outcomes | Direct once recorded | Not H | `[tsm-ledger]` |
| FIFO lots with partial fills | Flipping Utilities | Auditable | Direct | Policy choice | `[fu-history]` |
| Weighted-average cost | Flipping Copilot, New Eden Trade | Simpler for stacked buys | Direct, pick FIFO or this | Policy choice | `[copilot-flip]` `[net-post]` |
| Exclude sales of items bought before tracking | FredFlips, Flipping Utilities | Keeps profit honest | Direct, show as "unmatched" | Not H | `[fredflips]` |
| Position record: opened, closed, quantity, spent, received, tax, status | Flipping Copilot | Good schema | Direct | Not H | `[copilot-flip]` |
| Missed-transaction repair queue | Flipping Copilot | Addons do miss events | Direct | Not H | `[copilot-missed]` |
| Ranges 1h to All, plus Session | Flipping Utilities | Fast review | Direct | Not H | `[fu-stats]` |
| Profit per hour over session time only | Flipping Utilities | Ignores idle time | Direct | Not H | `[fu-stats]` |
| Best items, fastest sellers, losses page | ETM, New Eden Trade | Teaches what to stop buying | Direct | Not H | `[etm]` `[net-post]` |
| Per-item success and failure counts, min, max, last sold | Journalator | Real sale rate for our own listings | Direct | Not H | `[journalator-stats]` |
| Share of own postings that sold | TSM SaleRate | True, unlike market estimates | Direct once postings are logged | Not H | `[tsm-values]` |
| Stop posting after N expiries | TSM | Limits deposit loss | Adapt | H | `[tsm-auctioning]` |
| Mark own listing above lowest ask | Augmented Steam | Instant undercut alert | Direct | Not H | `[augsteam-low]` |
| Colour a listing by profit at its price | Flipping Copilot | Shows a loss before posting | Direct | Not H | `[copilot-colour]` |
| Adjust price from own results | Auctioneer `MatchBeanCount` | Learns from sales known to be real | Opt-in only | H | `[auc-beancount]` |
| Gold over time, at most one sample a minute | TSM Accounting | Simple overall graph | Direct | Not H | `[tsm-accounting-port]` |
| Own trades marked on the price chart | Ours | Shows entries and exits against the market | Direct | Not H | none |

TSM's port computes profit as `avgSell - avgBuy` with no lots `[tsm-accounting-port]`. That is not realised profit, so do not copy it.

## 5. Controller and TV distance

| Guideline | Value | Source |
|---|---|---|
| Text, Xbox | 26 px at 1080p, 52 px at 4K, measured ascender to descender | `[xag-101]` |
| Text, Apple TV | 29 pt default, 23 pt minimum | `[apple-type]` |
| Text, Fire TV | At least 14 sp, about 28 px at 1080p | `[firetv]` |
| Safe area | Android 5%; Microsoft 27 epx top and bottom, 48 sides | `[android-tv]` `[ms-tv]` |
| Targets | At least 32 epx high, at most six presses edge to edge | `[ms-tv]` |
| Focus | Always visible, starts top-left | `[ms-gamepad]` |
| Live data | Do not move focus unprompted. If the focused item vanishes, go to a neighbour | `[apple-focus]` |
| Lists and charts | Confirm to engage, back to leave, which prevents focus traps | `[ms-gamepad]` |
| Paging | Triggers page vertically, shoulders page sideways | `[ms-gamepad]` |
| Tooltips | Avoid on TV | `[ms-tv]` |
| Colour | Never the only carrier of meaning; TVs vary | `[xag-103]` `[ms-tv]` |

**What this means for us.**
- The chart's labels use `GameFontHighlightSmall`, well under the TV guidance. Show fewer, larger numbers. Any exact size is H until seen on the player's screen.
- When a rescan removes the chosen deal, `DealsTab.lua:472-476` jumps to the first row. It should go to the neighbour.
- Houses are told apart by colour alone. Add a direct label at each line's end, and a different point shape. Okabe-Ito sky blue `#56B4E9` and orange `#E69F00` are a colour-blind-safe pair `[okabe-ito]`.
- Order menus by use. FFXIV players complain of rarely used market options sitting above common ones on controller `[ffxiv-menu]`.
- **No strong controller-first market chart was found to copy.** Idea 13 is an adaptation of general guidance and is untested.

## Ideas that do not fit

| Idea | Why not |
|---|---|
| DBRegion values, regional sale rate, global medians | Need other realms' or players' data |
| Importing TSM, Oribos or Undermine data | Those cover other sources and need outside data. Our rule is our own scans only |
| Crowd-sourced sale averages | No server-side or shared data |
| Auction-ID diffs and partial-fill proof | The replicate list has no auction ID |
| Seller-based features: rival tracking, "one owner's wall", posting when rivals are offline | No sellers' names except the player's own |
| Bid/ask spreads, instant-sell, buy orders | WoW has no buy orders |
| OSRS buy limits, margin-check pairing | Grand Exchange mechanics |
| Live sniping by polling the last page | Needs repeated queries, and scans are periodic. Playing for the player is also ruled out |
| Real-time alerts outside the game | The game cannot call out, and data arrives only at a reload |
| Cross-faction gold transfer through the neutral house | Blizzard's support text reportedly prohibits it `[blizz-29162]` `[wowhead-swaps]` (seen only as excerpts). One character buying and reselling involves no transfer |
| Market resets as a feature | High risk, depends on demand we cannot measure. Show cost only |
| Kelly sizing | Small partial losses give absurd sizes (269% of capital in a worked example), and our probabilities are estimates |
| Square-root market impact | Needs true volume. The visible listings already give the immediate cost |
| ML price prediction | Needs far more data than we have, and is an opaque heuristic |
| Composite 0 to 100 scores | Hide the reasons, and their weights are unpublished |
| Candlesticks as the main chart | We have no trade opens or closes |
| Carry-forward in heatmaps | Makes unobserved hours look observed |
| Auctioneer's band table, CraftSim's probability, TSM port's `minBuyout` path | Contain defects |

**Licences.** Take ideas, not code, from RECrystallize, Market Watcher and TSM. Auctioneer is GPLv2+. Oribos is LGPL-3.0 per the fork. AHDB's licence is listed inconsistently (GPL-3.0 and LGPLv3). CraftSim is MIT.

## Sources

**TSM** (see the access note above)
- `[tsm-news]` https://tradeskillmaster.com/news
- `[tsm-mv]` https://support.tradeskillmaster.com/en_US/custom-strings/how-is-auctiondb-market-value-calculated
- `[tsm-sources]` https://support.tradeskillmaster.com/en_US/custom-strings/which-price-sources-can-i-use-and-what-do-they-mean
- `[tsm-values]` https://support.tradeskillmaster.com/en_US/custom-strings/which-value-sources-can-i-use-and-what-do-they-mean
- `[tsm-auctioning]` https://support.tradeskillmaster.com/tsm-addon-documentation/1072146-tsm-addon-auctioning-operations
- `[tsm-ledger]` https://support.tradeskillmaster.com/en_US/tsm-addon-documentation/tsm-addon-ledger
- `[tsm-port]` https://raw.githubusercontent.com/medinsky/tsm-wotlk/master/TradeSkillMaster_AuctionDB/Modules/data.lua
- `[tsm-accounting-port]` https://raw.githubusercontent.com/medinsky/tsm-wotlk/master/TradeSkillMaster_Accounting/Modules/data.lua
- `[tsm-graph]` https://raw.githubusercontent.com/ichibsah/AddOns/master/TradeSkillMaster/Core/UI/Elements/Graph.lua
- `[lazy-classic]` https://thelazygoldmaker.com/classic-goldmaking-using-tsm-in-classic

**Auctioneer, Auctionator, Aux, Journalator, AHDB**
- `[auc-const]` https://gitlab.com/norganna-wow/auctioneer/auc-advanced/-/raw/master/CoreConst.lua
- `[auc-purchased]` https://gitlab.com/norganna-wow/auctioneer/auc-stat-purchased/-/raw/master/StatPurchased.lua
- `[auc-simple]` https://raw.githubusercontent.com/nanenj/wow-addons/master/Auc-Stat-Simple/StatSimple.lua
- `[auc-histogram]` https://raw.githubusercontent.com/nanenj/wow-addons/master/Auc-Stat-Histogram/StatHistogram.lua
- `[auc-stddev]` https://raw.githubusercontent.com/nanenj/wow-addons/master/Auc-Stat-StdDev/StatStdDev.lua
- `[auc-outlier]` https://raw.githubusercontent.com/nanenj/wow-addons/master/Auc-Advanced/Modules/Auc-Filter-Outlier/OutlierFilter.lua
- `[auc-appraiser]` https://gitlab.com/norganna-wow/auctioneer/auc-util-appraiser/-/raw/master/Appraiser.lua
- `[auc-arbitrage]` https://gitlab.com/norganna-wow/auctioneer/auc-util-searchui/-/raw/master/SearcherArbitrage.lua
- `[beancounter]` https://raw.githubusercontent.com/nanenj/wow-addons/master/BeanCounter/BeanCounterMail.lua
- `[auc-beancount]` https://raw.githubusercontent.com/nanenj/wow-addons/master/BeanCounter/MatchBeanCount.lua
- `[auctionator-db]` https://raw.githubusercontent.com/etkr/Auctionator/master/Source/Database/Mixin.lua
- `[auctionator-undercut]` https://raw.githubusercontent.com/etkr/Auctionator/master/Source_LegacyAH/Tabs/Cancelling/Mixins/UndercutScan.lua
- `[auctionator-saleitem]` https://raw.githubusercontent.com/etkr/Auctionator/master/Source_LegacyAH/Tabs/Selling/Mixins/SaleItem.lua
- `[auctionator-trends]` https://www.curseforge.com/wow/addons/auctionator-price-history-trends
- `[aux-history]` https://raw.githubusercontent.com/shirsig/aux-addon/master/core/history.lua
- `[journalator-mail]` https://raw.githubusercontent.com/TheMouseNest/Journalator/main/Journalator/Source/Monitor/AuctionMail.lua
- `[journalator-stats]` https://raw.githubusercontent.com/TheMouseNest/Journalator/main/Journalator_Statistics/Main.lua
- `[ahdb-history]` https://raw.githubusercontent.com/mooreatv/AuctionDB/master/AuctionDB/History.lua
- `[ahdb-graph]` https://raw.githubusercontent.com/mooreatv/AuctionDB/master/AuctionDB/Graph.lua

**Other addons and in-game drawing**
- `[oribos-fork]` https://github.com/ZiiMs/OribosExchange-Forever
- `[market-watcher]` https://www.curseforge.com/wow/addons/market-watcher
- `[ahpricegraph]` https://www.curseforge.com/wow/addons/ahpricegraph
- `[craftsim-stats]` https://raw.githubusercontent.com/derfloh205/CraftSim/main/Modules/Statistics/Statistics.lua
- `[libgraph]` https://raw.githubusercontent.com/Icehunter/recount/master/libs/LibGraph-2.0/LibGraph-2.0.lua
- `[details-charts]` https://raw.githubusercontent.com/Tercioo/Details-Damage-Meter/master/Libs/DF/charts.lua
- `[blizz-ah-doc]` https://raw.githubusercontent.com/Gethe/wow-ui-source/1.60.1/Interface/AddOns/Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua
- `[blizz-line-160]` https://raw.githubusercontent.com/Gethe/wow-ui-source/1.60.1/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleLineAPIDocumentation.lua
- `[blizz-pools]` https://raw.githubusercontent.com/Gethe/wow-ui-source/11.2.7/Interface/AddOns/Blizzard_SharedXMLBase/Pools.lua
- `[wiki-statusbar]` https://warcraft.wiki.gg/wiki/API_StatusBar_SetValue
- `[wowi-fps]` https://www.wowinterface.com/forums/showthread.php?t=46740

**WoW sites**
- `[newsstand-parse]` https://raw.githubusercontent.com/erorus/newsstand/master/scripts/parsesnapshot.php
- `[newsstand-item]` https://raw.githubusercontent.com/erorus/newsstand/master/public/js/item.js
- `[newsstand-category]` https://raw.githubusercontent.com/erorus/newsstand/master/public/api/category.php
- `[shatari-detail]` https://raw.githubusercontent.com/erorus/shatari-front/master/src/ts/Detail.ts
- `[shatari-addon]` https://raw.githubusercontent.com/erorus/shatari/master/src/addon.js
- `[shatari-api]` https://undermine.exchange/api.html
- `[saddlebag-wow]` https://github.com/ff14-advanced-market-search/saddlebag-with-pockets/wiki/How-to-trade-using-our-WoW-Market-Overview
- `[saddlebag-deltas]` https://github.com/ff14-advanced-market-search/saddlebag-with-pockets/wiki/How-to-Use-Price-Group-Deltas
- `[saddlebag-ffxiv]` https://github-wiki-see.page/m/ff14-advanced-market-search/saddlebag-with-pockets/wiki/How-to-trade-using-our-FFXIV-Market-Overview
- `[nexushub-deals]` https://raw.githubusercontent.com/nexus-devs/NexusHub/development/api/wow-classic/v1/items/deals.js
- `[wowauctions]` https://www.wowauctions.net/auctionHouse/classic-era-us/wildgrowth-sod-us/alliance/woolen-bag-4240
- `[archon-wcl]` https://www.archon.gg/classic-sod/articles/help/how-to-navigate-through-logs

**FFXIV and EVE**
- `[universalis-stats]` https://raw.githubusercontent.com/Universalis-FFXIV/Universalis/v2/src/Universalis.DataTransformations/Statistics.fs
- `[universalis-listings]` https://raw.githubusercontent.com/Universalis-FFXIV/Universalis/v2/docs/design/listings.md
- `[eve-book]` https://raw.githubusercontent.com/OrbitalEnterprises/eve-market-strategies/master/eve-market-strategies.md
- `[evekit]` https://raw.githubusercontent.com/OrbitalEnterprises/evekit-source-mdtools/master/src/extract_trades.py
- `[fuzzwork]` https://www.fuzzwork.co.uk/2016/06/29/market-fuzzwork-co-uk/
- `[adam4eve]` https://static.adam4eve.eu/MarketVolumesRegionHistory/MarketVolumesRegionHistory.txt
- `[killsync]` https://killsync.link/market-depth/16641-chromium
- `[brave-wiki]` https://wiki.bravecollective.com/public/dojo/wiki/trade
- `[eve-depth-post]` https://forums.eveonline.com/t/free-market-tools-ive-been-building-solo-arbitrage-that-walks-real-order-book-depth-pi-schematics-with-isk-hour/518281.md
- `[trading-matrix]` https://forums.eveonline.com/t/tool-trading-matrix-the-ultimate-market-arbitrage-sync-tool-web-pc/507278.md
- `[net-post]` https://forums.eveonline.com/t/new-eden-trade-personal-eve-market-tracking-suite-w-jita-station-trading-regional-trading-lp-and-industry/514677.md
- `[etm]` https://github.com/uplink42/etmv2

**OSRS, GW2, Steam**
- `[osrs-prices]` https://oldschool.runescape.wiki/w/RuneScape:Real-time_Prices
- `[fu-history]` https://raw.githubusercontent.com/Flipping-Utilities/rl-plugin/master/src/main/java/com/flippingutilities/model/HistoryManager.java
- `[fu-stats]` https://raw.githubusercontent.com/Flipping-Utilities/rl-plugin/master/src/main/java/com/flippingutilities/ui/statistics/StatsPanel.java
- `[copilot-flip]` https://raw.githubusercontent.com/cbrewitt/flipping-copilot/main/src/main/java/com/flippingcopilot/model/FlipV2.java
- `[copilot-missed]` https://raw.githubusercontent.com/cbrewitt/flipping-copilot/main/src/main/java/com/flippingcopilot/ui/flipsdialog/MissedFlipsPanel.java
- `[copilot-colour]` https://raw.githubusercontent.com/cbrewitt/flipping-copilot/main/src/main/java/com/flippingcopilot/controller/SlotProfitColorizer.java
- `[fredflips]` https://github.com/Ninjapex/fredflips
- `[gw2bltc-help]` https://www.gw2bltc.com/en/help
- `[gw2-arb]` https://lib.rs/crates/gw2-arbitrage
- `[steam-market-js]` https://raw.githubusercontent.com/SteamDatabase/SteamTracking/master/steamcommunity.com/public/javascript/market.js
- `[steamdash]` https://www.steamdb.com/en/methodology
- `[steamanalyst]` https://www.steamanalyst.com/guides/cs2-skin-price-study-september-2026
- `[pricempire]` https://pricempire.com/guides/deal-score
- `[augsteam-low]` https://raw.githubusercontent.com/IsThereAnyDeal/AugmentedSteam/develop/src/js/Content/Features/Community/MarketHome/FMarketLowestPrice.ts

**Game mechanics and practice**
- `[cmangos-ah]` https://raw.githubusercontent.com/cmangos/mangos-classic/master/src/game/AuctionHouse/AuctionHouseMgr.cpp
- `[wiki-ah]` https://warcraft.wiki.gg/wiki/Auction_House
- `[wowx5]` https://wowx5.ru/en/help/auction-house-guide
- `[blizz-29162]` https://us.support.blizzard.com/en/article/29162
- `[wowhead-swaps]` https://www.wowhead.com/it/news/gold-swaps-now-against-tos-with-new-policy-changes-blue-post-clarifications-376340
- `[timesaver]` https://timesaver.gg/blog/wow-classic-era-auction-house-flipping-gold
- `[almar]` https://almarsguides.com/WoW/Farming/Classic/AuctionHouse/
- `[engadget-walls]` https://www.engadget.com/2010-08-01-gold-capped-when-glyph-prices-hit-the-wall.html
- `[engadget-days]` https://www.engadget.com/2012/02/07/what-days-should-you-buy-or-sell-on-the-auction-house/
- `[engadget-timing]` https://www.engadget.com/2010-05-20-gold-capped-market-timing.html
- `[meinmmo-bait]` https://mein-mmo.de/en/wow-scammers-use-sneaky-trick-to-rip-you-off-in-the-auction-house,1178089

**Statistics**
- `[mad]` https://en.wikipedia.org/wiki/Median_absolute_deviation
- `[nist-outliers]` https://www.itl.nist.gov/div898/handbook/eda/section3/eda35h.htm
- `[sas-hampel]` https://blogs.sas.com/content/iml/2021/06/01/hampel-filter-robust-outliers.html
- `[poisson]` https://en.wikipedia.org/wiki/Poisson_distribution
- `[rule-of-three]` https://en.wikipedia.org/wiki/Rule_of_three_(statistics)
- `[little]` https://en.wikipedia.org/wiki/Little%27s_law
- `[newsvendor]` https://en.wikipedia.org/wiki/Newsvendor_model
- `[kay-bus]` https://idl.uw.edu/papers/when-ish-is-my-bus
- `[candle-study]` https://www.shs-conferences.org/articles/shsconf/pdf/2024/09/shsconf_icesh2024_01040.pdf (excerpt only)
- `[marshall]` https://ideas.repec.org/a/ris/jofitr/0834.html (excerpt only)

**Presentation**
- `[tufte-spark]` https://www.edwardtufte.com/notebook/sparkline-theory-and-practice-edward-tufte/
- `[small-multiple]` https://en.wikipedia.org/wiki/Small_multiple
- `[xag-101]` https://learn.microsoft.com/en-us/gaming/accessibility/xbox-accessibility-guidelines/101
- `[xag-103]` https://learn.microsoft.com/en-us/gaming/accessibility/xbox-accessibility-guidelines/103
- `[ms-tv]` https://learn.microsoft.com/en-us/windows/apps/design/devices/designing-for-tv
- `[ms-gamepad]` https://learn.microsoft.com/en-us/windows/apps/design/input/gamepad-and-remote-interactions
- `[android-tv]` https://developer.android.com/design/ui/tv/guides/styles/layouts
- `[apple-type]` https://developer.apple.com/design/human-interface-guidelines/typography.md
- `[apple-focus]` https://developer.apple.com/design/human-interface-guidelines/focus-and-selection.md
- `[firetv]` https://developer.amazon.com/docs/fire-tv/design-and-user-experience-guidelines.html
- `[okabe-ito]` https://conceptviz.app/blog/okabe-ito-palette-hex-codes-complete-reference (excerpt only)
- `[ffxiv-menu]` https://forum.square-enix.com/ffxiv/threads/462939-Marketboard-subcommand-menu-options-are-not-ordered-well-for-controller
