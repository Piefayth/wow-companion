# What the player's own auction house scans say (WoW Forever, Nov 20-28, 2026)

Measured 2026-11-28 from the archive in `%LOCALAPPDATA%\wow-companion\market\` (62 files, read
through `tools/market.py`'s loaders, read-only). The archive holds 63 scans:
- Horde: 46 scans (45 distinct; the first two are the same listings under two ids), Fri 11-20 16:10 to Sat 11-28 22:49.
- Neutral: 13 scans, to Fri 11-27 17:41.
- Alliance: 4 scans (Sun 11-22 22:42, Mon 11-23 08:33 and 12:30, Tue 11-24 16:54). **The newest Alliance prices are four days old.**

The realm string in each scan id is "CAMWOW US1 Realm 3 PvE". All times are the PC's local time, Central (UTC-6), which is also the zone of the Wowhead timestamps quoted below.

Definitions used throughout:
- **Floor:** the lowest buyout per unit among an item's listings in one scan (listing buyout / count).
- **20 deep:** the average price per unit of the cheapest 20 units, filled cheapest first.
- **Qty:** all units listed.
- **Proven gone:** `market.gone`. A listing missing from the next scan whose time-left band shows it could not have expired. This is an upper bound on sales, because cancels count too (signals.md: 56% of vanished Horde listings look reposted).

Labels: **[measured]** means computed here from the archive; **[inference]** is my reasoning. The throwaway scripts are in
`C:\Users\Sean\AppData\Local\Temp\claude\ac918fe6b70008e9\e135c317-f31a-4253-af9d-5d21850010a4\scratchpad\scans\`
(`q1.py` to `q6.py`, and `common.py`, which holds the floor, 20-deep and qty definitions). Each finding cites its script. Item ids were resolved by exact name through Polestar's Codex names (as `tools/market.py` does). Recipes come from `python -I tools/gamedata.py`, the client's DB2s for build 1.60.1.71139.

## 1. Are commodity markets per house or shared?

### Takeaway
Each house is its own pool. Near-simultaneous scans of Horde and Alliance share about 10% of their stackable listings, and Horde and Neutral share about 1.5%. Two Horde scans 15 minutes apart share 92%. The houses also list different quantities and different floors for the same goods.

### Cited Findings
- [measured] This compares stackable items only, 1,435 ids listed in a stack over one at least once. The measure is the share of one scan's (count, buyout) listings, as a multiset, that also appear in the other scan. — `q1.py` on the archive
  - **Horde against Horde**, 13 to 44 minutes apart: 84.2% to 92.4%. 92.1% at 15 min (Sun 21:52 / 22:07), 86.2% at 34 min. 219 to 263 items had identical books at 13 to 18 minutes.
  - **Horde against Alliance**, 16 to 35 minutes apart:
    - 12.2% (Sun 22:07 / 22:42)
    - 10.5% (Mon 08:01 / 08:33)
    - 10.1% (Mon 12:14 / 12:30)
    - Identical books: 0, 0 and 1 of about 1,250 items.
  - **Horde against Neutral** at 13 pairs, 17 to 137 minutes apart: 1.4% to 2.1%. Identical books: 0 or 1.
  - **Alliance against Neutral** at 16 and 57 minutes: 1.4% and 1.6%.
- [measured] The closest triple of scans was Mon 11-23: Horde 08:01, Alliance 08:33, Neutral 08:50. Units listed and floors at each house: — `q1.py`

  | Item | Units H / A / N | Floor H / A / N |
  |------|-----------------|-----------------|
  | Thorium Bar | 2,610 / 1,355 / 175 | 28.2s / 25.2s / 36.0s |
  | Arcane Crystal | 179 / 163 / 3 | 14.51g / 11.99g / 40.31g |
  | Black Lotus | 100 / 310 / 17 | 7.50g / 8.40g / 11.90g |
  | Thick Leather | 1,374 / 5,635 / 258 | 9.5s / 6.5s / 6.5s |

- [measured] For contrast, `market.gone` found 744 stackables proven gone on both faction houses over the same 9.9 h window (Sun 22:07 to Mon 08:01 on Horde; 22:42 to 08:33 on Alliance), at different prices. For example, Felcloth left at 1.35g each on Horde (87 units) and 0.55g on Alliance (57 units). — `q5.py`

### Inferences
- [inference] The 10% Horde-Alliance overlap is coincidence: common stack sizes at round prices, posted the same way by addons. It is not shared listings. If the pool were shared, the overlap would be near the 92% Horde-Horde baseline, and books would be identical, as they are within one house. Neutral's book is a sixth the size, so it overlaps less by chance.
- [inference] So the right precedent is retail 8.3 to 9.2.6, which had realm-wide (here house-wide) commodities, not region-wide pools. Walls and resets are within one player's reach in this archive's markets: Black Lotus had 40 units listed on Horde at the newest scan, Arcanite Bar 155.

### Gaps
- Whether other realms share these houses (a connected-realm group) cannot be told from scans of one realm.

## 2. Weekday and time-of-day pattern

### Takeaway
Too short to say anything about weekdays: 9 calendar days, each weekday once (Fri and Sat twice), with no hours sampled between 03:00 and 07:59. Within a day there is a weak pattern:
- A basket of 25 liquid goods is cheapest in the evening and dearest in the early afternoon, by about 3 to 6%.
- The number of listings swings far more: about 206k in the morning against about 300k in the evening.
- A few items are reliably cheaper at the evening floor: Runecloth, Thick Leather, Thorium Ore, Greater Fire Protection Potion.

### Cited Findings
- [measured] **The basket.** 25 Horde goods, each listed in at least 90% of scans: Thorium Bar and Ore, Arcane Crystal, Arcanite Bar, Runecloth, Bolt of Runecloth, Mithril Bar and Ore, Felcloth, Mooncloth, Dreamfoil, Plaguebloom, Golden Sansam, Mountain Silversage, Gromsblood, Sungrass, Thick and Rugged Leather, Devilsaur Leather, Major Mana and Major Healing Potion, Elixir of the Mongoose, Flask of Supreme Power, Greater Fire Protection Potion, Black Lotus.
  - Each scan's index is the mean of log(item's 20-deep price / that item's median over all Horde scans).
  - By clock band, mean index over the whole archive: 00-07 +1.5% (n=6), 08-11 +1.9% (n=8), 12-17 +4.6% (n=14), 18-23 +0.4% (n=17).
  - On the floor (1 unit deep), 18-23 is -1.3%. — `q2.py`
- [measured] **Same-day contrasts**, which remove the drift across days:

  | Contrast | 20 deep | Floor |
  |----------|---------|-------|
  | Afternoon (12-17) minus morning (08-11) | +5.9%, sd 1.2%, n=3 days | +6.0%, n=3 |
  | Afternoon minus evening (18-23) | +3.2%, sd 3.6%, n=5 (t≈2.0) | +4.2%, n=5 (t≈2.8) |
  | Evening minus morning | -1.5%, sd 3.7%, n=7 (t≈-1.1) | -3.1%, n=7 (t≈-1.9) |

  — `q2b.py`
- [measured] **Items whose evening floor sat under the morning floor on most of the 7 days:**
  - Runecloth: -33% on the floor, down on 7 of 7 days. -12% at 20 deep, down on 6 of 7. The cheap floor is a few single listings at 1 to 2s against a 5s market.
  - Thorium Ore: -11% (6 of 7).
  - Greater Fire Protection Potion: -10% (6 of 7).
  - Thick Leather: -15% on the floor (6 of 7), -5% at 20 deep.
  - Dreamfoil: -16% (5 of 7).
  - Items that went the other way at 20 deep: Major Healing Potion +20% (3 up, 3 down: noisy), Felcloth +7% (5 of 7 up), Mooncloth +7%. — `q2.py`
- [measured] **Listings per Horde scan, median by band:** 08-11 206k, 12-17 248k, 18-23 300k, 00-07 287k (n=6). The correlation between a scan's listing count and its basket index is r = -0.32 at 20 deep and -0.51 on the floor (n=45). — `q2.py`
- [measured] **Daily mean basket index**, 20 deep: Fri 11-20 +3.1%, Sat +6.3%, Sun +2.6%, Mon +2.2%, Tue -3.0%, Wed +3.5%, Thu +1.2%, Fri 11-27 +1.7%, Sat 11-28 +2.6%. That is one or two observations per weekday, with 3 to 8 scans a day at uneven hours. — `q2.py`

### Inferences
- [inference] The within-day pattern fits supply arriving in the evening: more listings, so lower floors. This matches signals.md's posting-hours caveat. A buyer of raw materials (Runecloth, Thorium Ore, Thick Leather) does a little better late in the evening. A seller of potions and flasks posts into a thinner book around midday. Those are 3 to 7 days of evidence per contrast, with t of about 2 at best, so treat them as hypotheses to keep watching, not as rules.
- [inference] Weekday effects (Almar's and AuricDB's raid-night claims in strategies.md) cannot be tested until there are about 4 or more weeks of scans, and until scans cover the same clock hours each day. Tuesday 11-24 was the only negative day. With one Tuesday that means nothing. Forever's raids open Dec 9 (events.md), so raid-night demand does not exist yet.

### Gaps
- No scans between 03:00 and 07:59, so the overnight low is unknown.
- Weekly reset day and time for Forever are not in our data (signals.md).

## 3. Prices now on Horde (newest scan, Sat 11-28 22:49)

### Takeaway
Raid goods are cheap and the profession cooldown products are dear. Black Lotus is 8 to 10g. Flasks are 19 to 22g. Arcanite Bar is 34g. Mooncloth is 65g, the most valuable item asked about. Refined Deeprock Salt is 42g. Raw herbs, ore, cloth and leather are all under 1g.

### Cited Findings
[measured] `q3.py`. Columns: Horde floor for 1 unit; Horde 20-deep average; Horde units listed; the median Horde floor over the 8 scans of the last 24 h, with its range; and for reference, the newest Alliance (Tue 11-24) and Neutral (Fri 11-27) floors and quantities.

| Item (id) | 1 unit | 20 deep | Qty | 24 h floor median [range] | Alliance floor / qty | Neutral floor / qty |
|---|---|---|---|---|---|---|
| Black Lotus (13468) | 10.00g | 10.00g | 40 | 8.07g [7.06-10.00] | 9.00g / 371 | 7.20g / 33 |
| Arcanite Bar (12360) | 34.25g | 34.72g | 155 | 34.50g [33.80-38.96] | 36.89g / 68 | 33.05g / 16 |
| Thorium Bar (12359) | 23s | 23s | 6,123 | 24s [23-25s] | 24s / 4,863 | 32s / 596 |
| Arcane Crystal (12363) | 13.29g | 13.29g | 133 | 13.26g [13.16-13.89] | 12.25g / 178 | 15.51g / 20 |
| Mooncloth (14342) | 65.48g | 65.48g | 66 | 59.63g [54.00-69.00] | 48.99g / 68 | 69.00g / 3 |
| Felcloth (14256) | 70s | 70s | 1,428 | 69s [60-81s] | 58s / 1,212 | 1.00g / 78 |
| Salt Shaker (15846) | 3.56g | 3.56g | 129 | 3.27g [3.00-3.56] | 4.00g / 107 | 6.15g / 28 |
| Deeprock Salt (8150) | 4s | 4s | 2,029 | 3s | 4s / 2,717 | 13s / 469 |
| Refined Deeprock Salt (15409) | 42.21g | 43.58g | 203 | 43.40g [37.00-46.98] | 43.86g / 131 | 38.00g / 20 |
| Cured Rugged Hide (15407) | 23.74g | 23.74g | 111 | 23.76g [20.40-30.85] | 23.98g / 206 | 22.00g / 22 |
| Rugged Hide (8171) | 5s | 5s | 3,363 | 5s | 5s / 895 | 10s / 937 |
| Rugged Leather (8170) | 2s* | 19s | 7,885 | 19s [2-20s] | 14s / 1,144 | 18s / 670 |
| Thick Leather (4304) | 6s | 6s | 8,144 | 6s [4-7s] | 7s / 3,465 | 7s / 4,918 |
| Devilsaur Leather (15417) | 66s | 66s | 176 | 62s [57-71s] | 64s / 996 | 90s / 92 |
| Rugged Armor Kit (15564) | 36s | 36s | 849 | 47s [24-98s] | 28s / 539 | 78s / 26 |
| Heavy Armor Kit (4265) | 6s | 6s | 465 | 7s | 7s / 627 | 7s / 74 |
| Thick Armor Kit (8173) | 14s | 14s | 1,316 | 14s [12-19s] | 13s / 1,256 | 12s / 143 |
| Flask of the Titans (13510) | 19.00g | n/a (17 listed) | 17 | 19.00g [17-19] | 28.00g / 76 | none |
| Flask of Supreme Power (13512) | 22.00g | 22.00g | 158 | 18.51g [16.01-22.00] | 19.00g / 17 | none |
| Flask of Distilled Wisdom (13511) | 21.50g | 21.50g | 71 | 19.25g [16.00-24.00] | 17.00g / 38 | none |
| Major Mana Potion (13444) | 99s | 99s | 571 | 91s [86s-1.01g] | 1.00g / 1,043 | 1.11g / 37 |
| Major Healing Potion (13446) | 25s | 25s | 1,303 | 24s [22-28s] | 22s / 466 | 33s / 41 |
| Elixir of the Mongoose (13452) | 81s | 81s | 1,540 | 77s [67-90s] | 68s / 368 | 1.21g / 44 |
| Greater Fire Protection Potion (13457) | 75s | 75s | 135 | 75s [75-78s] | 76s / 441 | 1.19g / 19 |
| Greater Arcane Protection Potion (13461) | 36s | 36s | 55 | 36s [36-69s] | 69s / 64 | none |
| Runecloth (14047) | 5s | 5s | 8,162 | 5s [2-6s] | 4s / 8,309 | 7s / 834 |
| Bolt of Runecloth (14048) | 29s | 29s | 1,967 | 30s | 30s / 1,413 | 30s / 105 |
| Mithril Bar (3860) | 11s | 11s | 12,207 | 11s [11-13s] | 11s / 3,130 | 15s / 870 |
| Mithril Ore (3858) | 10s | 10s | 5,345 | 10s [10-12s] | 10s / 1,532 | 14s / 2,813 |
| Thorium Ore (10620) | 21s | 21s | 5,124 | 22s [21-24s] | 20s / 3,665 | 36s / 565 |
| Golden Sansam (13464) | 12s | 12s | 2,280 | 12s [10-18s] | 10s / 1,335 | 26s / 301 |
| Dreamfoil (13463) | 31s | 31s | 6,251 | 21s [17-31s] | 20s / 3,194 | 20s / 624 |
| Mountain Silversage (13465) | 13s | 13s | 2,147 | 14s [12-20s] | 18s / 5,794 | 17s / 349 |
| Gromsblood (8846) | 26s | 26s | 3,830 | 25s [24-27s] | 76s / 310 | 40s / 483 |
| Plaguebloom (13466) | 20s | 20s | 5,081 | 18s [15-27s] | 16s / 2,872 | 21s / 114 |
| Sungrass (8838) | 14s | 15s | 2,523 | 14s [13-17s] | 12s / 2,583 | 20s / 220 |

\* Rugged Leather's 2s floor is a single cheap listing. 20 units cost 19s each.

- [measured] The table rounds to whole silver. Exact copper is in `q3.py`'s output.
- [measured] **Client data** (`gamedata.py item "Salt Shaker"`, build 71139): the Salt Shaker (15846) "needs Leatherworking 250" and casts spell 19566. That spell takes 1 Deeprock Salt (8150) and makes 1 Refined Deeprock Salt (15409). This settles strategies.md's contradiction: the client says Leatherworking 250 uses it. Engineering may still be what makes it; the client data read here does not say. — `tools/gamedata.py`
- [measured] **Daily median Horde floors, Nov 20 to 28** — `q4b.py`
  - Black Lotus moved between 7.16g and 8.61g every day. Typical quantity was 250 to 450 units, but only 40 at the newest scan, which is why its floor was 10g then.
  - Flask of the Titans fell from 35.69g (Nov 20, 6 listed) to 17.50 to 19.00g from Nov 24 on.

### Inferences
- [inference] Forever's scale is about a tenth of Classic Era's for raid goods: Black Lotus about 8g against Era's about 114g (strategies.md). Our Horde numbers agree with strategies.md's Forever sources (METAMMO, ByteTavern) on Black Lotus (about 9g, and 7 to 15g). They agree with METAMMO on Mooncloth and Refined Deeprock Salt (57g and 51g), not with timesaver's earlier US medians (18.99g and 30g).
- [inference] **Gromsblood** is 26s on Horde against 76s on Alliance (Tuesday's scan). That is the largest raw-herb gap between the faction houses in this table.

### Gaps
- None of the listed items were missing, except Flask of the Titans at 20 deep (only 17 listed) and three flasks and Greater Arcane Protection on Neutral (none listed).

## 4. Profession cooldown margins now

### Takeaway
Measured at the newest Horde scan, each figure is output floor × 0.95 minus the inputs at their floor, per use:
- **Mooncloth:** +60.8g
- **Salt Shaker:** +40.1g
- **Transmute: Arcanite:** +19.0g

The 20-deep input cost is the same, because the inputs are deep. Over the archive, Arcanite's and Refined Deeprock Salt's margins fell by about a fifth to a third from Nov 23 as listings tripled. Mooncloth's margin rose. Curing your own salt into Cured Rugged Hide loses about 20g against selling the salt.

### Cited Findings
- [measured] **Recipes (client data, build 71139):** — `tools/gamedata.py recipe`
  - Transmute: Arcanite (spell 17187): 1 Thorium Bar + 1 Arcane Crystal makes 1 Arcanite Bar.
  - Mooncloth (18560): 2 Felcloth make 1 Mooncloth.
  - Salt Shaker (19566): 1 Deeprock Salt makes 1 Refined Deeprock Salt.
  - Cured Rugged Hide (19047): 1 Rugged Hide + 1 Refined Deeprock Salt.
- [measured] **Margins at the Horde scan of Sat 11-28 22:49**, selling at the Horde floor with a 5% cut. Deposits are left out (they are lost only if unsold). — `q3.py`

  | Cooldown | Output floor | Net of cut | Inputs at floor | Margin per use |
  |----------|--------------|------------|-----------------|----------------|
  | Transmute: Arcanite | 34.25g | 32.54g | 13.52g (Thorium 0.23g + Crystal 13.29g) | **+19.01g** |
  | Mooncloth | 65.48g | 62.21g | 1.40g | **+60.81g** |
  | Salt Shaker | 42.21g | 40.10g | 0.04g | **+40.06g** |
  | Cured Rugged Hide, from bought salt | 23.74g | 22.55g | 42.26g | **-19.71g** |

  The Salt Shaker itself costs 3.56g once and is reusable.
- [measured] **The margin series over all 45 Horde scans:** — `q4b.py`
  - Arcanite: 21.7 to 26.1g through Mon 11-23, then 17.5 to 20.9g from Wed 11-25 on.
  - Salt: 48 to 58g through Sun 11-22, then 34.5 to 44.6g from Tue 11-24 on.
  - Mooncloth: 42.5 to 63.9g, with no downtrend.
- [measured] **Daily median floors and quantities:** — `q4b.py`
  - Arcanite Bar: 41.95g (51 listed) on Nov 20, 41.80g (63) on Nov 23, 38.38g (213) on Nov 24, 32.69g (156) on Nov 27, 34.50g (159) on Nov 28. Within one evening, Mon 11-23 16:41 to 19:35, its listed units went from 63 to 186.
  - Arcane Crystal fell steadily, from 16.20g to 13.26g.
  - Refined Deeprock Salt: 53 to 58g (22 to 98 listed) on Nov 20 to 22, falling to 36.88g on Nov 27 (97 to 176 listed), 43.40g on Nov 28.
  - Cured Rugged Hide fell with it, from 29.55g to 20.13g, then 23.76g.
  - Mooncloth: 50.00g (30 listed) on Nov 20, 59.63g (76) on Nov 28.
- [measured] **How much leaves**, proven gone over the Horde pairs under 12 h apart (184 h in all). These are upper bounds (cancels included), and censoring hides many real sales. — `q4c.py`

  | Item | Proven gone | Per day | Hazard (gone ÷ eligible unit-hours) |
  |------|-------------|---------|-------------------------------------|
  | Arcanite Bar | 672 | about 88 | 0.10 per hour |
  | Mooncloth | 331 | about 43 | 0.12 per hour |
  | Refined Deeprock Salt | 423 | about 55 | 0.09 per hour |
  | Cured Rugged Hide | 830 | about 108 | 0.14 per hour |

### Inferences
- [inference] At one use per cooldown (Arcanite 47 h, Salt Shaker 71 h, Mooncloth 95 h, per strategies.md), a character with all three earns about 19×24/47 + 40×24/71 + 61×24/95 ≈ 9.7 + 13.5 + 15.4 ≈ **38.6g a day** at today's Horde floors. One unit each is far below the tens of units a day that leave, so one seller's output does not move these floors. The cooldowns themselves come from strategies.md's sources; the client data read here does not give them.
- [inference] The fall in Arcanite and salt from Nov 23-24, with listings tripling, looks like more crafters reaching their cooldowns: supply, not demand. Mooncloth shows no such entry yet, and its 95 h cooldown and Tailoring 230 pattern (`gamedata.py`: Pattern: Mooncloth needs Tailoring 230, binds on pickup) may be why. This is not attributable to any dated event: Wowhead's cooldown article went up Nov 25, a day after the move started.

### Gaps
- No sale prices, only floors. Selling at the floor assumes you match it. The cooldown lengths are from strategies.md's sources, not from the client data.

## 5. Cross-house gaps worth trading after cuts

### Takeaway
`tools/market.py gaps` finds nothing today, because the newest Alliance pair is 28.4 h apart and so proves nothing. Using floor-to-floor at near-simultaneous scans instead, the persistent gaps are these:
- **Alliance -> Horde:** Arcane Crystal (about 12.0g to 14.5g), Felcloth (51s to 74s), Black Dragonscale, Dark Iron Bar, Pristine Black Diamond.
- **Horde -> Alliance:** Thick Leather, Devilsaur Leather (65s to 89s), Elixir of Greater Fortitude, Death Lotus.
- **Horde -> Neutral:** Thorium Bar (24s to 36s, 9 of 9 pairs), Dreamfoil, and a set of thin Outland and Neutral-only goods.

Each is worth tens to about 150g per round trip once capped at the destination's listed stock. Once the Neutral house's 15% transfer cut is counted, Arcane Crystal drops out. All faction-to-faction trades rest on four-day-old Alliance data and need a way to move goods across factions.

### Cited Findings
- [measured] `python -I tools/market.py gaps 30` printed "stackable goods gone 2+ units on both faction houses: 0; within 15%: 0". Its last-two-scans pairs are Alliance Mon 12:30 to Tue 16:54 (28.4 h) and Horde's newest. — run on 2026-11-28
- [measured] **The same comparison on earlier, overlapping windows** (Horde 22:07 to 08:01, Alliance 22:42 to 08:33, both 9.9 h): 744 stackables proven gone on both. The largest gaps times units were:
  - Elixir of Minor Force (Horde 0.00g against Alliance 2.24g, a Horde mis-price)
  - Brilliant Chromatic Scale (Horde 11.11g x16, Alliance 0.94g x8)
  - Large Opal (Horde 0.83g, Alliance 4.05g)
  - Felcloth (Horde 1.35g x87, Alliance 0.55g x57)

  On the 4 h windows on Monday, Black Lotus left at 8.04g on Horde (x9) and 13.70g on Alliance (x9). The Fish Oil "5,644g" is a troll listing. — `q5.py`
- [measured] **Floor-to-floor arbitrage.** For each pair of scans of two houses within 1 h of each other (3 Horde/Alliance pairs, 9 Horde/Neutral, 2 Alliance/Neutral):
  - Buy every source unit priced under the destination's (floor - 1c) × (1 - destination cut).
  - Cap the units at the destination's listed units, as a crude demand limit.
  - Keep only items with a gap in at least half the pairs.

  Median capped profit per pair (deposits left out): — `q5b.py`

  | Route | Item | Pairs | Median src floor | Median dst floor (net) | Median capped profit |
  |-------|------|-------|------------------|------------------------|----------------------|
  | A -> H | Basilisk Brain | 2/3 | 0.94g | 2.10g (1.99g) | 221g |
  | A -> H | Pristine Black Diamond | 3/3 | 7.00g | 9.99g (9.49g) | 143g |
  | A -> H | Arcane Crystal | 3/3 | 11.99g | 14.51g (13.79g) | 122g |
  | A -> H | Black Dragonscale | 3/3 | 0.79g | 1.25g (1.19g) | 107g |
  | A -> H | Felcloth | 3/3 | 0.51g | 0.74g (0.70g) | 101g |
  | A -> H | Dark Iron Bar | 3/3 | 1.73g | 1.99g (1.89g) | 63g |
  | H -> A | Thick Leather | 2/3 | 7s | 11s (10s) | 115g |
  | H -> A | Elixir of Greater Fortitude | 3/3 | 0.70g | 1.10g (1.04g) | 103g |
  | H -> A | Devilsaur Leather | 3/3 | 0.65g | 0.89g (0.85g) | 94g |
  | H -> A | Death Lotus | 3/3 | 6.80g | 9.49g (9.02g) | 61g |
  | H -> N | Fel Hide | 8/9 | 3.15g | 13.00g (11.05g) | 143g |
  | H -> N | Fel Crystal | 9/9 | 12.40g | 29.00g (24.65g) | 142g |
  | H -> N | Delicate Arcanite Converter | 6/9 | 40.97g | 59.98g (50.98g) | 136g |
  | H -> N | Thorium Bar | 9/9 | 0.24g | 0.36g (0.31g) | 67g |
  | H -> N | Dreamfoil | 6/9 | 0.18g | 0.36g (0.31g) | 51g |
  | N -> H | (best) Ironfeather | 5/9 | 1s | 3s | 13g |

- [measured] **Evidence the destination sells,** units proven gone there over its pairs under 12 h:
  - Horde, 184 h of pairs: Arcane Crystal 656, Felcloth 2,446, Black Dragonscale 1,291.
  - Alliance, 14 h of pairs: Thick Leather 1,226, Devilsaur Leather 106, Elixir of Greater Fortitude 4.
  - Neutral, 40 h of pairs: Thorium Bar 467, Dreamfoil 97, Fel Hide 1, Fel Crystal 5.

  So Neutral's high floors on Fel Hide and Fel Crystal are mostly unsold asks. — `q5b.py`
- [measured] Without the cap, the largest "profits" were thin or troll destination floors. For example, Silverleaf on Neutral had 1 unit listed at 15g, and Horde had 13,241 units below it. They are not tradable. — `q5.py`

### Inferences
- [inference] **Moving goods between the faction houses costs more than the 5% cut used above.** Mail does not cross factions. Unless Forever allows a cross-faction trade, the route is a listing on the Neutral house (15% cut, three times the deposit), where any buyer can take a cheap commodity listing first (commodity_mechanics.md, section 4). With a 15% transfer cost, a trade needs (destination net floor) / (source floor) above 1/0.85 ≈ 1.18. Arcane Crystal (13.79 / 11.99 = 1.15) then fails. What survives:
  - Felcloth: 1.37
  - Devilsaur Leather: 1.31
  - Elixir of Greater Fortitude: 1.49
  - Thick Leather: about 1.4, from rounded silver

  Even those risk being sniped on Neutral.
- [inference] **Horde -> Neutral needs no faction crossing**, since a Horde character can sell on Neutral. Of its gaps, only Thorium Bar and Dreamfoil show real Neutral sales. That is about 467 Thorium Bars proven gone in 40 h (an upper bound), at a net margin of about 7s a bar. It is small money: about 67g a pair at most.
- [inference] Alliance's newest scan is from Tue 11-24. Floors moved by 10 to 30% on Horde since then (section 4), so the faction gaps need a fresh Alliance scan before anyone acts on them.

### Gaps
- Whether Forever allows any cross-faction item transfer besides the Neutral house was not checked.
- Deposits were left out. A 48 h Neutral deposit is 3 × 60% of the vendor price, and these goods' vendor prices are small, but the deposit was not computed per item.

## 6. Price reactions around the dated hotfixes

### Takeaway
Nothing in the archive can be tied to the hotfixes:
- The Uldaman items whose vendor price was halved were never listed on any house.
- No lockbox or junkbox was ever listed.
- The broad basket shows no step around the Nov 21 dungeon cap or the Nov 22-23 gold-farm nerfs.

The one large move in the archive, cooldown products falling from Nov 23-24, has no matching hotfix.

### Cited Findings
- **Event times**, from Wowhead's Forever RSS (pubDates are UTC-6, the archive's zone): — [Wowhead Forever RSS](https://www.wowhead.com/news/rss/forever)
  - Maximum dungeons per hour cut from 10 to 5: Sat 11-21 13:26.
  - Lockbox peeking removed: Sun 11-22 15:00. Announced as temporary: Mon 11-23 10:33.
  - Uldaman's Obsidian Sentinel loot removed: Sun 11-22 19:00. Restored with the vendor price of Rock Sentinel Slicer, Dark Golem Breastplate, White Obsidian Wand and Axe of Lingering Dread halved: Mon 11-23 15:20.
- [measured] **The four Uldaman items** (ids 274430, 274428, 274425, 274485, by Codex name) were listed in **none** of the 45 Horde, 4 Alliance or 13 Neutral scans. — `q6.py`
- [measured] **Lockboxes and junkboxes** (Iron, Strong Iron, Steel, Reinforced Steel, Mithril, Thorium, Eternium and Dark Iron Lockbox; Worn, Sturdy and Heavy Junkbox) were listed in no Horde scan. No item named "lockbox" or "junkbox" appears in any house's scans. — `q6.py`, `q6c.py`
- [measured] **The basket index** (section 2) by day was Fri 11-20 +3.1%, Sat 11-21 +6.3%, Sun 11-22 +2.6%, Mon 11-23 +2.2%, Tue 11-24 -3.0%, Wed 11-25 +3.5%, Thu to Sat +1.2%, +1.7% and +2.6%. There is no step after the Nov 21 13:26 cap or the Nov 22-23 nerfs that stands out from the day-to-day noise. — `q2.py`
- [measured] **Client data:** no item's vendor sell price differs between the two cached client builds, 1.60.1.71091 and 71139 (19,403 items in each). — `q6a.py`
- [measured] **The cooldown products' fall** started Mon 11-23 between 16:41 and 19:35 (Arcanite Bar listings 63 to 186) and continued through Nov 27 (section 4). — `q4b.py`, `q4c.py`

### Inferences
- [inference] The Uldaman items are farmed for their vendor price, not the auction house. That fits a vendor-price fix, and it means the fix shows in gold supply, not in any listing. Gold-supply cuts would show as a slow broad deflation over weeks (news_sources.md). Nine days of a ±5% noisy basket cannot show that yet.
- [inference] Lockboxes either cannot be listed on Forever's house or no one lists them, so the lockbox fix has no AH footprint here.
- [inference] The client builds the companion cached were both fetched after Nov 23. A vendor-price hotfix is likely server-side anyway (a hotfix database, not a new build), so the client data could not have shown it either way.

### Gaps
- Not checked: the Revelation enchant nerf (Nov 25) and the Dire Maul Tribute changes (Nov 23, 28). Revelation resolves to spells with no reagent row in the client data (`gamedata.py recipe Revelation`), and no AH item was identified for either.
- The 1-copper minimum deposit change (Nov 17, per events.md) falls before the archive starts (Nov 20).
- The dungeon-cap and gold-farm nerfs need weeks more scans, and a fixed basket against a house index (signals.md, signal 11), to read any deflation.
