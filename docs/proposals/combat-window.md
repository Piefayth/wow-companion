# Combat Companion Window: Single-Owner Architecture

Proposal, 2026-12-10. Design only — to be reviewed before changing code.

## 1. Why four review rounds kept finding new transition races

Four audits of the prototype (`report-combat.md` through `report-combat4.md`) each surfaced a new race at a transition boundary. Every failure came from the same enabling structure: **split ownership across two parallel worlds**, bridged by event-order assumptions.

1. **Two binding worlds and multiple owners.** Out of combat, insecure Lua installed overrides on up to four frames (`WCRowKeys`, `WCWindowKeys`, `WCJobsKeys`, `WCConvMenuKeys`, later merged into `WCOverrideKeys`). In combat, a second owner (`WowCompanionLog`) installed eleven different bindings via `SecureHandlerStateTemplate`. Every transition between the two worlds raced:
   - `PLAYER_REGEN_DISABLED` arriving already locked skipped insecure cleanup, leaving gameplay bindings intercepted even after closing the window (rounds 1, 2, 3).
   - On fight exit, `PLAYER_REGEN_ENABLED` ran before `SecureStateDriverManager_OnUpdate` evaluated `[combat] combat; free`, so the secure `"free"` transition erased the open drawer's restored bindings (round 4).
2. **Multiple SmartNavigation stops inside one window.** Settings made each row a Blizzard focus stop (`WC.RowStop`), Chat defaulted to `w.Tabs[1]`, and Compendium/Errands/Counter used a shared stop. Crossing combat entry from Settings or pressing R1 from Chat required wrapped `SmartNavigation:SetTargetButtonForFrame` (refused under Combat restriction), leaving `SmartNavigation.currentButton` on a hidden Settings row or stuck on Chat's tab (rounds 1, 4).
3. **External mode heuristics bolted onto Blizzard frames.** Parenting a `SecureHandlerShowHideTemplate` child to `GamepadMainActionBarFrame` broke when Blizzard's `ActionBarEditFrame` hid/restored that bar in gamepad mode (round 3); moving it to `GamepadReticle` propagated protection to a Blizzard frame (`docs/taint-model.md:77`) and let an inherited `UIParent:Hide()` forcibly hide `FrameGlow` and drop all eleven bindings (round 4).
4. **Polling instead of transition-driven cleanup.** Cancelling held presses/repeats in `OnUpdate` left a one-frame window where focus could leave and return before cancellation ran, letting an interrupted **Remove errand** hold complete (round 3).
5. **Split mouse, menu, drag, and construction paths.** One of six `MenuUtil.CreateContextMenu` sites (`BookMap.MP.click`) was missed; late lockdown cleared drag/resize flags without stopping the drag; late `AddTab` still passed a parent to `CreateFrame` after build (rounds 1, 2, 4).

Patching each race individually leaves the two-world boundary intact. Re-deriving around **one owner, one cursor stop, and one binding set** eliminates the boundary itself.

---

## 2. Measured mechanisms this design relies on

Every mechanism below is measured in this build (Forever 1.60.1 / `camelot`):

