# Our own chords beside Blizzard's controller UI

Status (2026-11-23): its own addon, `addon/SimpleController_Bars` (the player: "probably the
most unique + useful thing we have made by a mile"; it should feel like a normal
addon). L1+L2 and R1+R2 cast in either order, on bars of their own beneath
Blizzard's, each switched on its page in Options > AddOns. L3 is no longer taken:
eight extra buttons (229-236) are entries in Blizzard's Keybindings screen, bound
to any key, L3 included. A full fight is still unmeasured. Next: the crossed chords
L1+R2 and R1+L2 (docs/PLAN.md).

## The panels' slots and firing

- **Storage is Blizzard's own page 2**, empty on this character: top 209-212, left
  213-220, right 221-228, bottom 229-236
  (`GetGamepadStorageSlotIndexFromPageAndPageUnitSlotID`). L1+L2 = 213-220, R1+R2 =
  221-228, the extra buttons 229-236: real action slots, which Blizzard's own bar editor can fill on
  page 2.
- **Firing:** while the friendly or hostile bar is shown, a secure child binds the
  eight keys to a router (`SetBindingClick`, non-priority). The router asks whether
  the trigger's bar is active: Blizzard raises the active bar to frame level 5
  (`ShowHighlight`), others sit at 4, and `GetFrameLevel` works in secure code.
  Chord: our slot. Otherwise: pass through to the targeting bar's own button.

## L1+L2 (the player wants it too, forms flyout gone)

`LeftClassAction` opens the flyout from its own `OnUpdate`, which runs only while
the button is shown. `RegisterStateDriver(button, 'visibility', 'hide')` removed
it (measured out of combat in Cat Form, 2026-11-20): no flyout in either order, L2's
bar and the menus' focus cycle as usual. Blizzard's `UpdateVisibility` can show it
again on `LEARNED_SPELL_IN_SKILL_LINE` and `SPELL_FLYOUT_UPDATE`, and the driver
only acts when its value changes: unmeasured. Forms live on our wheel, on an extra button bound to L3.

Measured with the flyout hidden: the friendly bar is shown whenever L1 is held,
alone or with L2, in either order, so it can tell L2 from L1+L2. `IsShiftKeyDown`
and `IsControlKeyDown` stayed false throughout, and `GetBindingAction` was empty in
gameplay, so neither shows where a face press goes. The slot test answered it
(Cat Form, out of combat): a macro on the L2 page (slot 188) fires for L2 and
L1+L2 in either order, its secure button reads `friendly:IsShown()` correctly, and
the same up-click on the hostile bar's cross stops L1's release from targeting.
A chord released with no face press still tab-targets (L1 here, R1 by the same
code), since only the face press's click consumes the modifier. **The player
prefers it that way** (2026-11-20).

## What the player wants

R1+R2 as a chord like Blizzard's L1+L2 (the druid's forms flyout), without losing
Blizzard's menu cursor or focus cycle. Rejected so far: Alt as a substitute was
offered and they asked for native first. Losing the menu cursor is "awful".

## Established from Blizzard's source (build 1.60.1)

- L1+L2 / R1+R2 are `LeftClassAction` / `RightClassAction`
  (`Blizzard_GamepadActionBars/ClassActionFlyout.lua`, `MainActionBarFrame.xml`).
  An `OnUpdate` polls `IsKeyDown` on both, then `TriggerSecureClick`, then
  `GamepadTargetLogic:ConsumeModifier()` and `GamepadMode.ResetModifiers()`.
- Which class gets which is a file-local table (`Camelot/ClassSpellFlyout.lua`):
  druid and paladin left; warrior right; hunter and warlock both (pets). On the
  druid `RightClassAction` is hidden (read live). Enabling it means writing to
  Blizzard's frame: taint, never.
- Live CVars: `GamePadEmulateShift` PADLTRIGGER, `GamePadEmulateCtrl` PADLSHOULDER,
  `GamePadEmulateAlt` none, `GamePadEnable` 1.
- The restricted environment has no `IsKeyDown`, only the modifier checks.
- R1 is the hostile targeting modifier. Releasing it tab-targets
  (`GamepadTabHostileTargetAction` 1) unless the modifier was consumed: by a target
  change, a hostile-bar button's click, or Blizzard's chord, which calls
  `ConsumeModifier` and `ResetModifiers` as it fires. **A spell cast alone does
  not** (`OnAbilityUsed` never consumes), and calling it from our code would taint.
  Measured: R1's release after a chord changes target.
