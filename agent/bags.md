# Bags, the bank, alts and mail

Read before counting what the player has, or anything in or about the bags: selling,
sorting, swapping a bag, locking, destroying, mailing items to an alt.

When checking several current-character items or quest states, batch
`WC.LiveValue.Holdings(id)` and `{WC.QuestState(id)}` in one `game_read` Lua array.
Use `game_read` with `mode:"bags"` for live contents, free space, copper, bank and mailbox
coverage and recorded characters. The bag lines include stack totals, slots and item flags.
Pass `item` as an ID for counts by location and character, including recorded mail and bank
when available. A name filters known items. Check an ID before claiming absence on an alt.
Distinguish worn gear from bags. Name what must come out of the bank or mailbox.
An unavailable read is unknown. Give the age of recorded evidence.

**Our verdicts** (addon/WowCompanion_Bags/BagsEvaluate.lua) say what each item is for;
the bag window showing them as sections is an integration.

- Linking an item with `game_read` in `lua` mode takes `C_Container.GetContainerItemLink(bag, slot)` (find it by name in
  the bags), then a `send` step with the slash line; for a whisper resolve the name
  first.
- Sorting, only on their word, never on your own: a `lua` step calling
  `C_Container.SortBags()` (not protected; out of combat).
- Swapping in a bigger bag: `WCSwapBag(what, into, dry)` (BagSwap.lua) empties the bag
  it replaces into the other bags, equips the new one, and puts the old one where it
  was; it says when there is not room. `what` a name or item ID (nil: the biggest
  spare), `into` bag slot 1-4 (nil: an empty slot, else the smallest), `dry` true only
  says what it would do. Give it as a panel action (`/run WCSwapBag('Name')`); out of combat.
- Putting an item in a section on their word: `WC.BagsEval.Mark(itemID, 'sell')` (any
  section key; nil clears), kept in WowCompanionBagsDB.marks across reloads.
- Destroying: never from your code (refused).
- Modules hear BAGS_FULL.