- **Protected window on `GamepadBaseDialogTemplate` (`docs/taint-model.md:41`, `docs/game-code-rules.md:86-96`):** `WowCompanionLog` (`ButtonFrameTemplate, GamepadBaseDialogTemplate, SecureHandlerStateTemplate`) is shown/hidden in combat by `WCTalkKey` (secure tap via state-driver 0.2 s clock) and focused natively by Blizzard's `FrameControlsManager` (`GamepadBaseDialog_OnShow` -> `FrameShown` -> `StartFocus` -> `w.FrameGlow:Show()`).
- **Secure `OnShow`/`OnHide` and `SetBindingClick`/`ClearBindings` (`docs/history.md:886-900`, `docs/taint-model.md:40-43`):** A restricted snippet on a protected frame can call `owner:SetBindingClick(true, key, btn)` and `owner:ClearBindings()` during combat lockdown, including in a wrapped `OnHide`.
- **`SecureStateDriver` (`docs/game-code-rules.md:91-92`, `SecureStateDriver.lua:98,119`):** `RegisterStateDriver(frame, "visibility", "[combat] show; hide")` automatically shows/hides a protected frame; `RegisterStateDriver(frame, "combat", "[combat] 1; 0")` invokes `_onstate-combat` on state transitions (evaluated on update after regen).
- **`SecureActionButtonTemplate` with `useOnKeyDown = false` (`docs/game-code-rules.md:42-56`):** Registered for `"AnyDown", "AnyUp"` with `type = "macro"`. Out of combat, `PreClick` can arm `macrotext` on the release edge (supporting both taps and holds) and `PostClick` clears it.
- **`ADDON_RESTRICTION_STATE_CHANGED (Combat, Activating)` (`docs/game-code-rules.md:83-85`):** Fires before combat lockdown is enforced; `PLAYER_REGEN_DISABLED` may arrive already locked; `PLAYER_REGEN_ENABLED` ends lockdown; `Combat, Inactive` lifts the Combat restriction.
- **Parentless post-build frames (`docs/game-code-rules.md:152-158`, `docs/history.md:945-957`):** `WC.ChildFrame` creates frames with `parent = nil`, then calls `SetParent`, avoiding `SmartNavigation`'s `CreateFrame` hook (`UpdateParent`).
- **No Blizzard frame as a parent or signal (`docs/taint-model.md:60,77`):** Protection propagates to parent frames and anchor targets; our secure frames live strictly under our own protected window or `UIParent`.
- **Single combat state & shared `WC.AfterCombat` queue (`Engine.lua`):** `WC.InCombat()` flips `true` at `Activating` or `PLAYER_REGEN_DISABLED` (or `InCombatLockdown()` at load) and `false` at `PLAYER_REGEN_ENABLED` / `Inactive`. `PLAYER_REGEN_ENABLED` flips `inCombat = false` and drains `WC.AfterCombat` **before** broadcasting `COMBAT_CHANGED(false)`.

---

## 3. Core design: one owner, one stop, one binding set

### 3.1 Single binding owner and single 11-key table

There is **no out-of-combat vs in-combat binding split** and **no secondary override owner** (`WCOverrideKeys`, `WCRowKeys` inside Companion, `WCJobsKeys` overrides, `WCConvMenuKeys`, `WCWindowKeys` overrides all go away).

**`w` (`WowCompanionLog`) is the sole override-binding owner for the entire Companion window in BOTH free play and combat.**

Whenever the window holds controller focus, `w` binds the exact same 11 fixed keys — never swapped on combat entry, never swapped on combat exit, never swapped on drawer open/close, never swapped on tab switch:

| Key | Bound button | Template & click edges |
|---|---|---|
| `PADDUP` | `WCWinUp` | Plain `Button`, `AnyDown`, `AnyUp` |
| `PADDDOWN` | `WCWinDown` | Plain `Button`, `AnyDown`, `AnyUp` |
| `PADDLEFT` | `WCWinLeft` | Plain `Button`, `AnyDown`, `AnyUp` |
| `PADDRIGHT` | `WCWinRight` | Plain `Button`, `AnyDown`, `AnyUp` |
| `PADLSHOULDER` | `WCWinTabPrev` | Plain `Button`, `AnyDown`, `AnyUp` |
| `CTRL-PADLSHOULDER` | `WCWinTabPrev` | Plain `Button`, `AnyDown`, `AnyUp` |
| `PADRSHOULDER` | `WCWinTabNext` | Plain `Button`, `AnyDown`, `AnyUp` |
| `PAD1` | `WCWinCross` | `SecureActionButtonTemplate, SecureHandlerStateTemplate`, `type="macro"`, `useOnKeyDown=false`, `AnyDown`, `AnyUp` |
| `PAD2` | `WCWinBack` | Plain `Button`, `AnyDown` |
| `PAD3` | `WCWinSquare` | Plain `Button`, `AnyDown` |
| `PAD4` | `WCWinTriangle` | Plain `Button`, `AnyDown` |

