# The input layer: mouse or controller, decided in one place

Proposal, 2026-12-09. Nothing built. One design; where it changes what the player sees, it says so.

## 1. What is true now

### The input paths

| Path | Controller | Mouse |
|---|---|---|
| **Tool pages** (Counter, Errands: `ToolPage.lua` + `ToolMouse.lua`) | The page is one stop for Blizzard's cursor and moves its own cursor (`tool.chosen`). `p.pad` (`ToolPage.lua:1418`) maps the d-pad, cross, square, triangle and circle. A row's `press`, `square`, `more` and `menu` pick the keys. | Click selects a thing, a door goes in, and the verbs are buttons at the panel's foot (`tool:Verbs`, `ToolMouse.lua:250`). The page's verbs sit in the header (`tool:HeadVerbs`, `:193`), and a right click opens a menu (`:375`). |
| **Compendium** (`BookTab.lua`, `BookMap.lua`) | Its own rows (`makeRow`, `BookTab.lua:672`), its own cursor `UI.sel` (`:1866`) and its own `p.pad` (`:2951`). | A second selection, `UI.pickAt` (`:1843`). It has its own verb dock (`UI.layVerbs`, `:2220`), its own right-click menu (`:2191`) and its own mouse tools (`:2294`). |
| **Companion window** (Agent: `WindowKeys.lua`, `Jobs.lua`, `ConvMenu.lua`, `Offer.lua`) | Three places own key bindings: WindowKeys (`:236`), Jobs (`keyOwner`, `:563-568`) and ConvMenu (`:276-280`). In a fight the window shows only the Chat tab, and secure code sets its keys (`:341-382`). | The Ask box (`Window.lua:598-657`). Right-click menus. The offer hangs under the window as a foot button (`WindowKeys.lua:419`). ConvMenu still uses timed mouse holds (`ConvMenu.lua:203-209`). |
| **Settings** (`SettingsPage.lua`, `Rows.lua`) | Each row is one of Blizzard's cursor stops. Rows.lua polls which one is lit and binds d-pad left and right with an owner of its own. | Blizzard's dropdown and slider templates are clicked directly. |
| **Typing** (`Typing.lua`) | Works only with the Simple Controller keyboard addon (`WC.CanType`, `:66`). | The keyboard. |
| **Maps and charts** (`BookMap.lua`) | Its own move, R3 and stick zoom mode. | Its own drag, wheel and pin chooser. Its tools show only with the mouse (`:1102`). |

`WC.Mouse()` is called **148 times in 20 files**: BookTab 37, MailPlaces 13, AuctionBuying 13, ToolPage 13, Style 13, AuctionCounter 12, ToolMouse 11, Engine 7, Window 6, WindowKeys 4, and the rest.

### The secure buttons

| Button | Where | Mode, edge |
|---|---|---|
| `WCToolCross<tab>` | `ToolPage.lua:1322` | Controller cross. AnyDown. Macro `/run WCToolPress`, or the errand step's own macro. |
| `WCToolHold<tab>` | `ToolPage.lua:1374` | Controller hold. `useOnKeyDown` false, so it acts on release. |
| Macro surfaces | `ToolMouse.lua:32` | Mouse. A clipped secure button laid over each verb button that has a macro. Acts on LeftButtonUp, hides in a fight. |
| `WCBookPress` | `BookTab.lua:860` | Controller cross on a Compendium row that has a macro ("Target and mark"). |
| Compendium row surface | `BookTab.lua:2372` | Mouse. A second clipped surface, laid over the row itself. |
| `WowCompanionDo` | `Offer.lua:24` | The offer, on L3. Acts on release. |
| `WCFootPress1` | `WindowKeys.lua:419` | Mouse. Copies the offer button's macro as its click begins. |
| `WCWindowFightClose`, protected tabs and grip | `WindowKeys.lua:350`, `Window.lua:745, 1047` | The fight's keys, set by secure code. |

The rule is the same everywhere: arm a macro just before a key or click the player makes. It is built five times.

### The class of bug

The pages never say **what a row is**. Each renderer guesses from the fields a row happens to have, and each mode guesses differently:

