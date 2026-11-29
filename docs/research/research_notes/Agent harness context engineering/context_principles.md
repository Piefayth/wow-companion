# Context engineering and system-prompt design for long-running, tool-using agents (late 2026)

Labels used throughout: **[Vendor]** guidance from a model vendor's docs or blog; **[Research]** a paper or measured benchmark; **[Practitioner]** a team's write-up or opinion. **(single source)** marks a claim found in one place only. Dates are given; anything before 2025 is marked **(older)**.

## 1. What vendors say about system prompt size, structure, altitude and progressive disclosure

### Takeaway
Anthropic's guidance (2025-2026) converges on this: the smallest set of high-signal tokens; instructions at the "right altitude" (principles plus a few canonical examples, not an enumerated rulebook); clearly delimited sections; and everything situational loaded just in time (skills, path-scoped rules, files the agent reads on demand). Always-loaded instruction files should stay under about 200 lines. Newer models need less instruction, not more.

### Cited Findings
- [Vendor] Context is a finite resource subject to "context rot"; the goal is "the smallest possible set of high-signal tokens" that maximise the chance of the desired outcome. Anthropic, Sep 29 2025. — [Effective context engineering for AI agents](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- [Vendor] "Right altitude": the "Goldilocks zone" between two failure modes, brittle hardcoded if-else logic and vague high-level guidance that assumes shared context. — [Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- [Vendor] Structure: organise the prompt into distinct sections "using techniques like XML tagging or Markdown headers"; the exact formatting matters less as models improve. Aim for "the minimal set of information that fully outlines your expected behavior" ("minimal" does not mean short). Start minimal on the best model, then add instructions only for observed failures. — [Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- [Vendor] Examples: curate "a set of diverse, canonical examples" rather than stuffing every edge case in as a rule. — [Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents). The prompting docs add: 3 to 5 examples, wrapped in `<example>`/`<examples>` tags so they are not mistaken for instructions; XML tags reduce misinterpretation when a prompt mixes instructions, context, examples and inputs. — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)
- [Vendor] Long documents go at the top of the prompt, with the query and instructions after them: "Queries at the end can improve response quality by up to 30 percent in tests." — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices) (single source; Anthropic's internal tests, no method given)
- [Vendor] For a long system prompt on Opus 5, pair a key instruction (conciseness) with "a short reminder near the end of the prompt". — [Prompting Claude Opus 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5)
- [Vendor] Just-in-time context: agents keep "lightweight identifiers (file paths, stored queries, web links, etc.)" and load data at runtime with tools. A hybrid is recommended: Claude Code loads CLAUDE.md up front and uses glob/grep just in time. — [Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- [Vendor] Progressive disclosure is "the core design principle" of Agent Skills. There are three levels: name and description in the system prompt at startup, the SKILL.md body read when relevant, then linked files read only when needed. Bundled context is therefore "effectively unbounded". Deterministic operations belong in scripts the agent runs, not in generated tokens. Oct 16 2025. — [Equipping agents for the real world with Agent Skills](https://www.anthropic.com/engineering/equipping-agents-for-the-real-world-with-agent-skills)
- [Vendor] CLAUDE.md size: "target under 200 lines per CLAUDE.md file. Longer files consume more context and reduce adherence." Imports organise a file but "don't reduce its context cost". Multi-step procedures, or rules that matter for one area only, go to skills or to path-scoped `.claude/rules/` files, which load only when matching files are touched. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- [Vendor] "Every line in it takes a little of Claude's attention on *every* task, whether it's relevant or not." Keep only what Claude could not work out from the code: verification commands, places where the code misleads, decisions that are not in the repo, and "anything you've had to correct twice already". From /init, "the work is mostly removing lines". — [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- [Vendor] Skills are lighter than CLAUDE.md for procedures: only the name and description are always present. "Only write down what Claude can't find on its own." — [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- [Vendor] CLAUDE.md "is delivered as a user message after the system prompt, not as part of the system prompt itself… there's no guarantee of strict compliance, especially for vague or conflicting instructions." — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- [Vendor] Newer models need less: on Fable 5, "you can steer most behaviors with a brief instruction rather than enumerating each behavior by name"; "Skills developed for prior models are often too prescriptive… and can degrade output quality. Review and consider removing older instructions." — [Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)
- [Vendor] Give the reason as well as the request. Stating motivation "can give Claude more information about your goals" ([prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)); "Give the reason, not only the request" ([Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)).
- [Vendor] Tools: token-efficient and with minimal overlap; bloated toolsets that create "ambiguous decision points about which tool to use" are a common failure. — [Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- [Vendor, OpenAI] GPT-5 "follows prompt instructions with surgical precision", so vague or conflicting wording hurts more. Use metaprompting: ask the model which minimal phrases to add or remove to fix an unwanted behaviour. — [OpenAI GPT-5 prompting guide](https://developers.openai.com/cookbook/examples/gpt-5/gpt-5_prompting_guide)
- [Practitioner] Manus: keep the prompt prefix stable and the context append-only, with deterministic serialisation, so the KV cache hits (cached input is 10x cheaper; about 100:1 input-to-output tokens). Mask tools rather than removing them mid-task. Use the file system as unlimited, restorable context. Jul 18 2025. — [Manus, Context Engineering for AI Agents](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)

### Inferences
- The harness's 45 KB (roughly 11k tokens), 535-line, heading-less rules file runs against every structural recommendation found: no sections, about 2.7x the 200-line guideline, and everything always loaded. The vendor-shaped design: a short always-on core (identity, the few invariants, how to verify, where things are), situational material moved to files read on demand (skill-style: a one-line index entry per topic file), and a reason attached to each rule.
- `--system-prompt-file` places the rules in the true system prompt. The repo's CLAUDE.md (45 KB) arrives as a user message after it, so in each request the agent gets two large, partly overlapping instruction sets. Overlap is a source of conflict (see section 6).

### Gaps
- Not fetched in this pass: Anthropic's "Building effective agents" (Dec 2024, older) and "Writing effective tools for agents" (2025), OpenAI's "A practical guide to building agents", Google's agent whitepapers. No numbers from them are included.
- No vendor gives a token or KB ceiling for a system prompt as such; the 200-line figure is for CLAUDE.md.

## 2. Evidence on instruction-following degradation with many rules or long context

### Takeaway
Measured degradation is real and has a shape. Accuracy falls as instruction count rises, earlier instructions are favoured, information in the middle is used worst, and distractors and plausible-but-irrelevant text hurt more than raw length. Vendors claim the newest models (Opus 5, 1M window) hold up across the window, but that is a vendor claim, not an independent measurement.

### Cited Findings
- [Research] IFScale (arXiv 2507.11538, Jul 2025): 500 keyword-inclusion instructions in a report-writing task, 20 models from 7 providers. At 500 instructions the best frontier models reach only about 68% accuracy. Three distinct degradation patterns are tied to model size and reasoning ability, plus a primacy bias towards earlier instructions. — [IFScale](https://arxiv.org/abs/2507.11538)
- [Research] Lost in the Middle (Liu et al., TACL 2023, **older**): performance is highest when the relevant information is at the beginning or end of the input and degrades significantly in the middle, "even for explicitly long-context models". — [arXiv 2307.03172](https://arxiv.org/abs/2307.03172)
- [Research] Chroma "Context Rot" (Jul 14 2025, 18 models including Claude Opus 4 and Sonnet 4, GPT-4.1, o3, Gemini 2.5): performance grows "increasingly unreliable as input length grows" even on simple tasks. LongMemEval scores were significantly higher with focused (~300-token) prompts than with full (~113k-token) prompts. One distractor lowers accuracy and four lower it further, with non-uniform effects. Lower question-to-answer similarity degrades faster. Counterintuitively, shuffled haystacks beat logically structured ones in all 18 models. Claude models hallucinated least and abstained most. — [Chroma, Context Rot](https://www.trychroma.com/research/context-rot)
- [Practitioner, citing research] Drew Breunig (Jun 22 2025) catalogues four failure modes: poisoning (a hallucination in the Gemini 2.5 Pokémon agent's goals section kept being referenced); distraction (that agent repeated past actions once its context grew well past 100k tokens; Databricks found Llama 3.1 405B correctness falling from about 32k tokens); confusion (a quantised Llama 3.1 8B failed with 46 tools and succeeded with 19); clash (Microsoft/Salesforce "sharded" multi-turn prompts cost an average 39%, o3 falling from 98.1 to 64.1). — [How Long Contexts Fail](https://www.dbreunig.com/2025/06/22/how-contexts-fail-and-how-to-fix-them.html) (numbers relayed second-hand; primary papers not fetched)
- [Vendor] Opus 5 has a 1M-token window and "its instruction following, tool calling, and reasoning stay consistent throughout the window." — [Prompting Claude Opus 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5) (vendor claim, single source, no published numbers)
- [Vendor] Longer CLAUDE.md files "reduce adherence"; if Claude keeps ignoring a line, "Either the file has grown long enough that the line gets lost, or the line is a rule that can't have exceptions", in which case it belongs in a hook. — [Claude Code memory docs](https://code.claude.com/docs/en/memory), [best practices](https://code.claude.com/docs/en/best-practices)

### Inferences
- A 535-line flat file likely holds well over 100 discrete directives. IFScale's curve says some fraction will be dropped on any given request, with later lines dropped first (primacy). Rules in the middle of a long heading-less file are worst placed (lost in the middle). This fits the reported symptom: corrections the player made earlier were followed for a while, then repeated as mistakes.
- The multi-turn "clash" result (39%) bears on persistent conversations: a correction given mid-thread competes with the agent's own earlier wrong turns in the same context until compaction rewrites them.

### Gaps
- No study found that measures adherence specifically for Claude Opus 4.5 or later against system-prompt rule count. IFScale's per-model table and its 10- and 100-instruction figures were not retrieved.

## 3. Making corrections durable (memory files, learned rules, rules-to-code)

### Takeaway
There are three tiers. (a) Write the correction down where it loads next time: a short memory file, one lesson each, with the why. (b) Move procedures and area-specific rules out of the always-on file into on-demand files. (c) Anything that must hold every time becomes code: a hook, a check, a schema, or a harness gate. "If you keep adding emphasis… that's a sign the line belongs in a hook."

### Cited Findings
- [Vendor] Instructions are "non-deterministic" (prompt, CLAUDE.md, skills: "no *guarantee*") or "deterministic" (hooks, deny rules, managed settings: "applies this every time"). "If something has to happen every time, make it a hook… `CLAUDE.md` is for guidelines, and Claude is allowed to decide a guideline doesn't apply." Keep the enforced set small: "at forty of them, most are probably preferences." — [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- [Vendor] A `Stop` hook that exits with code 2 sends Claude back to work until a check passes (capped at 8 consecutive blocks). "A line like `Always typecheck before you finish`… works most of the time, not every time." — [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- [Vendor] Put "anything you've had to correct twice already" into CLAUDE.md. — [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- [Vendor] Auto memory: Claude writes its own notes from corrections. The first 200 lines or 25 KB of MEMORY.md load at session start, with detail moved to topic files. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- [Vendor] Memory-system recipe: "Store one lesson per file with a one-line summary at the top. Record corrections and confirmed approaches alike, including why they mattered. Don't save what the repo or chat history already records; update an existing note rather than creating a duplicate; delete notes that turn out to be wrong." — [Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)
- [Vendor] Memory tool plus context editing: +39% over baseline on an internal agentic-search eval (context editing alone +29%); 84% fewer tokens on a 100-turn web-search eval. Sep 29 2025. — [Claude blog, Managing context](https://claude.com/blog/context-management) (Anthropic internal evals)
- [Vendor] Periodically remove outdated or conflicting instructions; `/doctor prompt-audit` looks for instructions written for older models, dead references and contradictions. — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- [Research] ACE (Agentic Context Engineering, arXiv 2510.04618, ICLR 2026) treats context as an evolving "playbook" grown by generation, reflection and curation, with "structured, incremental updates". It names two failure modes of naive rewriting: "brevity bias" (summaries drop domain insight) and "context collapse" (repeated rewrites erode detail). Reported +10.6% on agent benchmarks and +8.6% on finance. — [ACE](https://arxiv.org/abs/2510.04618)
- [Practitioner] Manus: leave failed actions and stack traces in context, so the model updates its beliefs and avoids repeating them. — [Manus](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)

### Inferences
- ACE's "context collapse" maps onto auto-compaction at 20%: a correction given in conversation exists only in the thread, and each compaction is a lossy rewrite. A correction has to leave the thread for a file (profile or lesson file) to survive. Rewriting the whole rules file on each change risks collapse; append and edit deltas instead.
- For this harness, the deterministic tier already exists in places (luarules.py, the sandbox's refused list, the taint diff). Repeated agent mistakes that are mechanically checkable (a step shape, a forbidden call, a claim with no evidence) are candidates for the harness to reject and return to the agent, the analogue of a Stop hook.

### Gaps
- No controlled study found comparing "correction as prompt rule" with "correction as memory note" for recurrence rate. Effect sizes for auto memory in Claude Code are not published.

## 4. Getting agents to verify before asserting

### Takeaway
Two levers have vendor-reported effect. One is a prompt rule tying every claim to a tool result from this session ("audit each claim against a tool result"; Anthropic reports it "nearly eliminated fabricated status reports"). The other is a harness gate: a check to run, a Stop hook, or a fresh-context verifier. On Opus 5, generic "double-check your work" instructions cause over-verification and should be removed; the targeted, evidence-tied form is what works.

### Cited Findings
- [Vendor] "Before reporting progress, audit each claim against a tool result from this session. Only report work you can point to evidence for; if something is not yet verified, say so explicitly." In Anthropic's testing this "nearly eliminated fabricated status reports even on tasks designed to elicit them." — [Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5) (single source, internal testing, no numbers)
- [Vendor] Fable 5, "State the boundaries": "check that the evidence actually supports that specific action. A signal that pattern-matches to a known failure may have a different cause." — [Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)
- [Vendor] An `<investigate_before_answering>` template: "Never speculate about code you have not opened… investigate and read relevant files BEFORE answering." — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)
- [Vendor] Opus 5 "verifies its own work without being told to"; explicit verification instructions "cause over-verification… removing them reduces wasted tokens with no loss in quality." Avoid "double-check your answer". — [Prompting Claude Opus 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5)
- [Vendor] "Claude said it was done and it wasn't quite, usually because it had no way to check its own work." Give it the exact check command; enforce it with a Stop hook. — [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- [Vendor] "Separate, fresh-context verifier subagents tend to outperform self-critique." — [Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)
- [Vendor] Provide verification tools as autonomous tasks grow longer. — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)
- [Vendor, OpenAI] Context-gathering pattern: "Get enough context fast. Parallelize discovery and stop as soon as you can act", optionally with a tool-call budget and an escape hatch. — [OpenAI GPT-5 prompting guide](https://developers.openai.com/cookbook/examples/gpt-5/gpt-5_prompting_guide)

### Inferences
- The player's symptom ("asserts things without checking data it had tools to read") is the case the Fable 5 grounding rule targets: claims about game state. A harness analogue is a required evidence field in the answer schema (which read, export section or strip result backs each factual claim in `say`), which the companion can reject when empty. This is an inference; no source measured evidence fields specifically.
- The over-verification warning means the fix should be a narrow grounding rule, not a general "always verify" line.

### Gaps
- No independent (non-vendor) measurement found of the effect of required-evidence fields or claim auditing.

## 5. Long-running conversations: compaction, reset vs keep, note-taking

### Takeaway
Compaction, tool-result clearing, structured notes and sub-agents are the four tools. Vendors now say starting fresh and rediscovering state from files can beat compaction. Keep the plan or state in a file the agent rewrites, so it sits near the end of context. Reset after repeated failed corrections rather than piling on more.

### Cited Findings
- [Vendor] Compaction summarises a near-full conversation into a fresh window; tune it for recall first, then precision. Tool-result clearing is "one of the lightest-touch" forms. Structured note-taking means notes "persisted to memory outside of the context window". Sub-agents return "a condensed, distilled summary". — [Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- [Vendor] "Consider starting with a brand new context window rather than using compaction. Claude's latest models are extremely effective at discovering state from the local filesystem." Be prescriptive about how it starts (for example "Review progress.txt, tests.json, and the git logs"). Use JSON for structured state and git for history. — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)
- [Vendor] Tell the model the harness compacts, or it "might sometimes naturally attempt to bring its work to a close as it approaches the context limit." — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices). Avoid showing remaining-token countdowns, which trigger "suggest a new session" behaviour. — [Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)
- [Vendor] Long conversations: inject reminders into the user turn, or hydrate context through tools or at compaction. — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)
- [Vendor] "`/clear` between unrelated tasks"; "after two failed corrections run `/clear` and write a better prompt instead of a third." — [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- [Practitioner] Manus keeps rewriting a todo.md (about 50 tool calls per task) so the global plan sits at the end of context, against goal drift and lost-in-the-middle. Compression should be restorable: keep the URL or path, drop the body. — [Manus](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)
- [Research] ACE's context collapse: iterative rewriting erodes detail. — [ACE](https://arxiv.org/abs/2510.04618)

### Inferences
- A conversation that persists across many unrelated game requests resembles "unrelated tasks in one session", which the vendor advice says to clear. Durable knowledge belongs in files (profile, lessons, character file); the thread should carry only the current task's working state. Each compaction is otherwise a chance for a correction to be summarised away.

### Gaps
- No source quantifies compaction-induced loss of earlier corrections specifically.

## 6. Anti-patterns

### Takeaway
The documented anti-patterns: contradictions (the model picks one arbitrarily or burns reasoning reconciling them); aggressive emphasis (CRITICAL/MUST overtriggers on Opus 4.5 and later; adding IMPORTANT does not fix a lost line); stale rules written for older models (they degrade output on newer ones); rule lists that enumerate cases instead of stating principle and reason; generic verify-everything scaffolding on Opus 5; few-shot ruts; and unstable prefixes.

### Cited Findings
- [Vendor] Contradictions: "if two instructions contradict each other, Claude may pick one arbitrarily." Applies across user and project files too: "Claude may follow either one". — [Claude Code memory docs](https://code.claude.com/docs/en/memory)
- [Vendor, OpenAI] With contradictions GPT-5 "expends reasoning tokens searching for a way to reconcile the contradictions"; resolving them in a healthcare-scheduling example made reasoning more efficient. — [OpenAI GPT-5 prompting guide](https://developers.openai.com/cookbook/examples/gpt-5/gpt-5_prompting_guide)
- [Vendor] Opus 4.5 and 4.6 are "more responsive to the system prompt… might now overtrigger. The fix is to soften any aggressive language. Where you might have said 'CRITICAL: You MUST use this tool when...,' … use… 'Use this tool when...'." "If in doubt, use [tool]" causes overtriggering. — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)
- [Vendor] "If Claude keeps ignoring a line that *is* in `CLAUDE.md`, adding IMPORTANT probably won't fix it." — [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- [Practitioner, via OpenAI] Cursor found "Be THOROUGH… Make sure you have the FULL picture" counterproductive on GPT-5 (it overused search on small tasks) and softened it. — [OpenAI GPT-5 prompting guide](https://developers.openai.com/cookbook/examples/gpt-5/gpt-5_prompting_guide)
- [Vendor] Stale or over-prescriptive instructions from older models "can degrade output quality"; on Opus 5, remove legacy verification steps "rather than rewriting them". — [Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5), [Prompting Claude Opus 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5)
- [Vendor] Opus 5 follows scope words literally ("only report high-severity issues" makes it report less). — [Prompting Claude Opus 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5)
- [Vendor] "Positive examples of the communication style you want tend to be more effective than instructions about what not to do." — [Prompting Claude Opus 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5)
- [Vendor] Rules without reasons: stating motivation improves targeting. — [Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)
- [Practitioner] Few-shot ruts: repetitive action-observation pairs make the model mimic patterns, so add controlled variation. Timestamps at the top of the prompt break the cache. — [Manus](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)
- [Vendor] Overlapping tools and bloated toolsets create ambiguous decisions. — [Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)

### Inferences
- For this harness: the rules file and CLAUDE.md both describe the channel, steps and game-code rules, so any drift between them is a live contradiction in every request. One owner per fact (the rules file states the agent's behaviour and points to CLAUDE.md or docs for the system's facts) removes the class of problem.
- "Story in the rule" (dated anecdotes inline) costs tokens on every request. The vendor guidance supports a one-clause reason, with the history in a file read on demand (the repo's existing docs/history.md pattern).

### Gaps
- No quantitative study found isolating ALL-CAPS emphasis on post-2025 Claude models; the evidence is vendor guidance plus a practitioner anecdote (Cursor).
