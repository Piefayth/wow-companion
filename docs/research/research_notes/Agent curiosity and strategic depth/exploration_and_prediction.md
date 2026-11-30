# LLM agents: exploration vs exploitation, small experiments, and predictions scored by reality

Context: a Claude Opus agent trades a 10g WoW auction-house fund with a ledger that records each plan's prediction beside what happened. Plan elements tested here: "small trades as hypothesis-testing experiments" and "every belief cashes out as a prediction scored by reality". Failure modes to work against: never exploring, settling on the first frame, premature "nothing to do", overconfident slop.

Caveat on numbers: WebFetch returned paraphrases of the papers' pages, with verbatim quotes where marked. Figures were read from the paper versions named below. Numbers that appear only in figures (not text) could not be pulled and are listed under Gaps.

## Q1. Do LLMs explore in-context (bandits), and what configurations fixed it?

### Takeaway
Out of the box, LLM agents under-explore. They lock onto an early arm ("suffix failure") or stay uniformly random. The robust fixes, in order of strength, are: (a) give the agent an externally computed summary of its history as sufficient statistics (per option: times tried, mean outcome); (b) put the exploration arithmetic in its context (UCB-style "exploitation value + exploration value"); (c) train it (RL fine-tuning, distillation from UCB, exploration bonuses). Chain-of-thought alone is not enough. Models often *know* the right exploratory move and still take the greedy one.

