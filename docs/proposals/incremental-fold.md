# A saved fold of the journal: Places by key, and a lazy per-creature save

Parked for the player's call (2026-12-05). Nothing of it is built.

## What it would change

At every login and reload the Compendium reads Harvest's whole journal and folds it again (Records,
Places, Book, the checklist's cells): on 2026-12-05, 478 chunks, 9.0 MB, 4.1 s of Lua work, which in
the background's one 3 ms slice a frame is about 24 s with the Compendium open (book_replay) before a
page is ready. A saved fold would make a reload read only the chunks closed since (usually one or two)
and be ready in well under a second.

## What was measured, and why the plain way does not pay

- The fold after the real journal: 181,485 tables; Places' facts 1.19 M numbers (111,751 distinct),
  444 k strings (59,849 distinct), about 11.5 MB as Lua; Places' bound events about 5.1 MB more; Book
  about 0.6 MB; the checklist's cells about 0.8 MB.
- Written as one Lua save it would hold about 270 k distinct constants, past the 262,143 a save file
  can hold (WC.Saved's guard shrinks past three quarters of it): a saved fold must be packed strings.
- Packed whole by a plain graph serializer (each table once, shared ones by reference): 3.2 s to
  write (20.3 MB of text) and 1.8 s to read back, against 4.1 s to fold from scratch. A session that
  writes the whole fold again costs more than folding: only a save read lazily and written in parts
  pays.

## The design that would pay

1. **Places' facts by key, never by table.** Today a life is shared between `lives` and `livesOf`,
   a scope's open runs and the bound events are keyed by life and bounds tables, and the walked paths
   are one per map, shared by every creature. Each reference becomes a key (`life:map`, a path's map
   and index), and each creature's lives, bounds, events and sightings live under that creature, so
   one creature is one unit that can be packed, unpacked and changed alone. The solver (T.Places,
   T.Tiers, T.Occupancy) reads through the keys. This is most of the work and the risk.
2. **The save.** `HarvestChecklistDB`: each creature's facts one packed string (`npc:<id>`), each
   Book entry one, each map's path and cells one; about 22 k strings, under a tenth of the constant
   budget; about 12 MB packed, parsed at login in about 150 to 200 ms (by Market's 28.6 MB in 295 ms,
   tools/load_all.py), within the loading screen.
3. **Correct by construction.** `fold`, a hash of the fold's code (Records, Places, Book, Grid, the
   checklist's fold, Harvest's Model), written by install as Build.lua is: any change refolds from
   scratch. `folded`: each folded chunk's number and length (Model.lua's Unsummon rewrites old chunks):
   any change refolds. Live folding is already the later read's (2026-12-05: the same scope, time and
   chunk streams; tools/test_checklist.py case 17), so the fold at logout is the fold of the chunks
   through the session just closed.
4. **Per session.** The save parsed; a creature unpacked when first asked for (the player's map's
   first, as the places are solved now); the chunks past `folded` read; each creature or entry a record
   changes marked, and packed again a slice at a time in the background (WC.Background), so logout
   stores strings already made.
5. **The gate.** Fold chunks 1..k, pack, unpack, fold k+1..n: equal to folding 1..n (every creature's
   facts and places, Book's entries, the cells), on test_checklist's random worlds and on the real
   journal at several cuts (book_replay); a code or chunk change refolds.

## Expected

A reload ready in under a second (a lazy unpack and one or two chunks) instead of about 24 s; about
12 MB more save and 150 to 200 ms more parse at each login.
