# SimpleController_Bags

Simple Controller: Bags, the controller bags. Ours, standalone; WowCompanion_Bags gives
it our verdicts as its sections (addon/WowCompanion_Bags/BagsEvaluate.lua).

**The window** (addon/SimpleController_Bags/, its frame `SimpleControllerBags.Frame()`)
opens Blizzard's usual ways (the pad's bag button, the bag keys, a vendor), in a fight
too. Square uses (sells at a vendor), cross picks up and puts down, triangle opens its
item menu (bar, split, destroy, lock), circle closes, the focus button goes to gameplay
and back.

- Locking an item against sale on their word:
  `SimpleControllerBags.Lock.Toggle(bag, slot)` (Lock.lua: that one item, by its GUID;
  `.ByGUID(bag, slot)` reads that choice). `.At(bag, slot)` also protects gear set
  members. Neither is sold or posted by our verdicts.
- Destroying: never from your code (refused). `SimpleControllerBags.ConfirmDestroy(bag,
  slot)` opens a confirmation whose Destroy button is the player's press, in a fight too
  (since 2026-11-30: its keys come from a pad catcher, not override bindings).
