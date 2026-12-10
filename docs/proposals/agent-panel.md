# Agent Side Panel in Conversation

A design for letting any in-game agent open a structured side panel beside its answer on the Chat tab, built from the same reusable components as the Compendium, Counter, and Errands, following `docs/ui-style.md` and `docs/proposals/input-ux.md`.

## 1. Scope (from the player forward)

Everything an in-game agent should be able to put beside its answer, organized by what the player wants to see or do, never by what table happens to exist today:

| # | Player need | What the panel shows | Data source (never invented) | Component |
|---|---|---|---|---|
| 1 | **A Compendium thing** (whole or one section) | Item (tooltip, bag/bank counts, vendor & AH price, sources, uses), Creature/NPC (level, type, services, places map, wares, lessons, quests, drops), Object/Node (gather skill, places map, gave items), Quest (live log status & objectives, givers, chain), Recipe/Spell (icon, output, live reagent counts vs needed, craft cost vs product value, cooldown, where learned), Zone (map, walked %, known/nearby/to-do counts) | Game APIs (`C_Item`, `C_Spell`, `C_QuestLog`, `C_Map`) + `compendium`, `market`, `loot` capabilities (Harvest vs Claims provenance kept apart) | `Style.List`, `Style.TipBlock`, `WC.MapView`, `WC.Chart`, `WC.Lines` |
| 2 | **A map** (marks, areas, routes, player) | Zone art with overlays and shaded ground, player arrow + facing, named pins (by NPC/object ID or coordinates), shaded areas/roam zones, numbered route stops connected by gold legs. Every mark is also a row in the `Style.List` below so the controller can walk every pin (gold ring follows cursor) and press Square for `Guide me`. | `mapArt` + `compendium`/`itemSource` + `C_Map` | **`WC.MapView`** (extracted from `ErrandsRoute.lua`) + `Style.List` |
| 3 | **Prices & history** | Live price-over-time dot chart with gone volume bars and optional reference line, time-span chips (`24h`, `7d`, `30d`, `All`), house floor, median, listed/gone counts, scan age, and auction ladder table. Also multi-item price lists. | `market` + `price` capabilities (`WC.Market`) | `WC.Chart` + **`WC.Lines`** (extracted from `ToolPage.lua`) |
| 4 | **A comparison of options** | Side-by-side metric table for 2+ real items, creatures, recipes, or equipped slot vs candidates (live prices, vendor value, bag count, item level, distance, craft cost) plus selectable door rows below to open any option's full details (tooltip, chart, map). | Game APIs + `compendium` + `market` | **`WC.Lines`** (striped table in `Style.Container`) + `Style.List` |
| 5 | **A pick list / ranked list** | Ordered things (items, NPCs, quests, recipes, zones, spots, errands) in labelled runs with real icons, names, live right-hand values, and optional view chips. Cross opens details or acts; Square guides where applicable. | Game APIs + `compendium` + `market` + `errands` | `Style.List`, `Style.Chips`, `WC.Nav` |
| 6 | **A plan / checklist / route with progress** | An existing Errands plan (live from `WC.Errands`) OR a prerequisite/prep chain whose steps compute completion and progress live from real game state (quest done/active, item count `got/need`, spell known, errand done) — never a fake in-place toggle — with route map and `Guide me`. | `errands` capability + `C_QuestLog`, `C_Item`, `C_SpellBook` | `Style.List`, `Style.StateRow`, `Style.Joint`, **`WC.MapView`** |
| 7 | **An errand** (live or proposed) | Live errand state, progress, distance, map stop, and its press verb (or a one-press command to add a proposed errand). | `errands` capability (`WC.Errands`) | `Style.StateRow`, **`WC.MapView`**, **`WC.Lines`** |
| 8 | **Buttons that act** | Protected actions (equip, cast, use, `/reload`, `/console`, trade press) executed strictly through a `SecureActionButtonTemplate` press of the player's (tap for free acts; `WC.HOLD` hold for cost/destructive acts; macro text always shown; greyed `"Fight"` in combat). Unprotected companion commands (`Guide me`, `Pin on map`, `Open in Compendium`, `Copy to chat`, `Add errand`). | `SecureActionButtonTemplate` + `WC.Press` + `nav`/`pins`/`errands`/`WC.Companion.Open` | `Style.List` (`command` rows) + `Style.Charge` + `Style.Button` |
| 9 | **A choice the player answers** | Options the player picks with one tap/click (free act, never a hold), sending a structured `ask <slot> <reply>` back to this conversation via `WowCompanion_Strip.Command`. Options may reference a game thing for live icon/inspection before picking. | `WowCompanion_Strip.Command` + `WC.Link.Unheard()` | `Style.List` (`command` rows) |
| 10 | **Live values that update** | Auto-refreshing (0.5 s while visible + game events) timers, cooldowns (spell/item/aura/countdown), counts (bag/bank/currency/gold/free slots), progress bars (quest objectives, XP, reputation, skill rank, target count), live AH floor/scan age, and live distance/zone. | Game APIs + `market`/`nav`/`errands` | **`WC.LiveValue`** (new Core module) + `WC.Lines` + `Style.Bar` |
| 11 | **Character / gear / quest snapshots** | Currently equipped slot tooltip (`equip:<slotID>`), active quest log items, recipe readiness, session/creature haul tallies. | Game APIs + `loot`/`compendium` | `Style.TipBlock`, **`WC.LiveValue`**, `Style.List` |

