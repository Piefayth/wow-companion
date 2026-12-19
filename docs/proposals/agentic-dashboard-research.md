# Agentic Orchestration Dashboards: Industry Research & Design Proposal for `wc-orch`

Surveyed 2026-12-18 from public documentation, repositories, and product writeups (no third-party orchestrators were installed or benchmarked locally). Source tags in `[brackets]` are listed in the final section.

**Labels.** **H** = a heuristic, requires explicit player approval before adoption. **Not H** = deterministic data, git/journal truth, explicit user controls, or layout. **Fit** = Direct, Adapt, or Skip for `wc-orch`.

---

## The Core Diagnosis

`wc-orch` already has a cleaner **execution engine** than most commercial and open-source agent orchestrators: an event-sourced per-card journal with a proven-terminating state machine (`crates/wc-orch/src/machine.rs`), reusable git worktree slots, machine-wide CPU ticket rationing (`crates/wc-tickets`), resumable multi-CLI sessions (`codex`, `claude`, `agy`), a bisecting batch merge queue, and a zero-build web UI fronted by Cloudflare Tunnel (`crates/wc-orch/src/serve.rs`, `crates/wc-orch/board.html`).

Where `wc-orch` falls short is its **human surface**. The UI and API are still shaped like a **CI status monitor for auto-landing code commits** ("is it running, did checks pass, did it land?"), whereas leading agentic dashboards in 2025–2026 have converged on a fundamentally different role: **a human-in-the-loop deliverable review, annotation, and triage workbench**.

### Case Study: What Happens to This Very Report Right Now

Tracing this exact card (`research-other-uis-for-agentic-dashboards`) through `crates/wc-orch/` exposes seven structural walls in one pass:

1. **No deliverable presentation.** When the worker finishes and commits a markdown report, `exec.rs:133` clips only its closing chat message to 2,000 characters (`Outcome::Worked.summary`). The actual committed report file is never surfaced on the card.
2. **No human review gate before landing.** `machine.rs` has one happy path: `Work → Check → [AI Review] → Ready → Merge → Landed`. Research reports, architectural proposals, and risky changes auto-merge and drop into the `Landed` column as a collapsed single-line row.
3. **Landed cards go blind.** On landing, `exec.rs:251` deletes the card's branch (`git branch -d`). `commands.rs:313` (`branch_now`) checks `refs/heads/<branch>` and returns an empty `BranchNow` once the branch is gone—so opening a landed card shows zero commits, zero diffstat, and zero files.
4. **The Markdown renderer mangles reports.** `board.html:267` (`md()`) only parses headings, flat lists, paragraphs, inline code, and bold. Tables, fenced code blocks, links, blockquotes, nested lists, horizontal rules, and images—the core building blocks of research reports and specs—render as broken plain text.
5. **No diff or file viewer, and unreachable logs.** `serve.rs` has no endpoint for diffs, committed files, or job logs. Check failures store a raw Windows path (`S:\wc-orch\logs\<job>.log`) that is completely unreadable from a phone over Cloudflare Tunnel.
6. **No inline commenting or anchored feedback.** The only response surface in `board.html:853` is a single blank textarea + `Grant` button on cards in `You`. You cannot highlight a claim in a report or a line in a diff to attach targeted feedback.
7. **No promotion from findings or review backlog to new cards.** `TaskState.backlog` already collects out-of-scope items from reviewer verdicts (`machine.rs:297,302`), and `board.html:1049` renders them as inert bullet text in `Brief`. Neither a backlog item nor a highlighted section of a report can be turned into a new card without manual copy-paste into the minimal `addBar`.

None of these are isolated UI bugs. They are all symptoms of one missing architectural layer: **`wc-orch` tracks jobs and stages, but does not model *deliverables*, *anchored feedback*, or *card-to-card triage*.**

---

## The 12 Best Industry Ideas for `wc-orch`

1. **First-class Deliverable & Artifact Viewer (before AND after landing).** Automatically surface added/modified Markdown docs, screenshots, and the full unified diff as primary tabs on the card, reading from `base...branch` while open and from the landed merge commit (`commit^1..commit`) after the branch is deleted. **Not H.** *Google Antigravity `[antigravity-artifacts]`, Devin `[devin-ui]`, Cursor Cloud Agents `[cursor-agents]`, Buildkite Annotations `[buildkite-annotate]`.*

2. **Google Docs–style Inline Commenting on Reports and Diffs.** Select any text passage in a rendered report or click any line/hunk in a diff to attach a comment. Pending comments accumulate in a visible batch chip and submit together as one structured revision request (`Granted` with `path:line` + `> quote`) straight into the worker's existing resumable session. **Not H.** *Google Antigravity `[antigravity-walkthrough]`, Vibe Kanban `[vibe-kanban]`, Conductor `[conductor]`, OpenAI Codex `[openai-codex]`, Reviewable `[reviewable]`.*

3. **One-Click "Create Card from Selection / Comment / Backlog."** Highlight any passage in a report, pick any inline comment, or click a `Promote →` button on any reviewer `TaskState.backlog` item to open a pre-filled card composer carrying the quote, file reference (`design_ref`), and provenance (`from_card`, optional `depends_on`). **Not H.** *Linear `[linear-issues]`, GitHub `[github-ref-issue]`.*

4. **Explicit Human-Approval Gate (`land = "ask"`).** Give cards an explicit landing mode (`auto` vs `ask`). When `land = "ask"` (e.g., research reports, design proposals, high-risk refactors), passing checks and optional AI review puts the card in `You` in a reviewable state (`Stage::Approve`) with its branch intact and explicit actions: **Approve & Land**, **Request Revisions** (with inline comments), **Spawn Follow-up Cards**, or **Park/Archive**. Preserves the single try budget and the exact termination proof in `machine::tests`. **Not H** (explicit per-card setting; auto-guessing which cards need review would be **H** and should be avoided). *Vibe Kanban `[vibe-kanban]`, Jules `[jules]`, Kandev `[runpane-kandev]`.*