- Untested way to consume from a macro: `/click
  GamepadMainActionBarFramePageUnitHostileTargetingActionBarActionButton8
  LeftButton`, the hostile bar's cross (`TargetLastEnemy`, built by
  `Shared.SetButtonHandler`). `/click` defaults to an **up** click; its OnClick
  consumes first and acts only on down. It is never disabled, target or not.
- `GAMEPADRIGHTMOD` (R2) drives the bar switch through its binding's up/down
  (`OnCrossBarModifierChanged`). Taking R2 with a binding of ours stops the R2 and
  L2+R2 bars switching unless we replace them.

## The layers (the idea to test)

- Gameplay: `Blizzard_Gamepad/Bindings.xml`, context `GamepadModeInGameCore`
  (triggers, shoulders, radial, focus).
- Blizzard's binding sets: `SetOverrideBinding*(UIParent, true, ...)`, **priority**
  overrides, pushed while a menu has focus (`InputBindingStack/`). The core set
  binds the same way, so keys in it may already be priority overrides in gameplay:
  **a non-priority override of ours is expected to work on triggers and shoulders,
  not necessarily on the d-pad and face buttons.**
- Expected: a non-priority override of ours beats the context binding in gameplay
  and loses to the menu stack.

## The test (passed on R1, 2026-11-20)

A plain button of ours with a non-priority `SetOverrideBindingClick` on
`PADRSHOULDER`. In gameplay our click fired; with the bags focused the menu
switched as usual and ours did not fire. **Gameplay and menus are separate
layers for a shoulder key.** Not yet measured: triggers, d-pad and face buttons.

## Either order, read at the face press (measured in Cat Form, 2026-11-20)

The chord need not be detected when R1 and R2 go down, only when a face or d-pad
button fires. With gameplay focused, R1 then R2 and R2 then R1 end in the same
state: the R2 page active (`...StanceBar`) and
`GamepadMainActionBarFramePageUnitHostileTargetingActionBar` shown (and
protected, so a secure snippet can read it). R1 alone: hostile bar active. So a
slot on the R2 page fires for R2 and R1+R2 alike, and its secure button tells
them apart with `hostile:IsShown()`, measured in both press orders out of combat.
With a menu focused the hostile bar stays hidden. Not yet measured: outside a
form, the read in a fight, R1's release after a chord, the release-only click
above. The order rule is the player's (2026-11-20): an order constraint is never
acceptable.

## If this route fails

- **Big:** our own combat layer (bars and chords) with Blizzard's menus kept. A
  secure button bound to a trigger tracks the hold and binds the rest during it
  (ByteTerrace's GamePadActionBars does this; 2024, no stars, no Forever claim, not
  for install).
- **Untested:** our own button from `GamepadClassActionButtonTemplate`. Expected to
  fail or spread taint.

## Outside

Blizzard's dev notes (Sept 24: the class flyouts; Nov 3: gamepad beta, settings
through Edit Mode and Options, better addon compatibility) say nothing about
configurable chords. Players ask in the feedback threads with no staff reply.
ConsolePort is the community's answer and replaces Blizzard's controller UI.
Two guides quote "gamepad UI bindings are now static"; not found in the notes read.

## Which chords the game lets us tell apart (measured 2026-11-23, Cat Form, out of combat)

A probe logged the shoulders and triggers held, the targeting bars shown and the
bars' frame levels (5 = lit). Six chords are distinct, in either order:

| Held | Shown | Lit |
|---|---|---|
| L1+L2 | friendly targeting bar | leftBar |
| L1+R2 | friendly | stanceBar (rightBar out of form) |
| L1+L2+R2 | friendly | bottomBar |
| R1+R2 | hostile | stanceBar / rightBar |
| R1+L2 | hostile | leftBar |
| R1+L2+R2 | hostile | bottomBar |

Both shoulders held hides both targeting bars, so L1+R1 reads as nothing held and
L1+R1 with triggers as the triggers alone: no chord with both shoulders can be
told apart. Once both were down, letting one go did not bring its bar back until
it was pressed again. Six bars and the eight extra buttons need 56 slots: pages
2-3 hold exactly 56 (237-264 partly used on this character), the keyboard bars'
13-72 and 145-180 hold 96, all empty here.

Blizzard's class buttons: L1+L2 opens LeftClassAction (Druid forms, Paladin
auras, a pet's commands), R1+R2 opens RightClassAction (Warrior stances, a pet's
spells) (Blizzard_GamepadActionBars/Camelot/ClassSpellFlyout.lua,
PetActionFlyout.lua, PetSpellFlyout.lua). Each chord side hides its own.
