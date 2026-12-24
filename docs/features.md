# Features

What WoW Companion does, as a player meets it. SHIPS: in the release (`packaging/shipped.ps1`; each release lists it in SHIPPING.md).
NOT SHIPPED: this PC only. DEV ONLY: for the developers.

## Talking to it

- **Push to talk** (SHIPS). Hold Talk for Main or use one of five voice shortcuts. Repeat a shoulder to browse tabs. Release Talk to send the locally transcribed text to the conversation on the board. The answer arrives in game.
- **Conversations** (SHIPS). Create, rename, reorder, archive and restore tabs in Chat. In **More → Conversation → Model**, choose Claude (default), Gemini (`agy`) or Codex for that conversation. The choice applies to the next request. Each engine resumes its own thread.
- **Cost.** Requests use the account signed in to the selected engine. Claude Code runs `claude -p` on your Claude subscription, with Opus at medium effort by default. If Claude reaches 60 turns, the companion can continue automatically for up to three more rounds (`TURNS` and `CONTINUES` in `src/agent.rs`).
- **PC access** (SHIPS). All three agents can run commands, change files and install addons with your permissions without asking first.

## Dictation

- **Dictation** (SHIPS, its own key: L1+R1 on a pad by default). What you say goes into the chat box you have open (or the next you open), no agent; works with the agent Off. The channel ring needs Simple Controller: Wheels, and the focused-text-box target needs Keyboard (both NOT SHIPPED).

## The Companion window

- **Window** (SHIPS, `WowCompanion_Window`). Tap the talk button. Tabs: Settings (Status its last section), plus Chat (`WowCompanion_Agent`), Compendium (`WowCompanion_Compendium`), Counter (`WowCompanion_Counter`), and Errands (`WowCompanion_Errands`).
- **Chat tab** (SHIPS, `WowCompanion_Agent`). Transcript, queued and working messages with Cancel / Send now; triangle menu (`More`): Panels (when panel history exists), Conversation (Model, Compact, Rename, Voice shortcut, Hold to archive), Tabs (New conversation, Move, Restore archived), and Hold to start over.
- **Panel** (SHIPS, `WowCompanion_Panels`). Beside the chat, what the agent put there to browse and press: its actions, and a Reload UI when a reload is asked for.
- **Minimap status** (SHIPS). Coloured while the companion hears you, yellow without a mic, grey/red when not running.

## What agents can do in game

- **Steps** (SHIPS): chat lines, macros, button presses, bar placements, reloads, Lua, modules (`agent/rules.md`). The player always presses whatever casts, targets, moves, spends or sends.
- **Agent Lua** (SHIPS): runs out of combat in a sandbox that refuses deleting items, sending chat, trading, gold and leaving groups (`Sandbox.lua`).
- **Modules** (SHIPS): Lua files the agent writes into the release's `player/modules/`, which run at every load.
- **Wheels and bars**: the agent fills them through Simple Controller (NOT SHIPPED; installed separately).
- **Install other addons** (SHIPS): it vets an addon and installs it after you say yes; recorded in `addons.json`.
- **Map pins** (SHIPS, `WowCompanion_Pins`): places the agent names, on the minimap and world map.
- **Reading the game**: the export after a reload (character, bars, bags, macros, spells, recent chat, Lua errors), and live reads through the data strip, which the companion reads off the screen's bottom-right corner (`src/strip.rs`).

## Trading and the auction house

