# The icon picker with a controller (Simple Controller core)

Status: designed from Blizzard's source (build 1.60.1.70862), nothing built. The
player asked for it on 2026-11-29: "the macro form I care about". One template,
`IconSelectorPopupFrameTemplate` (Blizzard_SharedXML/Mainline/SharedUIPanelTemplates),
serves five forms: the macro form (`MacroPopupFrame`), the gear set form
(`GearManagerPopupFrame`), the bank and guild bank tab forms, and transmog's.

## What is broken, from the source

- With the controller on, `InitializeGamepad` hides OK and Cancel. Their stand-in is
  a footer (Cross select, Triangle confirm, Circle exit) that only
  `GiveGamepadFocus` shows, and only the transmog window calls it.
- `SetupGamepad` marks the whole form as a sub-section
  (`SmartNavigation_MarkFrameSubSection`). The cursor moves only in the active group
  (`GetActiveGroup`: the focused group, else the main one), and a sub-section becomes
  the focused group only through `EnterFocusGroup`. That needs secure code
  (`EnsureIsSecure`), and it is reached only by `GiveGamepadFocus` or by a mouse click
  (`FrameControlsManager:OnGlobalRegionMouseDown` → `TrySelectButton`). Neither
  `EnterFocusGroup` nor `TrySelectButton` is one of SecureHelper's wrapped calls.
  **So no code of ours can put the cursor into their icon grid.** A wrapped
  `SetTargetButtonForFrame` could place the cursor on a grid icon, but the d-pad would
  then move in the main group, out of the grid.
- Submitting works: the name box has the keyboard focus (`OnShow` → `SetFocus`), and
  its Enter (`OnEnterPressed`) runs the form's `OkayButton_OnClick`. Nothing shows
  that this happened. That is how the player once made a set "and you can't tell".
  (Keyboard route, refused as a fix 2026-11-29: see the section below.)
- Escape in the name box (`OnEscapePressed`) cancels the form.

## Measured with the player (2026-11-29)

- Check 1: once the form opens the name box holds the keyboard focus and the pad
  cannot leave it. Nothing in the form can be reached by the d-pad.
- The cursor never reaches New Set either (controller-census.md, S5).
- **Never through the on-screen keyboard** (the player, 2026-11-29): the form must
  work by pad alone, the keyboard only for typing. The fix is in the form: the pad
  leaving the name box, reaching the grid, and an OK.

## The design

Every form's OK reads the chosen icon from the preview's texture, not from Lua:
`SelectedIconButtonMixin:GetIconTexture()` is `self.Icon:GetTexture()`. The macro
form's `OkayButton_OnClick` then calls `CreateMacro`/`EditMacro` with it, and the gear
form calls `CreateEquipmentSet`/`ModifyEquipmentSet`.

- **A picker of ours beside their form.** It is a grid of the same icons, from our own
  `IconDataProviderMixin` object (the extra type each form uses: Equipment for gear,
  none for macros), navigable by the controller.
- **Choosing writes only their art.** Choosing calls
  `<form>.BorderBox.SelectedIconArea.SelectedIconButton.Icon:SetTexture(fileID)`.
  Their art is not state (game-code-rules: a texture set changes no Lua value,
  measured 2026-11-12). Their `OnShow`/`Update` sets the preview first, so ours comes
  after.
- **Saving is theirs.** ~~The player's own Enter in the name box~~ (refused
  2026-11-29: the keyboard never saves, chooses or leaves a box), or a real press of
  their hidden OK through a secure button of ours (`type=click`, `clickbutton` = their
  `OkayButton`; it has no global name, so `/click` cannot reach it). `EditMacro` then
  runs inside Blizzard's own secure click. Ours calling it would taint the bars
  (taint-model.md, measured 2026-11-24), and that is why ours never saves a macro.
- **Feedback.** A notice of ours (`SimpleController.Say`) when the set or macro is
  saved, from `EQUIPMENT_SETS_CHANGED` / `UPDATE_MACROS`.

## To measure in game before building (the player at the form)

1. With the gear set form open and the name box focused, does the pad still move
   SmartNavigation's cursor? How does the player leave the box without Escape
   cancelling the form?
2. Does a window of ours shown with the form take the controller's focus, and does the
   focus button cycle between it and theirs?
3. `Icon:SetTexture` on their preview, then their OK (~~their Enter~~, refused): is the set or macro saved with
   that icon? `python -I tools/guard.py tools/taint_audit.py` before and after.
