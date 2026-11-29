# Bags, the bank, alts and mail

Read before counting what the player has, or anything in or about the bags: selling,
sorting, swapping a bag, locking, destroying, mailing items to an alt.

**Counting: `WC.Alts.Count(itemID)`** (WowCompanion_Alts, account wide, since
2026-11-28) gives the total and rows {name, bags, bank, mail, total, faction, me}: each
character's bags (every change), bank (while open), inbox (while the mailbox is open;
mail one sends another through Blizzard's window counts on the receiver from the send
until their inbox shows it, once) and gold, as last seen on that character: one never
logged in since is unknown, never empty. `WC.Alts.List()` gives each character's gold
and when its bank and mail were seen; `WowCompanion_AltsText(itemID)` (nil: every
character) is the text to read through the strip. Never `C_Item.GetItemCount` alone,
which misses the mail: name what must come out of the bank, the mailbox or an alt
(2026-11-19; mail missed, 2026-11-28). **With the game out of reach** (the strip says
the companion or the game is not running), the same counts as of the last reload are
`WowCompanionAltsDB` in `WowCompanion_Alts.lua` in the saved variables folder ("Where
things are"): read them there, never answer with this character's bags alone
(2026-11-29). Item tooltips list the holders.

**Mailing items to an alt**: a press, `/run WCMailSend("First Last", {[itemID]=keep, ...})`
(MailSend.lua, at an open mailbox; the full name, Forever refuses a first name): each
press sends one mail of up to 12 whole stacks of those items, leaving at least `keep` of
each in the bags, counted on its way; `times` the mails it takes (stacks / 12, rounded
up). tools/plan.py counts across characters and makes each move a step: this
character's bags, then a step taking from its bank and its mailbox, then a mail step per
same-faction alt, then buys (2026-11-29).

**What is in the bags**: the export's `== bag contents ==` lists every item (stacks
summed, bag:slot, flags quest, spare bag, grey, soulbound) as of the last reload. Read
them live: `strip --send 'WowCompanion_Strip.Send(WowCompanion_BagText())'` within your
turn, or the detached reader with `WowCompanion_BagText()` as its text
(`WowCompanion_BagLines()` gives the lines as a table). Never say you cannot see the
bags.

**The window** is ours (Simple Controller: Bags, addon/SimpleController_Bags/, its frame
`SimpleControllerBags.frame`; its sections are our verdicts,
addon/WowCompanion_Bags/BagsEvaluate.lua), opened Blizzard's usual ways (the pad's bag
button, the bag keys, a vendor), in a fight too. Square uses (sells at a vendor), cross
picks up and puts down, triangle opens our item menu (bar, split, destroy, lock), circle
closes, the focus button goes to gameplay and back.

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
- Locking an item against sale on their word:
  `SimpleControllerBags.Lock.Toggle(bag, slot)` (Lock.lua: that one item, by its GUID;
  `.At(bag, slot)`; the player's own way is Lock in the item's triangle menu).
- Putting an item in a section on their word: `WC.BagsEval.Mark(itemID, 'sell')` (any
  section key; nil clears), kept in WowCompanionBagsDB.marks across reloads.
- Destroying: never from your code (refused). `SimpleControllerBags.ConfirmDestroy(bag,
  slot)` opens a confirmation whose Destroy button is the player's press.
- Modules hear BAGS_FULL.
