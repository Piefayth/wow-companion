# WoW Companion Architecture & Ownership Map

One-page ownership index for engineers and agents. Read this first to jump directly to the owning file before grepping.

## Verification Entry Point

```text
wc-dev verify <common|compendium|agent|nav|market|bags|errands|motion|mcp|all> [--strict] [--plan]
wc-dev verify --changed [--base REF] [--plan]
wc-dev cargo test --workspace
wc-dev plant <fault.patch or folder>... -- <test command>
```

Build with `./crates/wc-dev/bootstrap.ps1`. The runner in `crates/wc-dev/target/bin/` contains builds and checks. Standalone Python scripts use `tools/guard.py`. Never run Cargo invocations in parallel.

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
| **Harvest & Compendium** | `Harvest`, `Harvest_Checklist`, `WowCompanion_Compendium`, `Compendium_Professions`, `WowCompanion_Items`, `WowCompanion_Loot` | `Harvest/{Core,Model,Journal,Height,Path,Edges,Windows,Quests}.lua` (schema-33 recording, height probes and journal retention based on verified checkpoints and copy acknowledgements); `Harvest_Checklist/{Checklist,Checkpoint,Records,Book,Claims}.lua` (build-independent format-22 checkpoints and evidence fold), `{Places,Grid,Fused}.lua` (spatial geometry, heat & occupancy), `{BookStore,BookIndex,Find,BookMarket}.lua` (indexes & demand jobs), `{BookListModel,BookEntityModel,BookZoneModel,BookItemModel,BookRecipeModel,BookSpellModel,BookLootModel,BookPlaces,BookFormat,BookLayers}.lua` (headless models, palette & layer solver), `Provide.lua` (external provider API); `WowCompanion_Compendium/{MapOverlays,MapArt,BookMap,BookGuide,BookList,BookPreview,BookTab}.lua` (Compendium tab UI, map canvas & fog art); `Compendium_Professions/Data.lua` (generated recipes & profession catalog); `WowCompanion_Loot/LootData.lua` |
| **Navigation & Errands** | `WowCompanion_Travel`, `WowCompanion_Nav`, `WowCompanion_Errands`, `WowCompanion_Pins` | `Walk.lua` (tile cache, footing, A* search & corridor steering), `Plan.lua` (multi-modal itinerary planner), `Travel.lua` / `TravelData.lua` (flight/ride/lift graph & timings); `Arrow.lua` (HUD, player observation & trip quotes); `Errands.lua` / `Route.lua` / `ErrandsTracker.lua` / `ErrandsRoute.lua` (DAG solver & task UI); `Pins.lua` / `Route.lua` (map pins & lines) |
| **Market, Counter & Bags** | `WowCompanion_Market`, `WowCompanion_Counter`, `WowCompanion_Bags` | `Market.lua` (zlib/base64 paged scans, history & auction rule), `ReadModel.lua` (throttled AH query pump), `Trade.lua` (single mutation owner, receipts & bag eligibility), `PostModel.lua` / `PurchaseModel.lua` (buy/bid/post safety), `Mail.lua`, `Price.lua`; `WowCompanion_Counter/{AuctionBuying,AuctionCounter,AuctionPost,AuctionLength,AuctionBuy,MailPlaces,StandIn,AuctionHouse,Mailbox,CounterPages}.lua`; `WowCompanion_Bags/{BagsEvaluate,BagSwap,MakeRoom}.lua` |

## Rust Companion (`src/` & `crates/`)