4. A secure `type=click` press on their hidden `OkayButton`: does `Click` fire on a
   hidden button?

Then the picker's look is drawn as options side by side (the profile's terms). The
grid is Blizzard's own icon buttons, so the choice is about the frame around it.

## Pad-only, from the source (2026-11-29)

Source: docs/wow-ui-source, Forever 1.60.1, game type camelot. (S) = read in the
source, (M) = measured in game, (U) = unmeasured. Paths are under `Interface/AddOns/`.

The player's constraints (2026-11-29): the pad alone; the on-screen keyboard only for
typing, never to save, choose or leave a box; no global key bindings; never the sticks;
Blizzard's focus cycle (focus button between character and menus, shoulders between
menus) is kept as it is; no writes to Blizzard frames' Lua state; no `hooksecurefunc` on
`C_` APIs; pad bindings only while our window has focus, and only the ones Blizzard's
focused windows take. **The keyboard idea (Enter in the name box saves) is refused.**

### 1. The name box, the footer, and gamepad focus

- `EnsureIsSecure` (Blizzard_GamepadSmartNavigation/SmartNavigation.lua:74-88) accepts
  only `issecure()`. Unlike the wrapped calls, it has no out-of-combat exemption (S).
- Wrapped calls (SecureHelper.lua:26-28 validate = `issecure() or` out of combat; the
  body runs secure, :79-127) include ShowCursor :394, HideCursor :411,
  SelectFirstButton :966, SetTargetButtonForFrame :1004-1015, HandlePanelOpen
  :1754-1771 and RefreshButtonGroups :1773-1797. **Not wrapped:** EnterFocusGroup
  :1881-1914, LeaveFocusGroup :1916, SelectButton :649 and TrySelectButton :579-647 (S).
- Gamepad focus comes from `IconSelectorPopupFrameTemplateMixin:GiveGamepadFocus`
  (Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.lua:2065-2089), which calls
  EnterFocusGroup and shows the footer (PAD1 select, PAD4 confirm, PAD2 exit;
  SetupGamepad :2091-2103). Its only caller is Blizzard_Transmog.lua:946-971 (S). The
  only other route into EnterFocusGroup is a real mouse click
  (FrameControlsManager.lua:708-722 → TrySelectButton) (S). **No secure or allowed
  path of ours gives their form gamepad focus.**