- **Market scans** (SHIPS, `WowCompanion_Market`). Scan on the Counter tab, your press (one in 15 minutes, the server's); every listing is saved, and Market is the one source of every auction price of ours. The companion copies each scan to `%LOCALAPPDATA%\wow-companion\market\` and keeps it forever (`src/market.rs`).
- **Prices in the Compendium** (SHIPS). An item's page: its price now, its usual band, how many leave a day, and its history as a chart; the Market list of what you hold and what moves.
- **Trading** (SHIPS, `Trade.lua`, `agent/trading.md`). Bid, buy, post, cancel and collect mail, each a press of yours, all in a trade record. The agent keeps a research journal (`wow-companion journal`, `player/journal-*.json`). What to buy, how many and at most at what mean price is an errand's (`bought = { item, count, limit }`), pressed from the Errands tab or its row in an agent panel; no other addon sits in the purchase path.
- **Auction posting from the bags** (SHIPS, `WowCompanion_Counter`). Counter tab: what is worth posting and why; posting length from sales evidence.

## Auction data from Blizzard

- **Blizzard API fetch** (SHIPS, opt-in). With your own develop.battle.net client entered in setup, the watcher (Start) runs `src/auctions.rs` (`wow-companion auctions`) every 5 minutes, game open or not, fetching each house once its snapshot is 15 minutes old: network to Blizzard, data deleted after 30 days. The secret is stored in `%LOCALAPPDATA%\wow-companion\blizzard.toml`.
- **Sales on tooltips** (SHIPS). Units gone at the floor in the last day (bought, or cancelled at the cheapest price that stayed; a commodity gone above a cheaper one is left out) and their median price; `src/auctions.rs` writes `Sales.lua` into the game's AddOns folder.

## Bags and items

- **Item verdicts** (SHIPS). Each item gets a section (equip, quest, mats, auction, sell...); shown as sections in Simple Controller: Bags (NOT SHIPPED).
- **Make room** (SHIPS). With full bags while looting, names the cheapest thing to drop.
- **Bag swap** (SHIPS). Reshuffles items so a bag can be replaced (agent-invoked).

## Errands

- **Errand list and tracker** (SHIPS, `WowCompanion_Errands`). A to-do list the agents add to and the game ticks off, with a tracker and tab; route ordering and "take me there" use `WowCompanion_Travel` and `WowCompanion_Nav` (or Polestar when present); collect auction mail, take needed attachments and prepare outgoing mail from the errand's terms.

## Loot and farming

- **Loot tallies and tooltips** (SHIPS, `WowCompanion_Loot`). What your kills, skinning, gathering and fishing gave, read on the Compendium's pages (a creature's drops, an object's, a zone's, the Haul of a session or all time).
- **Farm ranking** (SHIPS, network). `wow-companion farm` ranks farms from your kills plus other players' kills on Forever (EG Link, CC BY 4.0), downloaded once.
- **Game data tables** (SHIPS, Rust, network). `src/items.rs` fetches the client's DB2s from wago.tools once per build.

## Data collection (Harvest)

