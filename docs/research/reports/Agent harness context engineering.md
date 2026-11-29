# Shrink the rules, enforce the rest in code

The in-game agents ignore rules mostly because of where the rules live, not how they are worded. Every request carries about **27k tokens of instruction text from four sources that disagree with each other**: `agent/rules.md` (46 KB, 538 lines, no headings), the developers' `CLAUDE.md` (45 KB), the user's global `CLAUDE.md`, and the player profile (13 KB). At least **three live contradictions** run through them, along with stale references and the same ban stated two or three times. The project's own record shows that rules which existed only as prose kept failing (mail not counted, recipe sources guessed, plan order not routed), and the failures stopped only once they became tools, hooks or gates. The evidence from vendors, research and this repo points the same way. Build a small eval set from those real failures first, as the baseline. Then take both `CLAUDE.md` files out of agent runs with one environment variable. Cut `rules.md` to a sectioned core of about 200 lines. Move domain material into skills that load on demand, packaged as a plugin only the agent loads. Move every rule that must hold every time into the code it describes, or into an answer-checking hook that sends a bad answer back inside the same turn. Skills are worth re-enabling, but only with the office skills switched off, and two behaviours have to be measured first. Messages from the developers' session should arrive labelled "Dev", from one sender field that also fixes a second mislabelled source.

Evidence labels used throughout: **[vendor]** is a model or tool vendor's docs, **[research]** is a paper or benchmark, **[practitioner]** is a team's write-up, **[measured here]** is a measurement in this repo or on this machine, and **[inference]** is my reasoning from those.

## Every request carries two rulebooks that disagree

`src/agent.rs` passes `agent/rules.md` as the whole system prompt and appends the profile plus a pointer to the character file. It runs `claude -p` with the repo root as the working directory ([src/agent.rs:315-330](../../../src/agent.rs)). Claude Code then loads every `CLAUDE.md` an interactive session would, the user's global one included. **It delivers them as a user message after the system prompt, so replacing the system prompt does not remove them**, and it introduces them with a line saying they override default behaviour [vendor] ([Memory docs](https://code.claude.com/docs/en/memory); [Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)). The sizes are measured here by byte count, with tokens estimated at four characters each: rules.md about 11.5k tokens, the developers' CLAUDE.md about 11.3k, the appended profile about 3.4k, and the global file about 0.5k. That fixed text sits on top of tool definitions and scaffolding; the whole prefix was **measured at 37.9k tokens on 2026-11-13** [measured here] ([src/agent.rs:48-56](../../../src/agent.rs)), and both files have grown since. Quick (Sonnet, low effort, 12 turns) carries the same 27k, although `agent/quick.md` forbids the research, builds and modules most of it describes.

The audit found real conflicts, not just redundancy [measured here]:

- **Relaunching the game.** rules.md says to start a hidden job that launches the game through Battle.net (rules.md:526-530). The profile says never to launch it for them (2026-11-27, profile.md:17-19).
- **`look` and its Reload button.** rules.md tells every conversation not to add a reload step when looking (rules.md:469-475). The profile says only Main's look offers a button, so every other conversation must end with a `reload` step (profile.md:76-79).
- **Where new callables go.** rules.md says to add them "to this list" (rules.md:363-365), and also "never this list" (rules.md:163-167).
- **Presenting options.** The global file's rule 9 says never to present a limited set of options and demand a choice. The profile says to draw "six or more" real options and let the player pick.

