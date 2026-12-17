# WoW Companion

Voice and agent control for World of Warcraft: Forever, played on a controller.
Hold a button and speak, or type, and the PC side turns it into something done in game: chat
in the box, macros, bars, wheels, addon code, addons installed.

This file is what is true now and what binds, for the developers; the in-game agents never
load it (they read `docs/game-code-rules.md` when writing game code). **Each part's own truth
is its entry file's header** (the index below names it): read it before changing the part,
and keep it true. **How each thing was learned is in `docs/history.md`**; when a rule here
looks odd, its story is there.

- **Get information from the API first** (the player's standing rule): Lua in a `lua` step,
  and the export after a reload. **Screenshots may read what our own code or an addon puts on
  screen**, to skip a reload: draw the data in a frame of ours, take the shot
  with `take_screenshot`, then `Read` the returned PNG. Reading the player's screen for
  anything else needs their explicit ask. Looking never becomes acting for them.
- **A replacement removes what it replaces, in the same change** (the player's rule): the old
  path, its bindings, settings, fallbacks and notes. Before saying done, search for the old
  path's names and check the build against what was agreed, not only that the new path works.
  A page rebuilt from a design is built from the design, never by adapting the old page, which
  is deleted.
- **What we do next is `docs/PLAN.md`**, with the player's standing terms. Read it before
  starting anything sizeable. It lives in the source repository only.
- **`packaging/shipped.ps1` defines what ships.** It checks README.md's inline links and
  reference definitions against release destinations. `packaging/package.ps1` copies the files and
  `packaging/index.ps1` generates `docs/shipping.md`. A test rejects a stale index.
  `$Docs` and `$Tools` list the docs and tools the agents and companion need. Tests check
  for missing tools and imports. This file and the Simple Controller suite stay in the checkout.
- **This repository is public**: `main` is the latest development, pushed to origin; a release
  is a tag on it (`git tag v<version>`, `git push origin v<version>`;
  `.github/workflows/release.yml` builds it). Every release has notes, `docs/releases/v<version>.md`,
  committed before the tag: they are its GitHub release's text, and a tag without them builds nothing. Nothing private is ever tracked: the player's data
  is `player/` (`data::tests::the_source_holds_none_of_the_players_data` fails on a tracked
  path under it or a tracked file naming one of this PC's game accounts or characters).
- **No private-server code or data, with one exception** (the player's rule): nothing from a
  server emulator or a private server's project (TrinityCore, CMaNGOS and MaNGOS with their
  classic-db, VMaNGOS, AnoCore, AzerothCore, and anything built from them) is fetched,
  imported, packed, ported, cited as a source or used to derive a figure, whatever its licence.
  Our code reads none of Polestar's databases, which carry them (`integrations/Polestar.md`
  says what of Polestar is still called). Facts come from what play shows (Harvest), other
  players' records on the real servers (EG Link, Drop Tables), the game client's own tables
  and Blizzard's own UI and API.
  **The exception** (the player, 2026-12-15: without it the Compendium is not usable yet): the
  GPL-3.0 `Compendium_Baseline` pack, structured facts from QuestieDB-Forever's own tables.
  QuestieDB built those tables partly from CMaNGOS, so this pack *is* emulator-derived data,
  accepted knowingly as a stopgap: shown only as unverified Tier 3 where play and Forever
  players' records lack a fact, never mixed into seen data, and pared out as Harvest gathers
  more. It is the only one: no other emulator-derived source is added, and QuestieDB's tables
  credited to others (its `cmangosData`, `wowheadData`) are not packed. Upstream notes
  incomplete licence consent for historical contributions.
  `data::tests::the_source_holds_no_private_server_code_or_data` fails on a tracked
  file naming one of those projects (it sees names, not derived data).

## Architecture and performance

Rules that exist so we never have to untangle knots or wait on slow tools again:

- **Zero-cost nested black boxes (`wc-dev seams`, `tools/seams_known.txt`).** Every addon and module owns its own mutable state behind a narrow public surface in a strict bottom-up `.toc`/module DAG. Never share mutable state bags across files (e.g. `.bind(UI, ...)`), never read or mutate another file's raw fields or global frames, never monkey-patch callbacks onto lower layers, and never add forward references or cycles (`wc-dev lint` fails on any `NEW` fact and on any `GONE` fact still listed). Keep seams zero-cost on Lua 5.1 hot paths: direct local upvalues, plain parameters, and `.toc` load order — never per-frame wrapper tables, closure allocations, or indirection shims.
- **Standalone tab boundaries.** `Compendium` and `Counter` must never hard-depend on `WowCompanion_Agent` or `WowCompanion_Link`; shared window/drawer chrome belongs in neutral infrastructure so gameplay tabs stay technically shippable without the AI companion. Personal automations (e.g. trade/news watches) live in `player/tools/` calling generic `wow-companion tell` / `ponder`, never hardcoded into shipped Rust.
- **One-way Rust / Python boundary, and Rust for anything over a couple seconds.** Rust owns runtime engines, dev linters and harnesses (`crates/wc-dev`), the walking-map pipeline (`crates/wc-nav`), and the simulator and renderer (`crates/wowsim-core`). The latter three crates have standalone workspaces to keep their dependencies out of daemon builds and the root `Cargo.lock`. Keep Python at the outer edge (thin test scripts and `player/tools/`). Never route Rust commands through Python. Only `settings::tool` sets `WOW_COMPANION_TOOL`, which makes wow-companion, wc-dev and wowsim refuse to start. The verification runner still launches unmarked Python tests that drive Rust binaries (see below). Port any pure-Python tool, analyzer or test oracle taking more than a couple seconds to Rust and delete the replaced engine in the same change.
- **Defend timeliness while WoW is open.** Assume the player is in game while developing: always build and test under `wc-dev` (`wc-dev cargo`, `wc-dev run`, `wc-dev queue`, `wc-dev verify`, or `wc-dev coverage`), which shares one machine-wide 2-token Cargo jobserver semaphore (`CARGO_MAKEFLAGS`) across all launched processes (including Cargo invoked inside scripts and Python), runs every child under a bounded crash timeout, and never relaxes `BELOW_NORMAL` priority or Job Object memory caps. Content-hash cache expensive deterministic test fixtures rather than re-running them on every test.
- **Strict Lua 5.1 coroutine discipline.** Never `coroutine.yield()` across a C-call or metamethod boundary (`pcall`, `xpcall`, `WC.Perf.Wrap`, `table.sort`, `string.gsub`, `__index`/`__newindex`). Every cooperative coroutine path must survive forced Lua 5.1 yields (`tools/wowsim/forced_yields.py`), and failed background jobs must settle into an error state instead of spin-retrying every frame.

## The player

**`player/profile.md` is this player's terms, preferences and setup**, sent with every agent
request; it wins over plans and docs. This file and the agent's rules are the same for every
player: a new preference goes in the profile, never here; what their own play taught goes in
`player/findings.md` (a section per `agent/` topic file), how their copies of other addons
differ from stock in `player/integrations-notes.md`. `player/` never ships and is not in this
repository: it is **the player's data, a git repository of its own** (`src/data.rs`: profile,
findings, notes, journals, the agents' modules, the agents' evals in
`player/evals/` (`tools/eval.py`), their own addons in `player/addons/` (installed by hand),
the developers' research in `player/research/`), committed by the companion when an agent's
run ends and by the watcher every 5 minutes; every path to it is `data::dir()` or `game.DATA`
(a test holds it). A worktree has none: its tools read the main checkout's, and any write to it from
there is refused (`game.guard`, `python -I tools/guard.py tools/test_game_data.py`).

Product rules for everyone: never play for them (casting, targeting, moving, and the step that
spends or sends are their press); addons are vetted and installed only after a yes; don't
reinvent what Claude Code has. Everything works with a standard controller's buttons (four
face buttons, d-pad, two shoulders, two triggers, two stick clicks, the middle buttons):
paddles, back buttons and touchpads are extras a player may use, never required.

## Parts

Each addon, crate, `src/*.rs` module and agent CLI has a line here. Its entry file's header holds the rest.
`python -I tools/guard.py tools/test_repository_paths.py` checks this index and the paths in backticks
in tracked text. It checks whitespace-separated words and values in `--option=value` arguments.
Paths starting with a top-level repository folder must exist or be ignored by Git.
History, looks, proposals, release notes and reviews keep the paths of their day.

The PC side:

- `crates/pad`: the controller over raw HID or XInput, and the keyboard and mouse buttons; which bits are buttons comes from the pad (`crates/pad/src/lib.rs`)
- `crates/voice`: the mic, the push-to-talk loop and speech (Whisper, streaming Nemotron, or none), its own crate (`crates/voice/src/lib.rs`)
- `crates/settings`: this PC's `settings.toml`, Blizzard's API client, and the OS behind `platform.rs` (`crates/settings/src/lib.rs`)
- `crates/setup`: the setup window: hardware, speech models, Python packages, auction data, start with Windows (`crates/setup/src/main.rs`)
- `crates/wc-dev` contains builds and tests, checks Lua, dependency boundaries and change impact in a standalone binary (`crates/wc-dev/src/main.rs`)
- `crates/wc-nav`: standalone walking-map pipeline (CASC reader, geometry, vendored Recast in-process bake, mesh join, ALT bound, addon pack, travel facts, fieldlap, passages, and Lua 5.1 nav test suites) (`crates/wc-nav/src/main.rs`)
- `crates/wowsim-core` runs addons offline with native Lua 5.1 and a portable Rust widget tree and software renderer (`crates/wowsim-core/src/lib.rs`)
- `src/main.rs`: the module list and `main`, which hands every command to `commands.rs`
- `src/run.rs`: `run`, the companion itself: the list of what it starts, in order
- `src/usage.rs`: periodic context and account-quota usage snapshots sent to the chat footer
- `src/companion.rs`: the `Companion` every request is begun through: the conversations' sessions, a request's thread
- `src/takeover.rs`: taking over from the last companion: the ledger opened, its runs followed, what serves the game started
- `src/voice_events.rs`: the clip worker pairs releases and results in order and submits gathered speech
- `src/mcp.rs` serves the player tool registry (`wow_companion`, `wow-companion mcp`) and the separate developer tool registry (`wow_companion_dev`, `wow-companion mcp --dev`, `src/mcp/dev.rs`) over stdio. `src/mcp/live.rs` handles strip requests and follow-ups. `src/mcp/gear.rs` finds usable gear by what it is, beside equipped items, with prices and sources. `src/mcp/python.rs` maps typed player requests to guarded scripts.
- `src/compendium.rs` reads the bundled records and searches their names in process
- `src/items.rs` owns Forever item facts (DB2 tables, CASC WDC5, DBCache hotfixes, ItemProbe, Availability.lua, `wow-companion items`)
- `src/commands.rs`: every command as one table entry; dispatch and the usage text read it
- `src/channel.rs`: the sender, the slots and the bells: one sender thread, one write and one bell a batch
- `src/inbox.rs`: the one inbox (the Mailbox's `Mail.lua`): the session's numbered writes and the ledger's
- `src/channel_harness.rs` (tests only) drives the real channel and inbox code over seeded histories of game events in an in-memory world, checks the channel's properties after every step and writes traces that `tools/test_channel_replay.py` replays through the real Link.lua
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
- `src/auctions.rs`: Blizzard's auction data fetched in the watcher every 5 minutes, game open or not (`tick`), with demand, departures and `Sales.lua` (`wow-companion auctions`)
- `src/combatlog.rs`: `tools/combatlog.py read` every 5 minutes while the game runs
- `src/journal.rs` scores research predictions from archived scans and trades (`wow-companion journal`).
- `src/farm.rs` ranks kills and traces item sources (`wow-companion farm`).
- `src/plan.rs` reserves supplies and exports profession errands (`wow-companion plan`).
- `src/availability.rs` publishes the Items pack's evidence (`wow-companion availability`).
- `src/eglink.rs` reads the raw observations at the shipped EG Link revision.
- `src/market.rs`: keeps Market's scans and Blizzard's snapshots, the houses fetched (`api/houses.json`), and reads both through one reader (`research_scans`, `newest`)
- `src/market_report.rs`: serves `wow-companion market` (`sales`, `gaps`, `dips`, `board`, `history`) and `market_query` MCP
- `src/crafts.rs`: prices every client craft at an auction house (`wow-companion crafts`, `economy_plan` mode `crafts`)
- `src/harvest.rs` copies closed journal chunks off the save. Opt-in sharing uploads unsent chunks for the selected install.
- `src/backups.rs`: copies of every save the game writes; `restore-save`
- `src/data.rs`: the player's data repository (`player/`), committed after runs and every 5 minutes
- `src/audit.rs` owns the background writer for audit.log and timing.log
- `src/crash.rs`: crash.log (panics only); a request ended failed (a panic's too); essential threads; an unexpected stop (lifecycle's exit record) said in game at the next start
- `src/logfile.rs`: companion.log mirroring the console; failures.log
- `src/strip.rs` samples the live read position in the background and decodes full strips on request.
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
- `addon/WowCompanion_Link/Stream.lua` watches the stream once live Mail arms it and publishes or clears previews on `STREAM_VIEW`. `addon/WowCompanion_Link/StreamDecode.lua` and `addon/WowCompanion_Link/Inflate.lua` validate snapshots.
- `addon/WowCompanion_Mailbox/`: holds the inbox, `Mail.lua`, which the PC writes (`src/inbox.rs`) and the game reads at every load
- `addon/WowCompanion_Items/`: item names, quality, required levels and icon file IDs, packed by `wow-companion items pack` so our pages name an item at once (`WowCompanionItems.Get`) (`Items.lua`)
- `addon/WowCompanion_Window/`: the neutral Companion window shell: bronze frame, dynamic tab strip, Settings and Status, controller keys (`WindowKeys.lua`), focus art (`FocusArt.lua`), and the slide-out drawer (`Drawer.lua`) (`Window.lua`)
- `addon/WowCompanion_Panels/`: the Agent Chat side panel (`Panel.lua`) and view-model builder (`PanelBuild.lua`): rich pages, maps, charts, live values, views, and panel history persisted in `WowCompanionPanelsDB.panels` (`Panel.lua`)
- `addon/WowCompanion_Agent/` owns the Chat tab (`ChatTab.lua`), conversations, action steps, agent code, modules and export. JobsModel accepts STREAM_VIEW for the running leader and attempt. Chat paints disposable strings. Only Mail commits history, actions and receipts.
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

## Rules across the parts

- **One addon per job** (original split in `docs/proposals/addon-split.md`), all under one collapsible entry in
  the AddOns list (`## Group: WowCompanion`). Files share nothing local and talk through
  globals (`WC`, `WowCompanion_*`) and the bus (`WC.Send`, `M:On`); each addon owns its saved
  table, made by `WC.Saved` at its load.
- **Install and the release lay down the companion's addons (the `## Group: WowCompanion`
  ones) and what they require** (`## Dependencies`, `## RequiredDeps`, transitively;
  `install::companion_addons`, mirrored by `packaging/addons.ps1` and held to it by a test).
  What install wrote is its ledger, which is what uninstall removes. The Simple Controller
  suite, Buffs and Fonts are installed by hand and never ship with the companion: what of ours
  uses them takes them as optional integrations (OptionalDeps). With the agents off (the setup
  window's agent "Off", `agent = "off"`) install leaves out the Agent and every addon that
  requires it; in the game, no Agent (it calls Link's `WC.Conversations.Serve` at load) means
  every talk press is dictation.
- **Nothing class- or player-specific ships** (no default wheels, buffs or layouts): it is made
  per character on request or read from the game.
- **Module separation** (the player's rule: "keep module separation clean, no cyclic
  dependencies, no dependencies that we could cleanly have without"): an addon reads only
  addons its .toc names (OptionalDeps when it works without), other authors' too; another
  addon's saved table is never read, only its API; one hears an addon that needs it only on the
  bus or through a registry it offers (`WC.Window.AddTab`, `WC.Export.Section`); no cycle
  among ours, and no declared addon left unused. The same holds for `src/`'s modules (each
  names what it uses; no glob of the crate root) and `tools/`' imports (no cycles; a tool
  imports another for more than a constant). `wc-dev check-deps` holds all three
  (`--graph` prints them); what it still finds is listed once, `tools/deps_known.txt`, each with
  what removes it, so the list only shrinks. The same check holds the file boundaries
  inside each hand-written addon. `tools/seams_known.txt` records forward references
  by file pair, shared state by symbol and participating file, and cycles by component.
  Fix new facts and delete resolved lines. Compendium model dependencies on UI always fail.
- **A file of ours runs a second time as it ran** (`wow-companion dev-load` runs a changed file
  again in the running game): what it builds at load that outlives the run (a registry, a listening
  frame, a hook, state a load event or another file filled) is kept in its published table or
  `WC.Kept(name)` (Engine.lua's header), never made anew. `python -I tools/guard.py tools/load_all.py --again`
  holds it and writes `tools/dev_load_refused.txt`, the files dev-load refuses, each with why; the
  list only shrinks.
- **Every save file of ours stays loadable**: the game reads a save file back as one Lua 5.1
  chunk of at most 262,143 distinct constants and past it loads none of the file. `WC.Saved`'s
  guard (Engine.lua) counts each addon's save at logout, says so past half, asks the addon's
  shrink past three quarters (`WC.Saved(addon, global, shrink)`), then a problem.
- **Our windows' lists**: every stop in a list is one of the list's things, and a press never
  changes the list in place: a group is never a row, no heading the cursor lands on, nothing
  that opens or closes. Ask what the group is to the player: a set they pick one of is a level
  (cross in, circle back: a stack of places, `WC.Nav`) or, few and fixed, a view
  (`Style.Chips`); a property of rows they read through is their order and a label between
  runs (never a stop); a part of one thing is a section of its page. A tree only where the
  game's own screen for that data is one, built as Blizzard's is. **One cursor**: the lit row
  is the only cursor and cross only ever presses it. A new shape is a new part in Style.lua
  first, agreed, never an improvisation inside a tab. Words on a tool page come in three sizes
  (`Style.FONT`: title, row, caption), nothing smaller. **How a page of ours is built** (the
  window, every Style part and when, the keys, the mouse, words, colour, presses, what outside
  builders got wrong) is `docs/ui-style.md`, for anyone building UI; `python -I tools/guard.py tools/preview.py
  <tab>` shows a worktree's work in the running game and puts it back.
- **Input mode is WoW's own** (`WC.Mouse()`: `C_InputInterfaceStyle`, read, never set). Off,
  our windows are clicked, one rule on every tab (the player, 2026-12-08; a tool page's is
  `ToolMouse.lua`, the Compendium's `BookTab.lua`): a row is a thing, a door (its chevron) or a
  command; a door or a command is a button, never selected: the pointer on it lights it with the
  lamp and its details show it, one click goes in or acts (the player, 2026-12-09); a thing is
  selected by a click and stays lit, the pointer on it lights it only faintly, its verbs are named buttons at the foot of its details (Open first where its details do not hold
  all of it, or a double-click), the same in its right click's menu; a page's verbs in the header
  band. No pad glyph, legend, hold or stepper; the talk and chord buttons work in either mode.
- **The player's buttons have no names on the PC**: the companion's keys (`talk`, and each
  voice shortcut) are set by pressing them on our settings page in the game, stored as
  what was read plus WoW's names, and the held chord with the most buttons picks the
  conversation (`Keys::pick`, and Pad.lua in game). Which bits are buttons comes from the pad,
  never a guess.
- **Speech: two engines, both kept, or none** (the player's rule: Whisper is more accurate,
  streaming much faster; `speech=whisper|streaming|none`). With none no engine loads and no mic
  opens: requests are typed.
- **The agent's modules** are files in `player/modules/`, one `<Name>.lua` each: a `module`
  step writes the file (`src/modules.rs`), which regenerates the Agent's `Modules.lua`
  (gitignored) and runs it at once. The file is the only copy: deleting it removes the module
  at the next /reload.
- **Art is drawn by tools (`tools/art/make_*.py`), and every round shown to the player is committed
  before the next is drawn**: a tool clears its old textures only through `tools/art/artout.py`,
  which refuses to delete anything uncommitted. One line per round goes in `docs/looks.md`
  (options, pick, commit); the looks not picked leave the working tree after the pick and are
  fetched back from that commit when wanted. A tool used only for a trial is committed with it
  and removed after.
- **The Compendium keeps observations separate from references**. Harvest journals IDs and
  numbers only (no names, text, chat, character, realm, account or guild), every read of the
  game through `H.Read`, where a hidden value is unknown and counted, never 0. A creature a player
  controls is never journaled. Harvest mode never touches a targeting setting. A creature's place
  comes from Harvest's records alone, never a database's spawn (Places.lua). Other players'
  records (EG Link, Drop Tables) are claims beside Harvest's, never folded into them, and the
  Compendium labels unverified reference facts wherever they fill gaps. Reference points
  stay out of Places and Fused, and never enter counts or rates. In Harvest_Checklist
  every read of another addon is `Sources.lua`'s and every read of the game is `Game.lua`'s: what
  the game hides is unknown (nil), never compared, joined or indexed (`wc-dev luarules`'s
  game-read rule).

## Building and checking

WoWSim requires LLVM's `clang-cl` and `llvm-lib` on `PATH` to instrument the Lua libraries.
**The player's companion is `target/companion/wow-companion.exe`**, built only by `wc-dev companion` (its own
Cargo profile) for settings.toml's `engine` (`cpu`, `vulkan` or `cuda:<compute capability>`,
recorded by the setup window from the adapter the OS lists); the setup window, Start with Windows,
`restart` and the tools (`game.companion()`) take it from there. Every other build, `wc-dev cargo`'s
and the tests', goes elsewhere (`target/debug` is a development and test folder), so none can
replace or flip it. Libclang is in
`C:\Program Files\LLVM`. A checkout's `target/` holds only its own builds (build.rs refuses a
worktree's): the companion's files are the nearest folder holding its exe (`wow_companion_settings::home`).
Build from the checkout root with `./crates/wc-dev/bootstrap.ps1`.
A wc-dev older than any source Cargo built it from refuses every verdict (impact, lint, verify,
coverage) until rebuilt; run, queue and cargo stay available (`crates/wc-dev/src/fresh.rs`).
The bootstrap uses rustc and the same Windows Job Object limits as the runner.
Here `wc-dev` means `./crates/wc-dev/target/release/wc-dev.exe`. Run `wc-dev lint` for all lint checks. Individual commands are `wc-dev luacheck [file]`
(Lua 5.1 syntax and compiler limits, including player addons and modules), `wc-dev luaglobals --notes`,
`wc-dev luarules` (a trailing `-- rules: ok(rule-name) reason` accepts that rule on that line),
`wc-dev luarules --self-test`, `wc-dev check-deps` and `wc-dev sim-api-gaps [--list]` (catalog
APIs our addons read that WoWSim does not define: `crates/wowsim-core/host_apis.txt`, printed by
`wowsim host-apis` and held current by WoWSim's tests, against `tools/sim_api_gaps_known.txt`).
Use `wc-dev seams --summary` for per-addon counts and `wc-dev seams --json` for facts,
symbols on each edge, file-scope references and source locations. The analyzer follows
literal paths, lexical aliases, the private addon table, published tables, literal
`WC.Kept` keys and direct cross-file `.bind` calls. It counts computed indexes and
unresolved bind arguments separately. It cannot infer arbitrary runtime keys,
metatable behavior, callback arguments or dynamically executed code.
Use `wc-dev impact --json <paths>` or `wc-dev impact --git` to select tests.
`wc-dev plant <fault.patch or folder>... -- <test command>` proves a test catches faults: on an
overlay of the checkout (`target/plant/`) the test must pass without a fault, then fail with each
patch applied in turn, printing every `Expect: <text>` note of the patch. It reuses the
checkout's built artifacts no patch touches, hashes the checkout before and after, and exits 0
only when every patch was caught (`tools/plants/` holds the suites' standing plants). `wc-dev cargo test` goes on past failing targets and lists them all.
Passing paths to `lint` adds impact to the full check. Derived data in `target/wc-dev` is keyed by
the executable and input contents, including when the verifier runs with `--strict`.
**`wc-dev verify all --strict`** runs the full CI and release gate.
Choose `common`, `compendium`, `agent`, `nav`, `market`, `bags`, `errands`, `motion`, `mcp` or `--changed` for focused checks.
Add `--plan` to inspect coverage. Every area includes the Lua and dependency checks and CPU workspace
tests, plus the wc-dev tests for the runner, impact and shipping. Full verification adds setup. Without `--strict`, successful checks with complete,
unchanged recorded inputs can be reused from `target/verify/`. `--no-cache` disables reuse and publication.
Use `--jobs N` to schedule checks or pass a suite ID such as `test_arrow.py` for one test.

**Addon coverage is on demand only.** Ordinary tests run without a coverage hook.
Neither `wc-dev verify` (including `--changed`), CI, the release gate nor any test runs either report.
Use `wc-dev coverage run` for the Python suites importing Lua or native WoWSim, including
transitive imports, and the offline `load_all.py --repo --open` reload.
For a focused recording use e.g. `wc-dev coverage run tools/test_window_cross.py tools/test_mail_places.py`.
Each run replaces the recording. Then use `wc-dev coverage report` to merge workers and write
both views in the checkout's ignored `target/coverage/`. Failed tests contribute partial evidence
and give a nonzero exit. Logs and compiled chunks can contain private data. Keep them local.

- `coverage.txt` summarizes addons and files. `functions.txt` lists each Lua 5.1 prototype by
  source range and its missed lines. `lines.tsv` lists the tests reaching each executable line.
  The compiler supplies the denominator for `addon/` and player addons. The hook follows
  coroutines and counts complete matching chunks, including the forced-yield variants.
  Debug line numbers in a recording are negative IDs. Measure performance without coverage.
- `behaviour.tsv` shows inputs driven and bindings observed on registered pages, including
  storyboard snapshots. Misses sort by player consequence, with transactions before guiding
  and navigation. A hit means a dispatch attempt, even if refused. Unobserved states and
  direct calls bypassing dispatch give no evidence about the corresponding inputs.

**A reload of every addon of ours, off the game** (`python -I tools/guard.py tools/load_all.py [--open]`): the
installed addons in the game's order on this PC's real saves, then a minute of frames, each file,
save, handler and frame timed. The runaway guard uses the instruction equivalent of 3 s at
the gate's fixed rate, including work inside coroutines. The heap limit is 2.5 GB.
On the fixed fixture, the gate compares instructions for each file, save, event and handler,
and for all frames combined, alongside peak costs. Each Python check gets one worker.
**Protect the player's game.** `wc-dev run [--cwd DIR] [--timeout S] -- program args` runs a command below normal
priority with a 4 GiB process limit and a 900 s default crash timeout (nothing launched through `wc-dev` waits forever) and prints job statistics as JSON on stderr. `wc-dev queue [--cwd DIR] [--timeout S] -- program args`
applies the same guard across processes machine-wide via Windows `Global\` named mutexes (up to 5 parallel jobs, 900 s default crash timeout; defaults to the caller's working directory), replacing the external serial.py wrapper. `wc-dev queue` sets `WC_DEV_QUEUE_HELD` and refuses nested `wc-dev queue` before waiting; inner steps inside `wc-dev queue` run directly or via `wc-dev run`, `wc-dev cargo`, or `wc-dev verify`. Every process launched by `wc-dev` (`run`, `queue`, `cargo`, `verify`, and `coverage`) inherits `CARGO_MAKEFLAGS=--jobserver-auth=Global\<ns>-jobserver` backed by a machine-wide 2-token `Global\` named semaphore held open for the child tree's lifetime, so Cargo invocations—including those started inside `.cmd` or Python scripts—share one compile-job budget: `C` concurrent Cargo builds share the 2 semaphore tokens plus 1 implicit token each (at most `2 + C` concurrent compile jobs total, and at most 3 for any single Cargo). `wc-dev` passes Cargo arguments through untouched; if a caller passes `-j`/`--jobs`, Cargo accepts the flag, warns that `-j` is ignored in favor of the external jobserver, and still obeys the semaphore. `wc-dev cargo <args>` (running under the 900 s crash timeout) and `wc-dev verify`'s Cargo steps also enable `sccache` when it is on `PATH` and `RUSTC_WRAPPER` is unset (any existing `RUSTC_WRAPPER`, even empty, wins), defaulting `SCCACHE_DIR` to `<drive>:\wc-sccache` on the first non-system drive among the common checkout, cwd, and executable (skipping activation if all are system drives; an explicit nonempty `SCCACHE_DIR` is used verbatim) and setting `CARGO_INCREMENTAL=0` unless already set, while keeping each worktree's own `target/`.
Builds and verification share an 8 GiB limit per invocation. Standalone Python tools still use `python -I tools/guard.py <script> [args]`
for isolation and package setup. Verification launches test interpreters directly in native jobs.
**No data we hold goes unread** (`python -I tools/guard.py tools/test_data_coverage.py`, `--table` for each shape,
its count and its readers): every field of Harvest's records, every field, part and form of the data
addons' records and every loot key form is read by some reader of the Compendium or Loot, or listed
with its reason in `tools/data_coverage_allow.txt` ("gap: Gn" until a page shows it, or "deliberate").
**No input gets slower unseen** — every increase is shown; an increase merges only with the orchestrator's recorded reason.

`wc-dev verify` runs `tools/test_input_latency.py` on the
Companion window's navigation scenarios, cold and warm. The same native WoWSim, fixtures and
probe measure the working addon and the addon at the merge base with `probe-windows-findings`.
On that branch, on `main` and at detached HEAD, the base is the first parent.
All deterministic work suites using `tools/work_budget.py` share this comparison base and approval rule.
During a pending merge all suites use the current HEAD, the future first parent. `--base COMMIT`
on any of them, and on `tools/input_latency.py`, measures against that commit instead; approvals
count only against the first parent.

CI and release fetch two generations and check out a detached merge, `main` or a tag, so the
base is `HEAD^1`. For a PR merge this is the target tip. A release tags a tested `main` commit and repeats its
integration check. Older releases can lack today's screens and fixtures. This checks
only the tip of a multi-commit push. A notes-only tip compares identical addon trees,
so run the gate on each integration before tagging.

A temporary Git index snapshots tracked files and non-ignored additions, including
edits and excluding deletions. Each measurement runs on a read-only extraction of its
Git tree under `target/work-budget/`, removed after it.
Only base measurements are cached. The checksum binds them to the Git addon tree, harness,
fixtures and runtime files, including Python's loaded modules. Coverage bypasses this cache.

The fingerprint covers the entire solved scene using the renderer's visibility and draw
order, including masks and line endpoints. A change at or beyond the observation limit on
either side fails the gate. A different settled screen requires a branch test proving the
new screen correct. The orchestrator reviews that test and every increased cost at
merge time. The player has no approval step.

1. Start the merge with `git merge --no-ff --no-commit <branch>`. Run
   `python -I tools/guard.py tools/test_input_latency.py` and the affected work suites.
   Increases and settled screen changes print `Input-Latency-Approve: <json> reason=` for review.
   Inputs group all increases by scenario and phase, with both screen fingerprints
   even when they match. A changed screen needs review even with no increases.
   Other suites print one line per increased metric with the suite name, `null` phase
   and both Git addon tree IDs. Each metric carries its exact old and new values.
2. Copy the approved lines into the final block of the merge message after a blank
   line. Leave the JSON intact and write the reason after each `reason=`.
3. Rerun each suite with `--approvals <file>` pointing to that message. Once they pass,
   use the same file for `git commit -F <file>`.

After commit the gate accepts only trailers on HEAD itself when HEAD is a merge
and the compared base is its first parent. Candidate commits and earlier merges
supply no approvals. A blank reason fails. A different identity or changed increase
needs fresh review.

For every settled pair, report increases in addon VM instructions, Lua standard library C basic blocks,
API calls and Lua heap growth separately for the press (including release), the sum of
observation frames and the sum of all 60 subsequent idle frames. Also compare the single
frame peaks for instructions, C blocks and API calls across both intervals, and the last
visible change. Each phase resets simulation time before setup. The press resets the RNG
and instruction clock while preserving the timestamps created during setup. Pending timers
keep their remaining delay and the warm session keeps its addon state.

The simulator loader marks its own code. Generated Lua, including secure snippets,
`loadstring` and macro `/run` bodies, counts as addon work. Clang instruments executed
basic blocks in Lua's C libraries. This measures library control flow and excludes the
internals of platform routines. Compare both sides with the same binary.
With GC stopped, count every byte of net Lua heap growth inside each dispatch, including
the simulator. If deleting the last constant elsewhere means the press now interns a
string, charge the press. The player pays for that allocation even if startup got cheaper.

Both sides use the recorded 120-frame observation and 60-frame reference from `6ad33332`,
with observation extended to 240 frames for Spells and full-bag Sell (`33516b54` window)
and 720 for broad Home search (`5b25ca6d`). An earlier paint never shortens a measurement.
Work past the final reference frame is outside the gate.
`python -I tools/guard.py tools/input_latency.py` shows current counts. Use `--profile <input>`
for the warm call profile or `--saves` to measure a copy of this PC's saves.

## Running it

`wow-companion` with no arguments prints every command (src/commands.rs).

- `wow-companion run` (options from `settings.toml`, written by the setup window; `run
  <AddOns> mic=<name> …` overrides them) starts the companion. It runs from a copy (with its
  DLLs) under `%LOCALAPPDATA%\wow-companion\bin`, so the workspace can build while it runs.
  **Conversation tabs** use stable keys. The `conversations` setting orders tabs and
  keeps archived keys with a leading minus. In FSB2 the destination byte assigns
  0 through 5 to main, l1, l2, r1, r2 and quick, then 6 through 254 to c1 through c249.
  Dictation reserves 255 and never streams. A frame holds at most 18 records and
  each publication uses at most six frames. Reordering and closing never reassign IDs.
  Plain Talk targets Main. Tap a shoulder again to browse, then either shoulder to step.
  Each slot's Model menu and Settings row edit `agent_cli_<key>`, `agent_model_<key>`
  and `agent_effort_<key>` in settings.toml for the next request. Each engine resumes
  its own `conversation-<engine>-<key>.json`. L1+R1 by default is dictation into chat. Only the main conversation
  can `look`.
- **For players: `wow-companion start`** (the setup window's Start with Windows): a watcher
  with a tray icon starts `run` hidden when Wow.exe appears; the companion exits cleanly when
  the game closes (only when the watcher started it), and a crash is restarted at most 3 times
  in 10 minutes. `stop` ends companion and watcher cleanly. A second `run` refuses. Logs:
  `%LOCALAPPDATA%\wow-companion\companion.log`, `crash.log` (panics), `failures.log` (what
  fails without crashing; an agent run that failed, why, its files kept in `runs\failed\<job>\`, the newest 20).
- **Never kill it.** For compatible builds, `wow-companion restart` waits for speech
  to finish and buttons to be released. Each request starts one handover attempt.
  A refusal leaves the incumbent running. Resolve the logged error before asking again.
  On success the old copy leaves its agents running and exits. **A request outlives the copy that started it**
  (`src/runs.rs`). Killing it has wedged a Bluetooth headset's voice link.
- `wow-companion doctor` checks the whole chain in seconds. Run it first when something seems
  broken. `loaded` says whether the running game has loaded the last install.
- `tell <conversation> <text>` is a request from Dev (the developers' session); `note` the same
  from the companion's own tools; `ponder` a note whose run begins with the conversation's
  thinking time (`agent/think.md`).
- Every tool finds the game's folder and the house it reads through `tools/game.py`, never a
  path or a faction written into it; importing it puts the tools' packages
  (`tools/requirements.txt`) in reach. The remaining offline Python tools (`recipes.py`, `harvest.py`...) each say what they do in
  their docstring. **Every item question is `src/items.rs`'s (`wow-companion items`)** (the shipped tables, the server's
  rows the client cached over them, the ItemProbe's answers; `tools/test_items.py` fails a tool
  that reads the item tables itself). **Blizzard's auction data**: Nothing kept past 30 days (Blizzard's terms);
  the player's client key is `%LOCALAPPDATA%\wow-companion\blizzard.toml`, never the repo.
- Each engine resumes its own conversation in `%LOCALAPPDATA%\wow-companion\conversation-<engine>-<slot>.json`
  (Main on the default engine uses `conversation-claude-main.json`). Delete that file while the
  slot is idle to start fresh, or use the conversation's start-over command. Its next turn
  starts a new thread with fresh prompt stamps. When upgrading from the split files, let jobs
  finish first. Conversations start fresh and the new companion resumes rounds it recorded.
  The agent's rules are `agent/rules.md` (its first section names the topic
  files in `agent/`), read at every request: an edit applies at
  the next request, with no build.

## The channel

The PC publishes Mail and signals it with sound files. Link sends live data through
one screen strip. SavedVariables reach disk on reload and logout. The measured
16 ms round trip through character AddOns.txt with `C_AddOns.SaveAddOns()` and
`C_AddOns.ResetAddOns()` remains unused.

- **One writer** in `src/channel.rs` and `src/inbox.rs` owns numbered writes,
  Mail and slot bells. Admission reads the sole client, install, Link account,
  owner, load count and process start directly through `session::Session::now`.
  The courier admits voice events off the pad thread. The ledger binds submissions
  before taking its lock. Each event keeps that destination. The writer checks it again at commit and
  before each replacement. A changed process with the same load count keeps
  the write count and drops the old live messages.
- **Observation** starts before the first watcher broadcast. The watcher and
  parked sender compare save metadata and the last process observation. The
  five-second client check shares its process snapshot with both. An exited
  handle also invalidates a single client. A sharing conflict retries the
  save read before checking the live process. A path or mtime change across
  either step discards the read. A stable malformed save fails validation.
  The sender retries transient I/O, reports a persistent
  refusal once and waits for the process, save or journal to change.
- **Persistence** starts with `inbox.json`. Each held key keeps its highest revision
  and either a value or an explicit absence. Its producer states at hold time how a
  change reaches the game (`inbox::Delivery`): `Wake` (status, usage) writes and rings
  now; `Ride` (panels) is published in Mail without a bell and reaches the game with
  the next write or load. Equal content only advances the revision, without a bell. The ledger owns unsaved lines and jobs. The writer projects both
  records into `WowCompanion_Mailbox/Mail.lua` at takeover and on changes. Failed
  I/O stays pending. After commit only publication and missing rings need repair.
  A committed batch never gets appended again for repair. Expired and superseded
  messages can leave a numbered write, as can work through an ask whose answer the
  PC has read.
- **Reception** starts before drawing. Link takes durable lines and jobs at startup
  and newer held values at every load and slot, before dependent answers.
  Install the companion and addons together with the game closed (README.md, **Update**).
  Link checks the Mail version before dispatch. On a mismatch it tracks the bell
  position, dispatches nothing and gives the update instruction once in chat. At first
  login, Link displays the matching owner, session and count it has read. An unknown
  count needs a valid baseline first. Two strictly increasing counts in separate
  subsequent reads admit the full live backlog once. A jump counts once. One old
  replacement can already be in flight when the game crashes. The next advance
  has to pass a fresh destination check after it. An ordinary `/reload` advances
  the saved count in the same process and can take write one without proof traffic.
  An unsaved owner needs a reload to bind. Bell polling starts only once bound.
- **Slots and bells** use 512 load-on-demand addons (`WowCompanion_S001` onward).
  Each Slot.xml reads the same Mail.lua once per UI load. New folders require a
  full game restart. A sound only wakes Link. The whole Mail file names its
  set and logical position (load count, write count). A later load starts on
  the next set after a nonempty publication, or the same set after zero writes.
  Skipped loads and failed renames consume no sets. After takeover the last
  successful Mail header selects the set even when the journal is further ahead.
- **Wrap** uses three sets for the preceding wake, current writes and quiet
  successor. Before publishing, the writer completes the predecessor's first
  ring if needed, keeps that set intact and clears the current suffix and
  successor. Only one replacement checked before a new load can finish after
  it boots. If it first makes an older load nonempty, Link can still be polling
  its first bell. That wake either reads current Mail or advances to the quiet
  successor, even after write 512. At most one successful stale wake costs a
  slot. False sounds from empty files and failed loads independently spend
  slots. Link checks capacity on discovery and after each take. `src/bells.rs`
  verifies rings against the complete WAV.
- **The strip** in Strip.lua and `src/strip.rs` uses the same length and checksums
  for both regions. The daemon samples the first row and captures the full strip
  for queued requests. The first 32 cells carry a current fact even during a command.
  The reader deduplicates by process and bytes. A matching read can wake the
  writer. It cannot authorize, acknowledge or discard
  messages. A missing or obscured frame supplies no observation. Command retries
  keep the same receipt key and identify each presentation. Stream recovery requests
  a fresh snapshot without a Mail receipt. The pulse indicator is independent.
- **Verification** uses `src/channel_harness.rs` and `tools/test_channel_replay.py`
  to replay publications, clears, rings, reads and decisions through Link.
  Keep the companion and addons on the same protocol. Takeover rejects nonempty
  Mail without the publication header or ahead of the journal; v0.6.4's records
  (unversioned) are migrated at takeover, its Mail, bells and restart request
  cleared (`inbox::open`). To upgrade follow **Update** in README.md.
- **SavedVariables** supply character, bars, chords, macros, spellbook, reach, steps
  run, addon errors and channel counts. A pending `look` resumes after the requested reload.
  For queued follow-ups each engine announces a ticket. Only the parent turn picks it up
  with the supplied command; unclaimed messages stay queued.
  **A conversation's panel is one value** with one owner, its file `panels/<slot>.json`
  (`src/turn/draft.rs`). Every write goes through it, under its lock: `panel_draft` (any
  slot, even idle), the answer's panel as it streams by section or view, its final `panel`
  and panel steps. Each write gets the file's revision, one past the last; a new or lost file is
  unnumbered until the carrier numbers it (never from the clock); a turn's write names its place
  `(job, attempt, round, n)`, so a round replayed after a restart writes nothing twice. A turn's
  writes are one page, owned by its job; each revision also names its writer (the turn's job, or
  none for an idle write, which leaves the page its owner's); an idle replace starts a page, and a close ends one
  (a closed panel is a value with its revision, never the key's absence). The daemon's one
  carrier (`carry`: one pass and its record behind one lock, run by the watcher and by a turn's
  end on its request thread before the reply is queued, so the reply's write carries the turn's
  last panel) carries each revision to both carriers unchanged, with its page, its page's job and its writer: held in the inbox under `panel.<slot>` at the file's revision (like every held value,
  read at every slot and load, riding the next write or load with no bell of its own, so a
  revision costs no slot and a reload restores the newest) and streamed (FSB2 `kind = 2`,
  the one live carrier) once inbox.json keeps the hold, so the game never holds a revision
  inbox.json lacks. A starting carrier begins past what the inbox holds or the game saved,
  waiting while either cannot be read, and numbers a file that is unnumbered, below that, or at
  it with another value past it.
  A page is live while its job runs (the game asks its own jobs, `P.SetRunning`, and redraws
  as they change). The game shows a revision only when it is newer than the one it saved
  (`WowCompanionPanelsDB.panels[slot].rev`), whichever carrier brings it; a panel the player
  closes stays closed while its turn writes that page. The
  answer batch carries no panel, only `panel_issues`. A cancel of the running turn freezes
  what that turn sends at the press: its chat, and every panel revision the cancelled job
  wrote (the revision's writer; `P.Freeze`, saved), taken unshown; any other revision (an
  idle draft, even on the cancelled job's page, a later job's page) shows as ever. An answer the PC finished after the press
  (it never took the cancel) commits its chat, and its panel is taken unshown. `chat_draft` stays launch-scoped
  (`text`, optional `append:true`, 16 KiB). Both accept `clear:true` alone.
  CLI fallback: `wow-companion panel-draft <slot> --add` or `chat-draft <slot>`. Always
  finish a turn with the full `say`.
  Compendium includes recorded quest instructions. Use Harvest for personal observations
  and batch current quest and item reads through `game_read`.
- **The heartbeat**: while the companion runs, one of two `pulse` bells swaps every 4 s, and
  the minimap button shows it (`Status.lua`).
- One client and one Link account per install. Multiple clients share files and cannot be addressed separately.

## Changing the channel

**Never change how messages reach the game in the live game.** Five changes in one night each
broke delivery in a new way (docs/history.md). A replacement runs **beside** the channel, on its
own files, and switches over only after its counts show it delivering for a whole session.
**Beside is not isolation**: a trial shares the game's sound system, and slots it took would be
the channel's, so a trial watches and counts and never takes the channel's slots; one that needs
slots brings its own. Asking a sound every frame made the game hold its sound files. Renaming
files to escape a wedged one is a sign the change should not have shipped, not a fix.

## Developer vs. player agent tools

The codebase keeps **player tools** and **developer tools** on separate surfaces so player conversations never pay schema overhead for engineering tools and cannot invoke repo/maintenance operations:

- **Player MCP (`wow_companion`, `wow-companion mcp`):** 18 gameplay, Compendium, economy, market gear, navigation, errand, live-draft, and screenshot tools (`src/mcp.rs`). Attached to every in-game conversation and shipped in releases.
- **Developer MCP (`wow_companion_dev`, `wow-companion mcp --dev`, `.mcp.json` for Claude Code, `.agents/plugins/wc/` for AGY, `.codex/config.toml` for Codex, each started through `tools/guard.py`):** 4 typed engineering tools (`src/mcp/dev.rs`) running contained commands:
  - `dev_impact` (`wc-dev impact`): cross-addon, `WC.Provide -> WC.Use`, Rust, shipping-index, and minimal test impact map.
  - `dev_triage` (`tools/triage.py`): disk daemon/ledger/audit summary and Lua 5.1 SavedVariables constant-ceiling Doctor.
  - `dev_load` (`wow-companion dev-load`): hot-load or restore edited Lua files in the running game without `/reload`.
  - `dev_harvest_archive` runs native WoWSim's `harvest-archive` command directly. From the shell use `python -I tools/guard.py tools/harvest_archive.py` to rebuild the private startup addon before installing a new checkpoint format. The compiler replays verified journal copies through the addon's own fold and checks the staged archive. `--dry-run` checks coverage. `--prune` backs up the save and removes verified copies from it only with WoW closed.
- **Executable selection.** Each external developer client runs a private copy of this checkout's `target/debug/wow-companion.exe` under `target/` and removes its own copy on exit (`tools/mcp_dev.py`). Shell tools using `game.companion()` take `WOW_COMPANION_EXE` from the agent or shell (verify, coverage and plant set it to the checkout's test build, `target/debug`). Without it they use the player's companion: the main checkout's `target/companion` build or the executable at the root of a release.
- **Both servers** launch remaining Python tools through `settings::tool`. `market_query`, `journal_query` and `economy_plan` run the companion's own commands as contained children. Run scripts/commands that drive the live strip (`wow-companion crafts --known`, `wow-companion plan`, `preview.py`, `taint_audit.py`, `triage.py --live`, `wowsim/cli.py`) from a shell.
- **Run `wc-dev verify` from a shell.** Its test launcher bypasses `settings::tool`. The full-stack Python test starts wow-companion and simulator tests start wowsim. The only wc-dev command exposed over MCP is `impact`, which parses Python source in Rust.
- **Access boundary & launcher guardrail:** `wow_companion_dev` is gated by `src/settings_page.rs::dev_permission`. It is available to external repo coding agents (via `.mcp.json`, no `WOW_COMPANION_SLOT` set) and to in-game conversations only when `dev_load_<slot>` is enabled. Repo-only scripts (`triage.py`, `harvest_archive.py`) never ship in end-user releases. `tools/guard.py` enforces the same authoritative `wow-companion dev-permission` decision before allowing `-c`, `-m`, or paths outside `tools/` when `WOW_COMPANION_SLOT` is set; this is a launcher guardrail rather than a hard security boundary while agent clients retain shell execution for operations lacking dedicated MCP tools (a hard boundary requires host-level execution limits).

## The agent

Each conversation selects Claude Code (default), Gemini via `agy` or Codex. Claude runs
`claude -p` from the repository root with `--dangerously-skip-permissions`, the `TOOLS` in
`src/agent/engine/claude.rs` and no auto-memory. It defaults to Opus at medium effort.
Every engine gets the player's profile, findings and conversation notes in the prompt.
For conversations listed in `player_rules` in `settings.toml`, `src/agent.rs` also reads
`~/.claude/CLAUDE.md` on each request. **The character export stays in a file** (`character.txt`
or `character-<slot>.txt` in the companion's folder). After a reload the prompt tells the agent
what changed and where to read each section. Claude Code compacts at 20% of its window or
earlier in the background while idle. The agent's answer is optional `panel`, `say` and
`steps`, the shapes the addon dispatches (chat, macro, reload, bar, lua, module, panel…), sent
as one batch; what the player presses is the panel's (its actions, a reload's Reload UI). Requests run off the voice loop. **The voice loop
must never wait on anything a request can hold**. The pad publishes events to the clip
worker over an unbounded channel. File writes, model loading, clip gathering, session
lookups and ledger admission all run off the pad thread.
The agent must never wait for the player inside a turn (drafts are read-only):
waiting goes to a detached process.

## Designing for the agents (the player's terms)

The in-game agents are meant to think, not to follow a script; every change to their rules,
tools or wakes is judged by whether it widens or narrows what they consider.
- **Tools, information and permission, never strategies.** No lists of strategies, options or
  tactics in their rules or wakes: a list becomes the edge of their search. A permission is
  written generally, in the profile, never by naming tactics.
- **Facts, not verdicts.** Numbers they reason with (idle gold, gold efficiency, stale stock,
  scores of their own predictions) are shown as information; no black-box score, cap or
  threshold decides for them, and no limit the player sets on their choices.
- **Findings, not "never".** A measurement goes in as a finding with its evidence, a belief to
  test; piled-up cautionary rules are a measured cause of agents stopping.
- **Fix the setup, never the decision.** A Dev message never tells an agent what to do in its
  own domain (make a position, buy, look somewhere); when an agent misses, find what in its
  rules, tools or wakes made the miss natural. "Don't tip it off" means no message at all.
- **Judged by evidence, not one answer**: evals, replays of past wakes (`WC_MARKET_AS_OF`,
  `reflect`), the trade record and journal over weeks.

## Rules for game code

@docs/game-code-rules.md

## Facts about the game and this kind of setup

- **Gamepad bars are slots 181–272**: top 181–184 (d-pad alone), left 185–192 (L2), right
  193–200 (R2), bottom 201–208 (L2+R2), the in-form page 265–272 stands in for the bar
  `GamepadStanceBarOverride` names (3: R2), extra action 397. On every bar, buttons 1–4 are
  d-pad left/up/right/down and 5–8 the face buttons (square/triangle/circle/cross; X/Y/B/A on
  an Xbox pad).
- **The headset is in the profile.** A Bluetooth headset's hands-free link can be 8 kHz and
  hiss whenever audio plays; push-to-talk feedback is then rumble, with beeps off
  (`cue=hands-free`), and the mic stays open since switching to hands-free outlasts a press.
- **Every dropped clip says why in the window**: too little audio, nothing heard, only Whisper
  echoing its prompt.
- **Names are first and last** ("First Last"; `UnitName` gives only "First"). The addon
  resolves a spoken name for whispers.
- **Other addons are integrations, optional**: `integrations/<AddOn folder>.md` holds what we
  know of another author's addon (API, terms) as the stock addon is; an addon of ours (the
  Simple Controller suite, Buffs, Fonts, the player's own) carries its note in its own folder,
  `Agents.md`, so the note goes wherever the addon goes; the agent is given only those whose
  folder is installed (`integrations` in context.rs). Our code guards every call
  (`if Polestar then`, pcall) and works without them.
