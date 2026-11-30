# Role-diverse multi-agent designs for decisions and long-horizon strategy (vs a single agent)

Research date: 2026-11-30. Relevance frame: one Claude Opus agent trades a WoW auction house for weeks; would adding a skeptic, risk manager, or strategist agent make it more consistently profitable?

Note on sourcing: items marked "(not re-fetched this session)" come from the paper's known abstract and are cited to its arXiv page, but their text was not re-read during this research. Treat them as lower confidence than the rest.

## 1. Multi-agent debate (MAD) and its critiques: does debate beat self-consistency or a single strong model at equal compute?

### Takeaway
The original debate papers (2023) reported gains over a single sample. Since 2024, compute-matched re-evaluations find the following:
- Debate mostly fails to beat self-consistency (majority vote over independent samples) or CoT at equal cost.
- Most of debate's measured gain is the voting, not the exchange of arguments.
- The one change that reliably helps is using **different models**, not different personas of one model.

### Cited Findings
- **Du et al. 2023, "Improving Factuality and Reasoning through Multiagent Debate":** several instances of one model propose answers and revise over rounds. They report gains over single-agent answers on arithmetic, GSM8K, biographies and chess-move validity. The baselines were not compute-matched against self-consistency. (not re-fetched this session) — [arXiv 2305.14325](https://arxiv.org/abs/2305.14325)
- **Liang et al. 2023, "Encouraging Divergent Thinking… through Multi-Agent Debate":** an affirmative and a negative debater plus a judge. Its motivation is "Degeneration-of-Thought": a single self-reflecting model, once confident, stops producing new ideas. Debate is proposed as the fix. (not re-fetched this session) — [arXiv 2305.19118](https://arxiv.org/abs/2305.19118)
- **Smit et al., ICML 2024, "Should we be going MAD?":** a large benchmark of debate protocols against self-consistency and ensembling. Debate "in its current form" did not reliably beat these simpler methods. Tuning the agents' agreement level made one protocol beat the non-debate ones, so the result is sensitive to hyperparameters. — [PMLR v235](https://proceedings.mlr.press/v235/smit24a.html); [arXiv](https://arxiv.org/html/2311.17371v3)
- **Zhang et al., Feb–Jun 2025, "Stop Overvaluing Multi-Agent Debate":** 5 MAD methods, 9 benchmarks, 4 foundation models.
  - MAD "often fail[s] to outperform" CoT and self-consistency while using "significantly more inference-time computation".
  - Model heterogeneity (different LLMs in the debate) is called a "universal antidote" that consistently improves MAD.
  - It also criticizes the field's evaluation: weak baselines, narrow benchmarks, inconsistent setups.
  - [arXiv 2502.08788](https://arxiv.org/abs/2502.08788)
- **Budget-aware evaluation, EMNLP 2024:** CoT plus self-consistency is "remarkably competitive". Unlike self-consistency, MAD and Reflexion can get **worse** as the compute budget grows. — [ACL Anthology 2024.emnlp-main.1112](https://aclanthology.org/2024.emnlp-main.1112.pdf); [arXiv 2406.06461](https://arxiv.org/html/2406.06461v3)
- **AWS study, May 2026:** "majority voting alone accounts for most of the performance gains attributed to multi-agent debate." Debate only slightly beats voting on average, with many per-task wins and losses cancelling out. — [arXiv 2605.09618](https://arxiv.org/pdf/2605.09618) (from the search snippet; full text not read)
- **Contrary result, 2026:** at an equal compute budget, debate beats self-consistency by 1.3 points and mixture-of-agents beats it by 2.7 points. Self-consistency saturates earlier, and the multi-agent gains persist on harder tasks. — [arXiv 2605.01566](https://arxiv.org/pdf/2605.01566) (from the search snippet)
- **RedDebate (2025), safety rather than accuracy:** at matched budgets self-consistency plateaus or becomes unstable over revisions, while debate cuts safety errors more reliably. — [arXiv 2506.11083](https://arxiv.org/pdf/2506.11083)
- **Wang et al. 2024, "Rethinking the Bounds of LLM Reasoning: Are Multi-Agent Discussions the Key?":** a single agent with a strong, demonstration-rich prompt roughly matches the best multi-agent discussion. Discussion helped mainly when prompts lacked demonstrations. (not re-fetched this session) — [arXiv 2402.18272](https://arxiv.org/abs/2402.18272)

### Inferences
- The well-measured "debate gain" breaks down into two parts:
  - The ensemble/vote effect, which independent samples give more cheaply.
  - A small and inconsistent argument-exchange effect.
- For a trading agent, sampling the same decision N times independently and acting on the consensus or the spread is the compute-matched baseline any "skeptic agent" design must beat.
- Model diversity is the one lever that repeatedly helps. Persona diversity on one model is not established as helping (see section 2).

### Gaps
- Almost all MAD evidence is single-shot question answering (math, MMLU, medical QA). I found no compute-matched debate study on sequential decisions with delayed rewards.
- The 2026 papers above (2605.09618, 2605.01566) were seen only through search snippets.

## 2. Persona and role diversity: do distinct personalities give real diversity of reasoning? Silicon crowds and ensemble forecasting

### Takeaway
Prompting one model with different personas produces surface diversity, but the reasoning homogenizes. Agents that interact converge further, especially under an "authority" agent. Measured crowd gains in forecasting came from averaging **different models** (12 LLMs). Even then the crowd only matched, not beat, a human crowd, and it shared biases.

### Cited Findings
- **Schoenegger, Tuminauskaite, Park, Tetlock, *Science Advances*, Nov 2024 ("Wisdom of the Silicon Crowd"):**
  - Setup: an ensemble of **12 different LLMs** forecast **31** binary questions, compared with **925** human forecasters in a 3-month tournament.
  - Result: the LLM crowd beat a no-information benchmark and was statistically indistinguishable from the human crowd (preregistered).
  - Shared bias: an acquiescence bias, with mean forecasts above 50% although outcomes were split close to 50/50.
  - Study 2: showing GPT-4 and Claude 2 the human median improved their accuracy by 17–28%, but a simple average of human and machine forecasts did better.
  - [arXiv 2402.19379](https://arxiv.org/abs/2402.19379); [PMC](https://www.ncbi.nlm.nih.gov/pmc/articles/PMC11800985/)
- **"The Chameleon's Limit" (NeurIPS 2026 listing):**
  - It tested 10 LLMs with up to 1,144 personas built from 26 dimensions.
  - It found "Persona Collapse": personas homogenize structurally, and the degree depends on the dimension and domain.
  - The configurations with the highest per-persona fidelity produced the **most stereotyped** populations.
  - [arXiv 2604.24698](https://arxiv.org/pdf/2604.24698); [NeurIPS](https://neurips.cc/virtual/2026/169197)
- **Chen et al., ACL 2026 Findings, "Diversity Collapse in Multi-Agent LLM Systems":**
  - Agents shared one model and differed only in persona prompts and topology.
  - Collapse comes from "structural coupling", meaning the interaction itself narrows exploration.
  - Dense communication topologies speed up premature convergence, and larger groups give diminishing returns.
  - Authority-led groups suppress diversity more than groups led by junior agents.
  - A "compute efficiency paradox": stronger, more aligned models give less marginal diversity.
  - The authors recommend preserving independence and disagreement.
  - [arXiv 2604.18005](https://arxiv.org/abs/2604.18005)
- **Herding (2026):** multi-agent LLM systems are vulnerable to herding and runaway cascades. The paper also notes that persona prompting raises response diversity systematically (citing Fröhling et al. 2025). — [arXiv 2610.30769](https://arxiv.org/pdf/2610.30769) (search snippet)
- **Lexical diversity (2025):** persona prompting raises lexical diversity, more so in larger models. This measures diversity of wording, not of reasoning. — [arXiv 2505.17390](https://arxiv.org/pdf/2505.17390v2)
- **Deliberation (2026):** a pilot (N=60) found persona prompting does not restore human-like group deliberation dynamics. — [arXiv 2608.10186](https://arxiv.org/pdf/2608.10186)
- **Li, Lin, Xia, Jin (Princeton), Feb 2025, TMLR 2026, "Rethinking Mixture-of-Agents":**
  - Self-MoA aggregates many samples from the **single best** model.
  - It beats mixed-model MoA by **6.6%** on AlpacaEval 2.0. Mixing different LLMs often lowers average quality.
  - In a task built to favour mixing, only two mixed strategies beat Self-MoA, by 0.17% and 0.35%.
  - This conflicts with the original MoA paper (Wang et al. 2024), which found mixing different models helped.
  - [arXiv 2502.00674](https://arxiv.org/abs/2502.00674); [original MoA, arXiv 2406.04692](https://arxiv.org/pdf/2406.04692)

### Inferences
- There is a tension between two findings:
  - Zhang et al. say heterogeneous models help debate.
  - Li et al. say mixing in weaker models hurts aggregation.
- These fit together if the benefit of diversity holds only when the added models are roughly as strong as the best one. Otherwise quality dilution dominates.
- For one Opus agent, a "skeptic persona" on the same Opus model is the configuration with the weakest evidence: same model, persona-only diversity, and interaction that couples the agents.
- If diversity is wanted, independent (non-interacting) samples or a different strong model are the measured levers.
- A "risk manager" agent that is senior or authoritative is the configuration the collapse study found most homogenizing.

### Gaps
- I found no study measuring whether persona diversity improves **decision payoffs** (as opposed to text diversity or QA accuracy).
- I did not confirm the heterogeneous-model appendix result of 2604.18005.

## 3. Financial multi-agent frameworks (TradingAgents, FinCon, FinAgent, FinMem): strength of evidence

### Takeaway
The headline results are all short backtests on a handful of large-cap US stocks. Most have no compute-matched single-agent baseline and no ablation of the role structure. Several test windows fall inside or near the LLM's training-data period. The only large, bias-controlled re-test (FINSABER, KDD 2026) found the reported LLM advantages "deteriorate significantly" over 20 years and 100+ symbols. No framework has published live-money results showing that role separation causes profit.

### Cited Findings
- **TradingAgents (Xiao, Sun, Luo, Wang; arXiv Dec 2024, v7 Jun 2025; ICML 2025 listing):**
  - Roles: fundamental, sentiment, news and technical analysts; bull and bear researchers who debate; a trader; a risk-management team; a fund manager.
  - Models: gpt-4o-mini or gpt-4o as "quick-thinking" models and o1-preview as the "deep-thinking" model.
  - Backtest: **Jan 1 – Mar 29, 2024 (about 3 months)**, with results tabled for **3 stocks** (AAPL, GOOGL, AMZN). The authors say the window was short because of LLM cost.
  - Baselines: rule-based only (Buy & Hold, MACD, KDJ&RSI, ZMR, SMA). There is no single-LLM-agent baseline.
  - Cumulative return: AAPL 26.62% vs best baseline 2.05%; GOOGL 24.36% vs 7.78%; AMZN 23.21% vs 11.01%.
  - Sharpe ratios of 8.21, 6.39 and 5.60. The authors footnote that the AAPL Sharpe exceeds their expected range.
  - **No ablation** removes the debate or the risk team.
  - There are internal inconsistencies: the text says MDD stayed "not exceeding 2" while the table shows AMZN at 2.11, and ZMR has a lower MDD than TradingAgents on AAPL.
  - [arXiv 2412.20138 v6](https://arxiv.org/html/2412.20138v6); [project page](https://tradingagents-ai.github.io)
- **FinCon (Yu, Yao, Li et al., NeurIPS 2024):**
  - Structure: a manager–analyst hierarchy, with GPT-4-Turbo at temperature 0.3 for every agent.
  - Training: Jan 3 – Oct 4, 2022. Test: **Oct 5, 2022 – Jun 10, 2023.**
  - Assets: 8 single stocks plus two 3-stock portfolios.
  - Reported medians over 5 runs, for example TSLA CR 82.9% (Sharpe 1.97), and Portfolio 1 CR 113.8% (Sharpe 3.27).
  - Its ablations matter most for this question:
    - Removing the cross-episode belief update (CVRF, a critic that compares trajectories to P&L and distils "conceptual" lessons) dropped GOOG from +25.1% to −11.9%, and Portfolio 1 from 113.8% to 28.4%.
    - Removing within-episode CVaR risk control dropped NIO from +17.5% to −52.9%, and Portfolio 1 to 14.7%.
  - The paper does not discuss leakage.
  - [arXiv 2407.06567 v3](https://arxiv.org/html/2407.06567v3); [NeurIPS](https://proceedings.neurips.cc/paper/2024/hash/f7ae4fe91d96f50abc2211f09b6a7e49-Abstract-Conference.html)
- **FINSABER (Li, Kim, Cucuringu, Ma; arXiv May 2025, v5 Feb 2026; accepted KDD 2026):**
  - It re-tested timing strategies, including LLM ones such as FinAgent, over about 20 years and 100+ symbols.
  - It handled survivorship (delisted stocks included) and look-ahead bias (inputs aligned to each window).
  - Prior LLM advantages "deteriorate significantly". The strategies are too conservative in bull markets and take disproportionate losses in bear markets.
  - The authors blame survivorship and data-snooping biases, and recommend regime-aware risk control "rather than simply adding framework complexity".
  - [arXiv 2505.07078](https://arxiv.org/abs/2505.07078)
- **LiveTradeBench (UIUC, Nov 2025):**
  - A live, streaming evaluation over 50 days of 21 LLMs, on US stocks and Polymarket, which avoids backtest leakage by construction.
  - High LMArena scores did not imply better trading.
  - It compares single models, not role-diverse architectures.
  - [arXiv 2511.03628](https://arxiv.org/html/2511.03628v1)

### Inferences
- **Leakage:** FinCon's test window (Oct 2022 – Jun 2023) likely precedes GPT-4-Turbo's training cutoff (late 2023 for the April 2024 snapshot, from general knowledge; not verified this session). That allows look-ahead through the model's memory of prices and news. TradingAgents' Q1 2024 window is after the gpt-4o and o1-preview cutoffs (about Oct 2023, same caveat), which is better, but it is only 3 months on 3 mega-caps in a rising market.
- **Ablations:** FinCon's ablations are the strongest evidence in this set for "role-like" components. But what they credit is **(a) a reflection loop that compares beliefs to realized P&L across episodes** and **(b) a quantitative risk rule (CVaR)**. Neither is evidence that a separate persona is needed. Both could be done by one agent with a ledger and a hard risk limit.
- **Relevance to the AH agent:** a weekly reflection step that compares past predictions to realized auction sales, plus hard, numeric risk limits (per-item exposure, a capital share per bet), are the measured-useful parts. A "bull vs bear" chat is the unmeasured part.

### Gaps
- I found no ablation in any of these papers comparing role-diverse multi-agent against a compute-matched single agent with the same tools and data.
- FinMem and FinAgent were not individually examined. FINSABER corrected its FinAgent numbers in a revision note.
- I found no audited live-money results for TradingAgents or FinCon. Alpha Arena and StockBench results were not found in this session.

## 4. Failure taxonomies and the industry views (MAST, Anthropic, Cognition)

### Takeaway
Multi-agent failures are mostly design and coordination failures: lost context, conflicting implicit assumptions, and weak verification. Anthropic's large measured gain (+90.2%) is for breadth-first parallel **research**, and it is explained mostly by spending more tokens. Anthropic and Cognition both say tightly coupled tasks with shared context (coding, and by analogy one evolving trading strategy) suit multi-agent designs poorly.

### Cited Findings
- **MAST, "Why Do Multi-Agent LLM Systems Fail?" (Cemri, Pan, Stoica et al., Berkeley; arXiv Mar 2025; NeurIPS 2025):**
  - Built from 7 frameworks (MetaGPT, ChatDev, HyperAgent, OpenManus, AppWorld, Magentic, AG2).
  - It found 14 failure modes in 3 categories: specification/system design, inter-agent misalignment, and task verification.
  - Annotator agreement: Cohen's κ = 0.88. The dataset has about 1,600 annotated traces.
  - The authors argue failures "often stem from system design issues", needing structural redesign rather than prompt fixes.
  - [arXiv 2503.13657](https://arxiv.org/html/2503.13657v3); [NeurIPS](https://neurips.cc/virtual/2025/poster/121528)
- **Anthropic, "How we built our multi-agent research system", Jun 13, 2025:**
  - Setup: an Opus 4 lead with Sonnet 4 subagents. It beat single-agent Opus 4 by **90.2%** on an internal research eval.
  - On BrowseComp, three factors explained 95% of variance, and **token usage alone explained 80%**. Upgrading the model gave more than doubling the token budget.
  - Token cost: multi-agent runs use about 15× the tokens of chat, against about 4× for a single agent.
  - Suited to breadth-first, parallelizable research. Poorly suited to "domains that require all agents to share the same context or involve many dependencies between agents", and to most coding.
  - Failures: spawning 50 subagents for simple queries, duplicated work from vague delegation, compounding errors in long-running stateful agents.
  - [Anthropic Engineering](https://www.anthropic.com/engineering/multi-agent-research-system)
- **Cognition (Walden Yan), "Don't Build Multi-Agents", Jun 12, 2025:**
  - Principle 1: "Share context, and share full agent traces, not just individual messages."
  - Principle 2: "Actions carry implicit decisions." Parallel agents make conflicting assumptions.
  - They recommend a single-threaded linear agent, with a history-compression model for very long tasks.
  - Claude Code's subagents are acceptable because they answer narrow questions and are not parallel decision-makers.
  - [Cognition blog](https://cognition.com/blog/dont-build-multi-agents)
- **Anthropic Project Vend phase 2, Dec 18, 2025: a CEO agent over a shop-running agent, both Claude.** This is the closest analogue to the AH case.
  - **Measured effects of the CEO ("Seymour Cash"):**
    - Discounts fell about 80% and giveaways halved.
    - It authorized lenient requests about 8× as often as it denied them, and tripled refunds and doubled store credits.
    - The shop made money "in spite of the CEO, rather than because of it". The CEO "wasn't much help, and might even have been a hindrance".
    - The two shared "deficiencies and blind spots" because they were the same underlying model.
  - **What helped most:**
    - Enforced procedures: verify prices and lead times with research tools ("bureaucracy matters").
    - Better tools.
    - The model upgrade (Sonnet 3.7 to Sonnet 4.0/4.5).
    - A separate, clearly scoped merchandise agent ("Clothius"), which was "a more successful addition".
  - [Anthropic, Project Vend 2](https://www.anthropic.com/news/project-vend-2)

### Inferences
- Of MAST's three failure classes, inter-agent misalignment and verification failures are added surface: a skeptic or risk agent adds hand-offs where context gets lost (Cognition's point).
- Project Vend 2 is direct evidence, though anecdotal (one shop, no control arm), that a same-model supervisory "manager/risk" role over weeks did not fix the main agent's economic judgment. Hard procedures, tools and the model upgrade did.
- Where splitting roles did help, the scope was clearly separated (a separate merch line), not a second opinion on the same decisions.

### Gaps
- Project Vend has no randomized arm, so the CEO's effect is confounded with simultaneous changes to tools, prompts and the model.
- The Anthropic 90.2% figure comes from an internal eval and is not compute-matched.

## 5. Does separating roles help long-horizon strategy (planner vs executor; a critic that reviews plans against outcomes), or only single-shot accuracy?

### Takeaway
The evidence that **a separate role** helps long-horizon outcomes is thin and confounded. The well-supported long-horizon mechanisms are a **loop that compares plans to realized outcomes and updates written beliefs** (FinCon's CVRF; Reflexion-style memory) and **hard procedural or quantitative constraints** (CVaR, enforced price verification). One agent or two can implement them. Planner/executor separation shows gains on web-navigation benchmarks, mainly from a planner trained on synthetic data.

### Cited Findings
- **Plan-and-Act (Erdogan et al., ICML 2025):**
  - A separate Planner LLM and Executor LLM, with the planner re-run on environment feedback.
  - It reached **53.94%** success on WebArena-Lite (state of the art then).
  - The main gain is attributed to training the planner on synthetic plan data. These are episodes of minutes, not weeks.
  - [arXiv 2503.09572](https://arxiv.org/html/2503.09572v3)
- **LoongFlow (Dec 2025):** removing the Planner from a plan–execute–summarize evolutionary search left the agent doing "blind search", and it stagnated below a 0.96 score. — [arXiv 2512.24077](https://arxiv.org/pdf/2512.24077) (search snippet)
- **FinCon's critic component:** its across-episode belief update compares trajectories with P&L. It is the only finance ablation showing an outcome-reviewing critic matters, and the effect is large: Portfolio 1 at 113.8% with it vs 28.4% without; GOOG +25.1% vs −11.9%.
  - Caveat: these are backtests with multiple training episodes over the **same** 2022 window before testing, and the test window may overlap the model's training data.
  - [arXiv 2407.06567](https://arxiv.org/html/2407.06567v3)
- **Degeneration-of-Thought:** the case for an external critic is that a single self-reflecting model gets stuck once confident (Liang et al.). (not re-fetched) — [arXiv 2305.19118](https://arxiv.org/abs/2305.19118)
- **Same-model critics over weeks:** the Project Vend 2 CEO shows a same-model critic sharing blind spots, and both MAD critiques show critique gains vanishing at matched compute. — [Anthropic](https://www.anthropic.com/news/project-vend-2); [arXiv 2502.08788](https://arxiv.org/abs/2502.08788)
- **Stronger models over weeks:** an LLM ensemble shared the same acquiescence (optimism) bias, so stacking same-family agents does not decorrelate systematic bias. — [Schoenegger et al.](https://arxiv.org/abs/2402.19379)

### Inferences (for the WoW AH agent)
1. **Most likely to help:**
   - A scheduled review step that scores past predictions (expected sale price, sell-through time) against the realized sales log and rewrites a persistent beliefs/notes file.
   - Hard numeric risk rules enforced in code: max capital per item, max share of an item's daily volume, stop-loss on unsold inventory age.
   - Both have the strongest measured support (FinCon ablations; "bureaucracy matters" in Vend 2).
   - Whether a second agent runs the review step is secondary. Cognition's and Anthropic's guidance favours one agent with full context, with narrow subagents for parallel research only.
2. **Cheapest test of a skeptic:** sample K independent Opus decisions (or add one different strong model) and act only on agreement, or size positions by agreement. This is the compute-matched baseline that debate rarely beats.
3. **Weakest-evidence option:** same-model persona agents (bull, bear, risk manager) that talk to each other. The evidence predicts homogenized views, herding toward the senior agent, roughly 3–15× token cost, and new coordination failure modes.
4. **Measurement requirement:** any role design should be run against the single agent on the same live weeks (or with alternating weeks), with profit per gold-at-risk recorded. Every finance paper here fails exactly this test.

### Gaps
- I found no randomized or compute-matched study of role-separated vs single agents over **weeks-long, live, sequential economic decisions**. Project Vend is the closest and is uncontrolled.
- I found no evidence on whether a separate "long-term strategist" agent improves multi-week planning over the same agent given a strategy file and a scheduled review prompt.
- LLM training cutoffs used in the leakage inferences above come from general knowledge, not fetched this session.