5. **Live-Updating, Multi-Tab Card Workspace (Replacing the Static 720px Modal).** Upgrade the card sheet from a one-shot `<dialog>` (`board.html:1023`) to a wide split/tabbed workspace (`Deliverable` · `Diff` · `Timeline & Logs` · `Brief & Spec` · `Settings`) that stays subscribed to SSE updates while open, never clobbering scroll position, open folds, or in-progress comments. **Not H.** *GitHub Mission Control `[github-hq]`, OpenHands `[openhands]`, Cursor Cloud Agents `[cursor-agents]`.*

6. **HTTP Job Log Viewer with Collapsible Step Groups & Error Jump Links.** Serve `logs/<job>.log` over HTTP (`GET /api/log/<job>`) with structured step markers (`$ wc-dev lint`, `$ wc-dev verify ...`), collapsible passing groups, auto-expanded failures, and jump-to-first-error links—making every failure inspectable from a phone over Cloudflare Tunnel. **Not H.** *Buildkite `[buildkite-logs]`, GitHub Mission Control `[github-hq]`.*

7. **Full GitHub-Flavored Markdown + Syntax-Highlighted Diff Rendering.** Replace `board.html`'s 25-line `md()` with full GFM (tables, fenced code blocks with copy button, blockquotes, links, nested lists, inline images/screenshots, heading anchor IDs) and a clean unified/split diff view with file tree and per-file reviewed checkboxes. **Not H.** *Antigravity `[antigravity-artifacts]`, Open Canvas `[open-canvas]`, Vibe Kanban `[vibe-kanban]`, Reviewable `[reviewable]`.*

8. **Durable Usage Telemetry (`turns`, `tokens`, `model`) in the Journal.** Currently `SlotLive` counts turns and tokens live (`exec.rs:172`), then deletes `slots/<slot>.json` when the job ends (`exec.rs:81`), losing the numbers forever except as scraped feed strings. Persisting `{turns, tokens, model}` on `Outcome` enables exact per-card and fleet-wide token/duration breakdowns with zero heuristics. **Not H.** *Langfuse `[langfuse]`, Temporal `[temporal-langfuse]`.*

9. **Non-Destructive Mid-Flight Steering (Queued Notes for Next Turn).** Today a running card offers only hard-kill `Stop`. Adding a lightweight "Note for next turn" / "Steer" input that records an un-read player note into the card's `answers` (or injects into CLIs that support live turn steering) lets the human correct drift without throwing away in-flight work. **Not H.** *GitHub Mission Control `[github-hq]`, Cursor Cloud Agents `[cursor-agents]`, Linear `[linear-aig]`.*

10. **Rich Card Composer & In-Place Card Editing.** Extend card creation and editing (for non-landed cards) beyond `(title, priority, notes)` to support `spec` markdown editing, `land` mode (`auto`/`ask`), `depends_on` picker, `lane`, `worker`/`model`/`reviewer`, `design_ref`, `deletes`, and `proof`—all backed by `commands.rs` so CLI and board stay identical. **Not H.** *Linear `[linear-issues]`, Conductor `[conductor]`, Vibe Kanban `[vibe-kanban]`.*

11. **Fleet Swimlane, Dependency Graph & Merge-Queue Visibility.** In `Summary` (or a `Fleet` view), show a slot timeline/swimlane of active worktrees + the merge queue (including batch size and bisection state from `TaskState.batch_limit`) and an interactive dependency chain view so blocked work and bottlenecks are visible in one glance. **Not H.** *Temporal `[temporal-langfuse]`, Graphite `[graphite]`, Dagster/Buildkite patterns.*

12. **Attention Inbox, Mobile Push Notifications & Keyboard-First Navigation.** `wc-orch` already runs behind Cloudflare Tunnel for mobile use; add optional Web Push / browser notifications (or webhook) when a card enters `You` (`decide`, `base_broken`, or `approve`), plus desktop search/filter (`/`), priority/agent/lane filters, keyboard navigation (`j`/`k`/`Enter`/`c`/`Esc`), and deep-linkable URLs (`#card/<id>/deliverable`, `#card/<id>/diff`). **Not H.** *Antigravity Manager Inbox `[antigravity-manager]`, Linear `[linear-aig]`, Cursor Mobile `[cursor-agents]`.*

---

## 1. Industry Landscape: What Reference Projects Actually Do

Fourteen leading agent orchestration tools, review workbenches, and observability control planes were surveyed across three categories:

