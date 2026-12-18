# The Compendium: three ways in, one page, no Explore tab

(Stages 1 and 2 were built; the navigation was then rebuilt as places on a stack, from a design made
without reading the code: player/research/compendium-navigation-design-2026-12-04.md. The Explore tab is
removed, its map the Compendium's Map place.)

Status: stages 1 and 2 built (2026-12-04: the doors Nearby and To do, the shared page, the kind views a
filter; then Find: the index, the box, matching and ranking, quick picks); the player's answers to
section 10 are folded in below.
Was: proposal (2026-12-04). The player, on the first Compendium: "organized like a database not
organized around how a user would actually use it"; on the reframe below: "maybe not exactly what i
need but waaay closer, we should move that way"; "deprecate the explore tab and integrate its features
into the compendium"; "a user would want full fancy text search". The first pass and its six critique
rounds (the developers' research notes) taught what any version must keep; they are the
constraints in section 7.

## 1. What a player comes with

Nobody opens an encyclopedia for "Trainers". They come with one of four things:

1. **A need**: "where can I repair", "who sells Linen Cloth", "nearest mailbox", "my class trainer",
   "what drops Light Leather". An answer, nearest first.
2. **Curiosity about here**: "what's around me". Everything near, of every kind, each row saying
   what it is.
3. **Something to do**: "what's worth doing here". Every gap a visit would fill: quests to take or
   hand in, shops and lessons never read, creatures never placed, ground never walked.
4. **A thing**: "tell me about this". Reached from any of the three above, and from the map.

So the Compendium gets **three doors (Find, Nearby, To do) and one detail page**. The six views by
kind (B.KINDS) stop being the way in; the kind becomes a filter of Nearby and a word in every row.
Explore's map, fog and ground questions move inside (section 4), and the Explore tab is removed.

## 2. The page

One Companion window tab, "Compendium". Along its top the three doors, the open one lit; under them
the door's list on the left (WC.Style.ListPage, as now), the detail page on the right (the ledger,
Style.Ledger, as now).

### Controller

- **Doors**: d-pad left/right from the list's top row change doors (as views change today: only from
  the list, never from the details). The door kept per session; opening the tab opens the last door.
- **List**: d-pad up/down walk rows; headings open and close with cross (as today).
- **Details**: cross on a row goes into the details (unchanged from the critique rounds: each detail
  row a stop with its tooltip; circle or d-pad left back to the row it came from).
- **Back**: circle in the details goes to the list, the cursor on the row it came from; circle in a
  door's list closes the window as any tab's does. A search's results are a door's list like any
  other: circle there is the window's close, and Find's box (section 3) keeps the words.
- **Square**: aim (WC.Aim, unchanged), on the chosen thing's nearest place.
- **Triangle**: the door's menu: Nearby's kind filter and its map face, Find's "clear", To do's
  sections shown.
- **Foot**: says what cross, circle, square and triangle do where the cursor is (pad.prompts), as now.
- **Mouse**: doors are tabs clicked; rows hovered and clicked; right click is the menu; the wheel
  scrolls lists and zooms the map face.

### The three window sizes (WowCompanion_Agent's SIZES: 560x340, 760x520, 980x700)

