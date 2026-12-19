# Combat Companion Window: Single-Owner Architecture

Proposal, 2026-12-10 (Rev 3 — Check 0 measured live; **Option A** selected and built on `review/combat-window`).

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

## 2. Measured mechanisms — and the one hinge gated on Check 0

Every mechanism below is measured in this build (Forever 1.60.1 / `camelot`) unless explicitly marked **unmeasured (Check 0)**:

- **Protected window on `GamepadBaseDialogTemplate` (`docs/taint-model.md:41`, `docs/game-code-rules.md:86-96`):** `WowCompanionLog` (`ButtonFrameTemplate, GamepadBaseDialogTemplate, SecureHandlerStateTemplate`) is shown/hidden in combat by `WCTalkKey` (secure tap via state-driver 0.2 s clock) and focused natively by Blizzard's `FrameControlsManager` (`GamepadBaseDialog_OnShow` -> `FrameShown` -> `EnableNavigation` -> `StartFocus`).
- **Secure `OnEnter`/`OnLeave` on a protected stop and secure `OnHide` (`docs/history.md:886-900`, `docs/taint-model.md:40-43`):** A restricted snippet wrapped onto a `SecureFrameTemplate` button (`SecureHandlerWrapScript`) or protected frame (`OnHide`) can call `owner:SetBindingClick(true, key, btn)` and `owner:ClearBindings()` during combat lockdown.
- **What `SmartNavigation` vs `FrameControlsManager` does on focus & uninit (`SmartNavigation.lua:202-215,329-358,404,671-698`, `FrameControlsManager.lua:104-110,300-302`):**
  - On focus enter, `EnableNavigation(w)` calls `SmartNavigation:ActivateBinding()` **before** `HandlePanelOpen(w)` -> `SelectButton(WCWindowStop)` -> `WCWindowStop:FocusEnter()` (`OnEnter`). Neither `GamepadBaseDialogMixin:FocusGamepad()` (prompt-only, `PromptedBindingFooter.lua:89,119`) nor `FrameControlsManager:CheckForInputBinding()` (L2/R2 only, `FrameControlsManager.lua:181-185`) binds any of our 11 keys afterward.
  - On focus leave (Focus button, L2/R2, world click, popup suspend, `w:Hide()`), `SmartNavigation:SelectButton(nil)` calls `WCWindowStop:FocusExit()` (`OnLeave`), AND `FrameControlsManager:EndFocus()` hides `w.FrameGlow`.
  - On **Controller -> Mouse (`UninitializeGamepad`)**, `FrameControlsManager:UninitializeGamepad()` calls `ResetVars()` **without** `EndFocus()` (leaving `w.FrameGlow` shown!), whereas `SmartNavigation:UninitializeGamepad()` calls `self:HideCursor()` -> `self:SelectButton(nil)` -> `WCWindowStop:FocusExit()` (`OnLeave`).
  - On **Alt-Z (`UIParent:Hide()`/`Show()`)**, `SmartNavigation:OnHide()` calls `self:SetActiveFrame(nil)` -> `SelectButton(nil)` -> `WCWindowStop:FocusExit()` (`OnLeave`). Then on the second Alt-Z (`UIParent:Show()`), `Blizzard_UIParent/UIParent.lua:5-7` fires `EventRegistry:TriggerEvent("UI.TopLevelParentShown")` and **`Blizzard_Game/Shared/Game.lua:91-93` calls `CloseAllWindows()`** -> `HideUIPanel(GetUIPanel("left"))` under Blizzard's own secure execution (`CheckProtectedFunctionsAllowed()` permits it in combat lockdown too):
    - If Companion was opened out of combat via `ShowUIPanel(w)` (`GetUIPanel("left") == w`), Blizzard's `CloseAllWindows()` closes it cleanly on the 2nd Alt-Z (just like Character Sheet, Spellbook, Quest Log, and Bags), leaving 0 bindings while preserving the active tab and `w.cursorAnchor` for reopening via `WCTalkKey` (Minus tap). There is no `UIPanelWindows` opt-out (`ignoreControlLost` applies only to `context == "lossOfControl"`, `UIParentPanelManager.lua:1142`), and `UIPanelWindows["WowCompanionLog"]` is required by `StandIn.lua:88-89` (AH/Mailbox) and left-panel docking (`pushable = 1`).
    - If Companion was opened in combat via `WCTalkKey` (`window:Show()`, bypassing `ShowUIPanel`, so `GetUIPanel("left") == nil`, as in Check 0 or after reopening via Minus), `CloseAllWindows()` leaves it open and the 2nd Alt-Z restores focus, active tab, `w.cursorAnchor`, and all 11 bindings directly.
- **Check 0 live measurement (2026-12-10, Forever 1.60.1 — Option A selected):**
  - **Part A (`WCWindowState` child of `WowCompanionLog.FrameGlow`) — PASSED:** 0 new blocked actions (`blockedDelta=0`); `FrameGlow` and `NineSlice` became protected (`glowProt=true(false)`, `nineProt=true(false)`) while `issecurevariable(w, "FrameGlow")` and `issecurevariable(w, "isFocused")` stayed `true(nil)`; `StartFocus`/`EndFocus` showed/hid `FrameGlow` 14/14 times in combat across focus toggle, L2/R2, world click, Alt-Z, and Minus close; Square hit the probe key 8/8 times in combat and returned to the player's binding on close; taint audit added only `SmartNavigation.hookedButtons`. Alt-Z produced rapid hide/show flicker while toggled, recovering cleanly when UI returned (our `OnHide`/`OnShow` handlers distinguish ancestor `UIParent:Hide()` from real close so Alt-Z never clobbers `w.cursorAnchor` or active tab).
  - **Part B (`WCProbeStop` `OnEnter`/`OnLeave`) — FAILED out of combat:** `EnableMouse(false)` and `EnableMouse(true)` + `SetHitRectInsets(1,1,1,1)` both left `enters=0` (and caused `cur=nil` after focus leave).
  - **Decision:** Built **Option A (`WCWindowState` child of `w.FrameGlow` + secure `w` `OnHide`)**, removed temporary `tools/combat_probe.py`, handled Alt-Z hide/show idempotently, and added secure `mouse`/`paused` attributes on `WCWindowState` (set out of combat on `INPUT_MODE` / `BIND_CAPTURE`) so Mouse-mode Alt-Z in combat stays at 0 bindings; `/wc mousepreview` and `WCBindCapture` both end at `COMBAT_CHANGED(true)` (`Activating`, before lockdown) so focused combat entry keeps all 11 bindings. Mid-fight Controller -> Mouse -> Controller (where Blizzard leaves `FrameGlow` shown until Minus tap / `X` closes `w` or combat ends) remains the documented Option A limitation to verify in post-build Live Check 3.
