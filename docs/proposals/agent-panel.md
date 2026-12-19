# Agent Side Panel in Conversation

The Chat side panel lets any in-game agent put structured Companion views beside its answer. Once open, the panel belongs entirely to the player and the addon: **every control acts locally and immediately, with zero path back to the agent**, and the panel runs the same **address, link, and page language** (`WC.Pages`) that powers the Compendium, Errands, Counter, and Settings tabs.

---

## 1. Core Principle: Local Only (Zero Talk-Back)

In round 2, the panel included a talk-back path (`sendReply`, `sentReplies`, the `choices` section, `reply` on list/action rows, `send` actions, `WowCompanion_Strip.Command("ask ...")`, and `WC.Link.Unheard()` / `"Offline"` states). That violated the fundamental boundary between conversation and UI: talking to the agent happens by voice or the Ask line, while a panel in the window is the player's own local workspace.

### What was removed
- `addon/WowCompanion_Agent/Panel.lua`: `sendReply`, `K.sentReplies`, `COMPANION_HEARD` listener, `inspectKind`/`inspectId` menu hack, and every call to `WowCompanion_Strip.Command` / `WC.Link.Unheard`.
- `addon/WowCompanion_Agent/PanelBuild.lua`: `addChoices` (`choices` section), `e.reply` in `addList`, `b.reply` and `b.send` in `addActions`, `sendReply`/`sentReply` plumbing, plus ~310 lines of duplicated hand-rolled `addThing` builders replaced by `WC.Pages.Resolve`.
- `src/agent/spoken.rs`: `options` (`choices`), `reply`, `send`, `open_kind`/`open_id`, and old `kind`/`id`/`ids` parallel naming.
- `agent/rules.md` & `crates/wowsim-core/tests/agent/panel.rs`: all `choices`, `reply`, and `send` references and strip-reply tests.

### What replaces `choices` (derived from first principles)
When an agent presents multiple options (farm routes, gear upgrades, errands, market plays), the player does not want a survey form that emails the agent back — they want to **inspect, compare, and act locally**:
1. **Side-by-side comparison (`compare`)**: real live metrics from the game, Compendium, and Market in a striped `Style.Container` table, with every option below as a door link (`to`) into its full page.
2. **Browsable option doors (`list` with `to` or inline `page`)**: each option is a standard door (chevron) that opens either a real Companion address (`to = "zone:1451"`, `"plan:Silithus"`, `"npc:11735"`) OR an inline sub-page (`page = { title, views?, sections? }`) right on the panel's `WC.Nav` stack (Cross in, Circle back). Inside each option, the player can inspect its map, prices, live counts, Guide me, Open in tab, or press a local macro. If they want to tell the agent what they decided, they speak or type in Chat as everywhere else.

### Control Audit (Every Control in the Panel)

