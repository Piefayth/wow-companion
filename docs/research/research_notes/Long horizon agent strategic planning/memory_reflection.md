# Long-term strategic continuity in a single LLM agent: memory, reflection, persistent plans, learning from outcomes

Relevance frame: a Claude Opus agent (`claude -p`, compaction at 20% of the window, a 4 KB notes file sent with each request, a trade record of every buy/post/sale, offline price-history tools) trading a WoW auction house for weeks. Research done 2026-11-30. Benchmark evidence and production/engineering evidence are marked as such.

## Reflection and experience accumulation (Reflexion, ExpeL, Generative Agents, Voyager, ACE, Dynamic Cheatsheet, AWM, skill libraries)

### Takeaway
Accumulated, itemized lessons in context reliably help when each lesson is tied to a real outcome signal (execution result, label, resolved price), and reliably hurt when the store is rewritten wholesale (context collapse), grows without eviction (drift/dilution), or is fed by a weak judge. The strongest 2025-2026 designs keep lessons as small bullets with helpful/harmful counters, update by deltas, and evict only on measured contribution.

### Cited Findings
- ACE (Agentic Context Engineering, arXiv v1 2025-10-06, v3 2026-03-29, ICLR 2026 submission): contexts as "evolving playbooks" built by three roles. Generator produces trajectories; Reflector critiques them to extract lessons (optionally several rounds); Curator turns lessons into compact delta entries merged by non-LLM logic. Each bullet carries an ID and helpful/harmful counters; new bullets append, existing ones update in place; embedding de-duplication runs after each delta or lazily when the window is exceeded ("grow-and-refine") — [ACE full text](https://arxiv.org/html/2510.04618)
- ACE names two failure modes of prior context-adaptation methods: **brevity bias** (dropping domain insights in favour of concise summaries) and **context collapse** (iterative full rewriting erodes detail) — [ACE abstract](https://arxiv.org/abs/2510.04618)
- Context collapse measured (benchmark, AppWorld, 2025): a Dynamic Cheatsheet context at step 60 held 18,282 tokens and scored 66.7; one rewrite later it was 122 tokens and scored 57.1, below the 63.7 no-adaptation baseline — [ACE full text](https://arxiv.org/html/2510.04618)
- ACE gains (benchmark, DeepSeek-V3.1, 2025): AppWorld ReAct baseline 42.4 → 59.4 offline with ground-truth labels, 57.2 offline without labels, 59.5 online without labels; Dynamic Cheatsheet online 51.9. Finance (FiNER+Formula, base 69.1): 81.9 offline with labels, 77.1 offline without, 76.6 online with labels, 72.9 online without; Dynamic Cheatsheet online without labels 65.4 (**−3.7, below baseline**) — [ACE full text](https://arxiv.org/html/2510.04618)
- ACE headline: +10.6% on agent benchmarks, +8.6% on finance; matches the top production agent on the AppWorld leaderboard average and beats it on the harder test-challenge split with a smaller open model — [ACE abstract](https://arxiv.org/abs/2510.04618)
- ACE cost: vs GEPA offline, latency −82.3% (53,898 s → 9,517 s), rollouts −75.1%; vs Dynamic Cheatsheet online on FiNER, latency −91.5%, token cost −83.6% ($17.7 → $2.9) — [ACE full text](https://arxiv.org/html/2510.04618)
- ACE's own limits: depends on a reasonably strong Reflector; "without reliable feedback (GT labels or execution outcomes), context can be polluted by spurious signals and performance can degrade" (seen in finance); tasks needing one rule gain little from rich contexts — [ACE full text](https://arxiv.org/html/2510.04618)
- Dynamic Cheatsheet (arXiv 2025-04-10): persistent self-curated memory of "concise, transferable snippets rather than entire transcript", no labels or weight updates. Claude 3.5 Sonnet AIME accuracy more than doubled; GPT-4o Game of 24 ~10% → 99% after finding and reusing a Python solution; equation balancing near-perfect vs ~50% baseline; Claude GPQA-Diamond +9%, MMLU-Pro +8% (benchmark) — [Dynamic Cheatsheet](https://arxiv.org/abs/2504.07952)
- Reflexion (2023): verbal self-reflection stored in an episodic buffer between trials; reported 91% pass@1 on HumanEval vs 80% for GPT-4 at the time (benchmark; within-task retries, not cross-task memory) — [Reflexion](https://arxiv.org/abs/2303.11366)
- Reflexion-style agents "often lack cross-task memory", the gap ExpeL targets; ExpeL extracts textual insights from successful/failed trajectories plus retrieves past successes as examples, with performance rising as experiences accumulate; a 2026 comparison notes ExpeL has "no outcome-driven retirement of insights" — [ExpeL](https://arxiv.org/html/2308.10144v3); search summary of [2026 papers](https://arxiv.org/html/2605.30712)
- ERL (2026 workshop paper): +7.8% success over ReAct on Gaia2, +5.2% over the strongest prior method, ExpeL at 50.9% (benchmark; seen only via search summary, not verified in full text) — [search result, alphaxiv](https://www.alphaxiv.org/abs/2603.24639.md)
- Generative Agents (2023): memory stream + periodic reflection (higher-level inferences written back into memory) + plans; ablation found observation, planning and reflection each contribute to believability (believability, not task success) — [Generative Agents](https://arxiv.org/abs/2304.03442)
- Voyager (2023): ever-growing library of executable, verified skills; 3.3x more unique items, 15.3x faster tech-tree milestones than prior SOTA in Minecraft (benchmark) — [Voyager](https://arxiv.org/abs/2305.16291)
- Agent Workflow Memory (2024): induces reusable workflows from past trajectories; reported +24.6% and +51.1% relative success on Mind2Web and WebArena (benchmark) — [AWM](https://arxiv.org/abs/2409.07429)
- SkillsBench (2026): **human-curated skills +16.2pp over no skills; LLM self-generated skills +0.0pp** (multi-task benchmark) — reported in [Experience Compression Spectrum, 2026-06](https://www.alphaxiv.org/abs/2604.15877.md), citing SkillsBench arXiv:2602.12670
- Experience Compression Spectrum (2026-06): memory (~5-20x compression), procedural skills (~50-500x), declarative rules (~1,000x+) are one axis; no surveyed system moves knowledge between levels; lifecycle management (retirement) is "neglected" — [Experience Compression Spectrum](https://www.alphaxiv.org/abs/2604.15877.md)
- Ratchet (arXiv v3 2026-08-07), hygiene for self-evolving skill libraries with Claude Opus 4.7: failure modes are **library drift** (library pushes held-out score below the no-skill control silently), **retrieval dilution** (near-duplicates and superseded entries; a superseded skill can be worse than none), regression between rounds, and **sensor failure** (an LLM judge's false passes stop eviction) — [Ratchet](https://www.alphaxiv.org/abs/2605.22148.md)
- Ratchet recipe and numbers (benchmark, MBPP+, 3 seeds): evict only with ≥100 trials and mean contribution ≤ −0.10 (lowering the floor to 20 with τ=0 drove performance below the no-skill control); cap 50 active skills; a meta-document constraining what may be authored (removing it cost the most); rollback after 5 rounds >0.10 below best (fired twice in 300 decisions). Held-out pass@1 0.258 → peak 0.658. "Maintenance is worth exactly what its sensor is worth"; eviction works only if the judge's false-pass rate < ~0.45 — [Ratchet](https://www.alphaxiv.org/abs/2605.22148.md)
- Experience-following (arXiv 2025-05, rev. 2025-10): agents copy retrieved memories when the new input is similar; errors in stored experiences propagate; "misaligned experience replay" (runs that looked right but mislead); later task outcomes can serve as free quality labels for stored memories (no numbers on the abstract page) — [Xiong et al.](https://arxiv.org/abs/2505.16067)

### Inferences
- For the trader: the 4 KB notes file is a single rewritten blob, which is exactly the shape ACE measured collapsing (18k → 122 tokens). Itemized lessons with IDs, an outcome counter per lesson, and append/update-by-delta (never a whole rewrite) is the evidence-backed shape; a hard size cap then forces eviction by measured contribution rather than by the model's sense of brevity.
- The trade record is the "reliable feedback" ACE and Ratchet say everything depends on: a lesson's helpful/harmful counter can be computed by code from realised sales, not judged by the model. That avoids Ratchet's sensor-failure and the experience-following error propagation.
- Self-written lessons without outcome grounding (SkillsBench +0.0pp, DC −3.7 on finance without labels) should be expected to add nothing or harm; market notes that are the agent's own unverified theories are this case.

### Gaps
- No source measured these methods over weeks of wall-clock time in a nonstationary market; all are episode/task benchmarks.
- ExpeL's and Generative Agents' ablation numbers not retrieved in full text this round; ERL figures seen only via a search summary.

## Decision journals and outcome tracking (log a prediction with each decision, score it later)

### Takeaway
Evidence that writing a prediction per decision and scoring it later improves later decisions exists only in forecasting-agent papers from 2026, and the abstracts give direction but not magnitudes. The mechanism that is supported is: resolved outcomes as the learning signal, revised into a small memory of calibration principles.

### Cited Findings
- ForecastCompass (arXiv 2026-05-29, NeurIPS 2026): two memories, *factor memory* (reusable predictive dimensions) and *reasoning memory* (probability updating, uncertainty handling, calibration principles), organised by a task taxonomy; "retrospective analyses of resolved forecasts" are the learning signal, revised by a verbalised procedure; reports improved probabilistic accuracy and calibration on Prophet Arena and FutureX with GPT-5-mini and Gemini-2.5-Flash (benchmark; no numbers on the abstract page) — [ForecastCompass](https://arxiv.org/abs/2605.30858)
- Other 2026 forecasting work with outcome memory: MemCast (hierarchical memory of forecasting experience, frozen LLM, time series) and a memory bank of post-hoc reflections whose stored calibration entries later runs retrieve (not verified beyond search summaries) — [MemCast](https://arxiv.org/html/2602.03164), [Last Mile of TS Forecasting](https://arxiv.org/html/2606.02497v1)
- Xiong et al.: future task evaluations can serve as quality labels for what was stored, i.e. score memories by later outcomes — [Xiong et al.](https://arxiv.org/abs/2505.16067)
- ACE's per-bullet helpful/harmful counters are the in-context form of the same ledger — [ACE full text](https://arxiv.org/html/2510.04618)

### Inferences
- For the trader: each buy/post already lands in the trade record; adding the expected sale price and expected time-to-sell at decision time turns it into a decision journal that code can score (realised vs expected) with no LLM judgement. The scored residuals, aggregated per item/strategy by an offline tool, are a calibration signal of the ForecastCompass kind.

### Gaps
- Found no source measuring, with numbers, that an LLM agent's later decisions improve because it reviewed its own scored predictions; no production evidence at all.

## Persistent plans vs replanning (strategy/tactics separation, revision triggers, drift and abandonment)

### Takeaway
Long-horizon business benchmarks show agents losing coherence (forgetting orders, false beliefs about state, "meltdowns", giving up with money left) and that this is not mainly caused by a full context window; more memory did not help. Planning every step hurts; plans with explicit, externally checked scope and revision only on feedback do better. No study cleanly measured strategy-level vs tactic-level revision triggers.

### Cited Findings
- Vending-Bench (arXiv 2025-02-20, benchmark): scratchpad, key-value store and vector DB with read/write/delete, 30k-token context. Failures **did not correlate with the context filling** (Pearson 0.167 between days until sales stopped and days until memory filled); Claude 3.5 Sonnet kept selling ~51 days after it filled. Very high variance: Sonnet mean net worth $2,217.93, worst run $476; o3-mini $906.86; one human run $844.05 — [Vending-Bench](https://arxiv.org/html/2502.15840v1)
- Vending-Bench: **larger memory hurt** — 60k-token agents did worse than 10k-token agents; memory-tool use did not differ across sizes. Common root error: misreading delivery state (believing an order arrived while in transit), which then cascaded into meltdown (Sonnet emailed the "FBI"), giving up with half the balance left (Gemini 1.5 Pro), or ~1,300 messages without a real tool call (o3-mini) — [Vending-Bench](https://arxiv.org/html/2502.15840v1)
- Vending-Bench 2 review (Epoch AI, 2026-10-21): when the window fills the harness keeps the system prompt, first message and newest 61% of messages and **deletes the rest with no summary** (86 times for GPT-6 Astra, 114 for Opus); a `create_reminder` planning tool reports success but never fires, so scheduled plans do not execute; Opus left ~130 emails unread nightly (~40% of its window). The review attributes Claude Opus 5.5's lower result ($9,235 ± $785 vs Gemini 4 Carbon $16,484 ± $1,096) to **weaker strategy, not context limits**; Opus concluded prices in filled slots could not be changed while Astra found a 3-turn workaround. Andon Labs' "good strategy" estimate is ~$63,000/yr. The review calls the long-horizon framing "poorly supported" and does not measure coherence over time — [Epoch review](https://epoch.ai/benchmarks/vending-bench-2/review)
- Source conflict: press coverage (2026-07) names Claude Opus 5 as Vending-Bench 2 leader at $11,181.87 over five runs; Epoch's later review uses Opus 5.5 and Gemini 4 Carbon. Leaderboards moved between dates — [TechCrunch 2026-07-29](https://techcrunch.com/2026/07/29/claude-opus-5-became-downright-ruthless-when-tasked-with-running-a-vending-machine/); [Epoch](https://epoch.ai/benchmarks/vending-bench-2/review)
- "Learning When to Plan" (arXiv 2025-09-03, rev. 2026-02-17, Crafter): planning before every action "is computationally expensive and degrades performance on long-horizon tasks"; never planning also limits performance; a learned when-to-plan policy is more sample-efficient and reaches more complex goals; such agents **can be steered by human-written plans, surpassing their independent capabilities** (no numbers in abstract) — [Learning When to Plan](https://arxiv.org/abs/2509.03581)
- A 2026-01 planning analysis: once actions follow local signals, early commitments become hard to revise and lock agents into irreversible trajectories (FLARE proposed) — [arXiv 2601.22311](https://arxiv.org/pdf/2601.22311). Task-Decoupled Planning (2026-01): the planner decides after execution feedback whether to continue or revise — [arXiv 2601.07577](https://arxiv.org/pdf/2601.07577). ReCAP (2025-10): hierarchical decomposition with observation-driven plan adaptation, no training — [ReCAP](https://arxiv.org/html/2510.23822v1)
- Anthropic harness (production engineering, 2025-11-26): later agents "declared victory too early" on seeing partial progress; fixed by a full-scope feature list (200+ features, JSON, all initially failing) that agents may only flip `passes` on, "It is unacceptable to remove or edit tests"; JSON chosen because the model is less likely to overwrite it inappropriately than Markdown — [Effective harnesses](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)

### Inferences
- The trader's risk is the Vending-Bench pattern: a wrong belief about state (e.g. what is posted, what sold) compounding, rather than "forgetting" per se. The defence that the evidence supports is state read from records each session, not remembered.
- A commitment device that worked in production is a plan file whose structure the agent cannot rewrite, only update fields of (Anthropic's feature list). For trading: strategies as entries with an explicit hypothesis, a review date and a kill criterion that the agent can mark but not silently delete — revision tied to a scored outcome, not to the agent's mood in one session.
- Epoch attributes Opus's weaker result to strategy quality and to giving up on a mechanic another model worked around; more memory would not have fixed that. Human-written strategy (the player's) steering the agent is supported by Learning When to Plan.

### Gaps
- No study found that measures plan-revision triggers or strategy drift as an explicit metric, or separates strategy from tactics with measured effect.

## Memory architectures for long-running agents (MemGPT/Letta, A-MEM, Mem0, structured state files, Anthropic memory tool, context editing, harnesses)

### Takeaway
Simple file-based memory the agent searches itself performs as well as or better than specialised memory systems; what matters is whether the agent decides well when to read and write. Anthropic's measured gains come from pairing a file memory with clearing stale tool results; its long-running harness relies on structured progress files, git and a startup routine rather than on compaction.

### Cited Findings
- Anthropic memory tool + context editing (2025-09-29): memory tool is a client-side file directory Claude creates/reads/updates/deletes across conversations; context editing clears stale tool calls/results near the limit. Internal agentic-search eval: memory tool + context editing **+39%** over baseline; context editing alone **+29%**; on a 100-turn web search eval, context editing completed workflows that otherwise failed and **cut token use 84%** (internal eval; no absolute scores or sample sizes given) — [Claude blog](https://claude.com/blog/context-management)
- Anthropic "Effective harnesses for long-running agents" (2025-11-26, engineering/production practice): "getting agents to make consistent progress across multiple context windows remains an open problem"; compaction alone was insufficient even for Opus 4.5. Design: an initializer session writes `init.sh`, `claude-progress.txt`, a feature list and a first git commit; each later session runs a fixed startup routine (read progress file, git log, feature list; run a smoke test to catch bugs left by the previous session), works one feature, commits and writes a progress note, leaving a clean state. Observed failures: one-shotting and running out of context mid-feature; premature victory; marking features done without end-to-end verification. **No quantitative results reported**; browser-based self-verification "dramatically improved performance" — [Effective harnesses](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)
- Mem0 (arXiv 2025-04-28, benchmark LoCoMo): +26% relative LLM-as-judge over OpenAI memory; 91% lower p95 latency and >90% token savings vs full context — [Mem0](https://arxiv.org/abs/2504.19413)
- Letta (2025-08-12): gpt-4o-mini agents storing histories in a file and searching with generic file tools scored **74.0% on LoCoMo**, above Mem0's best reported 68.5% (Letta disputes Mem0's MemGPT numbers; Mem0 did not respond). Conclusion: memory depends more on the agent deciding when/how to retrieve than on the mechanism; agents use filesystem tools well, likely from coding post-training; iterative agent-driven search beats single-hop memory tools; LoCoMo "may not be a very meaningful memory benchmark" — [Letta](https://www.letta.com/blog/benchmarking-ai-agent-memory)
- Vending-Bench: unbounded scratchpad/KV/vector memory did not prevent coherence loss, and a larger memory window hurt — [Vending-Bench](https://arxiv.org/html/2502.15840v1)
- Vending-Bench 2's harness deletes trimmed history without summary and erases earlier plans — [Epoch review](https://epoch.ai/benchmarks/vending-bench-2/review)

### Inferences
- For the trader: the current setup (files the agent reads, a small notes file, compaction) is already the shape the evidence favours (Letta, Anthropic). The gains are in what the files contain and who writes them: a fixed startup routine that reads ground-truth state (trade record, current posts) before acting, as in Anthropic's harness, addresses the Vending-Bench state-misbelief failure directly.
- Compaction is a lossy summary like Vending-Bench 2's trimming; anything strategic must live in files, not in the conversation.

### Gaps
- A-MEM and MemGPT/Letta tiered-memory papers not fetched this round; no measured comparison of memory designs on multi-week, non-QA tasks found.

## Separating offline analysis (backtests, scheduled reviews by code) from the in-the-moment agent

### Takeaway
The best-measured systems do the learning step separately from acting: ACE's offline mode beat its online mode when labels were available, Ratchet audits its judge offline before allowing eviction, and Anthropic's harness pushes verification into deterministic scripts and tests. Direct evidence on "scheduled reviews run by code" for trading agents was not found.

### Cited Findings
- ACE offline (adapt on training data, then deploy) vs online (adapt during test) on finance with labels: 81.9 vs 76.6; without labels online 72.9 — [ACE full text](https://arxiv.org/html/2510.04618)
- Ratchet: measure the judge's false-pass/false-fail rates offline before enabling eviction; rollback to best snapshot by a code rule — [Ratchet](https://www.alphaxiv.org/abs/2605.22148.md)
- Anthropic harness: `init.sh`, a smoke test at each session start, JSON feature list as an externally checked state; self-verification through end-to-end testing before marking done — [Effective harnesses](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)
- ForecastCompass: retrospective analysis of resolved forecasts as a separate revision step — [ForecastCompass](https://arxiv.org/abs/2605.30858)

### Inferences
- For the trader: scoring decisions against realised sales, computing per-strategy P&L and calibration, and proposing which notes entries to evict are all code jobs over the trade record and price history (the existing offline tools), run on a schedule; the agent then receives their output as facts, and its reflection is constrained to those facts. This matches every system above that avoided self-reinforcing errors.

### Gaps
- Found no paper or production report of an LLM trading/market agent with scheduled code-run reviews and a measured effect; the closest evidence is from coding and forecasting benchmarks.
