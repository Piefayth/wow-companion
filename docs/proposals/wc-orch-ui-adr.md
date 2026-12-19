# ADR: Holistic Human Interface Architecture for `wc-orch`

- **Status:** Proposed (Decision Open)
- **Date:** 2026-12-18
- **Supersedes (UI model):** The Kanban-plus-modal layout in `crates/wc-orch/board.html`
- **Context input:** `docs/proposals/agentic-dashboard-research.md`

---

## 1. Context & The Architectural Wall

`wc-orch` now has a solid, minimal execution backend: an event-sourced per-card journal with a proven-terminating state machine (`crates/wc-orch/src/machine.rs`), reusable worktree slots (`crates/wc-orch/src/git.rs`), machine-wide CPU ticket rationing (`crates/wc-tickets/src/lib.rs`), resumable multi-agent CLI sessions (`crates/wc-orch/src/agent.rs`), a bisecting batch merge queue (`crates/wc-orch/src/exec.rs`), and a zero-build HTTP server behind Cloudflare Tunnel (`crates/wc-orch/src/serve.rs`).

The human surface (`crates/wc-orch/board.html`), however, has hit a structural wall. It was designed around **one metaphor — a 4-column CI Kanban board with a `<dialog>` modal per card** (`You`, `In flight`, `Queued`, `Landed`). Every real human need discovered in live use has been stacked into that same 720px popup:

- `Where it stands`, `Rounds`, `History`, `Brief`, `Spec`, `Settings`, `Archived`, `Summary`, and `addBar` all compete inside one cramped card dialog or header bar.
- When an agent produces a real deliverable (such as `docs/proposals/agentic-dashboard-research.md`), the UI clips the agent's closing chat message to 2,000 characters, strips tables/code blocks/links/images, hides the actual committed file, and blanks out the branch diff the moment the card lands and its branch is deleted.
- Check failure logs point at local Windows paths unreachable from a phone.
- There is no first-class way to annotate a passage in a report or a line in a diff, nor to promote a finding or reviewer backlog bullet into a linked child card.
- Watching the machine (slots, tickets, retries, live feeds) is tangled into the exact same container as reading what the machine produced.

**Diagnosis:** Bolting tabs, drawers, floating toolbars, or checkboxes onto `crates/wc-orch/board.html` is bandaid UI design. The Kanban-plus-modal container itself is the wrong information architecture for supervising an autonomous agent fleet. Whatever replaces it should **delete and replace** `crates/wc-orch/board.html` cleanly rather than extending it.

---

## 2. Hard Constraints & Invariants

Any winning UI architecture MUST satisfy all of the following:

1. **Preserve the execution invariants.** `crates/wc-orch/src/machine.rs` stays a pure fold over append-only JSONL journals with proven termination. Flat files + git remain the only persistence layer (no database server).
2. **CLI = UI parity.** Every state mutation goes through `crates/wc-orch/src/commands.rs`; the HTTP server in `crates/wc-orch/src/serve.rs` stays a thin transport layer.
3. **Zero JS build toolchain.** Served directly by `crates/wc-orch/src/serve.rs` from local source files with instant reload (vanilla HTML/CSS/JS modules, no Node/Webpack/React build step).
4. **Two real form factors.** Must work genuinely well both at a desktop (deep reading of 300+ line reports, multi-file diff review, backlog shaping) and on a phone over Cloudflare Tunnel (quick triage, reading reports/logs away from the desk, dictation-friendly responses).
5. **Conditional human-in-the-loop — never mandatory friction.** Routine code cards MUST remain autonomous (`land = "auto"` by default). Pausing for human review before landing (`land = "ask"`) is strictly explicit and opt-in per card — **zero heuristics** guessing which cards need review.
6. **In-game panel stays read-only.** `crates/wc-orch/src/panel.rs` remains a compact local status surface with zero talk-back, per `docs/proposals/agent-panel.md`.
7. **Complete replacement.** No legacy compatibility mode or parallel "old board" view.

---

## 3. Shared Backend Primitives (Independent of UI Paradigm)

Regardless of which holistic UI proposal below is chosen, all five depend on the **same five minimal backend primitives** in `crates/wc-orch/src/`:

1. **Git-native Deliverable & Diff Resolution (`git.rs`, `commands.rs`, `serve.rs`)**
   - Resolve a card's git range deterministically: `base...refs/heads/<branch>` while open, or `<commit>^1..<commit>` once landed (since landings use `--no-ff`, the merge commit preserves the exact changeset permanently even after branch deletion).
   - Expose read-only HTTP routes: structured diff (`/api/card/:id/diff`), committed file content via `git show` (`/api/card/:id/file?path=...`), and structured check/merge logs split on `\n$ ` (`/api/log/:job`).
