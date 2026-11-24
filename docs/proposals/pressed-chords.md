# Bars on chords the player presses

Status (2026-11-24): designed with the player, not built. Asked for by a player who
wants a paddle as a chord ("P1 instead of R1+L2"). Waits on the pad-state chords
(Bars reading `GetGamePadState` at the press) being tried in game.

## What the player does

Simple Controller: Bars' settings get "Add bar". Each added bar is a row: "Hold the
buttons for this bar", and the row takes the chord held (P1, P1+L2, L3+R1+R2...).
No list of chords to pick from: the press is the choice. The row refuses, saying why:

- a chord with no starter (below): "Add a paddle or a stick click: Blizzard owns the
  shoulders and triggers";
- a chord another bar has.

It says what a starter loses when it was bound to something (L3's Auto Run). The bar
is placed like the chord bars, with the same sliders.

## How it works

- **Starters**: buttons Blizzard's play leaves free: paddles, L3, R3, the middle
  buttons. A bar's starters are its chord's buttons that are starters. The shoulders
  and triggers never are: binding them takes targeting and Blizzard's bar pages from
  the player, so a chord of only those stays the six we have.
- **The binding is written from the chord** (the player, 2026-11-24: the rule
  exception makes sense here): each starter is bound, as an override, to a secure
  button of ours. No Keybindings entry: the pressed chord is the one record, as the
  companion's talk button is. CLAUDE.md's keybinding rule gains this exception when
  it is built.
- **Held**: the starter's button, down, binds the eight keys to the bars' fire
  buttons (`SetBindingClick` from secure code, as the targeting bar's binder does;
  allowed in a fight); up, clears them once no starter is held. A face press reads
  the pad and goes to the bar whose buttons are exactly those held, or nowhere.
- While a starter is held the eight keys are ours, in menus too, as with L1 today.

## To measure first

- A starter bound to a secure button gets both edges in a fight.
- Two starters (P1+P2): the second's down and the first's up keep the keys bound.
