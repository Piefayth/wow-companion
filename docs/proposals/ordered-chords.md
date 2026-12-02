# Ordered chords

Status (2026-11-26): measured, designed, not built. Asked for by a player: L2 then R2
and R2 then L2 as two chords. The player: every chord, not only L2 + R2; Compact on and
off; where an order cannot be told, the settings say so; and never fall back to a bar
the player did not set up.

## What secure code hears (measured 2026-11-26, guided tests in game)

Secure code is never told a button went down. It hears frames of Blizzard's show and
hide (a secure proxy parented to one gets OnShow/OnHide, as the chord binder already
does), and each time it can read every button held (GetGamePadState). A press is
**heard** when it shows or hides one of those frames.

| | L2, R2 | L1, R1 |
|---|---|---|
| Compact on | always heard (left, right, bottom bar) | heard only while no trigger is held (targeting bars; both: the shortcuts bar); after a trigger, silent |
| Compact off, button prompts off | silent (every bar stays shown; only textures and sizes change) | always heard (targeting bars replace the top bar; both: shortcuts) |
| Compact off, button prompts on | heard: the active bar's prompt icons are frames (`ButtonIcon`, ShowButtonIcons in ActionBar.lua), shown on the bar each press picks (R2: right; then L2: bottom) | heard, after a trigger too (L2 then L1: the icons move to the top bar) |

Starters (paddles, stick clicks) are our own bound buttons: always heard. Same-frame
presses in 9 quick L2 + R2 tries: none; one pair 1 frame apart was told right.

## Which orders can be told

Each heard press carries a reading of everything held, and which frame changed says
which press caused it (Blizzard's rule: a trigger picks its bar, both the bottom one).
So a silent press is placed by the heard ones around it:

- silent, then heard: the heard one's reading has the silent one down: it came first;
- heard, then silent: the heard one's reading has it up: it came after;
- **two silent presses with no heard one between them: their order cannot be told.**

An order is tellable exactly when no two presses next to each other in it are both
silent. Two heard presses on the same frame read as **together**; a silent press on the
same frame as a heard one reads as before it.

Compact off with prompts on: every press is heard, so every order. Compact on: every two-button order; 20 of the 24 three-button orders of L1, R1, L2, R2
(not a trigger first and then both shoulders). Compact off, prompts off: no order of
the two triggers next to each other (L2 → R2, L1 → L2 → R2); everything else.
A starter between two silent presses makes them tellable.

## Settings

Blizzard's list cannot add or hide rows by a setting (Settings.lua's header), so the
bars are a fixed set of rows switched on, as Custom 1-4 are now.

- **One kind of chord bar.** The six built-in chords become bars like the custom ones,
  their chords filled in; every bar's chord is set by holding it, and the order held is
  kept.
- **Each bar: its chord** (`L2 → R2` when ordered, `L2 + R2` when not) **and an Order
  dropdown**: Any order / Only this order / This order, and pressed together. Only one
  bar per set of buttons may take "together"; any order no bar of that set takes goes
  to what Blizzard does with those buttons, said beside the row ("R2 → L2: Blizzard's
  bottom bar"; "Pressed together: Blizzard's bottom bar").
- **What cannot be told is said, never silently changed**: a chord whose order cannot
  be told with the current Compact and prompts settings is refused as Only this order,
  with the reason beside it ("L1 and R1 after a trigger make no sign"), or kept as the
  part that can ("L2, then L1 + R1"). Changing Compact later re-checks every bar and
  says which lost their order.
- Two bars with the same chord and order are refused, naming the other.

## In play

- Each chord bar's legend shows its buttons in order; **each glows as it is pressed**,
  so with L2 held every bar starting with L2 lights its L2 (what can follow), and the
  bar the held order fires is the one shown big, before any face button: a wrong order
  is seen, released and pressed again, never fired blind.
- Compact off keeps every bar shown: the lit legend and the one big bar are the
  selection.
