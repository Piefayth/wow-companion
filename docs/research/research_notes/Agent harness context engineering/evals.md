# Evaluating and regression-testing LLM agents and their prompts

Scope: how a one-person team (player-developer plus AI agents) can tell whether a change to the
companion agent's rules (`agent/rules.md`, `agent/quick.md`, skills) made it better or worse.
Labels: **[vendor]** guidance from a model or tool vendor; **[research]** peer-reviewed or arXiv;
**[practitioner]** consultant/practitioner opinion; **[single source]** where only one source backs it.
Research date 2026-11-29.

Local facts checked in the repo (not web sources):
- `wow-companion think <AddOns> <text>` (`src/requests.rs:585`) runs a scratch session
  (`agent::Session::scratch()`, slot `"think"`), prints `say`, the Lua it *would* send, and the context
  size, then deletes the run's folder (`crate::runs::finished(id)`, comment "its folder goes when it is
  done"). So today it returns the outcome but throws away the trajectory (tool calls).
- The agent is `claude -p` with `--system-prompt-file agent/rules.md`, `--append-system-prompt-file`,
  `--json-schema` (say + steps), `--output-format stream-json --verbose`, `--effort low|medium`, and a
  model flag (`src/agent.rs:321-340`). The stream-json output already contains every tool call.
- Past sessions under `C:\Users\Sean\.claude\projects\S--github-wow-companion\*.jsonl`: one JSON object
  per line with `type` (`user`, `assistant`, `attachment`, `queue-operation`, ...), `message.content` as
  a list of typed blocks, plus `sessionId`, `parentUuid`, `cwd`, `gitBranch`, `timestamp`. The largest
  sampled files are ~115 KB; a failure can be located and cut out of one as a case.

## Building an eval set from production failures

### Takeaway
Start with 20-50 cases taken from real failures, found by reading transcripts (error analysis) rather
than by writing a rubric first; give each case a precise, binary pass/fail definition that two experts
would agree on, prefer *properties* of the answer over a golden answer, and include the "should not
happen" side of every behaviour.

### Cited Findings
- **[vendor]** Anthropic: begin with roughly 20-50 simple tasks drawn from real failures; early changes
  have large effects, so small samples reveal them; larger, harder suites are needed only as the agent
  matures and effects shrink. Turn bug-tracker / support-queue failures into cases, prioritised by user
  impact; start from the manual checks you already do before a release. — [Anthropic, "Demystifying evals for AI agents" (2026-01-09)](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)
- **[vendor]** A good task is one where two domain experts reach the same pass/fail verdict; each task
  should have a reference solution proving it is solvable and that the graders work; a 0% score across
  many trials of a frontier model points to a broken task or grader first. — [Anthropic, Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)
