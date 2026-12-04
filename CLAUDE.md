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
  `session.rs` (the game's UI session, read once from Link's save: the inbox's writes and their bell set come from it), `runs.rs` (an
  agent's run on disk, any copy follows it), `settings_page.rs`
  (the settings page's half here: `status` with the settings and the mics
  Windows lists, its `bind`/`set` commands; a change is written to settings.toml and the voice loop takes it between
  presses, `voice::change`, never a restart), `restart.rs`, `install.rs`, `agent.rs` (the agent; its
  rules are `agent/rules.md`), `bells.rs`, `heartbeat.rs`, `doctor.rs`, `modules.rs`; its life:
  `lifecycle.rs` (one companion at a time, clean exits, pause, two clients),
  `watcher.rs` + `tray.rs` (`start`: wakes it with WoW, the tray icon, Blizzard's auction data fetched always, `auctions.rs`, the combat log file read while the game runs, `combatlog.rs`),
  `crash.rs` (crash.log, a panicked request ends failed), `video.rs` (the YouTube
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
    `Style.lua` (Blizzard look, glyphs, the vine dividers `WC.Style.Vine`/`VineLine`; `ListPage`, a list beside its chosen item's details; `List`, its rows, with `list:Label(i, text)` over a run of them; `Levels`, a list of sets entered with cross and left with circle; `Ledger`, those details as bands and plates (the Loot and Compendium tabs'); every page's parts, which a page builds from rather than copies: the palette, `Stone`, `Well`, `Spine`, `Heading`, `ChoiceRow`, `Button`. **Every stop in a list is one of the list's things, and a press never changes the list in place** (the player, 2026-12-04: "forcing it into the existing list box because it's a list"; player/research/grouped-lists-review-2026-12-04.md): a group is never a row, no heading the cursor lands on, nothing that opens or closes. Ask what the group is to the player: a set they pick one of is a level (cross in, circle back, `WC.Style.Levels`) or, few and fixed, a view (`WC.Window.Views`, the menu's filter); a property of rows they read through is their order and a label between runs (`list:Label`, never a stop); a part of one thing is a section of its details (`WC.Style.Ledger`). A tree only where the game's own screen for that data is one, built as Blizzard's is. A new shape is a new part in Style.lua first, agreed, never an improvisation inside a tab (the Loot tab's folds spread to the Compendium by citation); `tools/test_checklist_window.py` presses every row of the Compendium's, Explore's and the Loot tab's lists and fails a press that changes the rows under the same head),
    `ScrollBar.lua` (our windows' scroll bar and the chat's dividers, `WC.ScrollBar`),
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
    and Settings' Status), `Providers/` (price, nav, gear, itemSource,
    guide, Polestar's pins), `Aim.lua` (`WC.Aim`, the one aim: what the nav arrow and the "aim" pins point at
    and which page set it, its one pair of words; Explore, the Compendium and Loot share it, so one's aim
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
    blocked-action notices). `TaintAudit.lua` the developers' taint audit (every value an
    addon wrote that Blizzard's globals reach, run live: `python -I tools/taint_audit.py`). `Window.lua` (the window and its tabs: Chat, Settings showing Core's page, Status its last section;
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
    `python tools/test_simplecontroller.py` (every chord, hold and slot choice). In game,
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
    changes to other addons' interfaces and the game's (`AuctionatorButtons.lua`: Replicate Scan and Quick
    Scan buttons on Auctionator's tab in place of its Full Scan; `ChatDraft.lua`: a chat draft emptied when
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
  - `SimpleController_Keyboard`, an addon of the suite (needs the core, for its notices). Its
    `ChatSend.lua`: a send closes the chat box (IM style keeps it open with a controller;
    Classic hides the box from the cursor): while the box has focus, confirm is bound to a
    secure macro clicking Blizzard's own Send then Back buttons, out of a fight only (a
    protected frame inside Blizzard's chat frame, to bind it securely, broke the chat's layout).
    The controller
    keyboard over any focused text box, chat and fights included, opened by its key
    in Keybindings (read from the pad's state: a focused box swallows the binding; with the controller's cursor on a box, the key focuses it; with no box focused and the cursor out of every menu, the key is Blizzard's Open Chat, a non-priority override following the cursor out of a fight, and the chat box then opens the keyboard).
    The box keeps its focus; a plain catcher frame takes the pad's buttons while it
    is open, by the box (under it, or over where there is no room). Never writes into
    a box Blizzard forbids or locks against addon text; two auction boxes it does the
    job of, the words on a strip of its own: the search (straight to
    `C_AuctionHouse.SendBrowseQuery`) and a commodity's buy quantity (Done prices that
    many, Done again buys). Each trigger held shows its shortcuts as the pad's two diamonds
    (a panel under the keys says so; L3 is Shift, R3 Symbols), each a flyout (`Links.lua`; the word being written narrows it, the most
    picked first, `SimpleControllerKeyboardDB.picks`): links seen in chat (`ChatLinks.lua`,
    kept through reloads; `SimpleControllerKeyboard.Links(kind)`, which the agents read
    when it is loaded),
    what is worn and carried, quests, professions, who is online (`People.lua`,
    `SimpleControllerKeyboard.People()`, which Link's whispers read), the player's
    phrases and recent lines (`Phrases.lua`; a pick of one, or of an emote, closes the keyboard so cross sends it), and for chat its channels, commands and emotes (L2: channels, emotes, recent; a pick goes
    at the line's start, which the box takes as its channel); over the keys, two
    suggestions for the word being written, on L1 and R1 (`Words.lua`: names online, then
    words counted from chat, the player's own weighed more). `SimpleControllerKeyboard.Toggle`
    / `.Search` / `.Edit` (a box of theirs, told when the keyboard closes) for other addons.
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
    `WC.Trade`), `AuctionLength.lua`, `AuctionTab.lua` its tab in the Companion window),
    `WowCompanion_Pins` (minimap and map pins; the builtin pins and nav),
    `WowCompanion_Market` (`Market.lua` every replicate scan and the price
    history, `WC.Market`, `Trade.lua` trading: the one buy, post, cancel
    and mail collect, each in the trade record, `WC.Trade`; docs/proposals/ah-trading.md;
    `PostModel.lua` the one post path (`WCAHPost`, a press, its one way in: Blizzard's sell-frame
    checks, sent once and outstanding until the house answers or closes, every step recorded),
    pure, tested by `python tools/test_post.py`;
    `Ledger.lua` the fund's positions from that record (a plan per position, its revisions,
    what happened; the fund's buys must fit an open plan, no exit is ever refused), pure,
    tested by `python tools/test_ledger.py`; with the Agent loaded, the Prices tab:
    `PricesTab.lua`, `PriceChart.lua`, `Stats.lua` its tests, `python tools/test_stats.py`;
    `AuctionSearch.lua` the player's last search, `WCAHResults`).
    And `WowCompanion_Errands` (needs the Agent, Market and Harvest: agents add errands;
    `Sellers.lua` which vendors sell what, from Harvest's vendor
    records, `WowCompanionErrandsDB.sells`).
    The addons' dependencies point one way: an addon reads only addons its .toc names
    (OptionalDeps when it works without), and one hears an addon that needs it only on the
    bus (`WC.Send`/`M:On`) or through a registry it offers (`WC.Companion.AddTab`,
    `WC.Export.Section`); left: Core's `Tap.lua` asks whether Link is loaded.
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
    header holds them at a chunk's start), `Skills` (each profession's rank as it changes),
    `Units` (each creature seen: its level, reaction both ways, whether the player could attack it, tagged,
    unit class, sex, PvP flag, creature type, which interaction distances it was within out of a fight, a plate's unit behind
    the camera or not (whether a unit off the screen gets a plate: unmeasured), the player's drunkenness, whether it bears on
    a quest in the log and the quests its tooltip names, never one a player
    controls; world objects at the soft-interact target; the game's other interaction windows (bank, mail,
    flight master, innkeeper, trainer...) as dialog lines; gossip option IDs and icons), `Edges` (each creature's edges: its plate coming and going and each interaction distance or range of the
    character's own spells crossed while it has one (the rungs: one spell per distinct range in the spellbook, a "rungs"
    line with their yards; items not held answer no range), out of a fight, asked every 0.2 s as Blizzard's own range checks
    are, with the player's place, the client's clock in ms, the plate's alpha (0.4 times out of sight) and what the game told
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
    the journal last held, `HarvestCharacterDB.held`; `Layers` each layer move, `SHARD_TRANSFER`: a
    GUID's parts name no layer since build 71037), `Settings.lua` (Record, on once installed; Write the combat log, on once installed: on, `LoggingCombat(true)` at each login, never turned off; Harvest mode and its hidden plates, off until ticked: `Mode.lua` sets every nameplate setting Explore's "seen whole" needs and plates for creatures off the screen (with them off, plates come and go with the camera, `harvest.py edges`), and with the second the plates' four alphas at 0 (measured: plates and their events stay at alpha 0), the player's own values kept in `HarvestDB.modeKept` and put back at off and at every logout (the game's config keeps them), set again at login; one the player changes while it is on is theirs; a plate setting changed by anyone ends the journal's chunk, so the next header reads it). The companion copies each closed chunk off the save when it lands (`src/harvest.rs`,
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
    28-yard ring, the plates' reach coming and going, latency, why plates went, the camera from plates'
    screen places, walk-by fixes scored; `tools/test_plates.py` on a simulated save).
    `WowCompanion_Loot` (needs Core and Harvest) reads no event: its tallies, Loot tab, tooltips
    and `WowCompanion_LootText` are written from Harvest's records; a group's kills and corpses apart from lone ones (`party`).
    `Harvest_Checklist` (needs Harvest, Core and the Agent, reads Loot's tallies when loaded; in the WowCompanion group, so install and the release take it):
    the ground never walked and each cell's open questions (plan.md 6.1), the Companion window's Explore tab, no key
    of its own: a map of its own (never Blizzard's world map or minimap), the map's art and the
    player's arrow, the unwalked under a translucent fog feathered over the half cell by walked ground (`G.Fog`'s
    quarters, art by `tools/make_fog_art.py`; walked is one thing everywhere: seen whole, the cell's ground question
    answered), each thing Harvest saw with open questions where it stands: a creature only where its records prove
    (each bounds its distance from where the player stood: a plate within the reach, the interaction distances and
    the spell ranges within or past their measured yards, a window within interaction distance 2, `T.NEAR`, `T.RANGE`,
    `T.PLATE`, `T.WINDOW`; one life's bounds together, `G.Region`, a life its GUID's across reloads (Harvest's life
    line), a sighting no life names alone; inside that place its one database spawn when there is exactly one; a place
    holding a smaller one of the creature left out), an object in the cell it was
    opened from; the database never puts an unseen thing on the map: its spawns are claims about a
    world that changes by season, quest state and phase, the player, 2026-12-03. A creature is one ID: one row in each
    cell it is in, and three kinds of place (`T.Places`, its things `ctx.creature`'s): a spot (no wider than `T.SPOT`, a window's reach, plus the rounding of a record in whole thousandths; the
    spots of one ID that overlap one) a pin in the map's own icons (Blizzard's atlases); where it roams (a life whose
    bounds share no point moved, proven: each of its records' bounds a patch, shaded with a dashed edge, its row
    "wanders" with how many of it were seen at once at most); an area (wider, not yet a spot) drawn only while its
    row is lit; pins within a pin's width of a pin already standing join it, in
`C.Things`' order, a count on a badge at its corner; the same at a zoom wherever the view is; drawn whole over
the view's rim, never cut; answered things none),
    across the page with a band of details under it, always the cursor's cell, following it as it moves (its place, its open questions a row each, an icon and a
    name, the answered after them dimmed under a label that is no stop, the whys in tooltips; a creature the database lacks marked new; cross on a cell goes down into its
    list, the cursor on its first row, the cell unchanged: the page is one stop for Blizzard's cursor (the map; the band ignored by it) and walks its own over the map and the rows with the d-pad, cross and circle the window holds while the page has the controller, each from the page's one cursor state (re-set whenever Blizzard's binding stack takes them back); up from the top row stays there, circle is the map; the foot says what
    cross does there and the zoom mode's keys, `pad.prompts`); the d-pad
    (the page's `pad.move`) or a click moves the cursor (the pointer only lights the cell under it), cross
    or a click on a continent opens a zone, triangle (a right click) zooms in or out, goes out, in, home or to the nearest unwalked
    or nearest open question;
    a zone's map zooms from whole to a cell `CELL_PX` screen pixels wide (the mouse's wheel, its left
    button dragged pans; the view follows the d-pad's cursor), drawing only what is in view; square
    aims Polestar's arrow and pins at a cell's ground question while it is open, a row at its thing, let go
    when that question is answered. All of it computed in game, no PC step: `Grid.lua` the cells and RADIUS (pure,
    `python -I tools/test_checklist.py`), `Checklist.lua` each map's grid from `C_Map.GetMapWorldSize`
    and what is seen (every chunk of HarvestDB, read 4 ms a frame out of a fight from the first entering of the
    world, so a tab is normally ready when opened; the Compendium then solves the places of the player's map's
    creatures in the background, and until both are done shows one wait, never a growing list: what it waits on in
    the list's head ("Reading your journal", "Building the search", "Finding where things stand") over a progress bar
    (`Style.Progress`, the Prices tab's too) of how far it is (the journal's bytes read, `C.ReadProgress`; the places
    awaited found), places gone stale solved each frame while a fresh look waits on them; `C.LoadLog` the read's and
    the waits' cost, for a look through the strip;
    `MapArt.lua`'s `LOOK` the maps' one palette, no disc under any icon, held to floors by the window test,
    and the path live through `Harvest.On`; no saved table; a cell walked (`C.Whole`) when seen with
    friendly, enemy and minor enemies' nameplates on and always shown, reaching it (each chunk's session header; a
    setting a header lacks, as every one before schema 12 lacks the minor ones', counts as off; nothing recorded inside an
    instance stands on a map's cells), else only visited
    with what it lacked (`C.Visited`); `C.Walk` reads
    Polestar's walking maps: cells with no ground or water (fatigue sea included) and cells whose ground no
    walk from Polestar's fixed places or the walked path reaches ("unreachable") have nothing to ask, nor
    do cells whose ground the game puts on another map ("elsewhere", `C.Elsewhere`: `C_Map.GetMapInfoAtPosition`
    at each walking-map cell's middle; a child map's rectangle holds its neighbours' ground, where the player
    stands on those maps: Orgrimmar's held 205 such cells, Durotar's, the Barrens', Ashenvale's, Azshara's), and
    water and stacked levels (more than RADIUS apart) are facts of a cell; a level is seen once a path
    point with a height came within reach of it in 3D, when the walking maps give the levels' heights,
    `G.Lifted`), `Records.lua` (the journal's
    lines read back as the records `Harvest.On` hands over: one path for both, `C.OnRecord`),
    `QuestionRules.lua` (pure: what a record could still fill in about what Harvest saw in a cell; a cell is never
    complete (the player, 2026-12-02; `python -I tools/test_checklist_window.py` draws the whole tab on a
    stand-in of the game's frames and holds every text shown to it): a question is open until Harvest records an answer, then kept as a
    fact with what it said and when; nothing ranked or weighed; a quest giver's by the character's quest
    state as Harvest recorded it, `T.State`, and our own availability rule over the database's
    conditions, `T.Possible`: what it offers now, a quest possible now that no list of it was read while
    possible; the hand-in window of a quest ready now; where the database and its lists disagree, as
    answered facts; what a creature drops, asked only of one recorded as the player could attack it,
    or killed; docs/proposals/checklist-quest-states.md) and `Questions.lua` (the ground's own
    questions with them: which creatures stand here, what stands on stacked levels; `C.CellQuestions(map,
    cell)`, `C.Things(map)` (what the questions are about, where each stands), `C.Counts(map)`; `C.Facts()` the folded
    records, `C.NpcName`, `C.NpcNamed`), `Window.lua`, `MapArt.lua` (a map's art and explored overlays on a frame of ours, Explore's
    and the Compendium's). **The Compendium tab** (`BookTab.lua`; the player, 2026-12-04: the endgame is an in-game
    Wowhead that discovers by itself and guides to its gaps, browsed as lists, never the map grid): what Harvest saw
    and nothing of a database (the player: "leave db out in first pass"), by what a player comes with
    (`docs/proposals/compendium.md`, stages 1 and 2; the player: "organized like a database not organized around how a user
    would actually use it"): doors along the top, Find, Nearby (the door opened first) (everything seen here in one list, each row saying what it
    is, filtered by kind from triangle's menu: Everything, Vendors, Trainers, Quest givers, Services, Creatures,
    Objects, `B.KINDS`, `B.Holds`, `B.KindOf`: creatures and objects those no other kind holds; an object once opened,
    never a fishing bobber; an object that gave or took a quest a giver; a trainer one whose lessons were read or
    whose gossip offers lessons; services and a vendor from the windows opened and the gossip options' icons too,
    `B.GOSSIP`), To do (every item a visit, a kill or a walk would answer, `B.Todo`, in labelled runs: to hand in, to
    take, to visit (`B.Gaps`), never killed (a creature some character could attack: one kill shows its drops),
    spot not known (a creature placed only in areas); a row per thing and section, filtered by section from
    triangle's menu; drops are never a to-do), Zones (a row a zone, the player's first, then by name, and last
    "Place not recorded" (an older recorder's lists, no map): its count under Nearby's filter and the marks of what
    is there; cross goes into a zone, `WC.Style.Levels`: the list its things by name, the head naming it, circle
    back to the zone it left; a zone's page its map at the head's right with every thing a pin, and the names of
    what it holds), Find
    (the search: `Find.lua`, an inverted index of each listed entry's fields as the game names them (name, title,
    services and what it is, wares, lessons, drops from Loot's tallies, what an object gave, quests, zones), built
    in the background from login in the places' shared 4 ms slice and kept per record (a name the game sends late
    indexes its holders again); matching exact (every query word a prefix of some word: no typo forgiveness, the
    player's answer), ranking exact (best field, whole words, the exact text, distance, zone, name); the box first,
    typed through Simple Controller: Keyboard's `Edit` with the pad (a UIParent box of ours, `WowCompanionFindBox`,
    named safe in its Boxes.lua) or the keys, each change of the words searching again, the matches held until they
    change, each row saying why it matched; with no words, quick picks that open on what answers a need: repair
    (vendors whose record says so, schema 16: it fills as shops are reopened), mailbox, bank, flight master,
    innkeeper, auctioneer, stable master, and trainers by the kind the game gave (`C_Trainer.GetTrainerType`, schema
    17: class and weapon, profession, pet, and those read before a kind was recorded)):
    `Book.lua`'s pure fold of the records, by the character whose session it is, `python -I tools/test_book.py` (its
    generators held to Model.lua's fields and the dialogs Units.lua writes), and against the PC's copies of the real
    journal `python -I tools/book_real.py` (counts only; the search's rules property-tested in test_book.py too) and through the real tab on the window test's stand-in,
    walked as a player would, `python -I tools/book_replay.py` (counts only: every list (each door and filter) lists, opened before the
    journal is read too, in the order its words say, every entry reachable, rows drawn the frame their places are
    found, no draw for a record that changes no row, the order after a walk, every row's distance current after a few
    yards, no map left over, every creature a window placed a spot, no entry on a continent where a zone is named,
    each entry's name found by a search with only that name ranked before it, the index's size and build, a
    letter typed's work)),
    the d-pad's left and right the doors from the list. One list: what was seen on the player's map, nearest first by the distance its row says (`B.Distance`, the
    near edge `B.Place` speaks of: of where `T.Places` puts it with no database spawn, an object where its openings'
    reaches overlap, `B.ObjectSpots`; the nearest of its places: an area holding a spot is none of its own,
    `B.Apart`); Quest givers in labelled runs (`list:Label`, never a stop) by what there is to do: to hand in, to
    take, none now, not read; To do's everything by its sections; nothing here, the details say so;
    every entry the journal holds is in Nearby or a zone of the Zones door. The order is taken as the tab shows, the list
    (a door, a filter) or map changes, once the journal is read and the rows' places are found (asked of the places, the one truth: a
    count kept beside them leaked, the critique's fourth round; a place is never solved on the cursor's path, only by
    the queue, `T.Places` in a coroutine yielding between lives so no first solve passes a 4 ms slice a frame), and at
    every draw while no thumb is on the list, and at a draw after the player moved unless the cursor is in the
    details (a draw comes whenever a row's words, or the head's, would change with the player's place; the order a
    function of where the player stands, taken once the rows' places are current); never
    because a record came: a record redraws the list only when a row's words changed (each entry's as drawn kept), and
    one of a listed creature marks its solved place stale, solved again at the next tick, the old one answering
    meanwhile, drawn only when it came out different, so the list, the lit row and the cursor stay (the critique's
    second and fifth rounds); rows moving under the cursor (a new thing above it), the cursor follows its entry.
    A row says what the thing is: a creature's title as the game gives it first (its tooltip's second line,
    `C.NpcTitle`; unconfirmed in game), a vendor's wares (the kind most are, when more than half) and whether it
    repairs, lessons, a giver's quests by the game's
    own "!" (offered to this character by its own list) and "?" (complete in the live log, and the giver takes it: a
    list showed it active or ready, or its reward window opened), "quests not read" exactly when its gap says so, else
    how many to take and to hand in, or "none to take" with the day this character's list was read (a reward
    window, either line that wrote it, is a read of the giver), the service (a mailbox too), a
    creature's class, levels and kills, a node or a container named by what it gave most (the game names no object
    by ID), clause by clause while it fits the row's width (measured in its font); the game's own unread dot when a visit would read what its records
    leave unread (`B.Gaps`: wares unread, lessons read with a filter on or, read before schema 5, not known whole,
    quests never read, a place never recorded, a friendly titled NPC never spoken to); a heading carries its count and
    how many to hand in, to take and to visit, with their marks. An offer lapses when a later whole list of the giver
    (gossip or greeting, nothing hidden) by that character lacks it; a record on a continent goes on the zone the game
    names at its point (`C_Map.GetMapInfoAtPosition`).
    The chosen entry's ledger leads with the list's own section (Nearby's everything: the thing's own kind's), then
    "Still to learn" (opened from To do: "To do", its every item first), scrolls and is walked by Blizzard's cursor (cross on an entry
    goes in, each row a stop with its item's, spell's or quest's tooltip; circle or left back to the entry, `pad.circle`
    while in; "Seen in" only for a thing seen in more than one zone, cross on its row shows that zone; on a gap aims;
    the foot names cross and circle where the cursor
    is, "Details" only where the page drew a row): what it is and where (a spot's yards, an area's edges, where it roams), its wares at the standing read (coin,
    currencies and items; stock as left on the day read), lessons (the rank or level each needs; a filtered list said
    as whose read it was when the session named a character), quests (what to do first: to hand in, to take, in the
    log, then turned in, newest first; the game's "!" and "?" only where they mean what the game means; turned in said
    once, with its day), services (a service row's page is its NPC's), Loot's drops, what an object gave, what the journal holds of a creature (levels, kills, where it is known,
    first and last seen); a map at the head's right that goes to the chosen thing (its place and the player, never enlarged past the
    art; the other rows' spots dim, areas faint, the chosen lit with its area or roaming patches, the player's arrow; from one
    framing to the next on a map it eases, frame-rate independent, about a quarter second, no frame running at rest: the player, "jerks");
    whether a page has a map is laid by that page as it draws, one owner: on a narrow pane (the Small window's) and an
    empty list or a thing with no place on record no map, rows on two lines (`Style.Ledger`'s twoLine), on a low one a two-line head so two rows fit; square aims the
    one aim (`WC.Aim`) at its nearest place as its row says: its spots, else the nearest point of an area's edge
    (never an area's middle), let go when the player reaches it (a window of it, a kill, a loot, within a window's
    reach of a spot, inside the area) or it gets a spot.
    **Every read of another addon is `Sources.lua`'s** (Polestar's database: roles, sides and its quests'
    conditions as plain fields, and a creature's spawn points, which only place one Harvest saw; gathering nodes and walking maps behind an interface of ours;
    without it, nothing expected of a giver, and no cell groundless;
    the test holds every other file to it). **Every read of the game is `Game.lua`'s** (`HarvestChecklist.Game`, as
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
Tests: `cargo test --workspace`.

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
  `%LOCALAPPDATA%\wow-companion\companion.log`, `crash.log`.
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
  Quit ends it; a failed tick goes to crash.log, and doctor says how long since each house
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
  Farms for a level are listed by `python -I tools/farm.py` (`calibrate`, `mob`; the
  character named with `--character`, its export's Skinning; each farm's expected gold an
  hour with and without gear and recipe drops, an hour's standard deviation and kills per
  rare drop, sorted on any column with `--sort`): the
  loot recorder's own rates and pace first, the Classic database (cmangos classic-db,
  fetched once into `%LOCALAPPDATA%\wow-companion\farm\`) corrected by them second;
  `farm.py sources` goes from the market back: what gold left the house and every way
  each item comes (drops, skins, nodes, fishing, containers, vendors, recipes).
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
  takes over goes on numbering.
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
