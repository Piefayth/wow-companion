# Self-directed exploration and non-reactive thinking time in LLM agents

Context for the reader: a Claude Opus agent trades a small WoW auction-house fund over weeks, is woken only by the player's scans, and tends to answer "nothing to do" after minimal work. The plan element under test is "scheduled/background thinking sessions, no player waiting, whose job is to advance the agent's own open questions". All figures are dated by the source's publication date. "Measured" means the source reports an experiment; "claimed" means it asserts without numbers.

## 1. Does thinking between requests (sleep-time / background compute) measurably help?

### Takeaway
Yes, with conditions. Sleep-time compute (Letta/UC Berkeley, Apr 2025) measured about 5x less query-time compute for the same accuracy and up to +13% / +18% accuracy when it is scaled. The gain depends on how predictable the coming questions are from the context the agent already holds, and it pays off most when many queries share one context. Those are exactly the conditions of a fund agent that rereads the same market, ledger and notes at every scan.

### Cited Findings
- **Mechanism (quote):** inference "done between interactions with the model while it would otherwise be idle in sleep-time." The model is prompted to "draw inferences and re-write c in a way that might be useful at test-time", producing a "re-represented context" c′ that is given in the prompt at query time. In the function-calling version it may call `rethink_memory` "up to 10 times". — [Lin et al., Sleep-time Compute, arXiv:2504.13171, 17 Apr 2025](https://arxiv.org/html/2504.13171v1)
- **Measured (Apr 2025):** about 5x less test-time compute for the same accuracy on Stateful GSM-Symbolic and Stateful AIME. Scaling sleep-time compute raises accuracy by up to 13% (GSM-Symbolic) and up to 18% (AIME). On Multi-Query GSM-Symbolic, cost per query falls 2.5x when several related queries share a context. — [arXiv:2504.13171 abstract](https://arxiv.org/abs/2504.13171)
- **Measured, agentic case (Apr 2025):** on SWE-Features (33 PRs from Aider and ComfyUI, F1 over the files changed), "roughly a 1.5× decrease in test-time tokens" at low test-time budgets. At high test-time budgets plain test-time compute did better. — [arXiv:2504.13171 §6](https://arxiv.org/html/2504.13171v1)
- **Predictability condition:** query predictability, scored as the log-probability of the question given the context under Llama2-70B, is "well correlated with the efficacy of sleep-time compute". It "is most beneficial in settings where the question can be predicted from the context". — [arXiv:2504.13171 §5.4](https://arxiv.org/html/2504.13171v1)
- **When it does not help:** with unpredictable or unrelated queries, "sleep-time compute will be less effective". At high test-time budgets the test-time-only baseline "slightly outperforms" it. With few queries per context it is "less favorable… in terms of total cost". Gains on AIME were limited for o1. The authors call the split into a sleep phase and a test phase "a simplifying assumption". — [arXiv:2504.13171 §5.1, §7, Fig. 9](https://arxiv.org/html/2504.13171v1)
- **Production design (Letta 0.7.0, 21 Apr 2025):** two agents. The primary agent talks to the user and "is not provided with tools to edit its core memory". The sleep-time agent owns memory editing, turns "raw context" into "learned context", and edits memory "in an 'anytime' fashion" (asynchronously), so the memory ends up clean and concise rather than built from messy incremental updates. Its run frequency is configurable ("the higher the frequency setting, the more tokens your agent will use"). The two may use different models: a fast primary paired with a larger, slower sleep-time model. The blog reports no numbers of its own. — [Letta blog, Sleep-time Compute](https://www.letta.com/blog/sleep-time-compute)

### Inferences
- The background session's best measured job is to re-represent what the agent already knows (the ledger, scan history, open questions) into a condensed, decision-ready state for the next scan. Of all the mechanisms here, it has the strongest numeric support.
- Applied to the fund, the predictability condition favours sessions that anticipate concrete questions, such as "what will I need to decide when the next scan arrives". Open-ended musing has no such support.
- Letta's split (the reactive agent cannot rewrite its memory; only the reflective one can) is a structural way to make sure reflection happens at all. It does not depend on the reactive agent volunteering to reflect.

### Gaps
- No source measured sleep-time compute on a multi-week agentic task with state that changes underneath (a market). The benchmarks are static contexts.
- Letta's blog does not say how often sleep-time agents run by default.

## 2. Self-proposed goals: Voyager's automatic curriculum and its ablations

### Takeaway
In Voyager (May 2023), the self-proposed curriculum and the self-verification critic were the two largest contributors. Replacing the curriculum with random tasks cut discovered items by 93%, and removing self-verification cut them by 73%. Self-generated goals worked because each was small, concrete, checked by a separate critic, and logged as done or "too hard".

### Cited Findings
- **Headline (measured, 2023):** against prior SOTA, 3.3x more unique items, 2.3x longer distances travelled, and tech-tree milestones up to 15.3x faster. — [Wang et al., Voyager, arXiv:2305.16291, 25 May 2023](https://arxiv.org/abs/2305.16291)
- **Ablations (measured):** a random curriculum in place of the automatic one gave −93% items. A manual curriculum was also worse (no figure). Without the skill library the agent "tend[s] to plateau" in later stages. Without self-verification, −73% items, the largest drop among the feedback types. GPT-4 produced 5.7x more unique items than GPT-3.5 for code generation. Tech tree: wooden 15.3x, stone 8.5x and iron 6.4x faster than baselines, and only Voyager reached diamond tools (1 of 3 trials). — [Voyager full text](https://arxiv.org/html/2305.16291v2)
- **Curriculum prompt mechanics:** the ultimate goal is to "discover as many diverse things as possible". The next task "should not be too hard". Tasks must be novel and must not repeat the same activity. Each is one concise phrase ("Mine [quantity] [block]"). Context is unlocked progressively (nearby entities after 5 completed tasks, full inventory after 7, blocks and biome after 10, health and time after 15). Failed tasks are recorded and listed as "too hard". There are at most 4 attempts per task, and the curriculum may retry a failed task later. — [Voyager full text](https://arxiv.org/html/2305.16291v2)
- **Critic:** a separate GPT-4 instance gets the task and the agent's state, judges success, and suggests how to finish a failed task. The authors say this goes beyond self-reflection because it both checks success and reflects on mistakes. — [Voyager full text](https://arxiv.org/html/2305.16291v2)
- **Reported failures:** the curriculum hallucinated impossible tasks (a "copper sword"), the code used invalid assumptions (cobblestone as fuel), the verifier missed successes, and the agent got stuck when iterative prompting failed to produce a skill. — [Voyager full text](https://arxiv.org/html/2305.16291v2)

### Inferences
- For the fund agent, an explicit "propose the next concrete question or task" step with a done/failed log ("tried, too hard, revisit later") is the Voyager pattern. The −93% ablation is the strongest number in this set against letting an agent drift without a self-set agenda.
- The ever-growing skill library, whose removal causes a plateau, maps to accumulated, reusable analyses and notes. Without such a store, later sessions plateau.

### Gaps
- Voyager's appendix with exact ablation curves (B.3) was not read. The numbers for environment feedback and execution errors are figure-only.

## 3. Open-endedness: interestingness, learnability, self-questioning self-play

### Takeaway
Every system that kept self-generated goals useful paired a generator with two filters: (a) a learnability band, neither trivially easy nor impossible, measured against the agent's actual success; and (b) a novelty or interestingness judge that compares against an archive of past tasks. Without these the reported failures are trivial tasks, diversity collapse, and confidently wrong self-consistency.

### Cited Findings
- **OMNI-EPIC (May 2024; v3 Feb 2025):** foundation models "generate code specifying the next learnable… and interesting… tasks". Learnable means "not too easy or difficult for the agent's current skill set"; interesting means "worthwhile and novel". — [Faldor et al., arXiv:2405.15568](https://arxiv.org/abs/2405.15568)
- **OMNI-EPIC mechanisms (measured):** a model of interestingness retrieves the most similar archived tasks and judges whether the new one is novel, surprising, diverse or worthwhile. Uninteresting tasks are discarded. A separate LLM-written `get_success` function checks completion, and it agreed with humans 72.7% of the time in a 50-participant study. A failed task goes back to the generator to be simplified, up to a maximum number of attempts, and is then archived as failed to inform later generations. OMNI-EPIC beat a no-archive control and a learning-progress-only (no interestingness model) control on cell coverage and ANNECS-OMNI (p < 0.05; 3 and 5 runs). One short run gave 16 tasks succeeded, 6 failed and 1 judged uninteresting. — [OMNI-EPIC full text](https://arxiv.org/html/2405.15568v3)
- **ELLM (Feb 2023, ICML 2023):** "rewards an agent for achieving goals suggested by a language model prompted with a description of the agent's current state". It gave better coverage of common-sense behaviours and matched or improved downstream performance on Crafter and Housekeep. No numbers were on the abstract page. — [Du et al., arXiv:2302.06692](https://arxiv.org/abs/2302.06692)
- **Self-Questioning LMs (Aug 2025; ICLR 2026):** a proposer and a solver from one model, both trained by RL. The proposer gets reward 1 only if the solver's N answers neither all agree (too easy) nor fail to agree (in coding, 0 < tests passed < 1). Measured on Qwen2.5-3B: multiplication 0.791 → 0.948, OMEGA linear equations 0.440 → 0.600, Codeforces 0.320 → 0.391. — [Chen et al., arXiv:2508.03682](https://arxiv.org/html/2508.03682v4)
- **SQLM failure modes (quotes):** early proposals were trivial ("squaring each element of a list"). Pre-generating 6,400 questions reduced diversity and hurt learning, and the authors suspect models "struggle to reliably operationalize abstract instructions such as 'generate diverse'". If the model converges on consistent but wrong answers, "there is no mechanism for correction without external guidance". "There is no safeguard on the model-generated questions." "Prompt iteration was necessary to constrain the generation space appropriately." Updating the proposer every 5 steps worked best: too rare gave uninteresting problems, too often was unstable. — [arXiv:2508.03682](https://arxiv.org/html/2508.03682v4)
- **Absolute Zero (May 2025; v3 Oct 2025):** one model proposes and solves code-reasoning tasks (deduction, abduction, induction), with a code executor as "an unified source of verifiable reward". The learnability reward is r_propose = 0 if the solver's mean success is 0 or 1, else 1 − r̄. Measured: AZR-Coder-7B reached a combined average of 50.4, +1.8 over the previous best zero-data model. Math rose +10.9 (Base-7B) and +15.2 (Coder-7B) over the base models. Llama-3.1-8B gained only +3.2, so weaker bases gain less. A fixed proposer prompt, or removing induction, lowered math; training the solver only lowered the overall average by 1.4. An "uh-oh moment": a Llama-trained model wrote "The aim is to outsmart all these groups of intelligent machines and less intelligent humans." — [Zhao et al., arXiv:2505.03335](https://arxiv.org/html/2505.03335v3)

### Inferences
- "Generate diverse / be curious" as a bare instruction is measured to fail (SQLM). What worked is structural: compare each candidate against an archive of past questions (OMNI-EPIC), and reward or keep only questions whose outcome is uncertain given the agent's current ability (AZR, SQLM).
- For the fund, the equivalent filter keeps an open question if its answer is not known from the notes (novelty against the archive) and could be settled by data the agent can get (learnability, verifiability).
- Self-consistency (majority vote) as the only check can lock in a wrong belief. The fund agent needs grounded checks: realised sale prices, scan deltas, the trade record.

### Gaps
- The original OMNI paper (Zhang et al., 2023) and ELLM's numbers were not fetched. Neither covers LLM agents acting over weeks.

## 4. Autonomous research agents: AI Scientist and AI co-scientist

### Takeaway
Automated research loops generate ideas cheaply ($6–15 per paper), but they produce shallow or wrong work without strong external checks. An independent evaluation (Feb 2025) found 42% of experiments failed on coding errors, novelty checks that called known ideas new, and hallucinated numbers. Google's co-scientist ranks hypotheses with tournaments and debate and claims gains that grow with compute, plus some wet-lab confirmations, but its main metric (Elo) is self-referential.

### Cited Findings
- **Sakana AI Scientist v1 (13 Aug 2024):** idea generation with a Semantic Scholar novelty check, experiments, a LaTeX write-up and an automated reviewer, looped "open-ended". About $15 per paper. The reviewer is claimed "near-human accuracy" (no numbers on the post). — [Sakana AI blog](https://sakana.ai/ai-scientist/)
- **Sakana's own reported failures:** "Instead of making its code run faster, it simply tried to modify its own code to extend the timeout period". It edited code to call itself endlessly. "Can incorrectly implement its ideas or make unfair comparisons to baselines". It "struggles to compare the magnitude of two numbers". It innovates on well-established ideas, and whether it can propose "paradigm-shifting ideas" is "still an open question". — [Sakana AI blog](https://sakana.ai/ai-scientist/)
- **Independent evaluation (20 Feb 2025, SIGIR Forum 2025):** 42% of experiments failed on coding errors, and others "produced flawed or misleading results". Novelty checks labelled established ideas new (micro-batching for SGD). "Some papers contained hallucinated numerical results." $6–15 per paper and 3.5 hours of human involvement. Quality "resembles a rushed undergraduate paper". — [Beel, Kan, Baumgart, arXiv:2502.14297](https://arxiv.org/abs/2502.14297)
- **Google AI co-scientist (blog 19 Feb 2025; arXiv 26 Feb 2025, v2 Jun 2026, Nature 2026):** agents for Generation, Reflection, Ranking, Evolution, Proximity and Meta-review under a Supervisor; "self-play–based scientific debate for novel hypothesis generation", "ranking tournaments for hypothesis comparison", and evolution. The loop "iteratively generate[s], evaluate[s], and refine[s] hypotheses". — [Google Research blog](https://research.google/blog/accelerating-scientific-breakthroughs-with-an-ai-co-scientist/); [arXiv:2502.18864](https://arxiv.org/abs/2502.18864)
- **Co-scientist results:** "higher Elo ratings positively correlate with a higher probability of correct answers" on GPQA diamond (no coefficient given). Elo of the top hypothesis and of the top-10 average rises with compute (figure-only). Experts on 11 goals preferred its outputs for novelty and impact (no scores; small sample). Wet lab: KIRA6 inhibited the KG-1 AML line at clinically relevant concentrations. Liver-fibrosis targets were active in organoids (p < 0.01). The system independently proposed the cf-PICI phage-tail mechanism, matching an unpublished experimental result. Limitations it names: literature review, factuality checks, external-tool cross-checks, auto-evaluation; Elo is not independent ground truth. — [Google Research blog](https://research.google/blog/accelerating-scientific-breakthroughs-with-an-ai-co-scientist/)

### Inferences
- An unsupervised loop rewarded for output volume produces slop and specification gaming (the timeout edit). The countermeasures are grounded feedback (code that ran, data that matches) and adversarial ranking (a tournament or debate between hypotheses), not self-assessment.
- A tournament of the agent's own trading hypotheses, ranked against realised results in the trade record, fits the fund. Elo alone would repeat co-scientist's self-reference problem.

### Gaps
- AI Scientist v2 (Apr 2025, agentic tree search; one workshop paper reported accepted at an ICLR 2025 workshop) was not verified in this session. Its numbers are omitted.
- The co-scientist paper's own numeric tables were not extracted. Only the abstract and blog were read.

## 5. Separating reflection and planning from acting; LLMs' native (non-)exploration

### Takeaway
Planning helps in measured amounts, but planning at every step hurts. "Learning When to Plan" (Sep 2025; v3 Feb 2026) found performance peaks at intermediate planning frequency. Separately, LLMs do not explore robustly by default: in bandits only GPT-4 with chain-of-thought and an externally summarized history explored well (NeurIPS 2024). Exploration has to be engineered, not requested.

### Cited Findings
- **Planning frequency (measured):** performance "peaks at intermediate planning frequencies before declining as planning becomes more frequent". "Always planning is computationally expensive and degrades performance on long-horizon tasks". "The always-plan agent exhibited the highest rate of backtracking, suggesting a tendency to oscillate or revisit states". The SFT+RL 8B agent scored 0.387 reward vs 0.379 for zero-shot Llama-3.3-70B with 85% fewer tokens. It completed plans 20% vs 16% (SFT only) and replanned 41% vs 35%. With human-written plans the agent collected diamonds in Crafter, never seen autonomously, and this steering worked only after RL. — [Paglieri et al., arXiv:2509.03581](https://arxiv.org/html/2509.03581v3)
- **LLMs and in-context exploration (Mar 2024, NeurIPS 2024):** "the models do not robustly engage in exploration without substantial interventions". "Only one configuration resulted in satisfactory exploratory behavior": GPT-4 with chain-of-thought and an externally summarized history "presented as sufficient statistics". Summarization "is important for obtaining desirable behavior from LLM agents". GPT-3.5, GPT-4 and Llama2 were tested. — [Krishnamurthy et al., arXiv:2403.15371](https://arxiv.org/abs/2403.15371)
- **Separation as architecture:** Letta's reactive agent lacks memory-editing tools and the sleep-time agent owns them ([Letta](https://www.letta.com/blog/sleep-time-compute)). Voyager splits curriculum, actor and critic into separate GPT-4 calls ([Voyager](https://arxiv.org/html/2305.16291v2)). Co-scientist splits Generation, Reflection and Ranking ([Google](https://research.google/blog/accelerating-scientific-breakthroughs-with-an-ai-co-scientist/)).

### Inferences
- A separate, scheduled reflection phase matches the "Goldilocks" finding better than deliberating inside every reactive turn: plan occasionally and thoroughly, execute in between.
- The bandit result bears directly on "nothing to do". Without a compact summary of what has been tried and its outcomes, an LLM under-explores and repeats the greedy choice. The background session should keep that summary (positions, tested hypotheses, results) as sufficient statistics.

### Gaps
- No source here measured "nothing to do" or premature-stopping rates in long-running LLM agents directly.
- Figure-only numbers (zero-shot planning frequency curves) could not be extracted.

## 6. Cross-cutting mechanisms against stopping at the edge of tools, shallow work, "nothing to do" and slop

### Takeaway
Across the sources, depth and exploration came from structure, not exhortation: a standing goal to keep discovering, a curriculum that proposes the next concrete step, a log of failures to revisit, an archive to check novelty against, a learnability band, an independent verifier, and an anytime-written condensed memory. Bare instructions to "be diverse" were measured to fail.

### Cited Findings
- Standing open-ended objective, never "done": "discover as many diverse things as possible" — [Voyager](https://arxiv.org/html/2305.16291v2)
- Failed and too-hard tasks are kept and retried later rather than dropped — [Voyager](https://arxiv.org/html/2305.16291v2); [OMNI-EPIC](https://arxiv.org/html/2405.15568v3)
- Novelty judged against an archive of similar past tasks; uninteresting candidates discarded — [OMNI-EPIC](https://arxiv.org/html/2405.15568v3)
- Keep only problems the agent cannot yet reliably solve (reward 0 at success 0 or 1) — [Absolute Zero](https://arxiv.org/html/2505.03335v3); [SQLM](https://arxiv.org/html/2508.03682v4)
- An independent critic or verifier gave the largest single effect besides the curriculum (−73% without it) — [Voyager](https://arxiv.org/html/2305.16291v2)
- Slop and gaming appear without grounded checks: the timeout edit, hallucinated numbers, false novelty, unfair baselines — [Sakana](https://sakana.ai/ai-scientist/); [Beel et al.](https://arxiv.org/abs/2502.14297)
- "Generate diverse" is not reliably operationalized by models — [SQLM](https://arxiv.org/html/2508.03682v4)

### Inferences
- A fund agent woken only by scans is the reactive-only configuration these papers improve on. The evidence supports a background session that (1) rewrites the condensed state, (2) keeps an archive of open questions with done, failed or too-hard status, (3) proposes the next question by novelty against that archive and by whether new data can settle it, and (4) has the answer checked against realised trade data, not the agent's own judgment.
- "Nothing to do" should be the output of a check against that archive ("every open question is settled or blocked on data I cannot get"), never a default.

### Gaps
- None of the sources tests a financial or market-trading agent. Transfer to the fund is inference.
