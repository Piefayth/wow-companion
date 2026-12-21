# How a page of ours is built

This is for anyone who builds or changes a page of the Companion window and has never seen it
before. It is not shipped. Each rule gives its reason and points at the code that holds it. When
this file and the code disagree, the code's header is right and this file is stale: fix this file.

Read these first. CLAUDE.md: "Our windows' lists", "Input mode is WoW's own", and the rules
across the parts. `docs/game-code-rules.md`: taint, protected presses and the controller's focus.
`docs/proposals/input-ux.md` records the original input design. `docs/looks.md` records every look that
was shown to the player, and which one they picked.

## 1. The window

There is one window, the Companion window (`addon/WowCompanion_Window/Window.lua`). Every tab has
the same shape, from top to bottom:

- **Tabs.** They are plaques that rise from under the top rim. The chosen tab is the rim itself,
  rising round the header band. The order is Chat, then each tool's tab
  (`WC.Window.AddTab(name, fill)`), then Settings last. L1 and R1 change tab.
- **Header band.** This is the slate band inside the top rim. A page writes into `p.host.head`.
  From left to right it holds:
  - the service indicators (`Style.HeadIndicators`);
  - the back chevron;
  - the trail (`Style.Trail`, folded by `WC.Nav.Fold`), whose last crumb is the place's title in
    the title face;
  - at the right end, the place's state: a count, gold or an age. With the mouse, the page's
    verbs go there too (`ToolMouse.lua`).

  A page never draws its own title bar.
- **Page well.** This is where the page stands. It holds wells of stone (`Style.Well`) on the
  page's rock (`Style.PageRock`). The wells are flat, with no shadow, rim or cast (the page-frame
  pick, docs/looks.md 2026-12-10). A seam lies between two wells, with the thick vine down it
  (`Style.Spine`). A well's contents stand `Style.PANEL_PAD` in from each of its edges, never a
  remainder.
- **Foot and legend.** Under the well is the one legend, which every tab's keys go to
  (`Style.Legend`, laid by WindowKeys.lua). With the mouse there is no legend.

Every tool tab (Counter, Errands) is a `WC.ToolPage` (`addon/WowCompanion_ToolPage/ToolPage.lua`). Its
mouse half is `ToolMouse.lua`. Look at an existing tab before you add anything:

- A **place** gives `id`, `title`, `items(tool)` (the rows), and optionally `panel` (the details
  beside the rows), `views` (chips), `verbs` (the page's own), `head` (the state words), `clear`,
  `closed`, `cursor` and `leave`.
- A **row** gives `kind`, `key`, `name` and its display fields. Use `action` for a press,
  `action.cant` for a refusal, `dest` for a destination and `secondary` for Square.
- Moving the cursor reuses the list. Only the old and new rows and the details pane change.
  Put selection-dependent values in `resolve(row, chosen)` and restore the ordinary values
  on deselection. Reserve space with `rightSample` for a value that arrives later.
  Sell keeps stock in bag order as prices arrive. When an item leaves, the controller takes
  the next row in its place. The mouse clears the selection and its action buttons.
- A row's `key` says what it shows. Its identity in the list (`ident`, given by `Style.Ident`) is
  the key, then `key#2`, `key#3`... for the same key further down: one thing in two places of a
  list (an item under Drops and again under Skinned) is two rows. The cursor, the lamp, a hold, a
  click and a kept cursor hold the identity, never the key. A page never makes identities itself.

The Compendium (`addon/WowCompanion_Compendium/BookTab.lua`) is built the same way by hand. Its
header explains its stack of places and its preview.

A tab is told apart by its places and rows, never by its own chrome. If a new feature needs a page,
it is a place on a tool page, or a new tool page. It is never a new kind of frame beside the window.

## 2. The parts: nothing draws its own texture or font

Every visible piece is a part in `addon/WowCompanion/Style.lua`. Each part's comment in that file
says what it is and why it looks that way. A page composes parts. It never calls `SetColorTexture`
to make a look, never picks an atlas for a look, and never makes a font object or sets a size.

The reason: every look on the window was shown to the player and picked (docs/looks.md). A texture
or colour of your own is a look nobody picked, and the player sees it at once ("doesn't respect the
entire rest of the companion style").

| Need | Part |
|---|---|
| a list of rows, with its lamp, bands, hairlines, icons, values, chevrons, fields, slots, slabs, state rows | `Style.List(content, onChoose, onOpen, onMenu)`, laid with `list:Lay` and `list:View` |
| a run of rows in its quiet frame | `Style.Container` (List lays them) |
| the chosen row's light | `Style.Lamp` (List's); a square tile's light is `Style.Ember` |
| the mouse's faint hover | `Style.RowHover` / `Style.Hover`; a row that does nothing now is `Style.Inert` |
| a label over a run | List's `label` entry (small gold capitals and a thin vine), never a stop |
| a list's views | `Style.Chips` |
| the trail | `Style.Trail` |
| a button | `Style.Button` / `Style.ButtonLook` (fixed width with `SetLabel(text, also)`) |
| a field to type in | `Style.Field`, `Style.FieldBox`, `Style.AreaBox`; money and numbers are `Style.MoneyField` and `Style.NumberField` |
| an item's tooltip in a pane | `Style.TipBlock` / `Style.ItemTip` |
| a hierarchical fact summary under a map or chart | `Style.Summary` |
| a bar or progress | `Style.Bar`, `Style.Progress` |
| an icon | `Style.Icon` (with its bark rim); dimmed, `Style.IconDim`. A row's icon is its own thing's: items and quests in one list each show their own |
| a heading | `Style.Heading` |
| dividers | `Style.VineLine`, `Style.VineJoin`, `Style.Spine`, `Style.Hairline`, `Style.Hairframe` |
| stone | `Style.Stone`, `Style.Well`, `Style.PageRock` |
| a state row (an errand) | `Style.StateRow` (fixed columns, so walking never re-lays it) |
| a route on a slab | List's `slab` entry, `Style.Joint` |
| a hold's charge on a row | `Style.Charge` (the tool page's hold) |
| a key's glyph | `Style.Legend` for the legend; `WowCompanion_Glyph` only inside text |
| money, counts, yards, ages, clocks | `Style.Money`, `Style.Count`, `Style.Yards`, `Style.Ago`, `Style.Clock` |
| sizes that must stay crisp | `Style.Snap`, `Style.Pixel`, `Style.HAIR` |