## 2. Component Map (Components First)

### Existing Core parts reused directly
- `Style.lua`: `Well`, `PageRock`, `Spine`, `SpineCovers`, `VineLine`, `Hairline`, `Hairframe`, `Container`, `List`, `Lamp`, `RowHover`, `RowPressed`, `Chips`, `Trail`, `Button`, `ButtonLook`, `TipBlock`, `ItemTip`, `TipHeight`, `TipLeast`, `Bar`, `Progress`, `Icon`, `IconDim`, `StateRow`, `Joint`, `Charge`, `Legend`, `Money`, `Count`, `Yards`, `Ago`, `Clock`, `FONT`, `SIZE`, `PANEL_PAD`, `HEAD_PAD`, `HEAD_END`, `CLEAR`, `SEAM`, `CHIP_H`, `OVER_SHADE`.
- `Nav.lua`: `WC.Nav` place stack and breadcrumb folding (`WC.Nav.Fold`).
- `Chart.lua`: `WC.Chart` price history plot + gone volume bars.
- `ScrollBar.lua`: `WC.ScrollBar.Build`.
- `ItemNames.lua`: `WC.ItemName`, `WC.ItemIcon`, `WC.ItemQuality`.

### Extracted from existing pages (old code deleted in the same change)
1. **`addon/WowCompanion/Style.lua`**: export `Style.SPLIT = 0.55` (previously local `SPLIT` in `ToolPage.lua`) so ToolPage and the Chat side panel share the one split constant.
2. **`addon/WowCompanion/Lines.lua` (`WC.Lines`)**: extracted from `ToolPage.lua`'s inline `lineParts`, `hideLine`, and `layLines` (headings with thin vine, key/value facts, wrapped text, icons, ladders with volume bars, striped multi-column tables inside `Style.Container`, hover/click pick rows). `ToolPage.lua` migrates onto `WC.Lines` and deletes its inline copy.
3. **`addon/WowCompanion/MapView.lua` (`WC.MapView`)**: extracted from `ErrandsRoute.lua`'s inline `routeFrame` / `drawRoute`, generalized to render any zone map via the `mapArt` capability with bronze `Style.Hairframe`, shaded art + overlays, numbered `Style.Joint` route stops + gold `CreateLine` legs, atlas/icon pins with soft shadow + gold selection ring (`MiniMap-TrackingBorder`), shaded areas (`MapArt.LOOK.area`/`roam`), and live player `MinimapArrow`. `ErrandsRoute.lua` migrates onto `WC.MapView` and deletes its inline map code (and drops `Harvest_Checklist` from `WowCompanion_Errands.toc` `OptionalDeps`).
4. **Capability providers (no direct cross-addon coupling)**:
   - `Harvest_Checklist/Provide.lua`: registers `mapArt` (`new`, `look`, `size`) and `compendium` (`thing`, `search`, `zone`, `mapFor`) capabilities.
   - `WowCompanion_Market/Price.lua`: registers `market` (`item`, `history`, `house`, `ladder`) capability alongside `price`.
   - `WowCompanion_Errands/Errands.lua`: registers `errands` (`list`, `get`, `plan`, `state`, `where`, `measured`, `aim`, `add`) capability.

### New Core / Agent parts
1. **`addon/WowCompanion/LiveValue.lua` (`WC.LiveValue`)**: pure-API live evaluator for counts, gold, currencies, cooldowns, auras, quests, skills, XP, reputation, distance, zone, prices, scan age, countdowns, equipped slots, and errands.
2. **`addon/WowCompanion_Agent/Panel.lua` (`WC.Panel`)**: the Chat tab's side panel controller & renderer, built exclusively from `Style.*`, `WC.Nav`, `WC.Lines`, `WC.MapView`, `WC.Chart`, `WC.LiveValue`, and `WC.ConvMenu`.

