# The plan

The shared to-do for everyone working on the companion: the player, the in-game
agent, and any other session. Whoever finishes an item removes it (its commit says
how it went); whoever learns something that changes the order says so here.
CLAUDE.md is the truth about how things work; this file is what we do next.
Started over on 2026-11-11 (the player: "clean slate the plan").

## The player's standing terms

They outrank any item below, and live in `player/profile.md` (sent with every
agent request). One more, for whoever works on the companion itself:

- **Don't reinvent what Claude Code already has.** The agent is Claude Code; give it
  tools and instructions. Write code only for the channel, the pad, the voice, and
  fences that must hold whatever the model decides.

## Who does what

The in-game agent owns day-to-day work, features and code alike. A second session
(in a terminal) works on the companion itself when asked, and before touching
anything checks that no request is in flight (`doctor`'s agent line). Two writers
on one file is how replies got lost.

## Next, in order

1. **The bags' layout, top of the player's list** (2026-11-27: "it breaks in all
   kinds of different ways when my bags get full"). Cause, read in Bags.lua's
   layout: Blizzard's grid wants every short row above every full one, so each
   section's last row is filled out with empty slots; with the bags full there are
   none, every section ends short, and the sort lifts each section's tail to the
   top, away from its title. What the grid allows (UpdateGrid): columns by the
   cursor anchor's X, each column's cells counted without gaps, bottoms aligned
   (height compensation, ContainerFrame.lua), so any column with a hole above its
   bottom misnumbers. Sections running on with one short row is banned by the
   player, and vertical strips looked bad (profile). So the grid goes: the bags'
   own window of ours, protected, on GamepadBaseDialogTemplate (it keeps the
   controller in a fight, measured 2026-11-26/27), with SmartNavigation's plain
   directional movement, which follows the cells as drawn, any layout. Measure
   first: Blizzard's item buttons in it using items and opening their menus by the
   cursor, in and out of a fight. Jump overrides do not help: set by our
   code they read insecure, and SmartNavigation refuses them in a fight
   (navOverride), besides being state on Blizzard's buttons.

1. **rc2 for the friend** once the in-game UI is a little better (the player,
   2026-11-12). Built and tried since rc1: the companion's settings in game
   (docs/proposals/settings-in-game.md), hot settings, the game kept composited
   while the screen is read, requests that outlive a restart (src/runs.rs).

- **What is left of Polestar's private-server data, for the player to rule on** (2026-12-05,
  after our code stopped reading its databases, player/research/polestar-data-loss-2026-12-05.md):
  (a) the arrow's planner, `nav.travel` and `nav.jumps` (Errands' routes and times): its lifts,
  portals, class teleports and inns are placed from private servers' databases (Polestar's
  THIRD_PARTY.md); (b) gear judging (`gear.upgrade`, the bag window's upgrades): Polestar's
  scorer was dropped (its armor penetration weighs a table from a private server's database), and
  nothing provides it. A clean planner would be ours: our walking maps (WowCompanion_Walk), the
  client's TaxiNodes, the flights' routes and timings other players and Harvest recorded.

- **Redesign the offered button** (the player, 2026-11-15: "we really need to redesign the whole button offerings thing"). One button per answer made a change that needs a /reload and the button that uses it two turns: the buy button came before its Reload, raised a Lua error, and had to be asked for again. And a two-press button (WCAHBuy: price, then buy) showed its price only as a toast the player never saw: the first press looked like it did nothing. The button itself should show what the next press will do.

- **Fix a few of Blizzard's controller UI bugs in Simple Controller's core** (the
  player, 2026-11-29: "we're just gonna fix a couple UI things"). Census and
  complaints in docs/research/controller-census.md and controller-complaints.md.
  Done: the gear set list (GearSets.lua). Next: the icon picker
  (IconSelectorPopupFrameTemplate: with the controller, no OK/Cancel and the icon
  grid unreachable; the macro form, which the player cares about, the gear set
  form, the bank and guild bank tab forms): a picker of ours beside theirs, saving
  through the game's own calls, looks drawn side by side first. Pets, totems and
  the rest of the list: not wanted for now. Designed: docs/proposals/icon-picker.md
  (four things to measure with the player at the form, then looks).

## Later

- **Verify service NPCs & deemphasize Baseline before public ship** (the player, 2026-12-14):
  `Compendium_Baseline` currently fills Home's Nearest grid as unverified `? <yd>` fallbacks
  (e.g. Silithus Innkeeper Calandrath) so core services don't appear missing (`--`) while
  Harvest/EGLink coverage is incomplete. Before shipping broadly, audit and manually verify
  remaining unverified service NPCs (innkeepers, bankers, auctioneers, flight masters, trainers,
  repair vendors) in play or via updated EGLink packs, then deemphasize/demote Baseline data
  more strongly in user-facing UI.

- **Creatures in dungeons** (the player, 2026-12-11: "important"): today the Compendium shows no creature maps in instances (it discards Harvest's instance positions; Blackrock Spire has no UiMap in the client). What exists: the combat log gives exact creature world positions inside instances (synced and proven, S:\wc-think\combatlog-synceport.md) but no height; DungeonNav (All Rights Reserved: called as an integration, never copied) exposes `DungeonNavLocator.Get()` (x, y, height, heading by triangulation) and `DungeonNavData[instanceID]` (floor height cuts, areas, floor art); Harvest's Height.lua solves the player's height the same way. First step: the player goes into a multi-floor dungeon and we read live what the game, DungeonNav and the log give there (the read is ready: S:\wc-think\dungeon-probe\probe.lua). Then: which floor a log position is on, and what to draw on.

- **Shared spawns** (the player, 2026-12-11): which creatures share spawn points. In Classic a
  spawn point is often one of n creature types; players rarely know it. Find them from Harvest's
  lives alone: lives of different creature ids placed at the same spot, never at once, one
  replacing another after a kill. Show on a creature's page the others its spots also spawn, and
  how often each. Measure first with the places-truth scorer (tools/sim_places.py), with a pool
  spawn added, before showing anything.

- **The walking maps' body measured in play** (the player, 2026-12-09): `tools/nav/surfaces.py`'s
  DROP (14.57 yd), STEP (1.6), HEIGHT (1.9) and SWIM (1.3) are starting values with no source of
  ours; each is replaced by a measurement: the smallest fall that did damage (Harvest), the steps
  up and the room the player's walked points show, the water depth they swam at.
- **Cheapest path to a profession level** (the player, 2026-12-08: "eventually"):
  show the cheapest recipe/step to gain a profession skill point in game using
  live AH prices and owned mats, with a direct handoff to Buy Errands.
- **Waylaid Crates & Craftsman's Writs ranker with buying** (the player,
  2026-12-08: "eventually"): rank crates (cost per Merchant's Favor, counting
  crate + cheapest fill goods) and writs (cost per rep point + customer zone),
  and wire it into Counter/Errands so it also lets the player buy all the
  needed pieces.
- **Verify and aggregate Disenchant recording** (the player, 2026-12-08):
  `Harvest/Windows.lua` already watches spell `13262`, but there are zero live
  records yet — confirm on Forever that `GetLootSourceInfo` +
  `C_Item.GetItemIDByGUID` still resolves the disenchanted item ID at
  `LOOT_READY`, then tally `window == "disenchant"` in
  `WowCompanion_Loot/Loot.lua` so personal disenchant data is aggregated.
- **Ground targeting** (the player, 2026-11-29: "eventually"): the campfire and
  sleeping bag (24 reports, "you just have to aim weird"), then ground spells in
  general; the druid's Hurricane once trained gives a character to test on.
- **A proper release of the controller keyboard**, once the player has used it
  enough to like it (2026-11-29).

- **The chat wheel configurable** (the player, 2026-11-11: "eventually"): which
  channels and in what order, on the settings page, and/or paged like other
  wheels.
- **Fonts from the folder** (puntable): install generates the font list from
  `Fonts/`, as it does Modules.lua, so dropping in a .ttf is enough.
- **The game reaching the PC through its file opens** (the player, 2026-11-12:
  "we should test that at some point"): Windows' event tracing hears which files
  the game plays, with no screen read; could replace the command strip and some
  reloads. The test is in docs/proposals/etw-signals.md.
- **Bars on chords the player presses** (a player's ask, 2026-11-24): a paddle or
  stick click, alone or with shoulders and triggers, as a bar's chord, set by
  holding it on the bar's settings row. docs/proposals/pressed-chords.md.
- **Up-ranking in Edit Action Bars** (the player, 2026-11-24, not now): picking
  up a spell that isn't its top rank offers an "up rank" input in the editor's
  footer; nothing changes ranks on its own.
- **The agent's permission level optional, and its permission requests shown
  to the player** (the player, 2026-11-11: long term, not now).
- Reviews recur (docs/review.md); the first one's fixes are all in
  (`docs/reviews/2026-11-11.md`).

## Decided

- **Our niche: the most minimal, Blizzard-like controller addons** (the player,
  2026-11-23). Each does one thing, standalone, on Blizzard's own frames and
  templates; settings on one page in Options > AddOns, keys in Blizzard's
  Keybindings screen, filled with Blizzard's own editors. No menus, tutorials,
  loadouts or takeovers of what Blizzard's controller layer does (ControllerForever
  is the opposite). Simple Controller is their name (SimpleController_Bars, _Spin, _Wheels to come); Bars is the first; the keyboard and the wheels are
  candidates.
- **The data strip is the live game-to-PC path** (the player, 2026-11-10;
  replaces "no live pixel channel" of 2026-11-09): colour cells our code draws,
  read by the companion. Reloads stay the path for the full export.
- **Opus for every conversation by default**; a slot's engine and model are its own
  in settings.toml (`agent_cli_<key>`, `agent_model_<key>`).
- **Conversation slots stay general** (the player, 2026-11-10): never pre-assigned
  a job ("L2 is gear").
- **No relaunching the game from the PC** (2026-11-10). Measured in Battle.net's log:

  | Route | Result |
  |---|---|
  | `Battle.net.exe --exec="launch wowf"`, `launch_uid wowf`, `--uri="battlenet://wowf"` | selects Forever, never presses Play |
  | `Wow.exe` directly | asks to log in |
  | `Wow.exe -launcherlogin -uid wowf` | "unable to reconnect": the login token comes only from Battle.net's launch |
  | the Agent's local API, 127.0.0.1:1120 | 401 on every path, locked to Battle.net |
  | Battle.net's accessibility tree | not exposed (CEF), no Play button to invoke |
  | click Play | launched |

  The one working route is clicking Play, which is computer use on the player's
  screen: dropped. A detached relaunch script also died with the agent's turn;
  anything that waits for the player belongs in the companion.
- **Not wanted**: trimming the addon's memory.
- **Dictation goes where the cursor is** (the player, 2026-11-11): a text box
  other than chat with the keyboard focus (a mail recipient) gets the words as said, the
  auction search through the controller keyboard; otherwise the chat box on the wheel's
  channel. A chat line (dictation's, or an agent's chat step, which is chat
  only) goes into Blizzard's chat box the player opened, or waits for the next
  one they open; the send preview is gone.
- **Both speech engines stay** (the player, 2026-11-11): Whisper for quality,
  streaming for speed; the setup window's Engine choice is the switch.
- **Closed until seen again**: the invisible-focus bug (once, 2026-11-10).
