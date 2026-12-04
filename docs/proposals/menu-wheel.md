# The menu wheel: Wheels replaces Blizzard's plus/menu radial (asked 2026-12-04)

The player: plus (the pad's menu button, Blizzard's OPENRADIAL, `GamepadMode.OpenRadial`,
Blizzard_Gamepad/Bindings.xml, binding context GamepadModeInGameCore) opens a Wheels wheel
instead of `GamepadRadial`. Everything Blizzard's wheel does moves over; then they put
whatever they like on it. Blizzard's wheel stays in the game, only not on plus (undoable).

## What they said to keep or drop
- Shoulder paging: ours already pages (`paged = true`).
- Emote page (d-pad up): drop. "Don't worry about emotes"; a player may put emotes on it.
- **D-pad down stays**: sit by default; on Group Finder, the queue menu (leave queue).
  Their queue time read by hovering Group Finder must survive (QueueStatusFrame shown on hover).
- Buffs and Chat must be done the secure way, never from our insecure code (taints the
  focus manager). Game Menu likewise.

## Blizzard's slices (GamepadRadial.lua, this build), pages left/centre/right
- left: lfd, legacy, store, guild, social, buffs, tracking, collections
- centre: bags, professions, character, talents, map, chat, menu, spellbook
- right: time, calendar, pvp
Micro-button slices are `button:Click()`: ours is a macrotext `/click <MicroButton>`
slot (secure). Others are one function (ToggleBackpack_Combined, ToggleCalendar,
TimeManager_Toggle, C_PvP.TogglePVP, ToggleFriendsFrame, Tracking:OpenMenu): each needs
a clickable button or slash (/click GameTimeFrame, /pvp, ...), to be checked.

## To measure before building (reads run under a map restriction since 2026-12-04)
1. Which key plus is (PADFORWARD / PADSOCIAL / ...), and whether a SetOverrideBindingClick
   on it beats the OPENRADIAL binding in its GamepadModeInGameCore context, with the UI
   focused and not.
2. Each micro button's global name in this build (PlayerSpellsMicroButton? LegacyMicroButton).
3. A secure route for Buffs (`BuffFrame:SetGamepadFocus`), Chat (OpenChat) and the Game
   Menu (`/click MainMenuMicroButton`?), each tested for focus-manager taint.
4. Hover hooks in Ring.lua for Group Finder's queue tooltip; d-pad down while open.

## Measured 2026-12-04
- Plus is PADFORWARD (OPENRADIAL's only key). SetOverrideBindingClick on it from a
  SecureActionButton wins: 15/15 presses reached ours, GamepadRadial OnShow 0 times.
- Micro buttons present: Character, Profession, PlayerSpells, Spellbook, Talent, QuestLog,
  Guild, LFD, Collections, EJ, Store, MainMenu, Legacy; MainMenuBarBackpackButton,
  GameTimeFrame. No Socials/Friends/PvP micro button: those slices need another route.
