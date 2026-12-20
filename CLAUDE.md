# WoW Companion

Voice and agent control for World of Warcraft: Forever, played on a controller.
This file is the lean root briefing for developers (in-game agents never load it). Detailed subsystem truth lives in directory-scoped `CLAUDE.md` files and each part's entry-file header; the ownership map and hard boundaries are in `docs/architecture.md`.

## Global non-negotiables

- **Public repo / privacy:** `main` and `probe-windows-findings` push to origin. Releases are tags with `docs/releases/v<version>.md` committed first. Nothing private is ever tracked: `player/` lives outside the program folder inside the unified update-safe data home (`wow_companion_settings::dir()`, `%LOCALAPPDATA%\wow-companion` by default or off `C:` via `wow-companion data-home` / `WOW_COMPANION_DATA`) as its own git repo (checked by `wc-dev lint`). Worktrees read it read-only.
- **No private-server code or data:** Nothing from TrinityCore, CMaNGOS/MaNGOS, VMaNGOS, AnoCore, AzerothCore, or Polestar databases (checked by `wc-dev lint`). Sole accepted stopgap: GPL-3.0 `Compendium_Baseline` (QuestieDB-Forever tables, shown as unverified Tier 3 only, pared out as Harvest grows).
- **Never play for the player / never touch the WoW window:** Casting, targeting, moving, spending, and sending are the player's press. API first (`lua` step / export); screenshots (`take_screenshot`) only to read what our own code draws unless explicitly asked.
- **A replacement removes what it replaces in the same change:** Delete old paths, bindings, settings, fallbacks, and stale notes.
- **`packaging/shipped.ps1` defines what ships** (`packaging/package.ps1` writes its list, `packaging/index.ps1`, into each release as `SHIPPING.md`).

## Architecture and performance

- **Zero-cost nested black boxes (`wc-dev seams`, `tools/seams_known.txt`):** Strict bottom-up `.toc`/module DAG; never share mutable state bags across files or add cycles (`wc-dev lint` fails on `NEW`/`GONE`). Keep Lua 5.1 hot paths zero-cost (direct local upvalues, plain parameters).
- **Standalone tab boundaries:** `Compendium` and `Counter` must never hard-depend on `WowCompanion_Agent` or `WowCompanion_Link`. Personal automations live in `player/tools/`, never hardcoded into shipped Rust.
- **One-way Rust / Python boundary (no new Python scripts):** Rust owns runtime engines, linters/harnesses/hooks (`crates/wc-dev`), orchestration (`crates/wc-orch`), CPU tickets (`crates/wc-tickets`), nav pipeline (`crates/wc-nav`), and simulator (`crates/wowsim-core`). Never add new throwaway `.py` scripts; continue porting remaining Python tools into Rust crates and deleting the Python originals.
- **Strict Lua 5.1 coroutine discipline:** Never `coroutine.yield()` across C-call/metamethod boundaries (`pcall`, `xpcall`, `WC.Perf.Wrap`, `table.sort`, `string.gsub`, `__index`/`__newindex`); failed background jobs must settle into error state.
- **Defend timeliness while WoW is open:** Always build and test through `wc-dev` (`wc-dev cargo`, `wc-dev queue`, `wc-dev verify`, `wc-dev coverage`) — never invoke bare build commands or sleep/poll loops inside an agent turn.

## Commands (from checkout root)

- `wc-dev` = `./crates/wc-dev/target/bin/wc-dev.exe` (rebuild via `./crates/wc-dev/bootstrap.ps1`).
- **Lint & seams:** `wc-dev lint`
- **Focused checks:** `wc-dev verify --changed` or `wc-dev verify <area>`
- **Full check:** `wc-dev verify all --strict`
- **Tests:** `wc-dev verify --suite <name> [-- <test filter>]` (`wc-dev verify --help` lists names). WoWSim selects individual tests from orch’s base records. Filtered runs are uncached.
- **Builds:** `wc-dev cargo build` · Player companion build: `wc-dev companion` (`target/companion/wow-companion.exe`)
- **Fault planting:** `wc-dev plant <patch>... -- wc-dev verify --suite <name> -- <test filter>`
- **Orchestration:** `wc-orch status | grant | stop | enqueue | priority | pause | resume | down` (`crates/wc-orch`, state in `S:\wc-orch\`; **never run `wc-orch up` or host the stack from an agent shell** — if the stack is stopped, report it to Sean so he can run `wc-orch up` from a normal shell or sign in again); CPU tickets: `wc-tickets status`; bundle install: `wc-dev install`
- **Python tools:** `python -I tools/guard.py tools/<script>.py`

## Where the rest lives (read on demand)

- **Ownership map & hard boundaries:** `docs/architecture.md`
- **Lua addons, UI lists, game rules:** `addon/CLAUDE.md`, `docs/ui-style.md`, `docs/game-code-rules.md`
- **Companion daemon, channel, panels, MCP & agent design:** `src/CLAUDE.md`
- **Runner, coverage, queue, latency profiler details:** `crates/wc-dev/CLAUDE.md`
- **Roadmap, player terms, history:** `docs/PLAN.md`, `player/profile.md` (wins over docs), `docs/history.md`, `docs/parked-headers.md`
