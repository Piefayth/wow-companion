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
Here `wc-dev` means `./crates/wc-dev/target/bin/wc-dev.exe`. Run `wc-dev lint` for all lint checks. Individual commands are `wc-dev luacheck [file]`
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
`wc-dev plant <fault.patch or folder>... -- wc-dev verify --suite <name> -- <test filter>`
proves a test catches faults. On a checkout overlay (`target/plant/`) the test must pass without a fault, then fail with each
patch applied in turn, printing every `Expect: <text>` note of the patch. It reuses the
checkout's built artifacts no patch touches, hashes the checkout before and after, and exits 0
only when every patch was caught. For the standing plants in `tools/plants/compendium_characterization/`,
use `wc-dev verify --suite checklist -- characterization::` for `lua/` and
`wc-dev verify --suite compendium_int -- rust_compendium_characterization` for `rust/`.
Passing paths to `lint` adds impact to the full check. Derived data in `target/wc-dev` is keyed by
the executable and input contents, including when the verifier runs with `--strict`.
**`wc-dev verify all --strict`** runs the full CI and release gate.
Choose `common`, `compendium`, `agent`, `nav`, `market`, `bags`, `errands`, `motion`, `mcp` or `--changed` for focused checks.
Add `--plan` to inspect coverage. Every area includes the Lua and dependency checks and CPU workspace
tests, plus the wc-dev tests for the runner, impact and shipping. Full verification adds setup. Without `--strict`, successful checks with complete,
unchanged recorded inputs can be reused from the shared verify cache (local fallback `target/verify/`). `--no-cache` disables reuse and publication.
Checks run as CPU tickets allow (`wc-tickets status`). `wc-dev verify --suite agent` runs only the agent suite and its prerequisites.
`wc-dev verify --help` lists the suite names from `crates/wc-dev/src/suites.rs`. Use `engine`, `lua` and `checklist_growth` for their respective simulator test binaries.
Use `wc-dev verify --suite agent -- panel::` to run matching tests without reading or publishing suite records.
Use `wc-dev verify --suite workspace_agent -- channel::`
for a companion filter and `wc-dev verify --suite dev_unit -- verify::` for the runner.
The wc-nav integration modules share one `nav` test binary. Use `wc-dev verify --suite nav_core -- walk::`
for one module. Other filters are `approach::`, `fieldlap::`, `itineraries::`, `navigation::`, `passages::`,
`service::`, `terrain::` and `walkmaps::`. The `navigation` suite selects only `navigation::`.
`nav_core` includes library tests. `wc-dev verify --suite nav_travel -- travel::` runs the flight test
from the same binary. Its external inputs keep it outside the pass cache.
Whole-suite pass keys include declared environment inputs, Cargo build, profile and target settings, compiler and rustdoc flags, the command, compiler version and suite input contents. WoWSim uses per-test evidence for changed verification. Explicit simulator suites always run.
`wc-dev lint` checks agent guidance, repository paths, entry headers, plant patches, pack rules and test ticket imports. Every nonempty `--changed` plan includes lint, even for documentation alone.
For Arrow HUD replay, set `WC_FIELDLAP_POSES` to an archived poses CSV and run
`wc-dev verify --suite addons -- arrow::navigation::display --nocapture`.

**Simulator test records.** `wc-dev verify --changed` looks up the base tree's test inventory under `target/verify/trees` in the checkout `WOW_COMPANION_CHECKOUT` names, else in the main checkout. orch's driver publishes one there for each tree whose checks pass. Keep it local. Without a matching inventory it runs every simulator target. With one it selects exact test names. Each record includes the harness and simulator child's reads, probes, directory listings and executed Lua prototypes. Missing evidence runs the test. Changing compiler inputs invalidates the affected target. A Lua edit compares both compiled chunks including line information, matching children within their parent. A test skipped across several edits keeps its original source tree and prototype numbers. Data and raw text reads compare content hashes.
A run builds the simulator's pack of game data once. If it cannot (after a game update, say), every test that needs it fails at once and `verify` says why in one line. orch then repeats one of those tests on base for all of them.
Read fixtures through `wowsim_core::record`. Use `record::Fixture` for shared lazy inputs, `record::companion()` for the companion executable and `wc_tickets::parallel::worker` on manually spawned worker threads. VM snapshots carry boot inputs across restores.

**Addon line and behaviour coverage is on demand only.**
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

