# WoW Companion Architecture & Ownership Map

One-page ownership index for engineers and agents. Read this first to jump directly to the owning file before grepping.

## Verification Entry Point

```text
wc-dev verify <common|compendium|agent|nav|market|bags|errands|motion|mcp|all|test_ID.py> [--strict] [--plan]
wc-dev verify --changed [--base REF] [--plan]
wc-dev cargo test --workspace
wc-dev plant <fault.patch or folder>... -- <test command>
```

Build with `./crates/wc-dev/bootstrap.ps1`. The runner in `crates/wc-dev/target/release/` contains builds and checks. Standalone Python scripts use `tools/guard.py`. Never run Cargo invocations in parallel.

## Hard Boundaries

- **Dependency direction (Lua):** `WowCompanion` (Core) <- `WowCompanion_Settings` <- `WowCompanion_Window`; `WowCompanion` <- `WowCompanion_ToolPage`; `WowCompanion` + `WowCompanion_Settings` + `WowCompanion_Link` + `WowCompanion_Window` <- `WowCompanion_Panels` <- `WowCompanion_Agent`; `WowCompanion` <- `WowCompanion_Market` <- `WowCompanion_Bags`; `WowCompanion` + `WowCompanion_Settings` + `WowCompanion_ToolPage` + `WowCompanion_Window` + `WowCompanion_Market` <- `WowCompanion_Counter`; `WowCompanion` <- `WowCompanion_Travel` <- `WowCompanion_Nav` / `WowCompanion_Errands` (also `WowCompanion_ToolPage` + `WowCompanion_Window` + `WowCompanion_Market`); `Harvest` + `WowCompanion` <- `Harvest_Checklist` <- `WowCompanion_Compendium` (with `WowCompanion_Window`). Checked by `wc-dev check-deps`.
- **`SimpleController*`:** Standalone addon suite with zero `WC` runtime calls. Optional integrations sit in `addon/WowCompanion/`.
- **Generated / static data:** `addon/Compendium_*` (including `Compendium_Professions/Data.lua`), `addon/WowCompanion_Walk*`, `addon/WowCompanion_S*`, `addon/WowCompanion_Items/{Data,Availability}.lua`, `addon/WowCompanion_Compendium/MapOverlays.lua`. Never hand-edit or load via `dev-load`.
- **No new top-level `LoadAddOn` folders** without explicit approval (subfolders inside existing addons load cleanly on `/reload`).

## Lua Addons (`addon/`)