| Subsystem | Owning Files |
|---|---|
| **Daemon, Lifecycle & Handover** | `src/main.rs`, `src/watcher.rs` (tray watcher & auto-relaunch), `src/run.rs` (service entrypoint), `src/lifecycle.rs` / `src/restart.rs` / `src/takeover.rs` (handover & locks), `src/game.rs` (`Wow.exe` identity), `src/tray.rs`, `src/heartbeat.rs`, `src/doctor.rs` |
| **Durable State & Wire** | `src/ledger.rs` (`ledger.json` turns, jobs, claims, line counters), `src/inbox.rs` (`inbox.json` & `Mail.lua` generation), `src/session.rs` (`Mailbox` account + `mailOwner` identity), `src/channel.rs` / `src/bells.rs` / `src/message.rs`, `src/wire.rs` / `src/wire/panel.rs` (message catalog, value codec and panel grammar), `src/stream/{mod,bank,wire,ttf}.rs` (FSB2 font-glyph streaming), `src/strip.rs` / `src/cells.rs` (screen-strip reader), `src/savedvars.rs` / `src/backups.rs` |
| **Agent Engines & Context** | `src/agent.rs` (round controller), `src/runs.rs` (published job recovery), `src/context.rs` (prompt assembly), `src/agent/{engine,spoken,progress,describe}.rs`, `src/turn.rs`, `src/turn/{draft,followups}.rs`, `src/agent/engine/{claude.rs,claude/stream.rs,codex.rs,agy.rs,say.rs}`, `src/hook.rs`, `src/dev_load.rs`, `src/usage.rs` |
| **MCP Servers** | `src/mcp.rs` (18 player tools), `src/mcp/dev.rs` (4 developer tools), `src/mcp/{live.rs,live/schema.rs,research.rs,screenshot.rs,item_info.rs,gear.rs}`, `src/items.rs`, `src/compendium.rs`, `tests/mcp.rs` |
| **Install, Settings & Data Sync** | `src/install.rs` (ownership-checked install + 512 slots), `src/settings_page.rs`, `src/harvest.rs` / `src/market.rs` / `src/market_report.rs` / `src/auctions.rs` / `src/crafts.rs` / `src/combatlog.rs` / `src/data.rs`, `packaging/{shipped,addons,package,index}.ps1` |
| **Workspace Crates** | `crates/settings/` (`lib.rs`, `platform.rs` Win32 jobs/locks/desktops, `changes.rs` install ledger), `crates/voice/` (`lib.rs`, `worker.rs` isolated speech child, `mic.rs`, `stream.rs`, `transcribe.rs`, `targets.rs`), `crates/pad/` (HID/XInput), `crates/setup/` (standalone Setup GUI wizard) |

## Developer tools and tests

- **Verification & lint:** `wc-dev verify`, `wc-dev cargo`, `wc-dev queue`, `tools/guard.py`, `crates/wc-dev/tests/repository.rs`
- Cargo runs the Lua scenarios in `crates/wowsim-core/tests/`, including the Agent, checklist and market suites. Channel tests live in `src/stream/channel/`. Navigation uses `crates/wc-nav/src/harness.rs`.
- The first WoWSim consumer in a `wc-dev` run resolves the pack under `target/wowsim` or `WC_UI_CACHE`. The runner shares the directory with test binaries, Python and verification through `WC_WOWSIM_RUN`. `wowsim extract` prints that directory. Verification hashes only that pack.
- The client assets depend on the active Forever build, Rust extractor, fixture lists, companion census and map tables. The simulator generates enums and font definitions under a separate key. A new pack hard-links unchanged files and retires superseded packs once no run or simulator holds them.
- The companion runs player research tools natively. Developer previews use `tools/preview.py`.
- **Offline data & nav builders (dev-only):** `crates/wc-nav` (geometry, in-process Recast bake, join, bound, pack, travel, fieldlap, passages), `tools/data/{baseline_pack,compendium_index,eglink,eglink_pack,fetch}.py`, `tools/{pack_publish,places_pack,spells_pack}.py`

## Parts
Each addon, crate, `src/*.rs` module and agent CLI has a line here. Its entry file's header holds the rest.
`wc-dev cargo test --manifest-path crates/wc-dev/Cargo.toml --release --test repository` checks this index and the paths in backticks
in tracked text. It checks whitespace-separated words and values in `--option=value` arguments.
Paths starting with a top-level repository folder must exist or be ignored by Git.
History, looks, proposals, release notes and reviews keep the paths of their day.

The PC side:

- `crates/agent-catalog`: the agent CLIs (engines) and the models each offers, for the companion's conversations and the orchestrator's cards alike (`crates/agent-catalog/src/lib.rs`)
- `crates/pad`: the controller over raw HID or XInput, and the keyboard and mouse buttons; which bits are buttons comes from the pad (`crates/pad/src/lib.rs`)
- `crates/voice`: the mic, the push-to-talk loop and speech (Whisper, streaming Nemotron, or none), its own crate (`crates/voice/src/lib.rs`)
- `crates/settings`: this PC's `settings.toml`, Blizzard's API client, and the OS behind `platform.rs` (`crates/settings/src/lib.rs`)
- `crates/setup`: the setup window: hardware, speech models, Python packages, auction data, start with Windows (`crates/setup/src/main.rs`)
- `crates/wc-dev` contains builds and tests, checks Lua, dependency boundaries and change impact in a standalone binary (`crates/wc-dev/src/main.rs`)
- `crates/wc-casc` selects the active Forever build for setup, the companion, WoWSim and navigation. It owns CASC archive and WDC5 table decoding (`crates/wc-casc/src/lib.rs`)
- `crates/wc-nav`: standalone walking-map pipeline (geometry, vendored Recast in-process bake, mesh join, ALT bound, addon pack, travel facts, fieldlap, passages, and Lua 5.1 nav test suites) (`crates/wc-nav/src/main.rs`)
- `crates/wc-orch`: the orchestrator: cards in `S:\wc-orch\queue.toml` become merged branches through agent runs, checks, reviews and batched merges, each card's progress a fold over its own journal (`crates/wc-orch/src/lib.rs`)
- `crates/wc-tickets`: the machine's CPU tickets: a broker every compile, test binary and check asks before it computes, budgeted for whether WoW is running (`crates/wc-tickets/src/lib.rs`)
- `crates/wowsim-core` runs addons offline with native Lua 5.1 and a portable Rust widget tree and software renderer (`crates/wowsim-core/src/lib.rs`)
- `src/main.rs`: the module list and `main`, which hands every command to `commands.rs`
- `src/run.rs`: `run`, the companion itself: the list of what it starts, in order
- `src/usage.rs`: periodic context and account-quota usage snapshots sent to the chat footer
- `src/companion.rs`: the `Companion` every request is begun through: the conversations' sessions, a request's thread
- `src/takeover.rs`: taking over from the last companion: the ledger opened, its runs followed, what serves the game started
- `src/voice_events.rs`: the clip worker pairs releases and results in order and submits gathered speech
- `src/mcp.rs` serves the player tool registry (`wow_companion`, `wow-companion mcp`) and the separate developer tool registry (`wow_companion_dev`, `wow-companion mcp --dev`, `src/mcp/dev.rs`) over stdio. `src/mcp/live.rs` handles strip requests and follow-ups. `src/mcp/gear.rs` finds usable gear by what it is, beside equipped items, with prices and sources. `src/mcp/research.rs` validates typed requests and runs the companion’s native commands.
- `src/compendium.rs` reads the bundled records and searches their names in process
- `src/items.rs` owns Forever item facts (DB2 tables, CASC WDC5, DBCache hotfixes, ItemProbe, Availability.lua, `wow-companion items`)
- `src/recipes.rs` looks up recipes, their ingredients and products, teachers and vendors.
- `src/commands.rs`: every command as one table entry; dispatch and the usage text read it
- `src/channel.rs`: the sender, the slots and the bells: one sender thread, one write and one bell a batch
- `src/inbox.rs`: the one inbox (the Mailbox's `Mail.lua`): the session's numbered writes and the ledger's
- `src/channel_harness.rs` (tests only) drives the real channel and inbox code over seeded histories of game events in an in-memory world, checks the channel's properties after every step and writes traces that `crates/wowsim-core/tests/addons/channel_replay.rs` replays through the real Link.lua
- `src/stream/` holds activity, growing chat and panel drafts for each stable conversation ID, FSB2, the static font and the process-owned NTFS bank. Only ordinary Mail advertises a cursor.
- `src/message.rs`: every message to the game as a value, written as Lua in one place
- `src/ledger.rs` keeps numbered lines, launch attempts and the per-leader Mail progress budget on disk. Send now advances the attempt. Recovery retains it. A committed stop or end retires the producer before terminal delivery.
- `src/jobs.rs` holds words, clip counts and release times until a request enters the ledger
- `src/savedvars.rs`: the game's save files read as values
- `src/game.rs`: whether the game runs (its process, the clients open)
- `src/requests.rs`: the game's commands (cancel, send now, start over, compact, ask, video, the settings page's), a look resumed after a reload, a committed reply delivered, `think`
- `src/typed.rs`: typed requests other processes leave for the running companion (`tell`); the conversation a name means
- `src/context.rs`: what the agent is given: the export, Lua errors, the installed integrations
- `src/session.rs`: the game's UI session read once; `subscribe` hands each new one to its subscribers
- `src/runs.rs`: an agent's run on disk, so any copy of the companion follows it to its answer; every run contained (a Job Object: 4 GB a process, 6 GB the run with all it starts, below normal priority; a run that reached it says "memory limit")
- `src/settings_page.rs`: the in-game settings page's PC half: `status`, `bind`/`set`, a change taken without a restart
- `src/restart.rs`: running from a copy in `bin`; `restart` hands over when idle
- `src/install.rs`: lays down the companion's addons, slots and bells; its ledger; the build stamp
- `src/conversation.rs`: each engine and slot's saved thread, prompt stamps, notes age, static engine catalog and per-conversation CLI/model/effort selection
- `src/turn.rs`: live turn identity (`live_turn`), chat drafts and each conversation's panel file with its watcher (`src/turn/draft.rs`), and follow-up pickup (`src/turn/followups.rs`)
- `src/wire.rs` owns the message catalog and value codec, including the panel grammar in `src/wire/panel.rs`. Run `catalog_is_current` with `WC_WRITE_CATALOG=1` to regenerate Link's `Catalog.lua`.
- `src/agent.rs` owns turns, handoff and continuations. `src/agent/progress.rs` reduces public engine facts once per stdout record.
- `src/agent/engine/say.rs` streams 16 KiB of Chat and validated panel prefixes on all three CLIs. It also reads selected Claude tool fields for the public labels in `src/agent/describe.rs`.
- `src/agent/engine.rs`: starts, follows and resumes rounds on the conversation's selected CLI (`agent_cli_<conversation>`)
- `src/agent/engine/*`: one module per CLI, including the default `src/agent/engine/claude.rs` and its stream reader
- `src/hook.rs`: the agent runs' Claude Code hooks: background, fetch, follow-ups, stop, precompact
- `src/bells.rs`: every bell file, and the rules the game forced on them
- `src/heartbeat.rs`: two pulse bells swapping, so the game sees the companion is up
- `src/doctor.rs`: `doctor`, every link of the chain checked in seconds
- `src/modules.rs`: the agent's modules as files in `player/modules/`; regenerates `Modules.lua`
- `src/lifecycle.rs`: one companion at a time, PID/lock/lifetime, pause file, clean exit record
- `src/watcher.rs`: `start`: wakes the companion with WoW; runs the auction data, combat log, data commits, extensions
- `src/tray.rs`: the watcher's tray icon and menu
- `src/auctions.rs` checks every five minutes for houses due for a 15-minute refresh and publishes `Sales.lua`. The same Blizzard client serves `wow-companion quest-requirements ID ...` when `harvest_query` requests published prerequisites.
- `src/journal.rs` scores research predictions from archived scans and trades.
- `src/farm.rs` ranks kills and traces item sources.
- `src/plan.rs` reserves supplies and exports profession errands.
- `src/availability.rs` publishes the Items pack's evidence.
- `src/eglink.rs` reads the raw observations at the shipped EG Link revision.
- `src/combatlog.rs`: `wow-companion combatlog read` every 5 minutes while the game runs
- `src/market.rs` stores and reads Market scans and Blizzard snapshots by auction house. Scans and saved price history share one page reader. A mismatched directory stops publication before `Sales.lua` changes.
- `src/market_report.rs` serves `wow-companion market` and `market_query`.
- `src/crafts.rs` prices client crafts for `wow-companion crafts` and `economy_plan`.
- `src/harvest.rs` copies closed chunks and verifies the journal against its manifest. Offline pack builders use `wow-companion harvest snapshot` to stream the verified prefix followed by one JSON line per chunk containing its number and decoded records. With `-`, the same reader consumes JSON lines of `[number, text]` from stdin. Numbered chunks must form a closed prefix. Collector fragments use a null number. Stdin supplies no manifest, so its prefix metadata is null. Opt-in sharing uploads unsent chunks for the selected install.
- `src/harvest_report.rs` combines journal observations, profession data and quest records for `wow-companion harvest`.
- `src/backups.rs`: copies of every save the game writes; `restore-save`
- `src/data.rs`: the player's data repository (`player/`), committed after runs and every 5 minutes
- `src/audit.rs` owns the background writer for audit.log and timing.log
- `src/crash.rs`: crash.log (panics only); a request ended failed (a panic's too); essential threads; an unexpected stop (lifecycle's exit record) said in game at the next start
- `src/logfile.rs`: companion.log mirroring the console; failures.log
- `src/strip.rs` samples the live read position in the background and decodes full strips on request.
- `src/diagnostics.rs` requests Lua timings and taint audits over the live strip.
- `src/chatshot.rs` prepares an image as a chat texture and prints the markup for its visible area.
- `src/dev_load.rs`: `dev-load`, a worktree's changed addon files run again as the addons' own code, available to developers and conversations enabled in Settings
- `src/cells.rs`: the data strip's cells: their layout, the corner a read takes, a capture read cell by cell
- `src/duplication.rs`: the strip's corner read through DXGI Desktop Duplication, SDR or HDR undone
- `src/composited.rs`: a 2x2 window of ours keeping the game composited while the screen is read
- `src/extensions.rs`: the player's own extensions in `player/extensions/`, run beside the watcher
- `src/video.rs`: the YouTube overlay, its own process; "WoW TV" casting

