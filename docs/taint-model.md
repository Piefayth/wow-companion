# The taint model: what our addons can and cannot do

What the game enforces, as measured in this build (Forever 1.60.1, retail 11.x with
12.0's secret values) with taint.log and the taint audit (`python -I tools/guard.py tools/taint_audit.py`),
and what other addons' source shows. **M** = measured here; **S** = read in Blizzard's or
another addon's source; **R** = reported (wiki, another addon's notes), not measured here.
`docs/game-code-rules.md` is the short form; this is why they hold.

## The mechanism

1. **Every value remembers who wrote it.** A table field, global or upvalue written by
   addon code is "insecure"; one written by Blizzard's code is secure. (S, wiki)
2. **Reading an insecure value taints the rest of that execution**: everything the
   running code calls and writes after the read is ours too. (S)
3. **A tainted execution writes tainted values**, so the taint spreads into whatever
   Blizzard table it touches next, and **lasts until a reload**. Nothing clears it:
   removing or overwriting an entry from our code is itself an insecure write. (M: the
   peers' clean-up of Blizzard's button lists left the taint in place, 2026-11-24)
4. **What fails is a protected action in a tainted execution**, mostly in a fight:
   `SetPoint`/`SetSize`/`Show` on protected frames, `UseAction`, `SetBindingClick`,
   `SetPreferredGamepadInteractTarget`; and in 12.0 any use of a **secret value** (a
   fight's cooldowns, health, auras) beyond passing it along. Out of a fight most of
   it works, which is why taint shows up late: the write happens in town, the refusal
   in the next fight. (M)
5. **Order matters, not amount.** Blizzard walks its shared lists with plain `pairs`,
   whose order changes with every reload. One entry of ours anywhere in such a list
   taints every Blizzard entry walked after it. A clean session is a lucky order,
   not a clean build. (M: a whole dungeon with none, then R2 refused in the next
   session with the same code, 2026-11-24)

## What is safe

| Thing | Verdict | How we know |
|---|---|---|
| Frames of our own, our own tables and fields | safe | M |
| Agent Lua enqueuing a look via `WC.Market.Search`, Market's queue sending on its own turn | Three full commodity answers, throttle ready after each and no related entries in taint.log. A closed house refused the look without sending. | M (2026-12-16, docs/trials/market-search.md) |
| Art on Blizzard's textures and font strings (`SetTexture`, `SetAtlas`, `SetText`) | safe: art is C-side, not a Lua value | M (the pointer, wheel icons and counts, audit clean) |
| `hooksecurefunc` and `HookScript` post-hooks on Blizzard's Lua functions and frames | safe: the original runs first and stays secure | M, S |
| `EventRegistry:RegisterCallback`, `CallbackRegistry` callbacks (`secureexecuterange`) | safe: each callback runs on its own | S |
| Hiding a Blizzard frame by an alpha animation of ours aimed at it | safe | M (bags), S (ConsolePort's UIFade) |
| Secure snippets (`SecureHandler*` attributes): bindings, show/hide, state drivers | safe, and allowed in a fight | M |
| A protected window of ours on `GamepadBaseDialogTemplate`, shown by a state driver in a fight | the controller focuses, walks and presses it mid-fight: the template's OnShow calls `FrameShown` from a secure show | M (FocusTrial, 2026-11-26) |
| Secure code timing a press in a fight: the state driver sets a changed attribute back every 0.2 s, running our `_onattributechanged`; a window's `SetBindingClick`/`ClearBindings` in secure OnShow/OnHide wraps | taps (under 0.2 s) told from holds; L1/R1 bound and freed mid-fight | M (TapTrial, 2026-11-26) |
| Keys following the cursor in a fight: protected buttons' OnEnter/OnLeave wrapped, the protected window as header binding with `control:SetBindingClick` | cross (secure macrotext), L1, R1, circle arrived mid-fight; a handle to an unprotected button is refused silently; `EnableMouse(false)` or `SetHitRectInsets(1,1,1,1)` prevents `FocusEnter` from firing `OnEnter` | M (TapTrial 2026-11-27; CombatProbe 1B 2026-12-10) |
| A `SecureHandlerShowHideTemplate` child (`WCWindowState`) parented to our own `ButtonFrameTemplate` window's `FrameGlow` after `Style.NoPortrait` | `FrameGlow` and `NineSlice` become protected (`IsProtected() == true, false`) while `issecurevariable(w, "FrameGlow")` and `issecurevariable(w, "isFocused")` remain secure; `StartFocus`/`EndFocus` showed and hid `FrameGlow` 14/14 times in combat across focus toggle, L2/R2, world click, Alt-Z, and Minus close with 0 blocked actions and taint audit adding only `SmartNavigation.hookedButtons` | M (CombatProbe 1A, 2026-12-10) |
| The controller's circle on our window in a fight: `AttemptClose` clicks `activeFrame.CloseButton`, a Lua field of ours | the click runs as ours, its secure hide refused, "Interface action failed"; bind circle to the close button instead | M (TapTrial, 2026-11-27) |
| A shown frame of ours anchored (`SetPoint`) to the target's nameplate (`C_NamePlate.GetNamePlateForUnit('target', false)`), in and out of fights, open world and a dungeon (Map, Combat restrictions) | safe: anchored every time, nothing blocked, `SetPreferredGamepadInteractTarget` clean in taint.log, interact worked. Forbidden plates (not returned) are skipped. Measuring the frame (`GetCenter`) in a fight is refused. From a module (ForceTaint_Strong); no boss (Encounter) yet | M (PlateProbe, 2026-11-29) |
| Buttons on the base `ActionButtonTemplate` (ours, `Buttons.lua`) | safe: it joins no Blizzard list | S (BaseActionButtonMixin_OnLoad), M (audit) |
| `PlaceAction` / `PickupAction` from our editor, out of a fight | safe: the slot event dispatches after the call | M |
| Cooldowns on our buttons from `C_ActionBar.GetActionCooldownDuration` / `GetActionChargeDuration` into `SetCooldownFromDurationObject` | safe with secrets: the one cooldown call tainted code may feed them | M (a dungeon, 2026-11-24: no Lua error, nothing refused), R (12.0.1 notes) |
| `FontString:SetText` with a secret value | safe | R (BetterBags' mocks) |
| An entry in `UIPanelWindows` for our own window | safe: Blizzard reads it only for that window; nothing walks the table | S (no `pairs(UIPanelWindows)` in the source) |
| Settings rows of ours in `SettingsPanel` | unavoidable: every addon with settings is in its list (walked by `GetSetting`); harmless while nothing of ours runs during its layout | M (audit), game-code-rules.md's Settings rule |
| `GamepadMode.FrameControlsManager:FrameHidden` | wrapped for insecure callers, but not always clean (see below) | M |

## What is not

| Thing | Why | How we know |
|---|---|---|
| A frame from `ActionBarButtonTemplate` or anything inheriting it (`GamepadActionBarButtonTemplate`, `GamepadActionBarTemplate`) | its OnLoad registers it in `ActionBarButtonEventsFrame.frames`, `ActionBarActionEventsFrame.frames` and the range, usable and update lists, all walked with `pairs`; its fields (`isCastingAnimFillingFromRight`, ActionBarButton.lua:604, read at :357) then taint every button after it | M (R2 refused, 2026-11-24), S |
| Removing our entries from those lists | an insecure write itself; only ConsolePort's rehash trick (`CPAPI.Purge`) gets a table's keys secure again | M, S |
| Any Lua field, script or function written on a Blizzard frame | the next Blizzard code to read it runs as ours | M (the focus switch refused, 2026-11-10) |
| `EditMacro` / `SetMacroSpell` at runtime | Blizzard's bars update inside the call, so they run as ours | M (wheel macros, 2026-11-24) |
| A line in Blizzard's chat frame (`print`, `AddMessage`) | the line belongs to the addon; while it is among the visible lines, the focus switch on opening chat in a fight with the controller UI runs tainted. Any addon's line, whenever written; the player's other addons print there too, so ours are allowed, through `WC.Problem` alone | M (2026-11-24) |
| Opening Blizzard's windows from our code, firing the panel manager's events, `ShowUIPanel` from a secure snippet's `CallMethod` | the panel manager's focus code runs as ours | M (the bags, 2026-11-10) |
| `useCustomNavigation` / `FocusGamepad` on our frames, a `CloseButton` field the manager clicks | the manager reads them while switching focus | M; S (BetterBags) |
| A shown predicate on a row of Blizzard's Settings list (even of Blizzard's functions) | its rows for the controller are marked tainted | M (2026-11-24); a dropdown's options function measured clean (2026-11-26) |
| `FrameHidden` on the spellbook from our editor | ran its binding update into `SetPreferredGamepadInteractTarget` tainted | M (2026-11-24) |
| `CloseAllBags` from our code | tainted the next focus switch | M |
| A Lua error raised in addon code while Blizzard's error window is on (`scriptErrors` 1) | the error handler runs in the erring execution, shows `ScriptErrorsFrame`, and its OnShow calls `FrameShown` as ours: the focus manager's `focusedFrame` turned ours (Blizzard_ScriptErrorsFrame.lua:78, from a Perf.lua span) | M (FocusWatch, 2026-11-28), S. Not by itself: an error from a timer, window on or off, left both states clean (TaintWatch's test, 2026-11-29); the 11-28 one came from inside an event handler, untested |
| Each alone, out of a fight, then the player's use (character sheet, chat box, bags, the Companion window, an NPC's interact icon): a line in Blizzard's chat frame, a Lua field on `CharacterFrame`, `CloseAllBags()`, `ShowUIPanel(CharacterFrame)` from addon code, our windows used normally | neither the focus manager nor the binding stack held a value of ours, and nothing was refused. Execution taint (a Blizzard update run as ours, nothing stored) is not caught this way | M (TaintWatch's test, 2026-11-29) |
| Blizzard's `ActionButton_ApplyCooldown` / `SetCooldown` with a fight's values from our code | refuses secrets from tainted callers since 12.0.1 | R (12.0.1 notes), S (LAB) |
| A frame created late (after load) that Blizzard tracks | can enter its lists tainted | R (BetterBags) |
| Module code (agent `module` steps) for a window the controller manages | modules run `ForceTaint_Strong` | M |
| Module log writes to the read-only `WowCompanionAgentDB` during `HideUIPanel` and binding updates | The errors left eight `SetPreferredGamepadInteractTarget` actions blocked under `ForceTaint_Strong`. | M (2026-12-16) |
| A browse sent directly from agent Lua | No answer. The house throttle stayed busy until client exit. | M (2026-12-05) |
| `hooksecurefunc` on a function of the game's API (`C_AuctionHouse.*`) | an addon's call then goes through the hook's wrapper: `StartCommoditiesPurchase` was blocked (`ADDON_ACTION_BLOCKED`, `UNKNOWN()`), and the server answered `ConfirmCommoditiesPurchase` with "internal auction error" (error 10) for days while Blizzard's own window still bought; read the game's events instead (`wc-dev luarules`: api-hook) | M (2026-11-25) |
| `PickupAction` (and so any editor of ours) in a fight | refused to an addon, though out of a fight it is free | M (2026-11-24) |
| A spellbook, item or equipment-set pickup in a fight (`C_SpellBook.PickupSpellBookItem`...) | refused to an addon | M (2026-11-24) |
| Binding a key Blizzard's gamepad UI also binds, by a binding set once | its binding stack sets its keys again at every change (a screen, a mode, a trigger) and the last set wins; set ours again whenever it is not ours, which only works out of a fight | M (2026-11-24) |
| A protected frame of ours inside Blizzard's chat frame (a rider on its footer's legend, to know the box is open in a fight) | protection spreads to a protected frame's parents and to the frames it anchors to, theirs too (scratch frames: the legend's anchor target turned protected), and a protected frame cannot anchor to a texture; the chat frame's own layout then failed, "Cannot anchor protected frames to regions" (FloatingChatFrame.lua:1161) | M (2026-11-28) |
| Taking controller focus off a Blizzard window (the spellbook) so the stick walks | only a focused frame with `useCustomNavigation` turns navigation off, and that flag on ours taints the switch; swallowing every stick event does not stop navigation | M (2026-11-24) |