| Domain | Addon(s) | Key Owning Files |
|---|---|---|
| **Core UI, Input & Scheduling** | `WowCompanion`, `WowCompanion_Settings`, `WowCompanion_ToolPage` | `WowCompanion`: `Startup.lua` (kept state across dev-load), `Engine.lua` (combat/cursor/focus gate), `Background.lua` (shared frame budget + urgent nav), `Motion.lua` (animation groups & scroll pinning), `Style.lua` / `StyleControls.lua` / `StyleTip.lua` / `StyleSummary.lua` / `StyleList.lua` (tokens, primitives, controls, tooltips, summaries, list virtualization), `PageChrome.lua` / `Row.lua` / `ScrollBar.lua`, `Pages.lua` / `Nav.lua` (destination routing & trails), `Aim.lua` (nav target arbitration); `WowCompanion_Settings`: `Rows.lua` / `SettingsPage.lua`; `WowCompanion_ToolPage`: `ToolMouse.lua` / `Typing.lua` / `ToolPage.lua` |
| **Wire Channel & Dictation** | `WowCompanion_Link`, `WowCompanion_Mailbox` | `Link.lua` (numbered Mail dispatch, `mailOwner` account guard, bells, dev-load transaction), `Stream.lua` / `StreamDecode.lua` / `Inflate.lua` (FSB2 live draft streaming), `Strip.lua` (pixel strip output), `Chat.lua` / `ChatWheel.lua` / `Pad.lua` (talk latch & dictation), `Conversations.lua` / `CompanionSettings.lua` / `Status.lua` |
| **Window Shell & Drawer** | `WowCompanion_Window` | `WindowStore.lua` (SavedVariables & kept shell handles), `FocusArt.lua` (bronze glow & pointer), `Drawer.lua` (neutral slide-out drawer `WC.Drawer`), `Window.lua` (host geometry, dynamic tab strip & Settings), `WindowKeys.lua` (protected combat nav & shared legend) |
| **Side Panel** | `WowCompanion_Panels` | `PanelBuild.lua` (view-model builder), `Panel.lua` (structured answer panels, maps, charts, views, history & `WowCompanionPanelsDB`) |
| **Agent Chat & Sandbox** | `WowCompanion_Agent` | `AgentStore.lua` (SavedVariables & kept handles), `Agent.lua` (composition root, turn acceptance & history), `ChatTab.lua` (Chat tab, split room & Ask box), `JobsModel.lua` / `Jobs.lua` (job/stream state & pending ghosts), `Transcript.lua` (scroll layout & live folds), `ConvMenu.lua` / `ConvList.lua`, `Sandbox.lua` / `Steps.lua` / `Export.lua`, `TaintAudit.lua` |
| **Harvest & Compendium** | `Harvest`, `Harvest_Checklist`, `WowCompanion_Compendium`, `Compendium_Professions`, `WowCompanion_Items`, `WowCompanion_Loot` | `Harvest/{Core,Model,Journal,Height,Path,Edges,Windows,Quests}.lua` (append-only schema-31 recording & height probes); `Harvest_Checklist/{Checklist,Checkpoint,Records,Book,Claims}.lua` (COW format-19 store & evidence fold), `{Places,Grid,Fused}.lua` (spatial geometry, heat & occupancy), `{BookStore,BookIndex,Find,BookMarket}.lua` (indexes & demand jobs), `{BookListModel,BookEntityModel,BookZoneModel,BookItemModel,BookRecipeModel,BookSpellModel,BookLootModel,BookPlaces,BookFormat,BookLayers}.lua` (headless models, palette & layer solver), `Provide.lua` (external provider API); `WowCompanion_Compendium/{MapOverlays,MapArt,BookMap,BookGuide,BookList,BookPreview,BookTab}.lua` (Compendium tab UI, map canvas & fog art); `Compendium_Professions/Data.lua` (generated recipes & profession catalog); `WowCompanion_Loot/LootData.lua` |
| **Navigation & Errands** | `WowCompanion_Travel`, `WowCompanion_Nav`, `WowCompanion_Errands`, `WowCompanion_Pins` | `Walk.lua` (tile cache, footing, A* search & corridor steering), `Plan.lua` (multi-modal itinerary planner), `Travel.lua` / `TravelData.lua` (flight/ride/lift graph & timings); `Arrow.lua` (HUD, player observation & trip quotes); `Errands.lua` / `Route.lua` / `ErrandsTracker.lua` / `ErrandsRoute.lua` (DAG solver & task UI); `Pins.lua` / `Route.lua` (map pins & lines) |
| **Market, Counter & Bags** | `WowCompanion_Market`, `WowCompanion_Counter`, `WowCompanion_Bags` | `Market.lua` (zlib/base64 paged scans, history & auction rule), `ReadModel.lua` (throttled AH query pump), `Trade.lua` (single mutation owner, receipts & bag eligibility), `PostModel.lua` / `PurchaseModel.lua` (buy/bid/post safety), `Mail.lua`, `Price.lua`; `WowCompanion_Counter/{AuctionBuying,AuctionCounter,AuctionPost,AuctionLength,AuctionBuy,MailPlaces,StandIn,AuctionHouse,Mailbox,CounterPages}.lua`; `WowCompanion_Bags/{BagsEvaluate,BagSwap,MakeRoom}.lua` |

## Rust Companion (`src/` & `crates/`)

