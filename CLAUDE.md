# WoW Companion

Voice and agent control for World of Warcraft: Forever, played on a controller.
Hold a button, speak, and the PC side turns it into something done in game: chat
in the box, macros, bars, wheels, addon code, addons installed.

This file is what is true now, kept short because the in-game agent reads it on
every request. **How each thing was learned is in `docs/history.md`**; when a rule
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
without it, and an agent without it works from the player's requests.

## The player

**`player/profile.md` is this player's terms, preferences and setup**, sent with
every agent request. This file and the agent's rules are the same for every
player: a new preference goes in the profile, never here. Product rules that hold
for everyone: never play for them (casting, targeting, moving, and the step that
spends or sends are their press); addons are vetted and installed only after a
yes; don't reinvent what Claude Code has. Everything works with a standard
controller's buttons (four face buttons, d-pad, two shoulders, two triggers, two
stick clicks, the middle buttons): paddles, back buttons and touchpads are
extras a player may use, never required (the player, 2026-11-11).

## Shape

- `crates/pad`: the controller over raw HID (DualSense and other HID pads;
  rumble is DualSense output report 0x02). Which pad this player has is in their
  profile. Which bits are buttons comes from the pad, never a guess: Sony's
  fixed layout (the Edge's Fn and back buttons too; Bluetooth's report 0x31 turned
  into it), the XInput word, else the pad's HID report descriptor
  (`descriptor.rs`). Buttons have no names on the PC: the companion's keys (`talk`,
  and each conversation's chord `l1` `l2` `r1` `r2` `quick` `say`) are set by
  pressing them on our settings page in the game and stored as the bits plus
  WoW's names (`talk = "9:0x10 PADSOCIAL"`, `quick = "9:0x04+9:0x08
  PADLTRIGGER+PADRTRIGGER"`); the two layouts we know default to minus (Guide on
  Xbox), the shoulders, L2+R2 Quick and L1+R1 dictation. The held chord with the
  most buttons picks the conversation (`Keys::pick`, and Pad.lua in game).
  **Xbox pads go through XInput** (`pad=xinput`, `crates/pad/src/xinput.rs`): their
  state becomes a 4-byte report; Guide via `XInputGetStateEx`; rumble works.
- `crates/voice`: mic (`cpal`) and speech, its own crate
  so the CUDA build is not invalidated by edits elsewhere. **Two engines, both
  kept** (the player, 2026-11-11: Whisper is more accurate, streaming much faster;
  `speech=whisper|streaming`, chosen in the setup window): Whisper (the model and
  GPU backend the setup window chose) and the streaming engine (NVIDIA Nemotron via
  sherpa-onnx on the CPU, fed while the button is held; `stream_model=` its folder).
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
  `watcher.rs` + `tray.rs` (`start`: wakes it with WoW, the tray icon),
  `crash.rs` (crash.log, a panicked request ends failed), `video.rs` (the YouTube
  overlay, its own process; the YouTube app casts to it as "WoW TV" through
  `tools/tv_trial.mjs`, started by hand), `logfile.rs` (companion.log). What the OS gives (locks, processes, autostart) is behind
  `crates/settings/src/platform.rs`, Windows only for now.
