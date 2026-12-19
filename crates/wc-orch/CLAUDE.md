# wc-orch

The orchestrator: cards in `S:\wc-orch\queue.toml` deliver any non-empty combination of code changes (`change`), player-facing files (`outputs`), and player-approved actions (`action`) through one model: deliverables, revisions, gates (votes) and effects. Its own workspace and binary, so rebuilding `wc-dev` never touches it.

## The model (read `crates/wc-orch/src/model.rs` and `crates/wc-orch/src/machine.rs` first)
- **A card's progress is its journal** (`journal/<id>.jsonl`), and its state is a pure fold over it (`TaskState::fold`). Nothing else records progress. The engine never writes `queue.toml`; only the player's commands do.
- **Deliverables (`change | outputs | action`, plus `player` OK flag).** Set per card (default from `policy.default_deliverables`: `{change}`, `player = false`). Empty sets are rejected, and `action` always requires `player = true` (unapproved apply is unrepresentable).
- **Gates come from deliverables through policy, not from the card.** `policy.gates` maps each deliverable to machine gates (`change → [checks, review]`, `outputs → []`, `action → []`; `review` is omitted when the card has no reviewer). `player` adds the player OK gate last. Fixed cost order: content (when Work ends) → checks → review → player.
- **Revisions (`Outcome::Revision`).** Every Work job produces one immutable revision identified by its job id, carrying session, summary, attachments, `head`, `ahead` (`git rev-list --count <base>..HEAD`), output files in `outputs/<id>/<job>/`, and for `action` an executable `apply.ps1` + the worker's plain-language closing message as the plan description. Content requirements (`ahead > 0` for `change`, output files for `outputs`, plan for `action`) are checked when Work ends; any miss spends a try back to Work with feedback.
- **Votes (`Outcome::Vote` and `Event::Approved`).** Check and Review return one vote shape naming the revision and the `(base, head)` pair they judged (`judged` is absent on check failures that judged no tree). A new revision starts with no votes by construction. The player's OK (`Event::Approved { revision }`) is ignored unless it names the current revision; revising is a `Granted` event with feedback.
- **Effects, in fixed order once every gate has passed:**
  1. **Merge** (if `change`): batched merge onto `base_branch` (`Outcome::Merged { commit, after_merge }`; `MergeFailed` bisects or returns to Work). Fast-paths single-card merges whose Checks pass judged the current `(base, head)`. `after_merge` records at landing time whether `policy.after_merge` was non-empty so history never depends on later policy edits.
  2. **After-merge commands** (`policy.after_merge`, replacing `after_land`): a scheduled, journaled `AfterMerge` effect (`Outcome::AfterMerged`) run in the main checkout whenever `Merged` recorded `after_merge: true`, before Apply; failure goes to `Decide` rather than running Apply.
  3. **Apply** (if `action`): runs the approved revision's `apply.ps1` from the main checkout at the landed commit (or base, if no `change`), logged and journaled (`Outcome::Applied`). A failed or lost Apply goes straight to `Decide`, never back to the worker.
  Then the card reaches `Stage::Done { landed, applied }`.
- **Reopening `Done`.** `Granted` on `Done` requires non-empty feedback (checked and recorded atomically under `.lock`), and `Done` cards cannot be archived (preventing archive+restore from bypassing the reopen rule). Reopening clears the prior cycle's revisions so no prior votes or review heads leak, starts on a fresh `orch/<id>` from current base when it previously landed, and keeps the worker/reviewer sessions. `Done` cards accept image attachments so a reopen can include a repro screenshot. `depends_on` is satisfied while a dependency is `Done` (reopening a dependency makes not-yet-launched dependents wait again).
- **One try budget per grant** (`policy.tries`, default 6). Every move that hands a card back to an agent, and every non-Apply job that dies, costs one; `Released` merge batches cost nothing. `machine::tests` prove structural termination across every deliverable combination.
- **One output channel (`outputs/<id>/<job>/`).** Every Work job gets a fresh dir in `$WC_ORCH_OUTPUTS`, seeded from the previous Work job's outputs and frozen when the job ends. `serve.rs` serves `/api/output/<id>/<job>/<path>` with `Content-Security-Policy: sandbox allow-scripts` on every response.
- **One scheduler function** (`schedule::plan`) returns both launches and waiting reasons, serializing `AfterMerge`, `Apply`, and `Merge` on the main checkout (prioritizing `AfterMerge` → `Apply` → `Merge` so after-merge commands always complete before any `Apply` runs at the landed commit).
- **The board never folds the journal.** `commands::status` / `commands::card` expose `gates`, current cycle `revisions` (votes + effects), and `output_revisions`; `board.html` renders only that in user-first language.
- **Compute is not rationed here.** Every compile, test binary and check takes CPU tickets (`crates/wc-tickets`) while it runs.

## Running it
- `wc-orch up` runs the board, the runner, the in-game panel and the tunnel from a copy under `S:\wc-orch\bin`, so the build output is never locked. A new build hands over to a new copy; jobs are their own processes and keep going. `wc-orch down` stops the stack, not the jobs. `wc-orch up` fails loudly if the supervisor cannot leave the caller's job object: **agents must never run `wc-orch up` or host the stack in a shell** — report a stopped stack to Sean (he runs `wc-orch up` from a normal shell, or signing in runs the Run entry).
- Player commands: `wc-orch status | logs | approve <id> [--revision <rev>] | grant <id> [answer] | stop <id> | archive <id> | delete <id> | enqueue [--deliverable change|outputs|action]... [--player] [--attach <file>...] [--depends-on <id>...] [--parked] | block <id> --on <blocker> | unblock <id> --on <blocker> | attach <id> <files...> | detach <id> <name> | priority | assign <id> | defaults | slots <n> | pause | resume | migrate`. The board (`serve.rs`) calls the same `commands` functions.
- The board page is `board.html`, read from the checkout on every request. `wc-orch serve --fixture <status.json>` serves it read-only for UI work, and `wc-orch shot` screenshots it.

## Cutover (one-shot journal migration)
`wc-orch pause` → wait until no job is running → `wc-orch down` → build release binary → `wc-orch migrate` (all-or-nothing rewrite of `journal/*.jsonl` and `policy.after_land` → `policy.after_merge`) → `wc-orch up` (from Sean's normal shell, never an agent shell) → `wc-orch resume`. A follow-up card deletes `migrate.rs` and `wc-orch migrate` once it has run.

## Tests
`wc-dev cargo test --release --locked --manifest-path crates/wc-orch/Cargo.toml`:
- `machine`: termination proof and invariants across all deliverable combinations;
- `schedule`: worktree slot and main-checkout effect scheduling;
- `migrate`: all-or-nothing migration on real-shaped journals;
- `crates/wc-orch/tests/e2e.rs`: real runner, executors, git, reopen, combined deliverables, apply & merge fast path;
- `crates/wc-orch/examples/stack_test.rs`: real processes, breakaway refusal inside a non-breakaway job, and the build hand-over (built with `wc-dev cargo build --release --locked --manifest-path crates/wc-orch/Cargo.toml --bin wc-orch --example stack_test` and run outside Cargo's no-breakaway job via `wc-dev verify` or `wc-dev queue -- crates/wc-orch/target/release/examples/stack_test.exe`);
- `serve`: the board's HTTP API, approve/grant validation, and CSP output sandbox.

`agent::tests::real_agy_answers_and_resumes` spends real quota and is opt-in (`-- --ignored`).
