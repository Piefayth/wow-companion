# Developer Runner, Verification & Checks (`crates/wc-dev/`)

Loaded automatically when working on `crates/wc-dev/`. See root `CLAUDE.md` for global commands.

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
Checks run as CPU tickets allow (`wc-tickets status`). Run a single target with `wc-dev cargo test --manifest-path crates/wowsim-core/Cargo.toml --release --test agent`.
The Rust `repository` target checks agent guidance, repository paths and plant patches.
For Arrow HUD replay, set `WC_FIELDLAP_POSES` to an archived poses CSV and run
`wc-dev cargo test --manifest-path crates/wowsim-core/Cargo.toml --release --test addons arrow::navigation::display -- --nocapture`.

**Addon coverage is on demand only.** Ordinary tests run without a coverage hook.
Neither `wc-dev verify` (including `--changed`), CI, the release checks nor any test runs either report.
Use `wc-dev coverage run` to record the offline `wowsim load-all --repo --open` reload and write both reports.
Each recording replaces the previous one. Run `wc-dev coverage report` to regenerate the reports in
`target/coverage/`. Logs and compiled chunks can contain private data. Keep them local.

- `coverage.txt` summarizes addons and files. `functions.txt` lists each Lua 5.1 prototype by
  source range and its missed lines. `lines.tsv` lists the tests reaching each executable line.
  The compiler supplies the denominator for `addon/` and player addons. The hook follows
  coroutines and counts complete matching chunks, including the forced-yield variants.
  Debug line numbers in a recording are negative IDs. Measure performance without coverage.
- `behaviour.tsv` shows inputs driven and bindings observed on registered pages, including
  storyboard snapshots. Misses sort by player consequence, with transactions before guiding
  and navigation. A hit means a dispatch attempt, even if refused. Unobserved states and
  direct calls bypassing dispatch give no evidence about the corresponding inputs.

**Native WoWSim commands** run from the checkout root. For example, run
`wc-dev cargo run --manifest-path crates/wowsim-core/Cargo.toml --release --bin wowsim -- load-all --fixture --open`.
The examples below call the resulting `crates/wowsim-core/target/release/wowsim.exe` directly as `wowsim`.

`wowsim load-all [--open]` loads installed addons and saves, then runs a minute of frames.
Use `--fixture` for checked-in inputs and `--repo` to overlay the checkout on the installation.
`target/load_all/metrics.json` records elapsed times separately from instruction counts.
The watchdog applies to coroutines too. It stops a call after the instruction equivalent of
three seconds and limits the Lua heap to 2.5 GB.

Use `wowsim plan-replay --list` or `wowsim arrow-follow --list` to find trips.
`wowsim nav-experience pier-lip --json target/ride.json` records a HUD replay.
`wowsim check-nav-experience target/ride.json` checks its outcome.
`wowsim audit-service-approach` checks flight endpoints. `wowsim audit-npc-guides --csv target/guides.csv`
exports the NPC census for comparison with a later run.

