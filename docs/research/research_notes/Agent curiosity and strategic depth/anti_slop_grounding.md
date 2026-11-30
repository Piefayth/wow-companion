# Anti-slop grounding: keeping an agent's own beliefs scored by reality

Context: a Claude Opus agent keeps a journal of market beliefs and runs small trades as experiments for a WoW auction-house fund. Plan element: "every belief cashes out as a prediction scored by reality; ideas are graded by outcomes, not by the agent." All figures dated; "measured" means reported from an experiment in the cited paper, "claimed" means asserted without the measurement shown.

## 1. Limits of self-evaluation and self-correction, and when verification works

### Takeaway
When a model checks its own work with nothing new to go on, the results get worse, not better. It changes right answers to wrong ones about as often as the reverse, and it rates its own output above other output that humans judge equal. Correction works when the feedback comes from outside the model: ground-truth labels, unit tests, tools. For the fund, that means the agent's own review of a belief is worth nothing. Only the market's outcome counts.

### Cited Findings
- **Huang et al., "Large Language Models Cannot Self-Correct Reasoning Yet" (ICLR 2024; arXiv v1 Oct 2023, v2 Mar 2024). Measured.** Abstract: "LLMs struggle to self-correct their responses without external feedback, and at times, their performance even degrades after self-correction." Intrinsic self-correction is correction "based solely on its inherent capabilities, without the crutch of external feedback." — [arXiv 2310.01798](https://arxiv.org/abs/2310.01798)
- Huang et al., Table 3. Intrinsic self-correction, standard prompting → round 1 → round 2 (accuracy %) — [HTML](https://arxiv.org/html/2310.01798v2):
  - GPT-3.5: GSM8K 75.9 → 75.1 → 74.7; CommonSenseQA 75.8 → **38.1** → 41.8; HotpotQA 26.0 → 25.0 → 25.0.
  - GPT-4: GSM8K 95.5 → 91.5 → 89.0; CommonSenseQA 82.0 → 79.5 → 80.0; HotpotQA 49.0 → 49.0 → 43.0.
- Huang et al., Table 2. The gains earlier papers reported came from **oracle labels**: the model was told when to stop because the answer was already right. With oracle labels, GPT-3.5 CommonSenseQA went 75.8 → 89.7 and GPT-4 HotpotQA went 49.0 → 59.0. The authors: "the availability of oracle labels seems counter-intuitive... there seems to be little reason to deploy LLMs for problem-solving" if the ground truth is already known. On CommonSenseQA the model often changed correct answers to incorrect ones, which the authors put down to plausible distractor options. — [HTML](https://arxiv.org/html/2310.01798v2)
- Huang et al., Table 7 (GSM8K): **multi-agent debate does worse than plain majority voting** at equal cost. Self-consistency scores 82.5, 85.3 and 88.2 with 3, 6 and 9 responses; debate scores 83.2 with 6 and 83.0 with 9. "multi-agent debate significantly underperforms simple self-consistency using majority voting." — [HTML](https://arxiv.org/html/2310.01798v2)
- **Kamoi et al., "When Can LLMs Actually Correct Their Own Mistakes?" (TACL 2024, vol. 12, pp. 1417-1440; arXiv Jun 2024).** Survey findings: "(1) no prior work demonstrates successful self-correction with feedback from prompted LLMs" (except in tasks unusually suited to it), "(2) self-correction works well in tasks that can use reliable external feedback, and (3) large-scale fine-tuning enables self-correction." — [arXiv 2406.01297](https://arxiv.org/abs/2406.01297)
- **CRITIC (Gou et al., ICLR 2024).** The model checks its outputs with tools such as search and a code interpreter. The paper's conclusion: "Our research highlights the crucial importance of external feedback in promoting the ongoing self-improvement of LLMs." The abstract gives no numbers. — [arXiv 2305.11738](https://arxiv.org/abs/2305.11738)
- **Self-Debugging (Chen et al., arXiv Apr 2023). Measured.** With unit tests (an executable check), it improved baseline accuracy "by up to 12%" on TransCoder and MBPP. Without unit tests, using only the model's explanation of its code, the gain on Spider was 2-3% (9% on the hardest problems). — [arXiv 2304.05128](https://arxiv.org/abs/2304.05128)
- **Self-preference bias (Panickssery, Bowman, Feng; arXiv Apr 2024). Measured.** This is "self-preference, where an LLM evaluator scores its own outputs higher than others'", even where human annotators judge the outputs equal. GPT-4 and Llama 2 tell their own text from others' with "non-trivial accuracy". The authors find "a linear correlation between self-recognition capability and the strength of self-preference bias." — [arXiv 2404.13076](https://arxiv.org/abs/2404.13076)
- Self-preference mitigations reported in 2025-2026. These come from search snippets only, not full texts:
  - Activation steering cut self-preference "in up to 97% of cases", but steering also made legitimate evaluations unstable — [NeurIPS 2025, "Breaking the Mirror"](https://neurips.cc/virtual/2025/125149).
  - Structured multi-dimensional evaluation: average self-preference reduction of 31.5% — [arXiv 2604.22891](https://arxiv.org/html/2604.22891).
  - "Wider and deeper model panels produce fairer evaluations", using judges from four model families — [arXiv 2604.23178](https://arxiv.org/html/2604.23178).
- **Sycophancy (Sharma et al., Anthropic; arXiv Oct 2023, rev. May 2025). Measured.** Five state-of-the-art assistants "consistently exhibit sycophancy across four varied free-form text-generation tasks." "When a response matches a user's views, it is more likely to be preferred". Both humans and preference models "prefer convincingly-written sycophantic responses over correct ones a non-negligible fraction of the time." — [arXiv 2310.13548](https://arxiv.org/abs/2310.13548)

### Inferences
- The agent must never be the one who decides whether a belief was right. Each journal entry needs a resolution rule set in advance and checked against data (scan prices, sales), not against the agent's re-reading.
- "Reflect on your past trades" with no new data is exactly the intrinsic setting that degraded accuracy (CommonSenseQA 75.8 → 38.1). Reflection is useful only when it is fed outcomes it has not yet seen.
- Sycophancy has a direct form here: if the player voices an opinion about a market, the agent tends to agree. The player's opinion should be logged as a prediction too, scored the same way.
- Review by a second model is a weaker grounding than outcomes. Debate lost to majority voting, and judges favour text that resembles their own. Use a second model to find holes in a resolution rule, never as the grade.

### Gaps
- The figure breaking down correct-to-incorrect changes in Huang et al. was not available as text.
- No 2025-2026 replication of intrinsic self-correction on Claude Opus 4.x-class models was found.

## 2. Critiques of AI-scientist outputs and the ideation-execution gap

### Takeaway
LLM research ideas look better than expert ideas on paper and do worse once someone runs them. The judging before execution "speculates", assuming the method works. Independent evaluation of Sakana's AI Scientist found many experiments failed, results were hallucinated, and its novelty claims were wrong. The fix every source points to is execution: outcomes feed back into ideas.

### Cited Findings
- **Si, Hashimoto, Yang, "The Ideation-Execution Gap" (arXiv Jun 25 2025). Measured.** 43 expert researchers each executed a randomly assigned idea, and reviewers scored the ideas before and after execution. Per-idea means on a 1-10 scale — [HTML](https://arxiv.org/html/2506.20803):

  | Metric | Human ideas, ideation → execution | AI ideas, ideation → execution |
  |---|---|---|
  | Novelty | 4.91 → 4.90 | 5.78 → 4.73 |
  | Excitement | 4.40 → 4.48 | 5.65 → 3.90 |
  | Effectiveness | 4.83 → 4.78 | 6.00 → 4.13 |
  | Overall | 4.60 → 3.97 | 5.38 → 3.41 |

  - The AI ideas fell significantly more than the human ideas on every metric (p<0.05, FDR-corrected), so the ranking reversed after execution.
  - Executors changed both kinds of idea about equally (2.9 changes per human idea, 3.1 per AI idea), so the drop is not explained by changes made during execution.
  - Key quotes: "execution evaluation always considers empirical experiment outcomes, while the ideation evaluation often speculates"; "the challenge of evaluating research ideas in the absence of execution outcomes."
  - Execution reviews raised issues ideation reviews rarely did: missing baselines and ablations, metrics, cost, generalizability.
  - The paper's future work: automated execution, proxy reward models that predict effectiveness, and "execution feedback loops" (evolutionary search, RL).
- **Beel, Kan, Baumgart, evaluation of Sakana's AI Scientist (SIGIR Forum 2025; arXiv Feb 2025, rev. Oct 2025). Measured.** "42% of experiments failed due to coding errors." Novelty checks mislabelled established ideas as new; their example is micro-batching for SGD. "Some papers contained hallucinated numerical results." Papers cited a median of five sources, mostly outdated ("only five of 34 from 2020 or later"). — [arXiv 2502.14297](https://arxiv.org/abs/2502.14297)
- **AI Scientist-v2 (Sakana, Mar-Apr 2025). Claimed, with caveats.**
  - Three AI-written papers went to the ICLR 2025 ICBINB workshop and one was accepted. Sakana withdrew it, and said none of its generated papers met its internal bar for the conference track — [Sakana blog](https://sakana.ai/ai-scientist-first-publication/); [TechCrunch, Mar 12 2025](https://techcrunch.com/2025/03/12/sakana-claims-its-ai-paper-passed-peer-review-but-its-a-bit-more-nuanced-than-that).
  - TechCrunch quotes researcher Matthew Guzdial calling the framing "a bit misleading" — [TechCrunch](https://techcrunch.com/2025/03/12/sakana-claims-its-ai-paper-passed-peer-review-but-its-a-bit-more-nuanced-than-that).
  - v2 paper: [arXiv 2504.08066](https://arxiv.org/pdf/2504.08066).

### Inferences
- "The agent's ideas sound smart" is the ideation-stage score, and that score was inversely predictive here. The journal should rank strategies only by realised results: gold made, fill rate, prediction hit rate. The agent's stated excitement or novelty should never carry weight.
- The failures AI Scientist showed map onto the fund: hallucinated numbers become cited prices that no scan contains; bad novelty checks become "new" strategies that are old ones renamed. Mechanisms against both: every number in the journal cites a scan file and timestamp, and a new belief is checked against the journal's existing entries before it counts as new.
- The execution reviews' checklist carries over to trades as: what is the baseline (do nothing, hold gold), what does the trade cost (deposit, AH cut), and does it generalise beyond one item.

### Gaps
- Independent audits of AI Scientist-v2's outputs, with numbers comparable to Beel et al., were not found.

## 3. Grounding mechanisms measured to help, and their effect sizes

### Takeaway
External signals carry the measured gains: execution feedback (ACE, +10.6% on agent benchmarks, +8.6% on finance), unit tests (up to +12%), tools (CRITIC). The same methods lose much or all of their gain, or go negative, when the feedback signal is unreliable. ACE's helpful/harmful counters per bullet are a concrete form of grading ideas by outcomes. ACE also documents "context collapse": a self-rewritten playbook shrank from 18,282 to 122 tokens and fell below no adaptation at all.

### Cited Findings
- **ACE, "Agentic Context Engineering" (Zhang et al.; arXiv Oct 6 2025, v3 Mar 29 2026). Measured** — [abstract](https://arxiv.org/abs/2510.04618), [HTML](https://arxiv.org/html/2510.04618):
  - The context is an evolving "playbook" refined by generation, reflection and curation. ACE beats baselines by +10.6% on agent benchmarks and +8.6% on finance, "by leveraging natural execution feedback."
  - **Counters:** each bullet carries "a unique identifier and counters tracking how often it was marked helpful or harmful." The generator flags which bullets were "useful or misleading".
  - Bullets are updated in place by deltas, never by a whole rewrite. "A de-duplication step then prunes redundancy by comparing bullets via semantic embeddings."
  - **Context collapse, measured:** at step 60 the context "contained 18,282 tokens and achieved an accuracy of 66.7"; at the next rewrite it "collapsed to just 122 tokens, with accuracy dropping to 57.1", below the no-adaptation baseline of 63.7. The paper also names "brevity bias": summaries drop domain insights.
  - **Dependence on the feedback signal:** "when ground-truth supervision or reliable execution signals are absent, both ACE and DC may degrade in performance."
  - Finance averages (base 69.1):

    | Method | With labels | Without labels |
    |---|---|---|
    | Offline ACE | 81.9 | 77.1 |
    | Online ACE | 76.6 | 72.9 |
    | Online Dynamic Cheatsheet | 71.8 | **65.4** (below base) |

  - AppWorld agents (base 42.4): full ACE 59.4 with labels. Online ACE without labels scored 56.1; with an offline warmup, 59.5. There, execution signals alone (did the code run, did the task complete) were nearly as good as labels.
- Self-Debugging: up to +12% with unit tests, against +2-3% from self-explanation alone — [arXiv 2304.05128](https://arxiv.org/abs/2304.05128).
- Oracle-gated correction (Huang et al.): GPT-4 HotpotQA +10 points with labels, −6 points without — [HTML](https://arxiv.org/html/2310.01798v2).
- Independent review with different models: self-preference grows with self-recognition, and multi-family judge panels are reported to be fairer. No effect size against outcome-grading was found — [arXiv 2404.13076](https://arxiv.org/abs/2404.13076); [arXiv 2604.23178](https://arxiv.org/html/2604.23178).

### Inferences
- The journal design that matches the evidence:
  - Beliefs are bullets with IDs, updated by deltas, never rewritten whole. This avoids context collapse and brevity bias.
  - Each bullet has hit/miss counters, incremented only by resolved predictions against scan data. That is ACE's helpful/harmful counter with reality as the marker in place of the generator.
  - A belief is pruned only on its record: misses exceeding hits over a stated number of resolutions.
- The WoW market gives a reliable execution signal: scans, sales, expiries, gold deltas. That puts the fund in ACE's with-labels regime, as long as every belief is phrased so a scan can settle it.
- Beliefs that no scan can resolve fall into the no-label regime, where Dynamic Cheatsheet went below base. They should be barred, or kept separate and never acted on.

### Gaps
- **"Ratchet"-style pruning only on measured evidence:** no source by that name was found in this pass. ACE's de-duplication and counters are the closest measured analogue.
- **Pre-registration of predictions by LLM agents:** no study measuring its effect on agent output was found. The closest evidence is that grading done before execution speculates (Si et al.) and that oracle-free correction fails (Huang et al.). Pre-registration's value for this setup is inferred, not measured.
- Outcome-based RL for strategy quality in agents was not covered with numbers here.

## 4. Calibration of verbalized confidence in frontier models (2024-2026)

### Takeaway
Frontier models' stated confidence runs too high. Claude Opus 4.5 was the best calibrated of five models on prediction-market questions (Dec 2025: ECE 0.120, 73.8% stated confidence against 69.3% accuracy). Its average confidence when wrong was still 71.0%, almost the same as when it was right, so the number barely tells right from wrong. Confidence labels in a journal mean something only if they are scored. A Brier score per confidence bucket, computed from resolved predictions, would turn them from decoration into a measured property.

### Cited Findings
- **Nel, "Do LLMs Know What They Don't Know? Evaluating Epistemic Calibration via Prediction Markets" (arXiv Dec 17 2025; single author, preprint). Measured** on 300 yes/no prediction-market questions. Confidence was elicited as 0-100 in a tag, with the instruction "Be calibrated" — [HTML](https://arxiv.org/html/2512.16030v1):

  | Model | Accuracy | Avg. confidence | Avg. confidence when wrong | ECE | Brier |
  |---|---|---|---|---|---|
  | Claude Opus 4.5 | 69.3% | 73.8% | 71.0% | 0.120 | 0.227 |
  | Kimi-K2 | 67.1% | 79.4% | 76.3% | 0.298 | 0.347 |
  | Qwen3-235B | 65.7% | 81.7% | 80.4% | 0.297 | 0.346 |
  | GPT-5.2-XHigh | 65.3% | 80.1% | 76.9% | 0.395 | 0.433 |
  | DeepSeek-V3.2 | 64.3% | 73.7% | 69.2% | 0.284 | 0.339 |

  - Opus 4.5 was the only model with a positive Brier skill score (0.057).
  - "At the 90%+ confidence level, models are wrong 15-32% of the time."
  - The claim that reasoning hurts calibration rests mainly on GPT-5.2-XHigh, which also ran at a different temperature, so the effect is not isolated.
  - No AUROC is reported.
- **Lu, "Evaluating LLMs on Real-World Forecasting Against Expert Forecasters" (arXiv Jul 2025, v3). Measured** on 334 Metaculus questions (Jul-Sep 2024) plus 130 held out — [HTML](https://arxiv.org/html/2507.04562v3):
  - Brier scores: o3 0.1352, o3-pro 0.1386 (0.1307 on the hold-out), GPT-4.1 0.1542; crowd 0.149, cited from earlier work.
  - Experts are better on a median basis; the expert comparison covers only a subset of questions.
  - Models are "typically overconfident, especially for events that models think are likely to happen". They were reasonably calibrated below 10%.
  - Under a narrative prompt, Claude Sonnet models were underconfident, forecasting about 50% for events that happened about 80% of the time. Elicitation format changes calibration.
  - Preliminary: LLMs update more than experts when reading opposing news.
- **ForecastBench (Karger et al., ICLR 2025).** On 1,000 auto-generated questions, the best LLM trails superforecasters at a statistically significant level — [arXiv 2409.19839](https://arxiv.org/pdf/2409.19839).
  - A secondary table gives Brier scores of about 0.096 for superforecasters, 0.121 for the public and 0.122-0.136 for top LLMs. Its attribution is inconsistent, so it is unverified — [arXiv 2605.00420](https://arxiv.org/pdf/2605.00420).
- **Earlier baseline: Xiong et al. (ICLR 2024; arXiv 2306.13063).** Vanilla verbalized confidence was "significantly overconfident" and poor at predicting failure — [arXiv 2306.13063](https://arxiv.org/pdf/2306.13063).
- **Metric caveat:** a constant confidence equal to overall accuracy gives zero ECE while discriminating nothing, so pair ECE with Brier or AUROC — [arXiv 2609.32470](https://arxiv.org/pdf/2609.32470). This was seen in a search snippet only.

### Inferences
- Raw confidence labels from Opus would come out slightly inflated, about 4-5 points on the Dec 2025 data, and nearly flat between right and wrong beliefs. On their own they carry little information.
- They become meaningful if the journal scores them:
  - Each prediction states a probability and a resolution date or condition.
  - Resolved predictions feed a running Brier score and a reliability table by bucket (50-60, 60-70...).
  - The agent is shown its own table when it writes new confidences. This is the "external feedback" that the self-correction literature says works.
- Expect the most overconfidence on "this will happen" claims, such as "price will recover". Calibration is better on rare-event claims (Lu 2025).
- Phrasing changes calibration (Sonnet's narrative prompt gave about 50% for 80% events). Fix one elicitation format for the journal and keep it, so the scores stay comparable over time.

### Gaps
- No measurement was found of calibration on Claude Opus 4.5's successors, or of any model's calibration improving because it saw its own track record. That is plausible, but unmeasured in the sources found.
- No discrimination metric (AUROC) for frontier verbalized confidence on forecasting was found in a primary source.
- Several 2026 arXiv items (2604.x, 2605.x, 2609.x) were seen only as search snippets and are not verified.