## Still open

- **Our slash command in `SlashCmdList`** (`/wc`): every addon's lives there, and Blizzard walks
  the table as it builds its command hash (S: ChatFrameUtil.lua `ImportListToHash`). Whether that
  walk then runs as ours, and what it could reach, is unmeasured; the simulators list the entry
  (crates/wowsim-core/tests/taint_known.txt) only so a new write stands out.

- **File-local caches in Blizzard's gamepad mixins** (`castingAnimData`,
  ActionBarButton.lua:134 and :204; `SpellInfoCache`, :644) are invisible to the audit,
  which walks only what globals reach. Our buttons no longer touch that code.

## How to tell

- **The audit** (`python -I tools/guard.py tools/taint_audit.py`): walks every table Blizzard's secure
  globals reach and lists each value an addon wrote, by addon and holding table. Run it
  before and after a change, without a reload between: a new line is a new leak.
  It sees string and number keys (`issecurevariable`); a table keyed by frame is
  credited to the writer of the frame's own fields.
- **taint.log** (`taintLog` 1, flushed only at a reload or logout): what was blocked and
  the first insecure read behind it. The addon named is the last writer of the value
  read, not always the one that started it.
- **Lua errors live**: `ScriptErrorsFrame.errorData` through the strip (General.log is
  buffered too).