Spacing comes from the parts' own constants: `CLEAR` (nothing's ink touches its container's
edge), `PANEL_PAD`, `HEAD_PAD`, `HEAD_END` and `CHIP_H`. Never use a number of your own. A split
between rows and details is the tool page's (`SPLIT`), not yours.

**Proximity & deliberate whitespace.** A label sits close to its own value, never flung across an
empty void to the opposite wall. Empty space separates distinct groups or breathes cleanly around
content-sized blocks; it never tears a label from its value or pads a short block to hit an
arbitrary percentage width. Summary dividers have one inset on each side. For changing values,
give `Style.Summary` a `sample` on the value face and `Style.List` a `rightSample` on the row
face. Use `hasSubSlot` for a caption that arrives later and `subSample` for its widest format.

Frames made after the window is built are `WC.ChildFrame`'s, made with no parent and parented
afterwards. The `scenarios` test in `crates/wowsim-core/tests/client/mod.rs` fails on any parented draw-loop frame.

## 3. Lists and stops

A list holds the things of one kind, one per row. A heading is a label, never a stop. Pressing a
row never changes the list it is in: nothing opens, closes, expands or toggles in place. Ask what
a group is to the player (CLAUDE.md):

- **A set they pick one of** is a level, a place on the stack (`WC.Nav`). Cross goes in and circle
  comes back.
- **A few fixed ways of reading the same rows** are a view (`Style.Chips`). Left and right step
  through them.
- **A property they read through** is the rows' order, with a label between runs.
- **A part of one thing** is a section of that thing's page.