**Why this collapses the problem:**
- **Zero binding transitions at combat boundaries.** Entering combat (early `Activating` or late locked `PLAYER_REGEN_DISABLED`) requires **zero** binding changes on `w`. Leaving combat (`PLAYER_REGEN_ENABLED` before or after `SecureStateDriver`'s update) requires **zero** binding changes on `w`.
- **Single Cross button (`WCWinCross`).** Replaces `WCToolCross*`, `WCToolHold*`, `WCBookPress`, `WCPanelPress`, `WCConvMenuPick`, and `WCWindowFightCross`:
  - Owns its own `[combat] 1; 0` state driver: `_onstate-combat` runs `if newstate == 1 then self:SetAttribute("macrotext", nil) end` so any half-armed macro is disarmed securely on late combat entry.
  - Out of combat: `PreClick(down)` handles plain taps immediately on `down == true` (leaving `macrotext = nil`); for macro/`WC.Press` taps and holds, `down == true` arms the target token (and starts the hold ring if `hold`), `down == false` verifies identity/terms (and `Held()` if `hold`) and writes `macrotext` (or `/run WCWinPress()` for `WC.Press`-gated actions); `PostClick` clears `macrotext = nil`.
  - In combat: `PreClick(down)` never writes `macrotext`; it runs the exact same router for combat-eligible actions (doors, panel nav, drawer taps, non-secure holds such as **Remove errand**), while `WC.CombatOff` blocks every `macro`/`secure`/`noCombat` action.
- **Single Circle button (`WCWinBack`).** Priority order: (1) close `ConvMenu` drawer if open; (2) call active page's `pad.circle()` if set (pop one level / exit Chat panel / exit map zoom); (3) at root: out of combat (`not WC.InCombat() and not InCombatLockdown()`), close the window (`WC.HidePanel(w)`); in combat, no-op (player's standing term: Circle is always Back in combat, Minus tap closes).
- **Out-of-combat binding-stack re-assertion (`docs/taint-model.md:76`).** Blizzard's binding stack can overwrite keys out of combat on mode/trigger updates. While `not InCombatLockdown()` and `FOCUSED` and `not WC.Mouse()`, if `GetBindingAction(key, true)` drifts from `w`'s 11 keys, the single owner `w` re-applies the exact same 11 keys via `SetOverrideBindingClick(w, true, ...)`. No second owner is ever created.

### 3.2 Single secure state machine (`WCWindowState`)

All binding acquisition and release is owned by one protected child frame of `w.FrameGlow` plus one secure `OnHide` wrap on `w` (both strictly inside our own protected window — **zero Blizzard frames used as parent or signal**):

```
WCWindowState = CreateFrame("Frame", "WCWindowState", w.FrameGlow, "SecureHandlerShowHideTemplate")
SecureHandlerSetFrameRef(WCWindowState, "owner", w)

WCWindowState._onshow:
    local owner = self:GetFrameRef("owner")
    if owner then
        owner:ClearBindings()
        <owner:SetBindingClick(true, key, btn) for all 11 keys>
    end

WCWindowState._onhide:
    local owner = self:GetFrameRef("owner")
    if owner then owner:ClearBindings() end

SecureHandlerWrapScript(w, "OnHide", w, [[ self:ClearBindings() ]])
```

Look at the entire state machine:

| State | `w:IsShown()` | `w.FrameGlow:IsVisible()` | Bindings on `w` |
|---|---|---|---|
| `CLOSED` | `false` | `false` | `0` |
| `OPEN_UNFOCUSED` | `true` | `false` | `0` |
| `FOCUSED` | `true` | `true` | `11` (fixed table) |

Transitions:

1. **`CLOSED` -> `FOCUSED`** (`ShowUIPanel` out of combat, or `WCTalkKey` tap in combat): `GamepadBaseDialog_OnShow` -> `FrameShown(w)` -> `StartFocus(w)` -> `w.FrameGlow:Show()` -> `WCWindowState._onshow` installs the 11 bindings.
2. **`FOCUSED` -> `OPEN_UNFOCUSED`** (focus button to gameplay, L2/R2 to another window, world mouse click -> `OnGlobalRegionMouseDown` -> `SetUIFocusState(false)`, or `UIParent:Hide()`): `w.FrameGlow` becomes invisible -> `WCWindowState._onhide` clears all 11 bindings synchronously; `w.FrameGlow:HookScript("OnHide", onFocusLost)` cancels any pending hold, direction repeat, and open controller `ConvMenu` **synchronously inside `Hide()`** (zero frame delay).
3. **`OPEN_UNFOCUSED` -> `FOCUSED`** (focus button back to `w`, L2/R2 back to `w`, or `UIParent:Show()`): `w.FrameGlow` becomes visible -> `WCWindowState._onshow` installs the 11 bindings synchronously.
4. **`FOCUSED` / `OPEN_UNFOCUSED` -> `CLOSED`** (Minus tap `WCTalkKey`, mouse close `WCWindowMouseClose`, or `PAD2` at root out of combat): `w:Hide()` -> `w`'s secure `OnHide` wrap clears all 11 bindings synchronously AND `w:HookScript("OnHide", onWindowHide)` cancels holds/repeats, closes `ConvMenu`, and closes `WowCompanionCopyFrame` synchronously.
5. **Combat transition (`FREE` <-> `ACTIVATING` <-> `LOCKED`)**:
   - **Zero binding changes on `w`** (already `11` if `FOCUSED`, already `0` otherwise).
   - `WCWinCross`'s `[combat]` driver clears `macrotext = nil` on combat entry.
   - `COMBAT_CHANGED(true)` cancels active holds/repeats, switches active tab off non-combat tabs (Settings -> Chat), repaints tabs & open `ConvMenu` with live `WC.CombatOff` / `off()` predicates, closes `WowCompanionCopyFrame`, and runs `finishMoveOrSize()`.
   - `COMBAT_CHANGED(false)` (dispatched **after** `Engine.lua` drains `WC.AfterCombat`) repaints tabs & open `ConvMenu` to restore non-combat availability.