- `isThing` (`ToolPage.lua:717`) counts a row as a thing if it has a press, square, more, menu, wait or cant.
- `isDim`, `cannotAct` and `live` (`:147-160`, `:811`) are guessed the same way.
- The Compendium has its own guess, `UI.selects` (`BookTab.lua:1858`), which looks for `it.e`, `it.map`, a recipe key and so on.

The errand rows that dimmed came from this guess. The fix was another exception (`if it.state`, `ToolPage.lua:150`, `:812`), not a declaration.

Because the model cannot say a thing once, pages write it twice:

- **Sell.** The controller's post form is a place of rows (`sellPlace`, `AuctionCounter.lua:285`). The mouse's is a panel of fields (`saleDetails`, `:392`). These are two forms of the same post, with different validation. The stock row itself forks too (`:579-601`).
- **Scan.** For the controller it is a row (`scanRow`, `:929`); for the mouse it is a header command (`counter.commands`, `:885`). The countdown forks as well (`:1288`).
- **Letters.** For the controller a letter is a door (`go = mailPlace(m)`); for the mouse it is a thing with details (`MailPlaces.lua:305`). Send has its own mouse rows (`:580-674`).
- **Posts' cancel.** For the controller it is a held press on the row (`AuctionCounter.lua:691`). For the mouse it is a panel verb built separately (`:741`).
- **Buying.** For the controller, buy is a held press on the row. For the mouse it is a panel verb (`AuctionBuying.lua:1478-1495`). The listing rows and the quantity fork too (`:1149`, `:1393`, `:1441`).
- **Map.** The Compendium's controller triangle opens the page's Map (`UI.triangle`, `BookTab.lua:2043`). The mouse has a per-thing "Show on map" (`:2169`) plus an "Expand map" tool. It is one capability declared three ways.
- **Mode knowledge leaks into the model.** A menu entry carries `page = true` so that the mouse puts it in the header (`ErrandsRoute.lua:87`). `hold = WC.HOLD` is written by the page and turned into a mouse confirmation by the renderer (`ToolMouse.lua:368`). The terms re-read at release are called `expect` for the controller and `token`/`mouseToken` for the mouse.
- **Information shown in one mode only.** An errand's note appears only with the mouse (`ErrandsRoute.lua:319`). The cursor's starting place is set only for the controller (`:227`).

## 2. What binds any design

All of these were measured in this game (`docs/game-code-rules.md`):

1. **A protected action happens only inside the player's own press.** A macro on a `SecureActionButtonTemplate` runs when a key bound to it, or a click on it, comes from the player. Code clicking the button runs PostClick but never the macro (`:42-48`).
2. **The edge a press acts on depends on the button's settings.** With AnyDown it acts on the press. With `useOnKeyDown` false, a key acts on its release; holds and the offer need this. A mouse click acts on the release of the button whatever the setting (`:43-52`).
3. **A macro's `/click` of a button that is itself a macro's runs nothing.** The button the player clicks must carry the macro text itself (`:52-56`). The rule's sentence about a foot button whose macro is `/click` describes the failed form and is stale; the code copies the text (`WindowKeys.lua:410-418`).
4. **No frame is made with a parent once its window is built** (`:152-158`). Later frames come from `WC.ChildFrame`, and secure surfaces live in their own clip frames under UIParent.
5. **Protected frames do not move in a fight** (`:128`). Insecure code cannot set override bindings or secure attributes in a fight, so a fight's keys are set by secure snippets on protected stops (`:87-97`). SecureHelper's `FrameHidden` and `MarkFrame*` fail in a fight (`:129-133`).
6. **Blizzard's focus cycle is untouched.** The Companion window is protected (`Window.lua:933`), and secure code shows and focuses it, in a fight too. Our keys exist only while one of our windows has the focus. Never `useCustomNavigation` (`:73-77`). Unprotected windows open with `WC.ShowPanel` (`:78-87`).
7. **In a fight the window is the Chat tab alone** (`WindowKeys.lua:382`). No tool page is reachable then.
8. **The controller's cursor is never left on a hidden frame** (`:201-205`).
9. **Settings rows behave like Blizzard's** (`:35-41`): left and right change the value, confirm opens a choice, up and down move. The rules also give the mechanism (each row a Blizzard stop, `WC.RowStop`). Step 7 replaces that mechanism and keeps the behaviour, and the rule's text changes with it.
10. **The player's terms** (`player/profile.md`):
    - One cursor, and cross presses only it.
    - A row is a thing or a place.
    - A thing is never dim; only its verb greys, with its reason word.
    - Read-only facts are not stops.
    - On the controller, a hold confirms a spend, sale, send, cancel or destruction. On the mouse, the player clicks a named button, never a timed hold. The player has since agreed (2026-12-09) that the named button showing the exact terms is the mouse's one confirmation, with no second one for destruction (section 3's confirmation rule).
    - No pad glyph, hold or stepper in mouse mode.
    - The sticks are never bound, except in the map's zoom mode.
    - The conversation's verbs are reached by right-clicking its name.

