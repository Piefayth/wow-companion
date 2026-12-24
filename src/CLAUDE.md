# Rust Companion, Channel & Agent Rules (`src/`)

Loaded automatically when working on `src/`. See root `CLAUDE.md` for global rules.

## Running it
`wow-companion` with no arguments prints every command (src/commands.rs).

- `wow-companion run` (options from `settings.toml`, written by the setup window; `run
  <AddOns> mic=<name> …` overrides them) starts the companion. All player data (`player/`)
  and companion state (`settings.toml`, models, logs, caches, runs, conversations) live
  together in one update-safe data home outside the program folder (`wow_companion_settings::dir()`:
  `WOW_COMPANION_DATA`, else `%LOCALAPPDATA%\wow-companion\data-home.txt`, else
  `%LOCALAPPDATA%\wow-companion`; relocate with `wow-companion data-home <folder>`).
  `run` executes from a copy (with its DLLs) under `<data_home>\bin`, so the workspace can build while it runs.
  **Conversation tabs** use stable keys. The `conversations` setting orders tabs and
  keeps archived keys with a leading minus. Dictation never streams. Each stream value
  names its conversation by key. The writer fills up to six frames per publication and
  can finish a value across publications.
  Plain Talk targets Main. Tap a shoulder again to browse, then either shoulder to step.
  Each conversation's Model menu in Chat edits `agent_cli_<key>`, `agent_model_<key>`
  and `agent_effort_<key>` in settings.toml for the next request. Each engine resumes
  its own `conversation-<engine>-<key>.json`. L1+R1 by default is dictation into chat. Only the main conversation
  can `look`.