- An EditBox's keyboard focus does not stop override bindings. The bag search footer
  (Mainline/ContainerFrame.lua:3387-3424) binds Circle to `ClearFocus()` while the box
  has focus, and the chat footer's PAD1 Send (Mainline/FloatingChatFrame.lua:137-145,
  :214-228) works through edit focus (S). ChatSend.lua relies on this (M, 2026-11-28).
  So "no pad button did anything" is not explained by the source. Possible causes (U):
  an overlay keyboard (Steam) taking the pad, or CharacterFrame not being the focused
  frame. Measure, with the form open: `GetCurrentKeyBoardFocus()` and
  `GetBindingAction("PADDUP", true)`. Do not use DumpGamepadBindings*: it prints or opens
  ScriptErrorsFrame, which taints.
  (M 2026-11-29, form opened by mouse, box empty: keyboard focus is
  `GearManagerPopupFrame.BorderBox.IconSelectorEditBox`; the d-pad, PAD1 and PAD2 are still
  Blizzard's cursor (InputFunctionBindingButton_*); PAD3/PAD4 `CLICK :LeftButton`; the
  shoulders are CharacterFrame's tab buttons. So the box does not swallow the pad: the
  cursor stays in CharacterFrame's groups, and the form (its own sub-section) is not in
  them. OK hidden and disabled (empty name), Cancel hidden; 80 grid buttons built.
  This supports B: joining the form's sub-section to the cursor.)

### 2. Why the cursor skips New Set

- `PaperDollFrameNewSet` (Camelot/PaperDollFrame.xml:474-553) is a static child of the
  pane, so it is in the main group. RefreshButtonGroups will not change that (S).
- The pane's InitializeGamepad (Camelot/PaperDollFrame.lua:2847-2862) hides EquipSet and
  SaveSet, then re-anchors the ScrollBox to `CharacterFrame.InsetRight` with height 352.
  `InsetRight` is defined only in Mainline/CharacterFrame.xml:293; in Camelot the anchor
  gets nil (S). The likely cause is that the ScrollBox then covers New Set's place, so
  New Set is not "down" of the last set (IsButtonValid :1207-1248, Navigate :1472-1580)
  (U). Measure: `ScrollBox:GetPoint(1)` and the rects of ScrollBox and NewSet.
  (M 2026-11-29, sheet closed: `CharacterFrame.InsetRight` is nil; the ScrollBox's
  only point is TOPLEFT to nil (the screen) +4,-5. No pad override bindings at rest.)
  (M 2026-11-29, sheet open on gear sets: the ScrollBox is anchored to the pane,
  TOPLEFT +5,-8 and BOTTOMRIGHT -22,+88; rect bottom 688. Rows at y 952 and 906 (2 sets).
  NewSet 1612,650 180x34, top 684: **no overlap, so the covering theory is refuted**;
  the gap from the last row is ~222 px. Pad overrides with the sheet open: d-pad and
  PAD1/PAD2 → InputFunctionBindingButton_*; PAD4 → `CLICK :LeftButton` (a nameless
  button). Why Navigate skips NewSet is still unknown (U): next read is the button
  groups / sub-section of NewSet vs the rows.)
- Allowed fixes: a DOWN jump override with a frame value, through the sanctioned
  setter (Utility.lua:14-16 and :18-42; ~:415-420), out of combat and re-applied after
  `PaperDollEquipmentManagerPane_Update` (a global, not a `C_` API); or a secure
  `/click PaperDollFrameNewSet` from a row of ours (U for both).

### 3. Why the secure `type=click` did not fire

- `/click Name [button] [down]` defaults to down=false
  (Blizzard_ChatFrameBase/Shared/SlashCommands.lua:726-742) (S).
- SecureActionButton_OnClick (Blizzard_FrameXML/SecureTemplates.lua:791-826) acts only
  on the down edge when `useOnKeyDown` is true, and that falls back to the
  ActionButtonUseKeyDown CVar, which the player has at 1 (S, M). The up edge alone was
  ignored.
- `SECURE_ACTIONS.click` (:557-563) needs `clickbutton` to be a frame object; a name
  string errors (S).
- Correct setup: `/click OurButton LeftButton true` (as ChatSend does), or
  `SetAttribute("useOnKeyDown", false)`, with `SetAttribute("clickbutton", frameRef)`.
  For New Set alone, `/click PaperDollFrameNewSet LeftButton true` needs no button of
  ours (U).

### 4. ForceTaint_Strong

- It appears nowhere in the Lua source; it is a C-side label for code that is tainted
  by origin: loadstring, module code, the player's macro `/run` (taint-model.md:72,
  controller-complaints.md:251-252) (S).
- The insecure `/run OkayButton:Click()` ran OkayButton_OnClick and Hide/OnHide
  (SharedUIPanelTemplates.lua:1886-1900, :1997; Camelot/PaperDollFrame.lua:2746-2837)
  tainted. That wrote form fields, the file-local `IconSelectorPopupFramesShown`, and
  `PaperDollFrame.EquipmentManagerPane.selectedSetID`, all tainted. CharacterFrame's code
  read them later (ToggleCharacter / CharacterFrame:Show) (M for the taint, S for the
  path). Hence every press of their buttons must be a secure click, never `/run`.

### 5. Designs, ranked

**A (first): a window of ours beside their form.**
- It is a menu in Blizzard's focus cycle, reached with the shoulders. Shown from a
  HookScript OnShow post-hook on the form, out of combat, via WC.ShowPanel
  (addon/WowCompanion/Engine.lua:150).