- `addon/`: the in-game half, **one addon per job** (docs/proposals/addon-split.md),
  all under one collapsible entry in the AddOns list (`## Group: WowCompanion`;
  the 512 slots fold under a category of their own). One file per job inside each; files share nothing local
  and talk through globals (`WC`, `WowCompanion_*`) and the bus (`WC.Send`, `M:On`).
  Each addon owns its saved table, made by `WC.Saved` at its load. **Nothing class- or player-specific ships** (no default
  wheels, buffs or layouts): it is made per character on request or read from
  the game.
  - `WowCompanion` (Core, needs nothing of the PC): `Engine.lua` (`WC`: modules,
    bus, settings, `WC.AfterCombat`, the focus helpers, capabilities, `WC.Saved`),
    `Perf.lua` (`WC.Perf`: the game's per-addon profiler, spikes over 5 ms saved with
    what of ours ran in them, timed spans; every module event and message is one;
    read live with `python -I tools/perf.py`),
    `Conversations.lua` (the conversations as the PC names them, their labels;
    `WC.Conversations`), `Bars.lua` (the gamepad action bars: frames, slots,
    triggers, `WC.GamepadBars`), `Style.lua` (Blizzard look, glyphs, the vine dividers `WC.Style.Vine`/`VineLine`; `ListPage`, a list beside its chosen item's details; every page's parts, which a page builds from rather than copies: the palette, `Stone`, `Well`, `Spine`, `Heading`, `ChoiceRow`, `Button`),
    `ScrollBar.lua` (our windows' scroll bar and the chat's dividers, `WC.ScrollBar`),
    `Rows.lua` (settings rows as controller stops, `WC.RowStop`, `WC.SliderStop`),
    `SettingsPage.lua` (the one settings page, `WC.SettingsPage.Add` for each
    addon's rows, `WC.SettingsPage.BindingRow` for a WoW binding set by pressing;
    its own window, the minimap mark and Blizzard's AddOns settings open it),
    `Tap.lua` (the Companion button, one binding for everything of ours:
    `WC.Tap.Answer(order, fn)` in order, the Agent's window, the Wheel's placing,
    else the settings window; the talk button's tap with the companion, else a
    WoW binding), `Board.lua` (the toast
    and board; `WC.Board.Post`; `WC.Say`, our addons' notices, since `print` writes
    Blizzard's chat frame from our code and taints it), `Providers/` (price, nav, gear, itemSource,
    guide, Polestar's pins). Saved: `WowCompanionDB` (module settings).
  - `WowCompanion_Link` (needs Core): the PC bridge. `Link.lua` the channel
    (slots, bells, polling, the mailbox, dispatch to handlers registered with
    `WC.Link.Handle`), the companion's `status` (`WC.Link.Settings()`), the talk
    button (WoW's binding of it written from the companion's `settings.talk`, never
    in the Keybindings screen: a tap is the Companion button's, a hold the PC's
    push-to-talk, named by its `heard`), `/wc` (`WC.Link.Slash`). `Pad.lua` the pad's
    state and the one conversation-pick rule (`WowCompanion_PadSlot`, `WC.Pad.Latch`,
    on the chord names from `status`). `CompanionSettings.lua` the companion's
    settings rows (docs/proposals/settings-in-game.md: the companion holds them, the
    rows edit them with strip commands, `WowCompanion_Strip.Command`, one at a time).
    `Chat.lua` whisper lookup and the chat line (a line goes into the chat box the
    player opened, or waits for the next one; nothing opens it; dictation goes
    into another focused text box; for the auction search, onto the keyboard), the
    `chat` and `send` kinds. `Keyboard.lua` the talk button's tap on a focused text
    box opens `SimpleController_Keyboard` (which Link needs). `ChatWheel.lua` dictation without the agent (L1+R1).
    `Strip.lua`, `Status.lua` (minimap status). `Signals/`
    the bells. Saved: `WowCompanionLinkDB`. Core and Link with the agents off is
    the dictation product: the setup window's agent "Off" (`agent = "off"`), where
    install leaves out every addon that needs the Agent (by the .tocs) and the
    companion sends everything said to the chat box, with no conversation and no
    ledger: what would be a line is a `notice` message, which Link shows.
  - `WowCompanion_Agent` (needs Link): `Agent.lua` the Companion window's
    conversations, the waiting lines and board rows, the
    agents' kinds, `/wc`'s agent commands (`WC.Companion` for the files beside
    it). `Offer.lua` (what an agent offers:
    no button on screen, L3 presses it while the window has focus, the legend
    names it; `WC.Offer`), `WindowKeys.lua` (the window's pad: L1/R1 tabs, a page's d-pad and square; in a fight the Chat tab's),
    `ConvMenu.lua` (triangle on the Chat tab: links in view, Clear chat, Compact,
    Start over), `Steps.lua` (an answer's steps: batch, macro, bar). `Sandbox.lua` agent code (`lua`, `module` steps, the taint scan,
    blocked-action notices). `TaintAudit.lua` the developers' taint audit (every value an
    addon wrote that Blizzard's globals reach, run live: `python -I tools/taint_audit.py`). `Window.lua` (the window and its tabs: Chat, Settings showing Core's page, Status;
    other addons add theirs with `WC.Companion.AddTab`), `Transcript.lua` (lines
    only append), `JobsModel.lua` (pure, property-tested: `python
    tools/test_jobs.py`, needs `lupa`) and `Jobs.lua` (draws it), `Chords.lua`
    (name lookups, chord learning), `Export.lua` (the context
    export, bag contents too), `FocusLog.lua`, `ItemView.lua`, `LinkCatcher.lua`
    (recent chat and the agents' ways into the keyboard's chat links), `Modules.lua` (generated). Saved:
    `WowCompanionAgentDB`.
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
    `SimpleController`.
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
    (`Core.lua`: AddBar, AddExtras, OnEditor, AddTargetAction; `Say`, the suite's notices on a
    message frame of its own, never Blizzard's chat); `Keys.lua` the pure bar-picking rule,
    tested with the Bars model; `Buttons.lua` the suite's action buttons and bars
    (`ActionButton`, `ActionBar`): shown, pressing nothing, on the base `ActionButtonTemplate`
    with Blizzard's gamepad art and our own updates (docs/proposals/own-bar-buttons.md).
    `ChatSend.lua`: a send closes the chat box (IM style keeps it open with a controller;
    Classic hides the box from the cursor): while the box has focus, confirm is bound to a
    secure macro clicking Blizzard's own Send then Back buttons, out of a fight only (a
    protected frame inside Blizzard's chat frame, to bind it securely, broke the chat's layout).
  - `SimpleController_Spin`, a standalone addon of the suite (was an agent module): turning in the air
    scored, its bests in `SimpleControllerSpinDB`.
  - `SimpleController_Wheels`, a standalone addon of the suite: radial wheels opened
    from a bar slot (`/click WCWheel_<key> Macro`), secure, in fights too.
    `Ring.lua` the one radial ring (look, layout, stick aim, the stick capture and
    camera hold; `SimpleControllerRing`, which Link's chat wheel builds on, so Link
    needs it), `Wheel.lua` the secure wheels and `WCWheel` (agents fill wheels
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
    in Keybindings (read from the pad's state: a focused box swallows the binding; with no box focused the key is Blizzard's Open Chat, a non-priority override, and the chat box then opens the keyboard).
    The box keeps its focus; a plain catcher frame takes the pad's buttons while it
    is open, by the box (under it, or over where there is no room). Never writes into
    a box Blizzard forbids or locks against addon text; two auction boxes it does the
    job of, the words on a strip of its own: the search (straight to
    `C_AuctionHouse.SendBrowseQuery`) and a commodity's buy quantity (Done prices that
    many, Done again buys). Each trigger held shows its shortcuts as the pad's two diamonds
    (a panel under the keys says so; L3 is Shift, R3 Symbols), each a flyout (`Links.lua`; the word being written narrows it, the most
    picked first, `SimpleControllerKeyboardDB.picks`): links seen in chat (`ChatLinks.lua`,
    kept through reloads; `SimpleControllerKeyboard.Links(kind)`, which the agents read),
    what is worn and carried, quests, professions, who is online (`People.lua`,
    `SimpleControllerKeyboard.People()`, which Link's whispers read), the player's
    phrases and recent lines (`Phrases.lua`; a pick of one, or of an emote, closes the keyboard so cross sends it), and for chat its channels, commands and emotes (L2: channels, emotes, recent; a pick goes
    at the line's start, which the box takes as its channel); over the keys, two
    suggestions for the word being written, on L1 and R1 (`Words.lua`: names online, then
    words counted from chat, the player's own weighed more). `SimpleControllerKeyboard.Toggle`
    / `.Search` for other addons.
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
  - Extras, standalone (need Core only): `WowCompanion_Bags` (needs Simple
    Controller: Bags and Market: `BagsEvaluate.lua` a verdict per item, given as its sections,
    `BagSwap.lua`, `MakeRoom.lua`, `AuctionPost.lua` what to post (posted through
    `WC.Trade`), `AuctionLength.lua`, `AuctionTab.lua` its tab in the Companion window),
    `WowCompanion_Interact` (combat loot, an addon keybinding), `WowCompanion_Fonts`
    (live interface fonts, `Fonts/`),     `WowCompanion_Pins` (minimap and map pins; the builtin pins and nav),
    `WowCompanion_Buffs` (watched buffs per character, the glow), `WowCompanion_Alts`
    (every character's bags, bank, mail and gold, `WC.Alts.Count`; item tooltips),
    `WowCompanion_Market` (needs Alts: `Market.lua` every replicate scan and the price
    history, `Remind.lua` the scan errands, `Trade.lua` trading: the one buy, post, cancel
    and mail collect, each in the trade record, `WC.Trade`; docs/proposals/ah-trading.md).
    And `WowCompanion_Errands` (needs the Agent and Market: agents add errands).
    `WowCompanion_Mailbox` (needs Link) holds the inbox, `Mail.lua`, written by the PC.
- `modules/`: the agent's modules, one `<Name>.lua` each, in git. A `module` step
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
`python -I tools/luacheck.py <file>` (syntax) and `python -I tools/luaglobals.py`
(globals nothing defines: a local used above its line, a misspelt API name), and
`python -I tools/luarules.py` (the game-code rules below, checked in our code:
opening or changing Blizzard's frames, any call Blizzard refuses to an addon in
a fight made outside Engine.lua's helpers (`WC.MarkFocusable`, `WC.FrameHidden`...;
the list is read from Blizzard's source), the click-edge trap; `rules: ok <why>`
in a comment accepts a line; `--self-test` after changing a rule).
Tests: `cargo test --workspace`.

## Running it

- `wow-companion run` (options from `settings.toml`, written by the setup window;
  `run <AddOns> <model> mic=<name>` overrides them)
  (one talk button, everything said to the agent; L1+R1 by default is dictation
  into chat)
  **Conversation slots**: a chord (L1, L2, R1, R2 by default) held with the talk
  button sends the request to that slot's own conversation (`thread-l2.txt`…),
  shown as "[L2] …"; slots run side by side. **L2+R2 by default is Quick** (`agent::QUICK_SLOT`): Sonnet at low effort (Haiku was too weak, the player, 2026-11-10), 12 turns, a trimmed export, for chat, links and buttons. Asked to start over, the agent sets `fresh` and the
  conversation begins anew after its answer. Home is free. Only the main conversation can `look`.
  starts the companion. It runs from a copy (with its DLLs) in its own folder under
  `%LOCALAPPDATA%\wow-companion\bin`, so `cargo build` works while it runs.
- **For players: `wow-companion start`** (the setup window's Start with Windows):
  a watcher with a tray icon starts `run` hidden when Wow.exe appears; the
  companion exits cleanly when the game closes (only when the watcher started
  it), and a crash is restarted at most 3 times in 10 minutes. `stop` ends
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
  companion, restart, agent, slots, bells, heartbeat, mic. Run it first when
  something seems broken.
- Also: `install <AddOns>`, `tell <conversation> <text>`, `think <AddOns> <text> [keep]` (the agent's
  answer, sent nowhere), `context <AddOns>` (what the agent and Whisper are given),
  `miccheck <mic>`, `reconnect`, `buzz`, `transcribe-stream <model folder> <clip.wav>`
  (the streaming engine on a clip at the pace of speech, with its time to final text).
  The archived auction house scans are read offline by `python -I tools/market.py`
  (`sales`, `gaps`): what left each house between its last two scans, and stackable
  goods selling at different prices on the two faction houses.
  The client's own data tables (DB2s) for the running build are read offline by
  `python -I tools/gamedata.py` (`recipe`, `item`, `table`): fetched from
  wago.tools once per build into `%LOCALAPPDATA%\wow-companion\gamedata\`. What
  only the server knows (who trains, sells, drops) is never in them.
- The conversation survives restarts (`%LOCALAPPDATA%\wow-companion\thread.txt`;
  delete it to start fresh). The agent's rules are `agent/rules.md` (and
  `agent/quick.md` for Quick), read by the CLI at every request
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
  it. Data our code draws on screen may be read by screenshot to skip a reload (the player's rule, 2026-11-10). **The data strip** does it for kilobytes: `WowCompanion_Strip.Send(text)` draws colour cells in the bottom-right corner, and the companion itself decodes them (`src/strip.rs`; captured by `src/duplication.rs` through DXGI Desktop Duplication in the desktop's own format, SDR or HDR undone back to the bytes drawn; GDI made the game stutter, the legacy duplication returned HDR-raised colours; the companion is the one reader: the game shows one strip at a time and queues the rest, each until the companion answers `read` with its key, and a read's text is filed by its id for its waiter (an agent's detached `wow-companion strip --watch <s> <file> <id>`); within a turn `strip --chat` and `strip --send <lua>` ask the running companion to put the Lua through its channel and read the strip). Measured 7.8 KB in one shot. **A process that reads the screen keeps the game composited** (`src/composited.rs`: a 2x2, nearly transparent, click-through, never-focused, always-on-top window of ours at the top-left, made with the capture session): each capture otherwise switched WoW off independent flip and back, and the switches cost frames (120 fps to 116 at any graphics setting; 120 with the window, 2026-11-12).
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

## Rules for game code

- **Never write Lua state into Blizzard's frames (fields, scripts, functions),
  open their windows from code, or replace their globals.** That taints them, and
  Blizzard's controller state (the focus manager, the binding stack) then holds a
  value of ours and its protected calls are refused until a reload
  (`SetPreferredGamepadInteractTarget`, the focus switch; modules/TaintWatch.lua
  names the state and the stack the moment it turns). Chat text goes only into a box the player opened. Our
  frames are fine. **Their art is not state**: `SetAtlas`/`SetTexture` on their
  textures changes no Lua value (the controller pointer's texture swapped from
  agent code, 2026-11-12: no taint); Blizzard may set it back, so
  re-apply from a `hooksecurefunc` post-hook.
- **Our keys are addon keybindings in WoW's own Keybindings screen** (a
  Bindings.xml per owning addon, category "WoW Companion"), never slash commands
  or override bindings that take a key. The companion's own buttons (talk, the
  conversation chords) are the exception: the companion holds them, set on our
  settings page by pressing, and WoW's binding of the talk button is a copy our
  code writes (docs/proposals/settings-in-game.md). So are the starters of Simple
  Controller: Bars' own chords, bound from the chord held on its settings page.
- **In Blizzard's Settings list (Options > AddOns), no row shows or hides by a
  predicate** (even one built from Blizzard's own functions): its redraw on moving up
  or down then marked its rows for the controller tainted, "Interface action failed"
  (measured 2026-11-24, commit f0fbc13). A dropdown's options function (the API's only
  form) was measured clean (Bars' Order dropdowns, 2026-11-26); button text from a
  function is untested, never banned by analogy. Rows never show or hide by a setting; a second page is a second
  top-level entry (a controller cannot open a sub-page). Words beside a row are ours,
  drawn over it by reading the list (Simple Controller: Bars' Settings.lua).
- **Settings in our windows are one column of rows, as Blizzard's Settings
  are**: each row one controller stop (`WC.RowStop`, Rows.lua); left/right
  change its value (a slider steps, a dropdown cycles its choices), confirm
  opens a dropdown's list, up/down move between rows, a long page scrolls
  vertically; the window's legend shows the left/right prompt. Done with our
  own override bindings while the row has the cursor, never by hooking
  SmartNavigation or its prompted binding footer.
- **Protected things are a button the player presses**: a `SecureActionButtonTemplate`
  with `macrotext`, registered for `"AnyDown"` (other edges misfire, unless
  `useOnKeyDown` is false: then a key's macro runs on the up edge, which the
  offer uses to act on release). The
  cursor's cross presses from Lua, which runs PostClick but never the macro
  (measured 2026-11-14); a key bound to the button runs it, so cross is bound
  to the button while the cursor is on it (`WC.CrossPress`). `ReloadUI()`
  is protected.
- **A window of ours the controller can focus**: `SmartNavigation_MarkFrameFocusable`,
  an entry in `UIPanelWindows`, shown with `ShowUIPanel`, and `OnHide` calling
  `GamepadMode.FrameControlsManager:FrameHidden(self)`, or the bars stay dead after
  it closes. **Never fire the panel manager's events or call its `FrameShown` /
  `Focus*` yourself** (`EventRegistry:TriggerEvent("UIParentPanelManager...")`): its
  focus code then runs tainted and `SetPreferredGamepadInteractTarget` is blocked
  (the bag window, 2026-11-10). `ShowUIPanel` called from a secure snippet's
  `CallMethod` tainted it too (the same night). Each of those was our insecure
  code calling the manager; a protected window whose secure OnShow does it keeps
  the focus, in a fight too (the Companion window and the bags, below).
  **Never set `useCustomNavigation` or define `FocusGamepad`/`UnfocusGamepad` on
  an unprotected window**: the manager reads them while switching focus, so the
  switch runs tainted (on a protected window: untested). And a window the
  controller manages must live in the addon's own files, never in a module
  (modules run ForceTaint_Strong). Both measured on the bag window, 2026-11-10.
  **Our unprotected windows open and close with `WC.ShowPanel` / `WC.HidePanel` and are
  asked open with `WC.PanelShown`, never a Hide of ours in a fight**:
  SmartNavigation hooks the hide of every window it has focused, and that hook
  is a wrapped call, refused in a fight (the window closed, "Interface action
  failed", and the pad stayed on it until the fight ended, 2026-11-14). As a
  fight begins (`ADDON_RESTRICTION_STATE_CHANGED`, Combat, Activating: during its
  dispatch the manager still takes our calls) each open unprotected window leaves
  the controller's focus and stays to be read; one closed in a fight is stowed off
  screen and hidden when the fight ends. **The Companion window is protected and
  keeps the controller** (WindowKeys.lua: minus opens and closes it, the Chat tab
  alone, its keys set by secure code): a protected window on Blizzard's `GamepadBaseDialogTemplate`, shown
  by a state driver, is focused, walked and pressed by the controller mid-fight
  (its OnShow calls `FrameShown` from a secure show; measured 2026-11-26,
  docs/history.md). Secure code tells a tap from a hold there too (the state
  driver's 0.2 s set-back as its clock) and sets the window's keys with
  `SetBindingClick` from a secure OnShow, and from protected buttons' wrapped
OnEnter, the window owning the bindings, so its keys follow the cursor; the
controller's own circle there clicks our `CloseButton` field as ours and is
refused, so circle is bound the same way (measured 2026-11-27).
  **Standing in for a Blizzard window works** out of combat (the bags,
  below): never close or set
  anything of theirs. React with
  `EventRegistry:RegisterCallback` (dispatched through secureexecuterange) and
  `hooksecurefunc` post-hooks (the caller stays secure); hide theirs with an alpha
  animation of ours aimed at their frame (`anim:SetTarget`, `SetToFinalAlpha`);
  drop it from the focus cycle with `GamepadMode.FrameControlsManager:FrameHidden`,
  the one manager call Blizzard wraps for insecure callers. Wrapped is not always
  clean: taking the spellbook's focus that way from our editor ran its binding
  update into `SetPreferredGamepadInteractTarget` tainted, refused (taint.log,
  2026-11-24); when only the controller's pointer must not show, hide
  `SmartNavigation.Pointer` with an alpha animation of ours instead. Calling their
  `CloseAllBags` from our code, by contrast, tainted the next focus switch.
- **The bags are a protected window of ours that Blizzard's bag path opens**
  (Simple Controller: Bags, 2026-11-28; trials in docs/history.md). Blizzard's bags
  cannot be the window: their footer binds the focus button to their search box
  (bags and search, never gameplay), sets it again at every cursor move, and a
  fight forbids setting it back. Ours is on `GamepadBaseDialogTemplate` (its secure
  OnShow focuses it); a protected child of `ContainerFrameCombinedBags` arms a secure
  clock as theirs shows, and the clock's set-back (0.2 s) shows ours after the
  manager has focused theirs, then hides theirs: ours keeps the focus, in a fight
  too. Its slots are Blizzard's `ContainerFrameItemButtonTemplate` made protected
  (bag from the parent holder's `GetID`, never the `bagid` attribute, whose handler
  would store our value for their click; slot from the button's), so a press runs
  Blizzard's own click code: use, pick up, put down, swap, sell, in a fight too.
  Each slot's wrapped OnEnter binds the window's keys (`SetBindingClick`) and its OnLeave clears them: cross
  its left click, square its right click, triangle our menu, circle our secure
  close. Over the grid, a bag row of ours (Blizzard's controller bags' bag buttons): on a
  bag its slots light up, square collapses it (per character; the keyring starts
  collapsed), cross picks it up or puts what is held in it. Never write Lua fields on
  those slot buttons; keep our data in a side table.
  Protected frames do not move in a fight, so the layout waits for its end.
  **SmartNavigation's `SecureHelper` wraps `FrameHidden` and `MarkFrame*`**: an
  addon calling one in a fight gets "Interface action failed" with no
  `ADDON_ACTION_BLOCKED`. Use `WC.FrameHidden(frame)`, which waits for the fight's
  end, and mark frames out of combat. `WowCompanionAgentDB.blockedNotices` records
  every such notice with our calling line.
- **Nothing of ours in Blizzard's shared state** (taint audit, 2026-11-24): a value our code
  writes where Blizzard's secure code later reads it runs that code as ours until a reload.
  So never a frame from Blizzard's action-bar button templates (`ActionBarButtonTemplate` and
  what inherits it, the gamepad bars' too: each joins Blizzard's button lists, walked with
  plain `pairs`; the shoulder switch and casts were refused), never `EditMacro`/`SetMacroSpell`
  at runtime (Blizzard's bars update inside the call), never a line in Blizzard's chat frame, never `hooksecurefunc` on the game's API (`C_AuctionHouse.*`: the server refused
  our button's purchases for days, 2026-11-25; read its events).
  `PlaceAction` from our editor was measured clean (the slot event comes after the call).
  `python -I tools/taint_audit.py` before and after a change says which. **`docs/taint-model.md`
  is the whole model**: how taint spreads, and every thing measured safe or not.
- **Look before calling.** `docs/api-surface.md` and `.tsv` give every one of the
  10,957 names a tier and its terms (protected, press only, out of combat, secret
  results in combat, read, change, dormant, Blizzard's own Lua). `docs/wow-ui-source`
  is Blizzard's UI for this exact build (gitignored; `git clone --depth 1 -b forever
  https://github.com/Gethe/wow-ui-source docs/wow-ui-source`): read how Blizzard
  calls a thing. Never call the API blind or in bulk: one blind read crashed the
  client in C, which `pcall` cannot catch.
- The API is **retail 11.x behind a 1.60.1 version string**, with 12.0's secret
  values: `C_Spell`, `C_SpellBook`, `C_ClassTalents`; no `GetSpellInfo`. Forever's
  game type in Blizzard's manifests is `camelot`.
- New addon *folders* need a full game restart, not a reload. A new file added to
  an existing addon's .toc was picked up by a plain /reload (`Modules.lua`, measured
  2026-11-10: the game had run since 01:20, the file was added at 03:10).
- Agent Lua runs out of combat and out of the game's restrictions, which outlast a fight with secret values (sent then, it waits; a read is told WAITING at once) in a sandbox that refuses a short list by name
  (deleting items, sending chat, trading, gold, leaving groups) and is followed by
  an `issecurevariable` taint diff. `PlaceAction` was measured clean.

## Facts about the game and this kind of setup

- **Gamepad bars are slots 181–272**: top 181–184 (d-pad alone), left 185–192 (L2),
  right 193–200 (R2), bottom 201–208 (L2+R2), the in-form page 265–272 on R2
  (`GamepadStanceBarOverride` = 3), extra action 397. On every bar, buttons 1–4 are
  d-pad left/up/right/down and 5–8 the face buttons (square/triangle/circle/cross;
  X/Y/B/A on an Xbox pad).
- **The headset is in the profile.** A Bluetooth headset's hands-free link can be
  8 kHz and hiss whenever audio plays; push-to-talk feedback is rumble (one firm
  pulse on press, one soft on release), with beeps off (`cue=hands-free`), and the
  mic stays open since switching to hands-free outlasts a press. A mic Windows
  still lists that delivers nothing for 1.5 s is reconnected in place
  (`KSPROPERTY_ONESHOT_RECONNECT`, as Sound settings' Connect does) and the window
  says so; a mic that is gone (unplugged, or the headset taken by a phone) is
  waited for quietly and picked up when it is back.
- **Every dropped clip says why in the window**: too little audio, nothing heard,
  only Whisper echoing its prompt (cut off when it prefixes real speech).
- **Names are first and last** ("First Last"; `UnitName` gives only "First"). The
  addon resolves a spoken name for whispers.
- **Other addons are integrations, optional**: `integrations/<AddOn folder>.md`
  holds what we know of each (API, terms); the agent is given only those whose
  folder is installed (`integrations` in context.rs). Our code guards every call
  (`if Polestar then`, pcall) and works without them. Another player has others.
- One client per install: two running at once both consume slots and bells.
