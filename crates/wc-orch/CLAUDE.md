# wc-orch

The orchestrator: cards in `S:\wc-orch\queue.toml` either land on the base branch (`deliver = "base"`, default) through agent runs, checks, reviews and batched merges, or deliver files directly to the player (`deliver = "player"`). Its own workspace and binary, so rebuilding `wc-dev` never touches it.

## The model (read `crates/wc-orch/src/machine.rs` first)
- **A card's progress is its journal** (`journal/<id>.jsonl`), and its state is a pure fold over it (`TaskState::fold`). Nothing else records progress. The engine never writes `queue.toml`; only the player's commands do.
- **One try budget per grant** (`policy.tries`, default 6). Every move that hands a card back to an agent (worker or reviewer), and every job that dies, costs one; a merge killed because the player stopped another card of its batch (`Released`) does not. When a move needs a try and none is left, the card goes to `decide` for the player. `machine::tests` prove that every other move strictly advances the card, so nothing spins. Never add a counter or a retry path beside this.
- **A result names its job.** `Finished`/`Lost` for any job but the running one change nothing.
- **The worker keeps its session.** Check failures, conflicts with base, review fixes, merge failures and player-card revisions (`Granted` on `Delivered`) go back into the same Codex/Claude/agy session (`agent.rs`).
- **One output channel (`outputs/<id>/<job>/`).** Every Work job gets a fresh dir in `$WC_ORCH_OUTPUTS`, seeded with a copy of the card's previous Work job's outputs and frozen when the job ends (`Outcome::Worked` records the filenames). Code cards may leave evidence there; `deliver = "player"` cards reach terminal `Stage::Delivered` (holding no slot) when non-empty or spend a try when empty. `serve.rs` serves `/api/output/<id>/<job>/<path>` with `Content-Security-Policy: sandbox allow-scripts` on every response.
- **One scheduler function** (`schedule::plan`) returns both the launches and why every other card waits.
- **The player's rules live in CLAUDE.md**, which every worker and reviewer reads. The engine keeps no rule file of its own. An answer to one card is a `Granted` event on that card; it binds that card's worker and reviewer (`TaskState::answers`).
- **Compute is not rationed here.** Every compile, test binary and check takes CPU tickets (`crates/wc-tickets`) while it runs. The scheduler only owns worktree slots and the one merge at a time. Each job asks for tickets at its card's priority.

## Running it
- `wc-orch up` runs the board, the runner, the in-game panel and the tunnel from a copy under `S:\wc-orch\bin`, so the build output is never locked. A new build hands over to a new copy; jobs are their own processes and keep going. `wc-orch down` stops the stack, not the jobs.
- Player commands: `wc-orch status | logs | grant <id> [answer] | stop <id> | archive <id> | delete <id> | enqueue [--deliver base|player] [--attach <file>...] [--depends-on <id>...] [--parked] | block <id> --on <blocker> | unblock <id> --on <blocker> | attach <id> <files...> | detach <id> <name> | priority | assign <id> | defaults | slots <n> | pause | resume`. The board (`serve.rs`) calls the same `commands` functions.
- The board page is `board.html`, read from the checkout on every request. `wc-orch serve --fixture <status.json>` serves it read-only for UI work, and `wc-orch shot` screenshots it.

## Tests
`wc-dev cargo test --manifest-path crates/wc-orch/Cargo.toml`:
- `machine`: the termination proof;
- `schedule`: the scheduling rules;
- `crates/wc-orch/tests/e2e.rs`: the real runner, executors and git with scripted agents;
- `crates/wc-orch/tests/stack.rs`: real processes and the build hand-over;
- `serve`: the board's HTTP.

`agent::tests::real_agy_answers_and_resumes` spends real quota and is opt-in (`-- --ignored`).