**Protect the player's game.** `wc-dev run [--cwd DIR] [--timeout S] -- program args` runs a command below normal
priority with a 4 GiB process limit and a 900 s default crash timeout (nothing launched through `wc-dev` waits forever) and prints job statistics as JSON on stderr. `wc-dev queue [--cwd DIR] [--timeout S] -- program args`
runs the command on one of the machine's CPU tickets (waiting for one if none is free; 900 s default crash timeout; defaults to the caller's working directory), and its descendants share that ticket (`WC_TICKETS_JOBSERVER`), so a nested `wc-dev queue` or `wc-dev cargo` draws from it and can never deadlock on its ancestor. CPU tickets (`crates/wc-tickets`) are the one machine-wide compute budget: a broker on a named pipe hands them out by priority (`WC_TICKETS_PRIORITY`, 0 first; the orchestrator sets each job's from its card) and takes back a holder's tickets when it exits or is killed; the budget comes from `%LOCALAPPDATA%\wc-tickets\budget` (`idle N`, default every core but four; `playing N`, default 5, used while `Wow.exe`/`WowClassic.exe` runs), read live every half second, and no new ticket is granted while free RAM is under 4 GB, and `wc-tickets status` shows what is held. `wc-dev cargo <args>` (900 s crash timeout) and `wc-dev verify`'s Cargo steps run every compile through `wc-tickets` as `RUSTC_WRAPPER` (a lease per rustc, with a private jobserver holding exactly its tickets) and every test binary through it as Cargo's target runner (`RUST_TEST_THREADS` = its tickets); Cargo itself keeps its own private jobserver and never sees the tickets. Each Python or lint check of `wc-dev verify` runs on one ticket; Cargo suites hold none, their compiles and test binaries take their own. Behind the tickets, compiles reach `sccache` when it is on `PATH` (an explicit `RUSTC_WRAPPER` runs there instead; an empty one turns the cache off): `SCCACHE_DIR` defaults to `<drive>:\wc-sccache` on the first non-system drive among the common checkout, cwd and executable, `SCCACHE_BASEDIRS` lists every checkout (`git worktree list`) so each worktree reuses what any other compiled, one shared server per cache folder and set of checkouts is started outside every job (the port derives from both), and `SCCACHE_ALLOW_INCREMENTAL=1`: Cargo's incremental builds stay on, so crates.io dependencies come from the cache while the checkout's own crates rebuild incrementally (measured on wc-nav: an edit-and-rebuild 2.1 s against 5.7 s with incremental off; a fresh checkout's first build 10.4 s against 9.1 s); each worktree keeps its own `target/`. Ticket and jobserver variables never enter a cached verify result's key.
Builds and verification share an 8 GiB limit per invocation. Standalone Python tools still use `python -I tools/guard.py <script> [args]`
for isolation and package setup. Verification launches test interpreters directly in native jobs.
**No data we hold goes unread** (`wc-dev cargo test --manifest-path crates/wowsim-core/Cargo.toml --test checklist coverage:: -- --nocapture`, with `WC_COVERAGE_TABLE=1` for each shape, its count and its readers). Every field of Harvest's records, every field, part and form of the data
addons' records and every loot key form is read by some reader of the Compendium or Loot, or listed
with its reason in `tools/data_coverage_allow.txt` ("gap: Gn" until a page shows it, or "deliberate").
Run `wowsim workbench [--compare CHECKOUT] [--open]` from the checkout root to inspect live UI sessions.
**Performance profiling (diagnostic only, D008).** The WoWSim Rust latency tests check settling, the 16.67 ms frame budget and restore equivalence. The `addons` target checks reload metrics at 60 Hz, arrow routing and channel replay. Use `wowsim input-latency [--base COMMIT] [--profile] [--saves] [INPUT ...]` for on-demand before/after profiling.
**Deterministic orchestration (`wc-dev orch`).** State lives outside the repo in `S:\wc-orch\` (`queue.toml`, `decisions.toml`, `runtime.json`, `metrics.jsonl`, `feeds/`, `specs/`) and reusable worktree slots live in `S:\wc-pool\`. Use `wc-dev orch status [--json]` for 0-token status, `wc-dev orch report [--json]` for per-card phase timings and friction bottlenecks, `wc-dev orch pool init|clean|list` for worktree slots, `wc-dev orch run [--task ID | --loop]` for the 3-slot parallel `IMPLEMENT -> VERIFY -> FIX (max 2) -> REVIEW` loop (with conflict lanes and P0-first disjoint P1 backfill), `wc-dev orch merge-queue` for speculative batch merges onto the always-green base branch, `wc-dev orch serve [--port 7420]` for the passphrase-gated Kanban board, `wc-dev orch panel-push|panel-watch [--slot c2]` for the in-WoW Kanban panel, `wc-dev orch up|down` and `wc-dev orch startup install|remove|status` for the persistent logon supervisor (with 7-day idle reminder), `wc-dev orch guard-hook` for the `PreToolUse` hook, and `wc-dev orch install` for closed-game bundle installs.