### Cited Findings
- **Krishnamurthy, Harris, Foster, Zhang, Slivkins, "Can large language models explore in-context?" (arXiv 2403.15371; v1 22 Mar 2024, v3 28 Oct 2024; NeurIPS 2024).** GPT-3.5, GPT-4 and Llama2 were tested on multi-armed bandits with everything in the prompt. Abstract, verbatim: "the models do not robustly engage in exploration without substantial interventions." Only one configuration explored satisfactorily: GPT-4 with chain-of-thought reasoning and an externally summarized interaction history "presented as sufficient statistics." — [arXiv abs](https://arxiv.org/abs/2403.15371)
- Same paper, the failure metrics. The hard instance was K=5 arms with gap Δ=0.2, at T=100. Suffix failure is "the best arm is never chosen in rounds [t,T]". "All but five configurations have SuffFailFreq(T/2) ≥ 15%." The basic GPT-4 configuration was run at T=500 with N=20: "a large (>60%) fraction of replicates" showed suffix failures. The second failure mode, uniform-like failure, is when MinFrac "does not decrease over time and stays substantively larger than that of the baselines." Most configurations "behave fundamentally differently from the baseline algorithms UCB and TS," giving "a large, persistent drop in performance." — [arXiv HTML v3](https://arxiv.org/html/2403.15371v3)
- Same paper, ablation. The successful setup (buttons scenario, suggestive framing, summarized history, reinforced CoT, temperature 0) had no suffix or uniform failures at T=200, N=40, with reward comparable to Thompson Sampling. The same setup with raw history had "a non-trivial fraction of suffix failures". A system-prompt CoT request did not reliably produce CoT from GPT-4, so the authors repeated the instruction in the user prompt ("reinforced CoT"). They also warn that summarization may not scale: "it is not clear how one should externally summarize the history" in richer settings, and "non-trivial algorithmic interventions, such as fine-tuning or dataset curation, may be required." — [arXiv HTML v3](https://arxiv.org/html/2403.15371v3)
- **Nie et al., "EVOLvE: Evaluating and Optimizing LLMs for In-Context Exploration" (arXiv 2410.06238, Oct 2024; ICML 2025).** BanditBench pairwise win rates (MAB, Gemma-2B / Gemma-9B / Gemini-1.5 Flash / Pro):
  - Raw history (RH): 7.6 / 10.5 / 27.7 / 45.5
  - Summarized history (SH): 10.5 / 5.3 / 34.8 / 60.0
  - Algorithm-guided UCB values in context (AG): 4.9 / 4.1 / 32.2 / 59.6
  - The UCB/LinUCB references sit around 90.6 and 96.4.

  Contextual bandits are where in-context algorithmic help matters most: Flash went from 0.0 (RH) to 46.4 (AG), Pro from 7.1 to 64.3. With K=30, Pro went from 7.1 to 71.4. Oracle-behavior fine-tuning on UCB trajectories lifted Flash to 65.6 (MAB, RH) and 89.3 (CB, AG). — [arXiv HTML v2](https://arxiv.org/html/2410.06238v2)
- EVOLvE, behaviour and conclusions. UCB's optimal-arm fraction rises from 32.7% to 65.0% over the run, while Flash (SH) only goes from 9.3% to 10.7%. The authors say Gemini's results are "not driven by meaningful exploration." Few-shot demos helped Flash but hurt Pro, which the authors attribute to disrupted CoT. Conclusion, verbatim: "LLMs struggle with in-context exploration when relying solely on raw interaction history" and "an optimality gap remains between LLMs and classical optimal algorithms." — [arXiv HTML v2](https://arxiv.org/html/2410.06238v2); [ICML 2025](https://proceedings.mlr.press/v267/nie25b.html)
- **Schmied et al., "LLMs are Greedy Agents: Effects of RL Fine-tuning on Decision-Making Abilities" (arXiv 2504.16078, 22 Apr 2025).** The paper names three failure modes: greediness, frequency bias, and the knowing-doing gap.
  - Coverage, 10 arms, 50 steps: "Gemma2 2B covers 40% of all actions, while 9B/27B cover 65%". "without CoT all models explore merely 25% of all actions". With 20 arms the largest models cover only 45%.
  - Frequency bias (repeating whatever appears most in context): 96% of 2B's actions were the most frequent action, 14% of 27B's.
  - Knowing-doing gap: "87% of all rationales being correct" yet "the model often selects the greedy action (58%) over the optimal action (21%)" (the introduction says 64%).
  - Fixes: RL fine-tuning raised coverage by +12%. "a simple exploration bonus (+1 reward for untried actions during RLFT), significantly increases exploration" (coverage 50% to 70%). A "try-all" initial exploration gave "the biggest performance improvements", and 27B nearly closed the gap to UCB. A larger thinking budget helped as well.

  — [arXiv HTML](https://arxiv.org/html/2504.16078); [abs](https://arxiv.org/abs/2504.16078)

### Inferences
- These results map directly onto the ledger design. The ledger should feed the agent **sufficient statistics per hypothesis or item** (trades tried, predicted vs realized margin, counts), not a raw transcript of past trades. That is the one intervention that worked for a frontier model without training (2024), and it beat raw history again in 2024-25 for the stronger models.
- Put the exploration term in front of the agent explicitly. Each candidate item or strategy should show "times tested" and an uncertainty or exploration value beside its expected value, in the AG style. Asking the agent to "be curious" is not enough: CoT alone failed, and the knowing-doing gap means a correct rationale can still end in the greedy action.
- "Try-all" maps onto a standing rule: every candidate class must get at least one small test trade before it is ruled out. That rule directly counters suffix failure, where an option is never tried again after an early bad draw, and premature "nothing to do".
- Frequency bias suggests that a long history full of one item makes the agent keep picking it. Summaries counter this; transcripts amplify it.

### Gaps
- No published bandit study specifically on Claude Opus-class models (2025-26) was found. EVOLvE's appendix lists Claude in its cost table, but no result was extracted.
- Exact per-configuration percentages for Krishnamurthy et al. appear only in figures.
- Harris & Slivkins' follow-up on whether to use an LLM to explore or exploit was not fetched.

## Q2. Forecasting agents and calibration: does scoring past predictions improve later ones?

### Takeaway
Frontier LLM forecasters reach about market or crowd level on Brier scores. Three things hold them back: they hedge toward 0.5 (conservative, not overconfident, in forecasting tasks), they update too little on new evidence, and they recall events wrongly. Scoring past predictions does improve later ones in measured studies. Two routes have numbers: training on outcome-scored predictions (Halawi et al.; Turtel et al.) and in-context **distilled memory** of lessons from resolved forecasts (FoCo, up to about 50% lower Brier). Raw "reflect on what happened" memory (Reflexion) helped least.

### Cited Findings
- **Halawi et al., "Approaching Human-Level Forecasting with Language Models" (arXiv 2402.18563, Feb 2024; NeurIPS 2024).**
  - Pipeline: retrieval, reasoning, then a trimmed-mean aggregate.
  - Test results: Brier .179 vs crowd .149; best baseline LM .208; accuracy 71.5% vs 77.0%. Weighting crowd 4x with the system improves the crowd to .146.
  - "None of the models are naturally good at forecasting."
  - Ablation: without fine-tuning .186; without fine-tuning and retrieval .206.
  - Fine-tuning kept only self-generated reasonings that "give a lower Brier score than the crowd's" (13,253 of 73,632), and discarded predictions far from the crowd to limit overconfidence.
  - Hedging: the system rarely outputs low probabilities. It is worse by .04 Brier on near-certain questions, which the authors put down to "our model's tendency to hedge predictions due to its safety training."
  - It does better with at least 5 relevant articles: "our system relies on high-quality retrieval."
  - Standard recalibration (binning, isotonic) did not help, and trimmed-mean ensembling was best.

  — [arXiv HTML v1](https://arxiv.org/html/2402.18563v1)
- **ForecastBench (Karger et al., ICLR 2025; Forecasting Research Institute updates).** The best LLM, GPT-4.5, scored a difficulty-adjusted Brier of 0.101 against superforecasters' 0.081. A later update had superforecasters still #1, ahead of the best LLMs by 0.017. A linear extrapolation projects parity around Nov 2026 (95% CI Jan 2026 – Nov 2027). Caveat from FRI: the initial superforecaster sample and the latest models have "zero overlapping questions", and the projection is linear extrapolation. — [FRI substack](https://forecastingresearch.substack.com/p/llms-are-closing-the-gap-on-human); [FRI substack 2](https://forecastingresearch.substack.com/p/ai-llm-forecasting-model-forecastbench-benchmark); [arXiv 2409.19839](https://arxiv.org/pdf/2409.19839)
- **Prophet Arena, "LLM-as-a-Prophet" (arXiv 2510.17638v2, 21 Dec 2025; ICLR 2026).** 1,367 resolved events.

  | Forecaster | Brier | ECE | Avg return |
  |---|---|---|---|
  | GPT-5 | 0.184 | 0.042 | 0.943 |
  | Claude Sonnet 4 | 0.194 | 0.041 | 0.909 |
  | Market | 0.187 | 0.069 | 0.899 |

  Even the best model does not break even (return below 1). "LLMs consistently output more conservative probabilities" than the market. "markets incorporate breaking information and news updates more rapidly than LLMs". "event recall in LLMs is approximate", and in some categories "almost all of their recalled events were false". "more information is not necessarily better." — [arXiv HTML v2](https://arxiv.org/html/2510.17638v2)
- **Turtel et al., "Outcome-based Reinforcement Learning to Predict the Future" (arXiv 2505.17989; TMLR Nov 2025).**
  - Method: GRPO/ReMax with the negative Brier score as reward ("a strictly proper scoring rule that incentivises calibrated probabilistic forecasts").
  - Result (v4): on a 1,265-question Polymarket hold-out, a 7-run ensemble reaches Brier 0.190 and ECE 0.062, matching o1's accuracy with better calibration. Simulated trading profit was $52 vs o1's $39 (v2 reported $127 vs $92 on 3,300 questions).
  - Warning: naive updates can drive "extreme overconfidence, gibberish output, or outright training collapse."

  — [arXiv 2505.17989](https://arxiv.org/html/2505.17989v4)
- **FoCo / ForecastCompass (Chang et al., arXiv 2605.30858v2, Nov 2026).**
  - Memory design: memory is revised by contrasting each original forecast trajectory with a retrospective one built from post-resolution evidence, aggregated across many questions because "Forecasting feedback is inherently noisy and event-specific."
  - It stores reusable *factors*: name, evidence checks, common failure modes, typical effect on probability. It also stores *reasoning principles*: calibration, conflicting evidence, missing information.
  - It does **not** store "copied post-resolution evidence, resolved outcomes, exact event dates, final rankings, and entity-specific conclusions."

  Results:

  | Model and benchmark | Brier, base to FoCo | ECE, base to FoCo |
  |---|---|---|
  | GPT-5-mini, Prophet Arena | 0.150 to 0.075 | 0.114 to 0.077 |
  | GPT-5-mini, FutureX | 0.241 to 0.187 | 0.263 to 0.195 |
  | Gemini-2.5-Flash, Prophet Arena | 0.202 to 0.118 | not extracted |

  Against other memory methods, Reflexion scored 0.150 (no gain over base) and A-Mem 0.109. Both memory parts mattered: without factor memory 0.207, without reasoning memory 0.205, full 0.187. Paired bootstrap on Prophet Arena: ΔBrier −0.0756, p<0.001. The authors warn that retrospective analysis "may induce hindsight bias and overconfident probabilities." — [arXiv HTML](https://arxiv.org/html/2605.30858)
- **EvolveCast, "Do Language Models Update their Forecasts with New Information?" (arXiv 2509.23936v2, Feb 2026).**
  - Small R1-distilled models on 203 Metaculus questions and 1,613 news updates.
  - Directional agreement with humans was only about 0.22–0.35, and Brier against the human reference *worsened* after news (+0.021–0.024).
  - Updates were "often inconsistent or overly conservative", for example a 5-point move where humans moved 15.
  - Passing all accumulated news instead of only the latest gave no consistent gain.
  - The authors' hypothesis (not tested): "models treat new information as retrieval context rather than evidence that shifts posterior probability"; "the massive weight of pre-training data acts as an overwhelming anchor."

  — [arXiv HTML v2](https://arxiv.org/html/2509.23936v2)
- **Xiong et al., "Can LLMs Express Their Uncertainty?" (arXiv 2306.13063; ICLR 2024).** Verbalized confidence is overconfident; GPT-3.5's average ECE exceeds 0.377. CoT, top-K and multi-step elicitation improve it, and consistency-based methods (sampling several answers) beat verbalized confidence. — [arXiv](https://arxiv.org/pdf/2306.13063)

### Inferences
- The ledger's prediction/outcome pairs are exactly the signal these papers use. The measured lever for in-context use is FoCo's design: distill resolved pairs into **reusable factors and calibration rules**, aggregated over many trades, and leave out per-instance outcomes. Reflexion-style per-episode reflection gave no gain on Prophet Arena. A 10g fund will have few resolved trades, so per-trade "lessons" risk hindsight bias. Lessons should be revised only from aggregates.
- Score with a proper rule (Brier or log score) on stated probabilities, not only "right/wrong". That rule is what made the RL-trained forecasters calibrated (2025).
- Two biases run in opposite directions. In open QA, verbalized confidence is overconfident (2024). In forecasting, frontier models hedge and under-update (2024-26). The ledger should measure which way this agent errs (a calibration table by confidence bin) rather than assume either.
- New-evidence updating is a known weakness. When a scan arrives, the agent should be asked for an explicit before/after probability and the direction of the change, not a fresh judgement; directional QA did better than magnitude in EvolveCast. Then score the size of the update.
- Ensembling (trimmed mean of several samples) beat recalibration in Halawi et al., and consistency beat verbalized confidence in Xiong et al. Several independent samples of the prediction are a cheap calibration aid.

### Gaps
- No controlled study was found of a *frontier* model given its own Brier history in-context and asked to forecast again. FoCo is the closest, using small and mid models.
- No Claude Opus-specific calibration numbers on these benchmarks were found. Claude Sonnet 4 is in Prophet Arena; the "Do Your Own Research" paper (arXiv 2610.01955) claims to beat Claude Opus 4.5 but was not read past the abstract.

## Q3. Do LLM agents design informative experiments (hypothesis-driven agents)?

### Takeaway
Weakly. On BoxingGym, LLMs design low-information experiments, hold on to their first assumption, and overfit a few observations. Prior knowledge sometimes *hurts*. In rule-discovery tasks they show human-like confirmation bias: they test cases that would confirm their hypothesis. Prompts to seek counterexamples recover part of the gap.

### Cited Findings
- **Gandhi et al., "BoxingGym" (arXiv 2501.01540, Jan 2025; NeurIPS 2025).**
  - Setup: 10 environments built as generative models, with experiments scored by expected information gain (EIG).
  - GPT-4o had the lowest EIG regret, but "excellence in prediction doesn't automatically translate to optimal experimental design."
  - Failures: LLMs make "an overly strong assumption about the environment" and do not revise it after more experiments; "the model overfits to limited observations"; Box's Apprentice (adding an explicit statistical model) "does not consistently improve over the non-augmented LLM", and it "tends to favor overly simple functional forms due to limited data."
  - Prior knowledge: "models often perform better when given no prior information after 10 experiments". For GPT-4o on Location Finding, Error@10 was 0.59 with the prior and 0.86 without; in Hyperbolic Discounting the prior interfered with learning.

  — [arXiv HTML v2](https://arxiv.org/html/2501.01540v2)
- **Jhaveri et al., "Failing to Falsify: Evaluating and Mitigating Confirmation Bias in Language Models" (arXiv 2604.02485; v1 2 Apr 2026, v2 7 Nov 2026).** 11 LLMs on an adapted Wason 2-4-6 task. Models tended to propose confirming tests, which slowed and reduced discovery. Prompts adapted from human debiasing, such as weighing counterexamples, raised rule discovery from 42% to 56% on average. Distilling that behaviour into models generalized to the Blicket test and to math self-correction. — [arXiv abs](https://arxiv.org/abs/2604.02485)
- **FalsifyBench (arXiv 2606.04751, Jun 2026).** Agents must state their hypothesis before each test. When the hypothesis is a strict subset of the hidden rule, only negative tests (cases the hypothesis predicts should fail) can falsify it. — [arXiv](https://arxiv.org/abs/2606.04751) (abstract-level only; via search summary)

### Inferences
- "Small trades as experiments" only teach something if each trade is chosen to **discriminate** between hypotheses. The agent should write, before the trade, what outcome would *refute* the belief. This is the FalsifyBench and "Failing to Falsify" mechanism, measured at +14 points of discovery.
- BoxingGym's "overly strong assumption, never revised" is the "first frame" failure in measured form. A ledger row could carry the competing hypotheses and which one the trade separates. Strong priors from game knowledge can hurt, as they did in BoxingGym, so record the prior beside the posterior.
- Few trades plus overfitting means lessons should wait for several resolved trades, the same point as Q2's aggregation.

### Gaps
- Per-model EIG numbers for BoxingGym are in figures only.
- No study was found of LLM agents choosing *costly* experiments under a budget, which is the trading case: an exploration cost against an information gain.

## Q4. Across sources: why models under-explore, what changed it, what made confidence calibrated

### Takeaway
The mechanisms point the same way across sources:
- **Under-exploration** comes from greediness, frequency bias (copying what appears most in context) and the knowing-doing gap.
- **Fixes:** externalized sufficient statistics, explicit exploration values or bonuses, a "try everything once" rule, RL or training on outcomes.
- **Calibration** improves with a proper scoring rule as feedback, aggregated (not per-instance) lessons, ensembling several samples, and good retrieval.
- **It degrades with** hindsight-based per-episode reflection, piling on accumulated context, strong priors, and safety-training hedging.

### Cited Findings
- External summarization "is important for obtaining desirable behavior from LLM agents"; raw history causes failure even with CoT (2024). — [Krishnamurthy et al.](https://arxiv.org/html/2403.15371v3)
- Correct rationales (87%) do not stop greedy actions (58% greedy vs 21% optimal), and an exploration bonus raised coverage from 50% to 70% (2025). — [Schmied et al.](https://arxiv.org/html/2504.16078)
- Algorithm-guided values in context lifted contextual-bandit win rates from 0–7% to 46–71% (2024-25). — [EVOLvE](https://arxiv.org/html/2410.06238v2)
- Aggregated factor and calibration memory from resolved forecasts roughly halved Brier on Prophet Arena; Reflexion did not help there (2026). — [FoCo](https://arxiv.org/html/2605.30858)
- Proper-score (Brier) reward produced calibrated forecasters (ECE 0.062), but unguarded training ran to "extreme overconfidence" (2025). — [Turtel et al.](https://arxiv.org/html/2505.17989v4)
- Hedging from safety training costs .04 Brier on near-certain questions (2024), and models are more conservative than markets (2025). — [Halawi et al.](https://arxiv.org/html/2402.18563v1); [Prophet Arena](https://arxiv.org/html/2510.17638v2)
- Counterexample prompts raised rule discovery from 42% to 56% (2026). — [Failing to Falsify](https://arxiv.org/abs/2604.02485)

### Inferences
Design implications for the fund agent:
1. Each request gets a computed table per hypothesis or item: number of tests, predicted vs realized outcomes, the Brier or calibration record, and an explicit "untested / under-tested" exploration column. No raw trade transcript.
2. A standing "try each candidate class once, small" rule before anything is declared not worth doing. This counters suffix failure and premature "nothing to do".
3. Every plan states a probability and a refuting outcome, scored with Brier when it resolves.
4. Lessons are revised only from aggregates over several resolved predictions, as reusable factors, never per-trade hindsight.
5. Measure the agent's own bias direction (overconfident vs hedging) from its calibration bins rather than assume it.
6. On new data, ask for the prior, the posterior and the direction of the update explicitly.

None of these is tested in a trading setting. They transfer from bandit, forecasting and rule-discovery studies.

### Gaps
- No source measures LLM exploration in a non-stationary market with costly actions; bandit results assume stationary rewards.
- No source tests whether the *same* model, shown its own Brier record, becomes less overconfident in-context without training.