## 3. Agent Step Contract (`kind = "panel"`)

Engine-agnostic (identical across Claude, Codex, and AGY/Gemini): one plain step in `steps`. Because `claude.cmd` and `agy.cmd` pass `--json-schema` through Windows `cmd.exe` (8,191-char command-line cap), the step carries `title` (optional), `close` (optional), and `panel` (a JSON string holding `sections` or `views`, parsed and validated into typed Lua tables by `src/agent/spoken.rs`). Inside `panel`:

```json
{
  "kind": "panel",
  "title": "Optional title",
  "close": false,
  "views": [
    { "label": "Summary", "sections": [ ... ] },
    { "label": "Prices",  "sections": [ ... ] }
  ],
  "sections": [
    { "type": "thing",   "kind": "item|npc|object|quest|recipe|zone|equip|errand|plan", "id": 123, "part": "summary|prices|sources|wares|quests|drops|reagents" },
    { "type": "map",     "map": 1451, "route": true, "marks": [{ "kind": "npc", "id": 15176 }, { "x": 51.2, "y": 38.4, "label": "Camp" }], "areas": [{ "x": 45, "y": 40, "radius": 10, "tone": "area" }] },
    { "type": "chart",   "item": 14047, "house": "horde", "span": "7d", "line": 4500 },
    { "type": "list",    "label": "OPTIONS", "entries": [{ "kind": "item", "id": 14047, "note": "Primary" }] },
    { "type": "compare", "label": "COMPARE", "kind": "item", "ids": [14047, 4338], "metrics": ["price", "vendor", "bags"] },
    { "type": "plan",    "label": "ATTUNEMENT", "plan": "Town run", "steps": [{ "kind": "quest", "id": 8286 }, { "kind": "item", "id": 20404, "need": 10 }] },
    { "type": "live",    "label": "LIVE", "values": [{ "kind": "bag_count", "id": 14047, "need": 20 }, { "kind": "spell_cd", "id": 18562 }] },
    { "type": "actions", "label": "ACTIONS", "buttons": [{ "label": "Equip Staff", "macro": "/equip item:19356", "cost": false }, { "label": "Guide", "guide": { "npc": 15176 } }] },
    { "type": "choices", "label": "CHOOSE", "options": [{ "label": "Silithus loop", "reply": "Let's do the Silithus loop" }] },
    { "type": "facts",   "label": "NOTES", "rows": [{ "key": "Focus", "value": "Bleed-friendly mobs" }] }
  ]
}
```

Rules enforced by the contract:
- **IDs, not invented numbers**: `thing`, `compare`, `chart`, `list`, `plan`, `live`, and `map` marks name game IDs; the addon pulls names, icons, tooltips, counts, prices, distances, and quest/errand progress from live game and Compendium/Market APIs.
- **No private-server data**: Harvest records and other players' claims remain visibly distinct (`Others only`).
- **One answer, one panel update**: a `panel` step replaces the conversation's active panel and appends the previous one to that conversation's history (up to 10 kept per conversation). An answer with no `panel` step leaves the current panel open; `{ "kind": "panel", "close": true }` closes it.

## 4. Input Design & Layout (Controller and Mouse)

### Layout on the Chat tab
- **Closed**: Chat tab is 100% unchanged (full width transcript + scrollbar; Ask line at bottom in mouse mode).
- **Open**: Chat room splits along `Style.SPLIT` (55% transcript left, `Style.SEAM` + `Style.Spine` + `Style.SpineCovers` at `Style.OVER_SHADE` in the middle, 45% `Style.Well(..., "claude")` panel right, `Style.PANEL_PAD` margin on every side). Works in every window size (Small, Medium, Large) and page-frame style.
- **No custom chrome**: no title bar frame, no red-X close button, no custom rim or colours.

### Controller (one cursor, `docs/ui-style.md` §4)
- **At Chat level (panel open beside transcript)**:
  - No row in the panel is lit with `Style.Lamp` (only one cursor exists in the window).
  - **Cross**: enters the panel (legend: `× <Panel title>`).
    - *Note on `docs/ui-style.md` §12*: when a panel is open, Cross on Chat **always** enters the panel (never flipping between offer and panel). If the conversation also has a waiting `Offer` (`press`/`reload`), that offer appears inside the panel as an `OFFERED` command row wired directly to `WC.Offer.BUTTON`, so it is one press away without overloading Cross on Chat. When no panel is open, Cross on Chat behaves identically to today (pressing the waiting offer).
  - **Circle**: closes window.
  - **Square**: `Cancel` (when a job is live).
  - **Triangle**: `More` (conversation menu, plus `Close panel` / `Earlier panels` when open).
  - **D-pad Up/Down**: scrolls transcript. **D-pad Left/Right**: changes conversation.