2. **First-Class Lineage (`model.rs`, `commands.rs`)**
   - Add optional `from_card` (parent provenance) alongside `depends_on`, and extend `commands::enqueue` + `commands::edit` so cards can be spawned from anywhere and edited before landing.
3. **One Unified Annotation Primitive (`store.rs`, `commands.rs`)**
   - Player-owned per-card annotation log storing `{ id, ts, anchor (whole | file:lines | diff:lines | backlog), quote, body, status, spawned_card }`.
   - Every annotation supports exactly two verbs: **revise this item** (formatted cleanly into `Event::Granted { answer }` for the resumed worker session) or **branch new item** (spawns a linked child card carrying the quote, `design_ref`, and `from_card`).
4. **Explicit Landing Disposition (`model.rs`, `machine.rs`)**
   - `Task.land: Auto | Ask` (default `Auto`), plus `Stage::Approve` — a human-resting stage (frees slot, sits in attention queue) with `ApproveLand` (0 tries spent → `Ready`) or `Granted` (returns to `Work` with feedback). Preserves the exact termination proof in `machine.rs`.
5. **Durable Telemetry, Unread State & Per-Item Live Stream (`machine.rs`, `exec.rs`, `serve.rs`)**
   - Persist `{ worker, model, turns, tokens }` on agent `Outcome` events (currently discarded when `slots/<slot>.json` clears).
   - Track player `read_at` timestamps on deliverables so newly landed reports/changes surface cleanly as unread until dismissed.
   - Stream live updates to the open item without re-serializing the entire board every second.

---

## 4. Holistic UI Architecture Proposals

Five genuinely different information architectures were evaluated from first principles. None of them are Kanban boards with popups.

---

### Proposal A — The 3-Mode Triage Workspace (`Inbox · Work · Live`)
*Mental model: Linear Triage + Google Antigravity Artifacts*

#### Information Architecture
Replaces the 4 Kanban columns and all `<dialog>` modals with three distinct top-level modes in one persistent shell (slim left rail on desktop, bottom nav bar on phone):

1. **Inbox** — *Everything waiting for your eyes.*
   - Unifies blocked decisions, broken base alerts, `Stage::Approve` items waiting for review, and **unread newly landed deliverables** (clearly differentiated by calm vs urgent tone).
   - Desktop uses a master-detail split; phone uses full-screen push navigation. Act or mark read → advance straight to the next item.
2. **Work** — *Shaping the backlog and lineage.*
   - Scannable list grouped by `Active`, `Queued`, `Parked`, `Landed`, and `Archived`, showing **parent → child trees** (so a research report and every card spawned from it stay visibly linked), priorities, and dependency blockers.
   - Inline actions (park, unpark, reprioritize, archive, compose) without modal popups.
3. **Live** — *The machine itself.*
   - Dedicated fleet monitor: worktree slots, CPU tickets, resource health, pause/slots controls, merge queue batch state, and live streaming logs for every active job. Keeps engine noise completely separate from reading deliverables.

#### The Unified Item Canvas
Opening any item fills the workspace (never a popup), and the primary surface adapts deterministically to what the item is right now:
- **Running** → live execution stream + structured check logs (transitions automatically to its output on completion).
- **Produced docs/images** → full GFM rendered document *is* the page, before and after landing.
- **Code change** → summary + unified diff + check receipts *is* the page, before and after landing.

Beside the artifact sits **one unified Margin** (bottom sheet on phone) holding all anchored comments, reviewer backlog items, and the two verbs (**Revise this item** / **Branch new item**).

#### Trade-offs
- **Strengths:** Cleanest separation between human attention, work planning, and machine telemetry; zero modal claustrophobia; natural on both desktop and phone; directly solves unread reports, diff review, inline commenting, and parent→child lineage in one coherent model.
- **Weaknesses:** Gives up the single-screen spatial "cards moving left-to-right across columns" snapshot (you switch between `Inbox`, `Work`, and `Live` instead).

---

### Proposal B — Artifact-First Living Notebook
*Mental model: Obsidian / Notion Workspace + Reviewable + Git*

#### Information Architecture
Treats the repository's work not as transient tickets, but as a **living document tree** organized by initiative/lane and parent→child hierarchy, with a thin persistent Fleet Bar pinned across the top (`3/4 slots · 14/20 CPU · 2 need you`).

- **Left sidebar:** Collapsible tree of lanes and initiatives (`WowSim CASC`, `Compendium`, `Orch UI`, `Bugs`), where a research report sits as a parent node with its spawned implementation cards nested directly beneath it.
- **Main canvas:** Full-width reading and authoring surface. Every node is a structured document combining Brief, Deliverable (rendered Markdown or diff), Check Receipts, and Inline Margin Notes. Clicking any highlighted passage or backlog item inserts a linked child node right into the tree and queues it.
- **Top Fleet Bar (expandable drawer):** Clicking the active-slot pills reveals live running jobs, merge queue, and CPU ticket usage.