The companion's addons (the WowCompanion group, installed and released):

- `addon/WowCompanion/`: Core, the shared engine: modules, bus, save guard, focus helpers, capabilities, every page's item names and icons (`ItemNames.lua`), the look (`Style.lua`, `StyleControls.lua`, `StyleTip.lua`, `StyleSummary.lua`, `StyleList.lua`), the board (`Engine.lua`)
- `addon/WowCompanion_Settings/`: settings page and standalone row key-binding host (`SettingsPage.lua`)
- `addon/WowCompanion_ToolPage/`: shared list/input/money tool-page toolkit for Counter and Errands (`ToolPage.lua`)
- `addon/WowCompanion_Link/`: the PC bridge: the inbox's slots and bells, the talk button, dictation into chat, the data strip, the minimap status (`Link.lua`)
- `addon/WowCompanion_Link/Stream.lua` watches the stream once live Mail arms it. `addon/WowCompanion_Link/StreamDecode.lua` and `addon/WowCompanion_Link/Inflate.lua` assemble complete catalog values for Link dispatch. A missing base requests a full snapshot on the strip.
- `addon/WowCompanion_Mailbox/`: holds the inbox, `Mail.lua`, which the PC writes (`src/inbox.rs`) and the game reads at every load
- `addon/WowCompanion_Items/`: item names, quality, required levels and icon file IDs, packed by `wow-companion items pack` so our pages name an item at once (`WowCompanionItems.Get`) (`Items.lua`)
- `addon/WowCompanion_Window/`: the neutral Companion window shell: bronze frame, dynamic tab strip, Settings and Status, controller keys (`WindowKeys.lua`), focus art (`FocusArt.lua`), and the slide-out drawer (`Drawer.lua`) (`Window.lua`)
- `addon/WowCompanion_Panels/`: the Agent Chat side panel (`Panel.lua`) and view-model builder (`PanelBuild.lua`): rich pages, maps, charts, live values, views, and panel history persisted in `WowCompanionPanelsDB.panels` (`Panel.lua`)
- `addon/WowCompanion_Agent/` owns the Chat tab (`ChatTab.lua`), conversations, action steps, agent code, modules and export. JobsModel accepts activity and draft previews for the running leader and attempt. Only Mail commits history, actions and receipts.
- `addon/WowCompanion_Market/`: every house scan and the price history, the one price source, trading and its record, the mailbox (`Mail.lua`: read, taken, returned, deleted), our live reads of the house (`Market.lua`). Agent Lua can enqueue looks with `WC.Market.Search`, and the strip with `strip --look`. Market's queue sends on its own turn, one query at a time when the throttle is ready.
- `addon/WowCompanion_Bags/`: a verdict per bag item, bag swap, and make room (`BagsEvaluate.lua`)
- `addon/WowCompanion_Counter/`: the Counter tab, every service's place, auction posting/buying, mailbox UI, standing in for Blizzard's auction house and mailbox (`AuctionCounter.lua`)
- `addon/WowCompanion_Errands/`: the errands the agents add, routed fastest, the tracker and the Errands tab (`Errands.lua`)
- `addon/WowCompanion_Pins/`: pins on the minimap and world map; the pins and nav capabilities (`Pins.lua`)
- `addon/WowCompanion_Nav/`: our own navigation's arrow, the nav capability's aim, pointing at the planner's waypoint (art: `tools/art/make_arrow_art.py`) (`Arrow.lua`)
- `addon/WowCompanion_Travel/`: travel facts from the client's tables (flights, transports, lifts, entrances; `crates/wc-nav`), the rules a flight follows, the planner (`Plan.lua`) and the walking maps' reader (`Walk.lua`), loaded on demand (`Travel.lua`)
- `addon/WowCompanion_Loot/`: loot tallies per creature, node, container and session from Harvest's records; tooltips (`Loot.lua`)
- `addon/Harvest/`: a standalone journal of what play shows about the game, IDs and numbers only, in `HarvestDB` (`Core.lua`)
- `addon/Harvest_Checklist/`: headless Compendium engine: what Harvest saw and others claim, creatures' places solved, models, map-layer solver (`BookLayers.lua`), and providers (`Checklist.lua`)
- `addon/WowCompanion_Compendium/`: the Compendium UI tab, map canvas, fog art, guide steering, list, and preview (`BookTab.lua`)
- `addon/Compendium_Professions/`: generated profession lines, spells, recipes, notices, skills, patterns and trainers (`Data.lua`, built by `tools/make_profession_spells.py`)
- `addon/Compendium_EGLink/`: EG Link players' Forever records (CC BY 4.0), the Compendium's claims, made by `tools/data/eglink_pack.py`
- `addon/Compendium_DropTables/`: Forever Drop Tables' drop counts (CC BY-SA 4.0), the Compendium's claims, made by `tools/data/droptables_pack.py`
- `addon/Compendium_Baseline/` supplies unverified Tier 3 gaps from structured facts packed by `tools/data/baseline_pack.py`
- `addon/Compendium_Places/`: settled fused creature habitat packs (`CompendiumPlaces.shipped`, empty shell in git; local personal pack `Compendium_PlacesLocal` built offline by `tools/places_pack.py`)
- `addon/Compendium_Spells/`: Forever client spells, auras, item effects and talent trees. `tools/spells_pack.py` builds the shipped catalog from DB2 and a separate personal creature-cast addon outside the checkout from combatlog's read.json. `addon/Harvest_Checklist/Spells.lua` reads both through Sources.
- `addon/WowCompanion_Walk*/`: our walking maps, one continent each, loaded on demand by Travel, built by `crates/wc-nav`