6. **Input-mode transition (`Controller` <-> `Mouse`)**:
   - Every `WCWin*` click handler checks `w:IsShown() and WC.IsFocused(w) and not WC.Mouse()` before dispatching.
   - `INPUT_MODE` cancels holds/repeats and closes any open `ConvMenu`.
   - Out of combat (`not InCombatLockdown()`), entering mouse mode calls `ClearOverrideBindings(w)` and `w:EndFocus()` (hiding `w.FrameGlow`).
   - In combat, no Blizzard frame is watched or protected (see Section 6, Item 1 for the one unmeasured client edge case).

### 3.3 Single window-owned cursor stop and unprotected row anchor

There is **one focusable frame** inside `WowCompanionLog` for its entire lifetime:

- **`WCWindowStop`**: `1x1` protected `SecureFrameTemplate` button, child of `w`, permanently shown, `EnableMouse(false)`, `WC.MarkFocusable(WCWindowStop)`, `WC.HoldCursor(WCWindowStop)`.
- **Every other widget inside `w` is `WC.MarkIgnored(...)`**: every tab button (`w.Tabs[i]`), `w.CloseButton`, `w.mouseClose`, `w.grip`, `w.messages.scroll`, every page container, and every row (including Settings rows!).
- **`w.cursorAnchor`**: `1x1` **unprotected** `Frame` child of `w`, `EnableMouse(false)`, `WC.MarkIgnored(w.cursorAnchor)`. At window build time (out of combat), `WC.SetCursorAnchor(WCWindowStop, 0, w.cursorAnchor)` is called **once permanently**.
- **Anchor ownership**: `w` tracks `anchorOwner`. Each active tab/panel moves `w.cursorAnchor` via `p.host.setAnchor(x, targetRow)` (which calls `w.cursorAnchor:ClearAllPoints(); w.cursorAnchor:SetPoint("LEFT", targetRow, "LEFT", x, 0)` — legal in combat because `w.cursorAnchor` is unprotected!). `p.host.clearAnchor()` resets `w.cursorAnchor` to `w` only when `anchorOwner == p`, so `Errands -> Counter` (where Counter's `OnShow` runs before Errands' `OnHide`) never clobbers Counter's anchor.
- **Settings tab on the same model**: Inside the Companion window, Settings is an ordinary out-of-combat custom-cursor page (`combat = false`) with its own `p.pad` (`move(0, dy)` walks Settings rows, `move(dx, 0)` steps sliders/dropdowns, `cross` opens choices or clicks capture buttons, moving `w.cursorAnchor` to the chosen row). Settings rows are no longer individual Blizzard SmartNavigation stops, eliminating `WCRowKeys` from the Companion window completely. *(If the standalone Settings window outside Companion remains, it is unaffected and stays out-of-combat.)*

**Consequence:** `SmartNavigation.currentButton` inside `WowCompanionLog` is **always** `WCWindowStop`. It can never sit on a Settings row, a Chat tab, or any frame that hides on tab switch. Neither `Activating` nor late `PLAYER_REGEN_DISABLED` nor combat tab cycling (`Chat -> Compendium -> Errands -> Counter`) ever needs a wrapped `SmartNavigation` focus transfer.

### 3.4 First-class combat availability, mouse transitions, and construction rules

