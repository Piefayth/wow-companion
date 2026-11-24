# Our bars' buttons, drawn by us

Built 2026-11-24 (`addon/SimpleController/Buttons.lua`).

## What breaks

The suite's bars (Bars' chord bars and extras, their greyed rows in Blizzard's
editor, the core editor's bar pairs) are `GamepadActionBarTemplate` frames our code
creates. Each button's OnLoad, running as our code, puts it in Blizzard's shared
action-button tables: `ActionBarButtonEventsFrame.frames`,
`ActionBarActionEventsFrame.frames` (keyed by the frame), the update, range and
usable lists. Blizzard's loops over them are plain `pairs`
(Blizzard_ActionBar/Shared/ActionButton.lua:230, 320). Reaching one of ours taints
the rest of that loop, so Blizzard's own buttons after it store state as ours: at a
cast, `isCastingAnimFillingFromRight` (Blizzard_GamepadActionBars/ActionBarButton.lua:604).
The next shoulder press in a fight reads it (:357) while resizing the bar, and the
bar switch, its SetSize/SetPoint and the cast are refused (taint.log 14:58:52).

Taking our buttons back out of the lists (tried: a `Buttons.lua` in Bars, then the
core) is our code writing Blizzard's tables, and the range and usable tables a
button of ours made for a slot stay ours: the taint moved, it did not leave.

## Why sessions differed

A `pairs` order over frames is new each reload, and only the first of ours in it
matters: every Blizzard button after it is tainted. One of ours already loses about
half the time; a session stayed clean only where no button after ours held a spell
cast in that fight before a shoulder press.

## The design

Every button of ours that shows an action is built on the base `ActionButtonTemplate`
(it joins no list: `BaseActionButtonMixin_OnLoad`; LibActionButton's base too) and
none of the action-bar templates over it, display only: pressing is already the
cast buttons' job (`SecureActionButtonTemplate`, Bars.lua, Extras.lua), untouched.
It wears Blizzard's art (atlases set on textures of ours: shapes, borders, pushed,
the focus glows) and keeps itself current from its own event frame:

- icon `C_ActionBar.GetActionTexture`, count `GetActionDisplayCount`;
- cooldown: `C_ActionBar.GetActionCooldownDuration` into a Cooldown of ours,
  `SetCooldownFromDurationObject` (charges: `GetActionChargeDuration`);
- usable and out of mana tint (`IsUsableAction`), range (`IsActionInRange`),
  current/auto-repeat (checked art);
- proc glow drawn by us (never `ActionButtonSpellAlertManager`, Blizzard's shared one).

The small/big layouts and the press drop already come from measurements and
animations of ours; they read our buttons' sizes instead of the template's. The
editor's art (glow, nonBindable, greyed) moves onto the same buttons. One file in
the core (`Buttons.lua`, `SimpleController.ActionButton`), used by the editor and
Bars; Bars' and Extras' template CreateFrames and every use of
`actionButtons`/`CollapseActionButtons`/`ExpandActionButtons`/`HideButtonIcons`/
`UpdateAction` on our frames go.

## Measured

The extras first, then every bar: the taint audit found our buttons in none of
Blizzard's lists or bars (165 entries of Simple Controller: Bars before, its 11
settings after), the shoulder switch and casts in a fight refused nothing, and the
cooldowns show (with their numbers, which Blizzard's gamepad buttons hide). A
dungeon's secret cooldowns are the test left.