Installed by hand, never by the companion:

- `addon/WowCompanion_Fonts/`: interface fonts and text size, switched live (`Fonts.lua`)
- `addon/WowCompanion_Buffs/`: watched buffs per character; the bar button glows while one is missing (`BuffWatch.lua`)
- `addon/SimpleController/`: the Simple Controller suite's core: Blizzard's bind screen and Edit Action Bars remade for its bars, its buttons, notices, fight waits (`Core.lua`)
- `addon/SimpleController_Bars/`: chord bars on any chord held, and eight extra buttons, each keeping its own slots (`Model.lua`)
- `addon/SimpleController_Wheels/`: secure radial wheels opened from a bar slot, in fights too, filled in the core's editor or through `WCWheel` (`Wheel.lua`)
- `addon/SimpleController_Keyboard/`: a controller keyboard over any focused text box, with shortcuts, searches and suggestions (`Keyboard.lua`)
- `addon/SimpleController_Bags/`: protected controller bags in sections, opened by Blizzard's bag path (`Sections.lua`)
- `addon/SimpleController_Group/`: party and raid frames over Blizzard's faded ones, and a d-pad targeting cursor (`Group.lua`)
- `addon/SimpleController_Interact/`: one key loots the nearest corpse or interacts, in combat too (`Interact.lua`)
- `addon/SimpleController_Spin/`: turning in the air scored, its bests kept across characters (`Spin.lua`)

The player's own (`player/addons/`, never released): `WowCompanion_Alts` (every character's bags, bank, mail and gold), `SimpleController_QuickCast` (ground spells cast at the aim point), `WowCompanion_Preferences` (their interface changes), and the developers' `WowCompanion_FocusLog` (every step of the controller's window focus).

Some headers still lack facts CLAUDE.md held: `docs/parked-headers.md` keeps them, verbatim, until those files are next changed.
