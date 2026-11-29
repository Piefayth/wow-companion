# Claude Code features for a modular domain-agent harness on `claude -p`

Scope: what Claude Code itself (CLI v2.1.325, the version installed here, read with `claude --help` on 2026-11-29) offers to build a modular, reliable harness on `claude -p`, and how each behaves headless, with `--resume`, and with a replaced system prompt. Measured against how wow-companion calls it today (`src/agent.rs`, `src/hook.rs`): `--print --resume <id> --system-prompt-file agent/rules.md --system-prompt-snapshot off --append-system-prompt-file <agent-prompt*.md> --effort --dangerously-skip-permissions --tools Task,Bash,PowerShell,Read,Edit,Write,Glob,Grep,WebFetch,WebSearch,SendMessage,ListAgents --output-format stream-json --verbose --json-schema <SCHEMA> --model --max-turns`, plus `--settings` JSON (`autoMemoryEnabled:false`, PreToolUse hooks `background` and `fetch`), env `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=20` and `ENABLE_TOOL_SEARCH=false`, with the repo root as the working directory.

Sources: the official docs at code.claude.com/docs (fetched 2026-11-29) and local `claude --help` / `claude plugin --help` / `claude plugin eval --help` output (marked "[local --help]"). Version numbers quoted are the docs' own minimums. Everything under "Inferences" is my reasoning, not documentation.

## 1. Agent Skills (`.claude/skills/<name>/SKILL.md`)

### Takeaway
Skills give progressive disclosure: only a name and description (at most 1,536 chars) sit in context until the model calls the `Skill` tool, which then loads the body once and keeps it for the session. They work in `-p` and with a custom system prompt, because the listing arrives as a system reminder and not in the system prompt. But wow-companion leaves `Skill` out of `--tools` today, so no skill can fire. Whether the model picks the right skill depends on the description, and Claude Code measures that with a `tool_used: Skill` eval grader.

