# wc-orch

The orchestrator: cards in `S:\wc-orch\queue.toml` produce any non-empty combination of code changes (commits on the card's branch), player-facing files (in `$WC_ORCH_OUTPUTS`), and player-approved actions (`apply.ps1` + description) through one model: revisions, gates (votes) and effects. Delivery is derived from what each run produced — cards never declare deliverables up front. Its own workspace and binary, so rebuilding `wc-dev` never touches it.

## The model (read `crates/wc-orch/src/model.rs` and `crates/wc-orch/src/machine.rs` first)
- **A card's progress is its journal** (`journal/<id>.jsonl`), and its state is a pure fold over it (`TaskState::fold`). Nothing else records progress. `Store::locked` scopes a writer to one transaction. Only player commands and expiry remove queue entries. The runner reserves all launches from the current locked schedule, then spawns outside the lock.
- **Delivery is derived from the revision (`Outcome::Revision`), never declared up front.** Every Work job produces one immutable revision identified by its job id, carrying session, summary, attachments, the branch, resolved `base` and `head`, `ahead` (`git rev-list --count <base>..<head>`), reviewer and player requirements, an output manifest, and if `$WC_ORCH_OUTPUTS\apply.ps1` + a plain-language closing description exist, an `ActionPlan`.
  - Commits (`ahead > 0`) → `checks`, `review` (when a reviewer is assigned), and `merge`.
  - Files in `$WC_ORCH_OUTPUTS` → shown on the board (no merge unless `ahead > 0`).
  - `apply.ps1` plan → always requires `player` OK, then runs `apply` (unapproved apply is unrepresentable).
  - A card's optional `player = true` flag ("Wait for my OK before finishing") adds `Gate::Player` to whatever the run produced.
  - Producing nothing (`ahead == 0`, no outputs, no plan) or an incomplete `apply.ps1` spends a try back to Work with feedback.
- **Gates (`Produced::gates`)** run in fixed cost order `checks` → `review` → `player`. `assign` sets roles for future Work jobs. `update-review <id> <revision>` journals an explicit `ReviewChanged` to adopt the assignment while Checks or Review is pending and idle.
- **Votes (`Outcome::Vote` and `Event::Approved`).** Only Work creates branches. Check synchronizes a detached Work head with one resolved base, then uses that commit for check selection and any probe. Review checks out the passing head detached. Both return one vote shape naming the revision and the `(base, head)` pair they judged (`judged` is absent on check failures that judged no tree). A new revision starts with no votes by construction. The player's OK (`Event::Approved { revision }`) is ignored unless it names the current revision; revising is a `Granted` event with feedback.
- **Effects, in fixed order once every gate has passed:**
  1. **Merge** (if `ahead > 0`): batched merge onto `base_branch` (`Outcome::Merged { commit, contribution, after_merge }`; `MergeFailed` bisects or returns to Work). Each member merges the checked head and records its own `contribution` for the diff. Before Git advances, `landing.json` records the ordered member commits, ending with the full target, and the push and setup requirements. If the executor exits before completion, the runner checks whether base contains the target and finishes the landing or releases outstanding members. Until resolved, the batch and main checkout remain reserved. A branch change requires fresh Work. A single merge can reuse Checks only for the same base and tree. `after_merge` records at landing time whether `policy.after_merge` was non-empty so history never depends on later policy edits.
  2. **After-merge commands** (`policy.after_merge`) run in the main checkout before Apply when `Merged` recorded `after_merge: true`. The executor journals the `AfterMerge` result as `Outcome::AfterMerged`. Setup batches share a full landing commit. Setup and Apply require the base branch at the expected commit with a clean index and tracked files. A mismatch or failure goes to `Decide`.
  3. **Apply** (if `plan` is present): runs the verified publication from the main checkout at the batch tip (or the base tip resolved when Apply reserves the checkout for an action without commits), logged and journaled (`Outcome::Applied`). A failed or lost Apply goes straight to `Decide`, never back to the worker.
  Then the card reaches `Stage::Done { landed, applied }`.
- **Reopening `Done`.** `Granted` on `Done` requires non-empty feedback (checked and recorded atomically under `.lock`), and `Done` cards cannot be archived (preventing archive+restore from bypassing the reopen rule). Reopening clears the prior cycle's revisions so no prior votes or review heads leak, starts on a fresh `orch/<id>` from current base when it previously landed, and keeps the worker/reviewer sessions. `Done` cards accept image attachments so a reopen can include a repro screenshot. `depends_on` is satisfied while a dependency is `Done` (reopening a dependency makes not-yet-launched dependents wait again).
- **One try budget per grant** (`policy.tries`, default 6). Cards start parked. Enqueue records `Granted` unless parked, and each grant records its own budget. Retries spend a try unless a failed merge can shrink its batch or the job was released. Lost AfterMerge and Apply jobs go straight to `Decide`.
- **Termination requires external interference to end.** With fixed rules and no human input, the machine reaches `Done`, `Gate(Player)`, `BaseBroken` or `Decide` if jobs are scheduled and resolved and releases eventually cease. Other writers can keep moving base, repeating `Launched(Merge) → Released` without spending a try or shrinking the batch. There is no fixed bound on launches.
- **One output channel (`outputs/<id>/<job>/`).** Every Work job gets a fresh dir in `$WC_ORCH_OUTPUTS`, seeded from the previous publication. Work captures regular, non-hidden outputs into `outputs/<id>/.objects/` by SHA-256. The journal maps relative paths to digests. The board reads verified bytes and Apply restores them into a fresh temporary directory. Use `$PSScriptRoot` for companion files. `serve.rs` serves `/api/output/<id>/<job>/<path>` with `Content-Security-Policy: sandbox allow-scripts` on every response.
- **One scheduler function** (`schedule::plan`) returns both launches and waiting reasons, serializing `AfterMerge`, `Apply`, and `Merge` on the main checkout (prioritizing `AfterMerge` → `Apply` → `Merge` so after-merge commands always complete before any `Apply` runs at the landed commit).
- **The board never folds the journal.** `commands::status` / `commands::card` expose `produced`, `gates`, current cycle `revisions` (votes + effects), and `output_revisions`; `board.html` renders only that in user-first language.
- **Compute is not rationed here.** Every compile, test binary and check takes CPU tickets (`crates/wc-tickets`) while it runs.

## Running it
- `wc-orch up` runs the board, the runner, the in-game panel and the tunnel from a copy under `S:\wc-orch\bin`, so the build output is never locked. A new build hands over to a new copy; jobs are their own processes and keep going. `wc-orch down` stops the stack, not the jobs. `wc-orch up` fails loudly if the supervisor cannot leave the caller's job object: **agents must never run `wc-orch up` or host the stack in a shell** — report a stopped stack to Sean (he runs `wc-orch up` from a normal shell, or signing in runs the Run entry).
- Player commands: `wc-orch status | logs | approve <id> [--revision <rev>] | grant <id> [answer] | stop <id> | archive <id> | delete <id> | enqueue [--player] [--attach <file>...] [--depends-on <id>...] [--parked] | edit <id> [--title <t>] [--brief <b> | --brief-file <path>] | block <id> --on <blocker> | unblock <id> --on <blocker> | attach <id> <files...> | detach <id> <name> | priority | assign <id> | update-review <id> <revision> | defaults | slots <n> | pause | resume`. The board (`serve.rs`) calls the same `commands` functions.
- The board page is `board.html` and its only colors are `palette.css` (hue × role ladders; the sign-in page links it too), both read from the checkout on every request. `wc-orch serve --fixture <status.json>` serves it read-only for UI work, and `wc-orch shot` screenshots it.

## One-shot journal upgrade

The old supervisor preflights the new build with `status`. Until the journals are converted that probe fails, leaving the old executor in charge of the approved upgrade action.

The upgrade card's `$WC_ORCH_OUTPUTS\apply.ps1` builds `examples/migrate` with `wc-dev cargo build --release --locked --manifest-path crates/wc-orch/Cargo.toml --example migrate --target-dir <temporary-target>`, pauses scheduling and drains other jobs. The following steps run under the store lock.

1. `migrate <store> <staging> prepare <legacy-exe>` freezes the legacy fold's budget and requirements, recovers job and Git facts, captures the recorded output files into `.objects`, and compares the staged replay with legacy status. The action checks the new binary's `status` against the staged store.
2. After the legacy executor records its own Apply result, the action's `finish.ps1` calls `migrate <store> <staging> publish`. It verifies the only journal change was that result, saves the originals as `journal-before-revisions` and switches the journal directory. The helper checks live status, requests a fresh supervisor preflight, resumes scheduling after handover and deletes the temporary build and staging files.

The backup prevents a second conversion. Remove the example, its Cargo entry and this section after the live handover. The running engine reads only the new records.

## Tests
`wc-dev verify --suite orch` covers the following tests.
- `machine` checks progress, cost-free release and the gate and effect sequence across rule and output combinations.
- `schedule`: worktree slot and main-checkout effect scheduling;
- `crates/wc-orch/tests/e2e.rs`: real runner, executors, git, reopen, combined outputs/code/action, apply & merge fast path;
- `serve`: the board's HTTP API, approve/grant validation, and CSP output sandbox.

`wc-dev verify --suite orch_stack` builds and runs `crates/wc-orch/examples/stack_test.rs` outside Cargo's no-breakaway job to test breakaway refusal and build hand-over with real processes.

`wc-dev verify --suite orch -- real_agy_answers_and_resumes --ignored` spends real quota and is opt-in.
