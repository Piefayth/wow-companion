# wc-orch

The orchestrator: cards in `S:\wc-orch\queue.toml` produce any non-empty combination of code changes (commits on the card's branch), player-facing files (in `$WC_ORCH_OUTPUTS`), and player-approved actions (`apply.ps1` + description) through one model: revisions, gates (votes) and effects. Delivery is derived from what each run produced — cards never declare deliverables up front. Its own workspace and binary, so rebuilding `wc-dev` never touches it.

## The model (read `crates/wc-orch/src/model.rs` and `crates/wc-orch/src/machine.rs` first)
- **A card's progress is its journal** (`journal/<id>.jsonl`), and its state is a pure fold over it (`TaskState::fold`). Nothing else records progress. The engine never writes `queue.toml`; only the player's commands do.
- **Delivery is derived from the revision (`Outcome::Revision`), never declared up front.** Every Work job produces one immutable revision identified by its job id, carrying session, summary, attachments, `head`, `ahead` (`git rev-list --count <base>..HEAD`), output files in `outputs/<id>/<job>/`, and if `$WC_ORCH_OUTPUTS\apply.ps1` + a plain-language closing description exist, an `ActionPlan`.
  - Commits (`ahead > 0`) → `checks`, `review` (when a reviewer is assigned), and `merge`.
  - Files in `$WC_ORCH_OUTPUTS` → shown on the board (no merge unless `ahead > 0`).
  - `apply.ps1` plan → always requires `player` OK, then runs `apply` (unapproved apply is unrepresentable).
  - A card's optional `player = true` flag ("Wait for my OK before finishing") adds `Gate::Player` to whatever the run produced.
  - Producing nothing (`ahead == 0`, no outputs, no plan) or an incomplete `apply.ps1` spends a try back to Work with feedback.
- **Gates (`Produced::gates`)** run in fixed cost order: `checks` → `review` → `player`.
- **Votes (`Outcome::Vote` and `Event::Approved`).** Check and Review return one vote shape naming the revision and the `(base, head)` pair they judged (`judged` is absent on check failures that judged no tree). A new revision starts with no votes by construction. The player's OK (`Event::Approved { revision }`) is ignored unless it names the current revision; revising is a `Granted` event with feedback.
- **Effects, in fixed order once every gate has passed:**
  1. **Merge** (if `ahead > 0`): batched merge onto `base_branch` (`Outcome::Merged { commit, after_merge }`; `MergeFailed` bisects or returns to Work). Fast-paths single-card merges whose Checks pass judged the current `(base, head)`. `after_merge` records at landing time whether `policy.after_merge` was non-empty so history never depends on later policy edits.
  2. **After-merge commands** (`policy.after_merge`, replacing `after_land`): a scheduled, journaled `AfterMerge` effect (`Outcome::AfterMerged`) run in the main checkout whenever `Merged` recorded `after_merge: true`, before Apply; failure goes to `Decide` rather than running Apply.
  3. **Apply** (if `plan` is present): runs the approved revision's `apply.ps1` from the main checkout at the landed commit (or base, if no commits), logged and journaled (`Outcome::Applied`). A failed or lost Apply goes straight to `Decide`, never back to the worker.
  Then the card reaches `Stage::Done { landed, applied }`.
- **Reopening `Done`.** `Granted` on `Done` requires non-empty feedback (checked and recorded atomically under `.lock`), and `Done` cards cannot be archived (preventing archive+restore from bypassing the reopen rule). Reopening clears the prior cycle's revisions so no prior votes or review heads leak, starts on a fresh `orch/<id>` from current base when it previously landed, and keeps the worker/reviewer sessions. `Done` cards accept image attachments so a reopen can include a repro screenshot. `depends_on` is satisfied while a dependency is `Done` (reopening a dependency makes not-yet-launched dependents wait again).
- **One try budget per grant** (`policy.tries`, default 6). Every move that hands a card back to an agent, and every non-Apply job that dies, costs one; `Released` merge batches cost nothing. `machine::tests` prove structural termination across every rule and produced combination.
- **One output channel (`outputs/<id>/<job>/`).** Every Work job gets a fresh dir in `$WC_ORCH_OUTPUTS`, seeded from the previous Work job's outputs and frozen when the job ends. `serve.rs` serves `/api/output/<id>/<job>/<path>` with `Content-Security-Policy: sandbox allow-scripts` on every response.
- **One scheduler function** (`schedule::plan`) returns both launches and waiting reasons, serializing `AfterMerge`, `Apply`, and `Merge` on the main checkout (prioritizing `AfterMerge` → `Apply` → `Merge` so after-merge commands always complete before any `Apply` runs at the landed commit).
- **The board never folds the journal.** `commands::status` / `commands::card` expose `produced`, `gates`, current cycle `revisions` (votes + effects), and `output_revisions`; `board.html` renders only that in user-first language.
- **Compute is not rationed here.** Every compile, test binary and check takes CPU tickets (`crates/wc-tickets`) while it runs.

## Running it
- `wc-orch up` runs the board, the runner, the in-game panel and the tunnel from a copy under `S:\wc-orch\bin`, so the build output is never locked. A new build hands over to a new copy; jobs are their own processes and keep going. `wc-orch down` stops the stack, not the jobs. `wc-orch up` fails loudly if the supervisor cannot leave the caller's job object: **agents must never run `wc-orch up` or host the stack in a shell** — report a stopped stack to Sean (he runs `wc-orch up` from a normal shell, or signing in runs the Run entry).
- Player commands: `wc-orch status | logs | approve <id> [--revision <rev>] | grant <id> [answer] | stop <id> | archive <id> | delete <id> | enqueue [--player] [--attach <file>...] [--depends-on <id>...] [--parked] | edit <id> [--title <t>] [--brief <b> | --brief-file <path>] | block <id> --on <blocker> | unblock <id> --on <blocker> | attach <id> <files...> | detach <id> <name> | priority | assign <id> | defaults | slots <n> | pause | resume | migrate`. The board (`serve.rs`) calls the same `commands` functions.
- The board page is `board.html`, read from the checkout on every request. `wc-orch serve --fixture <status.json>` serves it read-only for UI work, and `wc-orch shot` screenshots it.

## Cutover (one-shot journal migration)
`wc-orch pause` → wait until no job is running → `wc-orch down` → build release binary → `wc-orch migrate` (all-or-nothing rewrite of `journal/*.jsonl` and `policy.after_land` → `policy.after_merge`) → `wc-orch up` (from Sean's normal shell, never an agent shell) → `wc-orch resume`. A follow-up card deletes `migrate.rs` and `wc-orch migrate` once it has run.

## Tests
`wc-dev cargo test --release --locked --manifest-path crates/wc-orch/Cargo.toml`:
- `machine`: termination proof and invariants across all rule and produced combinations;
- `schedule`: worktree slot and main-checkout effect scheduling;
- `migrate`: all-or-nothing migration on real-shaped journals;
- `crates/wc-orch/tests/e2e.rs`: real runner, executors, git, reopen, combined outputs/code/action, apply & merge fast path;
- `crates/wc-orch/examples/stack_test.rs`: real processes, breakaway refusal inside a non-breakaway job, and the build hand-over (built with `wc-dev cargo build --release --locked --manifest-path crates/wc-orch/Cargo.toml --bin wc-orch --example stack_test` and run outside Cargo's no-breakaway job via `wc-dev verify` or `wc-dev queue -- crates/wc-orch/target/release/examples/stack_test.exe`);
- `serve`: the board's HTTP API, approve/grant validation, and CSP output sandbox.

`agent::tests::real_agy_answers_and_resumes` spends real quota and is opt-in (`-- --ignored`).
