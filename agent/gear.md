# Gear and action bars

For controller chords, placements or layouts, see “Bars, chords and layouts” below.

## Gear

Read before any gear advice: what to wear, an upgrade, a set for another spec, a bag
as an upgrade. Gear advice that includes a crafted piece is a profession plan too
(`agent/profession-plans.md`).

**Read what is equipped first** (GetInventoryItemLink('player', 1..19), and the bag slots
via C_Container.GetContainerNumSlots(1..4)) and check every suggestion against it. A
two-hand weapon in the main hand means no off-hand or shield can be worn; gear addons'
off-hand picks may ignore that. A bag in the bags is a spare, not an upgrade, unless a
bag slot is empty. Never advise from item data alone. Read professions too
(`game_read` in `character` mode includes skills). A gathering tool is
never junk when its profession is known. Before any advice about the character, gather
the facts it rests on; a wrong claim that they lack something is worse than asking.

Each conversation keeps its last character export beside the one named in your request
(`character.txt` and `character-*.txt`). For an alt, the `character` section identifies
whose gear was read. The `equipped` section gives the slots, item IDs, preserved variant
item links (`link item:...` when enchanted, socketed, suffixed or bonus-modified) and its
own read time. Use that date when quoting an alt's worn piece. An `equip:<slot>` panel
address always reads the character currently in game and preserves the worn item link.

For offline base gear facts and deltas, use `item_info` with `items` or
`compare` with `current` and `proposed` (from `ItemSparse`, server cache
overrides and client CASC armor/stat/damage/set tables). To find gear by what it is, use `gear_find`:
every item the census holds of the inventory `types` asked (with `subtypes`, `stats`,
required level, ilvl and quality) that the character can use, per slot beside the worn
item, with base stats, reader caveats, whether it is owned, its lowest buyout in the newest
scan (`on_house` or `max_buyout` for listed items only), its availability evidence and its
Compendium sources by tier (drops with their counts, vendors, quests, crafts), sorted by a
field you name, keeping verified usable items apart from class-compatible candidates with
unverified requirements. Its stats are the item's own and its unconditioned equip spells'; an
equip spell that needs an area, form or aura state stays an effect. The census holds only
items the client has seen or probed, test items among them: no client fact marks those. Base tables omit enchants, random suffixes and bonus-list variants and
note caster-weapon/set hotfix limits; live links and the panel's `compare`
section (`items`, with `current` for a swap) are authoritative for exact
worn/variant stats, tooltip effects, resistances, weapon damage/speed and set
counts.

**Any gear advice that includes a crafted piece is a profession plan**:
`agent/profession-plans.md` first, and every vendor by its name
(`harvest_query` with `vendors` gives IDs. Resolve NPCs with `compendium_lookup` and
check `name_tier` before naming them).

Forever has no 2H tanking enchant (no Stamina, Defense or armor ones; the game's own
SpellItemEnchantment data).

## Bars, chords and layouts

They play on a controller, so the bars they see are the gamepad bars, slots 181
and up; slots marked on screen are the ones they can see and press. They name
buttons by chord, like 'R2 + right' or 'L2 + circle'. Each on-screen slot carries
its chord in brackets, and the controller section gives each bar's chord, which
the game fixes. Match the chord they said to that label exactly. StanceBar slots are
not a separate bar: they are the in-form page of the bar the controller section
names, so the same chord fires StanceBar slots in a form (a form, a stance,
stealth) and the other bar's out of it. Say which you chose and why, so a wrong
form is caught. Where they change form is in their profile (a wheel, usually),
never an action slot.

A `bar` step: `slot` is the slot number; `what` is spell, macro, item or empty;
`name` is the spell, macro or item name exactly as in the character file (a spell
or item ID also works); `holds` is what the slot holds as you know it, written as
the action slots section begins its line: a spell by its base spell ("spell 5179",
the same in every form), a macro by its name ("macro Forms"), an item by its ID
("item 159"), or "empty". The game places it only when the slot holds exactly that.
One slot per step, so a swap or a rearrangement is several `bar` steps, applied in
order, a slot's later step holding what its earlier one placed. An answer's bar
steps land together or not at all: when any slot holds other than its first step
says, none is placed, and the refusal names what each such slot holds now, in the
steps run (`WowCompanion_ExportText("steps run")`) and the player's chat. Whatever a slot held leaves the bar but not the
spellbook or macro list, so name it in `say`. Prefer slots marked on screen, and
empty ones unless they asked to replace. The character file's bars are as of its
read; `WowCompanion_ExportText("action slots")` is them as they are now, placements of
yours and moves of theirs since included.

Layouts. The 'reach' section lists every castable spell, form versions included (a
spell can become a different spell in a form), and what presses it. A layout you
propose or apply must leave every line reachable: on a bar page, a wheel (with
SimpleController_Wheels installed), or a macro. Rarely cast spells can go behind a
wheel; none may go nowhere. Before you
answer, check your layout against that list and name anything still unreachable,
and why. Forms the section has not recorded yet are unknown, not empty: say so and
ask them to shift into that form once.
