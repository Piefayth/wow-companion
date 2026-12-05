# WoW Companion

Voice and agent control for World of Warcraft: Forever, played on a controller.
Hold a button and speak, or type, and the PC side turns it into something done in game: chat
in the box, macros, bars, wheels, addon code, addons installed.

This file is what is true now, for the developers; the in-game agents never load it
(they read `docs/game-code-rules.md` when writing game code). **How each thing was learned is in `docs/history.md`**; when a rule
here looks odd, its story is there. **Get information from the API first** (the player's standing rule, 2026-11-10):
Lua in a `lua` step, and the export after a reload. **Screenshots are allowed to
read what our own code or an addon puts on screen**, to skip a reload: draw the
data in a frame of ours, take the shot (`tools/shot.ps1`), `Read` it. Reading the
player's screen for anything else needs their explicit ask. Looking never becomes
acting for them.

**A replacement removes what it replaces, in the same change** (the player,
2026-11-10): the old path, its bindings, settings, fallbacks and notes. Before
saying done, search for the old path's names and check the build against what was
agreed, not only that the new path works. (The send preview gained combat focus
and kept minus-to-send beside it; the player found it.)

**What we do next is `docs/PLAN.md`**, with the
player's standing terms. Read it before starting anything sizeable. It is the
developers' plan and lives in the source repository only: a release ships
without it, and an agent without it works from the player's requests. **What a
release ships is one rule, `packaging/shipped.ps1`** (package.ps1 copies by it); its
list is `docs/shipping.md`, written by `packaging/index.ps1` and never by hand (a test
fails while it is stale). Of `docs/` and `tools/` only what the agents are pointed at
or run (`$Docs`, `$Tools` there; a tool the agents' rules name, or one it imports, that
is missing fails a test); never this file or the Simple Controller suite.
**This repository is public**: `main` is the latest development, pushed to origin, and a
release is a tag on it (`git tag v<version>` and `git push origin v<version>`; the
workflow, `.github/workflows/release.yml`, builds the tag and makes the GitHub release).
Nothing private is ever tracked: it is the player's data, `player/` (a test,
`data::tests::the_source_holds_none_of_the_players_data`, fails on a tracked path under
it or a tracked file naming one of this PC's game accounts or characters).
**No private-server code or data, ever** (the player, 2026-12-04: "permanently ban all private
server code and data"; and on 2026-12-05 our code stopped reading Polestar's databases, whose Codex,
NPC data, guides' places and gear weights carry the Forever TrinityCore database, CMaNGOS and pfQuest
untagged: player/research/polestar-data-loss-2026-12-05.md; integrations/Polestar.md says what of
Polestar is still called, its arrow and its planner flagged in docs/PLAN.md): nothing from a server emulator or a private server's project
(TrinityCore, CMaNGOS and MaNGOS with their classic-db, VMaNGOS, AnoCore, AzerothCore, and
anything built from them) is fetched, imported, packed, ported, cited as a source or used to
derive a figure, whatever its licence. Facts come from what play shows (Harvest), other
players' records on the real servers (EG Link), the game client's own tables and Blizzard's
own UI and API. `data::tests::the_source_holds_no_private_server_code_or_data` fails on a
tracked file naming one of those projects.

## The player

**`player/profile.md` is this player's terms, preferences and setup**, sent with
every agent request. This file and the agent's rules are the same for every
player: a new preference goes in the profile, never here; what their own play
taught (their characters, house, class, the cases behind a rule) goes in
`player/findings.md`, a section per `agent/` topic file, and how their copies of
other addons differ from stock in `player/integrations-notes.md`. Their own addons
are in `player/addons/`, installed by hand. `player/` never ships, and is not in this
repository: it is **the player's data, a git repository of its own** (`src/data.rs`:
profile, findings, notes, journals, paper funds, the agents' modules, the agents' evals
in `player/evals/` (`tools/eval.py`: cases from the player's real requests, and their
results) and the developers' research in `player/research/`), which the
companion commits when an agent's run ends and the watcher every 5 minutes (tools run by
hand); every path to it is `data::dir()` or `game.DATA` (a test holds it). Product rules that hold
for everyone: never play for them (casting, targeting, moving, and the step that
spends or sends are their press); addons are vetted and installed only after a
yes; don't reinvent what Claude Code has. Everything works with a standard
controller's buttons (four face buttons, d-pad, two shoulders, two triggers, two
stick clicks, the middle buttons): paddles, back buttons and touchpads are
extras a player may use, never required (the player, 2026-11-11).

## Shape

