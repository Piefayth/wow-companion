# Profession plans: what went wrong before, so it does not again

Read before any profession plan (leatherworking first, any craft). Each line is a
mistake the player had to catch (2026-11-24/25).

## The shape
- **One route** (profile): the upgrades in skill order, each scored against what
  they wear (`Polestar.Gear.CompareToEquipped`), the cheapest points between them,
  from their skill to the cap. Never a list of upgrades alone.
- **Errands, one per step** (`plan=`, `step=`): every craft is a step with its count;
  every reagent of every craft is covered (bags + bank, minus earlier crafts' use,
  plus what earlier crafts make) or a buy/get step *before* the craft that needs it.
  Learning a recipe is a step. Check every `Add`'s return and print refusals.
- **Net cost per skill point**: buy price minus what the output sells back for
  (vendor price, `GetItemInfo` 11th value; the auction house only with proven
  sales). Headband at 15s net beat Thick Armor Kit at 30s although the kit costs
  less to make. Compare every candidate this way before choosing one.
- **Say what was not read** (a colour, a trainer's fee) instead of guessing.

## Facts from the game, never from the player
- Recipes: `C_TradeSkillUI.GetRecipeSchematic(spell)` works with the window shut.
  `GetRecipeInfo` gives learned=false and colour 0 for everything while the window is
  shut: colours need it open, or a grey level from Polestar's recipe data.
- Pattern sources: `Polestar.Codex.RecipeItems(spell)` then `Codex.Item(id).sources`.
  **Pawani (Durotar Supply and Logistics) and Daniel Stitchsong sell for Merchant's
  Favor, not the gold cost Polestar lists**, and some need reputation. Favor comes
  from crates (Expert 15, Fabrics 30); reputation only from writs (Expert 125).
- **A trainer recipe: which trainer is the game's word, never a guess** (2026-11-25).
  Polestar's `status=nosource` and "no pattern item" only say no item teaches it;
  they do not say a trainer does, or which. The player was sent to Kamari in
  Orgrimmar, a Journeyman, for the Nightscape Cloak and Pants, and she had
  neither. The TrainerLog module records every trainer the player opens
  (`WowCompanionAgentDB.trainers[npcID]`: name, kind, skill need, and its
  filters); read that, or ask them to open the trainer, before naming one.
  Polestar's NPC titles give the rank (Journeyman, Expert, Artisan, Master).
  The Nightscape Cloak was never a trainer's: `tools/gamedata.py recipe 10550` shows
  item 8388 Pattern: Nightscape Cloak teaches it (needs 205, no bind), and the Horde
  house had 13 listed at about 3g50. Polestar's "nosource" had hidden that. Run the
  tool before naming any source.
- Find a recipe's spell by its output in Polestar's item data (`c<spell>,skill,req`),
  never by an id remembered from earlier: 1255066 was Skycaller's, not Prowler's.

## Materials
- **Where a leather comes from is skinning first.** Polestar has no skinning tables
  (its Thick Leather sources are dungeon drops). `WowCompanion_LootText()` has only
  the beasts already skinned, at the levels the player was then: it says nothing of
  what their level now can skin. For a farm, name beasts at their current level,
  label it inferred, and ask them to skin a few so the record measures it.

- 2026-11-25: a plan had the player buy random Sealed Expert's Writs when the
  revealed ones ("Craftsman's Writ: <item>", 264011-264160) are no-bind and on
  the auction house: price the revealed writs of crafts they can make and buy
  those. Writs are opened (Use), never handed in; only the finished crates go to
  the trade representative. The same plan sent them for Prowler's patterns that
  need Honored with the vendor's faction: read a vendor item's reputation need
  (the player at the vendor, or the merchant window) before any step buys one.
- 2026-11-26: Horde Artisan Leatherworking (to 300) is Hahrana Ironhide (11098,
  Feralas 74.4, 43.1, titled Master), the developer's word. Una (3007, titled
  Artisan) was named from her title alone: a title is not what a trainer teaches.
- 2026-11-26, Merchant's Favor per crate: a Waylaid Crate's bundles are its tooltip
  (`C_TooltipInfo.GetItemByID`, 248682-248713; ask twice, the first is uncached).
  Waylaid crates are white (gathered) or green (crafted: Fabrics, Ingots, Parts);
  the Sealed crates come white, green and blue (248765/70/75 up). Favor per turn-in
  is in no data we can read (Codex rewards empty, Wowhead shows the currency with
  no count): fan sites from the beta say white 5/10/15, green 10/20/30
  (Apprentice/Journeyman/Expert), Artisan unknown. Say so; measure one turn-in.
- 2026-11-26: "her list tops out at 225, so nothing helps past 225" was wrong. A trainer's
  number is the skill to LEARN a recipe, not where it stops giving points: Hahrana's
  Nightscape Pants (learn 205) is yellow 225-245, Nightscape Boots (210) orange to 230.
  Judge a trainer's list by each recipe's grey rank (`gamedata.py recipe`), never its learn rank.