#### Trade-offs
- **Strengths:** Unmatched for deep reading, architectural exploration, and multi-step epics (e.g., Message Model Steps 3–8, black-box refactors) where documents and implementation cards form a coherent knowledge graph.
- **Weaknesses:** Nested trees are clunky on a 390px phone screen; overkill for quick triage of unrelated 1-off bugs or check failures; buries fleet urgency unless the top bar is constantly watched.

---

### Proposal C — Keyboard-First Operator Console & Merge Train
*Mental model: Superhuman + Graphite Merge Queue + Buildkite*

#### Information Architecture
A dense, zero-chrome, single-screen power-user workbench built for maximum throughput across 4–8 parallel agents:

- **Top strip (always visible):** Horizontal **Execution & Merge Train** bar showing each active worktree slot, its current step/elapsed time, active merge batch/bisection state, and CPU ticket meter.
- **Left pane (filterable queue):** One unified smart list with instant filter pills (`Needs you`, `Unread`, `Active`, `Queued`, `Parked`, `Landed`), live search (`/`), and `j`/`k` selection.
- **Right pane (live inspector):** Immediately displays the selected row's Deliverable, Diff, or live `$ <cmd>` Log with zero clicks to open/close.
- **Universal Command Bar (`Ctrl+K` / `c`):** Single keyboard-driven composer for creating cards, editing specs, changing models, granting, parking, or spawning a child card from the current selection.

#### Trade-offs
- **Strengths:** Fastest possible desktop supervision loop; zero view-switching; makes slot utilization, merge queue contention, and verify bottlenecks immediately visible alongside the work itself.
- **Weaknesses:** Information density translates poorly to a phone screen without collapsing most of the console away; feels more like a flight deck than a calm surface for reading a long prose proposal (requires a "zen/expand reader" toggle).

---

### Proposal D — Split Control Plane (Purpose-Built Desktop Workbench + Dedicated Mobile Triage App)
*Mental model: Two deliberately different apps over one API*

#### Information Architecture
Rejects the assumption that one responsive CSS layout can simultaneously be a great phone triage app and a great desktop code/document review IDE. Instead, `crates/wc-orch/src/serve.rs` serves **two purpose-built views** backed by the exact same `/api/*` endpoints and shared JS rendering modules (Markdown, diff, annotations):

- **Mobile App (`/m`, auto-routed on narrow viewports):**
  - Strictly designed for one-handed phone use and voice dictation while away from the desk or between pulls:
  - **Attention Deck:** Full-bleed cards for items needing you or unread reports (clean typography reader mode for `.md` files, jump-to-first-error collapsible logs for check failures).
  - **Quick Actions bar at thumb reach:** Dictation-friendly reply box, `Approve`, `Park`, `New card from quote`, `Skip / Next`.
  - **Compact Fleet sheet:** Pause/resume, slot count, what's running right now.
- **Desktop Workbench (`/`):**
  - Uncompromised wide multi-pane layout (3-mode `Inbox · Work · Live` or split queue + full-width artifact/diff + side-by-side margin comments + live fleet strip) with keyboard shortcuts and split diffs.

#### Trade-offs
- **Strengths:** Neither device compromises for the other; mobile becomes genuinely pleasant for dictation-heavy supervision and reading reports on the couch, while desktop gets full split-pane review ergonomics.
- **Weaknesses:** Two UI shells to design, verify with screenshots (`crates/wc-orch/src/shot.rs`), and keep in sync as features evolve (mitigated if both share the exact same data client, Markdown/diff renderers, and annotation logic).

---

### Proposal E — Conversation-Native Thread Stream + Pinned Artifact Panel
*Mental model: Antigravity Manager + Codex/Claude Threads + Slack Channels*

#### Information Architecture
Drops the "ticket/card" metaphor entirely in favor of **agent threads grouped by topic lane** (`#wowsim`, `#compendium`, `#orch`, `#bugs`, `#research`):

- **Left sidebar:** Attention section (`Needs you`, `Unread`, `Running`) above topic lanes.
- **Center stream:** Chronological thread for the selected work item — your original prompt, each worker turn summary, check pass/fail receipts, reviewer verdicts, your replies, and inline links to child threads spun off from this one.
- **Right pinned panel:** The item's live **Artifact** (rendered report, multi-file diff, or full check log). Highlighting any passage in the right panel drops a quoted annotation directly into the center reply box (to continue the thread) or spawns a sibling thread.

