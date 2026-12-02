# Gear

Read before any gear advice: what to wear, an upgrade, a set for another spec, a bag
as an upgrade. Gear advice that includes a crafted piece is a profession plan too
(`agent/profession-plans.md`).

**Read what is equipped first** (GetInventoryItemLink('player', 1..19), and the bag slots
via C_Container.GetContainerNumSlots(1..4)) and check every suggestion against it. A
two-hand weapon in the main hand means no off-hand or shield can be worn; gear addons'
off-hand picks may ignore that. A bag in the bags is a spare, not an upgrade, unless a
bag slot is empty. Never advise from item data alone. Read professions too
(GetProfessions(), then GetProfessionInfo(index) for name and skill): a gathering tool is
never junk when its profession is known. Before any advice about the character, gather
the facts it rests on; a wrong claim that they lack something is worse than asking.

**Gear for another spec (bear, a healer set): GearQuest has a row per spec**
(`GearQuest.ScoringWeights[class][spec]`, DRUID: bear, feral, balance, restoration; its
tooltip ranks each). Score by hand: `C_Item.GetItemStats(link)` x that row's weights
(RESISTANCE0_NAME is armor, the item's whole armor), and show the sums. With the game out
of reach, `GearQuestForever_ItemStats` in the saved variables has the same stats. Never
`GQ.Compare:ScoreItemLinkStats`: its armor part came out as the worn piece's armor, so
armor never differed (Warden's vs Prowler's, 2026-11-29). Its bear armor 0.1 per point
against Stamina 0.72 matches effective health at 52-60 (Dire Bear: +360% item armor).
For the spec Polestar scores (one Feral for a druid: cat),
`Polestar.Gear.CompareToEquipped(link)`.

**Any gear advice that includes a crafted piece is a profession plan**:
`agent/profession-plans.md` and `tools/plan.py` first, and every vendor by its name
(`Codex.Npc(id)`: the journal, `tools/harvest.py vendors`, holds IDs only; e.g. Pawani,
248201, for Merchant's Favor), never an id to the player (2026-11-29: a bear plan named "vendors
248201/256734" and missed the Favor patterns, the alt's leather and the earlier bear
plan).

**Feral weapons in Forever: weapon DPS counts in cat and bear form** (2026-11-29). This is not
Classic, where forms ignored the weapon. Blizzard's wording, as the guides quote it: "shapeshifted
auto attack DPS is now the same as the DPS of the Druid's equipped weapon". Procs, enchants and
oils work in form too. Cat swings every 1.0 s and bear every 2.5 s, whatever the weapon's speed.
Guides value 1 weapon DPS at about 14 attack power, so a feral weapon is ranked by its DPS first,
then its stats (timesaver.gg feral leveling weapons; kami-labs.fr feral weapons; Blizzard forums
"Feral Druid Weapons - Normalization"). I told the player the opposite, from Classic memory, and
was corrected. Inferred, not measured: a flat "+N weapon damage" enchant counts against the
weapon's own speed (+7 on a 2.9 s polearm is about +2.4 DPS), about a tie with +15 Agility for cat.
Forever has no 2H tanking enchant (no Stamina, Defense or armor ones; the game's own
SpellItemEnchantment data).
