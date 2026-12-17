# Lua Addon Rules (`addon/`)

Loaded automatically when working on `addon/`. See root `CLAUDE.md` for global rules and `docs/ui-style.md` for UI design.

## Rules across the parts
- **One addon per job** (original split in `docs/proposals/addon-split.md`), all under one collapsible entry in
  the AddOns list (`## Group: WowCompanion`). Files share nothing local and talk through
  globals (`WC`, `WowCompanion_*`) and the bus (`WC.Send`, `M:On`); each addon owns its saved
  table, made by `WC.Saved` at its load.
- **Install and the release lay down the companion's addons (the `## Group: WowCompanion`
  ones) and what they require** (`## Dependencies`, `## RequiredDeps`, transitively;
  `install::companion_addons`, mirrored by `packaging/addons.ps1` and held to it by a test).
  What install wrote is its ledger, which is what uninstall removes. The Simple Controller
  suite, Buffs and Fonts are installed by hand and never ship with the companion: what of ours
  uses them takes them as optional integrations (OptionalDeps). With the agents off (the setup
  window's agent "Off", `agent = "off"`) install leaves out the Agent and every addon that
  requires it; in the game, no Agent (it calls Link's `WC.Conversations.Serve` at load) means
  every talk press is dictation.
- **Nothing class- or player-specific ships** (no default wheels, buffs or layouts): it is made
  per character on request or read from the game.
- **Module separation** (the player's rule: "keep module separation clean, no cyclic
  dependencies, no dependencies that we could cleanly have without"): an addon reads only
  addons its .toc names (OptionalDeps when it works without), other authors' too; another
  addon's saved table is never read, only its API; one hears an addon that needs it only on the
  bus or through a registry it offers (`WC.Window.AddTab`, `WC.Export.Section`); no cycle
  among ours, and no declared addon left unused. The same holds for `src/`'s modules (each
  names what it uses; no glob of the crate root) and `tools/`' imports (no cycles; a tool
  imports another for more than a constant). `wc-dev check-deps` holds all three
  (`--graph` prints them); what it still finds is listed once, `tools/deps_known.txt`, each with
  what removes it, so the list only shrinks. The same check holds the file boundaries
  inside each hand-written addon. `tools/seams_known.txt` records forward references
  by file pair, shared state by symbol and participating file, and cycles by component.
  Fix new facts and delete resolved lines. Compendium model dependencies on UI always fail.
- **A file of ours runs a second time as it ran** (`wow-companion dev-load` runs a changed file
  again in the running game): what it builds at load that outlives the run (a registry, a listening
  frame, a hook, state a load event or another file filled) is kept in its published table or
  `WC.Kept(name)` (Engine.lua's header), never made anew. `python -I tools/guard.py tools/load_all.py --again`
  holds it and writes `tools/dev_load_refused.txt`, the files dev-load refuses, each with why; the
  list only shrinks.
- **Every save file of ours stays loadable**: the game reads a save file back as one Lua 5.1
  chunk of at most 262,143 distinct constants and past it loads none of the file. `WC.Saved`'s
  guard (Engine.lua) counts each addon's save at logout, says so past half, asks the addon's
  shrink past three quarters (`WC.Saved(addon, global, shrink)`), then a problem.
- **Our windows' lists**: every stop in a list is one of the list's things, and a press never
  changes the list in place: a group is never a row, no heading the cursor lands on, nothing
  that opens or closes. Ask what the group is to the player: a set they pick one of is a level
  (cross in, circle back: a stack of places, `WC.Nav`) or, few and fixed, a view
  (`Style.Chips`); a property of rows they read through is their order and a label between
  runs (never a stop); a part of one thing is a section of its page. A tree only where the
  game's own screen for that data is one, built as Blizzard's is. **One cursor**: the lit row
  is the only cursor and cross only ever presses it. A new shape is a new part in Style.lua
  first, agreed, never an improvisation inside a tab. Words on a tool page come in three sizes
  (`Style.FONT`: title, row, caption), nothing smaller. **How a page of ours is built** (the
  window, every Style part and when, the keys, the mouse, words, colour, presses, what outside
  builders got wrong) is `docs/ui-style.md`, for anyone building UI; `python -I tools/guard.py tools/preview.py
  <tab>` shows a worktree's work in the running game and puts it back.
- **Input mode is WoW's own** (`WC.Mouse()`: `C_InputInterfaceStyle`, read, never set). Off,
  our windows are clicked, one rule on every tab (the player, 2026-12-08; a tool page's is
  `ToolMouse.lua`, the Compendium's `BookTab.lua`): a row is a thing, a door (its chevron) or a
  command; a door or a command is a button, never selected: the pointer on it lights it with the
  lamp and its details show it, one click goes in or acts (the player, 2026-12-09); a thing is
  selected by a click and stays lit, the pointer on it lights it only faintly, its verbs are named buttons at the foot of its details (Open first where its details do not hold
  all of it, or a double-click), the same in its right click's menu; a page's verbs in the header
  band. No pad glyph, legend, hold or stepper; the talk and chord buttons work in either mode.
- **The player's buttons have no names on the PC**: the companion's keys (`talk`, and each
  voice shortcut) are set by pressing them on our settings page in the game, stored as
  what was read plus WoW's names, and the held chord with the most buttons picks the
  conversation (`Keys::pick`, and Pad.lua in game). Which bits are buttons comes from the pad,
  never a guess.
- **Speech: two engines, both kept, or none** (the player's rule: Whisper is more accurate,
  streaming much faster; `speech=whisper|streaming|none`). With none no engine loads and no mic
  opens: requests are typed.
- **The agent's modules** are files in `player/modules/`, one `<Name>.lua` each: a `module`
  step writes the file (`src/modules.rs`), which regenerates the Agent's `Modules.lua`
  (gitignored) and runs it at once. The file is the only copy: deleting it removes the module
  at the next /reload.
- **Art is drawn by tools (`tools/art/make_*.py`), and every round shown to the player is committed
  before the next is drawn**: a tool clears its old textures only through `tools/art/artout.py`,
  which refuses to delete anything uncommitted. One line per round goes in `docs/looks.md`
  (options, pick, commit); the looks not picked leave the working tree after the pick and are
  fetched back from that commit when wanted. A tool used only for a trial is committed with it
  and removed after.
- **The Compendium keeps observations separate from references**. Harvest journals IDs and
  numbers only (no names, text, chat, character, realm, account or guild), every read of the
  game through `H.Read`, where a hidden value is unknown and counted, never 0. A creature a player
  controls is never journaled. Harvest mode never touches a targeting setting. A creature's place
  comes from Harvest's records alone, never a database's spawn (Places.lua). Other players'
  records (EG Link, Drop Tables) are claims beside Harvest's, never folded into them, and the
  Compendium labels unverified reference facts wherever they fill gaps. Reference points
  stay out of Places and Fused, and never enter counts or rates. In Harvest_Checklist
  every read of another addon is `Sources.lua`'s and every read of the game is `Game.lua`'s: what
  the game hides is unknown (nil), never compared, joined or indexed (`wc-dev luarules`'s
  game-read rule).

## Facts about the game and this kind of setup
- **Gamepad bars are slots 181–272**: top 181–184 (d-pad alone), left 185–192 (L2), right
  193–200 (R2), bottom 201–208 (L2+R2), the in-form page 265–272 stands in for the bar
  `GamepadStanceBarOverride` names (3: R2), extra action 397. On every bar, buttons 1–4 are
  d-pad left/up/right/down and 5–8 the face buttons (square/triangle/circle/cross; X/Y/B/A on
  an Xbox pad).
- **The headset is in the profile.** A Bluetooth headset's hands-free link can be 8 kHz and
  hiss whenever audio plays; push-to-talk feedback is then rumble, with beeps off
  (`cue=hands-free`), and the mic stays open since switching to hands-free outlasts a press.
- **Every dropped clip says why in the window**: too little audio, nothing heard, only Whisper
  echoing its prompt.
- **Names are first and last** ("First Last"; `UnitName` gives only "First"). The addon
  resolves a spoken name for whispers.
- **Other addons are integrations, optional**: `integrations/<AddOn folder>.md` holds what we
  know of another author's addon (API, terms) as the stock addon is; an addon of ours (the
  Simple Controller suite, Buffs, Fonts, the player's own) carries its note in its own folder,
  `Agents.md`, so the note goes wherever the addon goes; the agent is given only those whose
  folder is installed (`integrations` in context.rs). Our code guards every call
  (`if Polestar then`, pcall) and works without them.

## Rules for game code

@../docs/game-code-rules.md