| Control | Input (Controller / Mouse) | Effect | Local & Immediate? |
|---|---|---|---|
| Focus panel / return to Chat | **R2** (Chat → Panel) / **L2** (Panel → Chat) | Native Blizzard `FrameControlsManager` focus switch (`WowCompanionLog` ↔ `WowCompanionPanel`), moving the bronze `FrameGlow` and L2/R2 jump hints while keeping both panes at full opacity | Yes |
| Close panel | Circle at panel root (out of combat), Mouse dock `Close`, Panel `More > Close panel` (out of combat) | Sets `st.open = false`, hides `WowCompanionPanel` (returning focus to Chat), restores full-width Chat (Chat `More > Panels` opens the picker) | Yes |
| Walk rows / scroll | D-pad Up/Down / Scroll wheel | Moves the one `Style.Lamp` cursor / scrolls content | Yes |
| Switch views | D-pad Left/Right / Click `Style.Chips` | Updates active chip on current `WC.Nav` entry (works at any depth) | Yes |
| Follow link / open door | Cross / Click door (or Double-click / `Open` on thing) | Pushes resolved `WC.Pages` address or inline `page` onto `WC.Nav` | Yes |
| Go back | Circle at depth > 1 / Click back arrow or `Style.Trail` crumb | Pops `WC.Nav` stack, restoring cursor, scroll, and chip | Yes |
| History | Mouse dock `Panels (N)`, Panel `More > Earlier panels`, Chat `More > Panels` | Opens the `Panels` history list (pushed at depth 2 when a panel is open, or root when closed); pick swaps/opens active panel | Yes |
| Open in owning tab | Mouse dock `<Tab>`, `More > Open in <Tab>`, action `open_tab: true` | Calls `WC.Pages.OpenInTab(addr, from)` (Circle in that tab returns to Chat) | Yes |
| Guide me | Square / Mouse dock `Guide me` / `More > Guide me` / `guide` action | Aims nav arrow (`WC.Aim.Set` / `errands.aim`) | Yes |
| Pin on map | `More > Pin on map` / `pin` action | Replaces the panel pin via `pins.set` | Yes |
| Protected macro press | Cross (`WCWinCross`, tap or `WC.HOLD`) / Mouse secure overlay | Runs `SecureActionButtonTemplate` macro on hardware press (`"Fight"` in combat) | Yes (player press) |
| Reload | Cross (`WCWinCross`) / Mouse secure overlay on the Reload UI row | A `reload` message (a look's, a `reload` step's, Link's running low) puts a Reload UI action (`/reload`) on top of the conversation's panel root, a panel of its own when none is open; the reload clears it, closing the panel too | Yes (player press) |
| Errand press | Cross / Mouse secure overlay on Errands rows | Runs errand's own `WC.Errands.State(e).press` | Yes (player press) |
| Map pin click | Mouse click on `WC.MapView` pin/stop | Selects matching row in list | Yes |
| More menu | Triangle / Right-click anywhere in panel | Opens `WC.ConvMenu.Show` with local row & panel verbs | Yes |

Zero controls send messages over `WowCompanion_Strip.Command`, check `WC.Link.Unheard()`, or wait on the PC companion.

---

## 2. Addresses, Links, and One Shared Application Language (`WC.Pages`)

The Companion window already has one vocabulary: `Style.*` parts, `WC.Nav` stacks, `Style.Chips` views, `WC.Lines`, `WC.MapView`, `WC.Chart`, and each tab's live data models. `addon/WowCompanion/Pages.lua` (`WC.Pages`) unifies them into one address scheme and page protocol with zero parallel naming and zero cross-addon coupling.

### Canonical Address Scheme (Derived Directly from Existing Tab Keys)

| Tab | Address | Derived from | Panel View | Tab Opener (`Open in <Tab>`) |
|---|---|---|---|---|
| **Compendium** | `item:<id>`, `npc:<id>`, `object:<id>`, `quest:<id>`, `recipe:<id>` (+ sub-levels `known:<id>`, `sell:<id>`, `drop:<id>`, `teachers:<id>`, `npcloot:<id>`, `credits:1`, ...) | `BookFind.lua` `P.thing(key)` | Real `BookModels.M.of` sections + `Style.TipBlock` / `WC.MapView` + onward `to` links | `Compendium` (`C.OpenPlace` / `C.OpenFrom` with `from` back-link) |
| **Compendium** | `zone:<mapID>`, `compendium` (`:home`, `:nearby`, `:todo`, `:zones`, `:recipes[:<line>]`, `:profession:<line>`, `:pick:<need>`, `:market`, `:haul[:<map>]`, `:zonequests:<map>`, `:section:<key>\|<label>`) | `BookFind.lua` `P.list(set, arg)` | Real `BookModels.M.of` list + `Style.Chips` filters + `WC.MapView` | `Compendium` (`C.OpenPlace` with `from` back-link) |
| **Compendium** | `chart:<itemID>[:<house>]` | `BookFind.lua` `P.chart(id, house)` | `WC.Chart` + `24h`/`7d`/`30d`/`All` chips + Market stats + ladder + item/buy links | `Compendium` (`P.chart` via `C.OpenPlace`) |
| **Errands** | `errands`, `plan:<name>`, `errand:<id>` | `ErrandsRoute.lua` `front`, `plan:<name>`, `errand:<id>` | Slabs, stops, route `WC.MapView`, live `Style.StateRow`, press verbs, links to plan & subject | `Errands` (`WC.Companion.Open("errands", ...)` via `tool:Linked`) |
| **Counter** | `counter`, `counter:sell[:<id>]` (alias `selling[:<id>]`), `counter:buy[:<id>]` (alias `buy[:<id>]`), `counter:posts`, `counter:bids`, `counter:inbox`, `counter:send` | `AuctionCounter.lua` `WC.Companion.Opens("selling"|"buy")` + place IDs | Live listings, bids, sell plan, bought this visit and an item's buy chart, inbox letters, all linking onward to `item:<id>` / `chart:<id>` | `Counter` (`WC.Companion.Open("selling"|"buy"|"counter", ...)` via `tool:Linked`) |
| **Settings** | `settings`, `settings:<section>` | `SettingsPage.lua` `row.section` | Live status facts, setting values, local action buttons | `Settings` (`WC.Pages.ShowTab("Settings")` + `WC.SettingsPage.ScrollTo`) |
| **Character** | `equip:<slotID>` | WoW inventory slot ID | Resolves live to worn `item:<id>` (or empty slot fact) | `Compendium` (for equipped item) |

### Link Model
- **A link is an address (`row.to`).** Every link row renders as a door with a chevron (`Style.List`).
- **Following a link inside the panel** calls `WC.Pages.Resolve(addr, { viewKey })` and pushes it onto the panel's `WC.Nav` stack (Cross in, Circle back; cursor, scroll, and active view chip preserved at every level).
- **Onward browsing works identically to the tabs**: an item's `Get it` leads to a source creature (`npc:<id>`), the creature leads to its zone (`zone:<mapID>`) and its map/quests/wares/drops, an item's `Price > History` leads to `chart:<id>`, `View listings` leads to `counter:buy:<id>`, `in bags` leads to `counter:sell:<id>`, an errand leads to its plan (`plan:<name>`) and its item/NPC.
- **Opening in its own tab** is available on every addressable page and link row (`Open in Compendium`, `Open in Errands`, `Open in Counter`, `Open in Settings`), passing a `from` back-link (`{ key, tab = "Chat", trail, back }`) so pressing Circle in that tab returns directly to Chat.

---

## 3. Component Map (Components First)

### Existing Core parts reused directly
- `Style.lua`: `Well`, `PageRock`, `Spine`, `SpineCovers`, `VineLine`, `Hairline`, `Hairframe`, `Container`, `List`, `Lamp`, `RowHover`, `RowPressed`, `Chips`, `Trail`, `Button`, `ButtonLook`, `TipBlock`, `ItemTip`, `TipHeight`, `Bar`, `Progress`, `Icon`, `IconDim`, `IconKind`, `StateRow`, `Joint`, `Charge`, `Legend`, `Money`, `Count`, `Yards`, `Ago`, `Clock`, `SPLIT`, `PANEL_PAD`, `HEAD_PAD`, `HEAD_END`, `CLEAR`, `SEAM`, `CHIP_H`, `OVER_SHADE`.
- `Nav.lua`: `WC.Nav` place stack (cursor, scroll, per-level `filter` chip) and `WC.Nav.Fold`.
- `Chart.lua`: `WC.Chart` price history plot + gone volume bars.
- `Lines.lua`: `WC.Lines` (extracted from `ToolPage.lua`; used by `ToolPage`, `Panel`).
- `MapView.lua`: `WC.MapView` (extracted from `ErrandsRoute.lua`; used by `ErrandsRoute`, `Panel`).
- `LiveValue.lua`: `WC.LiveValue` (pure-API live reader for counts, cooldowns, quests, prices, distances, errands).
- `ScrollBar.lua`, `ItemNames.lua`.

### New & Extracted in Round 3
1. **`addon/WowCompanion/Pages.lua` (`WC.Pages`)**: Core address parser, `FromPlace` converter, page provider registry, `equip:<slot>` resolver, and tab-opener dispatch (zero dependencies outside Core; dev-load safe via `WC.Kept`).
2. **`addon/Harvest_Checklist/Provide.lua` + `BookTab.lua`**: Exposes Compendium's real `BookModels.M.of` pages (`thing`, `zone`, `list`, `home`, `chart`) through `WC.Pages.Register("compendium"|"chart", ...)` — eliminating the duplicated `addThing` code from `PanelBuild.lua` — and generalizes `BookTab.lua`'s `C.OpenPlace(from, place)` (nil-safe `from`, handles `thing`, `compendium`, `chart`).
3. **`addon/WowCompanion_Errands/ErrandsPages.lua` + `ErrandsRoute.lua`**: Exposes `errands`, `plan:<name>`, and `errand:<id>` through `WC.Pages.Register("errands", ...)` and adds `WC.Companion.Opens("errands", ...)` to `ErrandsRoute.lua`.
4. **`addon/WowCompanion_Bags/CounterPages.lua` + `AuctionCounter.lua`**: Exposes `counter`, `counter:sell`, `counter:buy`, `counter:posts`, `counter:bids`, `counter:inbox`, `counter:send` through `WC.Pages.Register("counter", ...)` and adds `WC.Companion.Opens("counter", ...)` alongside existing `selling` and `buy`.
5. **`addon/WowCompanion/SettingsPage.lua` + `Window.lua`**: Exposes `settings` and `settings:<section>` through `WC.Pages.Register("settings", ...)` + `WC.SettingsPage.ScrollTo(section)`, wired to `Window.lua` via `WC.Pages.SetShowTab` (zero Core -> Agent dependency).

---

## 4. Agent Step Contract (`kind = "panel"`)

The step carries a panel object with an optional title. To close it, set `close` on the step. The agent’s step log identifies dropped sections by index.

### Direct address (most compact)
```json
{ "kind": "panel", "panel": {"to":"item:8170"} }
```

### Composed page or multi-view page (`Style.Chips`)
```json
{
  "title": "Silithus Prep",
  "views": [
    { "label": "Item",   "to": "item:8170" },
    { "label": "Prices", "to": "chart:8170" },
    { "label": "Plan",   "sections": [ ... ] }
  ],
  "sections": [
    { "kind": "page",    "to": "npc:11735", "part": "quests" },
    { "kind": "map",     "map": 1451, "route": true, "marks": [{ "to": "npc:15170" }, { "x": 51.2, "y": 38.4, "label": "Camp" }], "areas": [{ "x": 45, "y": 40, "radius": 10, "tone": "area" }] },
    { "kind": "chart",   "item": 8170, "house": "Horde", "span": "7d", "line": 1653 },
    { "kind": "compare", "label": "COMPARE", "items": ["item:8170", "item:14047"], "metrics": ["price", "vendor", "bags"] },
    { "kind": "list",    "label": "OPTIONS", "entries": [
      { "to": "plan:Silithus" },
      { "label": "Silithus loop", "detail": "Scorpids + sandworms", "page": { "title": "Silithus loop", "to": "zone:1451" } }
    ] },
    { "kind": "plan",    "label": "PREP", "steps": [{ "to": "quest:9002" }, { "to": "item:8170", "need": 20 }] },
    { "kind": "live",    "label": "LIVE", "values": [{ "kind": "bag_count", "id": 8170, "need": 20 }, { "kind": "gold" }] },
    { "kind": "actions", "label": "ACTIONS", "buttons": [
      { "label": "Target Rutgar", "macro": "/target Rutgar Glyphshaper" },
      { "label": "Guide to Camp", "guide": { "to": "npc:15170" } },
      { "label": "Posts", "to": "counter:posts", "open_tab": true }
    ] },
    { "kind": "facts",   "label": "NOTES", "rows": [{ "key": "Focus", "value": "Bleed-friendly mobs" }] }
  ]
}
```

Rules enforced by the contract:
- **Zero talk-back**: `choices`, `options`, `reply`, and `send` do not exist in the serializer or addon.
- **IDs & addresses, never invented numbers**: every entity, price, count, distance, tooltip, quest, and errand is read live from game/Compendium/Market/Errands APIs.
- **One answer, one panel update**: opening a panel replaces the conversation's active panel and appends to its history (up to 10 kept per conversation, restored across `/reload`).

---

## 5. Input Design & Layout (Controller and Mouse)

Unchanged from the approved round-2 layout and `docs/ui-style.md` §4 / §6:
- **Layout**: `Style.SPLIT` (55% transcript left, `Style.SEAM` + `Style.Spine` + `Style.SpineCovers` at `Style.OVER_SHADE`, 45% `WowCompanionPanel` sibling frame anchored directly to `WowCompanionLog` over the right well with opaque `Style.Well(..., "claude")`, `Style.PANEL_PAD` margin).
- **Controller (real Blizzard `FrameControlsManager` focus)**:
  - New panels arrive passively while Chat keeps focus (never stealing focus from Chat or gameplay; **R2** jumps to Panel, **L2** returns to Chat).
  - Chat focused: Chat glows, both panes stay at 100% opacity, Panel has no row lamp and shows Blizzard's **R2** jump hint; Cross is free on Chat, Circle closes window (out of combat), Square cancels live job, Triangle opens More.
  - Panel focused (`WC.Nav`): Panel glows with its own rectangular bronze `FrameGlow`, both panes stay at 100% opacity, Chat shows Blizzard's **L2** jump hint under the transcript; `Style.Lamp` lights the one cursor row; drilled-in sub-places show `Style.Trail` inside the panel well; D-pad Up/Down walks rows; D-pad Left/Right steps view chips at the current stack level; Cross follows link (`to`/`go`) or runs the row's press through `WCWinCross`; Circle pops one level when drilled in (or closes the panel at root out of combat, returning focus to Chat; no-op at root in combat); Square is `Guide me`; Triangle is `More`.
  - Unfocused (world or another window focused): both `WowCompanionLog` and `WowCompanionPanel` fade together to 55%.
  - Combat: both `WowCompanionLog` and `WowCompanionPanel` keep Blizzard focus and secure glow-child bindings (`WCWindowState` / `WCPanelState`); **L2/R2**, **Minus** toggle of both windows, and **L1/R1** `Chat ↔ Compendium` all work in combat; macro rows grey with `"Fight"`.
- **Mouse (`WC.Mouse() == true`)**:
  - No pad glyphs, no legend, no hold. Chat header band stays clickable; drilled-in levels show `Style.Trail` inside the panel well.
  - Doors and commands light with `Style.Lamp` on hover and act on one click (protected macros use clipped `SecureActionButtonTemplate` overlays).
  - Things select on click, stay lit, open on double-click, and show named `Style.Button` verbs anchored to the bottom dock (`Open`, `Guide me`, `<Tab>`, `Panels (N)`, `Close`). Right-click opens `More`.

---

## 6. Triggering & Testing

- **Real step**: `WC.Link.Run({ kind = "panel", to = "item:8170" })` (or composed `sections`/`views`).
- **Live preview**: `python -I tools/guard.py tools/preview.py Chat --setup <setup.lua>` (setups and screenshots in `S:\wc-worktrees\panel3-neon-shots\`).
- **Automated tests**: `wc-dev cargo test --manifest-path crates/wowsim-core/Cargo.toml --release --test agent panel::`, `wc-dev cargo test --workspace`, `wc-dev verify all`.