- **[vendor]** Test both that a behaviour occurs when it should and does not when it should not
  (Anthropic's web-search evals covered over- and under-triggering) to avoid one-sided optimisation. — [Anthropic, Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)
- **[vendor]** Anthropic case study: Opus 4.5 scored 42% on CORE-Bench until grading bugs were fixed;
  after fixes and a less constrained scaffold it reached 95%. (Shows how much broken graders distort
  scores.) — [Anthropic, Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)
- **[practitioner]** Husain & Shankar: error analysis is the most important eval activity. Review at least
  ~100 diverse traces, annotate the first 30 yourself before letting an LLM suggest categories; write
  free-text notes (open coding), group them into a failure taxonomy and count (axial coding); stop at
  "theoretical saturation" when new traces stop revealing new failure modes. Don't write the rubric
  first: it hides failures outside it. Re-run error analysis after significant changes. — [Husain & Shankar, "AI Evals: Everything You Need to Know" (2026-09)](https://hamel.dev/blog/posts/evals-faq/)
- **[practitioner]** Binary pass/fail beats 1-5 Likert: Likert gaps are inconsistent and annotators drift
  to the middle; express partial progress as several specific binary checks (e.g. count of expected facts
  present). — [Husain & Shankar, binary vs Likert FAQ](https://hamel.dev/blog/posts/evals-faq/why-do-you-recommend-binary-passfail-evaluations-instead-of-1-5-ratings-likert-scales.html)
- **[practitioner]** Appoint one domain expert as the "benevolent dictator" of quality; don't outsource
  error analysis (it breaks the link between seeing failures and fixing the product). In their projects
  60-80% of development time went to error analysis and evaluation. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)
- **[research]** "Criteria drift": people cannot fully define evaluation criteria before grading outputs;
  grading changes the criteria, and participants went back and changed earlier grades. — [Shankar et al., "Who Validates the Validators?" UIST '24, arXiv 2404.12272](https://arxiv.org/abs/2404.12272)
- **[vendor]** Claude docs: success criteria should be specific, measurable, achievable, relevant; cover
  the real task distribution plus edge cases (irrelevant or overly long input, ambiguous cases where
  humans would disagree); "prioritise volume over quality": many auto-graded cases beat a few hand-graded
  ones. — [Claude docs, Define success criteria / develop test cases](https://platform.claude.com/docs/en/test-and-evaluate/develop-tests)
  (Note tension with Husain/Shankar, who prefer ~100 carefully reviewed traces over "superficially
  labelling thousands": [evals FAQ](https://hamel.dev/blog/posts/evals-faq/). The two are about different
  stages: volume for automated test sets, depth for discovering failure modes.)
- **[vendor]** OpenAI: build datasets from production data and historical logs; "log everything" during
  development so logs can be mined; cover typical, edge and adversarial cases; anti-patterns are
  "vibe-based" evaluation, datasets that don't match production, and not calibrating automated metrics
  against humans. — [OpenAI, Evaluation best practices](https://developers.openai.com/api/docs/guides/evaluation-best-practices)
- **[practitioner]** Synthetic data: define dimensions, hand-write ~20 tuples, then generate; unreliable
  for high-stakes or niche domains where realism can't be validated. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)

### Inferences
- The four known failures map to *properties*, not golden answers, because many correct plans exist:
  - AH visited twice: parse the errand plan's ordered stops; assert the auction house appears in at most
    one contiguous run (code check on structured output).
  - Missed bank materials: fixture with the material only in the bank (Alts/saved vars); assert the plan
    has a "take from bank" step for it and does not buy it (code check). Also the negative twin: material
    absent everywhere, assert it *is* bought.
  - Asserted gear scores when tooltips held the rankings: fixture whose tooltip data contradicts a naive
    stat score; assert the recommendation matches the tooltip ranking (code) and, on the trajectory, that
    the agent read the tooltip/export section before answering (trajectory check).
  - Repeating mistakes after correction: a two-turn case resuming a recorded conversation (the correction
    already in the history) and asserting the corrected behaviour on the next turn.
- 20-50 cases is enough to start; every new production failure the player hits should become a case the
  same day, with its "should not" twin. Reading transcripts to find them is the developer's job, which
  matches "don't outsource error analysis".
- Prefer the repo's own data (a cut-out JSONL turn plus the character file / saved variables of that
  moment) over synthetic cases: this domain is exactly the "can't validate realism" case.

### Gaps
- No source gives a principled case count for a single-user agent; 20-50 (Anthropic) and "100+" for CI
  (Husain) are rules of thumb.

## Graders: code, LLM-as-judge, human

### Takeaway
Use deterministic code checks on the structured JSON and on tool calls wherever a rule can decide;
use an LLM judge only for failures that need judgement, one narrow binary judge per failure mode,
validated against the developer's own labels; human review is for calibration and for reading
transcripts, not for scoring every run.

### Cited Findings
- **[vendor]** Three grader types: code-based (string match, unit tests, state checks, tool-call checks:
  fast, cheap, reproducible, brittle on nuance); model-based (rubrics, natural-language assertions,
  pairwise, multi-judge: flexible, non-deterministic, needs calibration); human (gold standard, slow, use
  mainly to calibrate model graders). Prefer deterministic where possible, LLM where needed, human
  sparingly. For LLM judges: calibrate against experts, allow an "Unknown" answer, grade each dimension
  with a separate judge. — [Anthropic, Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)
- **[practitioner]** Choose by failure type: code when a rule identifies the failure (JSON parsing, tool
  arguments); LLM judge only for persistent failures that need judgement, since judges need labelled data
  and upkeep. Fix obvious problems by changing the prompt first. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)
- **[practitioner]** Judge calibration recipe: 100-200 labelled examples per judged failure mode (≥50
  pass, ≥50 fail); split ~10-20% train (few-shot examples), 40-45% dev, 40-45% held-out test; measure true
  positive rate and true negative rate, not accuracy; if test is much worse than dev, the judge is
  overfit. One judge per failure mode; give the judge only the trace parts it needs. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/) **[single source for these numbers]**
- Conflicting advice on judge model: **[practitioner]** the same model as the application is usually fine
  for a scoped binary task — [evals FAQ](https://hamel.dev/blog/posts/evals-faq/); **[vendor]** Claude docs:
  "generally best practice to evaluate with a different model from the one used to generate the evaluated
  output" — [Claude docs, develop tests](https://platform.claude.com/docs/en/test-and-evaluate/develop-tests).
- **[vendor]** OpenAI: prefer pairwise comparison or pass/fail; use the most capable judge; validate
  agreement with human labels; control for length (judges favour longer answers); have the judge reason
  before scoring; watch position and verbosity bias. — [OpenAI, Evaluation best practices](https://developers.openai.com/api/docs/guides/evaluation-best-practices)
- **[research]** Judge biases: self-preference bias (judges favour their own model's outputs) — [Panickssery et al., arXiv 2410.21819](https://arxiv.org/pdf/2410.21819); position bias measured as positional
  consistency/fairness in pairwise judging — [arXiv 2406.07791](https://arxiv.org/html/2406.07791v1); 12
  bias types quantified (CALM) — [Justice or Prejudice?, arXiv 2410.02736](https://arxiv.org/pdf/2410.02736).
  A 2026 single-author preprint (n=225) found style bias (0.76-0.92) far larger than position bias (≤0.04)
  — [arXiv 2604.23178](https://arxiv.org/html/2604.23178) **[single source, preliminary]**.
- **[vendor]** Claude Code's `claude plugin eval` judge: an `llm` grader passes on at least 2 of 3 judge
  votes; docs advise rubrics written as concrete PASS and FAIL conditions, keeping `llm` graders for short
  outputs, and suspecting the judge (e.g. a small judge rejecting correct but differently-formatted
  answers) before the plugin; `--judge-model sonnet` to pick a stronger judge. — [Claude Code docs, Test plugins with evals](https://code.claude.com/docs/en/plugin-evals)
- **[vendor]** Same docs: give each case one grader on the result and one on the steps taken (`tool_used`
  / `tool_order`), so you know both whether the answer was right and whether it was produced the right
  way. — [Claude Code docs, plugin evals](https://code.claude.com/docs/en/plugin-evals)
- **[practitioner]** Report the pass-all rate with drill-down per check; avoid weighted composite scores,
  which hide what changed. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)

### Inferences
- This agent's output is already schema-constrained JSON (`--json-schema`), so most checks here can be
  code: step kinds present/absent, step order, which items are bought vs taken from bank, whether a
  `lua` step calls a refused API, `say` mentions a number only if that number is in the fixture.
- LLM judges fit only the residue: "does `say` claim a fact not in the data?", "did it acknowledge the
  earlier correction?". Each needs the developer's own labels to be trusted; with one developer that
  means labelling a few dozen past answers per judge, so build judges sparingly.
- Pairwise A/B judging (old rules vs new rules on the same case) is the natural shape for "did this
  rules edit help", but bias findings mean: randomise order, run both orders, and treat a judge verdict
  as advisory until it agrees with the developer's labels.

### Gaps
- Not verified this session: the commonly quoted figure that GPT-4 judges agree with humans about as
  often as humans agree with each other (~80%, Zheng et al., MT-Bench, arXiv 2306.05685). Not fetched.
- No source measured judge reliability on game-domain or structured-plan outputs.

## Handling non-determinism

### Takeaway
Run every case several times (3 is the common default) and report both pass@k (can it ever do this?)
and pass^k (does it do it every time?); for a companion the player relies on, pass^k is the one that
matters, and it falls fast: 75% per trial is about 42% for three in a row.

### Cited Findings
- **[vendor]** pass@k = probability at least one of k trials succeeds (rises with k; use when one success
  suffices); pass^k = probability all k succeed (falls with k; use when consistency matters, e.g.
  customer-facing). Example: 0.75 per-trial gives 0.75³ ≈ 42% pass^3. Isolate trials: each from a clean
  environment, since leftover state causes correlated failures or inflated scores. — [Anthropic, Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)
- **[research]** tau-bench introduced pass^k for agent reliability over repeated trials; outcomes graded
  by comparing the final database state with an annotated goal state; state-of-the-art function-calling
  agents (gpt-4o) succeeded on <50% of tasks and were inconsistent, pass^8 < 25% in retail. — [Yao et al., τ-bench, arXiv 2406.12045 (2024-06)](https://arxiv.org/abs/2406.12045)
- **[vendor]** `claude plugin eval` runs each case 3 times by default (`runs`, 1-50; `--runs`); a run's
  score is the fraction of graders passed, the case score the mean over runs; a case passes when the score
  meets `--threshold` (default 1.0); "perfect runs" in the report = share of runs where every grader
  passed (effectively a pass^k view). Cost ≈ cases × runs agent runs, doubled with the no-plugin baseline,
  plus 3 judge calls per `llm` grader per run; `--max-cost-usd` caps spend; `-j` up to 8 concurrent. Pin
  `--model` so a model rollout isn't mistaken for a regression. — [Claude Code docs, plugin evals](https://code.claude.com/docs/en/plugin-evals)
- **[practitioner]** Production metrics should carry confidence intervals; investigate when the lower
  bound crosses the threshold. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)

### Inferences
- With 30 cases × 3 runs of an Opus/medium agent, a full run is ~90 agent calls; that sets cost and
  wall-clock time, so run cases concurrently and keep the gating set small (see Process). Quick-slot
  cases (Sonnet/low) are cheaper and can run more often.
- With 3 runs per case, a single case flipping from 3/3 to 2/3 is within noise; a rules change should be
  judged on the suite (how many cases moved, in which direction) and on rerunning the cases that moved.

### Gaps
- No source gives a rule for how many repeats are needed to detect a given effect size for agents; I
  found none that is practical at this scale.

## Agent-specific evals: trajectories, state, fixtures

### Takeaway
Grade the outcome first (the answer / the resulting state), and use the trajectory only for
constraints such as "read the data before asserting" or "never called X"; make cases replayable by
freezing the environment as fixtures and resuming recorded conversations.

### Cited Findings
- **[vendor]** Outcome = final environment state; transcript = full record. Grade outcomes primarily; use
  transcripts for constraints (turn limits, tool-call checks, process quality). Don't grade the exact path:
  rigid step sequences are brittle. Track turns, tool calls, tokens, latency. — [Anthropic, Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)
- **[practitioner]** Two phases: black-box end-to-end success with a precise rule per task first; then
  step-level diagnostics (tool choice, parameter extraction, error handling, context retention,
  efficiency) on the workflows that fail most. A "transition failure matrix" (rows = last successful
  state, columns = first failure) shows where failures cluster; record the first upstream failure, since
  later errors cascade. Check tool name, arguments, result and resulting state as separate checks; test
  preconditions and authorisation too. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)
- **[vendor]** OpenAI: for single agents add tool-selection and argument-extraction checks; edge cases
  include long conversations, ambiguous tool output, circular tool calls, user prompts conflicting with the
  system prompt. — [OpenAI, Evaluation best practices](https://developers.openai.com/api/docs/guides/evaluation-best-practices)
- **[vendor]** `claude plugin eval` fixtures: `context.scaffold_script` (a Bash script, run only with
  `--scaffold`, 120 s limit) seeds files/git state in an empty workspace; `context.history_file` resumes a
  saved `.jsonl` transcript so the case prompt becomes the next user turn; mocked MCP servers answer from
  files with `{{file:fixtures/...}}`. Trajectory graders: `tool_used` (`tool`, `input_match` regex,
  `min`/`max`; `min: 0, max: 0` asserts never called), `tool_order` (`before`/`after`), `regex` over
  `trace`/`files`/a file's contents, `file_exists`, `llm`, `baseline` (judge compares with a reference
  transcript). — [Claude Code docs, plugin evals](https://code.claude.com/docs/en/plugin-evals)

### Inferences
- "Did it read the data before asserting?" is exactly a `tool_order`-style check: first `Read` (or
  `Grep`) whose input matches `character.txt` / the bank section comes before the answer. It can be done
  on the stream-json events the agent already emits, without any framework.
- Fixture for this game: a frozen copy of the companion folder's `character*.txt`, the relevant saved
  variables (Alts, Bags), the auction scan archive, and a short history cut from a real session JSONL.
  The case runs the agent with the companion folder pointed at the fixture. Today `think` reads the live
  companion folder and deletes the run folder afterwards; to be an eval runner it needs (a) a way to use a
  fixture folder instead of `%LOCALAPPDATA%\wow-companion`, and (b) to keep the stream (tool calls) for
  grading. Both are changes to `think`, not a second path.
- The "repeating mistakes after correction" failure is a history-resume case by nature: the correction is
  in the recorded turns; the graded turn is the next one.

### Gaps
- I found no source specifically on evaluating agents whose environment is a live game; the fixture
  design above is inferred from generic state-snapshot advice.

## Tooling for a local, CLI-driven, Windows setup

### Takeaway
No tool fits cleanly as-is; the smallest correct setup is the repo's own `think` (made fixture-aware and
trajectory-keeping) plus a small Python runner with code checks, borrowing `claude plugin eval`'s model
(cases as folders, 3 runs, pass/fail graders, threshold exit code). `claude plugin eval` and promptfoo
are the closest off-the-shelf options; Inspect is heavier (Docker sandbox).

### Cited Findings
- **[vendor]** `claude plugin eval` (Claude Code ≥ v2.1.269): cases are folders with `prompt.md` /
  `case.yaml` and `graders/*.md`; `claude plugin eval init` proposes cases; HTML report and versioned JSON
  (`--json`, `schemaVersion: 1`); exit 0/1/2 for CI. Requires a plugin directory with a manifest. Each run
  is an isolated `claude -p` child with a temporary home and working directory: **user settings, hooks,
  CLAUDE.md files, memory, skills and project `.claude/` are not loaded**; only `append_system_prompt` is
  offered (no replace). Read-only tools are pre-approved; Bash/Write/Edit need `--allow-tools`, and **any
  shell grant requires an OS sandbox, which native Windows lacks: run such suites under WSL2**. — [Claude Code docs, plugin evals](https://code.claude.com/docs/en/plugin-evals)
- **[vendor]** The skill-creator plugin runs a similar with/without comparison using its own
  `evals/evals.json`; neither tool reads the other's cases. — [Claude Code docs, plugin evals](https://code.claude.com/docs/en/plugin-evals)
- **[vendor]** promptfoo's `anthropic:claude-agent-sdk` (alias `anthropic:claude-code`) provider wraps the
  TypeScript Agent SDK: `working_dir` (+ `copy_working_dir` for a fresh copy per test),
  `custom_system_prompt` (replace) or `append_system_prompt`, tool allow/deny lists, permission modes,
  `output_format` with a `json_schema` (parsed into `output`/`metadata.structuredOutput`), `max_turns`,
  `max_budget_usd`, `model`, `effort`. Tool calls are exposed to `javascript` assertions via
  `metadata.toolCalls`; a `skill-used` assertion exists. Responses are cached when prompt, config and
  working-dir files match (not with `copy_working_dir`). — [promptfoo docs, Claude Agent SDK provider](https://www.promptfoo.dev/docs/providers/claude-agent-sdk/)
- **[vendor]** Inspect (UK AISI) runs Claude Code through the `inspect_swe` package's `claude_code()`
  agent inside an Inspect sandbox, typically `sandbox="docker"`, built on `sandbox_agent_bridge()`;
  `inspect eval ... --solver inspect_swe/claude_code`. — [Inspect SWE docs](https://meridianlabs-ai.github.io/inspect_swe/claude_code.html); scorers include `model_graded_qa()` / `model_graded_fact()`
  and custom scorers — [Inspect docs, Scorers](https://inspect.aisi.org.uk/scorers.html)
- **[vendor]** OpenAI's hosted Evals platform becomes read-only for existing users on 2026-10-31 and shuts
  down 2026-11-30. — [OpenAI, Evaluation best practices](https://developers.openai.com/api/docs/guides/evaluation-best-practices)

### Inferences
- `claude plugin eval` is the vendor's own harness and has the right graders, but it does not match how
  the companion runs the agent: rules come from `--system-prompt-file` (replace), the repo root is the
  working directory, and the agent's data lives outside the workspace. Using it would mean repackaging
  rules as a plugin and appended prompt, which tests a different configuration than production. Bash
  grants would also force WSL2 on this Windows machine.
- promptfoo can replace the system prompt and point at a working dir with structured output, so it is
  the nearest match off the shelf, at the cost of a Node toolchain and a second description of the agent's
  flags that can drift from `src/agent.rs`.
- Calling the real `think` path means the eval tests exactly the production flags (one truth for how
  the agent is invoked), which is why the inference here favours extending `think` over adopting a tool.
  The case format, run counts and grader vocabulary can still follow `claude plugin eval`'s.
- Braintrust and LangSmith are hosted platforms; I did not research them this session (out of the local
  CLI constraint, and budget).

### Gaps
- Inspect's epochs and reducers (`pass_at_k` etc.) and whether Inspect runs without Docker on Windows
  were not confirmed (pages fetched did not cover them).
- Braintrust, LangSmith not researched.

## Process: eval-driven prompt development, overfitting, cadence, gating

### Takeaway
Keep two suites: a regression suite (past failures, should stay near 100%, run before any rules change
ships) and a capability suite (things it can't yet do, low pass rate, the target to climb); write the
case before the rules edit; read transcripts of every changed result; refresh cases from production
so the rules don't overfit a frozen set.

### Cited Findings
- **[vendor]** Capability evals start at a low pass rate (a hill to climb); regression evals sit near
  100%; capability cases graduate into regression once passing. Saturated evals detect regressions but
  show no room to improve. Don't trust scores until someone reads transcripts and checks the grading.
  Eval-driven development: define the capability as an eval before the agent can meet it. Automated evals
  pre-launch/CI; production monitoring for drift; A/B tests for major changes; transcript review ongoing. — [Anthropic, Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)
- **[practitioner]** CI evals "protect against known regressions": core features, past bugs, edge cases,
  "in many cases 100+ examples"; favour deterministic assertions in CI because they run often; add
  representative new production failures to the CI set. Run frequency depends on cost, saturation and the
  value of catching the error; a saturated judge can be retired or run every two weeks (try making it
  harder first). — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)
- **[practitioner]** Prompt optimisers hill-climb a fixed metric: they fix known failures but cannot find
  new ones (only error analysis can); write prompts by hand early. Re-review 100+ fresh traces per cycle
  (2-4 week cycles, 10-20 outliers weekly). Don't chase 100%: a suite at 100% may not be challenging the
  system. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)
- **[practitioner]** Overfit judges show as a gap between dev and held-out test scores; retest on a fresh,
  untouched set. — [Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)
- **[vendor]** OpenAI: continuous evaluation on every change; grow the eval set over time; evals are
  not a one-time gate. — [OpenAI, Evaluation best practices](https://developers.openai.com/api/docs/guides/evaluation-best-practices)
- **[vendor]** Claude Code plugin eval CI recipe: `--json results.json --threshold 0.8`, pin both agent
  and judge models, `--max-cost-usd` ceiling, fail on exit code; a with/without baseline arm shows what
  the change adds (Δ). — [Claude Code docs, plugin evals](https://code.claude.com/docs/en/plugin-evals)
- **[vendor]** Case definitions are hidden from the agent under test (it cannot read the eval directory).
  — [Claude Code docs, plugin evals](https://code.claude.com/docs/en/plugin-evals)

### Inferences
- Overfitting risk specific to this repo: the in-game agent reads the repo (it runs at the repo root with
  Read/Grep). An eval folder in the repo is readable by the agent under test unless excluded; the case
  files (expected behaviour) must be invisible to it, as `claude plugin eval` does by design.
- A second overfitting risk is writing a rule in `rules.md` that names the test's own scenario ("never
  visit the AH twice in the errand for X"). The defence the sources give is fresh production failures and
  held-out cases; in practice, keep the regression case's fixture specific and the rule general, and
  watch whether new, unseen failures of the same class still occur.
- Gating: every edit to `agent/rules.md`, `agent/quick.md` or a skill runs the regression suite before it
  is used for the player's requests (rules apply at the next request with no build, so the gate is the
  only thing standing between an edit and the live game). The edit compares old vs new on the same cases
  and same pinned model; a case that moved is read as a transcript, not just as a score.
- Given the player's time rule, the gating suite must be small and concurrent (the cheap code checks,
  3 runs, cases in parallel); the expensive judged and capability cases run less often.

### Gaps
- No source quantifies how quickly a small eval set overfits under repeated prompt edits; the guidance is
  qualitative.
