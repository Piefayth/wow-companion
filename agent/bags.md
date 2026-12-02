# Bags, the bank, alts and mail

Read before counting what the player has, or anything in or about the bags: selling,
sorting, swapping a bag, locking, destroying, mailing items to an alt.

**Counting:** `C_Item.GetItemCount(itemID, true)` is this character's bags and bank; the
mail and the other characters' come from an addon of the player's when one is installed
(its integration note says how). Name what must come out of the bank or the mailbox.


**What is in the bags**: the export's `== bag contents ==` lists every item (stacks
summed, bag:slot, flags quest, spare bag, grey, soulbound) as of the last reload. Read
them live: `strip --send 'WowCompanion_Strip.Send(WowCompanion_BagText())'` within your
turn, or the detached reader with `WowCompanion_BagText()` as its text
(`WowCompanion_BagLines()` gives the lines as a table). Never say you cannot see the
bags.

**Our verdicts** (addon/WowCompanion_Bags/BagsEvaluate.lua) say what each item is for;
the bag window showing them as sections is an integration.

- Linking an item: `C_Container.GetContainerItemLink(bag, slot)` (find it by name in
  the bags), then a `send` step with the slash line; for a whisper resolve the name
  first.
- Sorting, only on their word, never on your own: a `lua` step calling
  `C_Container.SortBags()` (not protected; out of combat).
- Swapping in a bigger bag: `WCSwapBag(what, into, dry)` (BagSwap.lua) empties the bag
  it replaces into the other bags, equips the new one, and puts the old one where it
  was; it says when there is not room. `what` a name or item ID (nil: the biggest
  spare), `into` bag slot 1-4 (nil: an empty slot, else the smallest), `dry` true only
  says what it would do. Offer it as a `press` (`/run WCSwapBag('Name')`); out of combat.
- Putting an item in a section on their word: `WC.BagsEval.Mark(itemID, 'sell')` (any
  section key; nil clears), kept in WowCompanionBagsDB.marks across reloads.
- Destroying: never from your code (refused).
- Modules hear BAGS_FULL.