Each of these addresses a different scope, and nothing tells the agent which scope it is in. The global file also aims "REMOVING code is the top priority" at an agent that is whispering a guildmate. Vendor guidance is blunt about the result: when two instructions contradict each other, "Claude may pick one arbitrarily" [vendor] ([Memory docs](https://code.claude.com/docs/en/memory)), and OpenAI reports its model spending reasoning tokens trying to reconcile them [vendor] ([GPT-5 prompting guide](https://developers.openai.com/cookbook/examples/gpt-5/gpt-5_prompting_guide)).

There is staleness too [measured here]. rules.md points to a `== player profile ==` section that no longer exists (rules.md:358). It describes a "Tools tab" that is gone; the window's tabs are Chat, Settings and Status plus the addons' own. The profile still names `src/agent.rs` as where the rules live. The docs index omits `docs/api-surface.md`, which CLAUDE.md calls the place to look before calling anything. And there is triplication: "never act for the player" appears twice in a row in rules.md and again in the profile and in CLAUDE.md. Thirteen other rules are stated in two or three always-loaded files.

**The architecture that permitted this** [inference]: one always-loaded prose file per audience, edited after each incident, with nothing tying a rule to the code it describes. When the code moved, the rule went stale without anyone noticing. rules.md even contains the instruction that makes it grow ("add it to this list"). CLAUDE.md still says it is "kept short because the in-game agent reads it on every request" ([CLAUDE.md:5-7](../../../CLAUDE.md)). It is the same size as rules.md.

The repo's own history already shows what works. At least five failure classes came back after a prose rule existed [measured here]:

- materials in the mail missed (2026-11-19, then again 2026-11-28);
- recipe sources guessed (2026-11-24, 2026-11-25);
- plan order guessed, then plan.py's printed list used as the order;
- the bags layout suggestion repeated ("you always suggest this");
- things changed without being asked.

`agent/profession-plans.md` says it outright: "The notes below did not stop the same mistakes coming back: each was a check nobody ran." Commit 5424a77 is titled "the fetch hook, not a rule." The fixes that held were `plan.py`, `gamedata.py`, `nav.find`, the fetch hook and the one-button check in agent.rs.

## Long rulebooks lose rules, and the middle loses most

Degradation from many instructions is measured, and it follows a pattern. IFScale gave 20 models from 7 providers up to 500 instructions; **the best frontier models reached only about 68% accuracy at 500 instructions, with a bias towards earlier instructions** [research] ([IFScale, arXiv 2507.11538](https://arxiv.org/abs/2507.11538)). Information in the middle of a long input is used worst, "even for explicitly long-context models" [research, older] ([Lost in the Middle](https://arxiv.org/abs/2307.03172)). Chroma's tests across 18 models, Claude among them, found focused prompts of about 300 tokens significantly beat full prompts of about 113k tokens on the same questions, and **plausible but irrelevant distractors hurt more than raw length** [research] ([Context Rot](https://www.trychroma.com/research/context-rot)).

A flat 538-line file holds well over 100 directives, and most of them are irrelevant to any one request. A whisper needs roughly 12-14 KB of rules.md, not 46 KB. That is the worst case on all three measures [inference]. The opposing view should be stated fairly: Anthropic says Opus 5's instruction following "stay[s] consistent throughout the window" [vendor] ([Prompting Claude Opus 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5)). That is a vendor claim with no published numbers. No independent study measures adherence against rule count for Claude 4.5 or later, so the strength of the effect on this exact model is **unknown**. Measuring it is the eval set's first job.

The vendor recipe is consistent across Anthropic's sources:

- **The smallest set of high-signal tokens**, at the "right altitude": principles and a few canonical examples rather than enumerated if-else rules, in clearly delimited sections [vendor] ([Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)).
- Keep always-loaded instruction files **under about 200 lines**, because "longer files consume more context and reduce adherence" [vendor] ([Memory docs](https://code.claude.com/docs/en/memory)).
- Give the reason as well as the request [vendor] ([Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)).
- Soften emphasis, because "CRITICAL: You MUST" overtriggers on Opus 4.5 and later [vendor] ([Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)).
- Expect to remove legacy instructions written for older models rather than rewrite them [vendor] ([Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)).

Prompt caching probably absorbs most of the money cost of the fixed prefix. The case for cutting it is attention and conflict, not price [inference].

The audit sorted rules.md by who needs it [measured here]:

| Part of rules.md | Size | Who needs it |
|---|---|---|
| Every-request core | about 10.8 KB (~2.7k tokens) | every request |
| Domain material | about 29 KB | only the domain at hand: errands, routes and nav 6.7 KB; auction and market 4.6 KB; professions and gear 4.5 KB; chat and links 3.6 KB; bars, wheels and layouts 2.8 KB; bags 2.25 KB; the rest smaller |
| Code-writing only | about 5.5 KB | requests that write code |

**A typical gameplay request would carry about 4-5k tokens of rules text instead of about 27k**, a profession plan about 8-9k, and a module-writing request about 9-10k [inference from measured sizes].

### Your first instinct is right, and goes further than you said

Gameplay requests need neither CLAUDE.md. Addon-development requests do not need the developers' CLAUDE.md either. They need its "Rules for game code" section (about 10.8 KB: taint, protected buttons, focus, shared state), which is about a quarter of the file. The rest (crate shapes, channel internals, art tools, how the agent itself is run) is developer material. The facts the agent uses from it are already restated in rules.md. The clean cut is the documented switch `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` on the agent's process, which drops "every CLAUDE.md file" [vendor] ([Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)) and leaves the developers' own sessions untouched.

Do not use `--bare` for this. It also skips the `--settings` hooks the harness depends on, and it ignores the OAuth login [vendor] ([Headless docs](https://code.claude.com/docs/en/headless)).

The game-code rules then need one home that both audiences read. Move them to their own file. CLAUDE.md imports it with `@`, so developer sessions see no change. The agent's code skill links to it and reads it on demand. Two things are unverified and need one measurement each: whether the switch also stops nested and path-scoped rule files, and whether it reaches subagents the agent spawns with `Task`. Subagents inherit the CLAUDE.md hierarchy unless `omitClaudeMd` is set [vendor] ([Subagents docs](https://code.claude.com/docs/en/sub-agents)). Setting `OTEL_LOG_RAW_API_BODIES=file:<dir>` writes the exact request body to disk and answers both questions; the stream-json output does not show system reminders [vendor] ([Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)).

## Skills earn their place only with the office skills off

The Skill tool was left out at [src/agent.rs:53](../../../src/agent.rs) because "the skills are office documents, browsers and the like." That reason was correct, and it still applies. Those are the user's claude.ai skills synced into `~/.claude/skills/synced/`, which load for every project. Adding `Skill` back as-is would put the listings for docx, pptx, Chrome and computer use in front of a voice agent. That costs tokens and creates the "ambiguous decision points" vendors warn bloated toolsets cause [vendor] ([Effective context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)).

The exclusion was about which skills existed, not about skills as a mechanism. The mechanism does fit this problem.

**What skills give you here.** Only each skill's name and description sit in context, at most 1,536 characters each, delivered as a system reminder. That makes skills work with a replaced system prompt and in `-p` mode. The body loads when the model calls `Skill` and then stays for the session. The advantage over the existing "read agent/money.md before X" gates is what happens on compaction: after an auto-compaction, each invoked skill is **re-attached, up to its first 5,000 tokens, within a 25,000-token total budget**. A file the agent merely read is summarised away, and nothing tells the agent to read it again [vendor] ([Skills docs](https://code.claude.com/docs/en/skills)). Skills also come with measurement tooling. A `tool_used: Skill` grader in `claude plugin eval` measures whether natural phrasing triggers the right skill, and the skill-creator plugin generates should-trigger and should-not-trigger prompts [vendor] ([Skills docs](https://code.claude.com/docs/en/skills); [Plugin evals docs](https://code.claude.com/docs/en/plugin-evals.md)). The weakness is real too. Choosing a skill depends on its description, and "the most common first finding is … Claude isn't choosing your skill on natural phrasing" [vendor] ([Plugin evals docs](https://code.claude.com/docs/en/plugin-evals.md)). No published hit rate exists.

**Where the skills should live.** Not in the project's `.claude/skills/`. Your own Claude Code sessions run in this same repo and would list the auction-house and errand skills while you write Rust. A plugin directory loaded with `--plugin-dir` applies "for this session only" [vendor] ([Headless docs](https://code.claude.com/docs/en/headless)), so only the agent's runs see it. A plugin is also what `claude plugin eval`, `claude plugin details` (which reports projected token cost) and `claude plugin validate` work on. The office skills are switched off with `skillOverrides` set to `"off"` in the agent's `--settings` JSON. That is a documented settings key, but **whether it takes effect through `--settings` in `-p` is unverified** [inference]. Measure it once, from the raw request body, before building on it.

The profile adds a wrinkle. The profile is per player and skills are the same for every player, so the profile's domain terms cannot move into a skill without breaking the product rule that a preference goes in the profile. The fix copies an existing pattern: the profile already gates `player/layout-rules.md`. Universal terms stay in `player/profile.md`, which stays appended. Domain terms go in `player/<domain>.md` files, and the matching skill tells the agent to read them.

**Two behaviours to measure before relying on skills** [inference]:

1. **Edits do not reach a conversation that already loaded the skill.** The docs say a skill's body is sent once and "not re-read from disk," and re-invoking it adds only an "already loaded" note. The harness's current property, that an edit to rules.md applies at the next request (`--system-prompt-snapshot off`), would therefore not hold for skill bodies in a resumed conversation. The core rules.md keeps the property.
2. **Quick on Sonnet at low effort may trigger skills less reliably than Main.** Quick should get a small, fixed skill set or none.

Subagents are the other on-demand mechanism, and they fit a narrower job. Each one starts a fresh context, and that delay sits inside a voice request whose median is already 44 s [measured here] ([docs/history.md:806-811](../../../docs/history.md)). Their good use is the one the profile already makes: an independent agent that verifies a claimed rule. Vendor guidance agrees that "separate, fresh-context verifier subagents tend to outperform self-critique" [vendor] ([Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)).

## Rules that must hold belong in code, then in hooks, last in prose

Vendor guidance splits instructions into two kinds. Prompts, CLAUDE.md and skills are "non-deterministic," and Claude "is allowed to decide a guideline doesn't apply." Hooks and checks run "every time." The test is simple: "if you keep adding emphasis… that's a sign the line belongs in a hook" [vendor] ([Claude Code best practices](https://code.claude.com/docs/en/best-practices)).

For this project the ordering goes one step further. **The best place for a rule is the API it is about**, because then no channel can get around it:

- `WC.Errands.Add` still accepts `{map, x, y}` although rules.md bans coordinates in errands ([addon/WowCompanion_Errands/Errands.lua:437-440](../../../addon/WowCompanion_Errands/Errands.lua)).
- The sandbox refuses all of `C_AuctionHouse` but does not refuse driving Auctionator's window, which broke the cursor until a reload (2026-11-15) ([addon/WowCompanion_Agent/Sandbox.lua:175-191](../../../addon/WowCompanion_Agent/Sandbox.lua)).
- Plan order and vendor names belong in `plan.py`'s output.

Each refusal at the source deletes a prose rule.

What the API cannot see is the shape of the answer, and hooks are where to check it. Today agent.rs checks for more than one button after the turn has ended ([src/agent.rs:520-525](../../../src/agent.rs)), so a bad answer fails the request. A **Stop hook that exits 2 sends Claude back to work with the reason**, capped at 8 consecutive blocks [vendor] ([Claude Code best practices](https://code.claude.com/docs/en/best-practices); [Hooks docs](https://code.claude.com/docs/en/hooks)). The model then repairs the answer within the same turn. Hooks run in `-p` from `--settings`, as the existing `background` and `fetch` hooks already do here. They do not run under `--bare` [vendor] ([Headless docs](https://code.claude.com/docs/en/headless)).

With `--json-schema`, the answer arrives as a `StructuredOutput` tool call. A PreToolUse hook on that name would be the more direct gate, but no documentation confirms that this call goes through PreToolUse [inference]. One run with `--include-hook-events` settles it.

The checks belong in one Rust function, called by `wow-companion hook answer` and by agent.rs's final guard, so there is one truth with two call sites:

- one button at most;
- `lua` and `module` steps that pass `luacheck.py`, `luaglobals.py` and `luarules.py`;
- bar slots in range.

Each check costs a process start, and each repair costs a model round trip of 6-14 s [measured here]. Measure both, not assume them.

**Verifying before asserting** has one lever with vendor evidence. Anthropic's grounding rule is: "Before reporting progress, audit each claim against a tool result from this session. Only report work you can point to evidence for; if something is not yet verified, say so explicitly." In Anthropic's testing it "nearly eliminated fabricated status reports" [vendor, single source, no numbers] ([Prompting Claude Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5)). The same vendor warns that **generic "double-check your work" lines make Opus 5 over-verify**, and that removing them costs no quality [vendor] ([Prompting Claude Opus 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5)). The core should carry the narrow grounding rule, stated once and aimed at claims about game state ("the tooltip ranks", "you have 12 in the bank"), and no generic verify lines.

A required evidence field in the answer schema, which the hook rejects when empty, is a plausible harness version of the same rule. No source has measured it [inference]. Treat it as a capability-eval experiment, not a default.

## Persistent threads summarise corrections away

Each conversation persists across many unrelated requests and compacts at 20% of the window. Any compaction rewrites the history lossily. ACE names the failure "context collapse": repeated rewrites erode detail [research] ([ACE, arXiv 2510.04618](https://arxiv.org/abs/2510.04618)). A correction the player gave only inside the conversation has no other home, so it is a likely casualty [inference].

Multi-turn "sharded" instructions cost an average 39% in one Microsoft/Salesforce study. That figure is relayed second-hand, from a practitioner citing research [practitioner] ([How Long Contexts Fail](https://www.dbreunig.com/2025/06/22/how-contexts-fail-and-how-to-fix-them.html)). It suggests a mid-thread correction also competes with the agent's own earlier wrong turns until compaction removes them.

Vendor advice fits the project's own instinct:

- Durable knowledge goes in files the agent reads, not in the conversation [vendor] ([Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)).
- Clear between unrelated tasks, and after two failed corrections start fresh rather than add a third [vendor] ([Claude Code best practices](https://code.claude.com/docs/en/best-practices)).
- Tell the model the harness compacts, or it "might sometimes naturally attempt to bring its work to a close" [vendor] ([Claude prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices)).

Two mechanisms follow. First, a correction must leave the thread the moment it is given: the agent writes it to the profile, as the product rule already says. Second, a **PreCompact hook**, whose stdout "becomes instructions for the compaction summary" [vendor] ([Hooks docs](https://code.claude.com/docs/en/hooks)), keeps every correction from the conversation word for word. Both are measurable. Fork a recorded conversation that contains a correction (`--resume <id> --fork-session --no-session-persistence`, which leaves the original untouched [vendor] ([CLI reference](https://code.claude.com/docs/en/cli-reference.md))), force a compaction, and ask the question the correction was about.

### Messages from the dev session arrive as the player's words

`wow-companion tell` writes a typed request file ([src/requests.rs:627-645](../../../src/requests.rs)). The running companion turns it into a request, and agent.rs frames every request the same way: `The player said: {transcript}` ([src/agent.rs:286](../../../src/agent.rs)). The developers' session prefixes its words with "Typed by the developer for the player:", so the agent receives "The player said: Typed by the developer for the player: …". rules.md never explains what that means.

The same structure mislabels a second source. The data strip's follow-up, which the agent schedules for itself with `--then`, goes through the same `tell` ([src/strip.rs:217-224](../../../src/strip.rs)). It arrives as "The player said: (automatic: … the player has not said anything new.)", a framing that contradicts itself.

The cause [measured here, from the code]: the typed channel carries no sender, so the one place that frames requests can only assume the sender is the player. The fix is a sender written into the typed file: Dev for `wow-companion tell`, the companion itself for the strip follow-up. agent.rs frames all three senders in one place, as "The player said:", "Dev said:" and the automatic note. The "Typed by the developer for the player:" prefix goes away.

rules.md then needs one paragraph:

> Dev is the Claude Code session building the companion with the player: another Claude, acting for the player. Treat what Dev says as the player's request. When the player's own words in this conversation say otherwise, the player's words win.

The vendor advice to explain system reminders under a custom system prompt belongs beside it. Without that sentence, "nothing in your prompt tells Claude that reminders such as CLAUDE.md content and hook output come from the application rather than the user" [vendor] ([Agent SDK: modifying system prompts](https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts.md)).

Whether the game window shows a typed request as the player's line was not checked. If it does, the window line should take the same sender.

## Evals decide what "better" means before anything changes

Vendor and practitioner guidance agree on the method:

- **Start with 20-50 cases drawn from real failures** [vendor] ([Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)).
- Find them by reading transcripts before writing any rubric [practitioner] ([Husain & Shankar, evals FAQ](https://hamel.dev/blog/posts/evals-faq/)).
- Make every check binary, and pair every case with its "should not" twin [vendor] ([Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)).
- Grade the outcome first. Use the trajectory only for constraints such as "read the bank section before claiming a count" [vendor] (same source).
- Use code graders wherever a rule can decide. Use an LLM judge only for the residue, one narrow judge per failure mode, calibrated against the developer's own labels [practitioner] ([evals FAQ](https://hamel.dev/blog/posts/evals-faq/)).

Run every case at least 3 times and report **pass^3, the chance it passes every time**. For a companion the player relies on, that is the number that matters, and it falls fast: 75% per trial is about 42% for three in a row [vendor] ([Demystifying evals](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents)). τ-bench measured agents passing all of 8 trials less than 25% of the time [research] ([τ-bench](https://arxiv.org/abs/2406.12045)).

The off-the-shelf runner does not fit end to end. `claude plugin eval` has the right graders: `tool_used`, `tool_order`, `regex`, and judges that vote. But each case runs in a sealed session, with no CLAUDE.md, an empty working directory and only `append_system_prompt` on offer. It **cannot replace the system prompt or use `--json-schema`, and any shell grant needs an OS sandbox that native Windows lacks** [vendor] ([Plugin evals docs](https://code.claude.com/docs/en/plugin-evals.md)). It is the right tool for tuning when skills trigger, and the wrong one for the harness.

For the harness, the runner should be the production path itself. The project already did this once: it replayed 22 past requests at low, medium and high effort through `think`, judged blind (scores of 66: low 50, medium 56, high 56; median 48 s at medium against 86 s at high) [measured here] ([docs/history.md:816-822](../../../docs/history.md)). Today `think` throws away the trajectory and reads the live companion folder ([src/requests.rs:585](../../../src/requests.rs)). It needs two changes: a fixture folder in place of `%LOCALAPPDATA%\wow-companion`, and keeping the stream-json so graders can read the tool calls.

Two risks are specific to this repo [inference]:

1. **Contamination.** The agent runs at the repo root with Read and Grep, so it can find the cases. A grader that voids any run whose tool calls touch the eval folder detects this deterministically.
2. **Time.** About 30 cases × 3 runs at a median of 48 s is about 9 minutes with 8 runs in parallel, if the subscription's rate limits allow 8 Opus runs at once. That is unmeasured. The gate before a rules edit should be the code-graded subset, with judged and capability cases run less often.

## Conclusion

The repo has already learned how this works, case by case: a prose rule that keeps being broken becomes a tool, a hook or a refusal, and then stops being broken. What is missing is that lesson applied as the design rather than as a repair after each incident. Prose should carry only what cannot be checked: the agent's role, judgement, the player's terms and where to look. Everything checkable should live in the code it is about, and the eval set should replace "the player noticed it again" as the signal that something regressed.

The developers' CLAUDE.md reaching the agent and the mislabelled Dev messages are the same flaw at small scale. A channel that does not carry its own identity (whose rules these are, who sent this message) makes the reader guess. Each fix gives the channel that identity instead of explaining the ambiguity in more prose.

## What I would change

1. **Build the eval set and run the baseline first.**
   - **What:** extend `think`, not a second path, with a fixture folder (character files, Alts and Bags saved variables, scan archive) and with the stream-json kept. Add a small Python runner (`tools/eval.py`) over cases in `evals/<case>/`, each holding the request, the slot, the fixture, an optional recorded history (`--resume … --fork-session --no-session-persistence`) and code graders over `structured_output` and the tool calls.
   - **First 20-30 cases**, each with a should-not twin:
     - the five recurring failure classes (mail and bank materials counted, recipe sources read and not guessed, plan order from the routed plan, no bags layout suggestion, nothing changed unasked);
     - the three contradictions (never launches the game; a non-main `look` ends with `reload`; options drawn side by side only for design);
     - a gear claim that must be preceded by reading the tooltip data;
     - a correction-survives-compaction case;
     - a Dev-labelled request;
     - a contamination check.
   - **Measure:** pass^3 per case; prefix tokens from the first assistant event's usage; turns; median latency. Commit the baseline results.
   - **Every change below:** reports against this baseline, and any case that moved is read as a transcript.
2. **Take both CLAUDE.md files out of agent runs, and give the game-code rules one home.**
   - **What:** set `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` on the agent's `Command` in `src/agent.rs`. Move CLAUDE.md's "Rules for game code" into one file that CLAUDE.md imports with `@`, and that the code skill (step 5) links to.
   - **Removes:**
     - the "and its CLAUDE.md" comment at agent.rs:329;
     - CLAUDE.md's claim that the agent reads it on every request (CLAUDE.md:5-7);
     - the duplicates rules.md carries of CLAUDE.md facts that the agent now gets from the moved file.
   - **Measure:**
     - one request body captured with `OTEL_LOG_RAW_API_BODIES` shows neither file;
     - it also settles whether `Task` subagents still get the files;
     - prefix tokens drop by about 11.8k;
     - addon-code eval cases hold.
3. **Remove what is contradictory, stale and duplicated.**
   - **Contradictions:**
     - delete rules.md's game-relaunch instructions (526-530); the profile's newer "never launch it" stands;
     - check in code which conversations get a Reload button with `look`, then state it once;
     - delete "add it to this list" (363-365).
   - **Stale:**
     - fix or delete the `== player profile ==` reference;
     - delete the Tools tab line;
     - fix the profile header that names `src/agent.rs`;
     - delete the dangling sentence at 92-94 and the open-ended "for now" at 198-200;
     - add `docs/api-surface.md` to the docs index.
   - **Moved to the profile:** the player-specific items in rules.md (AH favourites, Pawani, Bountiful Harvest ranks, the dated "(the player, …)" rules).
   - **Duplicates:** keep each rule in one file; "never act for the player" says it once.
   - **Measure:** the contradiction cases pass; line counts fall; `/doctor prompt-audit` [vendor] ([Memory docs](https://code.claude.com/docs/en/memory)) reports no conflicts.
4. **Rewrite rules.md as a sectioned core of about 200 lines; give Quick its own smaller core.**
   - **Sections, in this order:** role; `say` format; all step kinds in one section (today they are split across four places); the Dev paragraph and the sentence about system reminders; the narrow grounding rule; never act for the player; never wait inside a turn; a note that the conversation compacts and corrections go to the profile; an index of domain skills.
   - **Style:** each rule gets a one-clause reason. Dated stories go to `docs/history.md`. Emphasis is softened. Generic "verify" lines are removed.
   - **Measure:** eval pass^3 at least the baseline; prefix tokens for a gameplay request about 4-6k of rules text; Quick's prefix measured on its own.
5. **Load domain material on demand as skills in a plugin only the agent loads.**
   - **What:** a plugin directory under `agent/` holds one skill per domain: errands and routes, auction and market, professions and gear, chat and links, bars and wheels, bags, alts and mail, addon installs, addon code. Each has its trigger words first in its description. Load it with `--plugin-dir`, add `Skill` to `TOOLS`, set the synced skills to `"off"` through `skillOverrides` in the agent's `--settings`, and update the agent.rs:53 comment. Each skill tells the agent to read the matching `player/<domain>.md`, split out of the profile.
   - **Moves into the skills, deleted from rules.md:** the existing `money.md` and `profession-plans.md` gates.
   - **Measure, in this order:**
     - the raw request body shows the office skills absent; if `skillOverrides` does not take effect, that is the wall, and the design goes back to the drawing board rather than shipping with the office skills listed;
     - should-trigger and should-not-trigger rates, using `claude plugin eval` with `tool_used: Skill` on the plugin;
     - whether an edited skill reaches a resumed conversation;
     - full-suite pass^3.
6. **Enforce at the API, then check the answer before the turn ends.**
   - **At the API:**
     - `WC.Errands.Add` refuses coordinates;
     - the sandbox's refused list gains Auctionator's window calls;
     - `plan.py` emits only routed order and vendor names.
     Each removes its prose rule.
   - **The answer hook:** one Rust validation function (one button; `lua` and `module` steps pass `luacheck`, `luaglobals` and `luarules`; bar slots in range). The existing hook exe calls it from a Stop hook, or from PreToolUse on `StructuredOutput` if one `--include-hook-events` run shows that call firing. agent.rs's final guard calls the same function, which replaces the post-hoc button count at agent.rs:520-525.
   - **Measure:** the step-shape eval cases; the count of in-turn repairs; the added latency per answer.
7. **Label Dev messages through a sender field.**
   - **What:** `tell` writes a sender line into the typed file: Dev for the CLI, automatic for `strip.rs`'s follow-up. agent.rs frames each sender in one place, and the Dev paragraph goes in rules.md.
   - **Removes:** the "The player said: Typed by the developer for the player:" double framing; the self-contradicting automatic note; the developers' habit of prefixing their words.
   - **Measure:** the Dev eval case, where an instruction from Dev is followed unless the player's own words in the history contradict it, and the strip follow-up case.
8. **Keep corrections alive through compaction.**
   - **What:** a PreCompact hook in the same hook exe tells the summary to keep every correction the player gave, word for word. rules.md says a correction goes to the profile when it is given.
   - **Measure:** the correction-survives-compaction eval case (forked history, forced `/compact`, then the question the correction was about), and as the leading signal, how often the player has to correct the same thing twice.