- **Harvest journal** (SHIPS). Loot requires Harvest, so it installs even with the agent Off. By default it records gameplay, locations and character progress, including kills, loot, creatures seen, your route, vendors, trainers and quests (`addon/Harvest`). The companion copies closed journal chunks to `%LOCALAPPDATA%\wow-companion\harvest\` and leaves them in the game save, which keeps growing.
- **Harvest sharing** (SHIPS, off by default). In Setup, select one install, enter a contributor token and choose **Share selected install**. On game saves, the companion sends **all unsent chunks for that install, including earlier play, and future chunks** to the destination shown in Setup under CC BY-SA 4.0. **Stop sharing** disables further uploads.
- **Combat log** (SHIPS, on by default). A Harvest setting that turns on WoW's combat log file at every login; read by `wow-companion combatlog`.

## Settings and keys

- **Setup window** (SHIPS, `crates/setup`). Game folder, addon install, controller, mic, speech engine (downloads a Whisper model from Hugging Face or NVIDIA's streaming model from GitHub, under NVIDIA's licence), default Claude model or agents Off, Python check plus `pip install Pillow`, auction data, Harvest sharing, Start / Start with Windows, doctor, uninstall.
- **In-game settings page** (SHIPS). Set the talk and conversation keys by pressing them; feedback, speech engine, mic; changes apply live. Opened from the minimap button.

## Keyboard and mouse

- **Without a controller** (SHIPS). Controller "None": talk keys can be keys with modifiers or mouse buttons; the window takes the mouse, and right-clicking a tab opens its menu.

## Install, update, uninstall

- **Install** (SHIPS). Writes ~10 addons, 512 slot addons and bell sound files into the game's AddOns folder; a new install needs a full game restart.
- **Update in place** (SHIPS). `wow-companion restart` moves the running companion and the tray watcher to a new build. The companion drops no request: it waits until speech is finished and the talk button is released. The watcher finishes the work it is in the middle of (an auction fetch, a combat log read, a commit) and the new one begins only once the old one has gone, game open or closed; its icon goes and comes back. For both, the old one stays if the new one does not come up. After an update from a checkout, `wc-dev install` asks for this itself, so only `/reload` is left to do; with no companion running, the next start uses the new build.
- **Uninstall** (SHIPS). Removes our addon folders, their saved data in WTF, `%LOCALAPPDATA%\wow-companion`, and the autostart entry; agent-installed addons only if you ask. The release folder stays (`crates/settings/src/changes.rs`).

## Background behaviour

- **Watcher and tray** (SHIPS). With Start with Windows (HKCU Run key) a tray process waits for Wow.exe, starts the companion hidden, stops it when the game closes, and restarts it after a crash (at most 3 times in 10 minutes). It also fetches auctions, reads the combat log, commits player data and runs the player's extensions, always on the installed build (**Update in place**).
- **While running**: a heartbeat file swapped every 4 s, the inbox rewritten at each send, screen-corner capture plus a 2x2 always-on-top window (`src/composited.rs`), Blizzard fetches if set, idle compactions.
- **Save backups** (SHIPS). Every save of our addons copied (last 10 per file); `restore-save` puts one back.
- **Logs**: `companion.log` (rotated), `audit.log` (every request, words heard and message sent; 8 MB cap), `crash.log`.

## Privacy

- **On your PC.** Speech recognition runs locally. The companion stores logs, loot and market archives locally. Harvest uploads are off unless you enable [sharing for an install](#data-collection-harvest).
- **Agent requests.** Your words, player profile, findings and conversation notes go to the provider selected for that conversation (Anthropic for Claude, Google for Gemini, OpenAI for Codex). The agent can also read files and send their contents, including your character export, bags and recent chat lines, to that provider.
- **Other network use.** Agents can search the web and fetch pages. The companion also downloads models, Python packages and game data, and calls Blizzard's API if you enable auction data.

## Not shipped (this PC only)

Simple Controller suite (Bars, Wheels, Keyboard, Bags, Spin, Interact, QuickCast), `WowCompanion_Buffs`, `WowCompanion_Fonts`, `WowCompanion_Interact`, `WowCompanion_Alts`, the player's modules and `player/` files.

## Developer-only

- **Commands**: `tell`, `note`, `think`, `reflect`, `context`, `strip --send`, `transcribe*`, `pads`, `formats`, `speakers`, `voice` (`src/main.rs`).
- **YouTube overlay** (`video`, `src/video.rs`): in the exe; no shipped addon opens it.
- **FocusLog** (`player/addons/WowCompanion_FocusLog`, installed by hand): the controller focus record of our windows.
- **Shipped dev tooling in game**: Perf profiler (always on, spikes saved to `WowCompanionDB`; the agents measure their Lua with it), TaintAudit. Shipped tools: `wow-companion perf`, `wow-companion taint-audit`, `wow-companion audit`, `wc-dev.exe` (Lua syntax, globals and rules).

## Decisions before shipping (the player, 2026-12-02)

1. **Agent has unrestricted PC access** and can rewrite the companion itself (`--dangerously-skip-permissions`, cwd is the release). Decided: the friend agrees; a permission design is a later task.
2. **Harvest records play by default, even in dictation-only installs** (Loot requires it), including the map path. Harvest drops closed chunks once the Compendium verifies its checkpoint and, when Link is installed, the PC confirms its copy.
3. **Standing scan errand** (`Remind.lua`, four fixed daily slots for L2's day-night study). Decided: does not ship; removed (Blizzard's hourly data covers the study).
4. **"Conversation tab looks" button** (`ConvTrial.lua`). Decided: does not ship; gone with the pick (round 7's M2, 2026-12-02).
5. **Claude usage**: Opus by default, up to 4 x 60 turns a request, idle compactions. Decided: the player warns the friend (smaller plan).

Also decided: Perf stays (the agents measure their Lua with it, `agent/code.md`); FocusLog becomes developer-only; each of our own addons carries its agent note in its own folder, so the Buffs and Fonts notes no longer ship without their addons (`integrations/` keeps other people's addons only). The trading rules' `player/findings.md` is fine: a friend's agents start it from his own play.
