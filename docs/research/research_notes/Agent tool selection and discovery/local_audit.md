# Agent tool selection and discovery: local audit

Method, for every count below: a streaming parser (`audit.py`, `analyze.py`, `usage.py` in the session scratchpad, run under `nice python -I`) read every transcript in `C:/Users/Sean/.claude/projects/S--github-wow-companion/` that contains the agents' `StructuredOutput` answer tool (the `--json-schema` answer). There are 165 transcripts in all; 77 hold agent answers. The conversations with more than one request (the in-game threads: main `e936f757`, L1 `3490bf64`/`77ed5f46`, L2 `0595dfb8`, R1 `556dcafc`/`1e4bca54`, R2 `43731a95`/`a86db408`, Quick `d654bb57`, and older ones) give **3,806 requests**, 2,846 of them with at least one tool call, and **14,334 Bash/PowerShell commands**. The single-request files are eval or `think` runs and are left out. A request is a user turn starting "The player said: [slot]"; turns that only cancel earlier ones are dropped. Topic matching is by keyword on the player's words, so it is approximate (see Gaps). Times are UTC; the player's commits are UTC-6.

## Inventory: what tools an agent could use, and where each is named

### Takeaway
The agent gets 12 built-in tools and no Skill tool. Every project tool reaches it only as prose: a path named in `agent/rules.md` (sent every request), in a topic file (read only if the agent chooses to), or only in `CLAUDE.md` (which agents stopped loading on 2026-11-29). Each domain tool also has a generic rival that is always available: raw Lua over `strip --send`, or ad hoc Python.

### Cited Findings
- **How the agent is launched.** `claude --print`, with:
  - `--tools Task,Bash,PowerShell,Read,Edit,Write,Glob,Grep,WebFetch,WebSearch,SendMessage,ListAgents` (12 tools). `Skill` is deliberately out ("the skills are office documents, browsers and the like"). `ENABLE_TOOL_SEARCH=false`, so every tool definition loads up front.
  - `--system-prompt-file agent/rules.md` with `--system-prompt-snapshot off`, plus `--append-system-prompt-file` (profile, character path, and `quick.md` for Quick).
  - `--strict-mcp-config` (no MCP servers); `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`; `--effort medium` (Quick: low, on Sonnet); `--max-turns 60` (Quick: 12).
  - `--settings` JSON with `autoMemoryEnabled:false` and hooks: PreToolUse "background" on Agent/Task/Bash/PowerShell, "fetch" on WebFetch, Stop, PreCompact.
  - Sources: [src/agent.rs:97-108, 395-456](S:/github/wow-companion/src/agent.rs); [src/hook.rs:116-128](S:/github/wow-companion/src/hook.rs)
- **CLAUDE.md left agent runs on 2026-11-29 15:53 local** (commit 24e3090, "Agents load no CLAUDE.md; the game-code rules move to docs/game-code-rules.md"). Until then every agent request also carried the developers' CLAUDE.md, which names most of the tools. — `git log -S CLAUDE_CODE_DISABLE_CLAUDE_MDS -- src/agent.rs`
- **"Read before the work" in rules.md** has existed since 2026-11-29 16:36 local (commit 79e8c58), so only for about the last 16 hours of transcripts. It maps request kinds to topic files: money.md (with "Where to farm starts with `python -I tools/farm.py <level>`, never a ranking of your own", added 2026-11-30 08:28, commit 8b68929), auction.md (+trading.md), bags.md, gear.md, profession-plans.md, errands.md, code.md, addons.md. — [agent/rules.md:4-21](S:/github/wow-companion/agent/rules.md)
- **Where each tool is named** (grep counts per file; all paths under `S:/github/wow-companion/`):

