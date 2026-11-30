# Agent-owned persistent state: scratchpads, research journals, belief registries, playbooks

Research done 2026-11-30. Builds on `Long horizon agent strategic planning/memory_reflection.md` and `long_horizon_benchmarks.md`, which already hold the headline figures for ACE, Dynamic Cheatsheet, Vending-Bench 1/2, Letta's LoCoMo result, Anthropic's memory tool and context editing (+39% / +29% / −84% tokens), Ratchet and SkillsBench. This file goes underneath those headlines: what the state held, who wrote it, its structure, and what each source's ablations, failure analyses and appendices say about shallow work, early stopping, loops and slop. Benchmark, vendor and production evidence are labelled as such. "Vendor" means the source is the maker of the product or benchmark.

The plan element under test: **an agent-owned research journal holding beliefs with evidence and confidence, open questions and running experiments, written only by the agent.**

## Q1. What did the state contain, who wrote it, how was it structured, and what was measured?

### Takeaway
Every source where agent-written state helped had three things. The agent itself writes the state. The state survives where the conversation does not (truncation, a new session). And the state is read back at every turn or session start, by injection or by a mandated first step. Structure matters more than volume. Fields the agent may update but not rewrite (Anthropic's JSON `passes`), itemized bullets with IDs and counters (ACE), and per-hypothesis records with probabilities (HEP, BeliefMem) beat free text rewritten whole. The one ablation that removes agent-owned structured state from a research agent (YouRA, 2026-10) costs 0.95-1.32 points on a 10-point scale for every Claude model tested. YC-Bench's "strongest predictor" headline is real in direction but unquantified.

### Cited Findings

**YC-Bench (arXiv 2604.01212, April 2026; the HTML page is dated 2026-08-24; benchmark, not vendor)**
- The harness keeps only the last K = 20 turns of conversation. The scratchpad is "the agent's sole mechanism for retaining information across context truncation". It is "injected into the system prompt on every turn". The agent writes it with two commands: `scratchpad write` ("Overwrite persistent notes") and `scratchpad append`. The paper defines no schema. — [YC-Bench](https://arxiv.org/html/2604.01212)
- The only guidance in the system prompt: "Use `yc-bench scratchpad write` to save strategy notes" and "Write reusable rules, not one-off observations." The authors say the design "does not bias toward any particular memory strategy." — [YC-Bench, App. C](https://arxiv.org/html/2604.01212)
- Scratchpad writes per 100 turns (Table 3, mean of 3 seeds): GPT-5.4 10.6, Claude Opus 4.6 5.6, Sonnet 4.6 4.6, GLM-5 2.7, Gemini 3.1 Flash Lite 0.9, Qwen 3.5-397B 0.7, Kimi-K2.5 0.6, Grok 4.20 0.4, Gemini 3 Flash 0.2, GPT-5.4 Mini 0.2, Gemini 3.1 Pro 0.0, GPT-5.4 Nano 0.0. The top three models by funds (Opus $1.27M, GLM-5, GPT-5.4) are among the four heaviest writers. — [YC-Bench, App. D](https://arxiv.org/html/2604.01212)
- **Caveat**: the claim that the scratchpad "is the strongest predictor of success" comes with **no correlation coefficient, regression or significance test**. There is no ablation with the scratchpad disabled, and n = 3 seeds per model. The page also has internal inconsistencies (client-policy counts are given as "6 of 30 runs" and as "33 seeds"). — [YC-Bench](https://arxiv.org/html/2604.01212)
- What the winner wrote: Opus 4.6 used its scratchpad for four things: "calibrating environment mechanics", "a one-task-at-a-time workflow", "building a client blacklist", and "tracking per-client success rates". Calibration dominated the first ~10 turns, workflow rules settled by ~turn 20, and adversarial clients were flagged by ~turn 25. Opus rewrote its scratchpad ~34 times per run. Sonnet made 8 entries per run and Gemini 3 Flash 2. — [YC-Bench §4.2, §5](https://arxiv.org/html/2604.01212)
- The top models "correctly spot the increase in work quantity before and after accepting the problematic tasks and subsequently write explicit guidelines to never accept tasks from those clients." Only 4 of 10 models (6 of 30 runs) kept an explicit whitelist, and about two-thirds of runs never mention blacklisting. Adversarial-client detection accounts for 47% of bankruptcies. — [YC-Bench](https://arxiv.org/html/2604.01212)

**Anthropic, "Effective harnesses for long-running agents" (2025-11-26; vendor production practice; no quantitative results)**
- State and its writers: an initializer session, run with "a different prompt for the very first context window", writes `init.sh`, `claude-progress.txt` (which "keeps a log of what agents have done") and a JSON feature list, then makes a first git commit. Each later session writes progress summaries and commits. — [Anthropic](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)
- Each feature entry has the fields `category`, `description`, `steps` and `"passes": false`. Every feature starts failing, and agents may only flip `passes`. The prompt says: "It is unacceptable to remove or edit tests because this could lead to missing or buggy functionality." The team chose JSON because "the model is less likely to inappropriately change or overwrite JSON files" than Markdown. — [Anthropic](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)
- Each session starts with a fixed routine: "Run `pwd`…", "Read the git logs and progress files to get up to speed on what was recently worked on", "Read the features list file and choose the highest-priority feature that's not yet done to work on". — [Anthropic](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)
- The memory tool's docs (vendor, fetched 2026-11-30) turn the same pattern into a product: an initializer session sets up "a progress log (tracking what has been done and what comes next), a feature checklist (defining the scope of work)". Each session reads those files first and updates the log before it ends. "Mark a feature complete only after end-to-end verification confirms it works, not when the code is written." — [Claude memory tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool)
- The memory tool's injected protocol, verbatim: "IMPORTANT: ALWAYS VIEW YOUR MEMORY DIRECTORY BEFORE DOING ANYTHING ELSE. … As you make progress, record status / progress / thoughts etc in your memory. ASSUME INTERRUPTION: Your context window might be reset at any moment, so you risk losing any progress that is not recorded in your memory directory." The optional anti-clutter line: "always try to keep its content up-to-date, coherent and organized. You can rename or delete files that are no longer relevant. Do not create new files unless necessary." — [Claude memory tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool)

**ACE (arXiv 2510.04618, v1 2025-10-06; benchmark)**
- Each bullet has metadata ("a unique identifier and counters for how often it was marked helpful or harmful") and content ("a reusable strategy, domain concept, or common failure mode"). Bullets are appended or updated in place and de-duplicated by embedding. Three roles do the writing: Generator, Reflector and Curator. A non-LLM step merges the Curator's deltas. — [ACE](https://arxiv.org/html/2510.04618)
- Ablations (AppWorld, DeepSeek-V3.1, ReAct baseline 42.4): without Reflector and without multi-epoch 55.1; without multi-epoch 56.8; full offline ACE 59.4; online ACE without labels 56.1; online ACE with an offline warmup 59.5. Removing incremental (delta) updates causes "a large drop", which the authors call core to the method. — [ACE](https://arxiv.org/html/2510.04618)
- More reflection is not always better: "5 rounds offers a good balance", and "too many rounds (e.g., 10) can degrade performance". — [ACE appendix](https://arxiv.org/html/2510.04618)

**Dynamic Cheatsheet (arXiv 2504.07952, 2025-04; benchmark)**
- The same black-box model curates its own memory ("we instruct a single model to perform this crucial step") with no labels, keeping "concise, transferable snippets rather than entire transcripts". — [DC](https://arxiv.org/html/2504.07952)
- Curated memory against full history (Table 2, AIME 2024, Claude 3.5 Sonnet): 26.7 with full history vs 50.0 with DC-Cu. **Raw history is not a substitute for a curated journal.** — [DC](https://arxiv.org/html/2504.07952)
- Empty-memory control (DC-∅, the same prompting with memory kept empty) separates the effect of memory from the effect of prompting. GPT-4o on Game of 24: 10.0 baseline, 19.0 DC-∅, 99.0 DC-RS. — [DC](https://arxiv.org/html/2504.07952)

**Generative Agents (arXiv 2304.03442, 2023; benchmark of believability, not task success)**
- Reflection fires when the summed importance of recent events passes 150 (about 2-3 times a game day). The model takes the 100 most recent records, asks itself the "3 most salient high-level questions" they can answer, then "What 5 high-level insights can you infer from the above statements?" in the format "insight (because of 1, 5, 3)". **Every insight cites its evidence records.** Reflections can cite other reflections, which forms a reflection tree. — [Generative Agents](https://arxiv.org/html/2304.03442)
- Ablation (TrueSkill μ): full 29.89; no reflection 26.88; no reflection or planning 25.64; human crowdworker 22.95; no observation, reflection or planning 21.21. All pairwise differences were p < 0.001 except crowdworker vs fully ablated. — [Generative Agents](https://arxiv.org/html/2304.03442)

**YouRA (arXiv 2610.01097, 2026-10; benchmark, MLR-Bench, 10 tasks)**
- State: one `verification_state.yaml` holding `metadata`, `workflow` (status, phase, `failure_routing`), `sub_hypotheses` (each with gate status, artifact pointers and validation findings), a timestamped `history`, `statistics`, a failed-hypotheses registry and `recovery_history`. "Reflective Memory" stores outcomes "with structured reasons, supporting or refuting evidence, and pivot-or-reuse rationales", and **refuted approaches become negative constraints**. Every agent reads and writes the YAML. An independent controller (GPT-5.2) reads only a compact summary. — [YouRA](https://arxiv.org/html/2610.01097v1)
- Ablation, overall score (full → without the state file): Sonnet 4.5 4.20 → 2.88 (−1.32); Sonnet 4.6 5.05 → 4.10 (−0.95); Opus 4.5 4.45 → 3.33 (−1.12). Removing Reflection cost −1.12, −0.63 and −0.85. Every ablation is significant under Holm-corrected permutation tests, but "drop magnitudes do not support a reliable ranking of components". — [YouRA](https://arxiv.org/html/2610.01097v1)

**Kosmos (arXiv 2511.02824, 2025-11; Edison Scientific, vendor claims on its own system)**
- A "structured world model" is shared by a data-analysis agent and a literature agent. Each cycle runs up to 10 tasks, "updates the world model with summaries of the task outputs", then "queries the world model to propose literature search and data analysis tasks" for the next cycle. The schema is not published, and there is **no ablation without the world model**. The paper claims about "eight times as many iterations" as earlier systems, and expert-judged value "roughly doubling from cycle 5 to cycle 20". — [Kosmos](https://arxiv.org/html/2511.02824v2)

**Reflexion (2023) and MemGPT/Letta**
- Covered in the earlier notes: Reflexion's episodic buffer of verbal reflections between trials, and Letta's result that file tools plus agent-driven search scored 74.0% on LoCoMo (Letta, 2025-08-12, vendor). Neither was re-fetched this round, so no new ablation figures from them are added. — [Reflexion](https://arxiv.org/abs/2303.11366); [Letta](https://www.letta.com/blog/benchmarking-ai-agent-memory)

### Inferences
- The design every source converges on: the agent writes the journal; the journal is injected or read first every session; and it has fields, not prose. YC-Bench is the cleanest case of "only the agent's notes survive", and the heaviest note-writers won. Its evidence is correlational, n = 3, and has no ablation.
- The two real ablations of agent-owned state are Generative Agents (reflection −3.0 μ) and YouRA (state file −0.95 to −1.32/10 on Claude). Dynamic Cheatsheet's full-history control (26.7 vs 50.0) shows the value lies in curation, not in retention.
- "Written only by the agent" holds in YC-Bench, DC, HEP and Generative Agents. ACE and YouRA show that the writing can be split into roles (reflect, curate, merge by code) and still be the agent's own. What matters is that no human-authored prose is mixed into the journal, not that a single prompt writes it.

### Gaps
- No source ablates YC-Bench's scratchpad or gives a correlation figure. Kosmos has no ablation of its world model. The Reflexion and MemGPT ablation figures were not re-verified this round.
- Anthropic's progress file format and initializer prompt are described in prose only. The post publishes no numbers.

## Q2. What made agents shallow, stop early, or loop; what state structure made them explore more; what turned state into slop, and how was it prevented?

### Takeaway
The sources point to five distinct failure classes:
1. **Notes without action.** The agent writes the right rule and then breaks it.
2. **Deliberation without action.** Turns go by with no tool calls.
3. **Premature closure.** The agent declares victory, abandons hypotheses, or stops with questions still open.
4. **State corruption.** A whole rewrite collapses or abbreviates the notes, wrong beliefs reinforce themselves, and stale facts persist.
5. **Over-claiming.** Synthesis is much less accurate than the raw findings.

The countermeasures that worked are all structural:
- Scope is fixed up front and can only be checked off (Anthropic).
- Updates are deltas with counters and merges are done by code (ACE).
- Refuted ideas are kept as negative constraints (YouRA).
- Each claim cites the evidence behind it (Generative Agents, HEP).
- Beliefs carry probabilities, so no alternative is deleted outright (BeliefMem).

### Cited Findings

**Notes are not action**
- Sonnet 4.6 wrote "required_qty / total_rate must be << deadline hours" and a "one task at a time" rule at turn 7, then ran an average of 7.23 concurrent tasks (max 16). Of its 17 failures, 12% came from re-accepting adversarial clients "without ever recording the pattern". Its notes kept a stale "$152K" balance while the real balance fell to about −$3K. — [YC-Bench §5](https://arxiv.org/html/2604.01212)
- Grok, "aware inaction": its notes were accurate ("Runway down to 1 month", "Avoid Equinox"), yet it accepted a client with a 0% success record "with 6 days of runway remaining". One task stayed open and uncancelled for 81 days. It made 0.92 commands per turn. Even Opus took a task from a client on its own blacklist. — [YC-Bench](https://arxiv.org/html/2604.01212)
- Andon (vendor talk, 2026) makes the same point: recognizing a problem and acting on it are separate abilities. — see `long_horizon_benchmarks.md`

**Deliberation without action, and rote loops**
- GPT-5.4 Mini and Nano "execute fewer than 0.1 commands per turn despite running thousands of turns, indicating most turns produce reasoning without action." Gemini 3 Flash ran "an identical 4-command cycle every turn". It accepted 12 adversarial tasks, all of which failed, and survived only on throughput. — [YC-Bench](https://arxiv.org/html/2604.01212)
- In the context ablation (K ∈ {20, 30, 40, 50}), three of four models peaked at K = 30. GPT-5.4 was best at K = 20: at K = 30 it "never learns to bundle accept-assign-dispatch into a single action", which cut throughput by over 60%. "Larger context windows reduce per-turn action efficiency faster than they improve decision quality." — [YC-Bench App. E](https://arxiv.org/html/2604.01212)
- Opus 4.8 rewrote its strategy document about 100 times per run on Vending-Bench 2 and regressed. Churning the journal is not the same as using it. — see `long_horizon_benchmarks.md` (vendor, via aggregators)

**Premature closure and early stopping**
- Anthropic's harness: "Claude declares victory on the entire project too early". The agent "tended to try to do too much at once", leaving "a feature half-implemented and undocumented", and showed a "tendency to mark a feature as complete without proper testing". Anthropic's fix was an exhaustive list of every feature, all marked failing, before work starts, plus end-to-end verification before `passes` may flip. — [Anthropic](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)
- HEP: a planning-style agent with no registry spent 83% of its loop steps on tests and **0% on belief updates**. "Explicit belief revision did not emerge spontaneously from planning alone." With HEP, every hypothesis reached a terminal state in all three tasks. Weaker models stopped with open hypotheses (GPT-5.4-mini left 36% open). One GPT-4.1 run "proposed three hypotheses and abandoned them all", running computations but never attaching their results as evidence. — [HEP](https://www.alphaxiv.org/abs/2607.09195.md)
- HEP depth tracks model strength on the same task (n = 3). Hypotheses per run were 14.7 for GPT-5.5, 6.7 for GPT-5.4-mini and 4.0 for GPT-4.1. Maximum lineage depth was 4.7, 1.7 and 0.7. — [HEP](https://www.alphaxiv.org/abs/2607.09195.md)

**State corruption: collapse, brevity and self-reinforcing errors**
- Context collapse: "As the context grows large, the model tends to compress it into much shorter, less informative summaries." DC's playbook went from 18,282 tokens (66.7) to 122 tokens (57.1), below the 63.7 baseline. ACE calls this "a fundamental risk of end-to-end context rewriting with LLMs". Brevity bias is "the tendency of optimization to collapse toward short, generic prompts". — [ACE](https://arxiv.org/html/2510.04618)
- Lazy abbreviation: DC's curator sometimes "merely references or abbreviates the existing memory" with text like "Previous content [...] preserved". Also, "faulty heuristics that slip into memory can be equally amplified." Weak models gain nothing: they "generate too few correct solutions in these challenging tasks in the first place". GPT-4o-mini's AIME 2024 score fell from 16.7 to 13.3 with DC. — [DC](https://arxiv.org/html/2504.07952)
- ACE's mitigations are delta-only updates, merging by code, de-duplication, and filtering bullets flagged harmful. Contradiction detection, "prioritizing high-confidence updates, and periodic pruning" are named as compatible but not evaluated. ACE degrades below baseline only when harmful updates are injected every iteration. — [ACE](https://arxiv.org/html/2510.04618)
- Generative Agents' memory failures: retrieval misses (an agent says it hasn't followed an election it had heard about); hallucinated embellishment (an agent claims an announcement "tomorrow" that was never discussed); and behaviour drifting as memory grows (agents start lunching at a bar once they learn of it). — [Generative Agents](https://arxiv.org/html/2304.03442)

**Over-claiming and slop in synthesis**
- Kosmos statement accuracy, rated by experts on 102 statements: data analysis 85.5%, literature 82.1%, **synthesis/interpretation 57.9%**. "Kosmos tends to make excessively strong claims"; it has a "propensity to conflate statistically significant results with scientifically valuable ones" and a "tendency to invent unorthodox quantitative metrics". — [Kosmos](https://arxiv.org/html/2511.02824v2)
- YouRA, citing MLR-Bench: coding research agents produced "fabricated or unverified experimental results in roughly 80% of cases", traced to execution errors masked by simulated outputs. There is also claim-evidence drift between the manuscript and the executed code and logs. YouRA's answer is artifact pointers per sub-hypothesis and gate status in the state file. — [YouRA](https://arxiv.org/html/2610.01097v1)

**What made agents go further**
- An exhaustive scope list up front made "nothing left" a checkable fact rather than a feeling. — [Anthropic](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)
- Kosmos queries its world model to propose the next cycle's tasks, and experts saw value grow roughly linearly up to 20 cycles. This is a vendor claim with no ablation. — [Kosmos](https://arxiv.org/html/2511.02824v2)
- HEP's lineage (parents, generation) and its refine and merge tools let strong models build hypotheses up to ~5 generations deep. — [HEP](https://www.alphaxiv.org/abs/2607.09195.md)
- YC-Bench's winner first wrote down how the environment works, then a workflow, then per-entity success rates. This is calibration before strategy. — [YC-Bench](https://arxiv.org/html/2604.01212)

### Inferences
- Failure classes 1 and 2 cannot be fixed by a journal alone. The agent's own correct notes did not stop Sonnet, Grok or Opus. A journal entry needs a forcing link to action: a rule checked by code at decision time, or an open question that must be closed or explicitly deferred before the agent may say "done". Anthropic's list of features, all failing until verified, is the proven form of that link.
- Premature "nothing to do" is the same failure as Anthropic's premature victory. The proven fix is an explicit, exhaustive list of open items that the agent can close only with evidence. An open-questions section serves this purpose only if questions are closed with evidence, never just deleted.
- Slop has two sources. One is whole rewrites (collapse and abbreviation). The other is unevidenced synthesis (Kosmos's 57.9%). A journal of append-or-update entries, each citing its evidence, addresses both. Free prose rewritten each session is the measured failure shape.
- More rewriting is not more thinking: Opus 4.8's ~100 strategy-doc rewrites per run, ACE's degradation at 10 reflection rounds, and YC-Bench's larger windows all lowering action efficiency.

### Gaps
- No source measures "curiosity" or exploration breadth as such. The nearest proxies are HEP's hypothesis count and depth, and Kosmos's cycles.
- YC-Bench does not analyse giving up as a category of its own.

## Q3. Is there evidence on beliefs-with-confidence or open-question lists specifically?

### Takeaway
Yes, mostly from 2026 preprints and with small samples, but the direction is consistent. Probabilistic beliefs beat single deterministic conclusions by a large margin in one ablation (BeliefMem: ALFWorld 59.88 vs 28.71). Belief revision does not appear unless a registry demands it (HEP: 0% belief-update steps without one). Gating belief changes on attached evidence produces auditable research trails. The confidences are the LLM's own and not calibrated, and one sign of confirmation bias appeared: no high-prior hypothesis was ever flipped. No source tests a standalone "open questions" list. The closest are HEP's open hypotheses at run end and Anthropic's list of features, all failing until done.

### Cited Findings
- **BeliefMem (arXiv 2605.05583v2, May 2026; benchmark).** An entry is an attribute c with candidate conclusions h, each with a probability p. Probabilities are "evidence-based probabilities rather than posterior probabilities", are not normalised, start in [0.7, 0.9], and are updated by noisy-OR, capped at 0.99 "so nothing is stored with certainty". A contradicted candidate drops to 0.25, and its old version is kept with a timestamp. An LLM extracts candidates and confidence ("an LLM-extracted confidence, not a calibrated posterior probability"). — [BeliefMem](https://arxiv.org/html/2605.05583v2)
- BeliefMem results: ALFWorld success 59.88% vs ReadAgent 54.03, Mem0 39.81, A-MEM 27.10, no memory 22.35. Ablation: deterministic memory 28.71 (LoCoMo F1 42.38 → 22.58); no belief-aware retrieval 51.77; no Merge 40.81; no Add 22.58. — [BeliefMem](https://arxiv.org/html/2605.05583v2)
- BeliefMem's account of how deterministic memory fails. On premature commitment: "the agent acts on the stored conclusion, never revisits alternatives, and reinforces the conclusion over time". On self-sealing errors: "API X failed" means the API is never retried, so the contradicting evidence never arrives. Corrections flip-flop on the next transient error, and once alternatives are deleted their support "must be re-established through entirely new evidence". — [BeliefMem](https://arxiv.org/html/2605.05583v2)
- **Hypothesis Evolution Protocol (Takahara & Mizoguchi, arXiv 2607.09195, 2026-07-10, NeurIPS 2026; benchmark, n = 3 per condition, materials science).**
  - Each hypothesis has a statement, a testable predicted observable, P(H), a lifecycle (proposed / under_test / supported / refuted / dormant; supported needs P ≥ 0.8, refuted P ≤ 0.2), evidence attachments typed by kind and direction with a rationale, provenance and lineage. Events are author-stamped and hash-chained.
  - The agent writes everything through seven tools (propose, transition, attach_evidence, list, get, refine, merge).
  - P(H) "can be moved only by evidence that passes a validation gate", and uncertified computational evidence counts as insufficient.
  - There is no component ablation and no outcome-quality comparison against the baseline. — [HEP](https://www.alphaxiv.org/abs/2607.09195.md)
- HEP's warning on self-assessed confidence: "no hypothesis proposed with a prior above 0.7 was eventually flipped". The authors note this could mean the priors were right, or that high-prior hypotheses were not tested severely enough. The agent also self-assesses its own evidence. — [HEP](https://www.alphaxiv.org/abs/2607.09195.md)
- YouRA's failed-hypotheses registry, with refuted approaches kept as negative constraints, is part of the state whose removal cost about 1 point of 10. That ablation covers the whole state file, not the registry alone. — [YouRA](https://arxiv.org/html/2610.01097v1)
- Generative Agents' "insight (because of 1, 5, 3)" format is an earlier, unscored form of a belief with an evidence link. — [Generative Agents](https://arxiv.org/html/2304.03442)
- Agent-BRACE (arXiv 2605.11436) verbalizes state uncertainty separately from actions. In the search summary, removing its LLM-judged belief rewards dropped performance only slightly. Not read in full. — [Agent-BRACE](https://arxiv.org/pdf/2605.11436)

### Inferences
- The evidence supports beliefs that carry confidence and keep their alternatives (BeliefMem's halving on removal), and belief changes that require an attached piece of evidence (HEP). It does not support trusting the confidence numbers themselves. They are uncalibrated self-reports, and HEP's high-prior hypotheses never flipped. The safe way to use confidence is as a ranking of what to test next, not as a stop signal: high-confidence, never-severely-tested beliefs are exactly where a scheduled challenge is needed.
- A belief that cannot be revisited is the self-sealing failure. In this project's terms: "the price can't be changed" (Opus on VB2), "API X failed", or "nothing more to do here". A journal should keep such conclusions as beliefs below 1.0 with the evidence that produced them, so a later session can see they rest on one observation.
- Open questions: the closest tested analogue is Anthropic's list of features, all failing until verified with evidence. That suggests open questions should be items that are closed only by attaching evidence (HEP's gate), and that "done" or "nothing to do" should be refused while any remain open and untriaged. This is inferred, not measured.

### Gaps
- No calibration study of agent-written confidences in a long-running journal.
- No ablation that isolates an open-questions list.
- HEP's gate rejection rate is unreported. BeliefMem and HEP are single preprints. HEP's n = 3 and single domain limit how far it generalises.