- **Inside the panel (`WC.Nav` depth >= 2)**:
  - Window's real header band switches to `Style.Trail` (`[<] Main > <Panel title>`, or `Main > <Panel title> > <Sub-thing>` when drilled deeper).
  - `Style.Lamp` lights the ONE cursor row in the panel's `Style.List`.
  - **D-pad Up/Down**: walks `Style.List` rows (or scrolls when a view has only read-only content).
  - **D-pad Left/Right**: steps the lit `field` row, else steps the panel's `Style.Chips` views (unbound if neither exists). Never switches conversations, never steps history.
  - **Cross**: acts on the lit row (door -> push sub-place on `WC.Nav`; thing -> open sub-place or run first verb; command -> run free act on tap, or protected `WCPanelPress` secure macro on tap/hold with `Style.Charge` + `Style.Legend:Hold` + release check; waiting offer -> `WC.Offer.BUTTON`).
  - **Circle**: pops one level (`WC.Nav:Pop()`). Legend names destination (`Chat` at panel root, `<Panel title>` inside a sub-place — never `"Back"`).
  - **Square**: **`Guide me`** (the panel's one consistent second act: aims nav at the lit row's place, else the panel's thing/map place; unbound when there is no place).
  - **Triangle**: **`More`** (`WC.ConvMenu.Show`: lit row's extra verbs such as `Open in Compendium`, `Pin on map`, `Ask about this`, then panel verbs `Earlier panels` [pushes a real `Style.List` level of history doors — never a nested menu!] and `Close panel`).
- **Combat**: drops panel focus cleanly back to Chat reading; macro commands grey with `"Fight"`; no protected frame changes in combat.

### Mouse (`WC.Mouse() == true`, `docs/ui-style.md` §6)
- No pad glyphs, no legend, no hold.
- Chat header band stays the conversation bar so conversations remain 1-click reachable; drilled-in sub-places show `Style.Trail` with back chevron at the top of the panel well.
- **Door** / **Command** rows light with `Style.Lamp` on hover and act on one click (protected macros use `ToolMouse`'s clipped `SecureActionButtonTemplate` overlay verifying terms on release).
- **Thing** rows light faintly with `Style.RowHover` on hover, select on one click (staying lit with `Style.Lamp`), open on double-click, and show their named `Style.Button` verbs anchored to the bottom of the panel (alongside `Panels` if history > 1 and `Close`), so targets never shift while data loads.
- Right-clicking anywhere in the panel opens the same `More` menu as Triangle.
- Clicking in the panel clears focus from the Chat `Ask` box; clicking back in the transcript/Ask box resumes typing.

## 5. Persistence & Reload Survival

- `WowCompanionAgentDB.panels[slot]` saves `{ open, active, view, history = { { at, spec }, ... } }` (plain data only, max 10 entries per slot).
- Switching conversations (`WowCompanion_SetConversation`) immediately swaps to that conversation's panel state.
- `/reload` restores every conversation's open/closed state, active panel, view chip, and history, re-reading all live facts from the game, Compendium, Market, and Errands.

## 6. Triggering for Review (No Slash Command)

- **Real step**: `WC.Link.Run({ kind = "panel", ... })` (the exact handler an agent's `steps` dispatch calls).
- **Coordinator / Preview**: `python -I tools/preview.py Chat --setup <file.lua>` (setup files using real game/Compendium/Market IDs delivered alongside the screenshots in `S:\wc-worktrees\panel2-neon-shots\`).

## 7. Built vs Future

- **Built in this prototype**: all 10 section types (`thing`, `map`, `chart`, `list`, `compare`, `plan`, `live`, `actions`, `choices`, `facts`), multi-view `Style.Chips`, `WC.Nav` drill-down & history level, `WC.Lines` extraction + `ToolPage` migration, `WC.MapView` extraction + `ErrandsRoute` migration, `WC.LiveValue`, `mapArt`/`compendium`/`market`/`errands` capabilities, PC-side Rust schema + serializer + Codex strict-mode recursion + `agent/rules.md`, reload persistence, controller + mouse parity, automated tests, and live in-game screenshots.
- **Future extensions** (same architecture, zero redesign needed): interactive map zoom/pan inside the side panel (today `Open in Compendium` jumps straight to the full zoomable Map), rich multi-character alt-inventory breakdown when `WowCompanion_Alts` exposes a capability, and custom inline numeric/money fields inside agent forms.