| Size | List | Details | Map |
|---|---|---|---|
| Small 560x340 | the whole page; cross on a row replaces it with the details, circle brings it back | full page | only the map face (Nearby's menu), full page; the details' head has none (NARROW, as now) |
| Default 760x520 | left, 250 wide | right | the details' head map (frames the chosen thing and the player, as round 5 made it); the map face replaces list and details while open |
| Large 980x700 | left | right column, lower part | right column, upper part: a steady map of the door's list (every row's place dim, the chosen lit, the player's arrow, fog on Nearby), never reframed per row; the head map is dropped at this size |

One owner decides whether a page has a map, per size, per page (round 5's `lay`), so no state shows a
leftover map.

## 3. Find

### Typing

- The first row of Find is the search box. Cross on it (or a click) types:
  - with Simple Controller: Keyboard loaded, `SimpleControllerKeyboard.Edit(box, finish)` opens the
    controller keyboard on it (the box is UIParent's, anchored over the protected window, as
    Rename.lua does: the keyboard writes into no box inside a protected frame);
  - without it, with the keyboard and mouse, the box takes the keys; Enter keeps, Escape clears;
  - with a controller and no keyboard addon, Find offers the quick picks only, and its first row says
    why ("typing needs Simple Controller: Keyboard").
- Results update as the words change (each keystroke the keyboard writes), held still once the box
  closes: the order is taken when the query changes, never because a record came (section 7).

### What is searched

Each entry (Book's, by creature or object ID) is indexed by fields, each a kind of match:

| Field | From |
|---|---|
| name | the game's name of the creature, object or node (C.NpcName, the gave-most item for a node) |
| title | the game's title (C.NpcTitle: "Stable Master") |
| service | the interaction windows it opened (banker, taxiNode, binder, mailInfo, auctioneer, stableMaster...), as their plain words ("bank", "flight master", "innkeeper", "mailbox"...) |
| ware | each item it sells (vendor rows), by the item's name |
| lesson | each spell it teaches (trainer rows), by the spell's name |
| drop | each item Loot's tallies saw from it, by the item's name |
| gave | each item an object's loot windows gave |
| quest | each quest it offers or takes, by the quest's title |
| zone | each zone it was seen in |

Names the game has not sent yet are indexed when ITEM_DATA_LOAD_RESULT / QUEST_DATA_LOAD_RESULT
deliver them (the Compendium already listens).

### Matching: an exact rule

- The query is lowercased and split into words. An entry matches when **every query word is a prefix
  of some word in one of its fields** ("lin clo" matches "Linen Cloth"). No typo tolerance, no
  similarity score (the player, 2026-12-04: "exact").
- A result row says why it matched: the field and the words ("sells Linen Cloth", "Stable Master",
  "drops Light Leather, 31 of 140 kills").

### Ranking: an exact order

1. The best field any query word matched in, in this order: name, title, service, ware/lesson/drop/
   gave, quest, zone (a name match beats a ware match).
2. Whole-word matches before prefix matches (the count of query words equal to a whole word).
3. The text that says why it matched being exactly the query's words, nothing left over (built in
   stage 2: without it "grunt" ranked a nearer "Grunt Commander" before a "Grunt", and a search for
   a thing's name would not find those of that name first, as section 9's replay asks).
4. Distance, B.Distance (the one distance the row shows); things with no place on this map after,
   by their zone; no place on record last.
5. Name, then ID (so equal rows never swap).

### Quick picks

Under the box, rows that run a fixed query of the index, listed nearest first:
repair (vendors whose record says they repair, schema 16), mailbox, bank, flight master,
innkeeper, auctioneer, stable master, and trainers by the kind the game gives
(`C_Trainer.GetTrainerType`, recorded from Harvest's schema 17: class and weapon trainers (the
game's "general"; riding unmeasured), profession trainers, pet trainers). A need on a fact older
records lack (`B.FACTS`: whether a vendor repairs, a trainer's kind) is never a dead end: each thing
is known yes, known no or not known (`B.Fact`); after the answers, "Not checked yet" lists the things
of that kind no record has checked, nearest first, each saying what would check it ("open its
shop"), and the Home tile with no answer here shows the nearest unchecked ("? 40 yd"; its preview
names it and what would check it). The player, 2026-12-04: the repair tile said "reopen shops"
and its list was empty. Services come
from the windows opened and from the gossip options' icons (`B.GOSSIP`, the icon the game sets in an
option's place, schema 17, before its own: an innkeeper whose options offer binder and merchant is
found before either window opened). Which class a general trainer teaches is not recorded: "my class
trainer" is the class and weapon pick.

### The index

- **Shape**: an inverted index, word -> { entry key -> field bits }, and a sorted array of the words
  for prefix lookups (binary search to the first word with the prefix, walk while it holds). Each entry
  keeps the words it was indexed under, so re-indexing it removes exactly those.
- **Built**: in the same background read that starts at login (the change being built now: the journal
  read and the places of the player's map start at login, budgeted, out of a fight), one entry at a
  time inside the read's 4 ms slice. **Incremental**: a record re-indexes only the entry B.Add touched
  (the churn fix's rule: a record changes only what it touches); an item or quest name arriving
  re-indexes the entries holding it (an item -> entries map kept beside).
- **Size**: about 1,100 entries, some 10,000 ware, drop and lesson references, perhaps 6,000 distinct
  words: about 1-2 MB of Lua tables, built once, changed by a few words a record. A query is a few
  binary searches and a set intersection: well under a millisecond for a short query.

## 4. Nearby, and Explore inside it

### The list

- Every entry with a place on the player's map, of every kind, nearest first (B.Distance), in one
  list. Each row: the kind's icon (the game's own atlases: a vendor's bag, a trainer's book, the
  quest "!"/"?" where they apply, the service's icon, a creature's reaction colour), its name, what it
  is (the row's clause line, as now), its distance.
- Triangle filters by kind (All, Services, Vendors, Trainers, Quest givers, Creatures, Objects): the
  old views as a filter, kept per session.
- Then "Other zones" headings and "Place not recorded", as now. "Near" stays "on this map" until world
  distance across zone lines is designed (open question 5).

### The map face (Explore's map)

Triangle's "Map" (Large: always shown above the details) turns Nearby into a full-page map of the
player's map:

- **Kept from Explore**: the map's art (MapArt.lua), the player's arrow, the fog over ground not walked
  (G.Fog and its art), pins in the map's own icons, roaming patches, areas only for the lit thing,
  zoom and pan (the mouse's wheel and drag; R3's zoom mode with the sticks), out to the parent map and
  into a child, a continent's zones picked by the cursor.
- **The cursor is a thing, not a cell**: the d-pad walks the pins nearest first in the direction
  pressed (the thing whose bearing is within 45 degrees of the press and is nearest), and the
  details follow it. Cells are no longer browsed: the band under Explore's map goes away (section 6).
- **Contrast**: the minimums the contrast fix now being built adds to the window test hold here.

### Ground

Explore's ground questions ("which creatures stand here", "what stands on its other levels") are To
do's, not a page of cells: section 5.

## 5. To do

Every gap a visit would fill, nearest first, in sections that open and close. The sections, each
holding only what the player can act on now:

| Section | Items | Answered by |
|---|---|---|
| Quests | to hand in here (this character's complete quests a giver takes), to take (this character's offers) | the visit |
| Visits | shops never read or partly read, lessons read with a filter or unknown whether, quests of a giver never read, a titled friendly NPC never spoken to, a thing whose place was never recorded | opening its window or seeing it |
| Places | a creature known only to an area | walking near it (its rings and edges) |
| Ground | unwalked ground on this map, as one item per walk ("Walk the unwalked ground: N cells, the nearest 40 yd"), and stacked levels not yet seen | walking with the plates Explore's "seen whole" needs |
| Never killed | a creature some character could attack, none ever killed (one kill shows its drops and level; the player: drops are not to-dos, "but kills are perhaps") | a kill |

- **Ground as one item**: To do never lists cells. The ground item's detail page is the map face aimed
  at the nearest unwalked cell (G.Nearest), with the walked share; Square aims there, and the aim moves
  on as cells are walked (Explore's rule today).
- **Ranked by distance** to the nearest place where acting answers it: a thing's nearest place, the
  ground's nearest unwalked cell. Stable order rules as Nearby's.
- A To do item's row says what to do in the player's words ("Open its shop", "Hand in [title]").
- Every item has a detail page: the thing's (opened on its "Still to learn" section), or the ground's
  map face.

## 6. What is removed

Removed in the stage that absorbs Explore's last feature (stage 3):

- **`addon/Harvest_Checklist/Window.lua`**, the Explore tab: its tab registration, the cell cursor,
  the cell band (a cell's place, fact and questions), the answered-folded row, the walked share in the
  band, Explore's own `pad` table. Its map drawing (art, fog, pins, patches, arrow, zoom, pan, map
  changes) moves, not copied, into a new `MapView.lua` that the Compendium's map face and Large map
  use.
- **`Questions.lua`**: `C.CellQuestions` and `C.Counts`, if nothing else reads them after the band
  goes (To do reads the ground per map, not per cell).
- **`QuestionRules.lua`**: the per-cell question lists `T.Map` builds only for the band, if To do and
  the detail page read per-thing questions (C.Things) only. Kept: places, the fold, the rules.
- **`Questions.lua`'s `LACKS` wording** for the band's "visited without ..." line moves to the ground
  item's detail page.
- **`WC.Aim` callers**: Explore's owner. Kept: the Compendium's and Loot's.
- **Tests**: `crates/wowsim-core/tests/checklist/window.rs`'s Explore parts (the cell cursor, the band, its texts);
  the stand-in's Explore pages. Kept: everything the map face uses.
- **Docs**: CLAUDE.md's Harvest_Checklist paragraph (the Explore tab, the band) rewritten to the doors;
  `docs/shipping.md` regenerated by `packaging/index.ps1` when files change.

Kept: `Checklist.lua` (walked, visited, levels, the walking maps), `Grid.lua` (cells, fog, places,
G.Nearest), `MapArt.lua`, `Records.lua`, `Sources.lua` (walking maps and ground only), the fog art and
`tools/make_fog_art.py`.

## 7. What must hold (the critique rounds' lessons)

- **No partial screens**: a door shows one wait until the journal, the places of the player's map and
  the index are ready, replaced once; never a list that reshuffles when loading ends. The wait says what
  it waits on and how far it is, on a bar (the player, 2026-12-04: "the loading process providing no
  feedback hurts").
- **Stable order**: an order is taken on show, door change, filter change, query change or map change,
  and when the player has moved and nobody's thumb is on the list; never because a record came or a
  place was solved again. The cursor follows its entry when rows move.
- **True words**: a row says only what its records say; "none here" said; unknowns said as unknown;
  one distance for order and words.
- **Exact rules**: matching and ranking as section 3; no thresholds without a measurement behind them.
- **Contrast**: the minimum alphas and outlines the contrast fix adds, held by a test.
- **Cost**: no whole rebuild per record; nothing computed while hidden except the background read and
  index; at most one 4 ms slice a frame for solving and indexing together; frames at a player's pace
  under 8 ms in the replay.

## 8. Stages (each shippable)

1. **Doors and the shared page** (built). Nearby (mixed list, kind filter), To do without Ground
   (with Never killed), the detail page shared; the kind views removed. Explore stays as it is.
   Find joins the doors in stage 2, with its index: no door without what is behind it.
2. **Find** (built). The index (background, incremental), the box through Simple Controller: Keyboard or the
   keys, matching and ranking, quick picks.
3. **The map inside.** `MapView.lua` from Explore's drawing; Nearby's map face and Large's steady map;
   To do's Ground; **the Explore tab and everything in section 6 removed in this stage**.
4. **Later**: near across zone lines (world positions), and whatever the player finds missing.

## 9. Tests

- **`tools/test_book.py`** (pure): every entry found by each word of each of its fields; the
  incremental index equal to one rebuilt from scratch after random record sequences, item names
  arriving late included; the ranking order as section 3 over random queries; To do's items each
  answerable (an item whose answer is recorded leaves the list).
- **`crates/wowsim-core/tests/checklist/window.rs`** (the stand-in): all three sizes and every door; a query typed
  through a stand-in keyboard; quick picks; the map face (pins, fog, a thing cursor walking by
  direction); no leftover map in any state; the contrast minimums; the cursor kept on its entry while
  records arrive; empty and "reading" states replaced once; every text inside its box.
- **`tools/book_replay.py`** (the real journal, counts only): every entry reachable from Nearby or Find;
  a search for each entry's name finds it first among those of that name; no list shown partial;
  frame cost at a player's pace; index size and build time.
- **`tools/book_real.py`**: counts of To do items per section, before and after a visit's records.
- **`crates/wowsim-core/tests/checklist/properties.rs`**: the ground and level questions unchanged by the move.

## 10. Open questions for the player, and the answers (2026-12-04)

Answered: 1 exact; 2 the map a view switched to (the head map stays); 3 drops are facts, never to-dos,
but a creature never killed is one; 4 waits on the trainer's kind being recorded; 5 stage 4.


1. **Typos**: exact word-prefix matching only, or also forgive a typo ("lenin" finding Linen)?
   Forgiving is a similarity rule, a heuristic, so it is off unless wanted.
2. **The map at Default size**: a map face opened from the menu (as proposed), or the map always
   on the right with the details under it as at Large?
3. **Drops in To do**: list creatures whose drops are thin (few looted kills), or keep drops as facts
   on the page only (round 2 removed them as marks: every attackable creature had one)?
4. **"My class trainer"** as a quick pick: worth recording the fact that tells a class trainer apart,
   if Harvest lacks it exactly?
5. **Near across zones**: is "on this map" enough for now, or is a Durotar vendor at Orgrimmar's gate
   wanted in Nearby soon (stage 4)?
