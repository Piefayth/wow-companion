# A long details panel, read with the controller

Design only, not built (the player's report, 2026-12-09: "controller can scroll the details panel"
still has no design). For a tool page's split layout (ToolPage.lua: the rows at the left, the lit
row's details at the right) on the Counter and Errands tabs.

## What is true now

- The details panel scrolls only with the mouse wheel (ToolPage's item area). With the controller,
  what runs past the panel's foot is unreadable: Sell's ladder cuts its far rungs, layRuns folds a run
  into "N more", an item block shows what fits.
- While the window has the pad, every standard button is taken or ruled out: the d-pad is the rows'
  one cursor (up and down) and the page's left and right (Sell's price, a view's chips); cross,
  circle, square and triangle are the lit row's press, back, its named verb and More (WindowKeys.lua);
  L1 and R1 change tab; L2 and R2 are Blizzard's focus cycle, never ours; the sticks are never bound
  (the one exception is the Explore map's zoom mode, asked for by the player).
- The player's terms: one cursor; no new key without agreement; no global binding; nothing that
  needs a paddle or back button; a set picked from is a level (cross in, circle back); a thing whose
  details do not all fit is got inside with Open, the first button of its details, the same place
  every time (the mouse rule of 2026-12-08).
- The Compendium already reads long pages by pad: d-pad up and down walk the stops and, where no stop
  is within a screen, scroll the passive text by at most a screen, never leaving the cursor on a row
  out of view (tools/test_compendium_pad_read.py).

## The design: Open, a level of its own

A thing whose details run past the panel's foot gets **Open** as the first entry of its More menu
(triangle), as the mouse has Open as the first button of its details. Open pushes a place on the
page's stack (WC.Nav, as every door): the thing's details as a full-width page, laid as the panel lays
them, whole, never cut or folded. In it the d-pad up and down read it as the Compendium reads a page
(stops where its lines have presses, a screen at most of text between them); circle goes back to the
list with the same row lit; the trail names the place. A thing whose details fit has no Open.

Why this one:

- **No new key and nothing rebound**: triangle is already More, circle already back, the d-pad
  already the cursor. The level is the same shape as every door's.
- **One cursor**: while the details are read they are the page; the list is not under them waiting
  for the d-pad, so there is never a second thing the d-pad might move.
- **The same on both inputs**: the mouse's Open and the controller's Open go to the same place;
  the wheel still scrolls the panel in place for the mouse.
- **Cross stays the thing's own press** (a cancel, a buy, an errand's step): Open in More leaves it
  as it is.

What it rules out, and why: a stick or L2/R2 to scroll the panel (the sticks are the player's;
L2/R2 are Blizzard's focus cycle); d-pad left/right into the panel (a second cursor, and left/right
are already a page's on Sell and on chips); scrolling the panel while a row is held, or by a timer
(a hidden mode, and a guess at what the player wants to read).

## To build, once agreed

ToolPage: a place's `details` (the panel's lines without the fit) and an `open` place made from them;
More's first entry while the panel overflowed at its last draw; the read walk shared with the
Compendium's rather than written again. A test that every panel that overflows offers Open, and that
Open's page reads to its end and back by d-pad.