- **For players: `wow-companion start`** (the setup window's Start with Windows): a watcher
  with a tray icon starts `run` hidden when Wow.exe appears; the companion exits cleanly when
  the game closes (only when the watcher started it), and a crash is restarted at most 3 times
  in 10 minutes. Once the selected client and the companion have both exited, the
  watcher copies the current build from its original path and runs `game-exit`
  from that copy, leaving the target free to rebuild. That build and
  the installer own closed-game stream maintenance (`stream.json` and Link's Stream
  and Signals files). The watcher also hosts what runs with the game
  closed too (`src/background.rs`: auctions, combat log, player data commits, extensions).
  `stop` ends companion and watcher cleanly. A second `run` refuses. Logs:
  `%LOCALAPPDATA%\wow-companion\companion.log`, `crash.log` (panics), `failures.log` (what
  fails without crashing; an agent run that failed, why, its files kept in `runs\failed\<job>\`, the newest 20).
- **Never kill it.** For compatible builds, `wow-companion restart` waits for speech
  to finish and buttons to be released. The watcher answers the same request between passes
  of its background work. `wc-dev install` asks for it after each install.
  Each request starts one handover attempt in each of the two. A start has answered the
  requests made before it (`answered.request` beside each copy's exe).
  A refusal leaves the incumbent running. Resolve the logged error before asking again.
  On success the old copy leaves its agents running and exits. **A request outlives the copy that started it**
  (`src/runs.rs`). Killing it has wedged a Bluetooth headset's voice link.
- `wow-companion doctor` checks the whole chain in seconds. Run it first when something seems
  broken. `loaded` says whether the running game has loaded the last install.
- `tell <conversation> <text>` is a request from Dev (the developers' session); `note` the same
  from the companion's own tools; `ponder` a note whose run begins with the conversation's
  thinking time (`agent/think.md`).
- Python tools use `tools/game.py` to find the game folder, auction house and packages
  (`tools/requirements.txt`). **Every item question is `src/items.rs`'s (`wow-companion items`)** (the shipped tables, the server's
  rows the client cached over them, the ItemProbe's answers; `crates/wowsim-core/tests/market/tools.rs` fails a tool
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
  change reaches the game (`inbox::Delivery`): `Wake` (status) writes and rings
  now. `Ride` (panels and usage) is published in Mail without a bell and reaches the game with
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
- **Verification** uses `src/channel_harness.rs` and `crates/wowsim-core/tests/addons/channel_replay.rs`
  to replay publications, clears, rings, reads and decisions through Link.
  Keep the companion and addons on the same protocol. Takeover rejects nonempty
  Mail without the publication header or ahead of the journal; v0.6.4's records
  (unversioned) are migrated at takeover, its Mail and bells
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
  revision costs no slot and a reload restores the newest) and streamed over FSB2 once inbox.json keeps the hold, so the game never holds a revision
  inbox.json lacks. A starting carrier begins past what the inbox holds or the game saved,
  waiting while either cannot be read, and numbers a file that is unnumbered, below that, or at
  it with another value past it.
  A page is live while its job runs (the game asks its own jobs, `P.SetRunning`, and redraws
  as they change). The game shows a revision only when it is newer than the one it saved
  (`WowCompanionPanelsDB.panels[slot].rev`), whichever carrier brings it; a panel the player
  closes stays closed while its turn writes that page. The `issues` step reports
  refused pages. A cancel of the running turn freezes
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
- **Developer MCP (`wow_companion_dev`, `wow-companion mcp --dev`, `.mcp.json` for Claude Code, `.agents/plugins/wc/` for AGY, `.codex/config.toml` for Codex, each started through `wc-dev mcp-dev`):** 4 typed engineering tools (`src/mcp/dev.rs`) running contained commands:
  - `dev_impact` (`wc-dev impact`): cross-addon, `WC.Provide -> WC.Use`, Rust, and minimal test impact map.
  - `dev_triage` (`wow-companion triage`): disk daemon/ledger/audit summary and Lua 5.1 SavedVariables constant-ceiling Doctor.
  - `dev_load` (`wow-companion dev-load`): hot-load or restore edited Lua files in the running game without `/reload`.
  - `dev_harvest_archive` runs native WoWSim's `harvest-archive` command directly. From the shell use `wow-companion harvest-archive build` to rebuild the private startup addon before installing a new checkpoint format. The compiler replays verified journal copies through the addon's own fold and checks the staged archive. `status` checks coverage. Harvest verifies checkpoint coverage before dropping saved chunks. With Link installed, it also waits for the companion to confirm its copy.
- **Executable selection.** Each external developer client runs a private copy of this checkout's `target/debug/wow-companion.exe` under `target/` and removes its own copy on exit (`wc-dev mcp-dev`). Shell tools using `game.companion()` take `WOW_COMPANION_EXE` from the agent or shell (verify, coverage and plant set it to the checkout's test build, `target/debug`). Without it they use the player's companion: the main checkout's `target/companion` build or the executable at the root of a release.
- Player research runs as contained native companion commands. Use `wow-companion plan`, `wow-companion crafts --known` or `wow-companion taint-audit` from the shell. Run `wow-companion triage --live` for diagnostics. Developer scripts such as `preview.py` run through `python -I tools/guard.py <tool>`.
- **Run `wc-dev verify` from a shell.** The Rust test suites use the checkout's companion and native WoWSim. `dev_impact` reports which checks cover a change.
- **Conversation mode.** The Conversation menu and Settings edit `mode_<key>`.
  `conversation::Mode` gates the developer server, tool listings, execution and CLI help.
  Player is the default. Dev enables engineering tools. Live also permits `dev_load`.
  External developers (no `WOW_COMPANION_SLOT`) have Live access. An empty marker is Main.
  `tools/guard.py` checks `wow-companion dev-permission` before allowing inline code,
  modules or scripts outside `tools/` in a conversation. Shell access remains available.

## The agent
Each conversation selects Claude Code (default), Gemini via `agy` or Codex. Claude runs
`claude -p` from the repository root with `--dangerously-skip-permissions`, the `TOOLS` in
`src/agent/engine/claude.rs` and no auto-memory. It defaults to Opus at medium effort.
Every engine gets the player's profile, findings and conversation notes in the prompt.
Dev and Live also receive the project path, coding references, developer profile and
`~/.claude/CLAUDE.md`. Only Live receives `agent/dev-load.md`. AGY freezes its tools
at thread creation, so it starts a new thread when the mode changes.
**The character export stays in a file** (`character.txt`
or `character-<slot>.txt` in the companion's folder). After a reload the prompt tells the agent
what changed and where to read each section. Claude Code compacts at 20% of its window or
earlier in the background while idle. The agent's answer is optional `panel`, `say` and
`steps`. The transcript `line` and its optional `act` share a write. Only the line
appears in the saved transcript. Requests run off the voice loop. **The voice loop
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