### Cited Findings
- Locations: managed; personal `~/.claude/skills/<name>/SKILL.md`; project `.claude/skills/<name>/SKILL.md`; nested `<subdir>/.claude/skills/...` ("Sessions started in or below `<subdir>`. A session started above it can load the skill once Claude works on files there"); `--add-dir` directories; plugin `<plugin>/skills/` (namespaced `/plugin:skill`); claude.ai account skills synced to `~/.claude/skills/synced/`. On a name clash, enterprise beats personal and personal beats project. — [Skills docs](https://code.claude.com/docs/en/skills)
- Listing versus body: "skill descriptions are loaded into context so Claude knows what's available, but full skill content only loads when invoked." The combined `description` + `when_to_use` "is truncated at 1,536 characters in the skill listing", so "Put the key use case first". — [Skills docs](https://code.claude.com/docs/en/skills)
- Listing budget: "The budget scales at 1% of the model's context window. When the listing overflows, Claude Code drops descriptions starting with the skills you invoke least". It can be raised with `skillListingBudgetFraction` or `SLASH_COMMAND_TOOL_CHAR_BUDGET`. `skillOverrides` sets a skill to `"on"`, `"name-only"`, `"user-invocable-only"` or `"off"`. The per-entry cap is set by `skillListingMaxDescChars`. — [Skills docs, troubleshooting](https://code.claude.com/docs/en/skills)
- Frontmatter fields: `name`, `description`, `when_to_use`, `argument-hint`, `arguments`, `disable-model-invocation` (removes the description from context; the model cannot invoke the skill), `user-invocable: false` (only the model can invoke it), `allowed-tools`, `disallowed-tools`, `model`, `effort`, `context: fork` plus `agent` (runs the skill in a forked subagent), `background`, `hooks`, `paths` (globs that activate the skill), `shell`. Unknown fields are ignored silently. If the YAML is malformed, the skill loads with no metadata, so the model cannot match on its description. — [Skills docs](https://code.claude.com/docs/en/skills)
- Body lifecycle: the body is sent once as a message that "stays there across later turns". It is not re-read from disk. Re-invoking it adds an "already loaded" note. After auto-compaction, each skill's latest invocation is re-attached, "keeping the first 5,000 tokens of each", with "a combined budget of 25,000 tokens". The advice is to "put the most important instructions near the top of `SKILL.md`". — [Skills docs](https://code.claude.com/docs/en/skills)
- Supporting files: "Keep `SKILL.md` under 500 lines. Move detailed reference material to separate files", linked relatively and read on demand. Scripts are "executed, not loaded". `${CLAUDE_SKILL_DIR}` resolves to the skill folder. `` !`cmd` `` runs before the model sees the body and injects the output, and a failing command aborts the invocation. — [Skills docs](https://code.claude.com/docs/en/skills)
- Tool name and permissions: the tool is `Skill`. Permission rules take the forms `Skill(name)` and `Skill(prefix *)`. Adding `Skill` to deny rules disables all skills. `--disable-slash-commands` "Disable all skills and commands for this session". — [Skills docs](https://code.claude.com/docs/en/skills); [CLI reference](https://code.claude.com/docs/en/cli-reference.md)
- Headless: with `-p`, "Claude Code loads only the first skill" named as `/skill` at the start of the prompt, with the rest of the line as its arguments. User-invoked skills work as `/skill-name` in the prompt string. Forked skills wait for their result in non-interactive mode. Skills from MCP servers are not supported in `-p`. — [Skills docs](https://code.claude.com/docs/en/skills); [Headless docs](https://code.claude.com/docs/en/headless)
- The skill list is a system reminder, not part of the system prompt ("Available skills: the names and descriptions of the skills Claude can call"). It can be turned off with `CLAUDE_CODE_DISABLE_ATTACHMENTS=1`, which also turns off task nudges and file-changed notes. — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- `--bare` skips the skill listing reminder, so "it doesn't get the list of available skills". — [Headless docs](https://code.claude.com/docs/en/headless)
- Reliability guidance: when a skill is not triggering, "Check the description includes keywords users would naturally say". To measure the trigger rate, write "an eval case with a `tool_used: Skill` grader and run it with `claude plugin eval` after each description change". When the model skips a rule that must hold every time, "move the rule into a hook ... whether or not Claude is following the skill". — [Skills docs, troubleshooting](https://code.claude.com/docs/en/skills)
- The skill-creator plugin "generates should-trigger and should-not-trigger prompts, measures the hit rate, and proposes description edits", and it runs blind A/B comparisons between skill versions. — [Skills docs](https://code.claude.com/docs/en/skills)
- `claude plugin validate .claude/skills` finds `SKILL.md` frontmatter that does not parse (v2.1.233+). — [Skills docs](https://code.claude.com/docs/en/skills)

### Inferences
- `agent.rs` gives this reason for dropping `Skill`: "the skills are office documents, browsers and the like". Those are the user's claude.ai-synced personal skills in `~/.claude/skills/synced/`, which load for every project. To use project skills for gameplay domains (bars, wheels, auction house, macros) without the office skills, add `Skill` to `--tools` and set the synced ones to `"off"` through `skillOverrides` in the agent's `--settings` JSON. I have not verified that `skillOverrides` is honoured from `--settings`; it is documented as a settings key.
- Skills fit a monolithic `agent/rules.md` well. The always-on core stays in the system prompt, and each domain moves into a skill whose description starts with the player's likely words. The body loads only when needed, and a skill re-attaches after compaction (first 5k tokens of each).
- `paths:` on a skill (activation by the files touched) suits code-modifying work, such as a skill that activates when the agent opens `addon/**`. It does not suit voice requests that touch no files.
- A skill is not enforcement. Rules that must always hold (one button per answer, no Blizzard frame writes) belong in hooks or in the Rust validation the harness already does.

### Gaps
- No primary source on how reliably the model invokes the right skill among N. The docs supply only the eval mechanism, no published hit rates.
- Unverified whether `skillOverrides` and `skillListingBudgetFraction` take effect when passed through `--settings` in `-p`.
- Unverified whether `--setting-sources` without `project` also drops `.claude/skills/` discovery. The docs say only that it drops project rules.

## 2. CLAUDE.md and memory loading in `-p`

### Takeaway
Without `--bare`, `claude -p` loads every CLAUDE.md that an interactive session would: the user one, the project one, and each ancestor. The content arrives as a user-message system reminder, so it still loads when the system prompt is replaced. wow-companion therefore pays for the 45 KB developer CLAUDE.md and the global `~/.claude/CLAUDE.md` on every gameplay request today. The cleanest ways to drop them for gameplay only are `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` in the agent's environment or `claudeMdExcludes` in its `--settings`. `--bare` is not an option, because it disables `--settings` hooks and OAuth.

### Cited Findings
- "Claude Code loads `CLAUDE.md` and `CLAUDE.local.md` from your current working directory and every directory above it ... Claude also discovers `CLAUDE.md` and `CLAUDE.local.md` files in subdirectories ... Claude Code loads each one once Claude reads, writes, or edits another file in that subdirectory." Reading with `cat`/`head` on a single file counts. — [Memory docs](https://code.claude.com/docs/en/memory)
- "CLAUDE.md content is delivered as a user message after the system prompt, not as part of the system prompt itself." — [Memory docs](https://code.claude.com/docs/en/memory)
- System reminders "most reach Claude whether you use the `claude_code` preset or pass your own string as `systemPrompt`", and project instructions are listed first among them. "Claude Code introduces your CLAUDE.md files with a line telling Claude that the instructions override default behavior." — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- With a custom system prompt, "add a sentence to it that says what a system reminder is ... Without it, nothing in your prompt tells Claude that reminders such as CLAUDE.md content and hook output come from the application rather than the user." — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- Off switches: "Every CLAUDE.md file: Set `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`". Leaving `user` or `project` out of setting sources drops that source's CLAUDE.md. — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md). `--setting-sources <sources>`: "Comma-separated list of setting sources to load (user, project, local)" [local --help]. "Project rules are skipped if you exclude `project` from `--setting-sources`" (fixed in v2.1.211; on-demand rules loaded anyway before then). — [Memory docs](https://code.claude.com/docs/en/memory)
- `claudeMdExcludes`: "lets you skip specific files by path or glob pattern ... Patterns are matched against absolute file paths ... You can configure `claudeMdExcludes` at any settings layer ... Arrays merge across layers." A managed CLAUDE.md cannot be excluded. — [Memory docs](https://code.claude.com/docs/en/memory)
- `--bare` "skip[s] hooks (those defined in settings and by installed plugins ...), LSP, plugin sync, attribution, auto-memory ... and CLAUDE.md auto-discovery ... Anthropic auth is strictly ANTHROPIC_API_KEY or apiKeyHelper via --settings (OAuth and keychain are never read)" [local --help]. "Hooks still don't run in bare mode when you pass them with `--settings`". The docs say bare "will become the default for `-p` in a future release". — [Headless docs](https://code.claude.com/docs/en/headless)
- `@path` imports: relative to the importing file, "maximum depth of four hops"; "Imports ... don't reduce its context cost, because imported files load together with the CLAUDE.md that imports them." Paths inside backticks are not imported. — [Memory docs](https://code.claude.com/docs/en/memory)
- `.claude/rules/*.md`: discovered recursively. Rules without `paths` load at launch "with the same priority as `.claude/CLAUDE.md`". A rule with `paths:` frontmatter "loads when Claude uses the Read, Write, or Edit tool on a matching file", and Bash reads count. "`paths` is the only field Claude Code reads from a rule." User-level rules live in `~/.claude/rules/`. — [Memory docs](https://code.claude.com/docs/en/memory)
- Size guidance: "target under 200 lines per CLAUDE.md file. Longer files consume more context and reduce adherence. Move instructions that matter for only part of the codebase into path-scoped rules". A file over 4 MiB is skipped. — [Memory docs](https://code.claude.com/docs/en/memory)
- Compaction: "Project-root CLAUDE.md survives compaction: after `/compact`, Claude re-reads it from disk and re-injects it ... Nested CLAUDE.md files in subdirectories and rules with `paths:` frontmatter load again on demand." — [Memory docs](https://code.claude.com/docs/en/memory)
- The `InstructionsLoaded` hook event fires when "A CLAUDE.md or `.claude/rules/*.md` file loads into context". — [Hooks docs](https://code.claude.com/docs/en/hooks)
- Auto memory: the first 200 lines or 25 KB of `MEMORY.md` load. It is off through `autoMemoryEnabled:false` (which wow-companion sets) or `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`. — [Memory docs](https://code.claude.com/docs/en/memory)
- `/doctor prompt-audit` (v2.1.283+) audits CLAUDE.md, rules, skills, subagents and output styles for conflicts. — [Memory docs](https://code.claude.com/docs/en/memory)
- To see exactly what the model received, set `OTEL_LOG_RAW_API_BODIES=file:<dir>`, which writes each request body to disk; "The SDK message stream doesn't include system reminders". — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)

### Inferences
- The structure that lets the developer CLAUDE.md into gameplay is the shared working directory, combined with CLAUDE.md riding as a reminder that `--system-prompt-file` does not touch. The narrowest fix is one env var on the agent's `Command`: `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`. It drops every CLAUDE.md, the user's global one included, while the repo stays the working directory and the developer's sessions are unaffected. `claudeMdExcludes` in the `--settings` JSON with the absolute paths of `S:/github/wow-companion/CLAUDE.md` and `~/.claude/CLAUDE.md` does the same per file. I infer the `--settings` layer counts as "any settings layer"; this needs one measurement, which an `InstructionsLoaded` hook or `OTEL_LOG_RAW_API_BODIES` provides.
- `--setting-sources local` (or an empty value) would also drop user and project CLAUDE.md, but it drops `.claude/settings.json` and possibly project skills and agents with them, so it is blunter.
- If gameplay agents still need parts of the developer knowledge when they edit addon code, the developer CLAUDE.md can be split into nested `addon/CLAUDE.md` and `src/CLAUDE.md` files, or into `.claude/rules/` files with `paths:`. Those load only when the agent touches files there. With `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` set they would not load at all, so the two approaches are alternatives, not a combination. The project's "no dev CLAUDE.md in gameplay" goal is met by the env var alone.
- Measure the saving with the stream's first `assistant` usage before and after. The repo's own method (agent.rs measured 48.7k against 37.9k tokens for the tools) applies directly.

### Gaps
- No doc states the exact token cost of the reminder wrapper.
- Unverified: does `CLAUDE_CODE_DISABLE_CLAUDE_MDS` also stop on-demand nested CLAUDE.md and path-scoped rules? The SDK page says "Every CLAUDE.md file". Rules are not mentioned.

## 3. Subagents (`.claude/agents/*.md`, `--agents`, the Agent/Task tool)

### Takeaway
Subagents give domain delegation a context of its own, with its own prompt, tool list, model, effort, turn cap and optional preloaded skills. Since v2.1.281 they can be supplied per run in `-p` from a JSON file (`--agents <file>`). By default they inherit the CLAUDE.md hierarchy unless `omitClaudeMd: true` is set, and their tool rows are named after the agent.

### Cited Findings
- "The Task tool was renamed to Agent in version 2.1.63 ... Existing `Task(...)` references ... still work as aliases." — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- Priority: managed > `--agents` > `.claude/agents/` > `~/.claude/agents/` > plugin `agents/`. — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- Frontmatter fields include `name`, `description`, `tools`, `disallowedTools`, `model`, `permissionMode`, `maxTurns`, `autoCompactWindow` (v2.1.296+), `skills` ("full skill content is injected" at startup), `mcpServers`, `hooks`, `memory` (user/project/local), `background`, `omitClaudeMd` ("start this subagent without the user, project, and local CLAUDE.md files"), `effort`, `isolation: worktree`, and `initialPrompt`. — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- Isolation: "Subagents receive this system prompt plus basic environment details like the working directory, not the Claude Code system prompt." A non-fork subagent's context includes "every level of the CLAUDE.md hierarchy the main conversation loads". "It doesn't see your conversation history, the skills you've already invoked, or the files Claude has already read." Output style and auto memory are not inherited. — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- Nesting: "a subagent can spawn subagents of its own, up to three layers below the main conversation", controlled by `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH`. — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- Delegation is automatic, by `description`; "include phrases like 'use proactively'". A warning appears when combined descriptions exceed 15,000 tokens. — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- "With nothing configured, a subagent Claude spawns from the main conversation starts in the background". Background subagents get a smaller tool set, and their results arrive "as a completion notification in a later turn". — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- In `-p`, after the turn "a `claude -p` run can stay open to wait for background work that Claude started", which includes "Background subagents and workflows: the run stays open until each one finishes or the 10-minute cap ends the wait" (`CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS`). — [Headless docs](https://code.claude.com/docs/en/headless)
- `--append-subagent-system-prompt-file` appends text to subagent system prompts in `-p` only (v2.1.261+). `--forward-subagent-text` streams subagent text with `parent_tool_use_id`. — [CLI reference](https://code.claude.com/docs/en/cli-reference.md)
- Resuming a subagent goes through `SendMessage` to its ID. Transcripts are stored under `~/.claude/projects/{project}/{sessionId}/subagents/`. — [Subagents docs](https://code.claude.com/docs/en/sub-agents)

### Inferences
- hook.rs refuses `run_in_background` because "a background helper ... dies with it". The current headless docs say a `-p` run waits up to 10 minutes for background subagents and commands, and that a background command's outcome gets "one more turn". The premise may therefore be stale for this CLI version and should be re-measured. The rule may still be right, because waiting after the answer delays the result event the companion reads, or a result can come before the waiting turn.
- Domain subagents (for example `market`, `bars`, `addon-coder`) defined in one `--agents` JSON file, with `omitClaudeMd: true` and a narrow `tools` list, would give delegated work a small, clean context. A subagent's prompt replaces the CC prompt, so each must carry its own rules. A shared part can go in through `--append-subagent-system-prompt-file`.
- Subagents add latency, because they start a new context. For voice-turn speed, skills (same context, loaded on demand) are likely cheaper than subagents for most domains. That is unmeasured.

### Gaps
- Unverified whether a subagent's turn and tool calls count against the parent's `--max-turns`.

## 4. Hooks (enforcement and context injection)

### Takeaway
Hooks are the documented place for rules that must always hold. PreToolUse can deny a call or rewrite its input. Stop can refuse the end of a turn and force the model to continue. UserPromptSubmit and SessionStart can inject context per request. PreCompact can steer the compaction summary. They run in `-p` from `--settings` (as wow-companion uses them), but not under `--bare`.

### Cited Findings
- There are 34 events, among them `SessionStart` (matchers `startup`, `resume`, `clear`, `compact`, `fork`), `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `PostToolUseFailure`, `PostToolBatch`, `SubagentStart`/`SubagentStop`, `Stop`, `StopFailure`, `InstructionsLoaded`, `PreCompact`/`PostCompact`, `PreModelSwitch`, `SessionEnd`, and `PreSkillShellCommand`. — [Hooks docs](https://code.claude.com/docs/en/hooks)
- PreToolUse input adds `tool_name`, `tool_input` and `tool_use_id`. A call is blocked by exit 2 with the reason on stderr, or by JSON `hookSpecificOutput.permissionDecision: "deny"` with `permissionDecisionReason`. `updatedInput` rewrites the input. "`continue: false` does not block a `PreToolUse` call." — [Hooks docs](https://code.claude.com/docs/en/hooks)
- PostToolUse cannot block, because the tool has already run. Exit 2 shows stderr to Claude, and `additionalContext` injects text. — [Hooks docs](https://code.claude.com/docs/en/hooks)
- UserPromptSubmit: exit 2 blocks the prompt. On exit 0, "plain stdout is added as context". `additionalContext` is "placed alongside the prompt". — [Hooks docs](https://code.claude.com/docs/en/hooks)
- Stop/SubagentStop: "exit 2 prevents Claude or the subagent from stopping and continues the conversation. JSON `decision: "block"` with a `reason` does the same." `continue: false` ends the turn and takes precedence. — [Hooks docs](https://code.claude.com/docs/en/hooks)
- PreCompact: "exit 2 blocks compaction. Plain stdout on exit 0 becomes instructions for the compaction summary." — [Hooks docs](https://code.claude.com/docs/en/hooks)
- `additionalContext` "inserts text as a system reminder at the point the hook fires", capped at 10,000 characters per field. — [Hooks docs](https://code.claude.com/docs/en/hooks)
- Hook types are `command`, `http`, `mcp_tool`, `prompt` (a single-turn model verdict, default 30 s) and `agent` (a subagent with Read/Grep/Glob before it decides; experimental, default 60 s). — [Hooks docs](https://code.claude.com/docs/en/hooks)
- `--include-hook-events` puts hook lifecycle events in the stream-json output [local --help].
- The recommended way to change instructions mid-session without touching the recorded prompt is to return `additionalContext` from a `UserPromptSubmit` or `PostToolUse` hook. — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- A skill's frontmatter `hooks` register when the skill is invoked; a subagent's `hooks` are scoped to that subagent. — [Skills docs](https://code.claude.com/docs/en/skills); [Subagents docs](https://code.claude.com/docs/en/sub-agents)

### Inferences
- With `--json-schema`, the answer arrives as a `StructuredOutput` tool call (agent.rs filters on that name in the stream). A PreToolUse hook with matcher `StructuredOutput` could check the answer's meaning before the turn ends: one button only, Lua that passes `tools/luacheck.py` and `luarules.py`, known bar slots. On a failure it denies with the reason, and the model fixes the answer in the same turn instead of the Rust side failing the request afterwards. This is the largest reliability lever on the list. It is inference: I found no doc confirming that `StructuredOutput` goes through PreToolUse like other tools. A Stop hook with `decision: "block"` is the documented fallback for "check before answering".
- A UserPromptSubmit hook could replace parts of the per-request message assembly in agent.rs, for example the `<character>` note. Doing it in Rust before the call is equivalent and simpler. A hook pays off only when the injection has to react to the session itself (its `transcript_path`, or the source on resume).
- A PreCompact hook can write the domain's compaction instructions (keep the current bars and recent steps, drop old exports) without the `/compact <instructions>` text in the message.

### Gaps
- The hooks page is about 300 KB and I read only the first third. The exact `stop_hook_active` semantics and PermissionRequest fields were not confirmed.

## 5. System prompt flags, output styles, plugins, MCP

### Takeaway
`--system-prompt-file` replaces the Claude Code prompt, but tool descriptions, CLAUDE.md, skill and subagent listings, and hook output still arrive. By default the prompt is recorded per conversation. wow-companion's `--system-prompt-snapshot off` makes each request read the files fresh, at a cache cost only when the text changes. A `__SYSTEM_PROMPT_DYNAMIC_BOUNDARY__` line splits a prompt file into two cache blocks. Plugins bundle skills, agents, hooks and MCP servers for one run through `--plugin-dir`.

### Cited Findings
- `--system-prompt`/`--system-prompt-file` replace the prompt, and the append forms add to it. They combine ("To replace the default prompt and still append your own text, pass `--append-system-prompt` or `--append-system-prompt-file` together with `--system-prompt`"). Since v2.1.283 the inline and file forms of one flag can be passed together. — [CLI reference](https://code.claude.com/docs/en/cli-reference.md)
- Resumed conversations: "Claude Code builds the system prompt once, on a conversation's first request ... and records it in the session. Until the conversation is compacted, every later request uses that recorded prompt, including after ... `--resume` ... pass `--system-prompt-snapshot off`" to rebuild it on every request. — [CLI reference](https://code.claude.com/docs/en/cli-reference.md); [local --help]
- With recording off and different text on resume, "that request can't reuse the session's prompt cache", and "Where the API enforces preserved thinking, Claude also loses its thinking from earlier turns". The docs say "Keep recording on in production". — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- A line containing only `__SYSTEM_PROMPT_DYNAMIC_BOUNDARY__` in a `--system-prompt-file` splits the prompt into a static and a per-request block, each with its own cache breakpoint (v2.1.275+, direct API only). — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- Replacing the system prompt also drops the git status snapshot. `includeGitInstructions:false` removes the commit and PR instructions that sit in the Bash tool description even under a custom prompt. — [Headless docs](https://code.claude.com/docs/en/headless); [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- Output styles: markdown files in `.claude/output-styles/` or `~/.claude/output-styles/` that replace the coding instructions (`keep-coding-instructions: true` keeps them), set through `outputStyle`. In `-p`, `/output-style <style>` is available from v2.1.269. — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md); [Headless docs](https://code.claude.com/docs/en/headless)
- Plugins: `--plugin-dir <path>` "Load a plugin from a directory or .zip for this session only" (repeatable); `claude plugin details <name>` shows "a plugin's component inventory and projected token cost"; `claude plugin init` scaffolds a skills-dir plugin [local --help]. `system/init` in stream-json lists `plugins` and `plugin_errors`. — [Headless docs](https://code.claude.com/docs/en/headless)
- MCP: `--mcp-config` plus `--strict-mcp-config`. In `-p` the first turn waits for pending servers "up to the `MCP_TIMEOUT` startup timeout, 30 seconds by default". Invalid entries are skipped silently and reported in `mcp_server_errors`. `--tools` "doesn't affect MCP tools". — [Headless docs](https://code.claude.com/docs/en/headless); [CLI reference](https://code.claude.com/docs/en/cli-reference.md)

### Inferences
- wow-companion's `--system-prompt-snapshot off` is right while rules.md changes often. The appended file holds the profile and the character path, which are stable, so the cache holds between edits. The boundary line could keep rules.md cached while the profile changes.
- Output styles do nothing beyond a custom system prompt for this harness.
- Packaging the gameplay agent as a local plugin (skills, `agents/`, `hooks/hooks.json`) loaded with `--plugin-dir` would make it one versioned unit and give access to `claude plugin eval`, `details` (token cost) and `validate`. That packaging is the main reason to use plugins here.
- MCP servers suit domain data that a script already serves (`tools/gamedata.py`, `tools/market.py`), but each tool definition costs tokens on every call, and a Bash call to the script costs nothing until it is used. That matches the project's own measured trade on tools.

### Gaps
- None critical.

## 6. Compaction, forking, memory

### Takeaway
Compaction now has a CLI flag (`--autocompact <auto|tokens>`) beside the env var wow-companion uses. A PreCompact hook can supply summary instructions. `--fork-session` branches a resumed conversation without touching the original, which is the basis for replaying real conversations as experiments.

### Cited Findings
- `--autocompact <auto|tokens>`: "Auto-compact window size (auto, or 100k–1M tokens)" [local --help]. Subagents take `autoCompactWindow`, minimum 100000. — [Subagents docs](https://code.claude.com/docs/en/sub-agents)
- What survives compaction: the project-root CLAUDE.md is re-read and re-injected; nested CLAUDE.md and path rules reload on demand; skills are re-attached up to 5k tokens each and 25k in total; a recorded system prompt is rebuilt after compaction. — [Memory docs](https://code.claude.com/docs/en/memory); [Skills docs](https://code.claude.com/docs/en/skills); [CLI reference](https://code.claude.com/docs/en/cli-reference.md)
- `--fork-session`: "When resuming, create a new session ID instead of reusing the original". SessionStart fires with `source: "fork"`. `--resume` also accepts "the absolute path to a session's `.jsonl` transcript file". `--no-session-persistence` keeps a `-p` session off disk. — [CLI reference](https://code.claude.com/docs/en/cli-reference.md); [Hooks docs](https://code.claude.com/docs/en/hooks); [Headless docs](https://code.claude.com/docs/en/headless)
- Subagent `memory: project|user|local` gives an agent its own `MEMORY.md` (first 200 lines or 25 KB loaded), but "If auto memory is turned off, the `memory` field has no effect". — [Subagents docs](https://code.claude.com/docs/en/sub-agents)

### Inferences
- `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=20` and `--autocompact 200k` are now two ways to set one thing. Per rule 2 of the user's CLAUDE.md, keep only one. The flag is documented and the env var is not, as far as I found.
- `--resume <thread> --fork-session --no-session-persistence` lets the harness replay a request against the player's real conversation state without changing it. That is the right primitive for A/B testing a rules or skill change on real history.

### Gaps
- I did not fetch the context-window page for the full "what survives compaction" table.

## 7. Evals: `claude plugin eval`, skill-creator, `/skill-doctor`

### Takeaway
`claude plugin eval` is a real eval runner. It runs N runs per case, uses free regex, `tool_used`, `tool_order` and `file_exists` graders plus judge graders, compares against a no-plugin baseline, and gates CI with `--threshold`. But it runs each case in a sealed session with no CLAUDE.md, no project `.claude/`, an empty workspace, and only `append_system_prompt` on top of the default prompt. It cannot reproduce wow-companion's replaced system prompt, `--json-schema`, or repo-root working directory. It suits measuring skill triggering, but not end-to-end harness behaviour. For that, a replay harness of the project's own (which it already ran on 22 past requests) remains the right tool.

### Cited Findings
- Command and options [local --help]: `--runs` (default `case.runs ?? 3`), `--ablation none|with-without`, `--judge-model` (default haiku), `--threshold` (default 1.0; exit 1 below it), `--concurrency 1-8`, `--max-cost-usd`, `--mocks record|off`, `--scaffold`, `--allow-tools`, `--disallow-tools`, `--json`, `--report`, `--case`, `--tag`, `--trust-plugin`, and `init` (an interview that writes cases).
- Case format: `evals/<case>/prompt.md` (frontmatter `max_turns` (default 10, up to 200), `timeout_seconds` (300, up to 3600), `model`, `runs`, `allowed_tools`, `disallowed_tools`, `append_system_prompt`, `env` limited to `EVAL_*`) and/or `case.yaml` (`schema_version: "1.1"`, `context.scaffold_script`, `context.history_file` to resume a `.jsonl` transcript, `context.add_dirs`), plus `graders/<name>.md`. — [Plugin evals docs](https://code.claude.com/docs/en/plugin-evals.md)
- Grader types: `regex`, `tool_used` (`tool`, `input_match`, `min`, `max`), `tool_order`, `file_exists`, `llm` (two of three judge votes), and `baseline` (a judge compares the run to a reference transcript). "There are no custom-code graders." — [Plugin evals docs](https://code.claude.com/docs/en/plugin-evals.md)
- Isolation: "Nothing personal or project-level loads. Your user settings, hooks, `CLAUDE.md` files, MCP servers, other installed plugins, memory, and skills are absent ... Each run starts in an empty working directory". "The case definitions are hidden from the agent." — [Plugin evals docs](https://code.claude.com/docs/en/plugin-evals.md)
- Targets: a plugin directory with a manifest, or a skills-directory plugin (`name@skills-dir`). Graders such as `tool_used: Skill` are excluded from Δ and reported as "plugin-fired" indicators. — [Plugin evals docs](https://code.claude.com/docs/en/plugin-evals.md)
- "The most common first finding is a `Δ` near zero with the case's `tool_used: Skill` grader failing, which means Claude isn't choosing your skill on natural phrasing." — [Plugin evals docs](https://code.claude.com/docs/en/plugin-evals.md)
- skill-creator (`/plugin install skill-creator@claude-plugins-official`): `evals/evals.json`, a subagent per case, `grading.json`, `benchmark.json` (with-skill against without-skill pass rate, time and tokens), blind A/B between versions, and description tuning. Its format is not interchangeable with plugin eval. — [Skills docs](https://code.claude.com/docs/en/skills)
- `/skill-doctor` finds unused skills, and `/doctor` estimates the skill listing's context cost. — [Skills docs](https://code.claude.com/docs/en/skills)
- `--restricted` is described as "Restricted mode for evaluation harnesses". — [CLI reference](https://code.claude.com/docs/en/cli-reference.md)

### Inferences
- The free graders (`tool_used` with `input_match`, `regex` over the reply) fit wow-companion's checks well, for example "the macro step names `/click WCWheel_`" or "never called WebFetch". The sealed sandbox and the missing `--json-schema` and custom-prompt support mean the real harness cannot run inside it. The one documented hole for real context is `context.history_file` (a resumed transcript), plus `append_system_prompt`.
- Recommended split: use `claude plugin eval` on the skills folder, packaged as a skills-dir plugin, to tune descriptions. Grow the existing replay harness into the regression suite for the real harness: real `claude -p` with the production flags, `--resume <recorded> --fork-session --no-session-persistence`, a set of recorded requests, and graders in code over the stream-json (tool names and inputs, the parsed `structured_output`).

### Gaps
- I found no documentation of `/skill-doctor` output beyond "find unused skills".

## 8. Agent SDK (Python/TS) instead of shelling out

### Takeaway
The Agent SDK runs the same engine. The Python SDK passes options to "the CLI subprocess". It adds in-process hook callbacks, a `canUseTool` permission callback, typed message objects, `interrupt()`, and a prompt split by array. Its defaults differ from `claude -p`: a minimal system prompt unless the `claude_code` preset is set. For a Rust harness that already reads the stream-json, it adds a language sidecar and little capability the CLI lacks.

### Cited Findings
- "when you don't set `systemPrompt` ... the SDK uses a minimal prompt that covers tool calling but omits the rest of the `claude_code` preset's content ... This differs from `claude -p`". — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- CLAUDE.md loading in the SDK "is controlled by setting sources, not by the `claude_code` preset"; it is "not loaded if you pass an empty `settingSources` array". — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- "The Python SDK passes a string prompt as one command-line argument to the CLI subprocess", meaning the SDK drives the CLI. — [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- The SDK offers hook callbacks, permission callbacks (`canUseTool`), and `interrupt()`. "Agent SDK hook callbacks don't run" under bare mode. — [Headless docs](https://code.claude.com/docs/en/headless); [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)
- `system/init` reports a `capabilities` array for feature detection. A `system/api_retry` event reports retries. — [Headless docs](https://code.claude.com/docs/en/headless)

### Inferences
- What the SDK would really add here is hooks as in-process functions (no exe-per-hook spawn) and in-process custom tools. wow-companion already gets hooks by pointing `--settings` at its own exe, and the stream-json is the same message protocol. Moving to the SDK means a Python or Node sidecar beside the Rust companion and offers no feature that changes behaviour. Not recommended, unless per-hook process startup proves to be measurable latency.

### Gaps
- I did not fetch the Agent SDK overview, hooks or custom-tools pages. In-process MCP tools ("SDK MCP servers") are from my prior knowledge and not cited here.

## Summary: what applies to wow-companion's harness (inference)
1. Keep the developer CLAUDE.md and the global CLAUDE.md out of gameplay requests with `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` on the agent's `Command`, or with `claudeMdExcludes` in its `--settings`. Verify with `InstructionsLoaded` or `OTEL_LOG_RAW_API_BODIES`. Do not use `--bare`: it drops the `--settings` hooks and the subscription login.
2. Add one line to rules.md saying that system reminders come from the application. The docs advise this for any custom system prompt.
3. Split rules.md into an always-on core plus project skills per domain. Add `Skill` to `--tools`, set the synced office skills `"off"` in `skillOverrides`, and put the trigger words first in each description.
4. Move "must always hold" checks into hooks. The strongest candidate is a PreToolUse hook on `StructuredOutput`, which needs verification, or a Stop hook, which is documented, so a bad answer is repaired inside the turn.
5. Keep one compaction control (`--autocompact`, which is documented) and add a PreCompact hook for the domain's summary instructions.
6. Re-measure the "background dies with the turn" premise in hook.rs against the current headless docs, which describe a 10-minute wait for background work.
7. Build the evals as a replay harness (`--resume ... --fork-session --no-session-persistence` with graders in code over stream-json). Use `claude plugin eval` only to tune skill triggering.