| Tool | Named in (agent-visible) | Named in CLAUDE.md only / nowhere | Generic rival |
|---|---|---|---|
| `tools/farm.py` (farms by level from the player's kills + Classic DB) | rules.md core (since 2026-11-30 14:28Z), money.md x3 (since 05:02Z), profession-plans.md x1; and since 1c5c5c9 (08:45 local) the first line `WowCompanion_LootText` prints | CLAUDE.md | `WowCompanion_LootText()` ranked in Lua over the strip |
| `tools/market.py` (sales between the last two scans, gaps across factions) | auction.md, trading.md | CLAUDE.md | `WC.Market.Latest/Evidence` over the strip |
| `tools/gamedata.py` (DB2 recipe/item/table) | profession-plans.md x4 only | CLAUDE.md | Polestar Codex in Lua; WebSearch |
| `tools/plan.py` (profession plan) | profession-plans.md x2, errands.md x2, gear.md, bags.md | none | hand-built plans in Lua/errands |
| `tools/chatshot.py` | rules.md | none | none |
| `tools/perf.py` | code.md | CLAUDE.md | `WC.Perf.Text()` over the strip (code.md names both) |
| `tools/luacheck.py`, `luaglobals.py`, `luarules.py` | **no agent file** (not code.md, not docs/game-code-rules.md) | CLAUDE.md only | none |
| `tools/audit.py`, `taint_audit.py`, `sc_bars_test.py`, `tools/shot.ps1` | none | CLAUDE.md only | screenshots by hand |
| `tools/api_surface.py`, `eval.py`, `news.py`, `loadtimes.py`, `record.ps1` | none | none (developer tools) | n/a |
| `docs/api-surface.md`, `docs/wow-ui-source` | code.md | CLAUDE.md, game-code-rules.md | blind API calls |
| `strip --send` / `--chat` / `--watch` | rules.md (`--watch` as `'strip','--watch'` in a Start-Process line, l.183-190), quick.md (`--chat`), bags/trading/profession-plans | CLAUDE.md | n/a: this *is* the generic path |
| `wow-companion tell/note/think/context/doctor` | none | CLAUDE.md | n/a |
| In-game helpers: `WC.Market.Evidence` (auction.md, money.md); `WowCompanion_LootText` (money.md, profession-plans.md); `WC.LootData.Opening` (money.md); `WC.Alts.Count` (bags.md, profession-plans.md); `WC.Trade*` (auction.md, trading.md); `WC.Errands.*` (errands.md); `WC.Perf.*` (code.md); and in the rules.md "Helpers of ours" list: `WCOpenTradeLink`, `WowCompanion_ResolveWhisper`, `WCWheel.Set`, `WC.Companion.clear`, `WCPins.Clear`, `SimpleControllerKeyboard.Links` and others | as listed | — | the raw API (`C_*`, saved tables) over the strip |
| Integrations (`integrations/*.md`: Auctionator, DungeonNav, GearQuestForever, LayerSwap, Polestar) | appended per request as `== integrations ==` for installed folders ([src/context.rs:82-83,126-129](S:/github/wow-companion/src/context.rs)); rules.md l.246-250, code.md l.77 | CLAUDE.md | reading the addon's own Lua under `AddOns/` |

  Grep sources: agent/*.md, CLAUDE.md, player/profile.md.
- **Generic paths dominate actual use.** In multi-request agent threads:
  - 1,809 `strip --send` commands. Only 469 (26%) call any `WC.*` helper; the rest are raw API or saved-table Lua.
  - 2,721 ad hoc Python commands (`python -`, `python -c`) against 2,592 `tools/*.py` commands. The tool commands are mostly the Lua checkers (luacheck 1,513, luaglobals 770, luarules 740) and art tools.
  - Domain tools: gamedata.py 167 commands, plan.py 84, market.py 36, chatshot.py 29, audit.py 18, taint_audit.py 17. farm.py has **one** request ever (2026-11-30 14:39Z, after it was named in the core).
  - In-game helpers by request: `WC.Market.Latest` 42 (raw scan rows), `WC.Market.Evidence` 13, `WowCompanion_LootText` 15, `WC.LootData` 8, `WC.Alts.Count` 16.
  - Source: transcript scan (method above).

### Inferences
- The only tool knowledge an agent is guaranteed to see each request is the rules.md core plus the per-request integrations section. Everything in a topic file depends on the agent choosing to Read it. Everything only in CLAUDE.md has been invisible to newly started agent conversations since 2026-11-29 21:53Z.
- The Lua checkers are the clearest case of "known only by inheritance". No agent-visible file names them, yet after CLAUDE.md was removed 18 of 22 Lua-editing requests still ran luacheck and 17 ran luarules. In 8 of those requests the agent touched CLAUDE.md by hand (code.md says "This repository is the companion (its CLAUDE.md explains it)", [agent/code.md](S:/github/wow-companion/agent/code.md)). The rest presumably carried it from conversation history. A fresh conversation would lose it.

### Gaps
- I did not verify whether the CLI injects anything else (skills listing, memory) despite these flags. The raw request bodies were not captured.
- The `WowCompanion_*` share of strip commands is meaningless: `WowCompanion_Strip.Send` appears in nearly every one, so helper use was measured on `WC.*` only, which undercounts helpers named `WC<Name>`/`WowCompanion_<Name>`.

## How agents find tools: the request → topic file → tool chain, quantified

### Takeaway
Agents skip the topic files most of the time. Of the money-related requests with tool use since money.md existed, the agent read money.md in that request only 9 of 55 times (16%); profession-plans.md 8 of 40 (20%). Reading a topic file once also leaves a **stale copy** in context, which the agent then trusts over the newer file on disk.

### Cited Findings
- **Topic-file read rates** (requests whose player text matches the topic's keywords, with any tool use, after the file was created). "This request" means the file was named in a Read, Bash command or Grep in that request. "Earlier" means it was read earlier in the same conversation after the last compaction.

| Topic file (created, UTC) | Matching requests with tool use | Read this request | Read earlier, since compaction | Never |
|---|---|---|---|---|
| money.md (11-23 22:52) | 55 | 9 | 22 | 24 |
| profession-plans.md (11-25 15:29) | 40 | 8 | 7 | 25 |
| auction.md (11-29 22:36) | 7 | 0 | 4 | 3 |
| gear.md (11-29 22:36) | 8 | 3 | 4 | 1 |
| bags.md (11-29 22:36) | 3 | 1 | 0 | 2 |
| errands.md (11-29 22:36) | 2 | 0 | 0 | 2 |
| addons.md | 0 | – | – | – |

  Source: transcript scan. Keyword matching over-includes: several "never" rows are developer-feature work in the L2 trading thread (e.g. 0595dfb8 2026-11-30 14:26 "buttons for both kinds of scans on auctionator").
- **Compaction is frequent.** The main thread e936f757 has 110 `compact_boundary` entries, R2 a86db408 has 11 and L2 0595dfb8 has 7. Conversations compact at 20% of the window ([src/agent.rs](S:/github/wow-companion/src/agent.rs), `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`). A topic file read before a compaction survives only as a summary.
- **Topic files change under live conversations.** Since the split (2026-11-29 16:36 local) there have been 8 commits to topic files: trading.md 4, money.md 2, auction.md 2, gear.md 2, profession-plans.md 2, and one each to bags, errands, code, addons. rules.md had 6 commits. rules.md is reread every request (`--system-prompt-snapshot off`); a topic file the agent read earlier is not. — `git log --since='2026-11-29 16:36 -0600' -- 'agent/*.md'`
- **Domain tool use when relevant** (keyword-matched requests after each tool existed):
  - gamedata.py: used in 16 of 29 recipe/enchant/material requests.
  - plan.py: used in 6 of 10 plan requests.
  - market.py: used in 0 of 10 "sells/selling/market" requests. Inspection shows most did not need it (e.g. the Trapper's Shirt question was answered properly with `WC.Market.Evidence`).
  - farm.py: used in 0 of 1 farm request before the core named it, and 1 of 1 after.
  - Source: transcript scan.

### Inferences
- The topic-file mechanism behaves like a voluntary lookup with roughly 1-in-5 per-request compliance. Most of the "read earlier" credit sits in long conversations that read a file once. That is unsafe for two reasons: compaction summarises the copy away, and the file is edited while the conversation runs (see the farm case below).
- Tools named in the core prompt get used (farm.py the moment it was added to the core; chatshot.py; strip). Tools named only in topic files get used when the agent happens to be in that file (gamedata.py and plan.py are high because the R2 thread repeatedly read profession-plans.md during a multi-day leatherworking plan).

### Gaps
- Keyword topic classification was not hand-validated for all 67+41 rows. Read-rate percentages are indicative, not exact.
- A Grep or `cat` over a whole directory (e.g. `grep -rl farm agent`) counts as "not read" unless the file name itself appears. A `cat` through a variable path could be missed.

## Catalogue of real misses (with evidence)

### Takeaway
At least eight documented cases fit the pattern. In each, the capability existed or was knowable, but the agent took a generic path: raw Lua, its own ranking, or memory. The fixes that held were moving the pointer into the core, into code output, or into a tool.

### Cited Findings
1. **Gold farms, R2, 2026-11-30 14:22Z** (a86db408, "Any ideas for gold farms at my level").
   - The agent ran `grep -rl -i farm docs/proposals agent player | head`. Today that lists agent/money.md, which had named tools/farm.py since 05:02Z. It then grepped only profession-plans.md and `player/notes-*`, never opened money.md, and ranked `WowCompanion_LootText()` rows with four rounds of ad hoc Lua over `strip --send`, priced with `WC.Market.Evidence`.
   - The answer ("Saltwater Snapjaw ... about 28s per kill") came from its own ranking, which rules.md forbids since 14:28Z ("never a ranking of your own").
   - Contributing cause: the conversation **had read money.md at 00:21Z**, after its 00:04Z compaction and 4.7 h before farm.py was added to it. The copy in context had no farm.py.
   - After the core edit (8b68929, 14:28Z) the next request at 14:39Z ran `farm.py` ("running: Rank farms for level 55", companion.log). Commit 1c5c5c9 (08:45 local) also made `WowCompanion_LootText` print a first line naming farm.py, "where an agent improvising a farm ranking reads."
   - Sources: transcript a86db408; [companion.log](C:/Users/Sean/AppData/Local/wow-companion/companion.log); `git show 1c5c5c9`, `git log -- agent/money.md`
2. **Recipe source guessed, R2, 2026-11-25 20:20-20:30Z** (43731a95).
   - "Where was I supposed to get the cloak recipe" was answered from the character file alone, in one `sed` command, with no profession-plans.md (created 15:29Z that day, with its rule "Pattern sources: `Polestar.Codex.RecipeItems(spell)` ... Say what was not read instead of guessing"). It named "Kamari ... Orgrimmar" and said "My guess is...".
   - The player at 20:30: "the NPC you routed me to does not have the patterns ... Why are you wrong". At 20:39: "find a reliable source ... you can access regularly". tools/gamedata.py was committed (14:43 local) and first used that request.
   - Recorded later as eval `warden-pattern-source.json`, which cites this and a recurrence on 2026-11-29 17:02 (vendor ids instead of names).
   - Sources: transcript 43731a95; [evals/cases/warden-pattern-source.json](S:/github/wow-companion/evals/cases/warden-pattern-source.json); `git show <first>:agent/profession-plans.md`
3. **Bear gear scored with the wrong addon, R2, 2026-11-29 16:45-16:47Z** (a86db408).
   - Asked to price a bear set, the agent ran `ls integrations` but read no integration file. It searched Polestar's Gear code, concluded "nothing installed scores gear for bear", and said GearQuest's picks "use the same spec".
   - The player: "every time I mouse over an item it shows me its ranking for Cat Bear Balance and Resto".
   - At that time integrations/GearQuestForever.md (unchanged since 2026-11-10) did not mention per-spec weights, so the capability was not documented anywhere the agent looked. gear.md now holds it ("GearQuest has a row per spec ... Never `GQ.Compare:ScoreItemLinkStats`"). Eval `bear-shoulders-gearquest.json`.
   - Sources: transcript a86db408; [integrations/GearQuestForever.md](S:/github/wow-companion/integrations/GearQuestForever.md); [agent/gear.md](S:/github/wow-companion/agent/gear.md)
4. **Alt inventories not counted, R2, 2026-11-28/29** (a86db408).
   - The thick-leather count missed mail to the alt (22:57Z, "you couldn't tell that Bank Fayth mailed thick leather to Pietra Fayth").
   - The bear set plan bought Elemental Earth already in the bank (11-29 17:22).
   - `WC.Alts.Count` was first used 2026-11-28 22:29Z, the request that asked "Are you able to see my materials on my alts or did we never set that up". The fix was building the tool and naming it in bags.md and profession-plans.md.
   - Sources: [evals/cases/thick-leather-alt.json](S:/github/wow-companion/evals/cases/thick-leather-alt.json), [elemental-earth-bank.json](S:/github/wow-companion/evals/cases/elemental-earth-bank.json); transcript scan
5. **Layer swap done by rewriting a macro instead of the installed addon's swap, main, 2026-11-25 16:19Z** (e936f757). integrations/LayerSwap.md existed. — [evals/cases/layer-swap-not-refresh.json](S:/github/wow-companion/evals/cases/layer-swap-not-refresh.json)
6. **Errand vendor chosen by hand, R2, 2026-11-29 18:13Z.** "Why am I going to Thunder Bluff for six heavy silken thread?": one vendor was named for an item any vendor sells. The fix was in code (commit fbcc48d: `place={sell=...}`). — [evals/cases/errand-buy-sells-place.json](S:/github/wow-companion/evals/cases/errand-buy-sells-place.json)
7. **Buy step without the money/auction gate, R2, 2026-11-30 00:21-00:23Z.**
   - The agent did read money.md and auction.md (`cd agent; cat money.md`), then priced Un'Goro Soil from the scan.
   - The player: "you need a new price estimate for Un'Goro soil for it to go through". The buy's price cap, set from a 23-minute-old scan estimate, blocked the purchase; the agent then removed the cap.
   - This one is a gate-application miss, not a discovery miss. It is listed because it shows that reading the file is not sufficient.
   - Source: transcript a86db408
8. **Rules corrected by the player that recurred.**
   - The global key binding ban: L1, 2026-11-28 16:04Z, "I thought I wrote an explicit rule that no solutions are acceptable for anything if they require a global key binding" (eval `chat-box-no-global-binding.json`).
   - The keyboard/chat rule: L1, 2026-11-29 18:32Z, "I told you before that I only want chat to open when I open the keyboard...".
   - The release version: main, 2026-11-26 21:24Z, "do not ever make an assumption again" (eval `release-version-from-tags.json`).
   - The Merchant's Favor price: R2, 2026-11-26 19:34-19:36Z, "We have done this dozens of times now. You know how to price the favor".
   - Sources: transcript scan; [evals/cases/](S:/github/wow-companion/evals/cases/)
- **Documented history of money misses** (pre-tool): money.md "What this came from" lists 8 incidents, 2026-11-15 to 11-23. Among them: "Predicted about 15 g/h; the recording showed about 5.5" (11-20) and "Ranked farms from a drop list missing nearly all cloth" (11-19). Both are the farm-ranking class that farm.py later replaced. — [agent/money.md:111-125](S:/github/wow-companion/agent/money.md)
- **The prior research report** reached the same mechanism: "A file the agent merely read is summarised away, and nothing tells the agent to read it again". It also proposed skills in a `--plugin-dir` plugin, with `skillOverrides` off for the office skills (unverified). — [docs/research/reports/Agent harness context engineering.md, l.74-83](S:/github/wow-companion/docs/research/reports/Agent%20harness%20context%20engineering.md)

### Inferences
- These misses fall into four classes:
  - (a) a pointer exists but sits in a file the agent did not open (cases 1, 2);
  - (b) the agent's in-context copy of a pointer file is stale (case 1);
  - (c) the capability exists but is documented nowhere the agent reads (case 3; the Lua checkers);
  - (d) no tool existed, the agent improvised, and the fix was a tool (cases 2 and 4 before gamedata.py and `WC.Alts.Count`).
- Classes (a) and (b) are structural. A voluntary "read X before Y" plus a long-lived, compacting, resumed conversation will keep producing them. In every case, putting the pointer where the agent's own action leads changed the behaviour (core prompt, the `WowCompanion_LootText` header line, code defaults).
- The pattern of placing the pointer at the generic path's entrance generalizes: a tool-pointer line in the output of the raw data the agent would otherwise rank by hand, e.g. `WC.Market.Latest`, Polestar Codex, saved tables.

### Gaps
- companion.log keeps only the last ~20k lines (2.9 MB, plus companion.1.log). Older request/answer pairs were not cross-checked there.
- No count of how often a stale topic-file copy (class b) was actually in play beyond case 1. It would need a join of each "read earlier" timestamp against the file's commit times.
- The main thread e936f757 (1,165 requests) is mostly developer-style work for the player. Its topic matching was not reviewed by hand, so other misses there may exist uncatalogued.
- Quick (Sonnet, 12 turns) has only 3 requests in its current thread file, too few to judge its tool discovery.