## 3. The design

**A page declares only its model. The layer reads the input mode, and only the layer.** One half of the layer works the model with the controller, the other with the mouse, and the layer owns every secure button for both.

### The model

A **page** is a stack of **places** (`WC.Nav`, as today).

A **place** has:
- a title,
- `sections` (each with a label, a layout, and its entries),
- optional `views` (chips),
- `verbs` (the page's own verbs),
- `details(entry)`, which says what the panel reads,
- optional `canvas` (a map or a chart),
- `closed()` (why it cannot be entered now).

A section's **layout** is `rows`, `tiles` (Home's grid) or `form`.

Every **entry** declares its `kind`, and nothing else decides it:

| Kind | What it is | Rules |
|---|---|---|
| `place` | A door to another place. | Dim, and not a stop, while `closed()` gives a reason. |
| `thing` | Something the player picks: an item, listing, errand, letter or creature. | Always a stop. Never dim. Declares its `use`, its `verbs`, and optionally `fields` (its form) and `step` (the one field the d-pad's left and right change on its row). |
| `field` | A value set in place. | Its own use is what setting it takes: type it, or open its choices. |
| `fact` | A line to read. | Never a stop. |

A thing's **`use`** is what pressing the thing does, declared by the page, or none. A letter's use is Open, a stock item's is Post, a listing's is Buy, and a creature's is Open. A thing's **`verbs`** are everything else it can do. The **place's `verbs`** are the page's own (Scan, Refresh, Map, the tracker), declared apart from any thing's. A thing with a form declares a `Set up` verb, which goes to its fields.

A **verb** is:

```
{ label, run = fn | macro = text, press (the game takes it only from the player's press),
  cost = { spends = copper, consumes = item, sends = to whom, irreversible = true } or nil,
  terms = fn() -> words ("Buy 17 for 39s 95c") and the value they stand for,
  why = fn() -> word or nil (cannot act now), ready, wait }
```

A verb's cost is stated as facts, never as a hold, a confirmation or a weight. Nothing is inferred from a verb's place in a list or from which fields a row happens to have. Nothing in the model names a key, a hold, a button or a menu.

A **field** has a kind:
- `money` (coins),
- `number` (min, max),
- `choice` (names),
- `text` or `area` (typed),
- `slots` (an item grid),
- `capture` (Settings' key rows),
- `button` (a form's own control, never a spend).

Each field has `get`/`set`, optional `steps(dir)` (the next sensible value, such as the next seller's price), and `check(value) -> why`.

The **window** declares its own verbs (the offer) and its views (its tabs).

### What the layer owns

The mode itself: `WC.Mouse()`, `WC.mousePreview` and `INPUT_MODE` move from Engine.lua to the layer. The layer owns one selection per place, kept by the entry's key.

**The controller half:**
- One owner for every binding, replacing WindowKeys', Jobs', ConvMenu's and Rows.lua's.
- It holds keys only while one of our windows has the focus.
- One cursor. The d-pad moves it through stops. Left and right change the value in hand: the thing's declared `step`, or the place's views. A place with views has no stepped rows, and the parity test holds that.
- **Every key has one meaning everywhere:**
  - **Cross** is the thing's `use`, always. A thing with no use takes no cross, and the legend shows none. On a door it goes in, and on a field it sets the field.
  - **Triangle** is always a menu of all the thing's verbs, its use first. It never runs anything directly, whatever the menu's length.
  - **Square** is always a menu of the place's verbs. It never runs anything directly either.
  - **Circle** goes back.
- **A verb with a cost is committed only by a hold**: cross held for the use, or cross held on its menu entry. A verb with no cost is a tap.
- `Set up` opens the thing's form as a place of field rows, with the thing still the subject, so triangle there is the same menu.
- The legend names every key.
- Both menus are `Style.Drawer`, moved from ConvMenu into Core.

**The mouse half:**
- A click selects a thing or goes through a door.
- A double-click is the thing's use, only when that use has no cost.
- Hover gives only the faint light and the tooltip.
- `details` fills the panel, with the thing's `fields` as controls. Money fields Tab from coin to coin, and a choice is a dropdown. `Set up` puts the typing focus on the first field there.
- **The buttons under the details are exactly triangle's list, in the same order** (`Style.VerbDock`, moved from ToolMouse). A right click on the thing opens the same list. **The header band holds exactly square's list.**
- **A verb with a cost is committed only by one click on its named button, showing its exact terms** ("Buy 17 for 39s 95c"). Never from the row: neither a double-click nor the right-click menu commits a cost. Choosing a costed entry in the right-click menu only selects the thing and lights its button.
- No hold, glyph or stepper with the mouse. The player turned down mouse holds for buying; the separate named button with its terms is the deliberate act.

**The confirmation rule, and why the gestures differ.**
- On the controller, cross is also how the player moves through the pages, and it gets pressed again and again, so a cost needs a hold.
- On the mouse, selecting and committing are already two separate acts, so the click on the named button that shows the terms is the deliberate act.
- In both modes, a costed verb's `terms` are read at the commit. If they changed since they were drawn (between the hold's press and its release, or between drawing the button and the click), nothing happens, and the button or legend redraws with the new terms (today's token check).

**Both halves share:**
- One `why` per verb, shown greyed beside a mouse button and dimmed in the legend and the menus.
- One `terms` check at commit.
- One `details` and one form, so validation is written once.

### Protected presses, in both modes and in a fight

`InputPress.lua` owns every secure button, all made at load:

- **Two key buttons for the controller.**
  - `WCInputTap` uses AnyDown.
  - `WCInputRelease` uses `useOnKeyDown` false with AnyDown and AnyUp. Holds and the offer use this one.
  - The key owner binds cross, square, triangle and L3 to whichever button the verb needs.
- **A fixed pool of clipped surfaces for the mouse.** Each lies over a named verb button, acts on LeftButtonUp, and a state driver hides it as a fight begins.
- **One arming function.** In PreClick, out of a fight, it sets the button's macro text to the verb's `macro`, or to `/run WCInputPress()` for a `press` verb, which runs it through Core's gate (`WC.Press`).

A verb with neither `macro` nor `press` is a plain button, which still works in a fight. No button ever `/click`s another, so `WCFootPress1`'s copy step goes. The offer is a window verb on the same buttons: L3 on the controller, a surface in the window's foot with the mouse.

**In a fight:**
- The key owner lets go of its keys as the fight begins, while it still can. The surfaces hide.
- Every `macro` or `press` verb gives the reason "Fight" in both modes, where today only the controller's macro rows do (`ToolPage.lua:137`).
- The Chat tab's fight keys (scroll, conversation, close) are built once at load from the Chat page's declaration, as the secure OnEnter snippet `FightReady` writes today.

### The Compendium fits

`BookModels.lua` already builds places and entries. It declares `kind` where `UI.selects` now guesses:

- `it.act` and `it.secure` become verbs; "Target and mark" is a `macro` verb.
- `it.box` becomes a `text` field.
- Home's tiles become a `tiles` section, drawn by `Style.Tiles` (BookTab's tiles moved there).
- The preview becomes `details`, with its small map as an embedded canvas.
- Map becomes the place's verb, replacing three declarations.

The map place and the chart place are **canvases**: a place with no rows that draws and hit-tests itself. The layer turns input into intents:
- `aim(dx, dy)`: the d-pad's aim, or the pointer's position.
- `pan(dx, dy)`: a drag, or the left stick in zoom mode.
- `zoom(steps, at)`: the wheel, or the right stick.
- `pick(at)`: cross, or a click.

A pick with several things under it opens the layer's menu. The canvas's own verbs (Heat, Unwalked, Range) go on the stick clicks (R3 first) with the controller and on small tool buttons along its top edge with the mouse. BookMap's drag, wheel and chooser code moves into the layer, and the canvas keeps the drawing.

### The Companion window fits

- **Tabs** are the window's views: L1 and R1, or a click, as today.
- **Chat** is a place:
  - Its views are the conversations (ConvList).
  - Its canvas is the transcript, a reading surface the d-pad or wheel scrolls.
  - Each running request in it is a thing with a Cancel verb, which the mouse clicks where it stands. The controller has no cursor in a reading surface, so the Chat place declares "Cancel newest" among its page verbs, in square's menu.
  - The conversation in view is the place's thing. Its verbs (Send queued, Rename, Clear, Compact, Start over) are in triangle's menu with the controller, and a right click on its name with the mouse (the profile's term).
  - Ask is a `text` field. The layer shows it where the mode has a keyboard, which is the mouse.
- **The window's protection, its secure show and its fight rules stay where they are.** The layer adds no focus of its own.

### Settings fits

SettingsPage's rows are already declared (`WC.SettingsPage.Add`); they become fields of a `form` section. Rows.lua goes. The standalone Settings window gets the same controller half, because the layer binds keys for whichever of our windows has the focus.

### New Style parts

- `Style.Tiles` (from BookTab)
- `Style.VerbDock` (from ToolMouse)
- `Style.Drawer` (from ConvMenu, with its art moved to Core)

The surface's clipped holder is not a visual part.

## 4. What goes, and the order

**What goes:**
- ToolMouse.lua, and ToolPage's controller half. What remains is renamed `Page.lua` and never reads the mode.
- `isThing`, `isDim`, `cannotAct`, `live`, `chevron`, `cantOf`'s fight case, `UI.selects`, `UI.litStop`, and the two Compendium cursors.
- `WCToolCross`, `WCToolHold`, `WCToolPress` and `WCToolRelease`; `macroSurface`; `WCBookPress` and the Compendium's row surface; `WCFootPress1`; Offer's own key button.
- BookTab's rows, verb dock, row menu and mouse controls.
- `sellPlace` (the form place the layer lays from the item's declared fields replaces it); the second Send form; AuctionBuying's paired order and quantity code; `X.MoneyRow`'s `direct`, `done` and `validate` options.
- `scanRow` and its countdown branch.
- Rows.lua; Jobs' `keyOwner`; ConvMenu's mouse code and its timed holds; every `page.pad`.
- Every `WC.Mouse()` outside the layer.

**What moves:**
- BookMap's mouse handling, into the layer.
- `WC.CanType`, into the layer.
- Style's hover and pressed-shade switching. The layer sets these once at `INPUT_MODE`, so Style no longer asks the mode.

**What guards it:** `tools/luarules.py` gains a rule that fails any read of the mode, or any `INPUT_MODE` subscription, outside `addon/WowCompanion/Input*.lua`.

**The order.** Each step ships with the game working and deletes what it replaces. "Live" marks the steps the player must click through in game, in both modes.

1. **Kinds declared.** Every page sets `kind`, and the guessing goes. No behaviour should change. *Live, both modes, each tab:* doors dim away from the auction house and the mailbox; errands are never dim.
2. **Use, verbs, costs.** A thing's `use` and `verbs` and the place's `verbs`, each verb with its cost as facts, replace `press`, `square`, `more`, `menu`, `commands`, `page = true`, `hold = WC.HOLD`, `expect` and `mouseToken`. The menu entries for confirmations, and Sell's `SET_UP`, go. Scan leaves the list. *Live, both modes:* each key change listed in §5, post, buy, bid, cancel, an errand's macro step, a changed price refusing the commit, and a fight beginning mid-hold.
3. **Fields and forms.** One form per thing, so the second copies of Sell, Send and Buy go. *Live, both modes:* post with a typed price and quantity, bid, commodity quantity, send with COD.
4. **Presses.** InputPress.lua replaces every button in §1's secure table except the fight's. game-code-rules `:42-56` is rewritten. *Live, both modes:* the offer, a reload offer, an errand macro, Target and mark, and a fight beginning with an offer pending.
5. **Compendium on the page host.** Rows, tiles, details and the two canvases. *Live, both modes:* Home, lists, a thing's page, the map's zoom mode with the sticks, the chart, and a fight beginning on the tab (the sticks must come back).
6. **The window and Chat.** One key owner, `Style.Drawer`, the fight snippet built from the declaration. *Live, both modes, in and out of a fight:* tabs, conversations, cancel newest, the menu, the offer, minus in a fight.
7. **Settings.** Rows.lua goes, and rule `:35-41`'s mechanism text is updated. *Live, both modes:* the tab and the standalone window, a dropdown, a slider, a key capture.
8. **The guard and the cleanup.** The luarules rule. A parity test that drives every harness model through both halves. It fails when a verb cannot be reached in one mode, when the mouse's foot list or header differs from triangle's or square's list, or when a costed verb commits by anything other than a hold (controller) or one click on its named button with its terms (mouse). The CLAUDE.md "Input mode" line and Engine.lua's header updated. The old mouse and parity tests are rewritten onto the layer.

Steps 1, 2 and 4 underpin the rest. Step 6 does not depend on 5 and can go earlier.

## 5. Walls

- **One secure button cannot serve both modes.** A key must be bound to its button, and a click must land on the button under the pointer. A button cannot hand its macro to another, and attributes cannot be set in a fight. So the layer has two button kinds and one arming function. Pages never see the difference.
- **No protected press on a tool page in a fight.** This is true today too: the window is Chat alone. Insecure code cannot set keys or macros mid-fight, so a fight's keys must be fixed at load in secure snippets. If a tool page ever needs a press in a fight, it needs protected rows whose keys are set by their own secure OnEnter (the bags' way), declared at load. That is outside this design, and I would not fake it.
- **A reading surface has no controller cursor.** Things inside the transcript are reached by the controller only through the "newest" rule. That is a rule about which one, not a guess, but it is the one place where the controller reaches less than the mouse.
- **One meaning per key moves some controller keys.** The profile says controller mode must not change while mouse mode is built; this design breaks that, deliberately. Each change comes from a key that used to mean different things on different rows. The player sees each one in game in step 2:
  - **Counter, the home place.** Scan stops being a row and becomes an entry in square's menu (a tap).
  - **Sell, a stock row.** Cross still holds to Post. Hold back moves from square to triangle's menu, and Set up moves from triangle-runs-directly to triangle's menu.
  - **The Sell form.** Post stops being a row. It is the item's use, so it sits first in triangle's menu, committed by holding cross on that entry. The form's rows are fields only.
  - **Compendium.** Guide me moves from square to triangle's menu, because it is the thing's verb. Map moves from triangle to square's menu, because it is the page's.
  - **Errands.** Guide here moves from square to triangle's menu. Show/Hide the tracker moves from triangle's drawer to square's menu. Remove errand stays in triangle's menu, held.
  - **Chat.** Cancel newest moves from a direct square to an entry in square's menu.
  - **Settings.** A choice's cross opens our drawer instead of Blizzard's menu.

  Every menu press is now one press more than a direct key was. That is the cost of a key never changing what it does.
- **Not yet measured: the mouse on the house through a secure button.** The controller's house presses go through a secure macro (`/run`). The mouse's go through a plain click today (`ToolMouse.lua:150-157`). Step 4 sends the mouse's `press` verbs through the secure surface too, which has not been tried on the house. That is part of step 4's live test. If a plain button bound to a key turns out to carry the player's press for the house, the `/run` indirection goes as well; that has never been measured alone.
- **Out of reach, by rule rather than by a wall.** The Simple Controller suite (its own repository, never reading Core) and DungeonNav (another author's window).
