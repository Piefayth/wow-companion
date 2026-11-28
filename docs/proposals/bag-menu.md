# The bag item menu, ours

Triangle on a bag item opens a menu of ours in place of Blizzard's, out of a
fight. In a fight Blizzard's opens as now. Proposed 2026-11-27; built the same day
(`Menu.lua`, `Destroy.lua`) after the trial below passed.

## Why replace, not add

Adding fails (docs/api-useful.md): an entry of ours is a value in Blizzard's
menu list, which its menu code reads outside any securecall, so the menu's
`Show` runs as ours and the focus manager refuses `SetActiveFrame`. Cross and
circle die. A menu that is wholly ours never puts anything in theirs.

## What Blizzard's menu holds

Read from the source (Mainline `ContainerFrame.lua` 3517-3530, which Forever
loads; build 70888 of the source, 71139 running). It is the bags' footer
binding on `GAMEPAD_FACE_TOP`, shown when the cursor is on an item, nothing is
held, no vendor is open and repair mode is off. It has five entries:

| Entry | Shown when | Blizzard does | Ours |
|---|---|---|---|
| Feed to pet | hunter; Feed Pet usable; the pet eats it | `PickupContainerItem`, `DropItemOnUnit("pet")`, `ClearCursor` | the same calls (all `change` tier, out of a fight) |
| Bind to action bar | usable item | opens `GamepadActionBarEditFrame` from its code | picks the item up and opens our editor, which already places a held item; opening theirs from our code is not allowed |
| Destroy | always | `C_Item.ConfirmDeleteItem` (restricted) | our destroy confirmation: its Destroy press is the hardware event `DeleteCursorItem` needs |
| Share in chat | it has a link | `ChatFrameUtil.InsertLink`, else opens chat | we never open chat: the link waits for the next chat box opened (see Open questions) |
| Split stack | count > 1 | opens `StackSplitFrame`, the split left on the cursor | our own amount row (left/right step it); cross splits into the first empty slot; not offered with no empty slot |

Use, Equip, Open, Read and Sell are not in the menu. They are the footer's
square (and cross picks up), which stay Blizzard's. **So no entry needs a
secure button.** Everything in our menu is plain Lua, out of a fight.

Plus ours: **Lock / Unlock** moves here from R3, and R3 goes back to Ping (one
place for it; R3 was there only because the menu could not take it). Other
addons add entries with `SimpleControllerBags.MenuEntry{ label, when(bag, slot),
run(bag, slot) }`, like `Sections`.

## How it works

- **Triangle.** While the cursor is on a bag item, out of a fight, triangle is
  bound to a button of ours, as R3 is now (`Lock.lua`: followed through the
  bags' `Mark`). Blizzard's binding stack binds `PAD4` too (priority, owner
  `UIParent`) and sets its keys again at each footer refresh. So ours is set
  again whenever `GetBindingAction("PAD4", true)` is not ours, as the editor
  does.
- **The menu takes the pad without the focus manager.** A plain frame takes
  the pad's buttons while it is open (the keyboard's catcher; measured: a frame
  of ours taking the buttons gets them first, 2026-11-24). D-pad up and down
  walk the entries, cross presses, circle closes. The bags keep the focus and
  the pointer stays on the item. No `MarkFocusable`, `FrameHidden` or panel
  calls, so nothing of the manager runs as ours.
- **Looks.** It looks like Blizzard's menu, by the item, with the item's
  highlight held as theirs does.
- **In a fight.** Our triangle binding is cleared as the fight begins (still
  allowed then) and Blizzard's menu answers. A menu of ours open then closes.

## Removed with it

- R3's lock binding and its legend prompt (`Lock.lua`), and its notes in
  CLAUDE.md and the .toc.
- Lock.lua's note on the triangle menu.
- The destroy confirmation moves from WowCompanion's `Style.lua` into the
  suite (Bags is standalone), and WowCompanion uses that one.

## Measure first (a trial, before building)

1. Does our triangle binding win over the footer's, and stay ours as the cursor
   moves? (`GetBindingAction("PAD4", true)` on each `Mark`, a taint.log run.)
2. Does the catcher frame get triangle's neighbours (d-pad, cross, circle)
   before the bags' own bindings, as it did before Blizzard's editor?
3. Blizzard's legend still says triangle's label. Does it still show while the
   footer's binding is overridden, and is it right?

## Open questions

- Share in chat: the waiting line is Link's (WowCompanion), and Bags stands
  alone. The suite's keyboard has a Links row, which could take it.
- Whether a split should stay on the cursor, as Blizzard's does. Here it goes
  straight into a slot, since holding an item on a controller is a step more.
