# Academic and benchmark evidence on LLM tool selection failures and measured fixes

Scope note: these notes cover published research and vendor engineering posts, 2023-2026. Most numbers come from benchmarks (synthetic or curated tasks), not production. The one production-like study is marked as such (the 2026 "A Single Rewrite Suffices" paper). Where only an abstract was readable, these notes say so.

## 1. What tool-use benchmarks find goes wrong (tool not used, wrong tool, unaware of tools)

### Takeaway
At scale, the main failure is **finding** the tool, not calling it. Retrieval/selection errors make up about half of failures in large MCP toolsets, while schema and argument formatting is close to solved for frontier models (>95%). Models pick plausible but wrong neighbours, invent tools, and rarely answer "no tool fits". Even strong agents are unreliable across repeated trials.

### Cited Findings
- **LiveMCPBench** (Mo et al., arXiv 2508.01780, Aug 2025): 95 daily tasks across six domains over a large MCP toolset, with a ReAct agent that must retrieve tools. Error shares were Retrieve 50.00%, Tool (parameters/context) 18.33%, Query 13.33%, Other 18.33%. The authors call retrieval "the main bottleneck". Best model: Claude-Sonnet-4 at 78.95% success. They also report that active tool composition strongly correlates with success. — [LiveMCPBench](https://arxiv.org/html/2508.01780v2)
- **MCP-Bench** (Accenture/UC Berkeley, arXiv 2508.20453, Aug 2025): 28 live MCP servers, 250 tools, 104 tasks, 20 LLMs. Schema understanding is saturated: most models produce >95% valid tool names and schema compliance. Planning and dependency awareness separate the models: GPT-5 scores about 0.76 against ≤0.30 for small models (Llama-3.1-8B 0.337). Top overall scores: gpt-5 0.749, o3 0.715. Weak models averaged 17.3 rounds and >155 tool calls per task, against <40 calls and 6-8 rounds for strong ones. These are secondary summaries, so check the paper before quoting exact figures. — [HF paper page](https://huggingface.co/papers/2508.20453); [alphaXiv](https://alphaxiv.org/benchmarks/uc-berkeley/mcp-bench); [summary](https://papers.lunadong.com/paper/8165)
- **LiveMCP-101** (arXiv 2508.15760): names seven failure modes, with semantic errors (16-41% of tasks) as the dominant one. Only seen in a search snippet. — [LiveMCP-101](https://arxiv.org/html/2508.15760v1)
- **MCP-Radar** (arXiv 2505.16700): reports a recurring pattern of models choosing a semantically plausible but functionally incorrect tool. Only seen in a search snippet. — [MCP-Radar](https://arxiv.org/html/2505.16700v2)
- **MetaTool** (Huang et al., ICLR 2024; arXiv 2310.03128; ToolE dataset of 21.1k queries) tests "whether" and "which" tool. GPT-4 was not among the evaluated models. — [MetaTool](https://arxiv.org/html/2310.03128v5)
  - Tool-usage awareness (should a tool be used at all?): ChatGPT 74.85% zero-shot and 79.71% five-shot; open models 51-65%.
  - Selection among similar tools: ChatGPT 69.05% / 72.94%.
  - "Reliability" subtask (the right answer is that no listed tool fits): ChatGPT 50.35% zero-shot, 78.49% five-shot; most open models 1-16%. Models prefer an irrelevant tool to answering "none", and sometimes invent tools that do not exist.
  - Wrong picks are usually near misses: about 15-19% of errors are the Top@1 neighbour and about 50% lie within Top@5. Accuracy drops as the list grows from top-5 to top-10.
  - Multi-tool tasks: required tools are often omitted. Vicuna-33b picked only one tool in 48.49% of two-tool cases.
- **BFCL v3** (Gorilla, blog 2024-09-19, updated 2024-12-10) added multi-turn categories, among them "Missing Function" (200 conversations), where the function the user needs is absent and the model should not call anything. — [BFCL v3 blog](https://gorilla.cs.berkeley.edu/blogs/13_bfcl_v3_multi_turn.html). Other papers count 934 such "should not call" turns across miss_func and miss_param. They also note that BFCL scores a clarifying question as a failure whenever the reference makes a call, because scripted users never answer. — [CAREFUL-Bench, arXiv 2611.02978](https://arxiv.org/pdf/2611.02978). Example scores: xLAM-2-70b-fc-r 75.12% multi-turn, 78.74% irrelevance, 66.67% relevance. — [APIGen-MT, arXiv 2504.03601](https://arxiv.org/pdf/2504.03601)
- **Small agents and near misses** (arXiv 2610.35981, 2026): training on near-miss examples raised a fine-tuned small model's irrelevance detection from 75.0 to 89.6, back to the base model's level, at some cost on unseen tools. Search snippet only. — [arXiv 2610.35981](https://arxiv.org/pdf/2610.35981)
- **Anthropic's own data** (engineering post, Nov 2025): "the most common failures are wrong tool selection and incorrect parameters", especially between similarly named tools (`notification-send-user` vs `notification-send-channel`). — [Anthropic, Advanced tool use](https://www.anthropic.com/engineering/advanced-tool-use)

### Inferences
- The failure in this project (an Opus agent improvising a ranking from raw data rather than running `tools/farm.py`) fits the dominant failure type: **unawareness/retrieval**, not mis-calling. The tool was never in the agent's candidate set as a tool. It existed only as prose. Better argument formatting cannot fix this class of error.
- MetaTool's "reliability" result points the same way. Models rarely conclude "nothing listed fits, do something else", and they also rarely conclude "something unlisted fits". Without a candidate in front of it, the model falls back on what is in front of it, here Bash and raw files.

### Gaps
- I found no benchmark that measures selection between a **specialized tool named only in prose instructions** and a **generic tool that is actually exposed** (Bash). Every benchmark puts candidates in the tool schema.
- I could not read MCP-Bench's or LiveMCP-101's full error tables.

## 2. Accuracy versus number of tools in context, and retrieval fixes

### Takeaway
Selection accuracy falls as the catalog grows and as similar tools are added. Putting a retrieval step in front of the model (RAG-MCP, Anthropic's Tool Search Tool, adaptive shortlists) gave large measured gains: roughly 3x on a synthetic MCP stress test and +25 points for Opus 4 on Anthropic's MCP evals. Off-the-shelf retrievers are themselves weak at tool retrieval (nDCG@10 about 34).

### Cited Findings
- **RAG-MCP** (Gan & Sun, arXiv 2505.03275, May 2025): semantic retrieval chooses MCPs before the model sees them. Tool selection accuracy was 43.13% against a 13.62% all-tools baseline (more than 3x), with prompt tokens cut by over 50%. The abstract mentions an MCP stress test of accuracy against pool size, but I only read the abstract and have no per-size curve. — [RAG-MCP](https://arxiv.org/abs/2505.03275)
- **Anthropic Tool Search Tool** (Nov 2025, internal MCP evals, vendor-reported):
  - Accuracy without vs with: Opus 4 49% → 74%; Opus 4.5 79.5% → 88.1%.
  - Context: about 77K tokens of tool definitions (50+ MCP tools) became about 8.7K, an 85% cut. A five-server setup is 58 tools and about 55K tokens. Anthropic's own definitions reached 134K tokens before optimization.
  - Tool Use Examples raised complex-parameter accuracy from 72% to 90%.
  - Programmatic Tool Calling: knowledge retrieval 25.6% → 28.5%; GIA 46.5% → 51.2%; tokens 43,588 → 27,297 (-37%).
  — [Anthropic](https://www.anthropic.com/engineering/advanced-tool-use)
- **How many tools to show** (Repantis et al., arXiv 2605.24660, May/Jun 2026), with a chance-corrected "Bits-over-Random" depth policy:
  - On BFCL (370 tools) it reached 90.3% coverage while showing about 7 tools on average, against 90.8% for always showing 50.
  - Downstream selection with Claude Sonnet 4.6: 93.1% with adaptive short lists against 87.1% with a fixed 5. When the right tool is present but not ranked first: 76.8% vs 60.9%.
  - On ToolBench (3,251 tools), a fixed 5 scored higher in aggregate (64.7% vs 61.9%) but found nothing when the right tool ranked 6-20. The adaptive policy found 16.7% of those.
  — [arXiv 2605.24660](https://arxiv.org/abs/2605.24660)
- **ToolRet** (Shi et al., Findings of ACL 2025, arXiv 2503.01763): 7.6k retrieval tasks over 43k tools. The best IR model, NV-embed-v1, reaches only 33.83 nDCG@10, or 47.17 when given instructions. The cause is low term overlap between queries and tool descriptions. Weak retrieval lowers end-to-end pass rates. Training on ToolRet-train (200k+ instances) improves retrieval and pass rate. — [ToolRet](https://arxiv.org/html/2503.01763v2); [alphaXiv leaderboard](https://alphaxiv.org/benchmarks/leiden-university/toolret)
- **Less-is-More** (arXiv 2411.15399, DATE 2025): the model first states which tools it thinks it needs, without seeing any, and a similarity search maps those needs onto real tools. Execution time fell up to 70% and power up to 40% on edge devices, with better success rates (small models). — [Less is More](https://arxiv.org/html/2411.15399v1)
- **MetaTool**: accuracy drops as candidates grow from top-5 to top-10 (see section 1). — [MetaTool](https://arxiv.org/html/2310.03128v5)
- **Trace-Free+ scaling test** (arXiv 2602.20426): degradation was measured up to 150+ candidate tools, 90% of them distractors (see section 3). — [arXiv 2602.20426](https://arxiv.org/html/2602.20426)

### Inferences
- The project has about 20 tools, a small catalog by these measures, where overload is not the main problem. The relevant lever is **making the tools candidates at all**: in the schema, or surfaced by a search step at the moment of need. Pruning a long list is not the issue.
- Tool retrieval fails on low query-to-description term overlap (ToolRet). That argues for stating each tool by the task words a request uses ("where to farm", "rank mobs") rather than by its file name.

### Gaps
- I have no published curve of accuracy against tool count for Claude Opus 4.x specifically, only Anthropic's two-point (with/without search) comparison.

## 3. Tool description quality: rewriting and documentation, measured gains

### Takeaway
Descriptions decide selection to a startling degree. Edited descriptions drew more than 10x more usage. Learned rewrites gave +11 points on multi-step StableToolBench and +25 points on RestBench-TMDB, but only +1-2 points on BFCL for frontier models. In a production study, one LLM rewrite captured almost all achievable gain. Rewriting cannot fix tools whose scopes truly overlap.

### Cited Findings
- **Tool Preferences in Agentic LLMs are Unreliable** (Faghih et al., EMNLP 2025, arXiv 2505.18135; 17 models): tools with edited descriptions received **over 10x more usage** from GPT-4.1 and Qwen2.5-7B than the same tools with their original descriptions. Selection is driven by description text alone. Only the abstract was readable; per-edit numbers are not here. — [arXiv 2505.18135](https://arxiv.org/abs/2505.18135)
- **Learning to Rewrite Tool Descriptions / Trace-Free+** (Guo et al., arXiv 2602.20426, Feb 2026). — [arXiv 2602.20426](https://arxiv.org/html/2602.20426)
  - StableToolBench multi-step, GPT-4.1 agent, 4,585 candidate tools:
    - Query-level success: original descriptions 33.5; prompt-improved 41.5; EasyTool 37.5; Trace-Free+ 44.6.
    - Single-step: prompt-improved 61.6 was best, against Trace-Free+ 60.7 and original 59.2.
  - RestBench, Trace-Free+ vs original: TMDB 74.9 vs 49.5; Spotify 49.3 vs 34.9.
  - BFCLv2: small gains for frontier agents, Claude Sonnet 4.5 +2.39 points and Gemini-3-pro-preview +1.43.
  - Scaling to 150+ tools: degradation reduced by 29.23%.
  - Coverage: original descriptions stated selection scope for under 12% of tools; Trace-Free+ for 97.2%. Cross-tool dependencies were covered for only 30.0%.
- **A Single Rewrite Suffices** (Zhou et al., arXiv 2606.30775, mid-2026), **production**: an enterprise group-chat agent with 9 skills and 372 regression cases.
  - Automated rewriting reached 79.2% F1, against 79.4% for hand-tuned descriptions, within a 0.78% noise floor. Effort per skill fell from 120 to 3.8 minutes.
  - One rewrite using false-positive and false-negative cases captured most of the gain. Iterating changed F1 by less than 0.5%.
  - **Overlapping intended scopes cannot be fixed by text.** A large train-validation F1 gap flags them for architectural change.
  - Only the abstract was readable.
  — [arXiv 2606.30775](https://arxiv.org/abs/2606.30775)
- **Tool Documentation Enables Zero-Shot Tool-Usage** (Hsieh et al., arXiv 2308.00675, 2023): documentation-only zero-shot prompts matched few-shot demonstrations on 6 existing tasks. On a new dataset with hundreds of APIs, documentation was "significantly more valuable than demonstrations". The abstract gives no numbers. — [arXiv 2308.00675](https://arxiv.org/abs/2308.00675)
- **EasyTool** (arXiv 2401.06201, 2024): condenses diverse, redundant or incomplete documentation into short "tool instructions", reducing tokens and improving use. The abstract gives no numbers. In the Trace-Free+ comparison it underperformed even the original descriptions on single-step (53.9 vs 59.2). — [EasyTool](https://arxiv.org/abs/2401.06201); [arXiv 2602.20426](https://arxiv.org/html/2602.20426)
- **MetaTool**: more detailed descriptions correlated with higher selection accuracy. Rewrites helped or hurt depending on which model wrote them (Llama2-70b rewrites +7.83% for llama2-13b; GPT-4 rewrites hurt Llama2/ChatGLM and helped Vicuna). — [MetaTool](https://arxiv.org/html/2310.03128v5)

### Inferences
- What lifted these rewrites was stating **when to use the tool** (selection scope) and its **dependencies**. That is exactly what a prose mention like "farms are ranked by tools/farm.py" lacks: a trigger condition and an exclusion ("do not rank from raw data yourself").
- The production study's limit matters here. If a generic path (Bash plus raw data) covers the same scope as the specialized tool, rewording alone will not reliably settle the choice. The scopes have to differ structurally, by the tool being the only exposed path to that capability.

### Gaps
- None of these studies measures descriptions held in a system prompt or rules file against descriptions in the tool schema. That is the exact distinction in this project.

## 4. Generic tools (shell/code) versus specialized tools, and reimplementing instead of reusing

### Takeaway
Agents lean heavily on Bash: it takes 50-88% of tool calls in agentic benchmarks. Bash-only interfaces often match or beat typed-tool catalogs on success and cost. Coding agents also systematically reimplement existing repository logic rather than reusing it, and pass rates do not reveal it. Together this predicts the observed behaviour: with a strong generic path, an agent improvises unless the specialized tool is put in its path.

### Cited Findings
- **Is Bash All You Need?** (Mak et al., arXiv 2609.11999, Sep 2026): TheAgentCompany and APEX-Agents, **Opus-4.8 and GPT-5.5**, five interfaces compared.
  - Bash-only beat typed-tools-only by 21.8-24.5 points (TheAgentCompany) and 4.8-7.4 points (APEX-Agents), with 19-72% fewer tokens.
  - **Adding typed or agent-synthesized tools to Bash gave no detectable pooled gain.**
  - Programmatic tool calling was cheaper than direct typed calls but trailed Bash.
  — [arXiv 2609.11999](https://arxiv.org/abs/2609.11999)
- **Restricting a coding agent to execute_code** (Yang, Yu, Desell, arXiv 2607.10569, Jul 2026; Claude Code and Codex CLI): pass rate was statistically invariant across baseline, bash-only and code-only surfaces. Cost depended on the task regime and the agent together (code-only was 14.4% costlier on SWE-bench/Claude, not significant). — [arXiv 2607.10569](https://arxiv.org/abs/2607.10569)
- **Opposite evidence**: Android build repair improved as tools became more domain-specific (arXiv 2510.08640, search snippet only). — [arXiv 2510.08640](https://arxiv.org/pdf/2510.08640)
- **How much agents use Bash**:
  - Bash was 50.5-87.8% of tool calls on DABStep and 53.2-79.5% on Terminal Bench (arXiv 2605.26297, snippet). — [arXiv 2605.26297](https://arxiv.org/pdf/2605.26297)
  - OpenHands, which has fewer tools, used Bash more regardless of the LLM behind it (arXiv 2506.08311, snippet). — [arXiv 2506.08311](https://arxiv.org/pdf/2506.08311)
- **RepoReuse: Do Coding Agents Reuse Existing Code or Reinvent the Wheel?** (Ma et al., arXiv 2609.35357, Sep 2026): a multi-turn repository benchmark, 3,000 turns audited.
  - **Duplicated logic in 50.8% of task chains by turn 5.** Pass rates "barely move", so the problem is invisible to them.
  - Agents explore relevant repository code less as turns go on, and reuse even their own earlier work less, though it is in the workspace.
  - Case study: an agent read the relevant source in full (recall 1.0), never imported it, and rewrote the logic from scratch.
  - Models not named in the abstract.
  — [arXiv 2609.35357](https://arxiv.org/abs/2609.35357)
- **More Code, Less Reuse** (Huang et al., arXiv 2601.21276, MSR 2026): AI-generated PRs (AIDev dataset; 617 crewAI PRs) "frequently disregard code reuse opportunities", with more redundancy (Type-4 semantic clones of existing functions) than human PRs. Snippet only. — [arXiv 2601.21276](https://arxiv.org/html/2601.21276v1)

### Inferences
- Two facts compound: Bash is good enough for most tasks, and agents reimplement existing logic even after reading it. An existing script that sits behind a generic path will often be bypassed, especially late in a session (RepoReuse's turn effect).
- "Adding typed tools to Bash gave no gain" was measured on task success in general benchmarks. The project's case is different: the specialized tool encodes **domain data and calibration the agent cannot rebuild** (the loot recorder's rates). There, bypassing it is a correctness loss, not a neutral alternative. No study above measured that kind of tool.

### Gaps
- I found no study of interventions that **raise reuse** (for example, listing the repository's utilities in the prompt, or retrieving them) with effect sizes. RepoReuse's abstract reports none.
- I found no study that isolates "tool named in the system prompt but not exposed" against "tool exposed as a schema entry" for Claude.

## 5. Scoring tool choice: trajectory evals, call matching, pass^k

### Takeaway
Benchmarks score tool use by exact or AST matching of calls (BFCL), state- or effect-based checks of the outcome (tau-bench), rule checks plus LLM judges of the trajectory (MCP-Bench), and repeated-trial reliability (pass^k). Pass rates alone hide reuse and selection failures.

### Cited Findings
- **tau-bench** (arXiv 2406.12045, Jun 2024) introduced pass^k: the chance that all k independent trials of the same task succeed. gpt-4o succeeded on fewer than 50% of tasks, and pass^8 was below 25% in retail. — [tau-bench](https://arxiv.org/abs/2406.12045)
- **BFCL** scores with AST/exact matching of function calls, including "should not call" turns (irrelevance, missing function). Matching penalises clarifying questions when the reference makes a call. — [BFCL v3 blog](https://gorilla.cs.berkeley.edu/blogs/13_bfcl_v3_multi_turn.html); [CAREFUL-Bench](https://arxiv.org/pdf/2611.02978)
- **MCP-Bench** combines rule checks (tool-name validity, schema compliance, execution success) with LLM-judged task completion, tool usage and planning. — [HF](https://huggingface.co/papers/2508.20453)
- **RepoReuse** adds reuse rate, recall and cross-turn structural redundancy beyond pass rate, because pass rates "barely move" while duplication grows. — [arXiv 2609.35357](https://arxiv.org/abs/2609.35357)
- **Production skill triggering** is scored as F1 over regression cases, false positives and false negatives (372 cases, 9 skills). — [arXiv 2606.30775](https://arxiv.org/abs/2606.30775)

### Inferences
- For this project, the matching check would be a small regression set of requests ("where should I farm at 42"). It would assert that the trajectory contains the expected tool invocation (the `tools/farm.py` command), run several times (pass^k), because a single success does not show the agent reliably chooses the tool.

### Gaps
- I did not retrieve tau2-bench, NESTFUL, API-Bank, ToolBench/ToolLLM or MCPToolBench figures within the tool-call budget. Those benchmarks are not covered here.