- `crates/pad`: the controller over raw HID (DualSense and other HID pads;
  rumble is DualSense output report 0x02), and the keyboard and mouse buttons
  (`keyboard.rs`, `GetAsyncKeyState`, read whatever has the focus). Which pad
  this player has is in their profile; no pad (`pad=` unset, the setup window's
  "None: keyboard and mouse") is a keyboard-and-mouse player, whose feedback
  defaults to beeps. Which bits are buttons comes from the pad, never a guess: Sony's
  fixed layout (the Edge's Fn and back buttons too; Bluetooth's report 0x31 turned
  into it), the XInput word, else the pad's HID report descriptor
  (`descriptor.rs`). Buttons have no names on the PC: the companion's keys (`talk`,
  and each conversation's chord `l1` `l2` `r1` `r2` `quick` `say`) are set by
  pressing them on our settings page in the game (a pad button, a key or a mouse
  button, mixed in a chord as the player likes) and stored as what was read plus
  WoW's names (`talk = "9:0x10 PADSOCIAL"`, `talk = "vk:0x05 BUTTON4"`, `quick =
  "9:0x04+9:0x08 PADLTRIGGER+PADRTRIGGER"`); talk is one button, or one key held
  with Shift, Ctrl or Alt (`talk = "vk:0xa2+vk:0x50 LCTRL+P"`, bound in WoW as
  `CTRL-P`), and no chord holds any of its buttons (`settings_page::allowed`: talking
  would always pick it); the two pad layouts we know default
  to minus (Guide on Xbox), the shoulders, L2+R2 Quick and L1+R1 dictation; with no
  pad nothing is set until pressed. The held chord with the
  most buttons picks the conversation (`Keys::pick`, and Pad.lua in game).
  **Xbox pads go through XInput** (`pad=xinput`, `crates/pad/src/xinput.rs`): their
  state becomes a 4-byte report; Guide via `XInputGetStateEx`; rumble works.
- `crates/voice`: mic (`cpal`) and speech, its own crate
  so the CUDA build is not invalidated by edits elsewhere. **Two engines, both
  kept, or none** (the player, 2026-11-11: Whisper is more accurate, streaming much faster;
  `speech=whisper|streaming|none`, chosen in the setup window or on the game's settings
  page; unset is none): Whisper (`model=`, the model file, and the GPU backend the setup
  window chose) and the streaming engine (NVIDIA Nemotron via sherpa-onnx on the CPU, fed
  while the button is held; `stream_model=` its folder). With none no engine loads and no
  mic opens: requests are typed, the voice loop still reads the keys, and the talk
  button's hold does nothing.
  sherpa-onnx is linked as DLLs (its static build's C runtime clashes with
  Whisper's), so they sit beside every exe: the bin copy and the release copy them.
  Files: `lib.rs` (the push-to-talk loop), `mic.rs`, `transcribe.rs`, `stream.rs`,
  `cue.rs`, `bluetooth.rs` (the hands-free reconnect).
- `src/`: the helper, one job per file: `main.rs` (command dispatch, `run`'s
  wiring of the voice loop), `channel.rs` (the sender, the slots, the bells; one
  sender thread takes everything pending into one write and one bell),
  `inbox.rs` (the one inbox every slot reads, the mailbox's Mail.lua: the
  session's writes, numbered, and the ledger's lines and jobs),
  `message.rs` (every message to the game as a value, written as Lua in one place;
  a conversation `Line` is numbered), `ledger.rs` (every line until the game has
  saved it, and every job's state, on disk and carried by the inbox, which the
  game reads at every load; docs/proposals/ledger.md), `savedvars.rs` (the save file read as
  values), `requests.rs` (asking the agent, progress, auto-continue, cancels, `tell`),
  `jobs.rs` (each request's one state, forward only; a conversation's running
  jobs are its one run's and end together; cancels and replies race there; a
  clip's job is named to the game by `heard` when it is let go),
  `context.rs` (the export, Lua errors and integrations the agent reads),
  `session.rs` (the game's UI session, read once from Link's save: the inbox's writes and their bell set come from it; one watcher of it, `session::subscribe`, hands each new session to its subscribers on their own threads: the inbox made that session's (`inbox::settle`) and the idle bell sets emptied, a look resumed as a request, the save that landed kept (ledger, backups, Harvest, Market), the vocabulary the voice loop's prompts carry), `runs.rs` (an
  agent's run on disk, any copy follows it), `settings_page.rs`
  (the settings page's half here: `status` with the settings and the mics
  Windows lists, its `bind`/`set` commands; a change is written to settings.toml and the voice loop takes it between
  presses, `voice::change`, never a restart), `restart.rs`, `install.rs`, `agent.rs` (the agent; its
  rules are `agent/rules.md`), `bells.rs`, `heartbeat.rs`, `doctor.rs`, `modules.rs`; its life:
  `lifecycle.rs` (one companion at a time, clean exits, pause, two clients),
  `watcher.rs` + `tray.rs` (`start`: wakes it with WoW, the tray icon, Blizzard's auction data fetched always, `auctions.rs`, the combat log file read while the game runs, `combatlog.rs`),
  `crash.rs` (crash.log, crashes only, said in game at the next start; a panicked request ends failed; what fails without crashing goes to failures.log, `logfile::failed`), `video.rs` (the YouTube
  overlay, its own process; the YouTube app casts to it as "WoW TV" through
  `tools/tv_trial.mjs`, started by hand), `logfile.rs` (companion.log). What the OS gives (locks, processes, autostart) is behind
  `crates/settings/src/platform.rs`, Windows only for now.
- `addon/`: the in-game half, **one addon per job** (docs/proposals/addon-split.md),
  all under one collapsible entry in the AddOns list (`## Group: WowCompanion`;
  the 512 slots fold under a category of their own). One file per job inside each; files share nothing local
  and talk through globals (`WC`, `WowCompanion_*`) and the bus (`WC.Send`, `M:On`).
  Each addon owns its saved table, made by `WC.Saved` at its load. **Install and the release lay down the
  companion's addons, the `## Group: WowCompanion` ones, and what they require** (`## Dependencies`,
  `## RequiredDeps`, transitively; `install::companion_addons`, mirrored by `packaging/addons.ps1`
  and held to it by a test): today that brings in Harvest (Loot's). The Simple Controller suite,
  Buffs and Fonts are installed by hand; nothing of the companion's requires them. What install wrote is its ledger, which is what uninstall removes, saved data by
  those folders' names. **Nothing class- or player-specific ships** (no default
  wheels, buffs or layouts): it is made per character on request or read from
  the game.
  - `WowCompanion` (Core, needs nothing of the PC): `Engine.lua` (`WC`: modules,
    bus, settings, `WC.AfterCombat` (the one queue a fight holds back), `WC.Safely` (a caught call, its failure reported), the focus helpers, capabilities, `WC.Saved`;
    `WC.Mouse()`, the one input-mode truth: WoW's own interface style
    (`C_InputInterfaceStyle`, which Enable Controller sets and Blizzard's bars follow;
    `GamePadEnable` stays 1), read and never set, `INPUT_MODE` on a change. Off, our
    windows are clicked: no pad glyphs or legends, the window's Menu, Cancel newest
    and offer are buttons in its foot, a row or tab under the pointer lights
    (`WC.Style.Hover`), a right click opens the menu of what it is on (`WC.Window.Menu`),
    the Chat tab has a request box, the chat wheel aims at the pointer; the talk
    and chord buttons work in either mode),
    `Perf.lua` (`WC.Perf`: the game's per-addon profiler, spikes over 5 ms saved with
    what of ours ran in them, timed spans; every module event and message is one;
    read live with `python -I tools/perf.py`),
    `Background.lua` (`WC.Background(job)`: background work's one owner and one budget a frame, `WC.SLICE` (3) ms shared by every slicer in turn, out of a fight; several slicers with a budget each made 9 to 12 ms frames),
    `Style.lua` (Blizzard look, glyphs, the vine dividers `WC.Style.Vine`/`VineLine`; the tool pages' three sizes of words, `Style.FONT` (title, row, caption: nothing smaller); `List`, each run of rows in its container (`Container`: the lighter stone in a one-pixel bronze frame), the chosen one lit (`Lamp`: Blizzard's selection light in our bronze, never paint; its name gold), a field to type in sunk in a pixel line (`Field`), every icon through `Icon` (a picture cropped of its baked bevel, in a pixel line at a row's size and the bark rim from 32 up; a glyph whole; one set never both, `IconKind`), an entry's `label` over a run of them (small gold capitals on a thin vine, the rows under it set in); **a list of any length is whole**: `list:Lay` lays its entries as numbers (each height from its words on a probe, kept on the entry), what the view reaches at once and the rest a slice a frame after, and frames are made only for the rows within a view of the view (`list:View`, a pool; `list.painted`, `list:RowOf`), as the Compendium's `UI.slots` does; `list:Pick(keys, key)`, **one cursor**: a chosen row that leaves gives the choice to the row now at its position, which is lit, the only row lit; the page is one stop for Blizzard's pointer, so the lit row is the only cursor and cross only ever presses it (the Auction critique, 2026-12-04: a cancel then a cross cancelled another auction; `tools/test_auction_counter.py`); every page's parts, which a page builds from rather than copies: the palette, `Stone`, `Well`, `Spine`, `Heading`, `Chips`, `Button`. **Every stop in a list is one of the list's things, and a press never changes the list in place** (the player, 2026-12-04: "forcing it into the existing list box because it's a list"; player/research/grouped-lists-review-2026-12-04.md): a group is never a row, no heading the cursor lands on, nothing that opens or closes. Ask what the group is to the player: a set they pick one of is a level (cross in, circle back: the Compendium's stack of places, Nav.lua) or, few and fixed, a view (`Style.Chips`, a list's filter strip, left and right); a property of rows they read through is their order and a label between runs (an entry's `label`, never a stop); a part of one thing is a section of its page (a Compendium thing's sections). A tree only where the game's own screen for that data is one, built as Blizzard's is. A new shape is a new part in Style.lua first, agreed, never an improvisation inside a tab (the Loot tab's folds spread to the Compendium by citation); `tools/test_checklist_window.py` presses every row of the Compendium's lists and fails a press that changes the rows under the same head),
    `Nav.lua` (`WC.Nav`: a window's places as a stack, the Compendium's and the tools'), `ToolPage.lua` (`WC.ToolPage`: a tool's page in the window's grammar, Auction's and Errands': a stack of places; its header in the window's header band (`p.host.head`: back chevron, the trail's crumbs, the place's title and icon, its age and gold at the right), the body as each place lays it in the window's well (`full` rows across, or `split` 55/45 rows and picture), its keys said by the window's one legend (`pad.prompts`), the scroll bar only on overflow (`python -I tools/test_auction_counter.py` and `test_errands_route.py` hold every text to its room at the window's three sizes); circle naming where it goes, one cursor every press reads (`Style.List:Pick`), the page one stop held for Blizzard's cursor (`WC.HoldCursor`) walking its own, the presses the game takes only from a hardware press on one secure button, `WCToolCross<tab>`, a row's own macro on it when it has one; a row's second thing on triangle or a right click (`more`: Selling's row posts, its Sell page is its more); a link from another tab pushed with that tab's place beneath it, `tool:Linked`), `ScrollBar.lua` (our windows' scroll bar and the chat's dividers, `WC.ScrollBar`),
    `Rows.lua` (settings rows as controller stops, `WC.RowStop`, `WC.SliderStop`),
    `SettingsPage.lua` (the one settings page, `WC.SettingsPage.Add` for each
    addon's rows, `WC.SettingsPage.BindingRow` for a WoW binding set by pressing;
    its own window, the minimap mark and Blizzard's AddOns settings open it),
    `Tap.lua` (the Companion button, one binding for everything of ours:
    `WC.Tap.Answer(order, fn)` in order, the Agent's window, the Wheel's placing,
    else the settings window; the talk button's tap is it, no WoW binding of its own),
    `Board.lua` (the agents'
    board; `WC.Board.Post`; `WC.Say`, our addons' notices, each a chat line, never a notice window;
    `WC.Problem`, a problem as one line in Blizzard's chat frame, once per text a session,
    and Settings' Status), `Providers/` (price, nav: the builtin's world frame and
    Polestar's arrow, gear, guide: titles only, Polestar's pins; itemSource and nav's nearest and find are the
    Compendium's, Harvest_Checklist's `Provide.lua`), `Aim.lua` (`WC.Aim`, the one aim: what the nav arrow and the "aim" pins point at
    and which page set it, its one pair of words, `WC.Aim.Hold` the aim kept with no point; the Compendium's, so its aim
    lets another's go). Saved: `WowCompanionDB` (Core's own: problems, perf spikes, the load list).
    **Every save file of ours stays loadable** (`WC.Saved`'s guard, Engine.lua): the game reads a
    save file back as one Lua 5.1 chunk of at most 262,143 distinct constants, and past it loads
    none of the file (a module's saved queue cost Core's whole save, 2026-12-04); at each logout
    every addon's save is counted (`WC.SaveConstants`), past half the limit a problem says so,
    past three quarters the addon's shrink is asked (`WC.Saved(addon, global, shrink)`), then a
    problem if it still won't fit; `python -I tools/test_saveguard.py`.
  - `WowCompanion_Link` (needs Core): the PC bridge. `Conversations.lua` (the conversations as the PC keys them,
    and their names: the player's, kept in the companion's settings as `name_<key>` and
    read from its status, else Main, Two, Three, Four, Five, Quick; `WC.Conversations`, `.Rename`). `Link.lua` the channel
    (slots, bells, polling, the mailbox, dispatch to handlers registered with
    `WC.Link.Handle`), the companion's `status` (`WC.Link.Settings()`), the talk
    button (WoW's binding of it written from the companion's `settings.talk`, never
    in the Keybindings screen: a tap is the Companion button's, a hold the PC's
    push-to-talk, named by its `heard`; a talk button WoW binds to something else
    is refused on the page and never taken), `/wc` (`WC.Link.Slash`). `Pad.lua` the pad's
    state and the one conversation-pick rule (`WowCompanion_PadSlot`, `WC.Pad.Latch`,
    on the chord names from `status`). `CompanionSettings.lua` the companion's
    settings rows (docs/proposals/settings-in-game.md: the companion holds them, the
    rows edit them with strip commands, `WowCompanion_Strip.Command`, one at a time).
    `Chat.lua` the chat line (a line goes into the chat box the player opened, or
    waits for the next one; nothing opens it), the `chat` and `send` kinds; with
    `SimpleController_Keyboard` loaded, whisper lookup and dictation into another
    focused text box (for the auction search, onto the keyboard). `ChatWheel.lua`
    dictation without the agent (L1+R1; its channel ring with `SimpleController_Wheels`).
    The Simple Controller suite never ships with the companion: what of ours uses it
    takes it as an optional integration (OptionalDeps), present only when it is loaded.
    `Strip.lua`, `Status.lua` (minimap status), `Build.lua` (`WowCompanion_Build`, the build install stamped: commit and a hash of the installed files, `install::build_id`; never in the repo). `Signals/`
    the bells. Saved: `WowCompanionLinkDB`. Core and Link with the agents off is
    the dictation product: the setup window's agent "Off" (`agent = "off"`), where
    install leaves out every addon that requires the Agent (by the .tocs) and the
    companion sends everything said to the chat box, with no conversation and no
    ledger: what would be a line is a `notice` message, which Link shows.
  - `WowCompanion_Agent` (needs Link): `Agent.lua` the Companion window's
    conversations, the waiting lines and board rows, the
    agents' kinds, `/wc`'s agent commands (`WC.Companion` for the files beside
    it). `Offer.lua` (what an agent offers:
    no button on screen, L3 presses it while the window has focus, the legend
    names it; `WC.Offer`), `WindowKeys.lua` (the window's pad: L1/R1 tabs, a page's d-pad and square; in a fight the Chat tab's),
    `ConvMenu.lua` (triangle on the Chat tab: links in view, Clear chat, Rename
    (`Rename.lua`: a box of ours; with the controller, on Simple Controller: Keyboard's
    `Edit`), Compact, Start over), `Steps.lua` (an answer's steps: batch, macro, bar). `Sandbox.lua` agent code (`lua`, `module` steps,
    blocked-action notices; its CreateFrame makes plain widget types only (secure templates on them allowed: modules made at login
    build secure handler frames): Blizzard's own frame types, its action-bar button templates and any frame that comes out forbidden are refused, with `C_AuraContainerUtil`,
    since a module's AuraContainer ran Blizzard's buff frame tainted until the game disabled the Agent, 2026-12-04;
    `python -I tools/test_sandbox.py`). `TaintAudit.lua` the developers' taint audit (every value an
    addon wrote that Blizzard's globals reach, run live: `python -I tools/taint_audit.py`). `Window.lua` (the window and its tabs: Chat, then the tools' tabs, Settings last showing Core's page, Status its last section;
    one shape for every tab: the header in the slate band the chosen tab joins, inside the rim's top (no window title; the Chat tab's conversations in it, ConvList.lua: the one in view its title, the others at its right; each other page's own words in its `p.host.head`), the one well under it, and under the well the one legend every tab's keys go to (Jobs.lua, in one order);
    other addons add theirs with `WC.Companion.AddTab`; with the keyboard and mouse, the
    request box under the chat: Enter draws `ask <conversation> <words>` on the strip,
    which the companion begins as it does a heard clip's words, `begin` in main.rs), `Transcript.lua` (lines
    only append; the player's conversation: agent code's output goes to the run record;
    its frames, made in fights too, are `WC.ChildFrame`'s: `python -I tools/test_window_frames.py`), `JobsModel.lua` (pure, property-tested: `python
    tools/test_jobs.py`, needs `lupa`) and `Jobs.lua` (draws it), `Chords.lua`
    (name lookups; each gamepad bar's chord, fixed by the game, the in-form page's from
    `GamepadStanceBarOverride`), `Export.lua` (the context
    export, bag contents too; an addon needing the Agent adds a section with `WC.Export.Section`), `ItemView.lua`, `LinkCatcher.lua`
    (recent chat; with the keyboard, the agents' ways into its chat links), `ModuleSaves.lua` (`WC.Settings`: each
    module's saved table, in this addon's save, never Core's; past what a save can hold, the largest modules' data
    is dropped at logout, each said by a problem), `Modules.lua` (generated). Saved:
    `WowCompanionAgentDB`, `WowCompanionModulesDB`.
  - `SimpleController_Bars`, a standalone addon of the Simple Controller suite (needs nothing of ours, outside the WowCompanion
    group; settings on its own page in Options > AddOns): up to six chord bars (the core's own
    buttons in Blizzard's look), a shoulder with L2, R2 or both; four of the player's own
    chords (a paddle or stick click, with any shoulders and triggers), set by holding
    them on the settings page, their starter bound from the chord, no Keybindings entry
    (docs/proposals/pressed-chords.md); and eight extra buttons,
    each keeping its spells on slots chosen for it once and kept, per character: an
    empty keyboard action bar (2-8) first, controller pages last; its rules are `Model.lua`, tested by
    `python -I tools/test_simplecontroller.py` (which bar a press picks, which chords can be set, the slots each keeps; the secure snippets need the game). In game,
    `python -I tools/sc_bars_test.py install` adds a guided test run (a panel says what to
    press, each step checks the real slots; started and read through the strip). The extra buttons are bound
    in Blizzard's Keybindings screen, mirrored as non-priority overrides so L3 works
    (docs/proposals/native-chords.md). Its bars are edited in the core's editor; it requires
    `SimpleController`. Its public API (`API.lua`, `SimpleControllerBars`): `SetPresses(owner, {[slot] =
    {down, tap, hold, time}})` gives a chord-bar slot a press line and a tap or hold release line
    (macro text, or `true` for the slot's own cast), applied out of a fight; `Slots()`.
  - `player/addons/WowCompanion_Alts`, this player's own, installed by hand, never released:
    every character's bags, bank, mail and gold (`WC.Alts.Count`, item tooltips); the agents'
    note on it is its own `Agents.md` (given only while it is installed). Market
    keeps each character's gold and mailbox time itself, so nothing shipped needs it.
  - `player/addons/SimpleController_QuickCast`, this player's own, installed by hand, never released:
    ground spells and items on the chord bars (`GroundSpells.lua`, from `player/tools/ground_spells.py`)
    tap to cast at the aim point, hold for Blizzard's circle, through that API.
  - `player/addons/WowCompanion_Preferences`, this player's own, installed by hand, never released: their
    changes to the game's interface (`ChatDraft.lua`: a chat draft emptied when
    the chat box loses focus).
  - `player/addons/WowCompanion_FocusLog`, the developers', installed by hand, never released: every
    step of the controller's window focus (post-hooks on the controls manager), its impossible states
    marked `!!`, in `WowCompanionFocusLogDB.lines`.
  - `SimpleController`, the suite's core (Bars and Wheels require it): `Editor.lua`,
    Blizzard's bind screen and Edit Action Bars remade on frames of ours over the bars
    of play. Blizzard's editor edits only its own slots, so ours show greyed there and
    bare Square hands over, through the Blizzard button behind its Back prompt (a real
    press, so it closes itself untainted; measured: a frame of ours taking the pad's
    buttons gets them before Blizzard's editor, which then never sees them, 2026-11-24;
    the hand-over press stays, the player's choice; out of a fight only: Blizzard's
    binding stack sets its keys again at every change, so ours is set again whenever
    it is not ours, which a fight forbids; the editor itself is out of a fight only: a
    fight refuses an addon's `PickupAction`). Addons extend it through `SimpleController`
    (`Core.lua`: AddBar, AddExtras, OnEditor, AddTargetAction; `Say`, the suite's notices as
    chat lines); `Keys.lua` the pure bar-picking rule,
    tested with the Bars model; `Buttons.lua` the suite's action buttons and bars
    (`ActionButton`, `ActionBar`): shown, pressing nothing, on the base `ActionButtonTemplate`
    with Blizzard's gamepad art and our own updates (docs/proposals/own-bar-buttons.md).
    `ChatSend.lua`: a send closes the chat box (IM style keeps it open with a controller;
    Classic hides the box from the cursor): while the box has focus, confirm is bound to a
    secure macro clicking Blizzard's own Send then Back buttons, out of a fight only (a
    protected frame inside Blizzard's chat frame, to bind it securely, broke the chat's layout).
    `GearSets.lua`: the character sheet's gear set list anchored in its pane (Blizzard's
    controller layout pins it to `CharacterFrame.InsetRight`, which Forever lacks: 0 wide).
  - `SimpleController_Interact`, an addon of the suite (needs the core, for its notices and
    fight waits): one key, bound in Keybindings > Simple Controller, loots the nearest corpse
    or interacts, in combat too.
  - `SimpleController_Spin`, a standalone addon of the suite (was an agent module): turning in the air
    scored, its bests in `SimpleControllerSpinDB`.
  - `SimpleController_Wheels`, a standalone addon of the suite: radial wheels opened
    from a bar slot (`/click WCWheel_<key> Macro`), secure, in fights too.
    `Ring.lua` the one radial ring (look, layout, stick aim, the stick capture and
    camera hold; `SimpleControllerRing`, which Link's chat wheel builds on when it is
    loaded), `Wheel.lua` the secure wheels and `WCWheel` (agents fill wheels
    through it), `Place.lua` its part of the core's editor (needs `SimpleController`):
    bare Cross on Blizzard's bind screen ("Place on wheel") or Edit Action Bars ("Add Wheel") and,
    holding something in ours, "Place on wheel": a wheel on the bars, or any other slot
    for a new wheel (over what was there), opens to flick where it goes; editing, Add Wheel holds a new wheel to
    put down (thrown away, macro too, if never put down); placing there in Edit Action
    Bars swaps, what was there held; Triangle in ours ("Open wheel") picks a wheel and the
    slot flicked comes off it, held. `Icons.lua`: a wheel's bar slots show what a tap
    uses now (its last, else its default), set on each button's icon texture and count and
    kept by post-hooks; the macro (`/click` only) is never edited for it. Saved:
    `SimpleControllerWheelsDB`, per character.
  - `SimpleController_Keyboard`, an addon of the suite (needs the core, for its notices): the controller
    keyboard over any focused text box, chat and fights included, opened by its key
    in Keybindings (read from the pad's state: a focused box swallows the binding; with the controller's cursor on a box, the key focuses it; with no box focused and the cursor out of every menu, the key is Blizzard's Open Chat, a non-priority override following the cursor out of a fight, and the chat box then opens the keyboard).
    The box keeps its focus; a plain catcher frame takes the pad's buttons while it
    is open, by the box (under it, or over where there is no room). Never writes into
    a box Blizzard forbids or locks against addon text; two auction boxes it does the
    job of, the words on a strip of its own: the search (straight to
    `C_AuctionHouse.SendBrowseQuery`) and a commodity's buy quantity (Done prices that
    many, Done again buys). Each trigger held shows its shortcuts as the pad's two diamonds
    (a panel under the keys says so; L3 is Shift, R3 Symbols), each opening (`Links.lua`) a page or a search. A page
    (channels, commands, emotes, phrases, professions) takes the keys' place: eight on the d-pad and face
    buttons, L1/R1 to turn, always opening on page 1, fixed places (what is out of reach dims, never moves).
    A search (names, chat links, items, quests, recent) is a list over the keys narrowed live by the line's
    last words, d-pad up into it, the most picked first (`SimpleControllerKeyboardDB.picks`): links seen in chat (`ChatLinks.lua`,
    kept through reloads; `SimpleControllerKeyboard.Links(kind)`, which the agents read
    when it is loaded),
    what is worn and carried, quests, professions, who is online (`People.lua`,
    `SimpleControllerKeyboard.People()`, which Link's whispers read), the player's
    phrases and recent lines (`Phrases.lua`; a pick of one, of an emote or of a command taking nothing after it, closes the keyboard so cross sends it), and for chat its channels, commands and emotes (L2: channels, emotes, recent; a pick goes
    at the line's start, which the box takes as its channel); over the keys, two
    suggestions for the word being written, on L1 and R1 (`Words.lua`: names online, then
    words counted from chat, the player's own weighed more). `SimpleControllerKeyboard.Toggle`
    / `.Search` / `.Edit` (a box of theirs, told when the keyboard closes) / `.OnClosed(fn)` (told the box at
    every close: a box another addon focused lets go then) for other addons. A search of ours (the Compendium's,
    Buying's) only focuses its box on cross; the player opens the keyboard with its own key.
  - `SimpleController_Bags`, an addon of the suite (needs the core, for its notices
    and fight waits): the controller bags. `Look.lua` the window, `Open.lua` how
    Blizzard's bag path opens it, `Sections.lua` (what section an item shows in:
    Items alone, or another addon's, `SimpleControllerBags.Sections{order, title,
    of, coin}`; the fight-deferred cursor calls), `Lock.lua` (items locked
    against selling, `SimpleControllerBags.Lock`), `Menu.lua` (triangle on an item, in
    a fight too: our menu, docs/proposals/bag-menu.md;
    `SimpleControllerBags.MenuEntry` for other addons), `Search.lua` (Search in that menu: a box of ours, the controller keyboard, `C_Container.SetItemSearch`), `Destroy.lua`
    (`SimpleControllerBags.ConfirmDestroy`, Destroy the player's press), `LootReturn.lua` (focus back to
    the bags after a container's loot). Saved: `SimpleControllerBagsDB`.
  - Extras, standalone (need Core only): `WowCompanion_Bags` (needs Market:
    `BagsEvaluate.lua` a verdict per item, given as Simple Controller: Bags' sections when it is loaded,
    `BagSwap.lua`, `MakeRoom.lua`, `AuctionPost.lua` which of the bags to post (posted through
    `WC.Trade`), `AuctionLength.lua`; the Auction tab, rebuilt from its design without adapting the old page (player/research/window-information-design-2026-12-04.md section 3, ah-browse-buy-design-2026-12-04.md; the player, 2026-12-04: designers and builders who start from the old code polish its shapes; the old tab deleted): `AuctionCounter.lua` the Counter (its doors in a visit's order under AT THE HOUSE and AT THE MAILBOX: Scan, Selling, Yours, Buying, Collect, each with the count that says whether it needs opening; beside them what is behind the door under the cursor), Selling (cross posts the row, the one post path `WCAuctionPost`; left and right move its price along the other sellers, `AuctionBuy.AskPlaces`; square holds a row back, a held row's cross only puts it back, `WC.AuctionMark`; beside the rows the chart with the price through it, the ladder, how many are ahead and how long they take, the deposit and what the post pays; every unbound item the house takes is a row, one the reads have no price for under NO PRICE; a kind's Sell page, triangle on its row and cross on an unpriced one, is the post's own values each a row: the price stepped along the sellers, or, pressed, set coin by coin in its money field (`Style.MoneyField`: gold, silver and copper side by side in the row, the d-pad the row's own until circle, `tool:Edit` and a row's `edit`: left and right the coin, up and down one fewer or more, cross types its number; never a way of writing a price, never three rows for one value), how many (`WC.AuctionUnits`), how long (`WC.AuctionLasts`), then the post; a post's states are the row's own words, never chat, its press a quiet one (`WC.Trade.Posting`, `Posted`, `PostRefusal`): Reading while the house's listings of the cursor's row are asked, Posting, Waiting, House warns with cross posting anyway, House busy), Yours (cancel, held, never a tap: a press's `hold` on the tool page, the hold button `WCToolHold<tab>` acting on the release, the legend's glyph Blizzard's press-and-hold ring filling meanwhile, `Style.Legend`'s Hold; with the mouse the button held on the row; its cost said first), Collect (the mailbox's own while it is open, `WC.Trade.Waiting`); `AuctionBuying.lua` Buying (find from what was read: its first row a field, cross focusing a box over it, the words' matches under it on the same page, circle clearing them; matched among the catalogue's names, each asked of the game once as the read's catalogue is built and filled in as it arrives (a name asked per letter matched only what the client had cached: a different subset each time, 2026-12-05), a slice a frame, every match, under its kind of match along the most-sold order (never sorted), narrowing from the last matches as letters are added; the box living while its row is on screen; offered by the fund, wanted (errands that are purchases), recent, shelves (levels: Blizzard's item classes, a class's kinds, what is worn by slot; a level with one group passed over; a shelf's items with five views, `Style.Chips`: Usable (`C_PlayerInfo.CanUseItem`, its class's proficiency, and no more than this level), My level (exactly this level), Cheapest, Most sold, Name; gear opens on Usable), under usual, most sold, every list whole (no cut: `Style.List` makes frames only for what is in view); a catalogue of the read built a slice a frame, its orders (name, most sold, cheapest, under usual) sorted a slice a frame (`AuctionBuy.Sorting`) and again as names arrive, each list a walk down one made a slice a frame, one row an item shared by every list; buy from what is live, on a buy panel the pad and the mouse use alike (the ladder as rows, a unit a press, was a controller-only trick, the player, 2026-12-05): a commodity's stops are Quantity (a number in a field cell, `Style.NumberField`: left and right one fewer or more, cross or a click types it) and Buy with its sum; the ladder is information beside them, the rungs that many reach lit; one press buys (`WCAHPrice` with the sum shown, `PurchaseModel`'s expect: a quote within it is bought by that press, a dearer one held, the row's sum the house's with its seconds, the next press buying at it); an item that is not a commodity is its actual listings, each a row with what is its own (its version, time left; beside it how many alike, its seller when the house gives one, gear against what is worn), one press on the one chosen (`WCAHBuyListing`); few words: short of gold is the Buy row dim, a purchase's answer that row's own for a moment, every refusal of the house in words; a look asks the house for more rows a few batches deep (`look.full`) and is dropped when a purchase, post or cancel of ours changed it (`WC.Trade.Stale`), so the page asks again; away from the house read only); its rules `AuctionBuy.lua` (pure); every place on Core's tool page (`ToolPage.lua`, below) (`python -I tools/test_auction_counter.py` walks the design's jobs); `AuctionHouse.lua`: **at an auctioneer the tab is the auction house** (the player, 2026-12-05; player/research/auction-replacement-plan-2026-12-05.md, section 7 its live trials): Blizzard's window cannot be closed or kept from opening (its OnHide closes the house), so it stays shown for the visit, unseen, and ours stands in: a frame after `AUCTION_HOUSE_SHOW`, out of a fight, the Companion window opens on the Auction tab at its Counter and takes the controller; theirs unseen by an alpha animation of ours and out of the controller's cycle by the manager's own FrameHidden (`WC.OutOfCycle`: `WC.FrameHidden` acts only on a hidden frame), both asked at every opening; ours on their corner by two attributes of our own panel (`xoffset`, `width`: beside their double-wide frame the panel manager lays ours past it, and closes theirs, and so the house, when ours does not fit) and at least their size (the window's `AtLeast`), so it lies over their whole rectangle and takes the mouse's clicks; ours closing closes the house (`C_AuctionHouse.CloseAuctionHouse`), the house closing closes ours when it opened it; in a fight Blizzard's window shows and ours stands in when the fight ends (`python -I tools/test_auction_house.py`); a bag item used at the house (Blizzard's click code hands it to their Sell tab, whose slot locks it) is unlocked again by the game's own call and Selling opens on its row: their slot is read, never set,
    `WowCompanion_Pins` (minimap and map pins; the builtin pins and nav),
    `WowCompanion_Market` (`Market.lua` every replicate scan and the price
    history, `WC.Market`; a scan is the player's press, Scan on the Auction tab's Counter
    (`WCMarketScan`, `WC.Market.Scan`: one in 15 minutes across the account, the server's; Market
    reads only the scans it asks for, never a hook on the game's API); `Price.lua` the one price
    source of ours, the `price` capability from the house's newest read (the game's scans and
    Blizzard's hourly data), held by `python -I tools/test_market_price.py`; `Trade.lua` trading: the one buy, post, cancel
    and mail collect, each in the trade record, `WC.Trade`; docs/proposals/ah-trading.md;
    `PostModel.lua` the one post path (`WCAHPost`, a press, its one way in: Blizzard's sell-frame
    checks, sent once and outstanding until the house answers or closes, every step recorded),
    pure, tested by `python tools/test_post.py`;
    `PurchaseModel.lua` the one purchase path, its twin (one purchase open, forward only: asking or looking,
    priced, sent, ended; a press never sent twice nor past the gold; a held quote let go at circle, the page
    left or its time out, cancelled at the house; every step a `buy` record), pure, tested by
    `python -I tools/test_purchase.py`; `MailModel.lua` what the mail holds of the house's (the mailbox's own
    while it is open, else the record's as of its last opening; `WC.Trade.Waiting`), tested by
    `python -I tools/test_mail.py`;
    `Ledger.lua` the fund's positions from that record (a plan per position, its revisions,
    what happened; the fund's buys must fit an open plan, no exit is ever refused), pure,
    tested by `python tools/test_ledger.py`; `Stats.lua` (tests on sales, `python tools/test_stats.py`); its prices are read
    on the Compendium's item pages (Price: now, usual, leaving a day; History, the Chart level) and its Market list
    (Yours, Most sold, Under and Over usual, All), drawn by Core's `Chart.lua` (`WC.Chart`, `python -I tools/test_chart.py`);
    `AuctionSearch.lua` the player's last search, `WCAHResults`).
    And `WowCompanion_Errands` (needs the Agent and Market: agents add errands; where each is
    done, who sells an item and the nearest service are the Compendium's capabilities (itemSource,
    nav.nearest); `ErrandsRoute.lua` the Errands tab, rebuilt from its design (window design section 4; the old tab deleted): the plans (FOLLOWING, WAITING, STANDING; each its stops done of all and where the next one is, square follows it), a plan its stops down the vine, a number on the vine at each stop (a tick when done, the stop headed to larger and gold), its steps under each, always open; beside them the route: the stops on the chosen stop's map as numbered pins with the legs between them and the player's arrow (Harvest_Checklist's MapArt when loaded, OptionalDeps); cross is a step's own button (its macro on the tool page's secure button), square Guide here (`python -I tools/test_errands_route.py`).
    **Module separation** (the player, 2026-12-04: "keep module separation clean, no cyclic
    dependencies, no dependencies that we could cleanly have without"): an addon reads only
    addons its .toc names (OptionalDeps when it works without), other authors' too; another
    addon's saved table is never read, only its API; one hears an addon that needs it only on
    the bus (`WC.Send`/`M:On`) or through a registry it offers (`WC.Companion.AddTab`,
    `WC.Export.Section`); no cycle among ours, and no declared addon left unused. The same holds
    for `src/`'s modules and `tools/`' imports (no cycles; a tool imports another for more than
    a constant). `python -I tools/check_deps.py` holds all three (`--graph` prints them), in the
    test net; what it still finds is listed once, `tools/deps_known.txt`, each with the stage of
    the code review's plan that removes it, so the list only shrinks.
    `WowCompanion_Mailbox` (needs Link) holds the inbox, `Mail.lua`, written by the PC.
  - Outside the WowCompanion group, never installed by the companion (need Core only;
    their rows on our settings page and their integration notes appear only when
    installed): `WowCompanion_Fonts` (live interface fonts, `Fonts/`),
    `WowCompanion_Buffs` (watched buffs per character, the glow).
  - `Harvest` (a working name), a standalone addon (needs nothing of ours, no window;
    player/research/data-harvest/plan.md): a journal of what play shows about the game, IDs and
    numbers only, in `HarvestDB` (chunks of plain lines). `Core.lua` (`Harvest`: `Read`, the one
    boundary where a hidden value is unknown and counted; `Parse`, a GUID's kind and ID; `Point`, every place in
    thousandths of the map to three decimals (whole thousandths cost a solved place 0.5 to 13 yd); a
    creature a player controls, a totem, guardian or companion, is counted and never journaled:
    only `UnitPlayerControlled`'s "no" makes one the world's, a hidden answer withholds it, and a
    kill with no unit token is the world's only when no player's spell can summon its creature
    (`Summons.lua`, by `tools/make_summons.py` from the client's tables); Model.lua's `Unsummon`
    removes, once per install, every record of them journaled before and Loot's of them,
    `tools/unsummon.py` the same from the PC's copies, deleted once the friend's install has run
    it, docs/PLAN.md),
    `Model.lua` (pure: what became of a corpse, which windows are new, no-window containers,
    a record's line, "-" unknown and "." a table known empty; a GUID names one life, never lived again (one killed again is
    counted, kill.again); a corpse we loot that no kill of ours named is a kill made at the loot, `late`; a gathering's strikes of
    one node told by their cast GUIDs; `python -I tools/test_harvest.py`), `Journal.lua` (`Harvest.Write`, the
    chunks, `Harvest.On(fn)` for other addons; the session header holds every nameplate setting that decides which
    units get a plate), one file per thing watched (`Kills` (a corpse's loot asked at the game's `UNIT_LOOT`, else
    at the fight's end), `Encounters` (each boss
    encounter's end: won or not, its bosses' creature IDs, where kills' GUIDs are hidden), `Windows` (a
    fishing catch with the way the player faced at the cast and the area IDs there: its source is the bobber, never the school; a
    cast's kind only when the window's sources are what it opens and it did not fail; a living creature's
    window "living", never kill loot; empty windows, one no cast opened its corpse's kill window with nothing in it
    when exactly one corpse called lootable went from loot to none while it was open (`EmptyWindow`, `Shut`); item suffix and bonus IDs; a one-source slot's quantity the
    slot's own, a several-source slot's differing from its sources' counted (odd); currency slots and slots already
    taken; a cast's seconds to its window (age); errors at a world object, "balk"),
    `Containers` (an opening while a window that moves money or items is open records neither), `Company` (each change of instance, difficulty or group as a record; the session
    header holds them at a chunk's start), `Holidays` (the holidays on, by the game's calendar: the session header's
    `events` and an `events` line at each change, IDs and icons only; unknown until the calendar answers, never "none";
    the calendar answers once a login, so a reload reads it at once, `HarvestDB.calendarKnown`;
    the Compendium reads a thing seen only while one was on, and looked for while none was (a trusted point walked
    within `Grid.REACH` of where it was seen, or its shop read whole: Places' `T.When`; a week's Call to Arms on
    through every record makes nothing its), as that holiday's: "during Children's Week", the guide
    never sent there while it is off), `Skills` (each profession's rank as it changes),
    `Units` (each creature seen: its level, reaction both ways, whether the player could attack it, tagged,
    unit class, sex, PvP flag, creature type, which interaction distances it was within out of a fight, a plate's unit behind
    the camera or not (whether a unit off the screen gets a plate: unmeasured), the player's drunkenness, whether it bears on
    a quest in the log and the quests its tooltip names, whether it was disturbed (combat, a target, the player on its threat
    list; schema 19, Core's `H.Disturbed`, also on every edge with `tap`: its health is secret out of a fight too, measured), the life
    Edges.lua numbered it by once its plate had shown (schema 20), never one a player
    controls; world objects at the soft-interact target; the game's other interaction windows (bank, mail,
    flight master, innkeeper, trainer...) as dialog lines; gossip option IDs and icons), `Edges` (each creature's edges: its plate coming and going and each interaction distance or range of the
    character's own spells crossed while it has one (the rungs: one spell per distinct range in the spellbook, a "rungs"
    line with their yards; items not held answer no range), out of a fight, asked every 0.2 s as Blizzard's own range checks
    are, with the player's place, the client's clock in ms, the plate's alpha (0.4 times out of sight), the creature's speed and running speed (`GetUnitSpeed`, schema 21: a life read moving is never one place, Places.lua), whether it was the player's target or a soft target (`mine`, schema 22: a target's plate shows from farther, so Places.lua bounds an untargeted plate by the 50.9 yd measured, a targeted one by nothing, one before schema 22 by the farthest any plate was seen, 111.6) and what the game told
    of a plate's going (dead, a loading screen, within an interaction distance); a creature's life
    a number within the UI session, which its dialog lines carry too, its GUID written once by a "life" line (a GUID
    survives logins on one layer, each layer's copy its own: one GUID across reloads is one life): for a creature standing
    still, edges from several sides fix its place (measured, player/research/plate-triangulation-results.md: the distances
    and ranges sharp to 0.2 yd, a range about 1.5 yd past the spell's, the plate's a coarse ring near 41 yd with bursts
    inside it); `harvest.py edges` measures them against dialog spots, m10), `Quests` (also each objective's tick with
    its place, never a stale count after a loading screen; refusals; each hand-in, `turnin`; the server's quest areas on the
    map, read again whenever the path finds the map changed, as the other map lists are, `H.MapChanged`; an empty
    completed set where the journal holds quests is never written), `Character` (also experience and reputation
    gains, each experience gain with the rested pool before and after, written unpaired: nothing ties one to a kill;
    the drunkenness the game's own messages tell), `Handins` (also rewards, choices, coin, experience, reward spells, skill points; once a reward window), `Recipes` (also crafts: colour, rank, where, what
    was made), `Path` (area IDs and map art too; with the height: `Height.lua` super-tracks the four
    flight masters' pins nearest, one a frame, out of a fight, borrowing the slot as DungeonNav does (what
    the player tracks kept and set again, its top kind last, the give-back read back: a failure counted,
    `height.restore_fail`, and no fix tried again that session; Blizzard's arrow blinks once a fix; never
    while DungeonNav's locator runs), and solves the height from `C_Navigation.GetDistance`; `Anchors.lua` written by `tools/make_anchors.py`
    from the client's TaxiNodes), `Vendors`, `Trainers`, `Handins`, `Offers`: what a merchant
    sells (a list with rows unread read again as the items' data arrives; whether it repairs, schema 16), a trainer teaches (its kind,
    `C_Trainer.GetTrainerType`: 0 general, 2 tradeskills, 3 pet, whose costs are training points; no list before its services load;
    both with the NPC's reaction to the player, which the prices are for), a quest's hand-in gives, the quest IDs a giver's gossip, greeting, detail, progress or reward window shows (once per change; the last two the player's own quest there, which the game opens with no greeting when that is all the giver has for them; an offered quest's trivial, frequency and repeatable); `Vignettes`, `Questlines`, `Taxis`, `Pois`:
    what the map marks beyond sight (the map's flight masters asked whatever `ShouldMapShowTaxiNodes` says, false on every
    Forever map walked; a flight master's own node and the nodes it flies to with their costs as its flight map opens, `flight`;
    the map's graveyards and dungeon entrances, m37), read as Blizzard's world map reads it, out of a fight
    (`Harvest.Calm`), each list once per map and session unless it changes; `Recipes`: a profession
    window's learned recipes, rank and cooldowns, once per change, the character named by a random ID
    of its own, `HarvestCharacterDB`; under the same ID the character's state, schema 7:
    `Quests` the quest log and the completed quests (`GetAllCompletedQuestIDs`), `Character` its
    level-ups and reputation standings, the set and the standings written as changes against what
    the journal last held, `HarvestCharacterDB.held`; `Soft` each soft target's change with the player's facing and the arc and range then (schema 23: the one direction the game gives, a plate's screen place being a restricted region's; its cone measured by `python -I tools/soft_cone.py`); `Layers` each layer move, `SHARD_TRANSFER`: a
    GUID's parts name no layer since build 71037), `Settings.lua` (Record, on once installed; Write the combat log, on once installed: on, `LoggingCombat(true)` at each login, never turned off; Harvest mode and its hidden plates, off until ticked: `Mode.lua` sets every nameplate setting the Compendium map's "seen whole" needs and plates for creatures off the screen (with them off, plates come and go with the camera, `harvest.py edges`), and with the second the plates' four alphas at 0 (measured: plates and their events stay at alpha 0), the player's own values kept in `HarvestDB.modeKept` and put back at off and at every logout (the game's config keeps them), set again at login; it never touches a targeting setting (a friendly soft-target beam it once set cast the player's helpful spells on strangers, 2026-12-05), `tools/test_harvest_mode.py`; one the player changes while it is on is theirs; a plate setting changed by anyone ends the journal's chunk, so the next header reads it). The companion copies each closed chunk off the save when it lands (`src/harvest.rs`,
    `%LOCALAPPDATA%\wow-companion\harvest\<install>\<n>.txt`; nothing is deleted from the save). Read on
    the PC by `python -I tools/harvest.py` (rates with intervals, the measurements, the path; `vendors`,
    `trainers` (each price by the NPC's reaction, the highest the least discounted, never the newest), `handins`,
    which `tools/plan.py` (pricing at this character's own reaction) and `gamedata.py` read too; `check`, the lines no game could
    write, listed, never dropped; `vignettes`,
    `questgivers`, `offers`, `taxis`, `pois`; `measure`'s layer stretches, cut at each layer move,
    instance and group change; `edges [npc]`, each creature's edges in yards from its dialog's spot and how they spread; `respawns`, each kill and the creatures of its ID first seen
    after it on its layer stretch, by place: a GUID names a life, never its spawn point, plan.md m3; `recipes [character]`, `quests [character]`, `reps [character]`); the client's WDB caches (every creature, object and quest it
    was sent, by ID; a creature's title, type, family and classification decoded) by
    `python -I tools/wdb.py`;
    the game's combat log file (`Logs\WoWCombatLog*.txt`) by `python -I tools/combatlog.py`
    (`creature`, `status`: each creature's health and the spells it casts; `read`, which the watcher
    runs every 5 minutes while the game runs, `src/combatlog.rs`; kept compact in
    `%LOCALAPPDATA%\wow-companion\combatlog\`, the game's files only read; built from retail's documented layout, unverified on Forever; `tools/test_combatlog.py`).
    The nameplate triangulation analysis (2026-12-03): the developers' probe addon `tools/plate_probe`
    (`Harvest_PlateProbe`, put in the AddOns folder by `python -I tools/plates.py install`, driven through
    the strip: `HarvestPlateProbe.Start/Status/Note/Stop/Discover`; the player's protocol is
    `player/research/plate-triangulation.md`) and `python -I tools/plates.py` (a creature's truth from its
    28-yard ring, the plates' reach coming and going, latency, why plates went, walk-by fixes scored;
    a plate's place on the screen is none of them: the game refuses to measure a nameplate or any frame
    anchored to one, and its behind-the-camera flag never flipped for creatures behind the player, 2026-12-04; `tools/test_plates.py` on a simulated save).
    `WowCompanion_Loot` (needs Core and Harvest; a creature's name is the itemSource capability's) reads no event: its tallies (read on the Compendium's pages: a creature's drops with their counts, an object's, the Haul of a session or all time, `WC.LootData`), tooltips
    and `WowCompanion_LootText` are written from Harvest's records; a group's kills and corpses apart from lone ones (`party`).
    `Harvest_Checklist` (titled "Harvest: Compendium"; needs Harvest, Core and the Agent, reads Loot's tallies when loaded;
    in the WowCompanion group, so install and the release take it): the Companion window's Compendium tab, no key of its own,
    all of it computed in game, no PC step. `Grid.lua` the ground's cells, REACH /√2 a side (pure, `python -I tools/test_checklist.py`;
    REACH 25.6 yd, the nearest a plate was ever measured to come in: every creature within it of a path point got a plate;
    `G.Trusted` the one test of the plate settings "walked" and Places.lua's readings use),
    `Checklist.lua` each map's grid from `C_Map.GetMapWorldSize` and what is seen (every chunk of HarvestDB, read 4 ms a
    frame out of a fight from the first entering of the world, `C.ReadProgress`, `C.LoadLog`; the path live through
    `Harvest.On`; no saved table): a cell walked (`C.Whole`) when wholly within REACH of a path point walked with friendly,
    enemy and minor enemies' nameplates on, always shown, off the screen too, reaching 45, schema 13 or later (each chunk's
    session header; a setting a header lacks counts as off; nothing recorded inside an instance stands on a map's cells;
    a point within a second of a burst of plate edges, the client's culling, `G.Path`, sees nothing), else only visited
    (`C.Visited`); `C.Walk` reads our walking maps (below):
    cells with no ground or water, cells no walk from the client's flight and transport nodes or the player's walked
    points reaches ("unreachable"), cells whose ground
    the game puts on another map ("elsewhere", `C.Elsewhere`, `C_Map.GetMapInfoAtPosition`) are under no fog, and
    stacked levels are seen once a path point with a height came within reach of each (`G.Lifted`); `Records.lua` the
    journal's lines read back as the records `Harvest.On` hands over (one path for both, `C.OnRecord`); `Places.lua`
    (pure: where a creature stands from Harvest's records alone, each bounding its distance from where the player stood,
    `T.Add`: a nameplate within the plates' reach, the interaction distances and spell ranges as read (`T.NEAR`, `T.RANGE`,
    measured, player/research/plate-triangulation-results.md), a window within its reach (`T.WINDOW`); a life is one GUID;
    a plate missing where the player walked rules nothing out (measured on the plate probe's runs: a creature standing
    within 25.6 yd of the player had none 13% of the time in Orgrimmar, 53% in Booty Bay, and nothing in the records
    tells those apart; `tools/sim_places.py` showed the absence cut and the occupancy carve built on it cutting true
    places, 2026-12-04); a life its own edge read moving (Harvest's speed above 0, schema 21) is never one place; a nameplate's readings (unit lines, edges) place a creature only under trusted
    plate settings (every plate kind, offscreen ones on, schema 13 on: older readings were blown away, the player,
    2026-12-04), and only undisturbed (out of a fight, off the player's threat list, untagged by others: a pulled
    creature is seen where it was dragged, "the undisturbed state has much higher confidence", the player, 2026-12-04;
    a target alone is no disturbance, idle town creatures have one; schema 19 on, older readings place nothing; a
    stretch it was seen disturbed on counts no look of it), a plate's sighting being its life's "in" edge, never a
    place of its own, and a target, mouse or soft sighting going on the life its unit line names (schema 20); which places were written in
    whole thousandths (before schema 14, widened by their rounding) is their session's schema;
    `T.Places`: a spot (no wider than `T.SPOT`; the spots of one ID that overlap one) or an area; a life whose bounds share
    no point or whose edges read it moving moved, with how many were seen at once, and where it may be is `T.Tiers`' (the
    second consultant's model, approved by the player 2026-12-05, which replaced the union of its moments' rings: the
    orphan's 3,850 squares became 475), made only for the creature shown (BookTab's `UI.tiersFor`, in the heat map's
    slice; made in every solve they starved the places reader in a city; the real journal's orphan about 1 s of work,
    4.2 s at the slice, Kolark's 0.3 s): each record's sighting placed where the other records of its stretch allow, given
    how far it walks between them (the fastest speed its edges read, else `T.WALK` 2.5 yd/s, approved), and the corridors
    between sightings in a row; each square ranked by (there + 1) / (looks + `T.EMPTY` 10), its moving lives' occupancy,
    against the best of its sighting or corridor: **Sure** at a third of it or more (approved; a corridor's only with
    `G.REACH` of slack or less), **Weakly** at a tenth (approved; a square never looked at always passes it); a sighting or
    corridor wider than one plate's circle (508 squares) places nothing; each tier keeps only ground one can walk (`T.Floor`,
    the walking maps through `C.Ground`; a tile they cannot tell is ground, as with no walking maps: called none, it cut all of Kolark's) and no fragment of 3 squares or fewer (the narrowest band a reading gives, an
    interaction ring's 4.2 yd: a disc of it is 3.5 squares). Each record's bounds are kept as one event a
    record beside the life's bounds (`bound`'s events), which it reads. Measured: the simulator's orphans 99.9% of their
    true seconds at 5.5 times their ground, Kolark's held-out shadow walk 96.6% where looked (scratchpad agy/report.md);
    `tools/test_sim_places.py` holds standing creatures whole and says the tiers' recall; never a database's spawn: its spawns are claims about
    a world that changes by season, quest state and phase, the player, 2026-12-03), `Creatures.lua` (the facts folded,
    `C.Facts`, and what the game calls a creature, `C.NpcName`, `C.NpcTitle`: its tooltip's lines), `Book.lua` (pure, the
    entries the Compendium lists), `Find.lua` (the search's index), `MapArt.lua` (a map's
    art and explored overlays on a frame of ours, shaded under the pins; `LOOK` the maps' one palette, held to floors by
    the window test). **The Compendium tab** (`BookTab.lua`; the player, 2026-12-04: the endgame is an in-game
    Wowhead that discovers by itself and guides to its gaps; its navigation designed without reading this code,
    player/research/compendium-navigation-design-2026-12-04.md, the player: "go ahead w the design as long as we can
    revert if big miss": the tag `pre-compendium-nav` is the state before it): what Harvest saw and what the game says
    of a thing, nothing of a database. **Places one at a time, a stack** (Core's `Nav.lua`, `WC.Nav`, pure, `python -I tools/test_nav.py`):
    Home at the bottom, cross on a row pushes the place it names, circle pops one, nothing else changes depth; a place
    already on the stack pops back to it; the trail along the top is the stack's names (the middle folded into "N
    more", never an ellipsis), circle's word in the foot names the place behind ("Close" at Home), each entry keeps its
    filter, the thing its cursor was on (by identity) and its scroll. Four kinds of place: Home (no trail: the search,
    Nearby, To do and Zones with their counts, tiles for the needs with the nearest's distance: repair, mailbox, bank,
    flight master, innkeeper, auctioneer, stable master, trainers by `C_Trainer.GetTrainerType`'s kind; a need on a fact
    older records lack, `B.FACTS` (repair, a trainer's kind: `B.Fact` known yes, known no, or not known), lists the
    things none has checked under "Not checked yet", each saying what would check it, never an empty list); a List (Nearby:
    this map's things nearest first under "Within 100 yd", "Farther", "Spot not known", chips for a kind, `B.KINDS`; To do,
    `B.Todo`'s items under their sections, chips for a section; Zones under their continents; a zone's things, under the
    part of the zone the game names at each, "Not placed" last; a need's answers, here then elsewhere; Find, the box then
    the matches; all of a thing's section); a Thing (an NPC or object, an item: who sells, drops, gave or teaches it; a
    quest: who gives and takes it), its sections as headings in one order (services, what it gives, what it takes,
    "To fill in", where it was seen), a section past five rows cut to five and an "All n" door; the Map (triangle on a List
    or a Thing: that set on the ground across the page, one cursor with the List it came from, the fog of `G.Fog` over the
    unwalked cells in view (`tools/make_fog_art.py`'s edges), the d-pad stepping to the nearest thing that way, triangle
    to the nearest unwalked ground, square aiming there until it is walked; the mouse's wheel zooms, a drag pans, a click
    chooses and a second opens). **A list holds
    headings (never a stop) and rows** (one thing each, its icon, its words at the right, a chevron when it goes
    deeper); a press never changes the list it is in. Two columns at every size: rows (clamp(width x 0.55, 240, 340))
    and the preview of the row under the cursor (a map over what it is, where it stands, what is unknown, "?"); its map
    the cursor's thing, else the page's thing, else the page's zone, framed with the player with a fifth of margin, a
    camera with a target and a current eased frame-rate independently (no frame at rest), another map's art fading in;
    no plate behind an icon: the art dimmer and greyer (`MapArt`'s `Shade`), each icon its own shadow, the chosen one
    larger with Blizzard's gold ring pulsing once as the camera arrives; where a creature may stand apart from its
    spots its true shape (`Places.lua`'s `T.Shape`: Grid.lua's `G.Shape`, every 4 yd square some point its bounds allow
    may lie in, never the circle round them), and where a moving one may be its two tiers (`T.Tiers`; `G.Cells`) by fill, one edge only: Sure a
    stronger fill with the one bright edge, Weakly the same pale ice, lighter than any water (a deeper blue read as Orgrimmar's pond), fainter with none, fading past one plate's circle
    (508 squares) by the square root of how much wider it is (the critic, 2026-12-05: Kolark's two outlines read as "cracked ice"); a spot or
    area with
    an opaque edge round a translucent inside (the player, 2026-12-04): the edge round every square, never through one
    (`G.Outline`: marching squares over the squares' corners, thinned and rounded only by less than the clearance; a concave corner, where a cut only moves the edge out, rounded twice), the
    inside exactly what the edge holds (`G.Fill`'s trapezoids, a texture each with its corners moved), the heat the
    shapes' own squares, so neither spills past the edge; each inside, edge, open edge and heat map a layer laid once,
    in yards, into a frame of its own, in the page's slice (`UI.layWork`, first in it), then only shown or hidden, the
    camera scaling the frame that holds them (a moving creature's re-laid at each step and as the camera settled made
    Map frames of 10 to 14 ms), its lines' thickness alone set again when the scale settles past `laid.SPAN`; a layer
    being laid leaves the one it replaces of the same thing shown; their edges and insides made in the solver's slice
    (`prepare`) or the tiers' (never on the cursor's path), never a pin at its middle; R3 (the mouse: the map's Heat button) lays the
    chosen creature's heat map over it: its occupancy (`T.Occupancy`, the player, 2026-12-04: "if I've walked in
    places x y z and almost never see an orphan in place a from distance b, surely you can narrow it down"), for
    each 4 yd square how many times it was looked at (a trusted path point within `G.REACH`: had it stood there,
    its plate would most often have shown) and how many of those it was there (a plate of one of its lives showing, the
    square's middle within that life's ring round the player then: the calm edges' interaction distances and spell
    ranges held until the next changed them, `runs.st`), information only, never a cut of where it may stand; counts never a share without its sample; a stretch it was
    seen disturbed counts neither, a holiday's creature only its holiday's looks; the map's looks counted once for
    all creatures (`f.looks`), each creature's kept until its edges or the path grow (`f.occ`), made in
    the frame's slice first every other frame, else after the page's tick (none after a draw; a reader busy every frame left the shown creature's tiers none), the last shown meanwhile. Drawn (`UI.occView`) by its share in four steps where it was there, each square at the weight its
    sample earns, looks / (looks + `UI.OCC_EMPTY`), in four steps too (a 1 of 1 never as sure as 42 of 72), held to
    the ground drawn (`B.Drawn`: never past the shapes' edges), ground looked at `UI.OCC_EMPTY` (10) times or
    more and never holding it faintly grey, fewer looks no claim; the preview says the counts.
    **Never-looked ground is an open edge, never a fill** (`UI.openEdge`, the heat map on or off; the player, 2026-12-05:
    the journal is biased to where the player walks): each side of a moving creature's Weakly ground whose next square is
    looked at fewer than `UI.OCC_EMPTY` times and walkable (our walking maps at their 4.17 yd cells, `C.Ground`; the
    cell-wide `C.Off` held none of Orgrimmar's walls) is a dash half a square outside it, quieter than its edge (a fill of
    that ground, d32a8fb, made the orphan read 61% larger, 60% of it on walls and cliffs, and was reverted), on the Map only
    (at the preview's scale its dashes read as noise); the last edge
    made stays shown while the next occupancy's is made (one made only after each blinked as the player walked). Whether a point is in a place and how far it is from one are its shape's (`G.InShape`, `G.ShapeNear`,
    `G.ShapeFar`). The page is one stop for Blizzard's cursor and walks its own: d-pad
    up and down the rows (Home's tiles by line), left and right a List's chips (a tile on Home), cross in (or the
    row's one action: the search box types), circle out, square is the guide (one owner over `WC.Aim`): the cursor's thing's places (its spots, reached within a window's
    reach; the areas apart from them and where it moves, Sure then Weakly, reached by walking out of one unseen; a cell of unwalked
    ground, reached once walked; and the fog's cells across its open edge, each reached standing within `G.REACH` / 2 of
    its middle, `GD.unknown`), the first rank first (its own places and Sure, then Weakly, then the open edge's cells), the nearest not reached first and then the next; outside an area the arrow at its
    shape's nearest point, inside it the arrow gives way (`WC.Aim.Hold`, never the middle) and one line says "you're in its
    area, N yd across"; its nameplate appearing (`R.UnitNpc`) says "<name> in view" and reaches every place within the
    plates' reach; none left, it lets go; with the mouse rows are hovered (the preview follows) and clicked, the trail's "<" and
    crumbs pop. A push slides in from the right over 0.15 s, a pop from the left; a filter does not slide. Lists that
    depend on where the player stands are ordered when entered and when popped back to, a thing new to the list after
    the rows held, put right once when what they waited on arrived (the cursor staying on its thing); a record draws
    the page again only when a row it shows would say something else (`rowSaying`, asked of that entry alone), a
    move only when a distance shown would read differently. Loading never blocks, and has one owner (`L` in BookTab:
    every background reader registered once, `C.BookReaders`, each its words, whether the place shown waits on it, how
    far it is and its slice of work, the page's frame loop running each): the journal, the search's index, the places,
    the Market's every item's facts; the page says ONE status from them, every reader it waits on by name over one bar
    (the first's own share, never going back while it leads, the wait ended when the page hides: averaged shares froze the bar as one reader finished, 2026-12-05), the bar while a list has nothing yet, else its last line
    ("Still reading your journal (62%)"), drawn in the frame it has all arrived (two at once, the Market's own line
    and the bar, 2026-12-04). A list is laid out as numbers and given frames only for what its view holds and a view
    either side, on a scroll of the page's own (`UI.slots`, `UI.paint`; the Market's 7,597 items once made 7,597
    buttons); a Market row's name and words are made when first painted. Find: `Find.lua`'s inverted index (exact prefix matching and ranking), built in the
    background from login; Home's search row made a box in place on cross (`WowCompanionFindBox`, focused, nothing
    more), the words' matches on Home itself under it (no place of its own; circle clears them); scored a slice a frame (`F.Match`, `F.Score`; the reader "Finding matches", first of
    the readers), the last search's rows shown whole until then, the first 100 kept in a bounded heap as they are
    scored (a first letter's 1,232 matches were 41 ms in one frame), the hits shown and drawn in a frame after the
    scoring's last; the box living while its row is on screen. The Map's fog is laid over the view at once
    and its margin a slice a frame after (`UI.fogMore`). `Book.lua`'s pure fold, `python -I tools/test_book.py`; the real journal `python -I tools/book_real.py` and
    through the real tab `python -I tools/book_replay.py` (counts only: what arrives said and bounded, every list in the
    order its words say, every entry reachable, no draw for a record that changes no row, frames under 8 ms at a
    player's pace, the preview framing its thing, every creature a window placed a spot, a thing's page under 8 ms).
    The solver against ground truth: `python -I tools/sim_places.py [seed] [minutes]` (a simulated city walk, sensed only as
    measured, written by Harvest's Model.lua and folded as the game folds it: each creature's true places while seen and
    over its lives in the drawn ground, the ground drawn over the ground stood on; `tools/test_sim_places.py` runs the
    seeds it once got wrong and fails unless every creature's true places are all drawn).
    **Every read of another addon is `Sources.lua`'s** (the walking maps and `S.EGLink`, `S.DropTables`, below; the test holds every other file to it). **The Compendium is the companion's source of places** (`Provide.lua`, the player, 2026-12-05): the `itemSource` capability (`npc`, `object`: its places; `sources`: every shop a read of ours or theirs holds an item, every creature whose corpses held it; `npcName`) and nav's `nearest` (its needs, the player's continent first) and `find`, so Errands, Loot's names and the agents read what Harvest and other players recorded, a creature's place asked of the solver in the background (`C.BookWarm`).
    **The walking maps are ours** (player/research/own-walking-maps-2026-12-04.md, docs/proposals/own-walking-maps.md),
    built offline from the game client's own files by `tools/nav/` (the developers' Python with numpy and scipy, not `-I`:
    `casc.py` reads the client's local storage, `geometry.py` terrain, holes, liquids, buildings and doodads' collision,
    `surfaces.py` each 1.04 yd sample's surfaces, walls, steps (1.6 yd), drops (14.57 yd) under the game's 50 degree
    slope, `reach.py` the map's walk components and one search from `TaxiNodes`' flight and transport nodes,
    `pack.py` the data addons; `build.py <map>`, `reach.py <map>`, `pack.py <map>`, about four minutes a continent,
    cached in `%LOCALAPPDATA%\wow-companion\nav\<build>\`; `compare.py` and `polestar_ref.py` measure against
    Polestar's maps, which are never an input; `python tools/test_walkmaps.py`). Each continent is load-on-demand data
    addons in the WowCompanion group needing the Compendium: `Compendium_Walk<map>` (its components' reach, the
    drops between them, which part holds each tile) and `Compendium_Walk<map>_<n>` (the tiles, about 2 MB each,
    every surface kept); Kalimdor 15.7 MB in 9, the Eastern Kingdoms 12.2 MB in 7. `Sources.lua` loads the map's
    addon when the map is first asked about and a part when a tile in it is, one load a call and never in a fight, reads
    a tile in slices (`S.Ground`, the last 4 kept) and seeds the reach from the player's walked points (`S.Reach`:
    a point seeds the floor it stood on, the one its height allows, nothing where more than one is), a walk over
    components and drops, not cells; an instance map with no maps (instances) is every cell ground, and a tile that
    cannot be told (a part that would not load) is ground too. **Other players' records are claims beside Harvest's, never folded into them** (the player, 2026-12-04: "integrate them, though the compendium still should distinguish between seen/unseen, even if subtly"): `Compendium_EGLink`, a data addon of our own in the WowCompanion group (install lays it down; loaded at login, 2.6 MB, read in 31 ms in Lua 5.1), holds EG Link's Forever data (Efficient Games, CC BY 4.0, credited in its `LICENSE-DATA.txt` and the Compendium's Credits page), made by `python -I tools/data/eglink_pack.py` (`tools/data/eglink.py` fetches the source at a pinned commit, cached in `%LOCALAPPDATA%\wow-companion\data\`; every build combined as EG Link combines contributions: facts the newest, counts added, positions unions), one string a record, parsed when first asked (`Claims.lua`). Beside it `Compendium_DropTables` (in the group, 651 KB, read in 9 ms in Lua 5.1), Forever Drop Tables' shared drop counts (valcheffnet/DropTables at a pinned commit, CC BY-SA 4.0, so the pack is CC BY-SA 4.0 too: its `LICENSE-DATA.txt` carries their credit and the notices of what they import), made by `python -I tools/data/droptables_pack.py`: each mob's kills, corpses, drops, coin, skinning, the cells of its 50 x 50 grid it was killed in, and how many of its corpses were counted on the Forever beta (Blackthornes Farmer's import; the merged counts never say which drops were); never its names (a mob no player named takes QuestieDB's, untold). `Cl.Npc` carries its counts as `drops`, a creature only it counted is an unseen entry placed in its cells (each on the zone the game puts at a continent's cell), and its pages and an item's show them under "(Drop Tables)" labels, its own source rows saying the beta's share, never summed with EG Link's. `Book.lua`'s `B.Claim` keeps a thing's claims beside its entry (`e.claims`) and makes one Harvest never recorded `unseen` (its maps the claims'; a record of ours makes it seen and its maps ours alone); its kind, services and quests count its claims, its one gap is a visit (none for a creature or an object: To do never floods with every mob others killed), `B.Claimed` says a fact of theirs (a need answered by it, as Repair's). The tab folds them a slice a frame once the journal is read; an unseen thing's row is a little greyer with its icon fainter, its pins fainter, its place theirs (`FX.claimPlace`: spots within a window's reach of where they stood at it, drawn fainter; else the ground within 42.3 yd of where it died, `G.Discs`, which answers how far and whether inside, drawn as faint dots where its killers stood, never a traced shape: a hundred discs' edge made each frame of the map's ease 15 ms); the search holds no creature or object only others saw (thousands: each letter's list was 52 ms), its rows made for its first 100 hits in its order (`FX.SHOWN`); a page shows theirs under "(others)" labels (services and quests ours lack, their shop or lessons, each ware confirmed or not by a whole read of ours, their corpses' counts beside ours, never a rate confirmed) and a Source section last (the build, how many players' files, the file's link at the commit). A quest's page has
    theirs too (its levels, the quests before and after it, what it asks and gives, who gives and takes it), an item's
    who sells it and each way it came with its sample ("2 of 5 looted"), a flight master's where they flew from its
    node (cost and time); a thing we saw keeps faint marks where they saw it on its map, never one of its places. **Every read of the game is `Game.lua`'s** (`HarvestChecklist.Game`, as
    Harvest's `H.Read`): what the game hides (a secret value, in a battleground, an instance or a fight) and an answer
    missing a part (a tooltip with no second line) are unknown (nil), never compared, joined or indexed (a creature's
    tooltip text compared in a battleground, 2026-12-04); `tools/luarules.py`'s game-read rule fails a read of the
    game's anywhere else in the addon, and the window test's and `book_replay.py`'s stand-ins answer with secret
    values (throwing at any use but `issecretvalue`) and tooltips of every shape.
- `player/modules/`: the agent's modules, one `<Name>.lua` each, in the player's data. A `module` step
  writes the file (`src/modules.rs`), which regenerates the addon's `Modules.lua`
  (gitignored, reread at every /reload) and also runs it at once. The file is the only copy: deleting it removes the
  module at the next /reload (saved copies outlived their files, 2026-11-28).

**Art is drawn by tools (`tools/make_*.py`), and every round shown to the player
is committed before the next is drawn**: a tool clears its old textures only
through `tools/artout.py`, which refuses to delete anything uncommitted. One line
per round goes in `docs/looks.md` (options, pick, commit); the looks not picked
leave the working tree after the pick and are fetched back from that commit when
wanted. A tool used only for a trial is committed with it and removed after.

Build with `CUDAARCHS` set to the GPU's generation (the profile says which; one
generation skips most of ggml's CUDA build);
libclang is in `C:\Program Files\LLVM`. No Lua here: check addon files with
`python -I tools/luacheck.py [file]` (compiled with Lua 5.1, the game's: syntax and the compiler's limits, 60 upvalues a function; no file: every addon, player addon and module file) and `python -I tools/luaglobals.py`
(globals nothing defines: a local used above its line, a misspelt API name), and
`python -I tools/luarules.py` (the game-code rules below, checked in our code:
opening or changing Blizzard's frames, any call Blizzard refuses to an addon in
a fight made outside Engine.lua's helpers (`WC.MarkFocusable`, `WC.FrameHidden`...;
the list is read from Blizzard's source), the click-edge trap; `rules: ok <why>`
in a comment accepts a line; `--self-test` after changing a rule).
Tests: `python -I tools/test_all.py` runs every check side by side, each timed (every `tools/test_*.py`, the three Lua checkers, the dependency checker and `cargo test --workspace`; `--no-cargo` for seconds; a check that cannot run here says why); the release workflow runs it and builds only when it passes.

## Running it

- `wow-companion run` (options from `settings.toml`, written by the setup window;
  `run <AddOns> mic=<name> …` overrides them)
  (one talk button, everything said to the agent; L1+R1 by default is dictation
  into chat)
  **Conversation slots**: a chord (L1, L2, R1, R2 by default) held with the talk
  button sends the request to that slot's own conversation (`thread-l2.txt`…; files
  and commands use the key, the player sees the name they gave it, and the agent's
  prompt names both); slots run side by side. **L2+R2 by default is Quick** (`agent::QUICK_SLOT`): Sonnet at low effort (Haiku was too weak, the player, 2026-11-10), 12 turns, a trimmed export, for chat, links and buttons. Asked to start over, the agent sets `fresh` and the
  conversation begins anew after its answer. Home is free. Only the main conversation can `look`.
  starts the companion. It runs from a copy (with its DLLs) in its own folder under
  `%LOCALAPPDATA%\wow-companion\bin`, so `cargo build` works while it runs.
- **For players: `wow-companion start`** (the setup window's Start with Windows):
  a watcher with a tray icon starts `run` hidden when Wow.exe appears; the
  companion exits cleanly when the game closes (only when the watcher started
  it: it holds the mic, which keeps a Bluetooth headset on its 8 kHz hands-free
  link), and a crash is restarted at most 3 times in 10 minutes. `stop` ends
  companion and watcher cleanly. A second `run` refuses (a lock). Logs:
  `%LOCALAPPDATA%\wow-companion\companion.log`, `crash.log` (crashes), `failures.log` (a tool's tick, a commit, an extension).
- **Never kill it.** `wow-companion restart` asks it to move onto the newest build:
  it waits for no button held and nothing said still unfinished (a clip at the
  speech engine, words being gathered, a request queued behind another), starts
  the new copy, which opens its mic and loads; the old copy then leaves its agents
  running, closes its mic and exits, and the new one takes over once it is gone.
  **A request outlives the copy that started it** (`src/runs.rs`): an agent runs
  detached and writes its stream to `runs\<job>\` in the companion's folder, so
  the copy that takes over, or the next start after a crash, follows it to its
  answer. Killing it still has wedged a Bluetooth headset's voice link.
- `wow-companion doctor <AddOns>` checks the whole chain in seconds: game,
  companion, watcher, auction data, the player's data (its last commit, files changed since), restart, agent, slots, bells, heartbeat, mic. Run it first when
  something seems broken.
- Also: `install <AddOns>`, `loaded [AddOns]` (whether the running game has loaded the last install: its `WowCompanion_Build` read through the strip), `tell <conversation> <text>` (a request from Dev, the developers' session; `note`, the same from the companion's own tools; `ponder`, a note whose run begins with the conversation's thinking time, which an agent runs on a question a turn cannot hold), `think <AddOns> <text> [keep]` (the agent's
  answer, sent nowhere), `context <AddOns>` (what the agent and Whisper are given),
  `miccheck <mic>`, `reconnect`, `buzz`, `transcribe-stream <model folder> <clip.wav>`
  (the streaming engine on a clip at the pace of speech, with its time to final text).
  Each scan kept is new data for the conversation named by `scan_watch` in
  settings.toml (`market::tell_watcher`): a `Sender::Think` note in that conversation, a
  request like any other (its line, progress, cancel; a takeover follows it), whose run begins with its thinking
  time (`Session::start_thinking`, `agent/think.md`: a fresh high-effort session on the
  model `think` names in settings.toml (else the conversation's), below normal priority, that works on its own questions and leaves its journal and a brief),
  then its own turn. Both start from `market.py visit` (its predictions due, scored; the
  fund's ledger; its journal). The journal is `tools/journal.py` (`player/journal-<conversation>.json`):
  beliefs as explanations with probabilities, questions, predictions only the tool scores;
  `--of money` is the one every conversation shares, on making gold, and any journal is
  readable by every conversation.
  Every tool finds the game's folder and the house it reads by default through
  `tools/game.py` (settings.toml's `addons`; the faction of the character the export
  last saw), never a path or a faction written into it. Importing game also puts the
  tools' packages (`tools/requirements.txt`, checked by `python tools/test_requirements.py`)
  in reach: the setup window's Python card installs them with pip into
  `%LOCALAPPDATA%\wow-companion\python\<version>` (`game.PACKAGES`), since `python -I`
  never reads the user's site-packages.
  The archived auction house scans are read offline by `python -I tools/market.py`
  (`sales`, `gaps`, `dips`, `history`, `visit`): what left each house between its last two
  scans, stackable goods selling at different prices on the two faction houses, the dips
  to buy, one item's floors and buyers. `python -I tools/backtest.py RULE.py` (the developers'; the
  agents are never pointed at it) runs trading code scan by scan on `paper.py`'s Fund (`step`), so a backtest settles as a
  replay's paper fund does.
  **Blizzard's auction data** (docs/proposals/auction-api.md): every auction of the three
  houses of the player's ruleset with its own ID and time-left band, from Blizzard's API
  with the player's client (`%LOCALAPPDATA%\wow-companion\blizzard.toml`, never the repo;
  written by the setup window's Auction data card, `crates/settings/src/blizzard.rs`: the
  region from the game's Config.wtf `portal`, the realm type chosen; its Test is
  `auctions.py test`).
  The watcher (`start`, not `run`) runs `python -I tools/auctions.py tick` every 5 minutes
  (`src/auctions.rs`, hidden, below normal priority), game open or not, until `stop` or its
  Quit ends it; a failed tick goes to failures.log, and doctor says how long since each house
  was fetched (`auctions.py last`); the tool fetches what is due, keeps new content, derives
  each auction gone `early` (its band outlasted the pair: bought or cancelled) and each
  `filled` (units bought out of one that stayed), split by `auctions.side` into filled, cheap
  (at or under the cheapest of its item that stayed: buy-consistent), dear (above it: a
  commodity's cancelled, the house filling cheapest first) and alone; `auctions.demand` is
  the one count of them (the board, `crafts.py`, the tooltip), and writes
  `WowCompanion_Market\Sales.lua` into the game's AddOns (gitignored) for Market's item
  tooltip (`Tips.lua`, filled and cheap). Nothing past 30 days (Blizzard's terms). `auctions.py gone <item>`
  reads it; `tools/test_auctions.py` tests the rule. The snapshots are scans to
  `market.py` too (`auctions.scans`, ids `api:<house>@<time>`, kept `market.MED_H` before
  each house's newest; their bands narrowed by how late each was fetched), beside the
  game's, a scan and a snapshot within a minute counted once; a scan's items are read
  when a tool first asks for them; `tools/test_scans.py`.
  Farms for a level are listed by `python -I tools/farm.py` (`mob`; the
  character named with `--character`, its export's Skinning; each farm's expected gold an
  hour with and without gear and recipe drops, an hour's standard deviation and kills per
  rare drop, sorted on any column with `--sort`): every corpse with a known result counted
  together, the loot recorder's and other players' on Forever (EG Link, `eglink_pack.Pack`'s
  combination, cached in `%LOCALAPPDATA%\wow-companion\farm\`), and the player's own pace;
  `farm.py sources` goes from the market back: what gold left the house and every way
  each item comes (drops, skins, nodes, fishing, containers, vendors: EG Link's; recipes: the game's).
  The client's own data tables (DB2s) for the running build are read offline by
  `python -I tools/gamedata.py` (`recipe`, `item`, `table`): fetched from
  wago.tools once per build into `%LOCALAPPDATA%\wow-companion\gamedata\`. What
  only the server knows (who trains, sells, drops) is never in them.
- The conversation survives restarts (`%LOCALAPPDATA%\wow-companion\thread.txt`;
  delete it to start fresh). The agent's rules are `agent/rules.md` (and
  `agent/quick.md` for Quick; the core, whose first section names the topic files in
  `agent/` an agent reads before that work: money, auction, bags, gear, errands, code...), read by the CLI at every request
  (`--system-prompt-file`, `--system-prompt-snapshot off`): an edit applies at the
  next request, with no build.

## The channel

The PC reaches the game with two tricks, and the game reaches the PC only at a
reload (and through the data strip, below). **A live two-way path exists and is
measured, unused** (2026-11-22, docs/history.md): addon enable states in the
character's `AddOns.txt`, written by `C_AddOns.SaveAddOns()` and reread by
`C_AddOns.ResetAddOns()`, a 16 ms round trip.

- **One inbox** (docs/proposals/reliable-channel.md, `src/inbox.rs`): the
  mailbox's `Mail.lua`, which the game reads at every load. It holds every batch
  sent this session as a numbered write (with its steps; a progress line only
  until a newer one), and the ledger's unsaved lines and jobs. The PC replaces it
  whole at every send and ledger change (written beside, renamed over): the game
  reports an empty or half-written Lua file as a Lua error, which opens its error
  window. The session's writes are kept in `inbox.json`, so a companion that
  takes over goes on numbering. They are one game process's: a game killed saves
  no count, so its relaunch has the dead session's number, and at each new session
  the inbox keeps only the dead one's count, never its messages (a relaunch re-ran
  writes 1-15 and heard none of the new companion's until 16, 2026-12-05).
- **Slots**: 512 load-on-demand addons, `WowCompanion_S001…`, each its .toc and
  a Slot.xml naming `..\WowCompanion_Mailbox\Mail.lua` (a path from the game's
  root is taken inside the slot's folder and fails). Each loads once per UI
  session and reads the inbox as it stands; a `/reload` refills them all. New
  slot folders need a full game restart. The game counts its own slots and
  offers the Reload button once at 16 left (of slots or bells); with all 512
  bells rung the PC buzzes the pad three times.
- **Bells** say "write n is in the inbox": `Signals\g<set>-<n>.wav`, a set per
  session (`loads % 3`), each empty until rung, never emptied while its session
  runs; the first send of a session empties any of its set left rung, and each
  send rings every bell up to its own. The addon plays the bell after the last
  write it handled every 0.1 s and asks `C_Sound.IsPlaying` 20 ms later; a ring
  loads the next slot, which handles every write of the session newer than that;
  the next bell waits for the next 0.1 s (asked at once, a busy moment's false
  ring repeated, nine slots in a second). While the heartbeat is stale it asks every
  0.5 s. **An empty bell reads as playing until the game's background open of it
  fails**, several frames at a busy moment, up to five in a row: such a ring
  finds nothing newer and spends a slot, nothing else. **All bell files go
  through `src/bells.rs`, which holds the rules the game forced on us** (a bell
  over 174,762 bytes, a long sound streamed, never a missing file, every write
  retried and reported). Never write a sound file the game reads any other way.
  Polling runs from `OnUpdate` under `pcall`, never a ticker, and errors show
  once in the window.
- **Game to PC** is SavedVariables, written at `/reload` and logout only (measured:
  nothing else reaches disk while playing). The export carries character, bars,
  chords, macros, spellbook, reach, code runs, Lua errors from non-Blizzard addons,
  and the channel's counts. The agent's `look` offers a Reload and resumes after
  it. Data our code draws on screen may be read by screenshot to skip a reload (the player's rule, 2026-11-10). **The data strip** does it for kilobytes: `WowCompanion_Strip.Send(text)` draws colour cells in the bottom-right corner, and the companion itself decodes them (`src/strip.rs`; captured by `src/duplication.rs` through DXGI Desktop Duplication in the desktop's own format, SDR or HDR undone back to the bytes drawn; GDI made the game stutter, the legacy duplication returned HDR-raised colours; the companion is the one reader: the game shows one strip at a time and queues the rest, each until the companion answers `read` with its key, and a read's text is filed by its id for the one waiter registered for it before its Lua was sent, a read nobody waits for dropped (an agent's detached `wow-companion strip --watch <s> <file> <id>`); within a turn `strip --chat` and `strip --send <lua>` ask the running companion to put the Lua through its channel and read the strip). Measured 7.8 KB in one shot. **A process that reads the screen keeps the game composited** (`src/composited.rs`: a 2x2, nearly transparent, click-through, never-focused, always-on-top window of ours at the top-left, made with the capture session): each capture otherwise switched WoW off independent flip and back, and the switches cost frames (120 fps to 116 at any graphics setting; 120 with the window, 2026-11-12).
- **The heartbeat**: while the companion runs, one of two `pulse` bells exists
  and swaps every 4 s; `Status.lua` shows the minimap button in colour on a swap
  seen recently, grey with a red edge otherwise, and yellow while the companion
  has said its mic is gone (a `status` message, sent on each change and after a
  reload).

## Changing the channel

**Never change how messages reach the game in the live game.** On 2026-11-10 five
changes in one night (shorter bells, deleting, quiet bells, polling more bells)
each broke delivery in a new way, the player went most of the night without
replies, and three sets of bell files had to be abandoned under new names
because the game held them open. A replacement runs **beside** the channel, on
its own files, and switches over only after its counts show it delivering for a
whole session. **Beside is not isolation**: a trial shares the game's sound
system, and slots it took would be the channel's, so a trial watches and counts
and never takes the channel's slots (the frame bells broke delivery
for an evening by taking them, 2026-11-11, docs/history.md); one that needs slots
brings its own. Asking a sound every frame made the game hold its sound files.
The slot bells were proven this way and became the channel on 2026-11-11,
replacing the message bells (`m1`..`m8`, polled every 0.5 s) and the catch-up
bells; the one inbox, on 256 slots of its own, replaced the slots' own inboxes
on 2026-11-14. Renaming files to escape a wedged one
is a sign the change should not have shipped, not a fix.

## The agent

`claude -p`, Claude Code at full strength (`--dangerously-skip-permissions`, every
tool that works in a turn: agent.rs `TOOLS`, the rest cost tokens and could not
run; no auto-memory, which is the developers'; repo root as working directory),
**Opus**, by the player's choice, at medium effort (measured against low and
high, 2026-11-22, docs/history.md). The prompt
goes on stdin. **The character is a file the agent reads, never the prompt**
(`character.txt`, `character-<slot>.txt` in the companion's folder): a request
after a reload says only that it changed and where each section is; a copy in
every such request filled the conversations to 940k tokens (2026-11-12). The
profile and that file's path are appended to the system prompt
(`agent-prompt*.md`, written each run). A conversation compacts at 20% of its
window (`CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`), or earlier while idle: 10 minutes
without an answer and past half that point, it compacts in the background
(`Session::idle_compaction_due`), never inside the player's next request. Its size after each answer goes to
the game (`context`, tokens of the window); a compaction is told the moment it starts
(`context` with `compacting`) and ends (the new size). Its answer is `say`
plus `steps`, the shapes the addon dispatches (chat, macro, press, reload, bar,
lua, module…), sent as one batch; at most one button per answer. Output is
streamed and shown as a progress line, one every 15 s at most (16 a request). Requests run off
the voice loop; one made while another runs shows as waiting. **The voice loop
must never wait on anything a request can hold** (a session's lock, a send): it is
what reads the pad, so a wait there is a dead controller and no rumble for as long
as the request runs. Locks, sends and lookups go on the request's own thread. The agent must never
wait for the player inside a turn (its answer is invisible until done): waiting
goes to a detached process.

## Designing for the agents (the player's terms, 2026-11-30)

The in-game agents are meant to think, not to follow a script; every change to their
rules, tools or wakes is judged by whether it widens or narrows what they consider.
- **Tools, information and permission, never strategies.** No lists of strategies,
  options or tactics in their rules or wakes: a list becomes the edge of their search
  ("a more featureful box"; L2 stopped at the dip list it was handed, 2026-11-30). A
  permission is written generally, in the profile, never by naming tactics.
- **Facts, not verdicts.** Numbers they reason with (idle gold, gold efficiency, stale
  stock, scores of their own predictions) are shown as information; no black-box score,
  cap or threshold decides for them, and no limit the player sets on their choices.
- **Findings, not "never".** A measurement goes in as a finding with its evidence, a
  belief to test; piled-up cautionary rules are a measured cause of agents stopping.
- **Fix the setup, never the decision.** A Dev message never tells an agent what to do
  in its own domain (make a position, buy, look somewhere); when an agent misses, find
  what in its rules, tools or wakes made the miss natural. "Don't tip it off" means no
  message at all.
- **Judged by evidence, not one answer**: evals, the replay (`tools/replay.py`: a scan's request as live, thinking time then turn, on any models, with a paper fund, `tools/paper.py`, settled by the later scans), the
  ledger and journal over weeks.

## Rules for game code

@docs/game-code-rules.md

## Facts about the game and this kind of setup

- **Gamepad bars are slots 181–272**: top 181–184 (d-pad alone), left 185–192 (L2),
  right 193–200 (R2), bottom 201–208 (L2+R2), the in-form page 265–272 stands in for the bar
  `GamepadStanceBarOverride` names (3: R2), extra action 397. On every bar, buttons 1–4 are
  d-pad left/up/right/down and 5–8 the face buttons (square/triangle/circle/cross;
  X/Y/B/A on an Xbox pad).
- **The headset is in the profile.** A Bluetooth headset's hands-free link can be
  8 kHz and hiss whenever audio plays; push-to-talk feedback is rumble (one firm
  pulse on press, one soft on release), with beeps off (`cue=hands-free`), and the
  mic stays open since switching to hands-free outlasts a press. A mic Windows
  still lists that delivers nothing for 1.5 s is reconnected in place
  (`KSPROPERTY_ONESHOT_RECONNECT` on that mic's own endpoint only, as Sound settings' Connect does) and the window
  says so; a mic that is gone (unplugged, or the headset taken by a phone) is
  waited for quietly and picked up when it is back.
- **Every dropped clip says why in the window**: too little audio, nothing heard,
  only Whisper echoing its prompt (cut off when it prefixes real speech).
- **Names are first and last** ("First Last"; `UnitName` gives only "First"). The
  addon resolves a spoken name for whispers.
- **Other addons are integrations, optional**: `integrations/<AddOn folder>.md`
  holds what we know of another author's addon (API, terms) as the stock addon is; an
  addon of ours (the Simple Controller suite, Buffs, Fonts, the player's own) carries its
  note in its own folder, `Agents.md`, so the note goes wherever the addon goes; the
  agent is given only those whose folder is installed (`integrations` in context.rs). Our code guards every call
  (`if Polestar then`, pcall) and works without them. Another player has others.
- One client per install: two running at once both consume slots and bells.
