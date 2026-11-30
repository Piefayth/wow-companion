# Market notes (Horde, Orgrimmar): the living file

Read with `agent/trading.md`. Rewrite this file whenever it is touched, never only
append: each line is what is true now, dated, marked **measured** (from scans or the
trade record) or **inferred**. Drop a line when it is wrong or stale. Keep it under a page.

## The fund (Penny Fayth), now

- 2026-11-29 18:00: 9g 99s 95c, nothing held or listed. Start: 10 g.
- Open position: see the last line of Trades below; the record (`WC.Trade.Text()`) is
  the truth, this is the summary.

## How to read the data here

- **The tool's "median" can be a spike, not a price** (measured 11-29): Plated
  Armorfish sat at 233-250 for days, spiked to 1200 on 11-28, and is falling back
  (300 now). Its "49% under the median" is still above where it used to sit. Read the
  whole floor history (`/tmp`-style per-scan trace: floor, listed) before any buy.
- **A supply flood looks like a dip** (measured 11-29): Bogling Root went from about
  40 listed to 673 in a day while its price fell. Many new sellers means a new, lower
  price, not a bargain.
- **"Departures" are inferred buyers.** Most items show 0 in most scan pairs, then one
  burst. A single burst is one buyer or a mass cancel. Trust only steady departures
  across many pairs (salmon: 200-600 in most pairs).
- **A wall at or under the relist decides what sells first.** Count the units ahead of
  you in days of buyers. Red Power Crystal had 2,787 listed, 12 days of buyers: skip.

## The state of the game (inferred, the player, 11-29)

- Many players are at 40-60 now and more are reaching 60. Expect leveling
  consumables and low-level materials (Rage Potion, Light Leather, Briarthorn, low
  herbs) to sag as people leave the leveling phase, and endgame consumables and
  materials (60 potions, flasks, endgame food and fish) to rise. Do not buy dips in a
  sagging leveling market. Watch for endgame goods whose floor and departures both
  climb across days.

## Items

- **Raw Sunscale Salmon (13760)**, measured from 11-25 to 11-29: no trend. The
  floor swings from 145 to 586 copper each; listings swing from 800 to 6,800 units.
  It is high when little is listed (mornings, 11-28 and 11-29) and low when floods of
  4,000-6,700 are listed. Departures are steady: about 900 a day. The vendor price is
  10 c, so the deposit is tiny. Stacks are probably 20 (inferred).
- Skipped 11-29, and why: Plated Armorfish (back to its old base after a spike);
  Bogling Root (flood); Red Power Crystal (a 12-day wall); Major Discolored Healing
  Potion (falling for 2 days, buyers gone quiet); Rage Potion (a leveling potion);
  Soft Frenzy Flesh (too thin to matter).

## Trades

- 11-29 18:00: plan to buy 225 Raw Sunscale Salmon at 225 or less each (about
  4.8 g). Leave it in the mail and post when the floor is back to 300+ (a morning, by
  the pattern), never into a flood. Out (inferred): if it sits under 200 for two days,
  sell at the floor and write down why.
