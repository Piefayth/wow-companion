# This player's findings

What was learned in this player's own play: facts about their characters, their
auction house (Horde) and their class (druid), and the cases behind the rules in
`agent/`. A section per topic file; read it with that file. The rules there are the
same for every player; what is only this player's goes here (short, dated).

## The rules (agent/rules.md)

- 2026-11-29: told the player there was no Lua error while its box was open (so: read
  the errors live before saying there is none).
- Killing the companion has wedged this player's Bluetooth headset.

## Writing game code (agent/code.md)

- 2026-11-26: a Favor ticker in a `lua` step died at a reload and the measurement was
  lost (so: a recorder is a module).

## Money (agent/money.md)

Farms:
- `farm.py calibrate` (2026-11-29): on Forever coin came out at 2.2x Classic's and
  recipes at half; a corrected estimate landed at a median 1.13x of what was got on the
  creatures already killed.
- Pace: the turtles' thorns, 50 kills an hour against 92 on kodos.
- The loot record runs since 2026-11-19; gathers before 2026-11-26 have no Bountiful
  Harvest rank.

Crafts (`crafts.py`, Horde, 2026-12-02 15:00, 19 h of Blizzard's snapshot pairs):
- Salt Shaker (Pietra has it, LW 250): 1 Deeprock Salt (9.9s) makes 1 Refined Deeprock Salt
  (floor 39.99g; a day, 497 gone at or under the cheapest that stayed, 117 cancelled above
  it). Cooldown 71 h (the client's SpellCooldowns).
- Cure Rugged Hide makes **2** Cured Rugged Hide (the client's SpellEffect; not yet seen in a
  craft in game). Two hides at the 21.35g floor less the cut, less a Rugged Hide (5s) and the
  salt at its floor: +0.53g a craft (+0.07g at the hides' buy-consistent mean, 21.11g). Against
  selling one's own salt after the cut, curing it nets about +2.5g a craft at floors (+3.1g at
  the means). Hide demand a day: 320 buy-consistent, 512 cancelled. (An earlier line here, "sells
  under its salt: never craft it to sell", counted one hide, as the 11-29 report's guide did.)

The cases the gate came from:
- **2026-11-23, leatherworking.** Told them to press again after a server error
  (double-buy risk). Then "corrected" 184 Heavy Leather from 4g 97s to 18g 38s by
  treating listing totals as unit prices. The first figure was right. I also built
  an explanation of their buy failure on the false price ladder.
- **2026-11-22, arbitrage.** Advised buying Lesser Nether Essence and others against
  a one-scan Horde spike; 33-35s was the real price, so all three lost money.
- **2026-11-21, posting.** Treated deposits as always lost, an unknown deposit as
  free, used 5% at a 15% house, and assumed auction lengths.
- **2026-11-20, farm.** Predicted about 15 g/h; the recording showed about 5.5.
- **2026-11-19, market.** Declared one shared auction house from one pair of scans,
  merged the price books and threw away the neutral data needed to recheck it.
- **2026-11-19, farm model.** Ranked farms from a drop list missing nearly all cloth.
- **2026-11-16, crafting.** Gave a buy-now plan resting on an unconfirmed Favor rate.
- **2026-11-15 to 19, crafting.** Plans ignored a required station, trusted a site's
  difficulty colours, and did not separate bank materials from bag materials.

## The auction house (agent/auction.md)

- The scans (WowCompanion_Market) run since 2026-11-20.

## Bags (agent/bags.md)

- WowCompanion_Alts counts since 2026-11-28.

## Gear (agent/gear.md)

- **GearQuest's druid rows** are bear, feral, balance and restoration. Its bear armor
  0.1 per point against Stamina 0.72 matches effective health at 52-60 (Dire Bear:
  +360% item armor). `GQ.Compare:ScoreItemLinkStats`'s armor bug showed on Warden's
  against Prowler's (2026-11-29). Polestar scores one Feral spec for a druid: cat.
- 2026-11-29: a bear plan named "vendors 248201/256734" (Pawani, 248201, sells for
  Merchant's Favor) and missed the Favor patterns, the alt's leather and the earlier
  bear plan.
- **Feral weapons in Forever: weapon DPS counts in cat and bear form** (2026-11-29). This
  is not Classic, where forms ignored the weapon. Blizzard's wording, as the guides quote
  it: "shapeshifted auto attack DPS is now the same as the DPS of the Druid's equipped
  weapon". Procs, enchants and oils work in form too. Cat swings every 1.0 s and bear
  every 2.5 s, whatever the weapon's speed. Guides value 1 weapon DPS at about 14 attack
  power, so a feral weapon is ranked by its DPS first, then its stats (timesaver.gg feral
  leveling weapons; kami-labs.fr feral weapons; Blizzard forums "Feral Druid Weapons -
  Normalization"). I told the player the opposite, from Classic memory, and was
  corrected. Inferred, not measured: a flat "+N weapon damage" enchant counts against
  the weapon's own speed (+7 on a 2.9 s polearm is about +2.4 DPS), about a tie with +15
  Agility for cat.

## Errands (agent/errands.md)

- 2026-11-29: Thunder Bluff for thread the basket beside Pawani sold: never one vendor
  named for a buy.
- 2026-12-01: Camp Tent, 50s at a vendor, 2s 30c to 3s 37c each on the Horde house; an
  errand sent the player to the vendor unchecked.
- 2026-11-25: a guessed order of the writ turn-ins sent the player through Booty Bay
  without its turn-in (so: `WC.Errands.Route`); the writ audit: writs chosen by price
  alone, more bought than the target needed.
- 2026-11-26: a copied 0-1 point put the Crossroads 20 minutes away (never coordinates).
- 2026-11-26: a gear plan sent the player through Jintha'Alor's elites in a group and
  left the area's other quests out.
- 2026-11-27: The Ancient Egg's egg sits by the Shackle Key, behind Screecher Spirits'
  hand-in and Zul'Farrak's tablets, and the party had it: a follow-up missed.
- 2026-11-29: plan.py's printed list handed over as the order: crates handed in before
  the buying was done, back to the auction house twice.

## Profession plans (agent/profession-plans.md)

- The gate's cases: the bear set listed above the cat set, and they bought bear
  materials first (order); a buy for the cat set ticked the bear set's step too (one
  step per purchase); they opened Pawani a dozen times and were still asked what
  patterns cost (the VendorLog).
- Net cost per point: Headband at 15s net beat Thick Armor Kit at 30s although the kit
  costs less to make.
- The player was sent to Kamari in Orgrimmar, a Journeyman, for the Nightscape Cloak
  and Pants, and she had neither. Pattern: Nightscape Cloak (8388) had 13 listed on the
  Horde house at about 3g50.
- 2026-11-26: Horde Artisan Leatherworking (to 300) is Hahrana Ironhide (11098,
  Feralas 74.4, 43.1, titled Master), the developer's word. Una (3007, titled
  Artisan) was named from her title alone. "Her list tops out at 225" was Hahrana's
  (Nightscape Pants yellow 225-245).
- Merchant's Favor: the player's hand-ins confirmed white Expert (Textiles, 20 Heavy
  Leather) at 15 each (2026-11-26), before FavorLog ran; Fabrics crates 30; writs give
  reputation (Expert 125).
- Pawani (Durotar Supply and Logistics, 248201) and Daniel Stitchsong sell for
  Merchant's Favor, not the gold Polestar lists; some of their patterns need reputation.
- 2026-11-24/25: the gate's rules were each a mistake the player had to catch.
- 2026-11-15: a plan sent the player to buy for a craft they could not make.
- 2026-11-17: SeeMeta's colours trusted where Forever moved trainer requirements.
- The set plan had no levelling step from 225 to 235; Pants were picked without
  weighing the Cloak.
- 2026-11-25: Polestar's "nosource" hid that item 8388 Pattern: Nightscape Cloak teaches
  recipe 10550 (needs 205, no bind); a trainer was named for it.
- A remembered spell id was wrong: 1255066 was Skycaller's, not Prowler's.
- 2026-11-25: a plan had the player buy random Sealed Expert's Writs instead of the
  revealed ones on the house, and sent them for Prowler's patterns that need Honored.
- 2026-11-26: "her list tops out at 225, so nothing helps past 225" was wrong:
  Nightscape Pants (learn 205) is yellow 225-245, Nightscape Boots (210) orange to 230.

## Trading (agent/trading.md)

The research: `docs/research/reports/Auction house trading playbook.md` and its backtests
(`docs/research/research_notes/Auction house trading playbook/backtests.md`), from this
player's Horde scans. A plan made after a buy adopting the item's earlier buys was the
salmon.

- 2026-11-29: `WC.Trade.Text` without a name read a bank alt's record as the fund's.

What the backtests measured (our own scans, before the fund traded). Inferences about
buyers from scans, never observed sales; each is a belief to test, as much as any of
yours:

- **Dips in liquid stackables**: the floor 20 to 30% under its 48 h median, 100+ units a
  day leaving at the floor, relisted at the median: a 10 g fund ended at 20 to 32 g over
  8 days, the low end once reposts were not counted as sales. From 100 g over the same
  scans, buying a quarter, one or two days of buyers per dip, every copper put in: 107 to
  122 g, 111 to 113 g and 94 to 107 g, valued at the last floor less the cut (strict count
  first); the larger sizes made fewer, larger buys and held more unsold at the end. Within
  it, about one dip in five was lower a day later; markets that never clear (ammunition,
  Linen Bandage) showed as days of buyers at or under the relist; 36% of dips were gone
  within an hour of the scan; resets and gap-filling lost; buying evenings to sell
  mornings had a median of −3.3%, 41% of trades positive.
- **Listing**: same-price commodity listings are said to sell newest first, so the
  playbook lists at the trailing median matching the lowest ask there, not a copper
  under it (untested on Forever: the record's first sales will say).
- **Unsold at 48 h**: in 21% of dips the floor was still under the dip price 48 h
  later; the backtest valued what was left at the later floor (listed at the floor
  when that is above the vendor price, else vendored).

## Thinking time (agent/think.md)

- The scan archive runs from 2026-11-20.