| Project | Category | Primary Layout | Deliverable / Artifact View | Inline Commenting | Spawn Issue / Card | Human Gate & Steering | Fit for `wc-orch` |
|---|---|---|---|---|---|---|---|
| **Google Antigravity** `[antigravity-artifacts]` | Multi-agent IDE & Manager | Manager Inbox + side-panel Artifacts | Plans, Walkthroughs, Reports, Diffs, Screenshots, Recordings | Highlight text/line → Comment (`c`) → batched chip to agent | N/A (conversation-centric) | Blocking plans vs non-blocking walkthroughs | **Direct** (gold standard for reports & inline comments) |
| **Vibe Kanban** `[vibe-kanban]` | Open-source worktree Kanban | 4-col Kanban + Workspace/Review drawer | Syntax-highlighted diffs, live app preview | Click diff lines → bundle multi-file feedback → send to agent | Board creation, PR links | Dedicated `In Review` column before merge | **Direct** (closest structural peer to `wc-orch`) |
| **Conductor** `[conductor]` | Desktop multi-worktree manager | Parallel workspaces sidebar + native Review panel | File diff review + terminal + chat | Line-level diff comments sent back to local agent | Linear/GitHub drag-in + 1-click PR | Local review loop before push/PR | **Direct** (diff comment loop & worktree ergonomics) |
| **OpenAI Codex (App/Web)** `[openai-codex]` | Multi-agent command center | Project threads + Worktrees + Review pane | Multi-file diff panel + chunk staging | Inline chunk comments mid-flight | Thread/task creation + PRs | Mid-flight steering + IDE handoff | **Direct** (review pane + chunk comments) |
| **GitHub Agent HQ / Mission Control** `[github-hq]` | Cloud coding agent dashboard | Multi-repo list + tabbed session (`Overview`, `Files changed`, `Session logs`) | Live diff tab, commit trailers (`Agent-Logs-Url`), PR | PR line comments + live session steering | GitHub "Reference in new issue" from any comment | Real-time steering input mid-run; local handoff | **Direct** (tabbed session layout + steering) |
| **Cursor Cloud Agents** `[cursor-agents]` | Async cloud agent dashboard + mobile | Parallel task list + live status + mobile app | Diffs, logs, screenshots/videos of verification | Follow-up directives in thread | Slack/Linear/GitHub triggers | Inject steering instructions while running | **Adapt** (mobile triage + verification proof) |
| **Claude Code (Web/Desktop)** `[claude-code]` | Parallel agent desktop/web UI | Multi-session panes + diff view + Remote Control | Side-by-side diffs, persistent artifacts, subagent traces | Diff review + interactive follow-ups | N/A | Checkpoints/rollback + mobile Remote Control | **Adapt** (checkpoints & remote supervision) |
| **Google Jules** `[jules]` | Async cloud coding agent | Task list + Plan → Diff → PR flow | Plan checklist, diff viewer, audio changelog | Critique box on diff | GitHub issue trigger | Explicit Plan Approval gate (optional auto-timeout **H**) | **Adapt** (explicit gate; skip auto-timeout **H**) |
| **Devin (Cognition)** `[devin-ui]` | Autonomous agent workspace | Split pane (Planner / Editor / Shell / Browser) + Replay | PRs, reports, screenshots, test proofs | Interactive chat & planner edits | Slack/Linear integration | Interactive planner + scrubbable Session Replay | **Adapt** (receipt artifacts; skip live browser pane) |
| **OpenHands (AllHands)** `[openhands]` | Open-source event-sourced agent UI | Tabbed Canvas (Chat / Workspace / Terminal / Browser) | Workspace file browser + exported JSON trajectories | Conversation turns | Issue triggers | Immutable typed Event Stream (internal vs LLM events) | **Direct** (architecture closely parallels `wc-orch`'s journal) |
| **Linear (for Agents)** `[linear-aig]` | Issue tracker & agent control plane | Keyboard-first Triage/Inbox + embedded Agent Sessions | Plans, thoughts, external links inside issue | Highlight text or comment → **Create issue from selection** | Native 1-click sub-issue / issue from highlight or comment | Typed `AgentSessionStatus` (`active`, `awaitingInput`, `stale`, `complete`) | **Direct** (gold standard for triage & selection-to-issue) |
| **OpenAI Symphony** `[symphony]` | Issue-driven agent daemon | Issue tracker as control plane | "Proof-of-work" bundles (CI, walkthroughs, PRs) | Via issue tracker | Issue tracker native | Continuous autonomous loop driven by issue state | **Adapt** (proof-of-work receipts) |
| **Superset / Crystal / Emdash / Pane** `[superset]` `[crystal]` `[emdash]` | Local ADE / worktree multiplexers | Multi-pane PTY terminals + Monaco diffs + Kanban (Crystal) | Monaco side-by-side diffs, markdown/diagram editors (Crystal) | Per-file accept/reject | Session Kanban (Crystal) | Live PTY takeover + 1-click IDE open | **Skip PTY core; Adapt** per-file review & multi-doc preview |
| **Buildkite / Graphite / Reviewable / Langfuse** `[buildkite-logs]` `[graphite]` `[reviewable]` `[langfuse]` | CI logs, code review & observability | Collapsible log groups, stacked merge queues, trace waterfalls | Markdown Build Annotations, line-disposition tracking, token/cost spans | Batched review comments with resolved/outdated tracking | GitHub comment-to-issue | Stack-aware bisecting merge queue visibility | **Direct** (logs, annotations, telemetry, merge queue UI) |

---

## 2. Deep Dive by Problem Area

### 2.1 Presenting Deliverables & Artifacts (Solving the "Report Problem")

Every leading agent UI has learned the same lesson: **chat logs are a terrible reading surface for substantial outputs.** Whether an agent writes a 400-line research report, refactors six Rust modules, or captures UI screenshots, users do not want to read a 2,000-character clipped summary buried inside a timeline.

How leading tools solve this:
- **Artifacts as first-class objects (`Antigravity`, `Devin`, `Claude Code`, `Buildkite`).** Antigravity separates ephemeral agent chatter from durable **Artifacts** (implementation plans, walkthroughs, reports, screenshots) rendered in a dedicated reading surface with full Markdown, tables, code blocks, and embedded media `[antigravity-artifacts]`. Buildkite's `buildkite-agent annotate` promotes test tables, lint summaries, and reports to the top of a build page so engineers never dig through raw logs `[buildkite-annotate]`.
- **Tabbed "Deliverable + Diff + Logs" layout (`GitHub Mission Control`, `OpenHands`, `Vibe Kanban`).** Opening a task immediately presents clean top-level tabs—typically **Overview / Deliverable**, **Files Changed (Diff)**, and **Session Logs**—rather than stacking everything vertically inside a narrow modal `[github-hq]` `[openhands]`.
- **Proof-of-work receipts (`OpenAI Symphony`, `Cursor Cloud Agents`).** Completed runs automatically attach verification receipts: exact commands run, pass/fail breakdown per check step, and visual captures where applicable `[symphony]` `[cursor-agents]`.

**Why `wc-orch` fails here today:**
- `crates/wc-orch/src/exec.rs:133` stores only `clip(report.last_message.trim(), 2000)` in `Outcome::Worked.summary`.
- `crates/wc-orch/src/commands.rs:313-329` (`branch_now`) checks only `refs/heads/{branch}` and only returns commit subjects + `git diff --stat`. Once `exec.rs:251` lands and deletes the branch, `branch_now` returns empty!
- `crates/wc-orch/board.html:267-293` (`md()`) drops tables, fenced code blocks, links, blockquotes, nested lists, and images.

**The clean `wc-orch` adaptation (zero-config, git-native):**
- Derive the card's git range deterministically in `commands.rs`:
  - While open (branch exists): `base...refs/heads/<branch>`.
  - Once landed (`Stage::Landed { commit }`): `<commit>^1..<commit>` (since `exec.rs:224` always lands with `git merge --no-ff`, the merge commit's first-parent diff is the exact changeset forever—even after the branch is deleted!).
- Automatically classify changed files into **Deliverables** (any added/modified `.md` file under `docs/` or matching `task.design_ref`, plus any added `.png`/`.webp` screenshots) and **Code Diff** (all changed files). No custom agent protocol required—if an agent writes `docs/proposals/foo.md` or commits a screenshot, the board immediately renders it as the card's primary **Deliverable** tab!
- Optionally allow a worker to point at a specific artifact or write an explicit card summary file if needed, without inventing a second storage system.

### 2.2 Inline Commenting, Review Batches & Spawning New Cards

The single highest-leverage UX pattern observed across the entire industry is **anchored feedback + frictionless promotion to new work**:

1. **Inline Artifact & Diff Commenting (`Antigravity`, `Vibe Kanban`, `Conductor`, `Codex`, `Reviewable`):**
   - In **Antigravity**, highlighting any text or section in a rendered report/walkthrough pops a `Comment` action (`c`). Comments collect into a visible pending batch chip above the reply box; clicking send dispatches all anchored comments together so the agent revises those exact passages `[antigravity-walkthrough]`.
   - In **Vibe Kanban**, **Conductor**, and **OpenAI Codex**, clicking any line or hunk in the file diff attaches an inline comment. You review all files in one pass, accumulate 3–5 surgical comments, and send them as a single bundled prompt back into the worker's live session `[vibe-kanban]` `[conductor]` `[openai-codex]`.
   - In **Reviewable**, every comment thread has an explicit disposition (`open` / `resolved`), and files carry a "reviewed at this commit" checkmark so re-reviewing after a fix pass only shows what changed since your last look `[reviewable]`.

2. **Selection / Comment → New Card (`Linear`, `GitHub`):**
   - In **Linear**, highlighting *any* text inside a document or issue pops a floating toolbar with **Create issue from selection**, and every comment's `...` menu has **Create new issue**—automatically carrying the quote and back-link `[linear-issues]`.
   - In **GitHub**, any issue or PR review comment has **Reference in new issue**, opening a pre-filled issue form linked to the source `[github-ref-issue]`.

**Why this fits `wc-orch` like a glove:**
- `wc-orch` ALREADY resumes the exact worker session (`TaskState::resumable` in `machine.rs:332`) and ALREADY passes binding player answers via `Event::Granted { answer }` (`prompts.rs:7-16`).
- `wc-orch` ALREADY collects reviewer `backlog: Vec<String>` items in `TaskState.backlog` (`machine.rs:155,297,302`), currently rendered as dead text (`board.html:1049`).
- A single lightweight annotation model (`annotations/<id>.jsonl`, player-owned just like `queue.toml`) unifies **both** user needs in the prompt:
  - **Commenting on a report or diff:** Highlight text in the rendered Markdown deliverable (or tap a diff line) → floating action bar offers two buttons: **Comment** and **New card**.
  - **Bundled revision (`Send N comments to worker`):** Formats all open annotations on the card into one crisp Markdown block (`File: docs/proposals/foo.md (lines 42–48)` + `> quoted passage` + your comment) and submits it through the existing `commands::grant()` / revise action, marking those annotations `sent`.
  - **Spawning a new card (`Create card from this`):** Available on any text selection, any saved comment, and every `TaskState.backlog` bullet! Opens a slide-over card composer pre-populated with:
    - Suggested title (editable)
    - Notes containing the quoted excerpt + source link (`From card <id>, <path>:<lines>`)
    - `design_ref` set to the report/file path
    - Optional `depends_on` (pre-selectable to the parent card if the parent hasn't landed yet)
    - Priority, `land` mode (`auto`/`ask`), and agent/model roles.
  - Once created, the annotation (or backlog item) records `spawned_card: "<new-id>"` and displays a clickable link chip right inline in the report/backlog!

### 2.3 Human-in-the-Loop Lifecycle & Mid-Flight Steering

Look closely at the lifecycle mismatch in `wc-orch`:
- **Code bugfix card:** You usually want full autonomy (`Work → Check → [AI Review] → Auto-Land`).
- **Research report, architecture proposal, or risky migration card:** You want the worker to finish, pass lint/tests, and then **hand the deliverable to you BEFORE landing** (or let you review, comment, iterate, and approve).
- **Mid-flight course correction:** While an agent is on turn 8 of 20, you see in the live feed that it's going down the wrong alley. Today your only lever is `Stop` (`commands.rs:58`), which `taskkill /T /F`s the entire process tree and parks the card.

How leading tools handle this:
- **Explicit human review stage (`Vibe Kanban`, `Jules`, `Antigravity`, `Kandev`):** Cards move to `In Review` / `Plan Approval` instead of auto-merging. Only the human's approve click merges/lands; clicking request-changes returns the card to the agent with comments `[vibe-kanban]` `[jules]` `[antigravity-walkthrough]`.
- **Real-time / queued steering (`GitHub Mission Control`, `Cursor Cloud Agents`, `Linear`):** Users can type a steering note while the agent is active. When the underlying CLI supports live mid-turn injection it consumes it after the current tool call; otherwise it queues cleanly for the next turn without killing the active run `[github-hq]` `[cursor-agents]` `[linear-aig]`.
- **Typed human-attention reasons (`Linear AgentSessionStatus`):** Linear distinguishes `active`, `awaitingInput`, `complete`, `error`, and `stale` so the UI knows *why* a session needs attention rather than lumping every pause into one generic red box `[linear-aig]`.

**How to adapt this WITHOUT weakening `wc-orch`'s termination proof:**
- Add one explicit field to `Task` (and `Policy.new_cards` defaults): `land: LandMode` (`Auto` default, or `Ask`).
- In `machine.rs`, add `Stage::Approve` (or `Stage::ReviewReady` — a human-resting state just like `Stage::Decide` and `Stage::Parked`, where `rank()` returns `None` and `holds_slot()` is `false` so the worktree slot is immediately freed for other cards!).
  - When checks pass (and AI review approves, if configured): if `rules.land == LandMode::Auto` → `Stage::Ready`; if `LandMode::Ask` → `Stage::Approve`.
  - In `Stage::Approve`, the card sits in the `You` column (with a calm blue/teal "Ready for your review" tone, visually distinct from red failure alerts!).
  - Player actions in `Stage::Approve`:
    - **Approve & Land** (`Event::Approved` or `Event::Granted { approve: true }`): transitions straight to `Stage::Ready` without spending a try!
    - **Request Changes** (`Event::Granted { answer: Some(...) }`): resets try budget and transitions to `Stage::Work` with the player's (or bundled inline comments') feedback, resuming the exact same worker session!
    - **Archive / Park / Delete**: same as today.
  - **Termination proof check:** Every machine move still strictly decreases `rank` or terminates in `{Landed, Decide, BaseBroken, Approve, Parked, Archived}`. Zero new counters, zero parallel retry paths!
- For **mid-flight steering**: add a non-destructive `Event::Steer { note }` (or allow appending to `TaskState::answers` while running without changing stage). If the worker finishes its current turn cleanly and fails checks or hits review—or if the player checks "re-run worker with this note"—the note is already in `answers` and delivered on the next resumed turn. Even better, for `agy` (which already uses `--input-format stream-json`, `agent.rs:101`) and `claude` (`stream-json`), stdin can stay open to support true mid-run steering later if desired, without changing the journal contract.

### 2.4 Real-Time Workspace, Streaming Logs & Receipt Surfaces

Looking at `crates/wc-orch/src/serve.rs` and `crates/wc-orch/board.html`, there are four concrete latency/usability walls:

1. **The card detail modal never live-updates.** `openCard(id)` (`board.html:1023`) fetches `/api/card/<id>` once and renders static HTML. While an agent or check job is actively running, watching progress inside the sheet requires closing and reopening the dialog repeatedly.
2. **Whole-board SSE serialization every second.** `serve.rs:253-279` calls `commands::status()` (which re-reads `queue.toml`, every card's journal, every card's feed tail, every slot file, and queries `wc-tickets`) every 1 second per connected browser tab, serializes the entire JSON, and pushes the full payload whenever any single field changes.
3. **Dead log paths & coarse check progress.** `exec.rs:341-351` only emits feed lines matching `["ok ", "same ", "FAIL ", "blocked "]`. Everything else—compiler errors, lint reasons, `data::tests` output, merge conflicts—goes into `S:\wc-orch\logs\<job>.log` (referenced as a raw path in `Outcome::Failed.log`), which `serve.rs` does not serve.
4. **Card face vs Sheet information density.** The sheet is a 720px single column mixing status, standings, history, brief, spec, and settings vertically (`board.html:151`). On desktop, reading a wide report or code diff in a 688px modal wastes 60% of the screen.

**How industry tools handle this (`GitHub Mission Control`, `Buildkite`, `OpenHands`, `AG-UI`):**
- **Structured event stream + live detail view:** OpenHands and AG-UI stream typed events (`phase`, `tool`, `check`, `thought`, `artifact`, `usage`) straight into the open workspace `[openhands]` `[ag-ui]`. In `wc-orch`, adding `GET /api/card/<id>/events` (or sending card revision stamps on `/api/events` and patching the open sheet's live section) keeps the open card live with sub-second responsiveness.
- **Serve logs over HTTP with step grouping (`Buildkite`):** `GET /api/log/<job>` serves `logs/<job>.log`, parsed on the fly into collapsible `$ <command>` sections (auto-expanding the failing command, with a "Jump to error" button and raw download/copy). Since `exec.rs:312` already writes `\n$ {shown}` before every command, structured step folding works retroactively on *all existing logs* with zero format migration!
- **Responsive wide workspace:** Keep the crisp phone full-screen layout on `@media (max-width: 680px)`, and expand the card sheet on desktop to a wide drawer (`min(1160px, 95vw)`, `height: 92vh`) with a sticky header + tab strip (`Deliverable` | `Diff (N files)` | `Timeline & Logs` | `Brief & Spec` | `Settings`) and optional side-by-side comments rail on wide screens.

### 2.5 Observability, Cost/Token Telemetry, Dependencies & Fleet Ergonomics

Once you run 4+ parallel agents across `codex`, `claude`, and `agy` with different models, single-card status is not enough—you need **fleet-level visibility**:

- **Durable usage accounting (`Langfuse`, `LangSmith`, `Temporal`):**
  - Right now `crates/wc-orch/src/agent.rs:35-42` already collects `turns` and `tokens` in `agent::Report`, and `exec.rs:172` tracks `live.model`—but `exec.rs:133` throws them away before writing `Outcome::Worked` / `Approved` / `MustFix` / `AgentFailed`!
  - Adding `#[serde(default)]` fields (`turns: u32`, `tokens: u64`, `model: Option<String>`, `worker: Option<String>`) to agent `Outcome` variants is backwards-compatible with existing JSONL journals and immediately unlocks:
    - Exact per-card total tokens, turns, and wall-clock time split by `work` / `check` / `review` / `merge`.
    - Exact model & agent comparison across landed cards ("how many tries / tokens / minutes did `agy` vs `claude` vs `codex` take?").
    - Session cost/burn awareness on the `Summary` sheet.
- **Dependency DAG & Slot Swimlane (`Temporal`, `Graphite`, `Buildkite`):**
  - Today `board.html` only shows flat `Needs` / `Unblocks` rows inside one card's Brief. There is no board-wide view of which P0/P1 chain is blocking 5 downstream cards, or how the merge queue is batching/bisecting (`TaskState.batch_limit`).
  - A compact **Slot & Merge Timeline** (horizontal swimlane bars built purely from `Event::Launched` / `Finished` timestamps in journals) in `Summary` shows concurrency utilization, merge-queue waits, and bounce cycles at a glance with zero extra backend state.
- **Search, Filters, Keyboard Shortcuts & Push Notifications (`Linear`, `Antigravity`, `Cursor Mobile`):**
  - Search bar + filter chips on the board header (filter by text, priority, agent, lane, or "Has unread deliverable").
  - Desktop shortcuts: `c` (compose card), `/` (search), `j`/`k` (select card), `Enter` (open), `1`–`4` (switch sheet tabs), `Esc` (close).
  - Optional browser/Web Push notification (or configurable webhook command in `policy`) when any card transitions into `You` (`decide`, `base_broken`, or `approve`)—huge win for asynchronous phone supervision over Cloudflare Tunnel.

### 2.6 What About the In-Game Panel (`crates/wc-orch/src/panel.rs`)?

Per `docs/proposals/agent-panel.md`, in-game panels are strictly local, read-only surfaces with zero talk-back to external orchestrators. That boundary is right and should stay:
- **Keep in-game (`panel.rs`):** Compact KPI summary (`State`, `In Flight`, `Waiting on You`, `Queued`, `Landed`, `CPU`), the top cards needing attention (distinguishing `Needs review` vs `Failed / Decide` vs `Base broken`), and recently landed titles.
- **Do NOT put in-game:** Report reading, diff review, inline commenting, or card authoring. Those belong exclusively on the web board (desktop & phone).
- One small high-value improvement for `panel.rs`: surface `Ready for review` (`Stage::Approve`) distinctly from failure `Decide` items in the `Waiting on You` table so you immediately know while playing whether an agent finished a report for you to read vs hit a failure.

---

## 3. Concrete Gap Audit of `wc-orch` Today

| Area | Current State in `crates/wc-orch/` | Why the Current Structure Causes It | Clean Structural Fix |
|---|---|---|---|
| **Report / deliverable reading** | `exec.rs:133` clips closing text to 2,000 chars; `board.html:267` strips tables/code blocks/links/images; files not served | No git-object file/diff API; UI only reads `Outcome.summary` | Add `GET /api/card/:id/diff` & `/file?path=…`; auto-surface changed docs/images as `Deliverable` tab with full GFM renderer |
| **Landed card inspection** | `commands.rs:313` (`branch_now`) returns empty once `exec.rs:251` deletes the merged branch | `branch_now` only queries `refs/heads/<branch>` | Fall back to `<landed_commit>^1..<landed_commit>` from `Stage::Landed { commit }` |
| **Human review before land** | `machine.rs` auto-transitions `Check/Review → Ready → Merge → Landed` | No `land = "ask"` mode or `Stage::Approve` resting state | Add `land: Auto \| Ask` on `Task` + `Stage::Approve` (human-resting, frees slot, preserves termination proof) |
| **Commenting on reports/diffs** | Single blank textarea + `Grant` (`board.html:853`) | No anchored annotation primitive | Add player-owned `annotations/<id>.jsonl` with highlight/line anchoring + bundled `Send N comments` → `Granted` |
| **Spawning follow-up cards** | `TaskState.backlog` rendered as dead bullets (`board.html:1049`); `addBar` takes only priority/title/notes (`board.html:215`) | `commands::enqueue` only accepts `(title, priority, notes)` and UI has no promotion trigger | Extend `enqueue` (`design_ref`, `depends_on`, `lane`, `land`, `roles`, `from_card`) + 1-click `New card` from selections, comments, and backlog items |
| **Check / merge failure logs** | Raw Windows path `S:\wc-orch\logs\<job>.log` in `Outcome::Failed.log` (`exec.rs:193`), unreachable remotely | `serve.rs` has no log route | Add `GET /api/log/:job` with `$ <cmd>` collapsible step parsing and jump-to-failure UI |
| **Live card updates** | `openCard()` is a one-shot `fetch()` (`board.html:1023`); `/api/events` re-reads & sends full status JSON every 1s (`serve.rs:253`) | No per-card stream or incremental card revision updates | Add per-card SSE `/api/card/:id/events` (or revision-triggered partial patch) while preserving scroll/drafts |
| **Card editing** | Cannot edit title, notes, spec, `depends_on`, or `lane` after enqueue | No `commands::edit` / `POST /api/edit/:id` | Add `commands::edit` + CLI `wc-orch edit` + inline edit in `Brief & Spec` tab |
| **Token & cost visibility** | `turns`, `tokens`, `model` live only in ephemeral `slots/<slot>.json`, deleted on job end (`exec.rs:81`) | Not persisted in `Outcome` events in `journal/<id>.jsonl` | Add optional `turns`, `tokens`, `model`, `worker` fields to agent `Outcome` variants |
| **Mid-flight steering** | Only `Stop` (hard-kill `taskkill /T /F`, `commands.rs:58`) | No non-destructive note event while running | Allow queuing a binding player note while running (delivered on next worker turn without killing the active job) |
| **Remote attention alerts** | Must manually check browser tab | No push/webhook notification on `You` transitions | Optional Web Push (PWA) or configurable `on_you` hook when a card enters `Decide`, `BaseBroken`, or `Approve` |

---

## 4. Proposed Architecture for `wc-orch` vNext

Derived from first principles to preserve **every existing invariant** of `wc-orch`:
- **Pure journal fold + proven termination** (`machine.rs` + `machine::tests`)
- **Single-writer files on disk** (no external DB)
- **CLI = Board parity** (every board action calls `commands.rs`)
- **Zero-build frontend** served directly by `serve.rs` (no Node/Webpack/React toolchain; clean modular ES modules or single self-contained `board.html` + optional vendored micro-assets served from `crates/wc-orch/ui/` if splitting improves clarity)

### 4.1 Backend Additions (Minimal & Acyclic)

1. **Git Range Resolution (one helper in `git.rs` / `commands.rs`):**
   - `card_range(repo, base, task, state) -> Option<(String, String)>`:
     - If `refs/heads/<branch>` exists: `(base, branch)` using three-dot merge-base semantics.
     - Else if `Stage::Landed { commit }`: `("<commit>^1", "<commit>")`.
     - Else: `None`.
   - New read-only endpoints in `serve.rs` (with fixture fallbacks where appropriate):
     - `GET /api/card/:id/diff` → structured list of changed files (`path`, `status`, `additions`, `deletions`, `is_doc`, `is_image`, unified patch hunks).
     - `GET /api/card/:id/file?path=<relpath>` → serves file bytes at the card's HEAD / landed commit via `git show <rev>:<path>` (zero worktree dependency, path-validated against traversal, works for `.md`, code, and `.png`/`.webp` screenshots!).
     - `GET /api/log/:job` → serves `logs/<job>.log` (plain text or `?format=steps` split on `\n$ ` into collapsible step blocks).

2. **Anchored Annotations (`store.rs` + `commands.rs`):**
   - One player-owned append/rewrite store per card: `annotations/<id>.jsonl` (or `annotations/<id>.json`).
   - Schema:
     ```json
     {
       "id": "a1",
       "ts": 1766100000,
       "source": "file | diff | summary | backlog",
       "path": "docs/proposals/agentic-dashboard-research.md",
       "line_start": 42,
       "line_end": 46,
       "quote": "selected passage...",
       "body": "Expand on how this affects mobile layout",
       "status": "open | sent | spawned | resolved",
       "spawned_card": null
     }
     ```
   - Two board/CLI actions:
     - `POST /api/card/:id/annotate` (add/edit/resolve/delete annotation).
     - `POST /api/grant/:id` extended to optionally accept `annotation_ids: [...]` (formats them cleanly into the `Granted.answer` string and marks them `sent`).
     - `POST /api/enqueue` extended to accept `{ title, priority, notes, spec, land, depends_on, lane, design_ref, deletes, proof, roles, from_card, annotation_id }` (marks `annotation_id` as `spawned` with the new card ID).

3. **Human Approval Gate (`model.rs` + `machine.rs` + `commands.rs`):**
   - `Task.land: LandMode` (`Auto` default, `Ask` for reports/proposals/human-gated cards).
   - `Stage::Approve` in `machine.rs`: entered after `Passed` (or `Approved` when a reviewer is configured) if `rules.land == LandMode::Ask`. Frees the worktree slot (`holds_slot() == false`), appears in `Column::You` with a calm "Review" badge, and supports:
     - `Event::ApproveLand` (moves `Approve → Ready`, spends 0 tries).
     - `Event::Granted { answer }` (moves `Approve → Work` with fresh tries and the player's feedback/inline comments).
   - `machine::tests::every_machine_move_terminates_or_strictly_decreases` stays 100% intact.

4. **Durable Usage Telemetry (`machine.rs` + `exec.rs`):**
   - Add `#[serde(default)]` `usage: Option<Usage>` (`{ worker, model, turns, tokens }`) to `Outcome::Worked`, `AgentFailed`, `Approved`, `MustFix`, `NoVerdict`.
   - `commands::status` aggregates total `tokens` and `turns` per card and across the fleet from journals—deleting the gap where usage vanished when `SlotLive` was cleared.

5. **Card Editing & Mid-Flight Notes (`commands.rs` + `serve.rs`):**
   - `POST /api/edit/:id` / `wc-orch edit <id>` for non-landed cards (`title`, `notes`, `spec`, `land`, `depends_on`, `lane`, `design_ref`, `deletes`, `proof`).
   - `POST /api/note/:id` / `Event::PlayerNote { text }` to queue a binding answer even while a card is currently running (read on its next turn without killing the active run).

### 4.2 Frontend Design (Phone-First + Desktop-Wide)

- **Wide Workspace Drawer (Desktop) / Full-Screen Sheet (Phone):**
  - Header: Priority pill, Card ID, Title, State pill, Primary CTA right in the header (**Approve & Land** when in `Approve`, **Grant** when in `Decide`, **Stop** when running, **+ Follow-up card** always one tap away).
  - Sticky Tab Bar:
    1. **Deliverable** (default open when the card adds/modifies docs or screenshots; shows a doc switcher if multiple, full GFM rendering with tables/code/Mermaid-or-ASCII/images, and text-selection floating bar: `Comment` | `New card`).
    2. **Changes (N)** (unified diff with file sidebar, `+`/`-` stats, per-file `Reviewed` check, click-line-to-comment or spawn card; works on landed cards via merge commit!).
    3. **Timeline & Logs** (live-updating SSE feed + compact rounds strip + inline clickable job logs opening the collapsible `$ <cmd>` viewer).
    4. **Brief & Spec** (editable spec/notes for non-landed cards, `Done means`, binding answers, dependency links, and reviewer `Backlog` list where every bullet has a one-click **`+ Card`** button).
    5. **Settings** (priority, `land` mode `Auto`/`Ask`, worker/model/reviewer roles, lane, branch, durable token/turn/time breakdown, danger zone).
  - **Pending Comments Bar (Antigravity / Vibe Kanban pattern):** Whenever a card has ≥ 1 open inline annotation, a sticky bottom bar shows `3 pending comments · [Send to worker] · [Clear]`. Clicking **Send to worker** works whether the card is in `Approve`, `Decide`, `Parked`, or even `Landed` (on a landed card, the bar offers `Spawn follow-up card from 3 comments` instead of reopening a merged commit!).
- **Board Header Upgrades:**
  - Compact search/filter bar (instant client-side filter by text, priority, agent, lane).
  - Keyboard navigation (`/` search, `c` add card, `j`/`k` move, `Enter` open, `Esc` close).
  - `Summary` gains a **Slot & Merge Timeline** (swimlane of recent runs) and **Usage Totals** (tokens/runs by agent & model).

### 4.3 Clean Vertical Delivery Order

Each slice is self-contained, immediately usable, and deletes the weaker code it replaces:

1. **Slice 1 — Deliverable, Diff & Log Reading (Works Before & After Land):**
   - Git range helper (`branch` OR `landed_commit^1..landed_commit`) + `/api/card/:id/diff`, `/api/card/:id/file`, `/api/log/:job`.
   - Replace `board.html`'s minimal `md()` with a full GFM renderer + unified diff viewer + tabbed wide workspace.
   - *Immediate payoff:* This report—and every past and future landed card—becomes cleanly readable with tables, code blocks, diffs, and remote check logs on both desktop and phone.
2. **Slice 2 — Inline Commenting, Selection-to-Card & Backlog Promotion:**
   - `annotations/<id>.jsonl` + `/api/card/:id/annotate` + extended `enqueue` & `edit`.
   - Floating `Comment` / `New card` toolbar on report text selections and diff lines + sticky pending-comments batch bar + `+ Card` buttons on every `TaskState.backlog` item.
   - *Immediate payoff:* Comment directly on report sections or code lines, batch-send revisions to the worker, or spin any finding/backlog bullet into a tracked card in two clicks.
3. **Slice 3 — Human Approval Gate (`land = "ask"`), Live Card Stream & Non-Destructive Steering:**
   - `LandMode::{Auto, Ask}` + `Stage::Approve` + `Event::ApproveLand` (verified by `machine::tests`).
   - Live SSE updates inside the open card workspace + non-destructive queued notes (`Event::PlayerNote`) for running cards + `panel.rs` `Needs review` distinction.
   - *Immediate payoff:* Research reports and proposals pause cleanly in `You` for review & iteration before merging.
4. **Slice 4 — Durable Telemetry, Fleet Swimlane & Mobile Push/Shortcuts:**
   - Persist `Usage { worker, model, turns, tokens }` on `Outcome` events.
   - Board search/filter, keyboard shortcuts, `Summary` slot swimlane & agent/model stats, and optional Web Push / webhook notifications when a card hits `You`.

---

## 5. What Not to Copy (Anti-Patterns Observed)

- **Heavy JS build pipelines (React/Vite/Next.js) or external databases.** `wc-orch`'s instant-reload single-checkout UI served directly from Rust with flat files + git is a massive iteration-speed advantage. Clean vanilla ES modules (or single-file `board.html`) + zero-dependency Rust keep build times near zero.
- **Interactive PTY terminal grids as the primary UX (`Superset`, `Pane`, `Herdr`).** Raw xterm.js panes are great for local desktop multiplexing, but hostile on phones and noisy compared to structured JSON streams + rendered deliverables. Keep structured events + HTTP log viewer as the primary surface.
- **Sandboxed iframe Generative UI / MCP Apps (`MCP Apps`, `A2UI`).** High complexity and security/layout overhead for very little gain here; 95% of software and research orchestration deliverables are Markdown reports, diffs, screenshots, and check logs.
- **Heuristic auto-approve timeouts (`Jules`'s 5-minute auto-proceed) or heuristic card ranking.** Violates explicit human control (`H`); keep `land = "auto"` vs `land = "ask"` explicit.
- **Adding talk-back buttons to the in-game WoW panel (`panel.rs`).** Keep `panel.rs` strictly read-only status/alerts, matching `docs/proposals/agent-panel.md`.

---

## 6. Limits & Sources

**Limits of this survey:** All external systems were evaluated via public documentation, official engineering posts, and public repositories as of December 2026; none were installed, timed, or exercised locally. Internal `wc-orch` claims were verified directly against the current source tree (`crates/wc-orch/src/{machine,commands,serve,exec,store,agent,panel,prompts,model,runner,schedule}.rs` and `crates/wc-orch/board.html`).

### Sources

- `[vibe-kanban]` BloopAI Vibe Kanban (Kanban orchestration, worktrees, diff review, inline comments): https://github.com/BloopAI/vibe-kanban · https://vibekanban.com
- `[conductor]` Conductor (parallel Claude/Codex worktrees, native inline diff review, Linear/GitHub handoff): https://conductor.build
- `[openai-codex]` OpenAI Codex App & Web (parallel threads, managed git worktrees, diff review & chunk comments): https://openai.com/codex/
- `[antigravity-artifacts]` Google Antigravity Artifacts (plans, walkthroughs, diffs, visual proofs): https://antigravity.google
- `[antigravity-walkthrough]` Google Antigravity Inline Artifact Comments & Walkthrough review loop: https://antigravity.google
- `[antigravity-manager]` Google Antigravity Manager View & Inbox workflows: https://antigravity.google
- `[github-hq]` GitHub Agent HQ / Mission Control & Copilot coding agent (Overview/Files changed/Session logs tabs, `Agent-Logs-Url`, real-time steering): https://github.com/features/copilot
- `[cursor-agents]` Cursor Cloud Agents / Background Agents (dashboard, mid-run steering, verification artifacts, mobile): https://cursor.com/agents
- `[claude-code]` Anthropic Claude Code Web & Desktop (parallel sessions, diff review, checkpoints, Remote Control, artifacts, subagents): https://claude.com/product/claude-code · https://docs.anthropic.com/en/docs/claude-code
- `[jules]` Google Jules (plan generation & approval gate, diff critiques, audio changelogs): https://jules.google
- `[devin-ui]` Cognition Devin (interactive planner, split pane, session replay, artifacts): https://devin.ai
- `[openhands]` OpenHands / AllHands AI (Agent Canvas tabs, immutable typed Event Stream, trajectories): https://github.com/All-Hands-AI/OpenHands · https://docs.all-hands.dev
- `[linear-aig]` Linear for Agents & Agent Interaction Guidelines (`AgentSessionStatus`, instant feedback, transparent state): https://linear.app/developers/agents
- `[linear-issues]` Linear Docs (Create issue from text highlight / selection and from comments): https://linear.app/docs
- `[github-ref-issue]` GitHub Docs (Reference comment in new issue): https://docs.github.com/en/issues/tracking-your-work-with-issues/using-issues/creating-an-issue
- `[symphony]` OpenAI Symphony (issue-driven daemon, proof-of-work bundles): https://github.com/openai/symphony
- `[superset]` Superset (local multi-agent CLI orchestrator): https://superset.sh
- `[crystal]` Crystal / Nimbalyst (session Kanban, multi-doc/diagram/diff workspace): https://github.com/stravu/crystal
- `[emdash]` Emdash (provider-agnostic ADE & worktree orchestration): https://emdash.com
- `[runpane-kandev]` Pane (`RunPane`) & Kandev (worktree Changes panel, Plan → Build → Review → PR): https://runpane.com
- `[buildkite-logs]` Buildkite Managing Log Output (collapsible groups `---` / `+++` / `~~~`): https://buildkite.com/docs/pipelines/configure/managing-log-output
- `[buildkite-annotate]` Buildkite Build Annotations (`buildkite-agent annotate`): https://buildkite.com/docs/agent/v3/cli-annotate
- `[graphite]` Graphite (stacked diffs & stack-aware merge queue): https://graphite.dev
- `[reviewable]` Reviewable (per-file review state, granular line comment disposition): https://reviewable.io
- `[langfuse]` Langfuse Docs (LLM traces, waterfall spans, token & model cost accounting): https://langfuse.com/docs
- `[temporal-langfuse]` Temporal + Langfuse durable workflow observability: https://langfuse.com/docs/integrations/other
- `[ag-ui]` AG-UI / A2UI / Open Canvas (agent-user event protocols & collaborative artifact editing): https://docs.ag-ui.com · https://a2ui.org · https://github.com/langchain-ai/open-canvas