| Subsystem | Owning Files |
|---|---|
| **Daemon, Lifecycle & Handover** | `src/main.rs`, `src/watcher.rs` (tray watcher & auto-relaunch), `src/run.rs` (service entrypoint), `src/lifecycle.rs` / `src/restart.rs` / `src/takeover.rs` (handover & locks), `src/game.rs` (`Wow.exe` identity), `src/tray.rs`, `src/heartbeat.rs`, `src/doctor.rs` |
| **Durable State & Wire** | `src/ledger.rs` (`ledger.json` turns, jobs, claims, line counters), `src/inbox.rs` (`inbox.json` & `Mail.lua` generation), `src/session.rs` (`Mailbox` account + `mailOwner` identity), `src/channel.rs` / `src/bells.rs` / `src/message.rs`, `src/wire.rs` / `src/wire/panel.rs` (message catalog, value codec and panel grammar), `src/stream/{mod,bank,wire,ttf}.rs` (FSB2 font-glyph streaming), `src/strip.rs` / `src/cells.rs` (screen-strip reader), `src/savedvars.rs` / `src/backups.rs` |
| **Agent Engines & Context** | `src/agent.rs` (round controller), `src/runs.rs` (published job recovery), `src/context.rs` (prompt assembly), `src/agent/{engine,spoken,progress,describe}.rs`, `src/turn.rs`, `src/turn/{draft,followups}.rs`, `src/agent/engine/{claude.rs,claude/stream.rs,codex.rs,agy.rs,say.rs}`, `src/hook.rs`, `src/dev_load.rs`, `src/usage.rs` |
| **MCP Servers** | `src/mcp.rs` (18 player tools), `src/mcp/dev.rs` (4 developer tools), `src/mcp/{live.rs,live/schema.rs,python.rs,screenshot.rs,item_info.rs,gear.rs}`, `src/items.rs`, `src/compendium.rs`, `tests/mcp.rs` |
| **Install, Settings & Data Sync** | `src/install.rs` (ownership-checked install + 512 slots), `src/settings_page.rs`, `src/harvest.rs` / `src/market.rs` / `src/auctions.rs` / `src/combatlog.rs` / `src/data.rs`, `packaging/{shipped,addons,package,index}.ps1` |
| **Workspace Crates** | `crates/settings/` (`lib.rs`, `platform.rs` Win32 jobs/locks/desktops, `changes.rs` install ledger), `crates/voice/` (`lib.rs`, `worker.rs` isolated speech child, `mic.rs`, `stream.rs`, `transcribe.rs`, `targets.rs`), `crates/pad/` (HID/XInput), `crates/setup/` (standalone Setup GUI wizard) |

## Python Tools & Harnesses (`tools/`)

- **Verification & lint:** `wc-dev verify`, `wc-dev cargo`, `wc-dev queue`, `wc-dev run`, `tools/guard.py`, `tools/test_agent_ergonomics.py`, `tools/test_repository_paths.py`
- **Canonical Lua test harnesses:** `tools/luagame.py` + `tools/luagame_ui.lua` (`luagame.ui()`), `tools/harness_arrow.py` and `crates/wc-nav/src/harness.rs` (Nav's); every other page runs on WoWSim (`tools/wowsim/`, `crates/wowsim-core/`)
- **MCP / agent runtime backends (shipped in `packaging/shipped.ps1`):** `tools/{market,auctions,auction_catalogue,scans,scan_math,farm,crafts,recipes,plan,journal,saves,item_availability,harvest,combatlog,compendium,agent_usage,audit,preview,harvest_upload}.py`, `tools/data/{eglink,eglink_pack,fetch}.py`
- **Offline data & nav builders (dev-only):** `crates/wc-nav` (CASC, geometry, in-process Recast bake, join, bound, pack, travel, fieldlap, passages), `tools/data/{baseline_pack,compendium_index}.py`, `tools/{pack_publish,places_pack,spells_pack}.py`
