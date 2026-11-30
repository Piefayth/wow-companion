# Vendor mechanisms for agent tool discovery and selection (Anthropic, Claude Code, OpenAI, Google)

Researched 2026-11-30. All figures below are **vendor claims** from the vendors' own docs or blogs, not independent measurements, unless marked otherwise. Doc pages carry no visible dates unless noted; they were read live on 2026-11-30. Scope note: the earlier report (`docs/research/reports/Agent harness context engineering.md`) already covers skill basics (the 1,536-char listing cap, compaction re-attach at 5k/25k, `skillOverrides`, plugin evals) and hooks used to enforce rules. These notes focus on **how a tool gets found and chosen**.

## 1. Anthropic's guidance on writing tools for agents (descriptions, naming, namespacing, consolidation, guidance in results and errors, measured effects)

### Takeaway
Anthropic calls the description "by far the most important factor in tool performance". It recommends few, consolidated, namespaced tools, and treats results and error text as the place to steer the agent's next move. Its published effect sizes are internal: tool-use examples took accuracy from 72% to 90% on complex parameters, and better descriptions alone gave an unquantified SWE-bench state of the art.

### Cited Findings
- **The description is the main lever.** "Provide extremely detailed descriptions. This is by far the most important factor in tool performance." A description should cover what the tool does, "When it should be used (and when it shouldn't)", what each parameter means, and caveats. Aim for "at least 3–4 sentences for each tool description, more if the tool is complex." — [Define tools, Claude API docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)
- **Where tool definitions sit.** The API builds a special system prompt from the tool definitions, ahead of the user's own system prompt: "Here are the functions available in JSONSchema format: {{ TOOL DEFINITIONS }} {{ USER SYSTEM PROMPT }}". Tool definitions are therefore a channel separate from the system prompt text. — [Define tools](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)
- **Consolidation.** "Rather than creating a separate tool for every action (`create_pr`, `review_pr`, `merge_pr`), group them into a single tool with an `action` parameter. Fewer, more capable tools reduce selection ambiguity." — [Define tools](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)
- **Namespacing.** "Prefix names with the service (for example, `github_list_prs`, `slack_send_message`). This makes tool selection unambiguous as your library grows, and is especially important when using tool search." — [Define tools](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)
- **Engineering blog (Anthropic, 2025-09-11).** "We recommend building a few thoughtful tools targeting specific high-impact workflows." "Too many tools or overlapping tools can also distract agents from pursuing efficient strategies." Workflow-level tools replace chains: `schedule_event` instead of `list_users`, `list_events` and `create_event`, and `search_logs` instead of `read_logs`. — [Writing effective tools for agents](https://www.anthropic.com/engineering/writing-tools-for-agents)
- **Naming scheme effects vary by model.** Prefix versus suffix namespacing had "non-trivial effects" on Anthropic's evals, and results vary by LLM. The advice is to "choose a naming scheme according to your own evaluations". Parameters should be named unambiguously (`user_id`, not `user`). — [Writing effective tools](https://www.anthropic.com/engineering/writing-tools-for-agents)
- **Description changes produce measured gains, but no numbers are given.** Precise refinements to tool descriptions helped Claude Sonnet 3.5 reach state of the art on SWE-bench Verified; no delta is published. In another case Claude kept appending "2025" to web-search queries, and fixing the tool description corrected it. — [Writing effective tools](https://www.anthropic.com/engineering/writing-tools-for-agents)
- **Guidance in tool results.** Return only "high signal information". Resolving UUIDs to meaningful names "measurably improved retrieval precision". A `response_format` enum (DETAILED or CONCISE) is suggested; the example measured 206 tokens detailed and 72 concise. Claude Code caps tool responses at 25,000 tokens by default. When output is truncated, the tool should steer the agent toward "many small and targeted searches instead of a single, broad search". — [Writing effective tools](https://www.anthropic.com/engineering/writing-tools-for-agents)
- **Guidance in errors.** Errors should state specific fixes "rather than opaque error codes or tracebacks" and can show correctly formatted inputs. The skills guide adds: "Make validation scripts verbose with specific error messages such as 'Field 'signature_date' not found. Available fields: …'". — [Writing effective tools](https://www.anthropic.com/engineering/writing-tools-for-agents); [Skill authoring best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- **Eval signals for tool design.** Track runtime, number of calls, tokens and errors. Many redundant calls suggest pagination or limits need resizing; many invalid-parameter errors suggest descriptions or examples need work. — [Writing effective tools](https://www.anthropic.com/engineering/writing-tools-for-agents)
- **Tool use examples (`input_examples`).** In internal testing, examples "improved accuracy from 72% to 90% on complex parameter handling" (Anthropic, 2025-11-24). Use 1–5 realistic examples per tool. They help most for "Similar tools that need disambiguation (e.g., `create_ticket` vs. `create_incident`)". Each example costs about 100–200 tokens. — [Advanced tool use](https://www.anthropic.com/engineering/advanced-tool-use); [Define tools](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)
- **Forcing a tool (`tool_choice`).** The options are `auto`, `any`, `tool` and `none`. On Claude Opus 5.5, Sonnet 5.5, Fable 5.1/5.2 and Mythos 5.1/5.2, "`any` and `tool` return a 400 error"; the alternative is `auto` plus prompting ("Prompting still influences which tool `auto` picks"). A forced call skips thinking. The documented soft form is an explicit instruction in the user message: "Use the get_weather tool in your response." — [Define tools](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)

### Inferences
- Anthropic's levers for "pick the right tool" are, in priority order: the tool definition (description and name), examples, fewer non-overlapping tools, then system-prompt prose. Prose that merely names a tool (a script path mentioned in a markdown file) uses none of the first three.
- `tool_choice` forcing is not available on Opus 5.5, the current model, and `claude -p` does not expose it anyway. Forcing cannot be the fix in this harness.

### Gaps
- No published number on how much description quality changes tool-selection accuracy for Claude 4.5 or later; the SWE-bench claim has no delta.
- No Anthropic number on prefix versus suffix namespacing.

## 2. Claude Code mechanisms and which work under `claude -p --system-prompt-file`

### Takeaway
Claude Code has five places that tell the model a capability exists: tool definitions (built-in, MCP), the skill listing, subagent descriptions, deferred-tool names behind ToolSearch, and hook-injected context. Each has its own budget and channel, and none of them depends on the system prompt text. MCP tools are **deferred by default**: only their names and server instructions are in context, so a custom MCP tool is not "visible" by its description unless `alwaysLoad` is set.

### Cited Findings

**Skills: what sits in context**
- The listing holds every skill name always. Descriptions are dropped to fit a budget that "scales at 1% of the model's context window". On overflow, "Claude Code drops descriptions starting with the skills you invoke least". Each entry's `description` plus `when_to_use` is capped at 1,536 characters (configurable with `skillListingMaxDescChars`). The budget can be raised with `skillListingBudgetFraction` or `SLASH_COMMAND_TOOL_CHAR_BUDGET`. `/context` and `/doctor` report the listing's real size. — [Skills docs](https://code.claude.com/docs/en/skills)
- `skillOverrides` states: `"on"` (name and description), `"name-only"`, `"user-invocable-only"` (hidden from the model) and `"off"`. Plugin skills aren't affected; they are managed through `/plugin`. — [Skills docs](https://code.claude.com/docs/en/skills)
- `disable-model-invocation: true` takes the description out of context; `user-invocable: false` keeps it in context but out of the `/` menu. — [Skills docs](https://code.claude.com/docs/en/skills)
- `paths:` frontmatter is a glob that "activate[s] the skill" for matching files Claude reads, edits or writes. The trigger is a file being touched, not the description. — [Skills docs](https://code.claude.com/docs/en/skills)
- **Triggering troubleshooting** (vendor's own list): "Check the description includes keywords users would naturally say"; verify it appears in `What skills are available?`; rephrase; invoke with `/name`. If the YAML is malformed, "Claude can't match against your `description`". — [Skills docs](https://code.claude.com/docs/en/skills)
- **Vendor guidance for rules inside a skill.** "Claude skipped a rule that must hold every time: move the rule into a hook". For guidance applied with judgment, word it to cover the whole task, because the skill is added once and "doesn't re-read the file". — [Skills docs](https://code.claude.com/docs/en/skills)
- **In `-p`.** "Through the SDK or `claude -p`, only the first stacked skill loads". Forked skills are awaited in `-p`. **Synced claude.ai skills aren't downloaded before a short non-interactive run answers** unless `CLAUDE_CODE_SYNC_SKILLS=1`. Project skills' `allowed-tools` apply even in `-p` in an untrusted folder. — [Skills docs](https://code.claude.com/docs/en/skills)
- **Bundled scripts.** Run with `${CLAUDE_SKILL_DIR}/scripts/x.py`; `allowed-tools: Bash(python3 *)` pre-approves them for that turn. "Scripts run efficiently… Only the script's output consumes tokens." "Make clear in your instructions whether Claude should: Run the script (most common) … Read it as reference". "Prefer scripts for deterministic operations." "Pre-made scripts … Are more reliable than generated code". `!`command`` injection runs a command before the skill reaches Claude, and its output replaces the placeholder. — [Skills docs](https://code.claude.com/docs/en/skills); [Skill authoring best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- **Description writing (Skills, all products).** Write in the third person ("The description is injected into the system prompt, and inconsistent point-of-view can cause discovery problems"). Include "both what the Skill does and when to use it", with "specific triggers/contexts". "Claude uses it to choose the right Skill from potentially 100+ available Skills." Maximum 1,024 characters on the API. — [Skill authoring best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- **Referenced files are read partially.** "Claude might partially read files when they're referenced from other referenced files … might use commands such as `head -100` to preview content rather than reading entire files". Keep references one level deep, and give files over 100 lines a table of contents. — [Skill authoring best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- **Watch the navigation.** Look for "Missed connections: Does Claude fail to follow references to important files? Your links might need to be more explicit or prominent" and "Ignored content: If Claude never accesses a bundled file, it might be unnecessary or poorly signaled". — [Skill authoring best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- **Measuring hit rate.** The skill-creator plugin "generates should-trigger and should-not-trigger prompts, measures the hit rate, and proposes description edits". `claude plugin eval` with a `tool_used: Skill` grader does the same for plugin skills. — [Skills docs](https://code.claude.com/docs/en/skills)

**Subagents**
- "Claude automatically delegates tasks based on the task description in your request, the `description` field in subagent configurations, and current context. To encourage proactive delegation, include phrases like 'use proactively'". Claude Code warns at startup when the combined custom-agent descriptions exceed 15,000 tokens. Detail belongs in the agent's prompt, "which only loads when that subagent runs". — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- `skills:` in an agent's frontmatter preloads full skill bodies at startup ("The full skill content is injected, not only the description"). — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- **In `-p`.** `--agents` takes inline JSON or a JSON file path. `CLAUDE_AGENT_SDK_DISABLE_BUILTIN_AGENTS=1` removes the built-in agent types in non-interactive mode. `permissions.deny: ["Agent(Explore)"]` blocks one type. — [Subagents docs](https://code.claude.com/docs/en/sub-agents)

**MCP tools and ToolSearch (deferred tools)**
- "Tool search is enabled by default: MCP tools are deferred and discovered on demand. … Only tool names and server instructions load at session start". This applies on Opus 4, Sonnet 4, Haiku 4.5 and later. — [MCP docs](https://code.claude.com/docs/en/mcp)
- `ENABLE_TOOL_SEARCH` values:
  - unset or `true`: deferred;
  - `auto`: load upfront while definitions are "under 10% of the context window";
  - `auto:N`: a custom percentage;
  - `false`: everything upfront.
  
  Denying `ToolSearch`, or leaving it out of `--tools`, makes MCP tools load upfront. — [MCP docs](https://code.claude.com/docs/en/mcp)
- **Per-server and per-tool overrides.** Per server, `"alwaysLoad": true` in the MCP config means the "tools then load into context regardless of the `ENABLE_TOOL_SEARCH` setting. Use this for a small number of tools that Claude needs on every turn". Per tool, `_meta: {"anthropic/alwaysLoad": true}`. — [MCP docs](https://code.claude.com/docs/en/mcp)
- **Server instructions act like a skill description.** "Server instructions help Claude understand when to search for your tools, similar to how skills work." Include "What category of tasks your tools handle; When Claude should search for your tools". — [MCP docs](https://code.claude.com/docs/en/mcp)
- **Truncation limits.**
  - Server instructions and upfront tool descriptions: 4,096 characters.
  - Deferred tool descriptions: 16,384 characters. Search matches only within the shorter limit, so "put the words Claude would search for near the start".
  - These were 2,048 characters before v2.1.296. The variable `CLAUDE_CODE_MAX_MCP_DESCRIPTION_LENGTH` changes both.
  
  — [MCP docs](https://code.claude.com/docs/en/mcp)
- **Output limits.**
  - A warning shows at 10,000 tokens of MCP output.
  - The default maximum is 25,000 tokens (`MAX_MCP_OUTPUT_TOKENS`); over it, the result goes to a file and Claude gets the path.
  - Text over 50,000 characters is saved to a file.
  - Error text over about 11,000 characters keeps its first and last 5,000.
  
  — [MCP docs](https://code.claude.com/docs/en/mcp)

**Hooks as a discovery and steering channel**
- `additionalContext` "wraps the string in a system reminder and inserts it into the conversation at the point where the hook fired". UserPromptSubmit puts it alongside the prompt. Pre/PostToolUse put it next to the tool result. SessionStart puts it before the first prompt. Stop puts it at the end of the turn, "and the conversation continues". It is capped at 10,000 characters; beyond that the text goes to a file with a 2,000-character preview, and Claude is not asked to read the file. — [Hooks docs](https://code.claude.com/docs/en/hooks)
- **Phrasing of injected context.** Write factual statements, not imperative system commands; text framed as out-of-band system commands "can trigger Claude's prompt-injection defenses". — [Hooks docs](https://code.claude.com/docs/en/hooks)
- **PreToolUse deny.** `permissionDecision: "deny"` with `permissionDecisionReason`: "Claude Code reads the JSON decision, blocks the tool call, and shows Claude the reason." Exit 2 on PostToolUse "Shows stderr to Claude; the tool already ran". Exit 2 on Stop "Prevents Claude from stopping, continues the conversation". Exit 1 is non-blocking: "If your hook is meant to enforce a policy, use `exit 2`." — [Hooks docs](https://code.claude.com/docs/en/hooks)
- **Hooks under `-p`.** Settings and skill-frontmatter hooks run under `-p`, but not under `--bare` (covered in the earlier report). — [Hooks docs](https://code.claude.com/docs/en/hooks); [Headless docs](https://code.claude.com/docs/en/headless)

### Inferences
- **Under `claude -p --system-prompt-file`, every mechanism above still works, because none of them lives in the system prompt text.** Tool definitions, the skill listing (a system reminder, per the earlier report), the deferred-tool name list, subagent descriptions and hook `additionalContext` all ride in separate channels. Replacing the system prompt removes only Claude Code's default prose, including its own guidance on when to use skills or tools. The custom prompt therefore has to carry one line saying skills and tools exist. That is an inference; no doc states what the default prompt says about skills.
- **A `tools/farm.py` mentioned only in a topic file sits at the bottom of the discovery hierarchy.** The agent must:
  1. decide the topic applies;
  2. choose to read the file (prose only);
  3. read far enough to reach the name, despite the documented partial-read behaviour;
  4. prefer the script over its own reasoning.
  
  Every vendor mechanism above removes one or more of those steps:
  - A skill puts trigger words in an always-present listing and states "run X".
  - An MCP tool puts a schema-bearing definition in the tool channel. Deferred by default, it shows only its name unless `alwaysLoad` is set.
  - A UserPromptSubmit hook can inject "tools/farm.py ranks farms" next to the prompt when the prompt matches. That is keyword matching, a heuristic: the player's standing rule needs permission for it.
  - A PreToolUse hook on Bash or Write can see an improvised ranking script being written, but cannot know intent reliably.
- **A deferred MCP tool shows only its name, so its name must carry the selection signal on its own, or `alwaysLoad` must be set.** For a handful of game tools, `alwaysLoad` (or `ENABLE_TOOL_SEARCH=false`) keeps full descriptions in context at small cost. Anthropic's thresholds for tool search are over 10 tools or 10k tokens.

### Gaps
- No vendor doc publishes a skill-triggering hit rate, or Claude Code's default system-prompt wording about skills.
- Whether the skill listing and the deferred-tool name list arrive in `-p` with `--system-prompt-file` is inferred from the channel design, not stated outright. Verify with `OTEL_LOG_RAW_API_BODIES`, as the earlier report proposes.
- No doc says whether a skill's `paths:` activation fires for Bash commands that touch files, or only for Read, Edit and Write.

## 3. Anthropic Tool Search Tool, `defer_loading`, programmatic tool calling: published numbers

### Takeaway
Anthropic's docs say selection accuracy "degrades once you exceed 30–50 available tools". Its internal MCP eval showed tool search raising Opus 4 from 49% to 74% and Opus 4.5 from 79.5% to 88.1%. The vendor advice is to keep 3–5 tools always loaded and defer the rest.

### Cited Findings
- "Claude's ability to pick the right tool degrades once you exceed 30–50 available tools." Tool search typically cuts definition tokens "by over 85 percent, loading only the 3–5 tools Claude needs". — [Tool search tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-search-tool)
- **Internal MCP evals (Anthropic blog, 2025-11-24).** "Opus 4 improved from 49% to 74%, and Opus 4.5 improved from 79.5% to 88.1%" with tool search enabled. In a five-server example, 58 tools cost about 55K tokens; with tool search the total was about 8.7K. Anthropic saw definitions reach "134K tokens before optimization". — [Advanced tool use](https://www.anthropic.com/engineering/advanced-tool-use)
- **Mechanics.**
  - Variants: `tool_search_tool_regex_20251119` (Python regex, at most 200 characters) and `tool_search_tool_bm25_20251119` (natural language, at most 500 characters).
  - Search covers "tool names, descriptions, argument names, and argument descriptions".
  - It returns `tool_reference` blocks, 5 by default and up to 10,000, which the API expands into full definitions inline.
  - The catalog holds at most 10,000 deferred tools.
  - At least one tool must stay non-deferred.
  - Deferred tools are excluded from the system-prompt prefix, which keeps the cache intact.
  
  — [Tool search tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-search-tool)
- **When to use it.** Use tool search at "10 or more tools", definitions over 10k tokens, or when "Tool selection accuracy drops as you add more tools". Standard calling fits better when "you have fewer than 10 tools, every tool is used in every request". The trade-off is that "The search step adds latency." — [Tool search tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-search-tool); [Advanced tool use](https://www.anthropic.com/engineering/advanced-tool-use)
- **Optimization tips.**
  - "Keep your 3–5 most frequently used tools non-deferred."
  - Use consistent prefixes "so one search matches the whole group".
  - "Use keywords in descriptions that match how users describe tasks."
  - "Add a system prompt section describing available tool categories."
  - "Monitor which tools Claude discovers to refine your descriptions."
  
  — [Tool search tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-search-tool)
- **Custom search.** A client tool can return `tool_reference` blocks, for example from embeddings. — [Tool search tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-search-tool)
- **Programmatic tool calling (2025-11-24).** Claude writes Python that calls tools, and intermediate results never enter context. Tokens fell from 43,588 to 27,297 (−37%). Internal knowledge retrieval went from 25.6% to 28.5%, and GIA benchmarks from 46.5% to 51.2%. Recommended for 3 or more dependent calls or large data. — [Advanced tool use](https://www.anthropic.com/engineering/advanced-tool-use)

### Inferences
- The 49→74 and 79.5→88.1 results compare tool search against loading everything on a large MCP catalog. They do not show that search beats a small, always-loaded set. A harness with a few dozen built-in tools plus a handful of project scripts is under the vendor's "use tool search" threshold for the scripts themselves.
- The vendor's tip to add "a system prompt section describing available tool categories" is the API-level analogue of a core rules file indexing the domain tools. Anthropic presents it as a supplement to good names and descriptions, not a replacement.

### Gaps
- No published accuracy curve by tool count; only the "30–50" statement.
- No numbers for Opus 5 or 5.5 with or without tool search.
- No number for regex versus BM25 retrieval quality.

## 4. OpenAI and Google guidance: tool counts, descriptions, `tool_choice`, deferred loading

### Takeaway
All three vendors converge on the same picture. Each soft-caps the upfront tool count (OpenAI: under 20; Google: about 20–30 before retrieval; Anthropic: 30–50 degradation, 10 or more for search). Each puts the "when to use" signal in the description, and each now ships deferred loading with namespaces. OpenAI alone says outright to use the system prompt to say when, and when not, to use each function. OpenAI and Google publish no accuracy numbers.

### Cited Findings
- **OpenAI, descriptions.** "Explicitly describe the purpose of the function and each parameter (and its format), and what the output represents." Use the system prompt to say when to use each function and when not to. Add examples and edge cases, though examples "may hurt performance for reasoning models". Apply the "intern test". "Combine functions that are always called in sequence." Don't have the model fill arguments the code already knows. — [OpenAI function calling guide](https://developers.openai.com/api/docs/guides/function-calling) (no date on page)
- **OpenAI, count.** "Aim for fewer than 20 functions available at the start of a turn", called "just a soft suggestion". The guide says to evaluate with different counts and use tool search for large or rarely used tools. — [OpenAI function calling guide](https://developers.openai.com/api/docs/guides/function-calling)
- **OpenAI, `tool_choice`.**
  - `auto`, `required` and `none`.
  - A forced named function.
  - `allowed_tools`, which restricts to a subset "without changing the tools list, which helps prompt caching".
  - `parallel_tool_calls: false` for at most one call.
  - "We recommend always enabling strict mode."
  
  — [OpenAI function calling guide](https://developers.openai.com/api/docs/guides/function-calling)
- **OpenAI tool search.** Only `gpt-5.4` and later support it. Set `defer_loading: true` on functions. For a namespace or MCP server, "the model sees only the namespace or server name and description at the beginning". Prefer namespaces over loose deferred functions, because the models "have primarily been trained to search those surfaces". Keep each namespace to "fewer than 10 functions". Changing the loaded set "will break the model's cache from that point forward". Before choosing a default, compare task completion, tokens and latency between eager and deferred loading, since deferred discovery "adds a step and depends on finding the relevant tool". No accuracy figures are given. — [OpenAI tool search guide](https://developers.openai.com/api/docs/guides/tools-tool-search)
- **OpenAI agent design.** As the number of required tools grows, consider splitting tasks across multiple agents; agents can serve as tools for a manager agent. — [A practical guide to building agents (OpenAI, PDF, 2025)](https://cdn.openai.com/business-guides-and-resources/a-practical-guide-to-building-agents.pdf). A third-party summary claims overlapping tools cause errors that descriptions don't fix, and that 15 or more distinct tools can beat fewer than 10 overlapping ones. This could not be confirmed in OpenAI's text — [secondary summary](https://agentic-ai.readthedocs.io/en/latest/DesignPatterns/openai-patterns/)
- **Google Gemini.** Use a unique name and a "Clear explanation of the function's purpose", with parameter examples and `enum` for fixed options. "Once you pass roughly 20 to 30 tools, consider tool retrieval." Mark rare tools `defer_loading: true` with a `tool_search` tool; deferred tools contribute "only their name and description until needed". Modes: `auto`, `any` ("always predict a function call"), `none`, `validated`, plus `allowed_tools`. Tool declarations must be resent every request. — [Gemini function calling docs](https://aistudio.google.com/docs/function-calling) (redirected from ai.google.dev; no date)

### Inferences
- The cross-vendor consensus: selection degrades with count and overlap, the description is the selection signal, and deferral plus search with namespaces is the scaling answer. Only OpenAI explicitly endorses system-prompt "when to use" guidance as a primary lever. Anthropic lists it as an optimization tip for tool search.
- No vendor documents a mechanism by which prose naming a script causes reliable use of that script. Every vendor mechanism makes the capability a first-class tool or a listed skill.

### Gaps
- Neither OpenAI nor Google publishes accuracy against tool count. The "fewer than 20" and "20 to 30" figures are unquantified guidance.

## 5. What vendors say about agents ignoring "read this file first" instructions, and the recommended fixes

### Takeaway
No vendor doc found addresses "the agent didn't read the file it was told to read" by name. The documented answers to its components point one way. Partial and skipped reads of referenced files are an acknowledged behaviour. Prose instructions are non-deterministic, and must-hold rules belong in hooks. The recommended structure is metadata always in context, with a body that loads on trigger and states the exact command to run.

### Cited Findings
- **Partial reads.** Claude "might use commands such as `head -100` to preview content rather than reading entire files", especially for nested references. The fix offered: one level deep, plus a table of contents. — [Skill authoring best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- **Missed references.** "Does Claude fail to follow references to important files? Your links might need to be more explicit or prominent." — [Skill authoring best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- **Rules that must hold.** "Claude skipped a rule that must hold every time: move the rule into a hook … Claude Code runs that hook when its event occurs … whether or not Claude is following the skill." — [Skills docs](https://code.claude.com/docs/en/skills)
- **Improvisation versus a provided script.** "Pre-made scripts … Are more reliable than generated code". "Prefer scripts for deterministic operations: Write `validate_form.py` rather than asking Claude to generate validation code." Use low-freedom wording for fragile operations: "Run exactly this script … Do not modify the command". — [Skill authoring best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- **Guidance placed where the agent will see it.** Hook `additionalContext` lands next to the prompt or the tool result. A PreToolUse deny shows Claude the reason. Tool errors should carry the fix. — [Hooks docs](https://code.claude.com/docs/en/hooks); [Writing effective tools](https://www.anthropic.com/engineering/writing-tools-for-agents)
- **Prefer a search tool over listing.** `search_contacts` over `list_contacts`, because agents handle a targeted search better than a dump. — [Writing effective tools](https://www.anthropic.com/engineering/writing-tools-for-agents)

### Inferences
- For the gold-farm failure, the vendor-endorsed fixes are:
  - (a) make the ranking a first-class capability whose name and description are always in context, either as a skill whose description says "where to farm, gold per hour, farm ranking" and whose body says "Run `python -I tools/farm.py …`", or as an MCP tool with `alwaysLoad`;
  - (b) have the tool's output and errors carry the next-step guidance;
  - (c) for must-hold rules, a hook.
  
  A gate in prose ("read agent/money.md before X") is the mechanism the vendor docs most clearly describe as unreliable.
- A UserPromptSubmit hook that injects tool pointers by keyword would work mechanically, but it is a keyword heuristic. Skill descriptions are matched by the model itself, which is the documented, non-heuristic route.

### Gaps
- No vendor publishes a rate for "told to read file X, did not". No vendor compares skills, MCP tools and prose pointers head to head on tool-selection accuracy. The project's own eval (should-trigger and should-not-trigger cases for the farm request) would be the first measurement.