- The d-pad walks our icon grid. Cross (bound to the page's secure button while
  our window has focus, as a page's pad.crossButton is: WindowKeys.lua) sets their preview `Icon:SetTexture(fileID)` (art only).
- The Save and Cancel rows are SecureActionButtonTemplate `type=click`, with
  `clickbutton` = `<form>.BorderBox.OkayButton` / `.CancelButton` (frame refs;
  SecureUIPanelTemplates.xml:106-123 gives them no global names), registered AnyDown.
  Gear: a "New set" row clicking `PaperDollFrameNewSet`. Macros: rows for
  MacroNewButton / MacroEditButton (Blizzard_MacroUI.lua:328-338).
- Typing stays in their name box with the keyboard, and only typing.
- Measure: (a) pad override bindings fire while their box has focus; (b) a secure
  Click on the hidden but enabled OkayButton fires (OnTextChanged keeps it enabled
  only with text, SharedUIPanelTemplates.lua:2158-2179); (c) SetTexture then their OK
  saves that icon; (d) taint_audit before and after; (e) the focus cycles between our
  window and CharacterFrame / MacroFrame; (f) how the player enters and leaves the
  name box by pad (ClearFocus / SetFocus on their box are widget calls; their taint is
  unmeasured).

**B: Blizzard's own grid, joined to the main group.**
- Clear the form's sub-section key through the sanctioned setter
  (`MarkFrameSubSection(frame, nil)`, Utility.lua:106-109, a secure write out of
  combat), then call the wrapped RefreshButtonGroups. Their grid becomes reachable, and
  their own Click selects icons. Save and Cancel still come from A's window.
- Measure: taint; grid scrolling (scroll-frame buttons need their centre in the scroll
  rect, :1207-1248); whether the cursor reaches the grid from the sheet.

**C (last): our own form, gear sets only.**
- Our own name box and grid, saving through `C_EquipmentSet.CreateEquipmentSet`.
  Macros cannot do this: EditMacro from our code taints the bars (taint-model.md, M
  2026-11-24). Whether the gear set calls are safe from our code is unmeasured.

### 6. Source read for design B (2026-11-29, after the live reads)

- Blizzard built gamepad support into the form itself: `SetupGamepad` marks it a
  sub-section and makes a footer (Cross select, Triangle confirm, Circle exit), entered
  by `GiveGamepadFocus` (SharedUIPanelTemplates.lua:2065-2103). **Camelot never calls
  it**: GearManagerPopupFrameMixin:OnShow (Camelot/PaperDollFrame.lua:2748-2766) only
  sets the edit box focus. Only Mainline Transmog calls it. So the form is cut off by a
  Blizzard gap, not by the box (matches the live read, section 1).
- `GiveGamepadFocus` needs EnterFocusGroup, which needs issecure(): not callable by us.
- `smartNavigationFocusKey` is a registered key (Utility.lua:25) with the default
  validate, issecure() or out of combat (SecureHelper.lua:27, :136). So
  `SmartNavigation_MarkFrameSubSection(GearManagerPopupFrame, nil)` out of combat is
  sanctioned. FindButtons then walks the form as part of PaperDollFrame (its parent,
  PaperDollFrame.xml:948) into the main group, after the wrapped RefreshButtonGroups.
  The grid's buttons are in a ScrollBox, so they land in a scrollFrames list (U whether
  they navigate and scroll).
- Their icon pick is their own: Cross is SmartNavigation.Click on the grid button,
  which runs the selector's own callback (OnShow :2760-2765).
- OK and Cancel are hidden by InitializeGamepad (:2105-2110) because the footer was meant
  to replace them. Save stays a secure click of ours on the hidden OK (section 3).
- The form's footer bindings stay unactivated (its activation is in GiveGamepadFocus).
- Still open (U): why New Set is skipped (not overlap, measured); whether the mark taints
  CharacterFrame; when to apply it (OnShow post-hook, out of combat) and whether it must be
  cleared on hide.

### 7. Research for the test (2026-11-29, offline)

- **The mark is a clean write.** From insecure code, SetSecureValue goes through the
  helper's attribute handler, which validates (out of combat) and writes `obj[name]`
  from secure code (SecureHelper.lua:45-77, :144-158). The value is nil (ToOptionalString),
  so nothing tainted is stored. RefreshButtonGroups is wrapped (:1773-1796); called with
  no panel it rebuilds the active panel (CharacterFrame). Our args are none, so nothing
  of ours is carried in. (S; taint still to be measured.)
- **Cross is a secure click.** SmartNavigation:Click → PerformClick calls MouseDown and
  MouseUp through SecureCallOptionalFunction (SmartNavigation.lua:1639-1653). So once a
  button is reachable, Cross on it is a real click from secure code: their icon buttons
  and New Set run untainted. Our Save is a SecureActionButtonTemplate `type=click`,
  `clickbutton` = the OkayButton frame, registered AnyDown and AnyUp. Cross does both
  edges, so it fires whatever ActionButtonUseKeyDown is (S). It has to sit in
  CharacterFrame's tree (parented in the form) for FindButtons to see it (U: taint of our
  child in their walk; FindButtons only reads keys and GetScript under securecall).
- **The name box is reachable too.** CanFocusFrame takes EditBoxes (Utility.lua:263), so
  the cursor can land on the name box once the form joins. U: how Circle leaves it
  (AttemptClose may close the form instead).