Every row has one of four kinds (`ToolPage.lua`'s header, input-ux.md §1):

- A **door** is a place you go into. It has a chevron.
- A **thing** has details and verbs.
- A **field** is a value you set.
- A **command** is an act of the page.

A row with no kind is a fact. A thing is always a stop and is never dim: only its verb greys, with
one word saying why ("Away", "Fight", "Reading"). A door or command that cannot act now is dim, and
its words say where it opens. Layout holds still while data arrives: a row that waits says "…"
in its place, and nothing moves when the value comes.

A row's line under its name is as many lines as it takes: the row grows to fit it, never cut. Rows
of different weight (a page's hierarchy: `lead`, ordinary, `aside`) never share a box, and a section
of rows with no label of its own after another's begins a box of its own (an entry's `run`): no
label line or rule is left where a heading was taken away.

A row's name and its value (`right`) share the words' width: the value stands beside the name while
it takes no more of that width than it leaves the name, and a longer one stands on its own line under
the name, wrapping there (`Style.List`). A value never squeezes a name away and never leaves its row.

**Rows may carry columns** (the player, 2026-12-11): when several things are read across the same
values, each thing is its row and its values are cells (`cells`), under a label carrying the columns'
titles (`label = { text, cols }`; a column of words `{ text, left = true }` reads from its left,
numbers from their right). A run is a grid only while every name in it stands on one line beside the
columns: values are the point and the names short. Where a name would wrap, the run is rows of named
things instead, each row's values in words on the line under its name (`facts`), no grid and no
titles (the player: names wrapping in a narrow table look bad). The row stays the thing's stop: one
cursor, cross goes in. Never a table above a list of the same things repeating it.

**A column asked for never leaves** (the player, 2026-12-11): a cell with no value shows the
Compendium's unknown mark, `Style.UNKNOWN` ("?"), in the caption's ink, in every table (`WC.Lines`)
and every row with columns. A blank or a dash is never an unknown.
A thing listed outside its own tab is drawn as its tab draws it (`WC.Pages.Row`: an errand is the
Errands tab's row, `WC.Errands.Row`, wherever it stands), never a second rendering.

## 4. One cursor, and what each key does

The lit row is the only cursor. The whole page is one stop for Blizzard's pointer, and the page
walks its own rows. Cross only ever presses the lit row. Never add a second highlight, a selection
of your own, or a cursor inside a panel that runs beside the list's. What cross does and what the
legend calls it are one decision, read by both, so the prompt can never name one act while cross
performs another: on a page of rows `WC.RowCross` (ToolPage.lua: the row's verb, else its way in, else
why its verb cannot act, greyed), on Chat `chatCross`. Every page of rows (the tool tabs, the agent's
panel) presses through the same parts: `WC.RowCross` for the pad, `WC.RowPressSurface` and `WC.RowAction`
(ToolMouse.lua) for the mouse. A page never writes its own.

| Key | Meaning, on every page |
|---|---|
| Cross | The lit row's use: go in (a door), its first verb (a thing), set (a field), act (a command). A cost is a **hold** of cross that acts on release (`WC.HOLD`), with its terms read again then. |
| Circle | Back one level. It first clears what was typed. The legend names where it goes ("Nearby", never "Back"). At the bottom it closes. |
| Triangle | More: the one menu (`pad.menu`). It holds the thing's other verbs, then the page's. Nothing else opens a menu. |
| Square | The page's one named second act, the same on every row of the page: Guide me on the Compendium and Errands, Cancel on Chat (while something runs). A page with none leaves it unbound. Square never opens anything. |
| D-pad up/down | Between rows. On Chat it scrolls. |
| D-pad left/right | The lit row's value (`item.step`, a field's), else the view (chips). On Chat it changes the conversation. |
| L1 / R1 | Change tab. |
| Triggers, stick clicks | Nothing of a page's. They belong to the game and to the conversation chords. |
| Minus | Opens and closes the window. |

There are no new keys without the player's agreement (game-code-rules.md). A page sets its keys
through `page.pad` (`WindowKeys.lua`'s header: `step`, `scroll`, `move`, `square`/`squareLabel`,
`crossButton`, `first`, `menu`, `prompts`, `circle`, `cross`). The legend shows what `pad.prompts()`
returns: cross's verb, circle's destination, and square's verb. A press that cannot act now says
why where its word would stand (`cant`, dim).

## 5. Levels, views, details

- **Levels** are `WC.Nav` (`Nav.lua`). The stack is the one truth. The trail is its run's names, and
  each entry keeps its cursor (by the row's identity, never by row number) and its scroll, so a pop puts the page
  back exactly as it was. A link to another tab pushes the thing with the tab's place beneath it
  (`WC.Pages.Open(kind, arg, from)`).
- **Views** are chips across the well's top line (`place.views`). There are few of them and they are
  fixed. A dim chip holds nothing.
- **Details** sit beside the rows: the lit row's lines, its item, a chart or a map (`place.panel`).
  Walking the list shows each thing without going in. With the mouse, the selected thing's verbs
  are named buttons at the foot of its details: Open first where the details do not hold the whole
  thing. A form (Sell's price, quantity, length) is the details pane's, entered with a verb and left
  with circle. It is not a new page.

## 6. With the mouse

Input mode is WoW's own (`WC.Mouse()`: read, never set). With the mouse there is no glyph, legend,
hold or stepper. The rule is the same on every tab (`ToolMouse.lua`; the Compendium's is
`BookTab.lua`):

- A **door** or a **command** is a button. The pointer on it lights it with the lamp, the details
  show it, and one click goes in or acts. It is never selected.
- A **thing** is selected by a click and stays lit. The pointer on another thing lights that one
  only faintly (`Style.RowHover`). Its verbs are named buttons at the foot of its details, the same
  list triangle opens, and its right click opens that menu. A double-click opens it.
- The page's verbs are buttons at the right end of the header band.
- A cost is one click on a button whose label is its exact terms ("Buy 17 for 39s 95c"). The terms
  are read again on release, and nothing happens if they changed.
- The controller and the mouse read one statement of each row. A page never tests the mode to
  decide what a row is.

## 7. Words

- **There are four sizes, nothing smaller** (`Style.FONT`, `Style.SIZE`):
  - title (20, gold): where you are, meaning a page's title, a slab's or a stop's name, a panel's
    heading;
  - row (16, parchment): names, values and the legend's words, and a panel's `lead`;
  - body (14, soft parchment): prose that wraps over several lines, such as a panel's paragraphs
    or the text under a state row's name, its lines `Style.LINE_SPACING` apart;
  - caption (13, parchment at 80%): everything that supports, such as a second line, an age, a
    crumb, a chip or a tab's name;
  - caps (13, gold capitals): a run's label.

  Words of two sizes on one line share a baseline (`Style.Baseline`, `Style.Line`, `Style.HeadLine`).
- **Values, and sentences only where they earn their place** (the player, 2026-12-11). A page shows
  facts as values: a number, a time, a state word. A sentence may stand on a page (an agent panel's
  lead, which says what the answer is), and each one must make sense in the page's hierarchy (the
  answer leads, support follows), look and lay out well, and be concise and direct. Never a hint, a
  how-to or a status explained in words: how to use the page is the legend's job, a box's hint is
  one word at most, and "No data recorded yet.", "Click to set waypoint" or "Source unavailable" are
  never written: an empty value is blank, "none" or "…".
- **Names are the game's** (`WC.ItemName`, the Compendium's own), never ones you made up. Numbers
  come from the game, Harvest or the Market's records, never from the agent's words.
- Notices go to chat through `WC.Say` and `WC.Problem`, never into a window of ours. `print` is
  never used.

## 8. Colour and tone

The colours are in Style.lua with the reason for each:

- washed bronze for names (`NAME`, `NAME_HL`, `NAME_LIT`) and labels (`LABEL`, `HEAD`);
- bronze for values and controls (`BRONZE`, `BRONZE_LIT`);
- parchment for content (`PARCHMENT`, `CAPTION`);
- gold for where you are and what is yours (`GOLD`);
- `DIM`, and the game's disabled grey for what cannot act;
- `AMBER` for a waiting state;
- cool blue for "how many" (`VOLUME`), never the selection's bronze;
- `Style.GOOD` / `Style.BAD` for a word that says good or bad, safe for colour-blind players.

Every other row is banded in the stone's own hue (`Style.BAND`), never in a saturated colour (a
dark blue showed as royal blue on the player's TV). There is one highlight, the lamp, and it is
lit, never painted. The established art (the slate band, the bronze rim, the vines, the tab
plaques, the slab tiles, the drawer) is what the player loves. Restructures keep it, and "quieter"
or "remove" applied to it is a question for the player, never a builder's call. A change of art is
a new round in docs/looks.md, drawn by a tool in `tools/art/`, shown to the player before it ships.

## 9. A protected press

Insecure code cannot cast, use, buy, post, send or reload. These are a press of the player's: a
`SecureActionButtonTemplate` with a macro, which the key or the click runs (game-code-rules.md).

- **On a tool page:** give the row `press = { words, macro | secure, hold }`. The page binds cross to
  its secure button (`pad.crossButton`), and a hold acts on release. With the mouse, a secure
  surface lies over the verb's button and acts on the click's release under the same terms.
  Everything that acts passes Core's gate (`WC.Press`, `WC.Pressing`, Engine.lua), so agent code
  can never act in the player's place.
- **In the chat:** what the agent leaves to press is its panel's (Panel.lua): an `actions` macro,
  or the Reload UI a reload puts on top, pressed through the window's `WCWinCross` button or the row's secure mouse overlay.
- Never add a second press path. Never offer a free act as a hold, and never offer a cost as a tap.
- In a fight, macro presses grey with "Fight" because their text can only be set outside one.

## 10. A new shape

A new shape is a new part in Style.lua first, agreed with the player, and only then used by a
page. A part built inside one tab is an improvisation, and the next tab will copy it badly. The
process (docs/looks.md's head):

1. The shape is drawn with the real parts on a test frame in the game (`tools/preview.py`'s
   `P.Root()`, below), never in an offline mock.
2. You check it yourself against the reference shots and the established parts: the same button
   and rim, fixed widths, our sizes, nothing touching.
3. It is shown to the player, and the round gets a line in docs/looks.md.

A page rebuilt from a design is built anew, with the old page deleted in the same change. It is
never adapted from the old one.

## 11. Seeing your work: tools/preview.py

You review your own work with your eyes, through the game. Use this loop: change, preview, look at
the shot next to the reference shots, fix, and repeat. The shots of every tab as built today are
outside the repository (they show the player's characters), in `S:\wc-worktrees\ui-refs\`.

```
python -I tools/guard.py tools/preview.py Counter
python -I tools/guard.py tools/preview.py Compendium --setup my-setup.lua --wait 3
python -I tools/guard.py tools/preview.py Chat --out held.png --hold round-12.release
```

- **What it does.** It takes the game's lock, so one builder drives the game at a time. It refuses
  in a fight, with the window open, or at the house, the mailbox or a vendor. It runs your changed
  files in the game, opens the window on the tab, runs your setup, and screenshots the window. It
  crops the shot to `target/preview/<tab>-<time>.png`, then closes its window and reports the
  restore result. With `--hold`, it prints the screenshot path and keeps the tab open until you create
  the named release file. Choose a fresh path for each run. `--wait` controls settling before the
  shot. A second preview reports the holder, PID and start time. Read the shot.
- **What is live.** The install's build stamp identifies its Git commit. The tool takes files
  changed in your worktree since its common base with that commit, including local edits.
  A preview requires the game to have loaded that install and every edit to have a restorable
  installed copy. It reports conflicts and unsupported files before opening the page.
  Each changed Lua file travels with its installed copy and runs as its addon's own code in load
  order. After release the game undoes the setup, closes the opening the tool owns and runs the
  installed copies. It does the same when the holder stops renewing its 120-second lease.
  Combat or a game restriction defers cleanup until it clears. The holder waits for the result.
  The game records widget parents before loading the first edit. Before replaying the installed
  files it parks new attachments to the Companion window under a hidden frame, including regions
  created by a later draw. Showing one through an old Lua reference still leaves it invisible.
  A page can keep a retired widget in a private cache and expect to reuse it. In that case the
  tool can confirm parking alone. It reports **RESTORE UNVERIFIED** for new attachments to the
  shared window and requires a fresh UI before another preview. A failed cleanup reports
  **RELOAD REQUIRED**. Both results survive lease expiry. Use the player's normal reload when
  ready. Changes to the public frame tree outside the window have ambiguous ownership while the
  player is playing. New outside widgets stay in place and are reported separately.
  Running a changed file again reaches the following parts of the UI.
  - a table the file publishes (`WC.Style`) stays the one every file holds, with the new fields
    and functions in it, so Style parts and values show wherever they are drawn next;
  - a tab's file run again builds its page anew (`WC.Window.AddTab` with a name it has: the same
    tab, a new page), so a page file's change shows whole;
  - a function another file took into a local at its load (`local Chips = WC.Style.Chips`) stays the
    old one, and so does whatever was built once from the old code and is not built again (a page
    whose own file you did not change, the window itself: its build is Window.lua's, at login). Change
    that page's file too, or draw the new part into the preview's own frame (below).
  - a file runs a second time only as it ran: what it builds at load that outlives the run (a
    registry, a frame listening for events, a hook, state a load event or another file filled) is
    kept, in its published table or `WC.Kept(name)` (Engine.lua's header says how; `WC.KeptHook`
    for a hook), never made anew. Write new files so. `wowsim load-all --again` runs
    this checkout's files a second time off the game, after loading our enabled on-demand addons.
    It checks the listeners, hooks, tabs and registries, and reports the path of any published
    data a rerun loses. It
    writes `tools/dev_load_refused.txt`, which dev-load refuses (`not sent: refused`), each with
    why: a file found broken so, one that uses its addon's private table (the Simple Controller
    suite's), one marked `-- dev-load: never (why)` (the channel's Link.lua, Strip.lua and
    Status.lua; the Sandbox). The list only shrinks: a file made to run twice leaves it at the next
    whole run. `--again <Addon/File.lua>` checks one file.
- **What is not live.** dev-load lists it as `not sent`: a .toc, an .xml, art, a file of a new
  addon folder, a file no .toc names, a removed file, a file the list above refuses, a data addon's
  file (the walking maps, Items, the Compendium's claims), and a set past 2 MB (both versions
  count for a preview). A new file has no installed version to restore. Those changes need an install and the player's reload (a new folder, a
  restart).
- **Screenshots from the same opening.** A Python wrapper can call
  `preview.main(argv, after_shot=observe)`. The tool saves the first crop and then calls
  `observe(rect, out, ask)`. Use `ask(lua, seconds)` for page observations and
  `preview.shot(rect, path)` for subsequent crops. Each ask receives the current preview as
  `P` and checks its owner. For an observation longer than the standard lease, the game
  allows the declared ask duration plus 30 seconds for the next renewal.
- **Building for preview.** Write a new part or panel as a function of a parent frame. Your setup
  then draws it into `P.Root()`, a frame of the preview's own over the window, using the live
  Style parts. Anonymous children of this overlay retire together on release. Register undo
  actions for shared Lua bindings, timers and changes to existing widgets. A permanent hook
  with no undo needs a reload. The setup can also walk a page with the page's own pad functions (`P.page.pad.move`,
  `.cross`) and register what puts it back (`P.Undo(fn)`). It never sends input to the game.

