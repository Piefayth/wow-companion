# Backtests: which auction house trades would have made money on Forever's houses, Nov 20-29 2026, from a 10 g bankroll

Measured 2026-11-29 from the player's archived full scans in `%LOCALAPPDATA%\wow-companion\market\` (65 files), read through `tools/market.py`'s loaders, read-only. The scripts are throwaway, in
`C:\Users\Sean\AppData\Local\Temp\claude\ac918fe6b70008e9\e135c317-f31a-4253-af9d-5d21850010a4\scratchpad\backtest\` (written **B\** below). Vendor prices come from the client's ItemSparse (build 1.60.1.71139, through `gamedata.py`'s cache). Recipes come from `tools/gamedata.py`'s tables.

**The archive:**

| House | Scans | From | To | Pairs 10 min to 12 h apart |
|---|---|---|---|---|
| Horde | 48 | Fri 11-20 16:10 | Sun 11-29 01:54 | 45 pairs, 187 pair-hours |
| Neutral | 13 | 11-20 23:18 | 11-27 17:41 | 8 |
| Alliance | 4 | 11-22 22:42 | 11-24 16:54 | 2 |

Times are the PC's local time, UTC-6. Almost everything below is Horde, because only Horde has enough closely spaced scans to measure what sells.

Labels: **[measured]** is computed from the archive, **[inference]** is my reasoning, and **[source]** is cited. Gold is g, silver s, copper c.

## How "sold" is measured here (read this first)

Three measures of units leaving between two scans, A and B, from loosest to tightest:

- **naive**: what `market.gone` counts. Any listing missing from B whose time band proves it could not have expired. This includes cancels.
- **UB**: units gone at or below **S**, where S is the cheapest A unit seen to survive into B. Survival means the exact listing is still there, or a partly bought remainder at the same unit price. UB counts these units eligible or not.
- **LB**: the same, but only for eligible units, those whose band proves no expiry.

**Why S matters [inference].** On a cheapest-first commodity house, no unit priced above a cheaper unit that stayed listed the whole time can have been bought. Departures above S are therefore cancels. Forever's stackables are unit-priced: every stackable listing's buyout is an exact multiple of its count, and 85% carry copper ([B\t3_copper.py](B/t3_copper.py)). A source describes Forever's commodities as cheapest-first ([U4N, cited in commodity_mechanics.md](https://www.u4n.com/news/wow-forever-auction-house-guide-commodities-auctionator-and-why-undercutting-has-changed.html)). Even so, cheapest-first fill on Forever is an assumption I have not tested directly. **Copper prices are allowed on Forever [measured]**, unlike retail 8.3 (109k of 128k stackable listings in the newest Horde scan have a copper part).

**What the test removes [measured]** ([B\t2_sweep.py](B/t2_sweep.py), stackables, Horde, 45 pairs). Of 6.95 M eligible gone units, 36% were priced above S. By the rule above those are cancels, not sales. Another 3% belonged to items whose whole book went. On Neutral the share above S is 24%, and on Alliance 39%.

**A check that it is cancels [measured].** Departures above S were matched by a new listing of the same count at another price, the repost signature, 24% of the time. Departures at or below S were matched only 13% of the time.

**What it still contains [inference].** Even LB is not a floor under sales. It still counts undercutters who cancel at the floor and repost lower, which is the 13% above. It also misses units posted and bought between two scans. Treat **LB as "probably sold, still inflated by floor cancels"** and **UB as an upper bound**.

**The backtest rule for selling [inference].** In each later pair of scans (12 h apart or less), the units that left at prices from our relist price R up to S are taken as buyers who would have bought our cheaper units first. This is counterfactual. It counts sales only when buyers in the real data paid at least R. Pairs over 12 h apart, and time past the archive's end, count as no sales.

**Deposits.** I found no Forever-specific formula, so I used the general one:
- 15%, 30% or 60% of the vendor sell price for 12, 24 or 48 h, three times that on the Neutral house, lost on expiry or cancel ([Warcraft Wiki, marked outdated, cited in commodity_mechanics.md](https://warcraft.wiki.gg/wiki/Auction_House)).
- The minimum is 1 copper on Forever ([Wowhead headline](https://www.wowhead.com/forever/news/minimum-deposit-on-ah-being-reduced-to-1-copper-soon-in-wow-forever-383786); the body did not load).
- The repo's addon reads the real figure from the game (`C_AuctionHouse.CalculateCommodityDeposit` / `CalculateItemDeposit` in `addon/WowCompanion_Bags/AuctionPost.lua`) but does not save it. No measured Forever deposit exists in the saved variables.
- Every backtest posts for 12 h and loses 15% of vendor price per unsold unit per 12 h. Setting deposits to zero moved the floor-gap results by only 3 to 10 points (see below).

## Which strategy has the best measured return on a 10 g bankroll, and what is the turnover?

### Takeaway
**Buying dips in liquid stackables is the only strategy with a positive measured result on every variant tried.** The rule is:
- buy a stackable's floor when it is 20 to 30% under its trailing 48 h median floor
- only if it sells 100 or more units a day (LB)
- relist at that median.

Run once over the whole archive from a 10 g bankroll, it ended at 16.6 to 32 g of equity in 8.4 days. That is cash plus unsold stock at cost, over about 20 buys a day of median size 0.13 g, with the first sale about 9 to 23 h after a buy.
- The result is not robust in time: Nov 20 to 24 stayed flat (10.0 g to 10.0 or 12.6 g), while Nov 25 to 29 nearly tripled the 10 g.
- It rests on the LB sell rule, which is still inflated by cancels.

The other strategies lost money or measured noise:
- Floor gaps: about zero, -7% to +4% of cost per 48 h.
- Resets: -4% to -31%.
- Time of day: median trade -3% to -7%.
- Vendor flips: about 2.6 g a day for the whole house, in sub-silver pieces.

Buying on Neutral to sell on Horde looks positive (+8% to +24% of cost per 48 h) on only 9 scan pairs.

### Cited Findings

**1. Vendor flips: real, but worth nothing [measured]** ([B\s1_vendor.py](B/s1_vendor.py), [B\s1b_vendor_flow.py](B/s1b_vendor_flow.py))
- **How many.** Horde has a median of 2,503 listings per scan priced under their item's vendor sell price. Buying every one would earn a median of 0.80 g per scan, and 1.91 g at most. Neutral: 99 listings, 0.07 g. Alliance: 1,490 listings, 0.44 g.
- **The flow.** Over 47 Horde pairs (202 h), 48,712 new vendor-flip listings appeared, about 5,800 a day. Together they would have paid **21.75 g, or 2.59 g a day, if every one were bought**. Of the 48,712, 48,627 pay under 1 s each, 76 pay 1 to 10 s, and 9 pay 10 s to 1 g. None paid 1 g or more.
- **The best single ones:**
  - 2 Lich's Index Finger at 4.50 g against a 5.00 g vendor price (+0.50 g, 11-25 18:51)
  - 18 Runecloth at 0.36 g against 0.72 g (+0.36 g, 11-28 19:03)
  - a handful of Blinding Powder stacks at +0.11 to +0.15 g
- **The items** are mostly crafted levelling gear posted a few copper under vendor: Rough Bronze Leggings, Barbaric Shoulders, Rough Bronze Cuirass, Dark Leather Belt, Nimble Leather Gloves.
- **How long they last.** Vendor-flip listings were still there at the next scan in 93% of cases 20 minutes later (n=7,723). The share fell to 82% within 60 min, 67% at 1 to 3 h, and 42% at 3 to 12 h. A human can reach them; they are simply worth nothing.

**2. Floor gaps on commodities: no edge [measured]** ([B\s2_floorgap.py](B/s2_floorgap.py), outputs B\v_*.txt)
- **The trade.** Buy an item's cheapest levels and relist 1c under the next level, capped at the trailing 24 h median floor so that troll asks do not count. Keep it only if (R × 0.95 - deposit) is at least 1.15 × cost per unit and the profit is at least 5 s. Each (scan, item) is backtested alone with a full 10 g, over 48 h.
- **With no cap and no liquidity filter** there were 13,241 opportunities with 48 h of data after them. Their paper profit was 21.5 billion g, which is troll asks. Their real P&L was -44% of cost. Ammunition, raw fish and bandages never sold: 0 of 1.5 M Heavy Shot.
- **With trailing liquidity of 10 or more units a day:** 886 opportunities, 3,604 g cost, 1,297 g paper. Over 48 h, LB sold 16% of units and gave **-17.8% of cost**. UB sold 31% and gave -12.4%. Leftovers are valued at min(R, the later floor) × 0.95.
- **Tighter filters:**

  | Margin | Liquidity | n | LB P&L | UB P&L | With deposits 0 | First sale |
  |---|---|---|---|---|---|---|
  | 30% | 100 or more a day | 145 | -7.2% | +1.6% | -3.8% / +3.7% | 11 h |
  | 15% | 300 or more a day | 120 | -10.1% | -0.9% | -7.0% / +1.3% | about 14 h |
  | 50% | 30 or more a day | 156 | -16.0% | -7.7% | not run | not measured |

  Only 30 to 47 of the opportunities in each set sold out within 48 h.
- **In the one-bankroll run** ([B\portfolio.py](B/portfolio.py), `gap 0.3 100 lb`), with the same rule sized at a quarter of a day's volume and best edge first, 10 g became 31.7 g at cost over 8.4 days (98 sold-out positions, 82 with a gain). That is better than the batch test. **[inference]** The difference is the small sizing and the edge ranking, not the gap itself. The same ranking and sizing applied to dips gives the same result.

**3. Mean reversion, buying dips: the best measured result [measured]** ([B\s3_dips.py](B/s3_dips.py), [B\s3b_dip_checks.py](B/s3b_dip_checks.py), [B\portfolio.py](B/portfolio.py))
- **The trade.** Buy the units priced X or more under the trailing 48 h median floor (at least 5 scans in the window). Size it up to 10 g and up to a quarter of a day's LB volume. Relist at the median and hold 48 h. Liquidity is a trailing 48 h LB rate of 100 or more units a day. Every input is trailing, so there is no look-ahead.
- **Each trade backtested alone (batch):**

  | Dip | n | Cost | LB units sold | LB P&L | UB units sold | UB P&L | Floor back at the median within 24 h / 48 h |
  |---|---|---|---|---|---|---|---|
  | 10% | 2,518 | 4,854 g | 66% | -0.1% | 79% | +4.2% | 67% / 85% |
  | 20% | 1,237 | 1,452 g | 60% | +8.0% | 75% | +15.1% | 64% / 82% |
  | 30% | 582 | 525 g | 52% | +15.7% | 67% | +27.8% | 59% / 79% |

  The first sale came a median 13.9 h after the buy.
- **One 10 g bankroll run through the whole archive**, 11-20 16:10 to 11-29 01:54 (8.4 d). "Equity at cost" is cash plus unsold stock at its cost; cash alone was about 0 at the end, because gains were reinvested.

  | Variant | Equity at cost | Sold-out positions with a gain | Buys a day | First sale (median) |
  |---|---|---|---|---|
  | dip 20%, rate 100, LB | 32.1 g | 125 of 140 | 24 | 10.8 h |
  | dip 30%, rate 100, LB | 31.8 g | 118 of 133 | 23 | 9.4 h |
  | dip 10%, rate 100, LB | 27.4 g | 101 of 117 | 20 | 11.7 h |
  | dip 20%, rate 300, LB | 21.5 g | 99 of 115 | 18 | 10.2 h |
  | dip 20%, rate 30, LB | 22.0 g | 93 of 108 | 22 | 15.2 h |
  | dip 20%, 24 h horizon | 19.4 g | 105 of 133 | not recorded | 15.1 h |
  | **dip 20%, NR** (reposted departures not counted as sales) | **20.1 g** | 79 of 95 | 17 | 23.2 h |
  | dip 30%, NR | 16.6 g | not recorded | not recorded | 21.6 h |
  | dip 20%, UB | 58.9 g | not recorded | not recorded | not recorded |

  Position size: median 0.13 g, largest 3.42 g.
- **Split in time (dip 20%, rate 100):**
  - LB: Nov 20 to 24 went **10.0 g to 10.0 g** (4.3 d, first sale median 25.3 h); Nov 25 to 29 went **10.0 g to 26.7 g** (3.7 d, 8.6 h).
  - UB: 12.6 g and 32.5 g.
- **Where the gains came from.** No item dominates: the dips fell on 404 items, and the top 10 hold only 8% of the 1,950 opportunities. The best closed positions in the LB run:
  - Red Power Crystal +2.86 g
  - Green Power Crystal +2.04 g
  - Fel-Tainted Flesh +1.46 g
  - Boar Ribs +1.29 g
  - Waylaid Crate: Expert Te... +1.08 g
  - Cooked Glossy Mightfish +0.92 g
  - Raw Sunscale Salmon +0.79 g

  The worst: Jagged Arrow -1.29 g, Feathered Arrow -0.91 g, Giant Egg -0.60 g.
- **Do the dips last?** When the next scan came within 1 h (n=194), a median 75% of the dip units were still listed. All of them were gone in 36% of cases.

**4. Cross-house [measured]** ([B\s4_crosshouse.py](B/s4_crosshouse.py)). Scans of two houses within 1 h of each other. A unit qualifies when its source price is at most (destination floor - 1c, net of cut and deposit) / 1.15. Units are capped at 10 g and a quarter of the destination's daily volume.
- **Neutral to Horde (one Horde character can do it):** 9 scan pairs, 521 (pair, item) opportunities, 692 g paper.
  - Recurring items: Murloc Eye (7 of 9 pairs), Carved Centaur Totem (7 of 9), Long Elegant Feather (5 of 9), Black Pearl (4 of 9), Mithril Frag Bomb (4 of 9).
  - Selling on Horde over 48 h (n=460, cost 775 g): LB sold 48% of units for **+7.8% of cost**; UB 71% for +23.9%; first sale median 4.5 h.
- **Horde to Neutral:** 3,942 opportunities and 8,398 g paper, but Neutral sold 1% (LB) to 7% (UB) of the units in 48 h. The P&L on sold units was negative (-272 g / -171 g). The +68% "with leftovers" figure is only a mark at Neutral's unsold asks. **[inference]** Neutral's high floors are asks nobody takes. That agrees with our_scans.md (Fel Hide and Fel Crystal had 1 and 5 units proven gone in 40 h).
- **Alliance to Horde** (needs an Alliance character, plus a Neutral transfer at 15% with a sniping risk): 3 scan pairs, 369 opportunities, 316 g paper after a 15% transfer charge. The Horde sell-through over 48 h was LB +32.9% and UB +52.8% of cost. **The simulation does not take the 15% transfer charge off its revenue**, so the true figure is lower.
- **Horde to Alliance:** 4 pairs, 1,897 g paper. The sell-through could not be measured, because the Alliance pairs are 9.9 h and more apart, plus one at 28 h.

**5. Crafting, Leatherworking 252 [measured]** ([B\s5_craft.py](B/s5_craft.py))
- **What was tested.** 361 LW crafts are learnable at or below 252: a pattern whose required skill is 252 or less, or a trainer recipe whose yellow rank is 252 or less. Of those, 202 had the product and all mats listed in 10 or more Horde scans.
- **The margin** is the product floor × count × 0.95, minus the 12 h deposit, minus the mats bought cheapest-first at the same scan. Vendor thread, dye and salt are priced at their BuyPrice; that whitelist is an inference.
- **The best by median margin over the 48 scans:**

  | Craft | Mats | Product | Median margin | Positive in | At the newest scan | Gear leaving (upper bound) | Learned from |
  |---|---|---|---|---|---|---|---|
  | Helm of Fire | 10.40 g | 16.50 g | +5.14 g | 96% | **-0.19 g** | 1.9 a day or fewer | trainer, yellow 245 |
  | Cloudy Gustwoven Spaulders | 0.71 g | 4.43 g | +3.42 g | 100% | +1.92 g | 1.5 a day or fewer | pattern, none on the AH |
  | Cloudy Windraveled Drapes | not recorded | not recorded | +3.07 g | not recorded | not recorded | not recorded | not recorded |
  | Warbear Harness | 9.62 g | 13.31 g | +2.89 g | 94% | +1.02 g | 4.4 a day or fewer | pattern, needs 250 |
  | Cloudy Windraveled Cover | not recorded | not recorded | +2.52 g | not recorded | not recorded | not recorded | not recorded |
  | Cloudy Gustwoven Hood | not recorded | not recorded | +2.38 g | not recorded | not recorded | not recorded | not recorded |
  | Gauntlets of the Sea | not recorded | not recorded | +1.82 g | not recorded | not recorded | not recorded | not recorded |
  | Cured Rugged Hide (makes 2) | 43.45 g | not recorded | +1.58 g | 94% | not recorded | 35 to 190 a day (stackable) | not recorded |
  | Ironfeather Shoulders | not recorded | not recorded | +1.18 g | 85% | not recorded | 7.4 a day or fewer | not recorded |
  | Mystic Rugged Armor Kit | not recorded | not recorded | +0.64 g | 79% | not recorded | 20 to 126 a day (stackable) | not recorded |

  The gear demand figure counts eligible listings gone, which is an upper bound.
- **The other rows.**
  - Many crafts under 200 skill are positive 100% of the time but earn 0.1 to 0.4 g each: Barbaric Bracers, Turtle Scale Gloves, Herbalist's Gloves and the Azure and Cloudy Gustwoven and Windraveled sets.
  - Margins at the newest scan are often well under the median. Helm of Fire is -0.19 g against +5.14 g, and Wildthorn Mail +0.24 g against +1.73 g.
- **Gear demand is thin.** Upper bounds of 0.1 to 7 listings a day for the top crafts.
- **Patterns at higher skill [measured, same script].** With MinSkillLineRank (1 for most patterns) instead of the pattern's skill, the list was topped by 300-skill raid patterns: Hide of the Wild +73 g, Black Dragonscale Shoulders +63 g. Those are out of reach at 252.

**6. Time of day [measured]** ([B\s6_timeofday.py](B/s6_timeofday.py)). 54 liquid items (LB of 300 or more a day, floor at least 5 s), buying at one scan's floor and selling at a later scan's floor × 0.95:

| Buy | Sell | Trades | Days | Mean | Median | Positive |
|---|---|---|---|---|---|---|
| Evening 18-23 | Next afternoon, 12-20 h later | 593 | 4 | +3.5% | -3.3% | 41% |
| Morning 08-11 | Same afternoon | 216 | 3 | +0.5% | -5.0% | 32% |
| Afternoon 12-17 (control) | Evening | 755 | 5 | -6.0% | -6.7% | 22% |

**7. Resets of thin markets [measured]** ([B\s7_reset.py](B/s7_reset.py))
- **The trade.** Buy every unit under T, where T is a multiple of the trailing 48 h median floor, when clearing costs 0.1 to 10 g. Relist all of it at T - 1c, with at least a 15% margin. Items sell 10 or more units a day.

  | T | n | Cost | LB P&L | UB P&L | All sold in 48 h |
  |---|---|---|---|---|---|
  | 1.0 × median | 756 | 2,297 g | -10.3% | -4.5% | 173 to 303 of 756 |
  | 1.25 × median | 2,243 | 7,984 g | -14.1% | -7.3% | not recorded |
  | 1.5 × median | 6,115 | 21,125 g | -31.4% | -26.3% | not recorded |

- **The wall comes back.** By the next scan, the units others listed under T equalled a median **0.89 to 0.99 times the units bought** (p75 1.32 to 1.37).
- **The worst at 1.5×:** Raptor Punch -134 g over 27 tries, Linen Bandage -99 g, Rough Copper Bomb -84 g.
- **The best, at every T:** Magic Resistance Potion (+20 to +42 g over 14 to 16 tries), Mana Well, Seasonal Fish Steaks, Spellblasting Potion, Shellfish.

### Inferences
- **The ranking for a 10 g bankroll, on this data:**
  1. Dip buying in liquid stackables, small positions, relisting at the trailing median.
  2. Neutral to Horde on the same items, when at Booty Bay or Gadgetzan anyway.
  3. Low-skill LW crafts with steady small margins, for a player who gathers the leather.
- **Floor gaps, resets, time of day and vendor flips** should not be pursued at this size.
- **The portfolio growth (10 g to 16 to 32 g in 8.4 days) is not a forecast.** It rests on four things:
  - The sell rule credits floor-zone cancels as sales. NR, which drops visible reposts, cut it to 16.6 to 20 g.
  - Equity counts unsold stock at cost.
  - The second half of the archive had denser scans (more pairs under 2 h). Denser scans let more departures be proven, so the gap between the halves is partly measurement, not market.
  - It assumes buying at scan time, but 36% of dips were gone within an hour.

  Expect less.
- **Turnover is the constraint, not capital.** About 20 buys a day of about 0.13 g each, with sales landing 9 to 23 h later. 10 g turns over several times in 8 days, and the work is posting and buying, not gold.
- **Crafting does not need a 10 g bankroll so much as patterns.** The profitable low-skill sets have patterns that were never on the AH, and gear sells 1 to 2 a day at most. One craft of each a day is the realistic scale.

### Gaps
- **No real sale is observed anywhere.** The player's own post results (`WowCompanion_Bags.lua` results: 11 sold, 11 expired) carry no prices, so the sell rule could not be checked against known outcomes.
- **Cheapest-first fill on Forever** is assumed from a secondary source and the unit-priced listings. The game was not asked.
- **Forever's deposit formula and Neutral multiplier** are unmeasured. One `CalculateCommodityDeposit` read at the house would settle them.
- **Alliance has 4 scans and Neutral 13**, with long gaps. Their sell-through cannot be measured, and the cross-faction results rest on 3 to 4 near-simultaneous pairs.
- **The time-of-day sample** is 3 to 5 days, with no scans between 03:00 and 07:59.
- **Which LW patterns the player knows** is not in the export (character.txt shows only Leatherworking 252/300 and Skinning 300/300).

## Which items are liquid enough (exposure-adjusted units leaving per day) to trade with small size?

### Takeaway
On Horde, 524 stackables move 100 or more units a day by LB, 254 move 300 or more, and 81 move 1,000 or more. For gold through the market, the most liquid are:
- the profession cooldown products: Arcanite Bar, Mooncloth, Refined Deeprock Salt, Cured Rugged Hide
- enchanting mats: Greater Eternal Essence, Large Brilliant Shard
- Black Lotus and Essence of Water
- bulk raws: Rugged Leather, Thorium Ore, Mithril Bar, Runecloth, Thick Leather, Dreamfoil

The by-units leaders are ammunition, which is near worthless per unit. LB is about a quarter to a third of UB.

### Cited Findings
- [measured] [B\s0_liquidity.py](B/s0_liquidity.py), Horde, 187 pair-hours (pairs 10 min to 12 h apart), stackables listed in 90% or more of the 48 scans (1,256 items).
  - Summed over all items: LB 537k, UB 1.96 M and naive 888k units a day.
  - Items with LB of 10, 30, 100, 300 and 1,000 or more a day: 980, 775, 524, 254 and 81.
- [measured] Top by gold through the market at LB (floor is the median over scans; qty is the median listed):

  | Item | Floor | Qty | LB a day | UB a day | naive a day | LB gold a day |
  |---|---|---|---|---|---|---|
  | Arcanite Bar | 37.00 g | 155 | 47 | 148 | 91 | 1,706 |
  | Mooncloth | 54.82 g | 64 | 27 | 76 | 44 | 1,489 |
  | Refined Deeprock Salt | 43.40 g | 103 | 19 | 79 | 60 | 843 |
  | Cured Rugged Hide | 23.74 g | 174 | 35 | 190 | 106 | 802 |
  | Greater Eternal Essence | 3.05 g | 386 | 221 | 630 | 349 | 695 |
  | Black Lotus | 7.70 g | 278 | 66 | 328 | 109 | 507 |
  | Essence of Water | 5.62 g | 222 | 92 | 438 | 183 | 499 |
  | Nexus Crystal | 49.00 g | 14 | 9 | 34 | 18 | 470 |
  | Rugged Leather | 0.196 g | 4,603 | 1,912 | 7,235 | 3,371 | 392 |
  | Large Brilliant Shard | 3.00 g | 306 | 128 | 364 | 197 | 384 |
  | Arcane Crystal | 14.00 g | 182 | 26 | 159 | 84 | 359 |
  | Thorium Ore | 0.221 g | 3,800 | 1,415 | 6,565 | 2,041 | 323 |
  | Mithril Bar | 0.113 g | 5,382 | 2,565 | 7,522 | 3,769 | 291 |
  | Flask of Supreme Power | 18.00 g | 78 | 16 | 126 | 44 | 287 |
  | Thorium Bar | 0.245 g | 3,528 | 1,013 | 5,295 | 2,490 | 256 |
  | Runecloth | 0.051 g | 12,616 | 4,275 | 14,792 | 7,900 | 228 |
  | Dreamfoil | 0.180 g | 3,384 | 1,241 | 5,081 | 2,066 | 210 |
  | Devilsaur Leather | 0.655 g | 767 | 320 | 1,731 | 427 | 208 |
  | Thick Leather | 0.065 g | 7,016 | 2,633 | 8,824 | 5,494 | 194 |
  | Felcloth | 0.690 g | 726 | 205 | 772 | 344 | 138 |

- [measured] **By units:** Sharp Arrow 64k a day by LB, Razor Arrow 48k, Crafted Heavy Shot 26k, Thorium Shells 7.4k. Their floors are 0 to 0.4 s.
- [measured] **LB per unit listed** (the share of the book that turns over in a day) is 0.1 to 0.6 for most liquid goods. Examples: Arcane Crystal 0.14, Arcanite 0.30, Black Lotus 0.24, Runecloth 0.34, Greater Eternal Essence 0.57. Forceful Thick Armor Kit is 1.06.
- [measured] **The dip backtest's sweet spot** was a trailing rate of 100 or more a day, which ended higher than 30 or 300 (B\out_dip_0.2_*). Dip units were a median 0.53 of a day's LB volume, so a quarter-day cap binds about half the time.

### Inferences
- With 10 g, "liquid enough" means a position of a few silver to about 3 g that clears in under a day. Any item with LB of 100 or more a day and a floor of 1 s to 10 g fits.
- The cooldown products are liquid but one unit costs 13 to 55 g, out of reach until the bankroll grows.
- The gold actually made came from mid-price, mid-volume stackables, not the famous raid mats: power crystals, Waylaid Crates, raw and cooked fish, potions and Fel-Tainted Flesh.
- A gear listing can be bought out of order, so the S test does not apply to gear. Gear liquidity here is only the naive upper bound.

### Gaps
- Neutral's and Alliance's liquidity could not be measured to the same standard: 8 and 2 usable pairs.
- 9 days of one realm, so no weekly cycle. Forever's raids open Dec 9 (events.md), which should move raid mats.

## What are the failure modes seen in the data?

### Takeaway
Four patterns account for the losses:
1. **The wall comes back.** Others relist under your price within one scan, as many units as you bought.
2. **The floor keeps falling.** About one dip in five is lower a day later.
3. **The next level is not a price.** Troll asks and gaps above unsold stock.
4. **Thin or dead markets.** Ammunition, bandages, raw fish and Neutral asks never clear.

Deposits are a minor cost at these vendor prices.

### Cited Findings
- [measured] **The wall comes back** (s7_reset.py). After a reset to T, the units others had listed under T by the next scan were a median 0.89 (T = 1.0×), 0.93 (1.25×) and 0.99 (1.5×) times the units bought. Resets sold out within 48 h in only 173 to 303 of 756 tries even at T = 1.0×.
- [measured] **Floors kept falling** (s3b_dip_checks.py, dips of 20% or more, n=1,481 and 1,231). The floor 24 h later was under the dip floor in 22% of cases, and 48 h later in 21%. The median ratio was 1.25 and 1.27, and the floor was back at the median in 52 to 53%. The 10%-dip variant made -0.1% (LB): a shallow dip is mostly a new, lower floor.
- [measured] **Supply-driven decline in the cooldown products** (our_scans.md, section 4). Arcanite and Refined Deeprock Salt lost about a fifth to a third from Nov 23 to 24 as listings tripled. In this archive Helm of Fire's margin went from a median +5.14 g to -0.19 g at the newest scan (s5_craft.py).
- [measured] **"Next level" troll asks.** Uncapped floor gaps showed 21.5 billion g of paper profit for a real -44% (s2_floorgap.py, first run). Without a cap, Silverleaf on Neutral had 1 unit at 15 g against 13,241 Horde units below it (our_scans.md).
- [measured] **Markets that never clear.** Ammunition is the clearest case: Heavy Shot sold 0 of 1,536,609 units across 19 opportunities, as did Light Shot, Sharp Arrow and Crafted Light Shot. So did Linen Bandage, Raw Longjaw Mud Snapper and Ruined Leather Scraps. Jagged and Feathered Arrow were the worst dip positions (-1.29 g and -0.91 g in the LB run). Horde to Neutral sold 1 to 7% of units in 48 h.
- [measured] **Dips taken before you get there.** With the next scan under 1 h later, all the dip units were gone in 36% of 194 cases.
- [measured] **Cancels posing as sales.** 36% of the eligible stackable units that vanished on Horde were priced above a cheaper unit that stayed listed. On a cheapest-first house they cannot have been bought (t2_sweep.py). Dropping visibly reposted departures cut the dip portfolio from 32.1 g to 20.1 g (out_dip_0.2_100_nr.txt).
- [measured] **Deposits.** Setting deposits to zero changed floor-gap P&L by 3 to 10 points of cost (v_*_d0.txt). Most traded stackables have vendor prices of a few copper to a few silver.

### Inferences
- **For a small trader, every failure is the same failure: buying where supply arrives faster than buyers.** Liquidity screens of 100 or more units a day, trailing medians rather than the next ask, and positions of a quarter of a day's volume are what separated the winning dip runs from the losing gap and reset runs.
- **Reset economics on a per-house market [inference].** The refill ratio near 1 suggests many sellers with stock waiting. That fits addon-driven reposting at 1c deposits (signals.md: 24% of items have their two lowest prices within 1c). Resets would need to outlast the sellers' stock, which no 10 g bankroll can.

### Gaps
- Without owner names (`owners` in the saved scans counts only the player's own listings), a wall cannot be told from many sellers. So "the wall comes back" cannot be split into one rival reposting versus fresh supply.
- No measured cost of the player's time or travel (Neutral trips), which matters more than gold at this scale.