- **The grid scrolls like the set list.** The icon ScrollBox has a ScrollTarget, so
  FindButtons makes it a scrollFrames entry. Navigate → HandleScroll scrolls it, the same
  path the gear set list uses. Off-screen icons are invalid until scrolled (IsButtonValid
  centre-in-rect :1207-1248) (S).
- **New Set: Blizzard left it unfinished.** Camelot/PaperDollFrame.lua:2942-2944 and
  :2984-2985 carry "FIXME ADD SUPPORT" for New Set by pad, and the New Set action is
  commented out. There is no ignore mark on it or its parents (CharacterFrame.lua:606-618).
  The geometry is fine (centre x 1702 vs row 1695, straight down). Why the cursor skips
  it is still U. Read 1 below says whether it is in the cursor's groups at all.

**Read 1 (read-only, sheet open on gear sets):** is NewSet in
`SmartNavigation.activeInfo.buttonGroups.mainGroup.buttons`, and what do
`SmartNavigation:IsButtonValid(NewSet)`, `SmartNavigation_IsFrameIgnored(NewSet)`,
`activeInfo.frame:GetName()`, the subGroups keys and the current button say?
**Change 1 (the player's press, out of combat, form open, taint check before and after):**
`SmartNavigation_MarkFrameSubSection(GearManagerPopupFrame, nil)` then
`SmartNavigation:RefreshButtonGroups()`. Then the d-pad into the grid, and Cross on an icon.
In the build this goes in a HookScript OnShow post-hook on the form, so the freshly
built grid buttons are found.

**Read 1 result (M 2026-11-29):** active panel CharacterFrame, no focus key. NewSet is in
the main group (131 buttons), valid, not ignored, no custom cursor anchor; parents
EquipmentManagerPane < PaperDollFrame < CharacterFrame. The form's sub-group
IconSelectorSection exists (9 buttons; the grid was not shown). Yet
`SmartNavigation:GetButtonInfoInDirection(setRow, DOWN)` returns CharacterFinger1Slot
(scaled distance ~527, angle 0.75) from both rows, while NewSet is straight below at
~167 scaled (row centre 1085,594, NewSet 1090,427; buffer 45°). By the shipped source
NewSet should win, so the live code or the sort differs from what we read (U). Next for
New Set: a DOWN jump override on the last set row to NewSet (sanctioned setter) or a row
of ours; not needed for the form test.

**Change 1 state (M 2026-11-29):** after the Join Form press, form open: the form's focus
key is nil, 9 form buttons are in CharacterFrame's main group, and the icon ScrollBox
is a main-group scroll frame (90 buttons). The current button was a grid icon; 0 Lua errors.
The player: after clicking New Set with the mouse, the icons have controller focus
"all on their own". U: whether that also happens without the press (a mouse click enters
sub-groups through TrySelectButton). Next: d-pad and Cross in the grid, then the taint audit.
**Grid test (M 2026-11-29):** the player walked the grid by d-pad and picked by Cross: it
worked. Preview 136006, selected index 144. issecurevariable true for the form's mode and
focus key, the pane's selectedSetID, SmartNavigation.activeInfo/currentButton, and the
selector's selectedIndex; 0 Lua errors. **Design B holds for picking.** Left: Save (a
secure click on the hidden OK, from a button the cursor reaches), New Set reach, the
mark applied by our code on form show, and whether a mouse New Set alone already does it.

### 8. Built, not installed (2026-11-29)

`addon/SimpleController/GearSetForm.lua` (in the core's .toc after GearSets.lua):
join on the form's OnShow (a frame later, out of a fight, gamepad UI only); secure
OK/Cancel stand-ins at Blizzard's places (type=click, AnyDown+AnyUp, OK's enabled state
followed); New Set by DOWN override from the last set row, UP back (hooked on the global
PaperDollEquipmentManagerPane_Update and the pane's show). luacheck, luaglobals, luarules pass.
To measure in game: (1) save a test set by pad; the icon picked is the one saved;
(2) taint audit after; (3) **opening the sheet in a fight still works**: our protected
buttons make the form, PaperDollFrame and CharacterFrame implicitly protected (bags
precedent: a protected child of ContainerFrameCombinedBags is fine); (4) New Set from the
last set; (5) the corner art (Blizzard swaps it to a button-less corner in pad mode).