## 12. What newcomers got wrong (the agent-panel trials, 2026-12-09)

Two outside builders each built an agent side panel for the Chat tab. The player judged both
failed. Do not repeat these.

**Input language.**

- They kept a second cursor: a panel with its own selected index and its own highlight, drawn
  through the details pane's line renderer instead of `Style.List` and the lamp.
- Keys meant different things by state:
  - square's verb was "whatever block set it last", not the lit row's;
  - left and right were views on one panel and history on another;
  - cross on Chat meant "press the offer" or "enter the panel" depending on state.
- Square opened a menu, and a list of subjects lived inside a popup menu, with a menu inside a
  menu. Triangle is the only menu, and lists are lists.
- A free act ("Reply") needed a hold, and a verb vanished when there was no room instead of greying
  with its reason.
- A press changed the list in place (a checklist row toggling), and headings sat among the rows.
- Map marks acted on a click and the controller could not reach them.
- Ways in were hidden in More ("Read panel", "Focus panel"). The one part the player liked: cross
  goes into the panel and circle comes back, with the legend naming "Chat".

**Style.**

- One attempt built its own header strip, its own gold rim, Blizzard's red-X and arrow atlases, its
  own map colours, a light-blue tooltip line and a hard-coded 44% split.
- The other had no chrome at all: a bare stone floor with no header band, trail or container, at
  a fixed 50/50.
