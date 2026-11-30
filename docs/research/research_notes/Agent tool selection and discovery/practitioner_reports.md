# Practitioner reports on agents using the right tool (late 2024 to late 2026)

Researched 2026-11-30. Relevance: Claude Code `claude -p` Opus agents whose rules sit in `agent/*.md` topic files and whose tools (`tools/*.py`) are named only in prose; an agent skipped its topic file and improvised. Every item is dated; **[measured]** marks first-hand numbers, **[opinion]** marks claims without them.

## 1. What teams shipping agents changed to fix wrong-tool or not-found-tool problems, and what improved

### Takeaway
The best-measured fixes share one pattern: they remove the agent's **decision point**. Vercel replaced 17 tools with bash plus one SQL tool. Vercel put a docs index into AGENTS.md instead of a skill. Anthropic and Cursor load tool definitions on demand behind a search or file lookup. Anthropic had an agent rewrite tool descriptions after testing them. Each of these beat leaving the agent to decide whether to look something up.

### Cited Findings
- **Vercel d0 agent, 2025-12-22 [measured, 5 queries]:** Vercel cut 17 specialised tools (SearchSchema, JoinPathFinder, SyntaxValidator, FinalizeQueryPlan...) to bash plus ExecuteSQL over a filesystem semantic layer.
  - Success went from 4/5 to 5/5.
  - Average time went from 274.8 s to 77.4 s, tokens from about 102k to about 61k, and steps from about 12 to about 7.
  - On the worst query the old agent ran 724 s, 100 steps and 145k tokens, then failed. The new one finished in 141 s, 19 steps and 67k tokens.
  - In their words: "We were constraining reasoning because we didn't trust the model to reason." They add a caveat: it "only worked because our semantic layer was already good documentation."
  - Source: [Vercel, We removed 80% of our agent's tools](https://vercel.com/blog/we-removed-80-percent-of-our-agents-tools)
- **Vercel, AGENTS.md vs skills, 2026-01-27 [measured, Next.js 16 API evals]:**
  - Pass rates: no docs 53%; skill available with default behaviour 53% (+0); skill plus explicit instructions to use it 79%; an 8 KB compressed docs index in AGENTS.md 100%.
  - **The skill was never invoked in 56% of cases.** On tests, the unused skill scored *below* baseline (58% vs 63%).
  - Explicit instructions raised skill triggering to 95%+.
  - The wording was fragile. "You MUST invoke the skill" made the agent read the docs first and miss project context, and it forgot the `next.config.ts` change. "Explore project first, then invoke skill" did better.
  - The index is pipe-delimited paths to doc files, compressed from 40 KB to 8 KB, plus the line "IMPORTANT: Prefer retrieval-led reasoning over pre-training-led reasoning."
  - Their theory: passive context means "no decision point", it is present every turn, and it avoids ordering problems. They still recommend skills for action-specific workflows such as upgrades.
  - Source: [Vercel, AGENTS.md outperforms skills in our agent evals](https://vercel.com/blog/agents-md-outperforms-skills-in-our-agent-evals)
- **Manus, 2025-07-18 [practice; numbers about cost, not tool choice]:**
  - "Avoid dynamically adding or removing tools mid-iteration". Removing tools breaks the KV cache, and "removed tools still referenced in history" cause schema violations or hallucinated actions.
  - Instead, Manus masks token logits through a state machine, using response prefill in modes Auto, Required or Specified.
  - Tool names carry consistent prefixes (`browser_`, `shell_`), so a whole group can be allowed or blocked by prefix.
  - Errors stay in context: "Erasing failure removes evidence."
  - The agent rewrites `todo.md` so its goals stay at the end of the context, against drift over about 50 tool calls per task.
  - Cached input costs $0.30/MTok against $3 uncached; the input-to-output ratio is about 100:1.
  - Source: [Manus, Context Engineering for AI Agents](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)
- **Anthropic multi-agent Research, 2025-06-13 [measured]:**
  - Early agents picked wrong tools. "An agent searching the web for context that only exists in Slack is doomed from the start."
  - The fix was explicit heuristics in the prompt: examine all available tools first, match the tool to the user's intent, and prefer specialised tools over generic ones.
  - A **tool-testing agent** used flawed MCP tools dozens of times and rewrote their descriptions. Later agents using the rewritten descriptions finished tasks **40% faster**.
  - Source: [Anthropic, How we built our multi-agent research system](https://www.anthropic.com/engineering/multi-agent-research-system)
- **Anthropic, Writing tools for agents, 2025-09-11 [practice plus a qualitative result]:**
  - Consolidate tools around workflows (one scheduling tool rather than list_users, list_events and create_event; `search_contacts` rather than `list_contacts`).
  - Namespace tools (`asana_search`, `jira_search`), and test prefix against suffix because the choice changed results.
  - Return readable names, not UUIDs, which cut hallucinations.
  - Offer a `response_format` switch; concise mode used about 1/3 of the tokens.
  - Write errors that steer the next call.
  - Refine descriptions with evals. Small description changes gave Sonnet 3.5 state of the art on SWE-bench Verified. A search tool that kept appending "2025" was fixed through its description.
  - Source: [Anthropic, Writing effective tools for agents](https://www.anthropic.com/engineering/writing-tools-for-agents)
- **Anthropic, Advanced tool use, 2025-11-24 [measured, internal]:**
  - "The most common failures are wrong tool selection and incorrect parameters", for example similar names such as `notification-send-user` and `notification-send-channel`.
  - Tool Search Tool, which defers definitions until searched: MCP eval accuracy went from 49% to 74% on Opus 4 and from 79.5% to 88.1% on Opus 4.5. Upfront tool tokens went from about 77K to about 8.7K.
  - Tool Use Examples raised complex-parameter accuracy from 72% to 90%.
  - Programmatic tool calling cut tokens 37% (43,588 to 27,297).
  - Source: [Anthropic, Introducing advanced tool use](https://www.anthropic.com/engineering/advanced-tool-use)
- **Cursor, Dynamic context discovery, 2026-01-06 [measured]:**
  - MCP tool descriptions are synced to files. Only the names sit in static context, and the agent looks up details when needed: **46.9% fewer total agent tokens** in an A/B test of runs that called MCP tools. The effect was significant but varied with how many MCPs were installed.
  - Long tool outputs and terminal sessions are written to files for the agent to grep, rather than truncated.
  - Skills are files found by grep and semantic search, with name and description as static context.
  - Source: [Cursor, Dynamic context discovery](https://cursor.com/blog/dynamic-context-discovery)
- **Mario Zechner, 2025-11-02 [measured token sizes; opinion on reliability]:**
  - Replaced browser MCP servers with a few bash scripts plus a README: 225 tokens, against 13.7k for Playwright MCP's 21 tools and 18.0k for Chrome DevTools MCP's 26.
  - Each script prints its usage when run without arguments; the README says when to use each one.
  - He loads the README explicitly (`@README.md`) because he found skill auto-discovery unreliable.
  - Source: [Zechner, What if you don't need MCP at all?](https://mariozechner.at/posts/2025-11-02-what-if-you-dont-need-mcp/)
- **Cognition/Devin, 2025-06 and 2026-04 [opinion/design]:**
  - Subagents that get a summary lose upstream decisions and misread their task.
  - The April 2026 follow-up says information-gathering subagents "mostly resemble tool calls" and writes stay single-threaded.
  - Neither post covers tool selection itself.
  - Sources: [Cognition, Don't Build Multi-Agents](https://cognition.ai/blog/dont-build-multi-agents); [Cognition, Multi-agents working](https://cognition.ai/blog/multi-agents-working)

### Inferences
- The two Vercel results together are the closest match to this project's failure. A topic file the agent must decide to open behaves like a skill with "default behaviour": it was skipped 56% of the time, and having it available added nothing. A compressed index always in context, naming the files and tools, scored 100%.
- Removal, consolidation and deferred loading all work by shrinking or eliminating the choice the agent must make. Rewording descriptions helps, but it is the weaker lever.

### Gaps
- I found no primary 2024–2026 posts with tool-choice numbers from Cline, Aider, Sourcegraph Amp, Replit, Factory, OpenHands, GitHub Copilot agent or LangChain within the search budget. Their blogs or changelogs would need a dedicated pass.
- Vercel's d0 numbers rest on 5 queries, so the sample is small.

## 2. Patterns: fewer tools, guidance in tool output, errors and hooks that redirect, routers, AGENTS.md, self-documenting scripts

### Takeaway
The strong evidence favours fewer, workflow-shaped tools, or tools loaded on demand through a search or index. Steering errors and denials that name the right tool are standard advice and the mechanism exists, but I found no before/after numbers for "deny and point to the tool". Context files cut both ways: agents reliably use tools a context file *names*, but context files as a whole do not raise success and they add cost.

### Cited Findings
- **ETH Zurich / ICLR 2026, "Evaluating AGENTS.md", arXiv 2602.11988, 2026-02-12 [measured]:**
  - LLM-generated context files changed task resolution by -0.5% on SWE-bench (p=0.87) and -2% on their own benchmark, not significant. They lowered performance in 5 of 8 settings.
  - Developer-written files gave a non-significant +2.4%.
  - Context files of either kind added 2.5–3.9 steps and about 19–23% cost.
  - **Agents do use what the file names.** `uv` was used 1.6 times per task when the file mentioned it and under 0.01 when not. Repository-specific tools were used 2.5 times when mentioned and under 0.05 when not.
  - Repository overviews did not shorten the path to the right files.
  - Recommendation: human-written files should hold only minimal requirements not already in the README.
  - Source: [Gloaguen et al., Evaluating AGENTS.md](https://arxiv.org/html/2602.11988)
- **Errors that steer [practice]:** return actionable guidance rather than opaque codes or tracebacks. Source: [Anthropic, 2025-09-11](https://www.anthropic.com/engineering/writing-tools-for-agents)
- **Keep errors in context [practice]:** wrong turns left in context steer the model away from repeating them. Source: [Manus, 2025-07-18](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)
- **Deny-and-redirect hooks [mechanism, no measurement found]:**
  - A Claude Code PreToolUse hook can return `permissionDecision: "deny"` with a `permissionDecisionReason`, or exit 2 with text on stderr; Claude sees that text as the reason.
  - Community configurations use the reason to suggest the alternative.
  - Source: [Claude Code hooks docs](https://code.claude.com/docs/en/hooks)
- **Self-documenting scripts [practice]:**
  - Claude Code's docs: "For a CLI it hasn't seen before, pointing it at `--help` is enough." Source: [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
  - Zechner's scripts print their usage when run without arguments ([2025-11-02](https://mariozechner.at/posts/2025-11-02-what-if-you-dont-need-mcp/)).
- **Index rather than content in always-loaded context [measured]:**
  - Vercel's 8 KB path index ([2026-01-27](https://vercel.com/blog/agents-md-outperforms-skills-in-our-agent-evals)).
  - Cursor's tool names in static context with details in files ([2026-01-06](https://cursor.com/blog/dynamic-context-discovery)).
  - Anthropic's Tool Search ([2025-11-24](https://www.anthropic.com/engineering/advanced-tool-use)).
- **Explicit selection heuristics in the prompt [measured, indirect]:** "prefer specialized tools over generic ones" was part of the Research system's fixes, alongside the 40% speed-up from rewritten descriptions. Source: [Anthropic, 2025-06-13](https://www.anthropic.com/engineering/multi-agent-research-system)

### Inferences
- The ETH paper's tool-mention numbers say that naming a tool in always-loaded context is the single most effective way to get it used: about 2.5 uses per task against about 0.05. A tool named only inside a topic file the agent never opens counts as not mentioned.
- A deny message that names the right tool combines two levers: the deterministic block from the hooks docs, and the steering error from Anthropic's tools post. Its effect is unmeasured in public sources.

### Gaps
- I found no published router or classifier model that picks an agent's context or tools with before/after numbers. The closest is Anthropic's Tool Search, which is model-driven retrieval, not a separate classifier.
- I found no measured study of hooks that deny a raw command and point to a script.

## 3. Claude Code community practice: skills vs CLAUDE.md, reminder hooks, skills not triggering, rules ignored as sessions grow

### Takeaway
Skills that start themselves under-trigger, and the reports agree on it:

| Source | Approach | Rate |
|---|---|---|
| Vercel | default skill | 44% invoked |
| scottspence | hook injecting a generic instruction | 45% |
| Romanov | pushy descriptions | 15% |
| Romanov | superpowers SessionStart hook | 62% |
| Vercel | explicit always-loaded instruction | 95%+ |

Anthropic's own docs say CLAUDE.md lines are guidelines Claude may decide do not apply. A rule that must always hold belongs in a hook, and a line that keeps being missed means the file is too long. GitHub issues report CLAUDE.md compliance decaying in long sessions and after compaction.

### Cited Findings
- **Anthropic docs, Claude Code best practices (current 2026 page) [official]:**
  - CLAUDE.md and skills are "non-deterministic", while hooks and deny rules are "deterministic".
  - "If you keep adding emphasis to a `CLAUDE.md` line and Claude still misses it, that's a sign the line belongs in a hook."
  - "If Claude keeps ignoring a line that *is* in `CLAUDE.md`, adding IMPORTANT probably won't fix it. Either the file has grown long enough that the line gets lost, or the line is a rule that can't have exceptions."
  - Emphasis "mostly makes Claude over-apply the rule."
  - "`CLAUDE.md` is for guidelines, and Claude is allowed to decide a guideline doesn't apply."
  - Skills: name and description are seen every session; the full file is read "when the task calls for it".
  - "Only write down what Claude can't find on its own." "Keep the enforced set small."
  - Source: [Claude Code best practices](https://code.claude.com/docs/en/best-practices)
- **Serhii Romanov, Towards Data Science, 2026 (exact date not retrieved; page returned 403) [measured, as reported by search snippets]:**
  - Six testing skills on Haiku, Sonnet and Opus. Pushy descriptions added only about 5 points, and near-miss requests never fired a skill.
  - The superpowers SessionStart hook raised firing from 15% to 62% over 936 runs.
  - I did not see the full table.
  - Source: [TDS, A session-start hook raised Claude Code skill firing from 15% to 62%](https://towardsdatascience.com/a-session-start-hook-raised-claude-code-skill-firing-from-15-to-62/)
- **Scott Spence, 2025-11-06, updated 2026-09-13 [measured, small sample]:**
  - A UserPromptSubmit hook with a generic instruction ("If the prompt matches any available skill keywords, use Skill(skill-name)") activated the skill in 4 of 10 sessions globally and 5 of 10 at project level: "Basically a coin flip".
  - A keyword-matching script that names the skill "consistently works", but he gives no number for it.
  - Source: [scottspence.com](https://scottspence.com/posts/claude-code-skills-dont-auto-activate)
- **pavliuko, 2026-05-05 [first-hand, no numbers]:**
  - Directive descriptions ("ALWAYS invoke this skill when...", plus "do not use tool X directly") help, but must be redone for every skill.
  - What worked best was a UserPromptSubmit hook that scores the prompt against per-skill rules in `rules.json` and injects a ranked banner, nothing below a threshold.
  - Source: [pavliuko, Claude Code keeps ignoring my skills](https://pavliuko.github.io/about/2026/05/05/claude-code-keeps-ignoring-my-skills/)
- **Skill description budget [community report]:**
  - Skill descriptions beyond a character budget are reportedly dropped or listed by name only. An issue cited as #64606 is titled "Skill description budget silently truncates routing information"; the workaround is `SLASH_COMMAND_TOOL_CHAR_BUDGET`.
  - Issue #9716 reports skills not discovered even when the query matched the description.
  - I did not verify either against GitHub directly.
  - Sources: [dev.to, lizechengnet](https://dev.to/lizechengnet/why-claude-code-skills-dont-trigger-and-how-to-fix-them-in-2026-o7h); [horadecodar](https://horadecodar.com.br/skill-claude-code-nao-acionada/); [scottspence](https://scottspence.com/posts/claude-code-skills-dont-auto-activate)
- **agentskills.io [guidance]:** "the description carries the entire burden of triggering". Say what the skill does *not* do, so it is neither too vague nor too broad. Source: [agentskills.io, Optimizing descriptions](https://agentskills.io/skill-creation/optimizing-descriptions)
- **GitHub issues on CLAUDE.md drift [first-hand bug reports, read through the claudeissues.com mirror]:**
  - #19471: rules followed until compaction, then ignored; one user reported forgetting after 11 compactions.
  - #62087: "the longer the session, the more frequently guidelines are ignored."
  - #39502: rules ignored mid-conversation, framed as salience rather than compaction.
  - #85544: in a 9-hour session, pre-existing rules lost to newly written ones.
  - #42046: rules loaded but not followed.
  - Sources: [#19471](https://claudeissues.com/issue/19471-bug-claude-md-instructions-completely-ignored-after-context-compaction); [#62087](https://claudeissues.com/issue/62087-claude-code-repeatedly-ignores-project-level-claude-md-guidelines-during-impleme); [#39502](https://claudeissues.com/issue/39502-bug-claude-md-instructions-silently-ignored-mid-conversation-despite-available-c); [#85544](https://claudeissues.com/issue/85544-long-sessions-pre-existing-claude-md-rules-lose-to-newly-written-ones-and-the-ag); [#42046](https://claudeissues.com/issue/42046-bug-instructions-in-claude-md-and-memory-files-are-loaded-into-context-but-not-c)
- **Manus recitation [practice]:** keep goals at the end of the context by rewriting a todo file. This is the same countermeasure, in a different harness, to the long-session salience loss reported above. Source: [Manus, 2025-07-18](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus)

### Inferences
- For `claude -p` agents whose system prompt says "read `agent/<topic>.md` before X work", the measured community pattern predicts that the read is skipped often. Each request is effectively a skill-trigger decision. The data favour three things:
  1. putting the index of tools (names and what each answers) in the always-loaded system prompt itself, as Vercel's index and ETH's "mentioned" tools did;
  2. injecting the relevant topic file or tool names per request, deterministically, rather than asking the model to fetch them;
  3. where the improvised path is detectable (for example a raw web fetch or ad-hoc parsing where a `tools/*.py` exists), a PreToolUse deny whose reason names the tool.
- The 40–62% hook results are for *generic* reminders. Hooks that name the specific skill or tool for the specific prompt (Spence's keyword script, pavliuko's ranked banner) are reported as stronger but are unmeasured.

### Gaps
- I could not read the TDS article's full results table (HTTP 403), so the per-model breakdown is unverified.
- I found no official Anthropic number for skill auto-trigger rates.
- The status and comments of the GitHub issues were read through a mirror, not github.com.

## 4. Measured before/after numbers (summary)

### Takeaway
The measured numbers come mostly from Vercel (2025-12, 2026-01), Anthropic (2025-06, 2025-11), Cursor (2026-01), the ETH AGENTS.md paper (2026-02) and two community skill-trigger tests (2025-11, 2026).

### Cited Findings
- Vercel d0, 17 tools to bash: 80% to 100% success, 3.5x faster, 37% fewer tokens, 42% fewer steps ([2025-12-22](https://vercel.com/blog/we-removed-80-percent-of-our-agents-tools)).
- Vercel, docs skill to AGENTS.md index: 53% to 100%. The skill alone gave +0, the skill with instructions 79%, and the skill went uninvoked 56% of the time ([2026-01-27](https://vercel.com/blog/agents-md-outperforms-skills-in-our-agent-evals)).
- Anthropic, rewritten tool descriptions: 40% less task completion time ([2025-06-13](https://www.anthropic.com/engineering/multi-agent-research-system)).
- Anthropic, Tool Search: Opus 4 from 49% to 74%, Opus 4.5 from 79.5% to 88.1%. Tool examples: 72% to 90% ([2025-11-24](https://www.anthropic.com/engineering/advanced-tool-use)).
- Cursor, MCP tools as files: -46.9% tokens ([2026-01-06](https://cursor.com/blog/dynamic-context-discovery)).
- ETH, context files: about 0 success change, +20% cost. A tool mentioned in the file is used about 2.5 times per task against about 0.05 unmentioned ([2026-02-12](https://arxiv.org/html/2602.11988)).
- Skill firing: 15% to 62% with the SessionStart hook ([TDS, 2026](https://towardsdatascience.com/a-session-start-hook-raised-claude-code-skill-firing-from-15-to-62/)); 45% with a generic UserPromptSubmit hook ([Spence, 2025-11](https://scottspence.com/posts/claude-code-skills-dont-auto-activate)).
- Zechner: tool definitions in context fell from 13.7k–18k tokens to 225 for a README ([2025-11-02](https://mariozechner.at/posts/2025-11-02-what-if-you-dont-need-mcp/)).

### Inferences
- Across independent sources, "make the agent decide whether to go look" is the weak spot, and "put the pointer in front of it every turn, or deterministically" is the fix with the biggest measured gains.

### Gaps
- None of the measurements is for `claude -p` with Opus agents reading topic files named in a system prompt. The closest analogue is Vercel's skill vs AGENTS.md test, which ran on its own agents with models not fully specified in the part I read.