- **`SecureActionButtonTemplate` with `useOnKeyDown = false` (`docs/game-code-rules.md:42-56`):** Registered for `"AnyDown", "AnyUp"` with `type = "macro"`. Out of combat, `PreClick(down == false)` writes `macrotext` only when released from an armed press, and `PostClick` clears `macrotext = nil` synchronously within the same click.
- **`ADDON_RESTRICTION_STATE_CHANGED (Combat, Activating)` (`docs/game-code-rules.md:83-85`):** Fires before combat lockdown is enforced; `PLAYER_REGEN_DISABLED` may arrive already locked; `PLAYER_REGEN_ENABLED` ends lockdown; `Combat, Inactive` lifts the Combat restriction.
- **Parentless post-build frames (`docs/game-code-rules.md:152-158`, `docs/history.md:945-957`):** `WC.ChildFrame` creates frames with `parent = nil`, then calls `SetParent`, avoiding `SmartNavigation`'s `CreateFrame` hook (`UpdateParent`).
- **No Blizzard frame as a parent or signal (`docs/taint-model.md:60,77`):** Protection propagates to parent frames and anchor targets; our secure frames live strictly under our own protected window or `UIParent`.
- **Single combat state & shared `WC.AfterCombat` / `WC.AfterCursor` queues (`Engine.lua`):** `WC.InCombat()` flips `true` at `Activating` or `PLAYER_REGEN_DISABLED` (or `InCombatLockdown()` at load) and `false` at `PLAYER_REGEN_ENABLED` / `Inactive`. `PLAYER_REGEN_ENABLED` flips `inCombat = false` and drains `WC.AfterCombat` **before** broadcasting `COMBAT_CHANGED(false)`. `WC.AfterCursor` waits until both `InCombatLockdown()` and `Enum.AddOnRestrictionType.Combat` are clear.

---

## 3. Core design: one owner, one stop, one binding set

### 3.1 Single binding owner, fixed 11-key table, and decoupled `WCWinCross` contract

There is **no out-of-combat vs in-combat binding split** and **no secondary override owner inside Companion** (`WCOverrideKeys`, `WC.Keys`, `WCJobsKeys`, `WCConvMenuKeys`, `WCWindowKeys` overrides all go away).

**`w` (`WowCompanionLog`) is the sole override-binding owner for the entire Companion window in BOTH free play and combat.**

Whenever the window holds controller focus, `w` binds the exact same 11 fixed keys — never swapped on combat entry, never swapped on combat exit, never swapped on drawer open/close, never swapped on tab switch:

| Key | Bound button | Template & click edges |
|---|---|---|
| `PADDUP` | `WCWinUp` | Plain `Button`, `AnyDown`, `AnyUp` |
| `PADDDOWN` | `WCWinDown` | Plain `Button`, `AnyDown`, `AnyUp` |
| `PADDLEFT` | `WCWinLeft` | `SecureHandlerClickTemplate`, `AnyDown`, `AnyUp` |
| `PADDRIGHT` | `WCWinRight` | `SecureHandlerClickTemplate`, `AnyDown`, `AnyUp` |
| `PADLSHOULDER` | `WCWinTabPrev` | `SecureHandlerClickTemplate`, `AnyDown`, `AnyUp` |
| `CTRL-PADLSHOULDER` | `WCWinTabPrev` | `SecureHandlerClickTemplate`, `AnyDown`, `AnyUp` |
| `PADRSHOULDER` | `WCWinTabNext` | `SecureHandlerClickTemplate`, `AnyDown`, `AnyUp` |
| `PAD1` | `WCWinCross` | `SecureActionButtonTemplate`, `type="macro"`, `useOnKeyDown=false`, `AnyDown`, `AnyUp` (no `[combat]` state driver) |
| `PAD2` | `WCWinBack` | `SecureHandlerClickTemplate`, `AnyDown` |
| `PAD3` | `WCWinSquare` | `SecureHandlerClickTemplate`, `AnyDown`, `AnyUp` |
| `PAD4` | `WCWinTriangle` | `SecureHandlerClickTemplate`, `AnyDown` |

The window's protected `tab` attribute holds the current tab's name at all times.
The page, header, input and Chat panel read that name. At `Activating` (before
lockdown) Lua switches off an unavailable tab and keeps clicks and shoulders
working across combat tabs; in lockdown the secure state driver, mouse and
shoulders share the same panel and tab change. Only a real tab move dismisses
the menu. Code-driven switches wait during lockdown until combat ends, when the
last requested name opens. Unavailable tabs remain dim and inert.

