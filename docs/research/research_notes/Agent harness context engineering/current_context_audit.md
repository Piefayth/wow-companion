# Current context audit: what the in-game agents are given on every request, and how it could split

All sources are files in S:\github\wow-companion (paths relative to it) unless an absolute path is given. Sizes: bytes from `wc -c` for whole files; per-range sizes are characters counted by awk over the line range (within a few percent of bytes; the files are mostly ASCII). Tokens estimated at ~4 chars/token. Read on 2026-11-29 against the working tree of branch probe-windows-findings.

## Q0. What a request actually carries (the harness)

### Takeaway
Every request sends four fixed text blocks: agent/rules.md as the whole system prompt, an appended file (profile.md plus a pointer to the character file; plus quick.md for Quick), the repo's CLAUDE.md (because cwd is the repo root) and the user's global ~/.claude/CLAUDE.md, plus 12 tool definitions. The user message itself is small: `The player said: ...`, with a `<setup>` block on a thread's first message and a `<character>` index when the export changed.

### Cited Findings
- System prompt = agent/rules.md, replacing Claude Code's default, re-read every request (`--system-prompt-snapshot off`) — [src/agent.rs:315-321](src/agent.rs)
- Appended prompt file = quick.md (Quick only) + "# The player's profile (player/profile.md)" + full profile + a "# Their character" paragraph naming character-<slot>.txt — [src/agent.rs:202-223](src/agent.rs); written to %LOCALAPPDATA%\wow-companion\agent-prompt-<slot>.md (13,694 B for Main, 14,408 B for Quick, measured on disk today)
- cwd = repo root "docs, this code, the addon, and its CLAUDE.md" — [src/agent.rs:329-330](src/agent.rs). Auto-memory is off for the agent — [src/hook.rs:69-74](src/hook.rs). No setting restricts user-level settings sources (no `settingSources`/`--setting-sources` found in src/agent.rs, src/runs.rs, src/hook.rs), so the global C:\Users\Sean\.claude\CLAUDE.md is presumably loaded too (inference; see Gaps).
- Tools: 12 (Task, Bash, PowerShell, Read, Edit, Write, Glob, Grep, WebFetch, WebSearch, SendMessage, ListAgents), all loaded up front (`ENABLE_TOOL_SEARCH=false`); measured "48.7k tokens before the first word with all 29, 37.9k with these (2026-11-13)" — [src/agent.rs:50-59, 308-309](src/agent.rs)
- Model/effort/turns: Opus medium, 60 turns; Quick = sonnet, low, 12 turns — [src/agent.rs:60-65, 325-341](src/agent.rs)
- Output schema `say`/`look`/`fresh`/`steps` with kinds chat, send, macro, press, reload, bar, lua, module — [src/agent.rs:67-97](src/agent.rs)
- First message of a thread: `<setup>` with game path, AddOns, project, helper exe — [src/agent.rs:288-292](src/agent.rs), [src/main.rs:262-268](src/main.rs)
- Changed export: `<character>` with "Changed since your last message: <stamp>" and "Sections by line: name a-b, ..." then "The player said: <transcript>"; otherwise only "The player said: ..." — [src/agent.rs:180-197, 279-287](src/agent.rs)
- Slot prefix `[L1] ...` on non-main transcripts — [src/main.rs:596](src/main.rs)
- Other injected messages: withdrawn-cancel list — [src/requests.rs:364-373](src/requests.rs); "Send now" interruption — [src/requests.rs:258](src/requests.rs); look resume "(I reloaded so you can look...)" — [src/requests.rs:166-167](src/requests.rs); out-of-steps auto-continue — [src/requests.rs:464-506](src/requests.rs); `/compact` for idle compaction — [src/agent.rs:39, 285](src/agent.rs)
- Character file (read on demand, not sent): export sections + `== lua errors ==` + `== integrations ==` (each installed addon's integrations/<folder>.md); Quick gets only character, bags, bag contents, skills, macros, capabilities, blocked — [src/context.rs:59-85](src/context.rs). Today's character.txt is 47,267 B; biggest sections: reach 11,314, integrations 8,115, code runs 4,953, controller 4,764, action slots 2,825, spellbook 2,687 (awk over %LOCALAPPDATA%\wow-companion\character.txt)
- Already on-demand docs (precedent for skills): agent/money.md (5,477 B) gated by rules.md:204; agent/profession-plans.md (8,257 B) gated by rules.md:206; player/layout-rules.md (6,524 B) gated by profile.md:146-147
- History of the file move: character copies in every message filled L1 to 940k tokens (235 copies); character became a file, profile moved into the appended system prompt, autocompact at 20% — [docs/history.md:629-643](docs/history.md)

### Inferences
- The model sees two independent "constitutions" every turn: rules.md (written for the gameplay agent) and CLAUDE.md (written for developers), plus the developer's personal global rules. Nothing tells the agent which wins on conflict.

### Gaps
- Whether `claude -p` with `--system-prompt-file` still loads ~/.claude/CLAUDE.md was not measured here (no transcript read); it is Claude Code's default behaviour for project and user memory files, but unverified for this invocation.
- The exact token split of the 37.9k measured prefix (tools vs CC scaffolding vs rules/CLAUDE.md as of 2026-11-13) is not recorded anywhere I found.

## Q1. Inventory of agent/rules.md by topic

### Takeaway
rules.md (46,031 B, 538 lines, ~11.5k tokens) is a single run of prose with no headings. About a quarter (~10.8 KB, ~2.7k tokens) applies to every request; ~60% is domain material (errands/routes alone 6 KB, auction house 4.6 KB, crafting/gear 4.5 KB); ~15% is code-writing only. The step-kind schema is split across four places with 300+ lines of helper APIs between them.

### Cited Findings
Topic table (line range, size, applicability: a = every request, b = only that domain, c = code-writing only):

| Topic | Lines | Chars | Applies |
|---|---|---|---|
| Role; `say` markdown format, links, icons, chatshot pictures | 1-19 | 1,365 | a (chatshot part b) |
| Steps intro (all in one answer, one press/reload, last) | 21-24 | ~350 | a |
| `chat` / `send` steps, whispers, Battle.net, ChatLine/ResolveWhisper | 25-43 | ~1,390 | b chat |
| Helper globals: WCShowLink, chat links, WCOpenTradeLink, strip --chat for trade links | 45-64 | 1,582 | b chat/links |
| Pins (WCPins) | 65-66 | 136 | b nav |
| Wheels (WCWheel, the editor) | 67-71 | 348 | b bars/wheels |
| Errands, plans, press steps, bought/have done kinds, routing, "take everything there", quest-chain forward reading, scoring by gold+minutes, jumps | 72-136 | 6,058 | b errands/plans/routes |
| nav.find one call for a place by name/role | 137-143 | 522 | b nav |
| Perf (WC.Perf) | 144-150 | 535 | c |
| Fonts (WowCompanion_SetFont) | 151-152 | 208 | b UI settings |
| Integrations and capabilities (WC.Use, WC.Has, provider files) | 153-168 | 1,253 | a (reading); c (writing a provider) |
| Data strip live reads, detached reader, --then, strip --send | 169-187 | 1,411 | a |
| Recorders are modules, never timers | 188-194 | 553 | b/c (waiting on player action) |
| strip --chat | 195-197 | 235 | b chat |
| Bags read live (BagText/BagLines) | 198-203 | 411 | b bags |
| Money gate pointer (agent/money.md) | 204 | 172 | a (as router) |
| Crafting plans: schematic, requirements, difficulty colours, Alts.Count; recipe sources (gamedata.py vs server-only facts) | 205-209 | 2,967 | b professions |
| Gear: per-spec scoring by hand, crafted gear = profession plan, read equipped/bags/professions first | 210-218 | 1,554 | b gear |
| Other addons' state is as of last reload; gather facts before claims | 219-222 | 295 | a |
| Misc facts: chat items, friends, world refresh vs layer swap | 223-233 | 701 | b social/layers |
| Nothing class-specific ships; WatchBuffs | 234-239 | 456 | b bars/buffs |
| Alts: WC.Alts.Count/List, AltsText, WCMailSend, plan.py ordering | 240-257 | 1,660 | b alts/mail/professions |
| Loot drop rates, container worth | 258-269 | 916 | b farming |
| Auction listings / replicate scans, sale estimates, scan reminder errands | 270-282 | 1,018 | b market |
| YouTube overlay commands | 283-289 | 606 | b video |
| Clearing a chat (WC.Companion.clear) | 290-294 | 370 | b window |
| Sorting bags | 295-296 | 156 | b bags |
| Bags window, linking an item, WCSwapBag | 297-311 | 1,111 | b bags |
| Auction house: no Auctionator driving, no typing into search, no favorites, WCAHResults, WCAHBuy/BuyEach, WCAuctionPost and its verdict/margin rules, Auction tab, Prices tab, arbitrage evidence, price chart | 312-352 | 3,552 | b auction |
| Lock, mark, destroy | 353-357 | 574 | b bags |
| Profile is the player's terms; several conversations; add new callables to this list | 358-365 | 592 | a |
| `macro`, `press` (times), `reload`, no steps | 366-377 | 1,077 | a |
| Character file; gamepad bars; chord naming; '?' modifiers; StanceBar | 379-396 | 1,374 | a (379-384); b bars (385-396) |
| Layouts must keep every `reach` line reachable | 398-404 | 527 | b bars |
| `bar` step | 406-414 | 641 | b bars |
| `lua` step (416-419) and `module` step + WC engine API, messages list | 416-436 | 1,797 | a (lua, ~330); c (module) |
| Writing Lua: retail API, docs index, ImprovedForever notes, grep before calling, sandbox refusals, no Blizzard frames | 438-467 | 2,260 | c |
| `look` | 469-475 | 536 | a |
| `fresh` | 477-480 | 259 | a |
| Your machine: tools, build, install, restart, never kill | 482-493 | 934 | a (short) / c (build) |
| Every shell call needs a player-words description | 495-499 | 339 | a |
| Installing addons: maintainer checks, staging, no executables, addons.json | 501-517 | 1,287 | b addon installs |
| Restarting the game via /quit press | 519-521 | 242 | b |
| Never wait inside a turn; no background commands | 523-534 | 930 | a |
| Never act for the player | 536-539 | 217 | a |

- Rough totals from the table: every-request core ~10.8 KB (~2.7k tokens); code-writing ~5.5 KB (module 416-436 minus lua, 438-467, 144-150, provider authoring, 482-493 build part); domain material ~29 KB (~7.3k tokens).
- Structure: the step kinds are defined at 25-43 (chat, send), 366-377 (macro, press, reload, none), 406-414 (bar), 416-436 (lua, module) — [agent/rules.md](agent/rules.md). Lines 45-357 are one bullet list headed "Other things of ours agent code can call" (rules.md:45) that also holds game facts, bans, and plan methodology; its "Errands" bullet alone is 65 lines (72-136).
- Domain candidates and their always-loaded cost if made on-demand: errands/plans/routes/nav/pins 6.7 KB (~1.7k tok); auction+market 4.6 KB (~1.1k); professions+gear 4.5 KB (~1.1k); chat/links/whispers 3.6 KB (~0.9k); bars/wheels/layouts/buffs ~2.8 KB (~0.7k); bags 2.25 KB (~0.6k); alts/mail 1.7 KB; addon installs 1.3 KB; loot 0.9 KB; YouTube 0.6 KB; perf/fonts/misc ~1.4 KB.

### Inferences
- A request such as "whisper Mira hi" needs about 1-19, 21-43, 366-377 and the a-rows: roughly 12-14 KB of rules.md, not 46 KB.
- The 45-357 list mixes three kinds of content (APIs to call, methodology for multi-step planning, and bans learned from incidents); a split by domain would naturally keep each ban next to its API.

### Gaps
- Classification of each line is mine; borderline items (recorders, integrations) were assigned by reading, not by usage logs. Which topics requests actually touch was not measured (no transcript analysis here).

## Q2. CLAUDE.md and profile.md: who needs what

### Takeaway
Nearly all of CLAUDE.md (45,178 B, ~11.3k tokens) is developer material; a gameplay request needs none of it beyond facts that rules.md already restates, and code-writing requests need mainly "Rules for game code" (413-550, ~10.8 KB). profile.md (13,293 B, ~3.3k tokens) is roughly half universal player terms and half domain- or development-specific (UI look, keybinding policy, hardware, Polestar fork, release process).

### Cited Findings
CLAUDE.md by section (chars, who needs it):
- 1-26 intro, API-first, screenshots, "a replacement removes what it replaces", PLAN.md: 1,511 — mostly dev; API-first/screenshot rule duplicated in profile.md:87-89
- 27-38 "The player": 712 — product rules duplicated in rules.md:536-539, profile.md:15-16
- 39-249 "Shape" (crates, src/, addon/ per addon, modules/): ~17.8 KB (39-54: 1,096; 55-64: 767; 65-90: 2,166; 91-244: 13,459; 245-249: 360) — dev; useful to code-writing only as a map
- 250-268 art tools and docs/looks.md: 1,268 — dev
- 269-315 Running it (run, start, never kill, restart, doctor, commands): 3,497 — dev; "never kill", restart duplicated in rules.md:488-493
- 316-365 The channel: 4,675; 366-384 Changing the channel: 1,223 — dev only (the agent uses the strip as described in rules.md:169-187)
- 385-412 The agent (how the agent itself is run): 1,960 — dev meta; "never wait inside a turn" duplicated at rules.md:523-534
- 413-550 Rules for game code (taint, protected buttons, focus, bags window, shared state, look before calling): 10,777 — c (code-writing)
- 551-574 Facts (gamepad slots, headset, dropped clips, names, integrations): 1,707 — slots/names/integrations duplicated in rules.md:35-36, 385-386, 153-156
- CLAUDE.md itself says it is read "because the in-game agent reads it on every request" and is "kept short" — [CLAUDE.md:5-7](CLAUDE.md); it is 45 KB, the same size as rules.md.
- CLAUDE.md says PLAN.md "lives in the source repository only: a release ships without it, and an agent without it works from the player's requests" — [CLAUDE.md:22-25](CLAUDE.md), i.e. CLAUDE.md already anticipates agents seeing developer files.

profile.md by range (chars, scope):
- 1-7 header 344 (stale: see Q3)
- 8-35 universal terms (controller first, never play, ask before restart, verify rules, never give up lookups, no behaviour change without yes, addon sources): 1,944 — a
- 36-71 UI look ("luxury addon", vines, slate, no hearts...): 2,552 — c (UI building only)
- 72-75 options built side by side: 306 — c/design
- 76-81 reload button rules: 438 — a
- 82-93 nothing opens itself, strip not a ping, API first, no dead stops, clean up freely: ~800 — mostly c
- 94-101 combat bars, never change macros: 581 — b bars/macros
- 102-126 keybindings, sticks, focus cycle, no paging, one focus: 1,806 — c (UI/feature design)
- 128-136 fights never stall; dungeon prerequisites as a route: 698 — a / b quests
- 138-147 character, chords, layout-rules pointer: 620 — b bars
- 149-169 setup (wheel slices, pad, minus tap, headset, GPU, speech engine, Polestar fork): 1,390 — mostly dev
- 171-182 Horde AH only, farms on top of questing, no favorites, profession plan is one route, scan reminders: ~900 — b market/professions
- 183-187 bags layout ban: 315 — c (UI)
- 188-189 auctions: 145 — b auction
- 190-194 Simple Controller releases: 369 — dev

### Inferences
- If CLAUDE.md were not auto-loaded for the gameplay agent, ~11.3k tokens would leave every request with almost no loss for gameplay; code-writing requests could Read CLAUDE.md's game-code rules (or a split-out file) on demand, as they already Read docs/taint-model.md.
- profile.md could keep ~4 KB of universal terms always loaded and move ~5 KB of UI-design terms into a code/UI skill and ~1.5 KB into market/profession skills.

### Gaps
- No measurement of how often gameplay agents actually draw on CLAUDE.md content (would need transcript grep for CLAUDE.md-only facts).

## Q3. Problems: contradictions, duplicates, stale rules, unreasoned rules, rules that should be code

### Takeaway
There are at least three live contradictions (relaunching the game, whether `look` offers a Reload in every conversation, options-to-pick vs the global "never present options"), several stale references (a "player profile" section that no longer exists, a "Tools tab" that does not exist, profile.md naming src/agent.rs as the rules), heavy triplication of core bans across rules.md, CLAUDE.md and profile.md, and a self-reinforcing growth rule ("add it to this list") that contradicts "never this list".

### Cited Findings
Contradictions
- Game relaunch: rules.md says answer with Quit and start a hidden PowerShell job that "launches the game through Battle.net (Forever's product code is wowf)" — [agent/rules.md:526-530](agent/rules.md); profile says "never launch it for them (2026-11-27): ... a notification on the PC says when it is ready and they launch it themselves" — [player/profile.md:17-19](player/profile.md).
- `look` and Reload: rules.md says with `look` "The player is offered a Reload button ... Do not add a reload step yourself when looking" with no slot qualifier — [agent/rules.md:469-475](agent/rules.md); profile says "`look` alone is not enough: only Main's look offers a button", every conversation must end with a `reload` step — [player/profile.md:76-79](player/profile.md); code: looking is Main-only — [src/requests.rs:123-150](src/requests.rs), and CLAUDE.md "Only the main conversation can `look`" — [CLAUDE.md:278](CLAUDE.md). Meanwhile agent.rs pushes a "reload" message for any answer with `look` and no button — [src/agent.rs:540-545](src/agent.rs) — so whether a non-main look gets a button is unclear from the text alone.
- Options: global rule 9 "Never present a limited set of options and demand the user choose from them" — [C:\Users\Sean\.claude\CLAUDE.md:30-33](C:\Users\Sean\.claude\CLAUDE.md); profile "draw many real options at once (six or more ...) and let them pick" — [player/profile.md:72-75](player/profile.md). (Different scopes, design art vs decisions, but nothing says so.)
- Where new callables go: "When you build something other agents should call, add it to this list (agent/rules.md)" — [agent/rules.md:363-365](agent/rules.md); vs a new capability "is a provider file ... plus its integrations/<AddOn folder>.md ..., never this list" — [agent/rules.md:163-167](agent/rules.md).
- Player-specific terms inside the every-player rules, against rules.md's own instruction that preferences go in profile.md "never in these rules" — [agent/rules.md:358-361](agent/rules.md): "Never use the auction house's favorites, for anything (the player banned it, 2026-11-20)" — [agent/rules.md:320-321](agent/rules.md) (also profile.md:176-177); "(the player, 2026-11-13)", "(the player, 2026-11-25)", "(the player, 2026-11-26)" — [agent/rules.md:79, 88, 188](agent/rules.md); Pawani/248201 and Warden's vs Prowler's — [agent/rules.md:210-211](agent/rules.md); Bountiful Harvest ranks — [agent/rules.md:261-263](agent/rules.md).
- Global developer rules apply to the gameplay agent too (if loaded): "REMOVING code is the top priority", "Before fixing any bug, ask why the architecture permitted it" — [C:\Users\Sean\.claude\CLAUDE.md:3-28](C:\Users\Sean\.claude\CLAUDE.md); these address a developer session, not a player's voice request.

Stale
- "The request's `== player profile ==` section (player/profile.md)" — [agent/rules.md:358](agent/rules.md); there is no such section: "the profile is in the agent's system prompt (agent.rs appended_prompt)" — [src/context.rs:81](src/context.rs), [src/agent.rs:208](src/agent.rs).
- "the rules in `src/agent.rs` and `CLAUDE.md` are the same for every player" — [player/profile.md:4-5](player/profile.md); the rules moved to agent/rules.md ("The agent's rules are data: agent/rules.md and agent/quick.md", commit 12dcfc7) — [src/agent.rs:320-321](src/agent.rs).
- "the Tools tab has its dropdown and a text size slider" — [agent/rules.md:151](agent/rules.md); the Companion window's tabs are Chat, Settings, Status — [addon/WowCompanion_Agent/Window.lua:11](addon/WowCompanion_Agent/Window.lua) — plus addon tabs Auction, Errands, Loot, Prices (grep of `AddTab(`); the font rows are on the settings page, section "Interface text" — [addon/WowCompanion_Fonts/Fonts.lua:161, 173](addon/WowCompanion_Fonts/Fonts.lua). The Tools tab came from commit 878ccb8 and is gone.
- "rules in a dangling sentence": "Only an errand with no place in the world (a level) goes without. Also / A deadline is ..." — [agent/rules.md:92-94](agent/rules.md) (edit residue).
- "Bags ... For now, read them live" — [agent/rules.md:198-200](agent/rules.md): "for now" with no condition for when it ends.
- CLAUDE.md's Shape omits two addons the rules depend on: WowCompanion_Loot (rules.md:258-269; addon/WowCompanion_Loot/LootData.lua:14) and WowCompanion_Market (rules.md:270-282, 344-352) — neither appears in CLAUDE.md's addon list ([CLAUDE.md:91-244](CLAUDE.md); grep for "Loot"/"Market" finds only LootReturn.lua at 233).
- rules.md's docs index (api-useful.md, signatures, api-1.60.1.txt, wow-ui-source, ImprovedForever notes) — [agent/rules.md:441-458](agent/rules.md) — omits docs/api-surface.md/.tsv, which CLAUDE.md names as the place to "Look before calling" with tiers for all 10,957 names — [CLAUDE.md:534-542](CLAUDE.md).
- Checked and present (not stale): every other API named in rules.md 45-357 that I grepped exists in addon/ (WCOpenTradeLink, WCAHBuy, WCAHBuyEach, WCAuctionPost, WCSwapBag, WCMailSend, WCMailTake, WC.Errands.Route/RouteText/Aim/Store/Edit/SetTracker, WC.BagsEval.Verdict/ForQuest/Cut/Worth/Rule/Mark, WC.Market.*, WC.LootData.Opening, WC.Alts.Count, nav `find` at addon/WowCompanion/Providers/Nav.lua:158, BAGS_FULL at addon/WowCompanion_Bags/MakeRoom.lua:49, pins providers at addon/WowCompanion/Providers/Pins.lua:14 and addon/WowCompanion_Pins/Provider.lua:16); files tools/chatshot.py, tools/plan.py, tools/gamedata.py, player/layout-rules.md, docs/third-party/ImprovedForever-notes.md exist. PricesTab.lua is in addon/WowCompanion_Agent/, not Market (rules.md:352 names only the file, so fine).

Duplicates (same rule in two or three always-loaded files)
- Never act/play for the player: [agent/rules.md:536-537](agent/rules.md) and again [agent/rules.md:538-539](agent/rules.md) (twice in a row), [player/profile.md:15-16](player/profile.md), [CLAUDE.md:32-33](CLAUDE.md).
- No AH favorites: [agent/rules.md:320-321](agent/rules.md), [player/profile.md:176-177](player/profile.md).
- Retail 11.x API behind 1.60.1: [agent/rules.md:438-440](agent/rules.md), [CLAUDE.md:541-543](CLAUDE.md).
- Never call blind / one blind call crashed the client: [agent/rules.md:459-460](agent/rules.md), [CLAUDE.md:538-540](CLAUDE.md).
- Never open Blizzard frames / chat only in a box the player opened: [agent/rules.md:463-464](agent/rules.md), [CLAUDE.md:415-422](CLAUDE.md).
- Sandbox refusal list: [agent/rules.md:464-465](agent/rules.md), CLAUDE.md's last game-code bullet ([CLAUDE.md:547-550](CLAUDE.md)); actual list in code — [addon/WowCompanion_Agent/Sandbox.lua:175-191](addon/WowCompanion_Agent/Sandbox.lua).
- Never kill the companion / restart: [agent/rules.md:488-493](agent/rules.md), [CLAUDE.md:287-295](CLAUDE.md).
- Never wait in a turn; work past the turn is detached: [agent/rules.md:523-534](agent/rules.md), [CLAUDE.md:410-412](CLAUDE.md).
- Names are First Last: [agent/rules.md:35-36](agent/rules.md), [CLAUDE.md:568-569](CLAUDE.md), [player/profile.md:140](player/profile.md).
- Gamepad bars 181+: [agent/rules.md:385-386, 440](agent/rules.md), [CLAUDE.md:553-557](CLAUDE.md), [player/profile.md:96-97](player/profile.md).
- Integrations optional / listed by install: [agent/rules.md:153-156](agent/rules.md), [CLAUDE.md:570-574](CLAUDE.md), [player/profile.md:170](player/profile.md).
- Nothing class-specific ships: [agent/rules.md:234-235](agent/rules.md), [CLAUDE.md:96-98](CLAUDE.md).
- API first / screenshots only of our displays: [CLAUDE.md:8-13](CLAUDE.md), [player/profile.md:87-89](player/profile.md).
- Count materials with WC.Alts.Count, mail included: stated twice in rules — [agent/rules.md:205](agent/rules.md) and [agent/rules.md:251-253](agent/rules.md).
- Install addons only after a yes: [agent/rules.md:507-508](agent/rules.md), [player/profile.md:34-35](player/profile.md), [CLAUDE.md:34](CLAUDE.md).

Rules stated without reasons (sample)
- "Never empty `WowCompanionAgentDB.log`" — [agent/rules.md:293](agent/rules.md) (no why).
- "Sorting bags ... Only on their word, never on your own" — [agent/rules.md:295-296](agent/rules.md).
- "Never add a proc or passive" (to watched buffs) — [agent/rules.md:239](agent/rules.md).
- "Keep chunks small" — [agent/rules.md:467](agent/rules.md).
- "Prefer slots marked on screen, and empty ones unless they asked to replace" — [agent/rules.md:412](agent/rules.md).
- "Search Polestar's files or code ... Never" for places — [agent/rules.md:142-143](agent/rules.md) (reason is only in docs/history.md:811-812: round trips relearning Polestar's database).
- Most other bans do carry a dated incident; the incident-as-reason style is the norm in rules.md.

Rules that read like they should be code (violated repeatedly or enforceable)
- Never write coordinates in an errand's place ("a copied 0-1 point put the Crossroads 20 minutes away") — [agent/rules.md:91-92](agent/rules.md); but `WC.Errands.Add` still accepts `{map, x, y}` — [addon/WowCompanion_Errands/Errands.lua:437-440](addon/WowCompanion_Errands/Errands.lua). A refusal there would replace the prose.
- Count materials including mail: stated twice, with two dated failures ("2026-11-19; mail missed, 2026-11-28") — [agent/rules.md:205](agent/rules.md); tools/plan.py now does the counting — [agent/rules.md:251-252](agent/rules.md).
- Recipe sources never guessed (two dates, 2026-11-24, 2026-11-25) — [agent/rules.md:206-208](agent/rules.md); tools/gamedata.py is the code answer.
- Never hand plan.py's printed list as the order (crates handed in before buying, AH twice, 2026-11-29) — [agent/rules.md:255-257](agent/rules.md); "stops ... never ordered by you" (Booty Bay, 2026-11-25) — [agent/rules.md:108-110](agent/rules.md). Both could be enforced by plan.py emitting routed errands only.
- Vendor names, never ids, to the player (2026-11-29) — [agent/rules.md:211](agent/rules.md): checkable on `say`.
- No AH favorites: the sandbox already refuses all of `C_AuctionHouse` in agent Lua — [addon/WowCompanion_Agent/Sandbox.lua:183](addon/WowCompanion_Agent/Sandbox.lua) — so the prose matters only for `press` macros, which are not sandboxed.
- Never drive Auctionator's window from a `lua` step (cursor broken until reload, 2026-11-15) — [agent/rules.md:312-315](agent/rules.md): not in REFUSED_IN — [addon/WowCompanion_Agent/Sandbox.lua:186-191](addon/WowCompanion_Agent/Sandbox.lua).
- At most one press/reload: already code — [src/agent.rs:520-525](src/agent.rs) checks `buttons > 1`; the prose (rules.md:23-24) restates it.
- profession-plans.md's own admission: "The notes below did not stop the same mistakes coming back: each was a check nobody ran" — [agent/profession-plans.md:21-23](agent/profession-plans.md); the fix was a tool and a walk-through gate.
- Profile's "Every 'our rule' is verified first ... sends one independent agent to check" — [player/profile.md:20-27](player/profile.md): exists because a rule outgrew its measurement (the Settings-list rule), i.e. prose rules drift.

### Inferences
- The class of problem (rule 7 of the user's global file): one always-loaded prose file per audience, edited after each incident, produces triplication and drift because nothing ties a rule to the code it describes. Rules that name an API live far from that API; when the API changes (Tools tab, profile section) the rule goes stale silently.
- The "add it to this list" instruction (rules.md:363-365) is the structural cause of rules.md's growth; a per-domain file owned next to each addon (as integrations/<folder>.md already are, loaded by install) would stop it.

### Gaps
- Did not verify whether a non-main conversation's `look` currently yields a working Reload button in game (code paths suggest the `reload` message is pushed regardless of slot: src/agent.rs:543-544; the watcher is Main-only: src/requests.rs:123-160).
- Did not check every one of the ~100 names in rules.md; grepped ~60.

## Q4. Fixed context per request, and the split if topics were on-demand

### Takeaway
Fixed text per request is ~107 KB (~26.7k tokens): rules.md 11.5k, CLAUDE.md 11.3k, appended profile 3.4k, global CLAUDE.md 0.5k, on top of tool definitions and Claude Code scaffolding (37.9k tokens measured for the whole prefix on 2026-11-13, before both files grew). A core-plus-skills split would bring a typical gameplay request to roughly 4-6k tokens of rules text.

### Cited Findings
- rules.md 46,031 B (~11.5k tok); CLAUDE.md 45,178 B (~11.3k); profile.md 13,293 B, appended file 13,694 B (~3.4k); quick.md 1,233 B; global CLAUDE.md 2,171 B (~0.5k) — `wc -c` today.
- Whole prefix with the 12 tools measured 37.9k tokens on 2026-11-13 — [src/agent.rs:54-55](src/agent.rs).
- On-demand already: character file 47,267 B (~11.8k tokens if read whole; agents are told to read only needed sections — [src/agent.rs:213-217](src/agent.rs)); money.md ~1.4k tok; profession-plans.md ~2.1k; layout-rules.md ~1.6k.
- Quick gets the same rules.md + CLAUDE.md + profile, plus quick.md, though quick.md forbids research, builds, modules and installs — [agent/quick.md:5-7](agent/quick.md). So Quick (meant for speed, Sonnet, 12 turns) carries the full ~27k tokens of fixed rules text.
- Request latency is dominated by model turns ("1 round trip 6 s, 2 17 s, 3 31 s; about 80 tokens a second, mostly thinking"), median 44 s over 567 requests — [docs/history.md:806-811](docs/history.md).

Projected split (from the Q1/Q2 tables; tokens ~chars/4):
- Core, every request: rules.md core ~10.8 KB (~2.7k) + universal profile ~4 KB (~1k) = ~3.7k tokens.
- Domain skills (loaded only when relevant): errands/routes/nav ~1.7k; auction+market ~1.1k (+ money.md 1.4k already gated); professions+gear ~1.1k (+ profession-plans 2.1k); chat/links ~0.9k; bars/wheels/layouts ~0.7k (+ profile bars ~0.3k + layout-rules 1.6k); bags ~0.6k; alts/mail ~0.4k; addon installs ~0.3k; loot ~0.2k; video ~0.15k.
- Code-writing skill: rules.md c-rows ~1.4k + CLAUDE.md game-code rules ~2.7k + profile UI terms ~1.3k ≈ 5.4k tokens, plus whatever of Shape is wanted.
- Developer-only, never needed by the gameplay agent: CLAUDE.md minus game-code rules ~8.6k tokens; profile dev items ~0.5k.

### Inferences
- A "whisper / link / price check" request would carry ~4.5-5k tokens of rules text instead of ~27k; a profession plan ~8-9k (core + professions + money + plan gate); a module-writing request ~9-10k.
- Prompt caching probably absorbs much of the per-request cost of the fixed prefix, so the main benefit is attention (rules competing for relevance), not money; the record of repeated violations (Q5) is the stronger argument.

### Gaps
- No measured token count of today's prefix (would need one `claude -p` run with `--output-format json` usage fields). The 4 chars/token estimate is rough for this prose; real counts could differ by ±20%.
- Whether Claude Code's skills mechanism is usable here: `Skill` is deliberately excluded from TOOLS ("the skills are office documents, browsers and the like") — [src/agent.rs:53](src/agent.rs). An on-demand split would either re-enable Skill with project skills, or keep the existing "read agent/<file>.md before X" gate pattern (rules.md:204, 206).

## Q5. Past failures that point at the agent ignoring or missing a rule

### Takeaway
The record is mostly kept inline as dated incidents in rules.md and profile.md; at least five failure classes recurred after a rule already existed (mail not counted, recipe sources guessed, plan order not routed, layout suggestion repeated, things changed unasked), and the project's own response has trended from more prose toward tools and gates.

### Cited Findings
Recurring after a rule existed
- Materials in the mail missed twice (2026-11-19, 2026-11-28) — [agent/rules.md:205](agent/rules.md); commits 148e32d "Rules: count materials with WC.Alts.Count, mail included", 9ee0d00 "rules: plan.py does not count alts yet", 105b86c "plan.py: count every character's materials".
- Recipe sources guessed (2026-11-24, 2026-11-25) — [agent/rules.md:206](agent/rules.md).
- Profession-plan mistakes: "Each line is a mistake the player had to catch (2026-11-24/25)" and "The notes below did not stop the same mistakes coming back" — [agent/profession-plans.md:3-4, 21-23](agent/profession-plans.md).
- Bags layout suggestion: "banned for good: 'you always suggest this'" (2026-11-27) — [player/profile.md:183-184](player/profile.md).
- Plan order: guessed order skipped a Booty Bay turn-in (2026-11-25) — [agent/rules.md:108-109](agent/rules.md); then plan.py's printed list used as the order, AH twice (2026-11-29) — [agent/rules.md:255-257](agent/rules.md).

Single incidents that produced a rule
- Coordinates copied into an errand (2026-11-26) — [agent/rules.md:91-92](agent/rules.md).
- Gear plan skipped an area's quests, sent through elites (2026-11-26); quest chain follow-up missed (2026-11-27) — [agent/rules.md:119-127](agent/rules.md); commit aff1cce.
- Writ choices by price alone (2026-11-25) — [agent/rules.md:131-134](agent/rules.md).
- Favor ticker in a `lua` step died at a reload (2026-11-26) — [agent/rules.md:188-194](agent/rules.md); commit 499d249.
- GearQuest compare armor bug used (2026-11-29); bear plan with vendor ids, missed Favor patterns, alt leather, earlier plan (2026-11-29) — [agent/rules.md:210-211](agent/rules.md); commit 105b86c.
- Layer swap confused with World Refresh (2026-11-25) — [agent/rules.md:231-233](agent/rules.md); the Refresh macro rewritten unasked — [player/profile.md:99-101](player/profile.md).
- Auctionator window driven from Lua, cursor broken (2026-11-15) — [agent/rules.md:312-315](agent/rules.md); commit 37da695. Typing into Blizzard's search box tainted the results (2026-11-15) — [agent/rules.md:316-319](agent/rules.md); commit d2f5937.
- Waited for the player inside a turn: "ten minutes, then a timeout" — [agent/rules.md:523-526](agent/rules.md).
- Combat camera module installed unasked (2026-11-13) — [player/profile.md:31-33](player/profile.md).
- A global key binding proposed for the chat box (2026-11-28) — [player/profile.md:106-108](player/profile.md).
- "the agent once proposed a 'first release' at 0.2.5" — [player/profile.md:193-194](player/profile.md).
- A rule extrapolated beyond its measurement (Settings-list dropdowns) — [player/profile.md:20-27](player/profile.md); commits 0752ca7 "the focus bans scoped to what was measured", b7991dd "drop the unproven claim that addon lists fail the cursor".
- Web lookup given up when a fetch missed Wowhead comments (2026-11-20) — [player/profile.md:28-30](player/profile.md).
- Harness failures (not rule-ignoring): out of steps until "continue"; a background command woke a finished turn and replaced the answer twice — [docs/history.md:530](docs/history.md); 70 in-request compactions, Polestar relearned per request, 49 failed reads waiting on timeouts, 17 deferred-tool round trips — [docs/history.md:806-814](docs/history.md); old character copies filled L1 to 940k tokens — [docs/history.md:631-641](docs/history.md).
- Other rule-adjusting commits from `git log --oneline -300 | grep -i -E "rule|agent|again|wrong|mistake"`: 1113b60 "a timed-out web page is not fetched again (missed from 28d95b6)" (later made a hook: 5424a77 "History: the fetch hook, not a rule"), 6ef35e3 "seller names are the modern auction house's", fad8cd6 "what a replicate scan's listings hold on Forever", 7e5528f "the money gate before advice that spends or values gold", dbd06c2 "WCMailSend for agents".

### Inferences
- The pattern: a dated prose rule is added after each mistake; when the same mistake returns, the project converts it into a tool (plan.py, gamedata.py, nav.find), a hook (fetch), or a gate file read on demand (money.md, profession-plans.md). 5424a77 states this outright for one case ("the fetch hook, not a rule").
- Several outstanding prose-only rules have an obvious code home (errand coordinates in Errands.lua's checkPlace; Auctionator calls in Sandbox REFUSED_IN; vendor-id-in-say and plan order in plan.py's output).

### Gaps
- docs/history.md records harness and channel incidents in depth but few agent-behaviour incidents; most are only in rules.md/profile.md parentheticals. Transcripts (%LOCALAPPDATA%\wow-companion\runs\, Claude Code session logs) were not mined, so the frequency of each violation is unknown.