#### Trade-offs
- **Strengths:** Matches how resumable multi-turn agent sessions (`codex`, `claude`, `agy`) actually work under the hood; makes iterative refinement of a research report or design spec feel completely natural.
- **Weaknesses:** Chat threads scale poorly when managing 40+ parked/queued autonomous tasks with explicit priorities (`P0`/`P1`/`P2`), dependency graphs, and batch merge queues; backlog grooming feels bolted on.

---

## 5. Comparison Matrix

| Criterion | A: 3-Mode Workspace (`Inbox · Work · Live`) | B: Living Notebook | C: Operator Console | D: Split Desktop + Mobile | E: Thread Stream + Artifact |
|---|---|---|---|---|---|
| **Reading long reports** | High (artifact *is* the page) | Highest (native doc canvas) | Medium (needs reader expand) | Highest on both devices | High (pinned right panel) |
| **Reviewing code diffs & logs** | High (full-width diff + margin) | High | Highest (split + keyboard) | Highest on desktop; clean logs on mobile | Medium (narrower side panel) |
| **Phone triage & dictation** | High (bottom nav + push flow) | Low (trees hurt on 390px) | Low–Medium (too dense) | Highest (purpose-built `/m`) | Medium–High |
| **Fleet & merge-queue visibility** | High (dedicated `Live` view) | Low–Medium (top bar drawer) | Highest (always-on top train) | High (desktop strip + mobile sheet) | Low (buried outside threads) |
| **Backlog & parent→child lineage** | High (`Work` tree/list) | Highest (native hierarchy) | Medium (flat filtered list) | High | Low (channels hide priority/deps) |
| **Conditional HITL (`auto` vs `ask`)** | Native (`Inbox` handles both unread + `Approve`) | Native | Native | Native | Awkward (threads imply chatting) |
| **Maintenance & zero-build fit** | Lean (1 shell, 3 clear views) | Medium | Lean | Higher (2 shells, shared modules) | Medium |

---

## 6. Recommendation

**Recommended direction: Proposal A (`Inbox · Work · Live`) as the core architecture, borrowing two high-leverage elements from C and D:**

1. **Core shell from Proposal A:** Replace `crates/wc-orch/board.html` outright with the 3-mode workspace (`Inbox`, `Work`, `Live`), zero `<dialog>` modals, artifact-first Item Canvas, and one unified Margin (`Revise this item` / `Branch new item`).
   - It is the only model that handles **both** fully autonomous code cards (`land = "auto"`, showing up as calm unread outputs you can inspect or dismiss) **and** deliberate human-reviewed reports (`land = "ask"`, pausing in `Inbox` for comments/approval) without friction or heuristics.
2. **Ambient fleet pulse from Proposal C (lightweight):** Keep a single compact status line in the shell header (`2/4 slots · 12/20 CPU · Pause`) linking straight into `Live`, plus desktop keyboard navigation (`/` search, `j`/`k` move, `c` compose) so power-user velocity stays effortless.
3. **Phone-first triage ergonomics from Proposal D (without maintaining two separate apps):** On narrow viewports (`<= 680px`), `Inbox` and the `Item Canvas` shift cleanly into a thumb-reach bottom-bar + dictation-friendly bottom-sheet margin — preserving one codebase while giving phone usage first-class ergonomics.

### Suggested Build Sequence (If Approved)
1. **Phase 1 — Backend Primitives:** Git-range diff/file/log routes, `from_card` lineage, `annotations` store, `land = "auto" | "ask"` + `Stage::Approve`, durable `Usage` telemetry, and `read_at` unread state in `crates/wc-orch/src/`. (Zero wasted work even if the frontend direction changes.)
2. **Phase 2 — New Frontend Shell & Clean Deletion:** Build the new `Inbox · Work · Live` workspace with full GFM rendering, unified diff/log views, and unified Margin — replacing and deleting the old Kanban `crates/wc-orch/board.html` in the same cutover, verified with desktop + mobile screenshot tests in `crates/wc-orch/src/shot.rs`.

---

## 7. Open Questions

1. Does **Proposal A** (`Inbox · Work · Live`) match how you want to move between phone check-ins and desktop review, or does one of the other paradigms (**B** Notebook, **C** Operator Console, **D** true Split Apps, **E** Thread Stream) feel closer to how you think?
2. Should landed autonomous code cards appear in `Inbox` as calm "Unread" items until dismissed, or should `Inbox` stay strictly "Needs action (`Decide`, `BaseBroken`, `Approve`) + Unread **Docs/Reports**"?
3. Do you want `land = "ask"` available immediately in Phase 1, or start with `auto` + post-land commenting/spawning and add `Stage::Approve` only if you want reports to wait before merging?