**Protect the player's game.** `wc-dev queue [--cwd DIR] -- program args` runs a command below normal
priority with a 4 GiB process limit and prints job statistics as JSON on stderr. It runs on one of the machine's CPU tickets
(waiting for one if none is free; defaults to the caller's working directory), and its descendants share that ticket (`WC_TICKETS_JOBSERVER`), so a nested `wc-dev queue` or `wc-dev cargo` draws from it and can never deadlock on its ancestor. CPU tickets (`crates/wc-tickets`) are the one machine-wide compute budget: each is a lock on `%LOCALAPPDATA%\wc-tickets\pool`, which Windows takes back when its holder exits or is killed, so no process serves the others and none depends on another's job. They are granted by priority (`WC_TICKETS_PRIORITY`, 0 first), then arrival; the budget comes from `%LOCALAPPDATA%\wc-tickets\budget` (`idle N`, default every core but four; `playing N`, default 5, used while `Wow.exe`/`WowClassic.exe` runs), read live every half second, and no new ticket is granted while free RAM is under 4 GB, and `wc-tickets status` shows what is held. **Time limits belong to tickets:** whatever holds tickets (a queued job, a lint check, each compile and test binary) is stopped with everything it started once it has held them for 900 s counted from their grant (`WC_TICKETS_HOLD_SECS`; exit 124 and a `wc-tickets: stopped after holding its tickets for` line). Waiting for tickets never counts, and what holds none (Cargo itself, `wc-dev verify` and `plant` around their suites) has no limit. `wc-dev cargo <args>` and `wc-dev verify`'s Cargo steps run every compile through `wc-tickets` as `RUSTC_WRAPPER` (a lease per rustc, with a private jobserver holding exactly its tickets) and every binary Cargo runs (tests, doctests, programs) through it as Cargo's target runner, `wc-tickets tests`: the binary starts on one ticket, which a test binary hands back when its first test starts; from then on each running test holds one ticket and each extra `wc_tickets::par_*` thread one more, taken as tickets free up and returned as they finish (`WC_TICKETS_TESTS_MAX` caps one binary's total). Every test root imports the ticket attribute, directly through `wc_tickets` or through `wowsim_harness` for simulator tests (checked by `wc-dev lint`), and Rayon stays on one thread (`RAYON_NUM_THREADS=1`) because it cannot follow tickets; Cargo itself keeps its own private jobserver and never sees the tickets. Each Python or lint check of `wc-dev verify` runs on one ticket; Cargo suites hold none, their compiles and test binaries take their own. Behind the tickets, compiles reach `sccache` when it is on `PATH` (an explicit `RUSTC_WRAPPER` runs there instead; an empty one turns the cache off): `SCCACHE_DIR` defaults to `<drive>:\wc-sccache` on the first non-system drive among the common checkout, cwd and executable, `SCCACHE_BASEDIRS` lists every checkout (`git worktree list`) so each worktree reuses what any other compiled, each outermost `wc-dev` runs its own server on a port Windows assigns, inside its own job and for as long as it lives, so builds share only the cache folder and none depends on another's process (one shared server failed the others: measured 2026-12-23 with sccache 0.21, ending the job that had started it failed another job's `wc-dev cargo build` within 0.4 s in 3 of 3 runs, os error 10054), and `SCCACHE_ALLOW_INCREMENTAL=1`: Cargo's incremental builds stay on, so crates.io dependencies come from the cache while the checkout's own crates rebuild incrementally (measured on wc-nav: an edit-and-rebuild 2.1 s against 5.7 s with incremental off; a fresh checkout's first build 10.4 s against 9.1 s); each worktree keeps its own `target/`.
Builds and verification share an 8 GiB limit per invocation. Standalone Python tools still use `python -I tools/guard.py <script> [args]`
for isolation and package setup. Verification launches test interpreters directly in native jobs.
**No data we hold goes unread** (`wc-dev verify --suite checklist -- coverage:: --nocapture`, with `WC_COVERAGE_TABLE=1` for each shape, its count and its readers). Every field of Harvest's records, every field, part and form of the data
addons' records and every loot key form is read by some reader of the Compendium or Loot, or listed
with its reason in `tools/data_coverage_allow.txt` ("gap: Gn" until a page shows it, or "deliberate").
Run `wowsim workbench [--compare CHECKOUT] [--open]` from the checkout root to inspect live UI sessions.
**Performance profiling (diagnostic only).** The WoWSim Rust latency tests check settling, the 16.67 ms frame budget and restore equivalence. The `addons` target checks reload metrics at 60 Hz, arrow routing and channel replay. Use `wowsim input-latency [--base COMMIT] [--profile] [--saves] [INPUT ...]` for on-demand before/after profiling.
**Guard hooks.** `wc-dev guard-hook` is the Claude Code `PreToolUse` hook (sleep/poll loops, tests outside `wc-dev verify`, bare Cargo, destructive `player/` deletes). In the main checkout, `bootstrap.ps1` runs `wc-dev install-hooks` to install Git's shared `reference-transaction` hook. Only orch may update base. The ref and exact old and new commits must match the landing command's `GIT_REFLOG_ACTION`.

**Landings on Windows.** Set `WOW_COMPANION_CHECKOUT` in the orch worker's environment to the absolute path of the checkout the player's companion runs from. Keep the shared base branch checked out there. The driver builds `wc-dev` from the clean landed commit. Its `land` command checks for local commits and edits in the way before fetching the commit locally, installing the new hook and fast-forwarding the player's branch. The driver runs `crates/wc-dev/bootstrap.ps1` there even on a retry at the same commit.

If any path under `addon/`, or any input of the companion, changed since the last completed landing steps, orch then runs `wc-dev install` in the player's checkout. This builds the player companion, installs the addons and asks the running companion and watcher to move to the new build (`wow-companion restart`), while the game can stay open. The companion's inputs are what Cargo recorded beside the player's build (`target/companion/wow-companion.d`), plus the manifests, lockfile and configuration that Cargo leaves out of it (`.orch/shared/cargo_inputs.rs`). If that record is missing or unreadable, any change installs. A missed or failed run is covered by the next landing.