1. **One live availability truth (`WC.CombatOff` + `off()`).**
   - Every tab declares `{ combat = true | false }` (`Chat`, `Compendium`, `Errands`, `Counter` are `true`; `Settings` is `false`).
   - Every row, action, link, and drawer entry declares `noCombat`, `secure`, `macro`, or a live `off()` predicate (e.g., `"Open in <Tab>"` queries `WC.Pages.CanOpenTab(addr)` live; `"Open in the item viewer"` checks `WC.ItemView.Ready()` in combat; `"Copy last message"` declares `noCombat = true`).
   - Paint (dimming with shared `WC.Style.DIM_ALPHA` and `"Fight"`), controller stop-skipping, and click/press dispatch all read the **same** function.
   - `WowCompanionCopyFrame` refuses `showCopy` in combat and calls `hideCopy()` on `COMBAT_CHANGED(true)` and `w:OnHide`.
2. **Mouse transitions in combat.**
   - **Close**: `WCWindowMouseClose` (`SecureHandlerClickTemplate, SecureHandlerStateTemplate`, built via `WC.ChildFrame`, `_onclick = [[ self:GetParent():Hide() ]]`) uses Blizzard's real `RegisterStateDriver(mouseClose, "visibility", "[combat] show; hide")`.
   - **Menus**: All six right-click / chooser entry points (`ToolMouse.VerbMenu`, `ToolPage.choices`, `BookTab` x3, `BookMap.MP.click`) route through `WC.ShowMenu` (Companion's non-protected `ConvMenu` drawer, with no controller hold on mouse items) whenever `WC.InCombat()` is true, keeping `MenuUtil.CreateContextMenu` out of combat.
   - **Drag and resize**: `finishMoveOrSize()` ends active drags/resizes at `Activating` when unlocked; if late lockdown already holds, it retains `pendingStop`/`pendingSnap`/`pendingCover` and queues `WC.AfterCombat(finishMoveOrSize)` so `StopMovingOrSizing()` runs legally at `PLAYER_REGEN_ENABLED`.
3. **Cold-combat reload and parentless construction.**
   - Every protected frame and state driver (`WCTalkKey`, `WCTalkClock`, `WowCompanionLog`, `WCWindowStop`, `WCWindowState`, `WCWinCross`, `WCWindowMouseClose`, mouse macro surfaces) is constructed inside `WC.AfterCombat(...)` — never at file load if `InCombatLockdown()` is true.
   - `ItemView` pre-builds once at `PLAYER_LOGIN` via `WC.AfterCombat(WC.ItemView.Prepare)` and refuses lazy construction under lockdown.
   - `Engine.lua`'s `PLAYER_REGEN_ENABLED` flips `E.inCombat = false` and drains `WC.AfterCombat` in FIFO dependency order (`Link` -> `Agent` -> `Window` -> `WindowKeys` -> `ItemView`) **before** firing `COMBAT_CHANGED(false)`; `COMBAT_CHANGED` listeners use `built()` (never `window()`).
   - Every frame built after `buildLog()` (`makeTab`, `page`, `mouseClose`, drawer hits, row pools) uses `WC.ChildFrame` (parentless `CreateFrame` + `SetParent`), with late `AddTab` under lockdown queued into `K.added` and flushed via `WC.AfterCombat`.
4. **Visible cold Compendium work.**
   - `Checklist.C.Read()` keeps its `readJob` handle and opts into `WC.Background(..., combat = watched())` under the existing `WC.SLICE` headroom budget (no separate combat slice constant); hidden warmup and speculative prefetch remain paused in combat.

---

## 4. How every class of race from audits 1–4 becomes impossible by construction

| Race class (audits 1–4) | Structural cause removed | Why it cannot recur |
|---|---|---|
| Hover `OnEnter` leaks bindings while unfocused/mouse (R1 #1) | Per-tab/grip `OnEnter`/`OnLeave` wraps deleted | Only `WCWindowState` on `w.FrameGlow` binds/clears. |
| Late `PLAYER_REGEN_DISABLED` or secure X leaks `WCRowKeys`/window overrides (R1 #2, R2 #1, R3 #1) | Secondary override owners and combat binding swap deleted | `w` is the sole binding owner; secure `OnHide` clears all 11 keys in one call regardless of event order. |
| Fight exit erases open drawer's bindings when regen runs before driver (R4 #2) | Combat-entry/exit binding swap deleted | `w` keeps the same 11 bindings across fight exit; `_onstate-combat` never clears `w`'s bindings. |
| Hidden Settings row or stuck Chat tab cursor on combat entry / R1 (R1 #2, R4 #1) | Multi-stop SmartNavigation inside `w` deleted | `WCWindowStop` is the sole focusable frame in `w` and never hides. |
| Anchor clobber on `Errands -> Counter` or deferred `SetCursorAnchor` in combat (R2 #6, R3 #5) | Runtime `WC.SetCursorAnchor` calls deleted | `WCWindowStop` anchors once at build to unprotected `w.cursorAnchor`, moved via `anchorOwner`-gated `setAnchor`. |
| `ActionBarEditFrame` / `UIParent` hide breaks bindings or protects Blizzard frame (R3 #2, R4 #3) | Blizzard-frame mode watchers (`GamepadMainActionBarFrame`, `GamepadReticle`) deleted | Zero addon children on Blizzard frames; `UIParent` hide/show preserves `FrameGlow` and restores all 11 bindings via `_onshow`. |
| Interrupted destructive hold or direction repeat completes after quick refocus (R2 #2, R3 #3) | 1-frame `OnUpdate` cancellation replaced | `w.FrameGlow` and `w` `OnHide` hooks cancel holds, repeats, and pad `ConvMenu` synchronously inside `Hide()`. |
| Cold lockdown reload crashes or drops `fightTap` ref (R2 #4, R3 #4) | Top-level protected `CreateFrame` and `COMBAT_CHANGED`-before-`wake` race removed | All protected frames defer via `WC.AfterCombat`; `Engine.lua` drains `wake()` before `COMBAT_CHANGED(false)`. |
| Post-build parented `CreateFrame` under `w` (R2 #3, R4 #5) | Direct `CreateFrame(..., frame)` in `makeTab`/`page`/`ItemView` replaced | `WC.ChildFrame` for all post-build children; `ItemView` pre-built out of combat. |
| Stale `"Open in Settings"`, orphaned `Copy` box, combat `MenuUtil`, stuck late drag (R1 #3/#4, R3 #6, R4 #4) | Static snapshots, unowned popups, missed menu site, cleared drag flags replaced | Live `off()` predicates, window-owned `hideCopy`, all 6 menu sites routed to `WC.ShowMenu`, persistent `pendingStop`. |

---

## 5. What gets removed when we implement this

Following the standing rule to remove code first:
- `WCWindowFightUp/Down/Left/Right/Cross/Back/Square/Triangle` parallel combat buttons and `WindowKeys`' separate out-of-combat `bind()`/`keyMap()`/`WCWindowMove*`/`WCWindowScroll*`/`WCWindowView*`/`WCWindowCross`/`Circle`/`Square`/`Triangle` buttons (replaced by the single 11-button `WCWin*` set).
- `WCOverrideKeys` and `WC.Keys` / `WC.KeyOwner` layering in `Engine.lua`.
- `WCConvMenuPick`, `WCPanelPress`, `WCBookPress`, `WCToolCross*`, `WCToolHold*` (replaced by the single `WCWinCross` button).
- `WCWindowModeWatch` and all `GamepadMainActionBarFrame` / `GamepadReticle` handling.
- `WC.RowStop` usage inside Companion's Settings tab (Settings tab becomes a standard `p.pad` page moving `w.cursorAnchor`).
- `WC.HoldsCursor` / `WC.AfterCursor` alpha-0 hidden-Settings workaround in `Window.lua` (no longer needed once Settings rows are not SmartNavigation stops).

---

## 6. Unmeasured client behaviors — live checks required

These cannot be proven in the Python/Lupa harness and must be verified live in Forever 1.60.1 (with `taintLog 1` and `WowCompanionAgentDB.blockedNotices`) during implementation:

1. **Controller -> mouse switch by mouse movement alone during combat (`FrameControlsManager.lua:300`).**
   - *Question:* In live Forever, when `WowCompanionLog` is focused in combat and the player moves the mouse (without clicking the world or closing `w`), does Blizzard's C++ client call `EndFocus()` / hide `FrameGlow`, or does `FrameGlow` stay shown with `w`'s 11 gamepad bindings still bound until `w` closes or combat ends?
   - *Live check:* Focus `w` in an easy fight, touch the mouse without clicking, check `w.FrameGlow:IsShown()` and `GetBindingAction("PAD1", true)` while still fighting; verify mouse clicks and keyboard work, then close via secure `X` and check bindings again before regen.
   - *Design stance:* Even if `FrameGlow` stays shown on mouse-move-only until `X`/Minus/regen, we will **not** parent protected frames onto Blizzard UI frames to work around Blizzard's `UninitializeGamepad()`. We will report the measured live behavior openly.
2. **`WCWinCross` (`SecureActionButtonTemplate`, `useOnKeyDown = false`, `AnyDown`/`AnyUp`) in combat with `macrotext = nil`.**
   - *Question:* Does pressing and releasing `PAD1` in combat invoke `PreClick(self, "LeftButton", true)` and `PreClick(self, "LeftButton", false)` cleanly with zero `ADDON_ACTION_BLOCKED` and zero `taint.log` entries when `macrotext` is `nil`?
   - *Live check:* Open Errands and Chat panel in an easy fight; tap doors (`down`), hold **Remove errand** (`down` -> hold -> `up`), interrupt a hold with focus change; inspect `blockedNotices` and `taint.log`.
3. **Binding precedence of `WCWindowState._onshow` vs Blizzard's gamepad binding stack in live combat.**
   - *Question:* Does `FrameControlsManager`'s `StartFocus()` -> `w.FrameGlow:Show()` -> `WCWindowState._onshow` always run after `SmartNavigation:ActivateBinding()` and `GamepadBaseDialogMixin:FocusGamepad()` so all 11 keys win immediately in combat, and do they stay ours across L2/R2, Alt-Z (`UIParent:Hide()`/`Show()`), and spell casts?
   - *Live check:* Focus gameplay -> focus `w` in combat -> test all 11 keys -> Alt-Z hide/show -> test all 11 keys -> focus gameplay -> verify gameplay bindings match baseline before regen.
4. **Live cursor & held-item tracking on unprotected `w.cursorAnchor` in combat.**
   - *Question:* With `WCWindowStop` anchored permanently once out of combat to unprotected `w.cursorAnchor`, does moving `w.cursorAnchor:SetPoint("LEFT", row, "LEFT", x, 0)` during combat move Blizzard's SmartNavigation cursor (and an item picked up onto the cursor) cleanly across rows and across `Chat -> Compendium -> Errands -> Counter` with zero `SecureHelper` notices?
   - *Live check:* Pick up an item or observe cursor while cycling `Chat -> Compendium -> Errands -> Counter` and stepping rows in combat.
5. **Settings tab dropdown interaction with single `WCWindowStop` (out of combat).**
   - *Question:* Out of combat, if Settings uses `WCWindowStop` + `p.pad`, should a Settings choice row open our `ConvMenu` drawer (like `ToolPage.choices`, zero Blizzard `MenuProxy`) or open Blizzard's `Metal2Dropdown` `MenuProxy` (testing whether `MenuProxy.OnShow`/`OnClose` hides and restores `w.FrameGlow` cleanly)?
   - *Recommendation:* Opening `ConvMenu` (or `Style.List` choices) avoids Blizzard's `MenuProxy` suspend chain altogether; confirm preference with the player if visual dropdown chrome matters.
6. **Cold mid-fight `/reload` lockdown timing.**
   - *Question:* On an in-fight `/reload`, is `InCombatLockdown()` already `true` during addon file load and `PLAYER_LOGIN`, or is there an unlocked interval? When combat ends, do `WCTalkKey`, `WowCompanionLog`, `WCWindowState`, `WCWinCross`, `ItemView`, and Compendium all initialize cleanly with zero errors?
   - *Live check:* `/reload` during an easy fight, wait for regen, open Companion with Minus, test Settings, Compendium, Reload UI, and flush `taint.log`.
7. **Always-secure `w.closeX` vs `CloseButton` + `[combat]` `WCWindowMouseClose`.**
   - *Question:* Out of combat, does calling `self:GetParent():Hide()` from a `SecureHandlerClickTemplate` close button leave `UIPanelWindows` layout clean (since `GamepadBaseDialog_OnHide` calls `FrameHidden`), or does `HideUIPanel(w)` still need to run out of combat to reflow other left panels?
   - *Default until measured:* Keep `CloseButton` (`WC.HidePanel(w)`) out of combat + `WCWindowMouseClose` (`RegisterStateDriver(..., "visibility", "[combat] show; hide")`) in combat, which is already measured clean.