- Sentences sat on the page ("Not yet recorded in Compendium.", "Click to set waypoint",
  "Map art unavailable"), and tests asserted them.
- Chat notices were printed for every guide.

**Process.**

- Neither looked at its own work: no screenshot in either log. Use the loop above.
- The demos showed invented data, and their triggers were slash commands or `/run` typed in
  game. Never ask the player to type.
- They kept parallel paths: a fallback beside a capability, a second press path beside the
  answer's `press`, a test-runner flag.
- One file was 1,400 lines, written in minutes.
- One wrote out its own scope table a dozen times instead of building.

**What was right, and worth keeping.**

- The data contract was IDs only: the addon draws every number from the game, the Compendium and
  the Market, and the owners register their own readers.
- They reused the answer's own `press` and `reload`.
- They extracted real parts (the details' lines, the stop map) and moved the pages onto them,
  deleting the old code.
- Each conversation's panel was restored after a reload.

## 13. Comparisons and agent panels (the panel challenge, 2026-12-10)

An agent chooses what a panel shows; our parts decide how it looks. Every panel the player liked
was built from the Compendium's parts, and every one he rejected ("LMFAO omg that's awful") was
agent-written strings in fact rows: values joined with pipes, sentences breaking mid-word, every
alt listed with zeros.

- **No free words as values.** A fact is a thing (an address, drawn as its page's door with its
  icon) or a typed value: a count, money, a percent, a date, a change (before and after, drawn
  green or red), or none known. Labels are a few words. Explanations belong in the chat answer.
  A value of one of several things names its thing (`of`, an address), and each such
  thing is its row with its values (§3: cells while names fit, else words under its name): whose value
  it is is never a guess.
- **A panel keeps the answer's order**: each section's lines and tables stand where the section
  is among the rows (a room in the list, `Style.List`'s `room`), never all lines first.
- **A quest is drawn with its mark** (`Style.QUEST`: to take, to hand in, under way, done)
  wherever it stands, a plan's step too. Under way is the hand-in "?" greyed, as the game's own quest
  frames draw a quest not yet complete: the game's in-progress atlas is three dots, our "…" of a row
  still waiting. A mark of ours that is a game atlas tinted is `Style.Mark`'s, and every drawer of a
  mark (Style.Icon, a list row, a map pin) asks it.
- **Gear compares as the game compares it**: each piece its own item tooltip (`Style.ItemTip`,
  two side by side in `WC.Lines`' tips line), what is worn beside what replaces it, and under them
  the game's own stat changes (`C_TooltipComparison.GetItemComparisonDelta`). Never a table of
  stats re-typed from tooltips. Inspect doors precede the tooltips so arriving stats cannot move
  the cursor targets. The header shows the wait alongside the history count.
- **Weights are shown with where they came from**: each piece's weighted score, the change, then
  the weights themselves and their source. Never a score alone.
- **Other things compare as rows carrying columns** (§3) of what our records say of each (level,
  kills, loot windows, place, distance, price): each thing is its row, a door, a grid while the names
  fit beside it, else its values in words under its name. The columns asked for are all kept; with
  none asked, the kind's own, and of those only what some thing has a value for.
- **A section's label names its things**, a few words, said once: a section that is one thing alone
  has none, and two sections never share one. A label never carries evidence ("(no loot record links
  either one)"): what is known or not shows in the rows' values and the lines under their names.
- **A row states each value once**: a value's meaning (a compare's metric, or a fact's `metric`) is
  said once on a thing's row, whichever section brings it ("2 kills" and "Kills logged 2" never both).
- **A source is named plainly and short** ("EG Link, 2+ players"), or left to its own page (the
  Credits page names it whole): no build numbers, file counts or dataset names on any page, a How we
  know page's evidence and a quest's "also done" sample too.
- **A place is words or a map door**: never raw coordinates ("world -7178, -929", "5.8, 47.6") on a
  page. A thing's row says its zone's name; a map's mark row says the answer's note or nothing, the map
  showing where and the row's right its distance.
- **Every section belongs to the answer**: an embedded page brings all its sections, so a page is
  embedded whole only when the answer is that page; one part of it is `part`, and a door to it is a
  row. An embedded page keeps its own labels. A whole page of a thing an earlier section already lists
  is refused before drawing (that row is already its door; merged into the row it would be a page of
  sections under one name), and a `part` of it stays.
- **Each thing appears once in a panel**: a thing an earlier section already lists is not listed
  again; what a later section knows of it goes on its row's line under its name. Within one
  Compendium page a thing may stand in two of the page's own sections (DROPS and SKINNED), but within
  one section it is one row, its roles there that row's words (a giver's quest offered to you and
  handed in there by other players' records: "offered to you, hand-in here").
- **The answer leads.** What the panel says first is the answer, and what supports it follows, visibly
  lesser. A panel's `lead` is its own line, first and above every section: one or two sentences at
  the panel's whole width, in the row face and the lit name's colour (`WC.Lines`' lead). A section's `weight`
  puts its rows in the hierarchy (`Style.List`'s weight): `lead`, the answer's own things, with a
  larger icon and the line under the name in the row face; `aside`, what the answer points to, the
  name in the caption face and a small icon; none, the ordinary row. The lead weight is one place in a
  panel (PanelBuild holds it): the first section asking it that has rows; a later section asking it is
  drawn ordinary, since a hierarchy where everything leads has nothing standing out (R16 brd). Title
  stays the band's alone.
- **Holdings** show each nonzero count on its own row, followed by the read or send time when known.
  `Never read` names the places still to check.
- **Market values carry their house and read time**, and the house's evidence is one block
  (`market.lines`) wherever it is shown: what left the house is never called sold.
- The font has no arrow glyph: say "to".
