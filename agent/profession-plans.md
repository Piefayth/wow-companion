# Profession plans: what went wrong before, so it does not again

Sections: recipes from the game; the tool first (plan.py); the gate; the shape; facts
from the game; materials (where leather comes from, writs, vendors).

Read before any profession plan (leatherworking first, any craft). Each line is a
mistake the player had to catch (2026-11-24/25).

## Recipes: from the game, never a guide

Before recommending a recipe, read what it needs from the game:
`C_TradeSkillUI.GetRecipeSchematic(id, false)` (reagents) and
`C_TradeSkillUI.GetRecipeRequirements(id)` (a station such as Forever's Tanning Rack,
which no town has: only a camp). Recipe ids come from
`C_TradeSkillUI.GetFilteredRecipeIDs()`. Colours too: `GetRecipeInfo(id).relativeDifficulty`
is right only for learned recipes (0 for every unlearned one); `maxTrivialLevel` (grey) is
right for all. Forever moved trainer requirements, so a site's colour numbers are only
trusted when its grey matches `maxTrivialLevel` (SeeMeta's trainer triples are
yellow/green/grey) (2026-11-17). `IsPlayerSpell(craftSpellID)` says whether it is known,
with no window open, and the schematic and requirements work without the window too. A
plan that sends the player to buy for a craft they cannot make is worse than none
(2026-11-15). Count materials with `WC.Alts.Count(id)` (`agent/bags.md`).

**Where a recipe comes from is in the game, never asked of the player and never guessed**
(2026-11-24, 2026-11-25). Two kinds of fact, two sources:
- **What the client holds: `python -I tools/gamedata.py`** (the game's own tables for this
  exact build, from wago.tools, cached): `recipe <spell|name>` gives the reagents, colour
  ranks, what it makes and **the item that teaches it, with its skill need and bind, or
  that no item does**; `item <id|name>` what an item teaches or casts; `table <Table>
  col=value` any table. Read it first, always: it is the truth, and it is complete.
- **What only the server knows (who trains, sells or drops it):** what was seen.
  `Polestar.Codex.Item(patternID).sources` (vendor, drop, world drop; recordings),
  `WowCompanionAgentDB.trainers[npcID]` (the TrainerLog module: every trainer the player
  opened, what it listed), `WowCompanionErrandsDB.vendors[npcID]` (the VendorLog, Errands'
  VendorLog.lua: every vendor opened, each item's gold price, extended costs such as Merchant's Favor,
  stock and "Requires" lines), the auction scans (a bindless pattern listed there is
  bought there), Wowhead's Forever data where it reads. `status=nosource` means only that
  nothing was recorded, **never that a trainer teaches it**. A craft no item teaches is a
  trainer's, but which trainer is known only from the TrainerLog or a page that lists it:
  when none has, say it is not known and how to learn it (open a trainer of the right
  rank), never name one. `Codex.Npc(id)` gives the name, faction, title (the trainer's
  rank) and spawn (map, x, y).

## The tool first: `python -I tools/plan.py` (2026-11-26)

`python -I tools/plan.py 165 <target> "<goal craft>" ... --plan "<name>" [--after "<plan>"]
--errands <file>` works the whole plan from the game, live (skill, recipes known,
bags + bank + worn, Favor, gold, the VendorLog's prices, stations, the crates'
bundles, the FavorLog's measured Favor per hand-in), the game's tables and the
newest Horde scan: the levelling recipe by expected net cost per point with its
runners-up, crafts by chance (bought for 9 runs in 10), patterns and their Favor,
the cheapest crate per Favor, every buy less what is held, in order. `--errands`
writes the Lua that adds it; send it with `strip --send` and read every line back
(a refusal is printed). Run it for any plan; when it cannot answer something,
it says what is missing: fix the tool or the log, never hand-plan around it.

## The gate: walk the plan as the player before `say` (2026-11-26)

The notes below did not stop the same mistakes coming back: each was a check
nobody ran. So, with the errands added, read them back live (`WC.Errands.List()`,
the order the player sees) and walk them step by step as the player would,
keeping a running state: skill, bags + bank, Favor, gold. Every line must hold.

1. **Order is the player's priority.** The plan they asked for first, or said
   comes first, lists first: a plan made later that waits on it has `after=`.
   (The bear set listed above the cat set; they bought bear materials first.)
2. **Every craft can be made when it comes.** Its recipe is known, or learned by
   an earlier step, and the skill to learn it (gamedata.py `recipe`) is reached
   by an earlier step. A goal craft above their skill means a levelling step
   before it. (The set plan had no step from 225 to 235.)
3. **Levelling is counted by chance, never one point per craft.** Chance =
   (grey - skill) / (grey - yellow) for yellow; say the typical count and the
   count that covers 9 runs in 10, and buy for the second.
4. **The levelling recipe is chosen, not taken.** Every recipe they can make at
   that skill, by net cost per expected point (materials minus vendor sale), the
   winner and the runner-up said. (Pants were picked without weighing the Cloak.)
5. **Every material is covered** by what the state holds then, or a step before.
6. **Every currency is costed.** Favor needed = patterns x price from
   `WowCompanionErrandsDB.vendors`; the crates that earn it are steps before.
7. **A purchase ticks one step.** Two plans buying the same item each need their
   own count. (A buy for the cat set ticked the bear set's step too.)
8. **Every place is `{npc=id}` or `{nearest=kind}`**, never coordinates.
9. **A fact a window showed them is ours to have.** A vendor's price or a
   trainer's list they opened is in the VendorLog or TrainerLog; when it is not
   there, the log is broken: fix it, never ask them. (They opened Pawani a dozen
   times and were still asked what patterns cost.)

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
  what their level now can skin. A farm for it: money.md's Farms (`tools/farm.py`
  carries the Classic skinning tables).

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
  The player's hand-ins confirm white Expert (Textiles, 20 Heavy Leather): 15 each
  (2026-11-26), before FavorLog ran; the rest stay unmeasured until it records them.
- 2026-11-26: "her list tops out at 225, so nothing helps past 225" was wrong. A trainer's
  number is the skill to LEARN a recipe, not where it stops giving points: Hahrana's
  Nightscape Pants (learn 205) is yellow 225-245, Nightscape Boots (210) orange to 230.
  Judge a trainer's list by each recipe's grey rank (`gamedata.py recipe`), never its learn rank.