**Why this collapses the problem:**
- **Zero binding transitions at combat boundaries.** Entering combat (early `Activating` or late locked `PLAYER_REGEN_DISABLED`) requires **zero** binding changes on `w`. Leaving combat (`PLAYER_REGEN_ENABLED` before or after `SecureStateDriver`'s update) requires **zero** binding changes on `w`.
- **Single Cross button (`WCWinCross`) with decoupled `pad` contract (Finding 3):**
  - Replaces `WCToolCross*`, `WCToolHold*`, `WCBookPress`, `WCConvMenuPick`, and `WCWindowFightCross`. Mouse macro surfaces remain separate (avoiding the `/click`-of-macro limitation).
  - **No `[combat]` state driver on `WCWinCross`:** `macrotext` is written only in `PreClick(down == false)` when unlocked (`not WC.InCombat() and not InCombatLockdown()`) and cleared immediately in `PostClick` of the same click; `macrotext` is never armed across frames (and `SecureStateDriver` evaluates on `OnUpdate`, not synchronously on `PLAYER_REGEN_DISABLED`).
  - **Decoupled `pad` callbacks (`CLAUDE.md:181` module separation — `ToolPage` in `WowCompanion` and `BookTab` in `Harvest_Checklist` never depend on `WowCompanion_Agent`):**
    - `pad.crossDown()` -> returns `"plain"` (page handled a plain tap immediately on press), `"armed"` (page armed a release action: a hold with row charge ring & `LEGEND_HOLD`, or an out-of-combat non-hold macro/press such as `BookModels` `Target and mark` or `Panel` reload/macro), or `nil` (nothing to do).
    - `pad.crossUp()` -> invoked ONLY when `down == false` AND `K.armed == activePageRef` (`K.armed` is cleared immediately before calling). Returns `{ macro = text }`, `{ press = fn, label = label }`, or `nil` (for non-secure release actions the page executed itself, such as **Remove errand** in combat, or aborted holds where `tool:Draw()`-before-verify, `press.expect`/`ready`, or `Held()` failed).
    - `pad.cancelHold()` -> called synchronously by `onFocusLost`, `COMBAT_CHANGED(true)`, `INPUT_MODE`, tab/page switch, and `PostClick` cleanup to clear row charge rings, `LEGEND_HOLD`, and armed target tokens across `ToolPage`, `Panel`, `BookTab`, and `ConvMenu`.
  - **Door-tap-to-macro non-misfire invariant:** When `pad.crossDown()` returns `"plain"` (e.g., opening a door into a detail page whose row 1 is `Target and mark`), `WCWinCross` sets `K.armed = nil`, so the matching `down == false` edge is guaranteed to be a no-op and never executes row 1's macro.
  - **`WC.Press` stack contract:** Global `WCWinPress()` pops `local p = K.pendingPress; K.pendingPress = nil`, aborts if `not p or WC.InCombat() or InCombatLockdown()`, and invokes `WC.Press(p.label, p.fn)` **as a statement** (never `return WC.Press(...)`, which `Engine.lua:98` rejects as a tail call). `K.pendingPress` is also cleared on `PostClick`, `COMBAT_CHANGED(true)`, `INPUT_MODE`, and `onFocusLost`. Update `Sandbox.lua:111` to name `WCWinCross`.
- **Single Circle button (`WCWinBack`):** Priority order: (1) close `ConvMenu` drawer if open; (2) call active page's `pad.circle()` if set (pop one level / exit Chat panel / exit map zoom); (3) at root: out of combat (`not WC.InCombat() and not InCombatLockdown()`), close the window (`WC.HidePanel(w)`); in combat, no-op (standing term: Circle is always Back in combat, Minus tap closes).
- **Chat's Square & Triangle unified in `chat.pad` (Finding 5):** Move Chat's `PAD3` (`WCJobsCancelKey` -> `pad.square` / `pad.squareLabel` via `WC.Jobs.Cancel()` / `CancelLabel()`) and `PAD4` (`pad.menu`) directly into `chat.pad`, deleting `Jobs.lua`'s `WC.Keys("jobs", ...)` layer and collapsing `Jobs.lua`'s combat vs free-play legend branches into one combat-agnostic updater.
- **Out-of-combat binding-stack re-assertion (`docs/taint-model.md:76`):** While `not InCombatLockdown()` and `FOCUSED` and `not WC.Mouse()` and `not captureActive()`, if `GetBindingAction(key, true)` drifts from `w`'s 11 keys, `w` re-applies the exact same 11 keys via `SetOverrideBindingClick(w, true, ...)`. No second owner is created.

### 3.2 Single secure focus-binding state machine (`WCWindowState` on `w.FrameGlow` — Option A)

All binding acquisition and release is owned by our own protected window `w` — **zero Blizzard frames used as parent or signal**:

- **`WCWindowState`**: `SecureHandlerShowHideTemplate` child of `w.FrameGlow` with frame ref `"owner" = w`. `_onshow` clears and installs all 11 bindings on `w`; `_onhide` calls `owner:ClearBindings()`.
- **Secure `w` `OnHide` wrap**: `SecureHandlerWrapScript(w, "OnHide", w, [[ self:ClearBindings() ]])` clears all 11 bindings synchronously on window close or `UIParent:Hide()`.
- **Alt-Z (`UIParent:Hide()`/`Show()`) safety**: `WCWindowState._onhide`/`_onshow` and `onFocusLost` are fully idempotent across rapid hide/show bursts; `ToolPage`, `BookTab`, and `SettingsPage` `OnHide` handlers preserve `w.cursorAnchor` when `p:IsShown()` is still `true` (ancestor `UIParent` or `w` hidden rather than tab switched), and `w:OnShow` restores Settings pad focus if Settings is active. If `w` was opened via `ShowUIPanel` out of combat, Blizzard's `UI.TopLevelParentShown` -> `CloseAllWindows()` closes `w` cleanly with 0 bindings on the 2nd Alt-Z (reopening via Minus tap preserves tab & anchor); if opened via `WCTalkKey` in combat (`GetUIPanel("left") == nil`), `w` stays open and recovers all 11 bindings directly.

State table:

| State | `w:IsShown()` | Focus signal active (`WCWindowStop` selected [B] / `FrameGlow` visible [A]) | Bindings on `w` |
|---|---|---|---|
| `CLOSED` | `false` | `false` | `0` |
| `OPEN_UNFOCUSED` | `true` | `false` | `0` |
| `FOCUSED` | `true` | `true` | `11` (fixed table) |

Transitions:

1. **`CLOSED` -> `FOCUSED`** (`ShowUIPanel` out of combat, or `WCTalkKey` tap in combat): `GamepadBaseDialog_OnShow` -> `FrameShown(w)` -> `EnableNavigation(w)` (`SmartNavigation:ActivateBinding()` then `SelectButton(WCWindowStop)` -> `OnEnter` [B]) -> `StartFocus(w)` (`w.FrameGlow:Show()` -> `_onshow` [A]). All 11 keys are installed on `w` synchronously.
2. **`FOCUSED` -> `OPEN_UNFOCUSED`** (Focus button to gameplay, L2/R2 to another window, world mouse click -> `OnGlobalRegionMouseDown` -> `SetUIFocusState(false)`, popup suspend, or Alt-Z `UIParent:Hide()`): focus signal drops synchronously -> `w:ClearBindings()`. Synchronous `onFocusLost` is hooked on **`WCWindowStop:OnLeave`**, **`w.FrameGlow:OnHide`**, **`w:OnHide`**, AND **`EventRegistry` `"Gamepad.RefreshFrameFocus"`** (when `not (w:IsShown() and WC.IsFocused(w) and not WC.Mouse())`), cancelling direction repeats, `WCWinCross` `armed`/`pendingPress`, `LEGEND_HOLD`, active page holds (`pad.cancelHold()` across `ToolPage`, `Panel`, `BookTab`, `ConvMenu`), and pad-opened `ConvMenu` with zero frame delay.
3. **`OPEN_UNFOCUSED` -> `FOCUSED`** (Focus button back to `w`, L2/R2 back to `w`, popup close): focus signal activates -> all 11 bindings installed synchronously.
4. **`FOCUSED` / `OPEN_UNFOCUSED` -> `CLOSED`** (Minus tap `WCTalkKey`, secure mouse close, or `PAD2` at root out of combat): `w:Hide()` -> `w`'s secure `OnHide` wrap clears all 11 bindings synchronously AND `onFocusLost` runs synchronously.
5. **Combat transition (`FREE` <-> `ACTIVATING` <-> `LOCKED`):**
   - **Zero binding changes on `w`** (already `11` if `FOCUSED`, already `0` otherwise).
   - `COMBAT_CHANGED(true)` cancels active holds/repeats/`K.armed`/`K.pendingPress`, switches active tab off non-combat tabs (Settings -> Chat), repaints tabs & open `ConvMenu` with live `WC.CombatOff` / `off()` predicates, and runs `finishMoveOrSize()`.
   - `COMBAT_CHANGED(false)` (dispatched **after** `Engine.lua` drains `WC.AfterCombat`) repaints tabs & open `ConvMenu` to restore non-combat availability.
6. **Input-mode transition (`Controller` <-> `Mouse`, Findings 1 & 2):**
   - Every `WCWin*` click handler guards `w:IsShown() and WC.IsFocused(w) and not WC.Mouse() and not captureActive()`.
   - `INPUT_MODE` cancels holds/repeats/`K.armed`/`K.pendingPress` and closes any open `ConvMenu`.
   - **Never call `w:EndFocus()` from insecure Lua** (taints `w.isFocused` and breaks `/wc mousepreview`). Out of combat (`not InCombatLockdown()`), `INPUT_MODE(true)` calls **only** `ClearOverrideBindings(w)`; `INPUT_MODE(false)` re-applies `w`'s 11 bindings when `w:IsShown() and WC.IsFocused(w)` and `not captureActive()`.
   - **In combat Controller -> Mouse -> Controller:** Under **Option B**, `SmartNavigation:UninitializeGamepad()` (`SmartNavigation.lua:208`) calls `HideCursor()` -> `SelectButton(nil)` -> `WCWindowStop:FocusExit()`, firing `OnLeave` and clearing all 11 bindings synchronously, so returning to controller mid-fight never swallows gameplay keys. Under **Option A** (fallback), `FrameControlsManager:UninitializeGamepad()` omits `EndFocus()`, leaving `FrameGlow` shown and 11 bindings active until `w` closes via Minus tap / secure `X` or combat ends — documented openly as a known limitation if Option A is required.

### 3.3 Single window-owned cursor stop, container-level `MarkIgnored`, and Settings (Findings 4 & 6)

There is **one focusable frame** inside `WowCompanionLog` for its entire lifetime:

- **`WCWindowStop`**: `1x1` protected `SecureFrameTemplate` button, child of `w`, permanently shown, `WC.MarkFocusable(WCWindowStop)`, `WC.HoldCursor(WCWindowStop)`. Mouse isolation (`EnableMouse(false)` vs `EnableMouse(true)` + `SetHitRectInsets(1, 1, 1, 1)`) is verified in Check 0 Probe 1B.
- **Container-level `WC.MarkIgnored` invariant (Finding 6):** Stop calling `WC.MarkFocusable(tab)` in `makeTab`. Mark every direct non-stop child of `w` with `WC.MarkIgnored(...)`: `headerBand` (covering `convWell`, `tabStrip`, and all `w.Tabs[i]`), `chatWell` (covering `messages.scroll` and its `OnMouseUp`), `askWell` (covering all `EditBox` editors), `room` (covering Compendium, Errands, Counter, and Companion-hosted `SettingsPage.page`), `Panel`'s `rock`, `CloseButton`, `mouseClose`, `grip`, `TitleContainer`, `cursorAnchor`, `jobsLegend.foot`, and `usageMeters`. Because `SmartNavigation_MarkFrameIgnored` propagates to all descendants (`Utility.lua:45-79`), `WCWindowStop` is enforced as the sole focusable descendant by construction.
- **`w.cursorAnchor`**: `1x1` **unprotected** `Frame` child of `w`, `EnableMouse(false)`, `WC.MarkIgnored(w.cursorAnchor)`. At window build time (with both lockdown and Combat restriction clear via `WC.AfterCursor`), `WC.SetCursorAnchor(WCWindowStop, 0, w.cursorAnchor)` is called **once permanently**.
- **Anchor ownership:** `w` tracks `anchorOwner`. Each active tab/panel moves `w.cursorAnchor` via `p.host.setAnchor(x, targetRow)` (legal in combat because `w.cursorAnchor` is unprotected). `p.host.clearAnchor()` resets `w.cursorAnchor` to `w` only when `anchorOwner == p`, so `Errands -> Counter` never clobbers Counter's anchor.
- **Settings tab inside Companion (Finding 4):**
  - Out-of-combat custom-cursor page (`combat = false`) with its own `p.pad` dispatching through `WC.SettingsPage` methods (never captured `page` locals, for `dev-load` safety):
    - `move(0, dy)` walks Settings rows, scrolls `scroll` to keep the active row in view, moves `w.cursorAnchor` to `(LABEL_X - 4, activeRow)`, updates `OnRowLit`, and calls `describe(row)`. Selection is tracked by stable row identity (`row.key` or `section .. ":" .. label`) so `problemRows()` appending rows never shifts selection. `Page.ScrollTo(section)` syncs the pad selection to that section's first row.
    - `move(dx, 0)` steps sliders/dropdowns (`row.rowStep(dx)`) and refreshes `describe(row)`.
    - `crossDown()` returns `"plain"` and opens dropdown options via `WC.ShowMenu` (`ConvMenu` drawer — never Blizzard's `Metal2Dropdown` `MenuProxy`, which would anchor to 1x1 `WCWindowStop`), clicks button/key rows, and no-ops on `fact` rows. Mouse clicks on dropdowns continue using native `Metal2Dropdown` out of combat.
    - `prompts()` supplies `{ "DIRPADHORIZONTAL", row.rowPrompt or "Change" }` on steppable rows (preserving `game-code-rules.md:39` after `WC.RowPrompt` is removed from Companion), `{ "PAD1", "Open" | "Select" }` on actionable rows, and `{ "PAD2", "Close" }`.
  - **`fact`-row cursor visibility:** `WC.Window.PointerIdle()` returns `false` when the active tab is Settings (when `not WC.Mouse()` and no `ConvMenu` is open), so `FocusArt.lua:127` keeps the custom bronze pointer at alpha `1` on every Settings row including `fact` rows in Status.
  - **`WCBindCapture` key capture (out of combat):** `CompanionSettings.lua` fires `WC.Send("BIND_CAPTURE", true/false)` on capture start/stop/cancel. While `WCBindCapture:IsShown()` (out of combat), `WindowKeys` calls `ClearOverrideBindings(w)`, pauses out-of-combat binding re-assertion, and gates all `WCWin*` handlers so `L1`, `R1`, `PAD1`, `PAD2`, and D-pad capture cleanly; on capture end, if `w:IsShown() and WC.IsFocused(w) and not WC.Mouse()`, `WindowKeys` re-applies `w`'s 11 bindings.
  - **Standalone `WowCompanionSettings` (dictation-only `agent = "off"` via `Tap.lua:16` and Options > AddOns at `SettingsPage.lua:931`):** `SettingsPage` rows keep `WC.RowStop` ONLY for standalone `WowCompanionSettings` — container-level `WC.MarkIgnored(room)` automatically hides them from SmartNavigation inside `WowCompanionLog`, while keeping them focusable inside `WowCompanionSettings`. `Rows.lua` ignores rows inside `WowCompanionLog` and owns its own tiny protected binding owner `WCRowKeyOwner` (`SecureHandlerStateTemplate`, created via `WC.AfterCombat`, `_onstate-fight = [[ if newstate == "combat" then self:ClearBindings() end ]]`, `RegisterStateDriver(..., "fight", "[combat] combat; free")`), eliminating the standalone R2 #1 / R3 #1 late-lockdown leak after `WCOverrideKeys` is deleted.

### 3.4 First-class combat availability, mouse transitions, construction & `dev-load` rules (Findings 5 & 7)

1. **One live availability truth (`WC.CombatOff` + `off()`):**
   - Every tab declares `{ combat = true | false }` (`Chat`, `Compendium`, `Errands`, `Counter` are `true`; `Settings` is `false`).
   - Every row, action, link, and drawer entry declares `noCombat`, `secure`, `macro`, or a live `off()` predicate (e.g., `"Open in <Tab>"` queries `WC.Pages.CanOpenTab(addr)` live; `"Panels"` sets `noCombat = not WC.Panel.IsOpen(slot)`).
   - Paint (dimming with shared `WC.Style.DIM_ALPHA` and `"Fight"`), controller stop-skipping, and click/press dispatch all read the **same** function.
2. **Mouse transitions in combat:**
   - **Close (Finding 5):** Since `WC.HidePanel(w)` out of combat already calls plain `w:Hide()` (`Engine.lua:549`, never `HideUIPanel`), test a single always-shown `SecureHandlerClickTemplate` close button (`WCWindowMouseClose`, built via `WC.ChildFrame`, `_onclick = [[ self:GetParent():Hide() ]]`, no `[combat]` visibility state driver, no `CloseButton` `OnClick`/`Hide`-hook workaround) against `StandIn` and side-by-side left panels in Check 7. Keep the dual-button fallback only if Check 7 finds a layout issue.
   - **Menus:** All six right-click / chooser entry points (`ToolMouse.VerbMenu`, `ToolPage.choices`, `BookTab` x3, `BookMap.MP.click`) route through `WC.ShowMenu` (Companion's non-protected `ConvMenu` drawer, no controller hold on mouse items) whenever `WC.InCombat()` is true, keeping `MenuUtil.CreateContextMenu` out of combat.
   - **Drag and resize:** `finishMoveOrSize()` ends active drags/resizes at `Activating` when unlocked; if late lockdown already holds, it retains `pendingStop`/`pendingSnap`/`pendingCover` and queues `WC.AfterCombat(finishMoveOrSize)` so `StopMovingOrSizing()` runs legally at `PLAYER_REGEN_ENABLED`.
3. **Cold-combat reload (`WC.AfterCursor`) and parentless construction (Finding 7):**
   - Gate `initWindow` (`Agent.lua:487`) and `WC.ItemView.Prepare` on **`WC.AfterCursor`** (both `InCombatLockdown()` and `Enum.AddOnRestrictionType.Combat` clear) instead of `WC.AfterCombat` alone, so `buildLog()` completes every `WC.MarkFocusable`, `WC.MarkIgnored`, `WC.HoldCursor`, and permanent `WC.SetCursorAnchor(WCWindowStop, 0, w.cursorAnchor)` synchronously on its first run even if `Combat` restriction outlasts `PLAYER_REGEN_ENABLED`.
   - Every protected frame and state driver (`WCTalkKey`, `WCTalkClock`, `WowCompanionLog`, `WCWindowStop`, `WCWinCross`, `WCWindowMouseClose`, `WCRowKeyOwner`, mouse macro surfaces) is constructed inside `WC.AfterCombat` / `WC.AfterCursor` — never at file load if locked.
   - `Engine.lua`'s `PLAYER_REGEN_ENABLED` flips `E.inCombat = false` and drains `WC.AfterCombat` in FIFO order **before** firing `COMBAT_CHANGED(false)`; `COMBAT_CHANGED` listeners use `built()` (never `window()`).
   - Every frame built after `buildLog()` (`makeTab`, `page`, `mouseClose`, drawer hits, row pools) uses `WC.ChildFrame`, with late `AddTab` under lockdown queued into `K.added` and flushed via `WC.AfterCombat`.
4. **`dev-load` re-run safety (Finding 7):**
   - Keep all mutable `WindowKeys` state (`held`, `spoiled`, `scrolling`, `moving`, `moveWait`, `armed`, `pendingPress`, `capturePaused`) in `WC.Kept("Agent/WindowKeys")`.
   - Reuse all 11 `_G.WCWin*` frames, `WCWindowStop`, `WCWindowMouseClose`, and (if Option A) `WCWindowState` by name / `K` cache; guard `SecureHandlerWrapScript` with a one-time flag (`w.secureWrapped`, `stop.secureWrapped`) so `wowsim load-all --again` never stacks duplicate secure wraps.
   - Install `w`, `w.FrameGlow`, `WCWindowStop`, and `WCBindCapture` script hooks via `WC.KeptHook`, and register `Gamepad.RefreshFrameFocus` via a stable `K` callback owner (unregistering/delegating cleanly on re-run) so stale file-local closures never linger after `dev-load`.
   - Companion's Settings `p.pad` dispatches through `WC.SettingsPage` methods so a `SettingsPage.lua` re-run (`SettingsPage.lua:939`) seamlessly rebinds to the newly built `page`.
5. **Visible cold Compendium work:**
   - `Checklist.C.Read()` keeps its `readJob` handle and opts into `WC.Background(..., combat = watched())` under the existing `WC.SLICE` headroom budget; hidden warmup and speculative prefetch remain paused in combat.

---

## 4. How every class of race from audits 1–4 is closed

| Race class (audits 1–4) | Structural cause removed | Why it cannot recur |
|---|---|---|
| Hover `OnEnter` leaks bindings; no secure `OnHide` (R1 #1) | Per-tab/grip `OnEnter` wraps deleted; secure `w` `OnHide` clears all 11 keys | Only the single window focus hinge binds/clears; `WCWindowStop` is mouse-unreachable. |
| Late `PLAYER_REGEN_DISABLED` leaks `WCRowKeys`/window/menu overrides (R1 #2, R2 #1, R3 #1) | Secondary Companion owners deleted; standalone `Rows.lua` owns protected `WCRowKeyOwner` with `[combat]` `ClearBindings()` | Both Companion (`w`) and standalone `WowCompanionSettings` (`WCRowKeyOwner`) clear securely on lockdown/hide. |
| Fight exit erases open drawer's bindings when regen beats driver (R4 #2) | Combat-entry/exit binding swap deleted | `w` keeps the same 11 bindings across fight exit; zero combat-boundary binding swaps. |
| Hidden Settings row or stuck Chat tab cursor (R1 #2, R4 #1) | Container-level `WC.MarkIgnored` on every direct non-stop child of `w` | `WCWindowStop` is the sole focusable descendant of `w` by construction and never hides. |
| Anchor clobber on `Errands -> Counter` or deferred `SetCursorAnchor` (R2 #6, R3 #5) | Permanent build-time anchor (under `WC.AfterCursor`) to unprotected `w.cursorAnchor` + `anchorOwner` gating | Zero runtime `WC.SetCursorAnchor` calls; `clearAnchor` checks `anchorOwner == p`. |
| `ActionBarEditFrame` / `UIParent:Hide()` breaks bindings or protects Blizzard frame (R3 #2, R4 #3) | Blizzard-frame watchers deleted | Zero addon children on Blizzard frames; Option B `OnLeave` tracks `SmartNavigation:OnHide()` directly. |
| Controller -> Mouse -> Controller mid-fight swallows 11 keys (R2 #2, Design F2) | Option B binds on `WCWindowStop` `OnEnter`/`OnLeave`, which `SmartNavigation:UninitializeGamepad()` clears via `HideCursor()` -> `SelectButton(nil)` | Cleared synchronously on Mkb transition (verified in Check 0 Probe 1B; Option A fallback documents Minus tap workaround). |
| Interrupted destructive hold completes on quick refocus (R2 #2, R3 #3) | Synchronous `onFocusLost` on `WCWindowStop:OnLeave`, `w.FrameGlow:OnHide`, `w:OnHide`, and `Gamepad.RefreshFrameFocus` | Cancels holds, repeats, `K.armed`, `K.pendingPress`, `LEGEND_HOLD`, and `pad.cancelHold()` synchronously in all owners. |
| Cold-combat reload crashes / drops `fightTap` / deferred marks (R2 #3, R2 #4, R3 #4, Design F7) | `initWindow` & `ItemView.Prepare` gated on `WC.AfterCursor`; `wake()` drains before `COMBAT_CHANGED(false)` | All protected frames, marks, and permanent anchor complete synchronously once lockdown and `Combat` restriction are clear. |
| Post-build parented `CreateFrame`, 6 `MenuUtil` sites, stuck late drag, stale `Open in Settings`, orphaned Copy box (R1 #3–#6, R2 #5, R3 #6, R4 #4–#6) | `WC.ChildFrame`, all 6 menu sites routed to `WC.ShowMenu`, persistent `pendingStop`, live `off()`, window-owned `hideCopy` | All six menu sites verified; late `AddTab` deferred; `Copy` closes on combat/hide. |

---

## 5. What gets removed when we implement this

Following the standing rule to remove code first:
- `WCWindowFightUp/Down/Left/Right/Cross/Back/Square/Triangle` parallel combat buttons and `WindowKeys`' separate out-of-combat `bind()`/`keyMap()`/`WCWindowMove*`/`WCWindowScroll*`/`WCWindowView*`/`WCWindowCross`/`Circle`/`Square`/`Triangle` buttons (replaced by the single 11-button `WCWin*` set).
- `WCOverrideKeys` and `WC.Keys` / `WC.KeyOwner` layering in `Engine.lua`.
- `Jobs.lua`'s `WC.Keys("jobs", ...)` binding layer and duplicated combat vs free-play legend branch (moved into `chat.pad` and one unified legend updater).
- `WCConvMenuPick`, `WCBookPress`, `WCToolCross*`, `WCToolHold*` (replaced by the single `WCWinCross` button).
- `WCWindowModeWatch` and all `GamepadMainActionBarFrame` / `GamepadReticle` handling.
- `WC.HoldsCursor` and the alpha-0 hidden-Settings workaround in `Window.lua` (keeping `WC.AfterCursor` in `Engine.lua` for cold-combat reload gating).
- `CloseButton`'s `OnClick`/`Hide`-hook workaround and `WCWindowMouseClose`'s `[combat]` visibility state driver (if Check 7 passes with a single always-shown secure close button).

---

## 6. Live checks — starting with Check 0 (pre-rewrite gate)

Follow the single-client-per-install rule (`CLAUDE.md:359`) for every check so `Logs/taint.log` and `WowCompanionAgentDB.blockedNotices` do not collide.

### Check 0 (RUN FIRST — gates the full rewrite): Minimal live probe of Finding 1 & Option B (`tools/combat_probe.py`)

Run directly on the live Forever 1.60.1 client (controller enabled, one client on this install, no addon reinstall needed). Commands run from the repo root (or with the worktree path to `tools/combat_probe.py`):

#### Part A — Probe Finding 1 (`WCWindowState` child of `WowCompanionLog.FrameGlow`)
1. Open the Companion window once (out of combat) so `WowCompanionLog` is built.
2. In WoW chat: `/console taintLog 1`
3. Capture baseline taint audit:
   `python -I tools/guard.py tools/taint_audit.py --out before-1a.txt`
4. Install Probe 1A on the real `WowCompanionLog.FrameGlow`:
   `python -I S:\wc-worktrees\combat-window\tools\combat_probe.py install-1a`
   Record the printed `before` and `afterInstall` values (`glowProt`, `nineProt`, `glowSec`, `focSec`, `blocked`).
5. Pull one easy mob and stay in combat through steps (a)–(g):
   - **(a) Open & focus in combat:** Minus tap to open `WowCompanionLog`; press **Square (`PAD3`)** twice.
   - **(b) Focus toggle:** Press Focus button to gameplay; press **Square** (gameplay); press Focus button back to `w`; press **Square** twice.
   - **(c) L2/R2:** Open Bags, L2/R2 to Bags, press **Square**, L2/R2 back to `w`, press **Square**.
   - **(d) World click:** Left-click the 3D world (`SetUIFocusState(false)`), then refocus `w` and press **Square**.
   - **(e) Alt-Z:** Press `Alt-Z` twice while `w` is focused in combat; press **Square** after UI returns.
   - **(f) Controller -> Mouse -> Controller (Finding 2):** Move/click the mouse until Blizzard's action bars switch to Mkb (`INPUT_DEVICE_INTERFACE_TRANSITION`) while `w` stays open; then touch the controller (stick/button + **Square**) in the same fight and note whether `PAD3` is swallowed.
   - **(g) Close in combat:** Close `w` with Minus tap (or `X`), press **Square** once before combat ends, then finish/drop the mob.
6. Out of combat (before `/reload`), read the probe log and run the post-audit:
   - `python -I S:\wc-worktrees\combat-window\tools\combat_probe.py read-1a`
   - `python -I tools/guard.py tools/taint_audit.py --out after-1a.txt`
   - Diff `before-1a.txt` vs `after-1a.txt`.
7. In WoW chat: `/reload` (flushes `Logs/taint.log` and resets `WowCompanionLog` cleanly). Inspect `Logs/taint.log` for any `FrameGlow`, `NineSlice`, `StartFocus`, `EndFocus`, `RefreshFocus`, or `ADDON_ACTION_BLOCKED` entries.

#### Part B — Probe Option B (`WCWindowStop` `OnEnter`/`OnLeave`, zero `FrameGlow`/`NineSlice` protection)
8. After the `/reload` from Step 7, capture baseline taint audit:
   `python -I tools/guard.py tools/taint_audit.py --out before-1b.txt`
9. Install Probe 1B (builds clean `WCProbeStopWin` with `ButtonFrameTemplate, GamepadBaseDialogTemplate, SecureHandlerStateTemplate`, `Style.NoPortrait`, container-level `MarkIgnored`, and sole `1x1` `SecureFrameTemplate` stop `WCProbeStop` with `EnableMouse(false)`):
   `python -I S:\wc-worktrees\combat-window\tools\combat_probe.py install-1b`
   Verify printed `glowProt=false`, `nineProt=false`.
10. Quick out-of-combat check before pulling: press **Square (`PAD3`)** once on `WCProbeStopWin` and run `read-1b`.
    - If `enters >= 1` and `clicks >= 1`: keep `EnableMouse(false)`!
    - If `enters == 0` (`EnableMouse(false)` suppressed `FocusEnter`): run `python -I S:\wc-worktrees\combat-window\tools\combat_probe.py enable-1b-inset` (switches to `EnableMouse(true)` + `SetHitRectInsets(1, 1, 1, 1)`), wave the mouse over `WCProbeStopWin`'s bottom-left corner while unfocused to confirm zero hover triggers, then refocus with controller and confirm `enters >= 1`.
11. Pull one easy mob with `WCProbeStopWin` already open and focused, press **Square (`PAD3`)**, **D-pad Up (`PADDUP`)**, **Cross (`PAD1`)**, **L1 (`PADLSHOULDER`)**, and **Circle (`PAD2`)** in combat (verifying all 5 win over `SmartNavigation`), then run steps **(b)–(f)** and close `WCProbeStopWin` in step **(g)** by clicking its `X` (`WCProbeStopX`) before dropping combat.
12. Out of combat (before `/reload`):
    - `python -I S:\wc-worktrees\combat-window\tools\combat_probe.py read-1b`
    - `python -I tools/guard.py tools/taint_audit.py --out after-1b.txt`
    - Diff `before-1b.txt` vs `after-1b.txt`, then `/reload` and inspect `Logs/taint.log`.

**Pass / decision criteria from Check 0:**
- **Choose Option B (`WCWindowStop` `OnEnter`/`OnLeave`)** if Probe 1B has `blockedDelta == 0`, clean `taint.log` & `taint_audit` diff, `glowProt == false`, `nineProt == false`, zero mouse-hover false triggers, all 5 test keys win in combat, AND Step (f) Controller -> Mouse -> Controller clears all bindings (`pad3 == ""`) via `SmartNavigation:UninitializeGamepad()`.
- **Choose Option A (`WCWindowState` on `w.FrameGlow`)** only if Probe 1B fails a requirement AND Probe 1A has `blockedDelta == 0`, clean `taint.log` & `taint_audit` diff, and clean `StartFocus`/`EndFocus` across (a)–(e)+(g).
- **Stop and re-derive** if neither passes cleanly.

---

### Post-implementation live verification checks (Checks 1–8)

1. **Mouse switch & round-trip in combat (Finding 2):** Distinguish plain pointer motion from actual `INPUT_DEVICE_INTERFACE_TRANSITION` (`C_InputInterfaceStyle.GetCurrentStyle()`). Verify Controller -> Mouse -> Controller within the same fight while `w` stays open; inspect `GetBindingAction("PAD1", true)` and confirm gameplay pad buttons work without swallowing (or document Option A Minus-tap clear if Option A was selected).
2. **`WCWinCross` in combat and free play (Finding 3):**
   - In combat: open Errands and Chat panel; tap doors (`down`), hold **Remove errand** (`down` -> hold -> `up`), interrupt a hold with focus change; verify zero `ADDON_ACTION_BLOCKED` and zero `taint.log` entries.
   - Out of combat: verify Counter buy/post/cancel holds (`WC.Press`), Mail send/COD holds, the errand's collection press, Panel `Reload UI` + cost holds, Compendium `Target and mark`, and **door-down -> row-1-macro-up non-misfire** (opening a detail page whose row 1 is `Target and mark` must not fire on button release).
3. **Binding precedence in combat (Finding 2):** While `w` stays focused in combat, test all 11 keys across: focus gameplay -> focus `w`, L2/R2 to Bags and back, Blizzard popup open/close, form/stance/bar switch, and Alt-Z (`UIParent:Hide()`/`Show()`); inspect `GetBindingAction(key, true)` for all 11 keys before regen, and verify gameplay bindings match baseline after leaving focus.
4. **Live cursor & held-item tracking on unprotected `w.cursorAnchor`:** Assert `w.cursorAnchor:IsProtected() == false`. Cycle `Chat -> Compendium -> Errands -> Counter` and step rows in combat (including with an item held on the cursor); verify zero `SecureHelper` notices.
5. **Settings tab & standalone `WowCompanionSettings` (Finding 4):**
   - Inside Companion Settings: test `WCBindCapture` capturing `L1`, `R1`, `PAD1`, `PAD2`, and D-pad without triggering `WCWin*`; verify bronze pointer stays visible on `fact` rows in Status; test controller dropdown opening via `ConvMenu` (`WC.ShowMenu`), slider/dropdown left/right stepping + legend prompt, scroll-into-view, and `Page.ScrollTo`.
   - Standalone `WowCompanionSettings` (Options > AddOns and dictation-only `agent = "off"`): verify `WC.RowStop` navigation, `WCRowKeyOwner` left/right stepping, and clean secure `ClearBindings()` on late combat entry.
6. **Cold mid-fight `/reload` (Finding 7):** `/reload` during an easy fight, record `C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.Combat)` at `PLAYER_REGEN_ENABLED`, wait for both lockdown and Combat restriction to clear, open Companion with Minus, verify `WCTalkKey`, `WowCompanionLog`, `WCWindowStop`, `WCWinCross`, `ItemView`, and Compendium all work, then enter a second fight after recovery.
7. **Always-secure mouse close (`WCWindowMouseClose`, Finding 5):** Test a single always-shown `SecureHandlerClickTemplate` close button (`self:GetParent():Hide()`) out of combat against `StandIn` (AH/mailbox) and side-by-side left panels, and in combat under lockdown.
8. **Transitions, `/wc mousepreview`, `taint_audit`, and live `dev-load` (Findings 1, 7, 8):**
   - Pull a mob from an active Settings slider/dropdown row: verify `SmartNavigation.currentButton == WCWindowStop`, tab switches cleanly to Chat, and `PADDLEFT`/`PADDRIGHT` are clean after Minus/X close before regen.
   - Turn `/wc mousepreview` ON, then enter combat: verify mouse preview turns off cleanly without `w:EndFocus()` taint and all 11 combat bindings work.
   - Run `taint_audit.py` before/after full test session, run live `dev-load` of `WindowKeys.lua` + `SettingsPage.lua`, and flush/inspect `Logs/taint.log`.