## What others do

- **LibActionButton** (Bartender4, ElvUI, ConsolePort): our approach. The base template
  plus `SecureActionButtonTemplate`, its own registry and events, its own cooldowns
  (duration objects), range, usable, flyouts and glow. The cost: every Blizzard button
  behaviour is its own code to keep up with. Supports Forever. (S)
- **ConsolePort**: LAB buttons, and **hides Forever's gamepad bar** outright, purging
  Blizzard's buttons from the lists; places actions freely because no live Blizzard
  button watches the slots. (S)
- **Dominos**: reuses and creates `ActionBarButtonTemplate` buttons, accepting the lists;
  since 11.5.2 **disables itself under the Gamepad UI**. (S)
- **Masque**: skins only, by post-hooks and `_MSQ_*` fields Blizzard never reads. (S)
- **BetterBags**: its own rules (no `BankPanel` shown from code, `PickupContainerItem`,
  every button made at load, no `CloseButton` the manager clicks). (S)
- **TaintLess**: obsolete for current builds; nothing in it covered action bars. (R)

The Simple Controller suite's niche is to keep Blizzard's gamepad bars and
editor and add beside them, so the ConsolePort route (hide Blizzard's bars) is not ours;
the LAB route (own buttons) is, with every touch of Blizzard's frames kept to art,
post-hooks and secure snippets.
