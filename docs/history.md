# How we got here

The working notes of 2026-11-08 to 2026-11-10, moved here verbatim from CLAUDE.md
when it outgrew being read on every request. CLAUDE.md now says what is true; this
says how each thing was learned, measured, and in places got wrong first. When a
rule in CLAUDE.md looks odd, its story is here.

---

# WoW Companion

Voice and agent control for World of Warcraft: Forever, played on a controller.
Hold a controller chord, speak, and the PC side turns that into something done in
game: text in the chat box, macros written, action bars rearranged.

**Notes from the terminal session to the in-game agent** (2026-11-09, read, then
delete once acted on):
- The "companion up?" indicator is a minimap button plus an addon-drawer entry
  (`addon/WowCompanion/Status.lua`, the toc's `AddonCompartmentFunc` lines), fed by
  `src/heartbeat.rs`. Three wiring lines sit in files you were editing: `mod
  heartbeat;` and `heartbeat::start(...)` in `src/main.rs`, and `READY` in the
  voice crate. Keep them when you commit.
- Other addons are yours to use. Their code is in the AddOns folder and their
  globals are live in game: `GearQuest` (`_G.GearQuest`, GearQuest Forever, with
  `GQ.Compare:RankEntries`, `ScoreEntry` and the rest) and Polestar. For "what
  does GearQuest think my next upgrades are", read its source, then call it in a
  `lua` step and print the answer.

**What we do next is `docs/PLAN.md`**: the shared to-do, the player's standing terms, and
who does what. Read it before starting anything sizeable, and update it when you finish.

## Shape

A cargo workspace, three crates, split along their build costs:

- **`crates/pad`**: the controller, over raw HID (`hidapi`). Not `gilrs` and not
  Windows.Gaming.Input: the pad here is a Switch controller through a switch2connect
  adapter in **DS5 mode**, which WGI does not enumerate at all, so neither does
  anything built on it. Raw HID sees it fine, needs no focused window, and reads
  buttons the game has no binding for. Measured on `054c:0ce6`: `home → byte 10 bit
  0x01`, `capture → 10/0x02`, `l1 → 9/0x01`, `r1 → 9/0x02`, `minus → 9/0x10`,
  `plus → 9/0x20`. DS5 mode stays — every other game works with it.
- **`crates/voice`**: mic capture (`cpal`) and local transcription (`whisper-rs`,
  large-v3-turbo on the 4090). Its own crate purely so the CUDA build cannot be
  invalidated by edits elsewhere; see "Building".
- **Helper (`src/`)**: the orchestration — chord to clip to agent to slot write to
  bell — plus every subcommand.
- **Addon (Lua, `addon/WowCompanion/`)**: the in-game half. Applies what the helper
  sends.

There is no Lua on this machine, so `python -I tools/luacheck.py addon/WowCompanion/Companion.lua`
stands in: it catches an unterminated string and an unbalanced block, which are both
mistakes we have actually shipped into the game and paid a reload to discover.

## The channel (PC → game)

Addons can't use the network or read files, so we use the tricks measured by
[t3code-wow](https://github.com/ryanrhughes/t3code-wow/blob/main/docs/ARCHITECTURE.md).
All of it now confirmed on Windows against a live client (see "Where we are"):

- **Slots**: `WowCompanion_S001…` are load-on-demand addons. `LoadAddOn` reads a slot's
  `Inbox.lua` from disk when it loads, so the helper writes Lua there first. Each slot
  loads once per UI session (`/reload` resets). The client only knows files that
  existed at launch, so `install` creates every slot up front and new folders need a
  full game restart.
  Spending all 64 is the real constraint: a reused slot loads from cache and hands back
  nothing, so the helper must track its cursor and know when the game reset it. It can,
  without a game → PC channel: the game rewrites SavedVariables on `/reload` and logout,
  which is exactly when the cursor resets, so that file's mtime *is* the reset signal.
- **Bells**: the "new data" signal. Sound files over 174,762 bytes are reread from
  disk on every play. The helper writes a 10 s silent WAV to ring a bell and empties
  it to silence it; the addon plays the next bell every 0.5 s and checks
  `C_Sound.IsPlaying` 0.15 s later (`PlaySoundFile`'s return value lies). Needs game
  sound on.

## Decisions

- **Don't reinvent what Claude Code already has.** A standing rule from the
  player. The agent *is* Claude Code, so searching, fetching pages, reading and
  judging are its own tools (`WebSearch`, `WebFetch`, `Read`, `Grep`); give it the
  tool and the instructions rather than writing our own version. Write code only
  for what Claude Code cannot do: the channel into the game, the controller, the
  voice, and fences that must hold whatever the model decides (the install-time
  file checks, the Lua sandbox). The first addon manager broke this with a Rust
  GitHub search that returned Flutter widgets; the agent's own search found the
  right addon on the first try.
- **Voice is the last resort, not the interface.** The player would rather have a
  controller path that works in every situation, and reach for speech only where
  the game has none. So a chat draft is cleared by the chat setting that clears it,
  not by saying "scratch that" (which exists, but is the fallback).
- **The agent is Claude Code at full strength.** Every tool, no permission
  prompts (`--dangerously-skip-permissions`), working from the repository root, at
  the player's explicit request. The first design walled it off (read-only tools
  over `docs/`, `--restricted`, a domain allow-list) and the result was the
  opposite of the rule above: code of ours to install addons and restart the game,
  doing badly what Claude Code already does. Steps remain, because they are the
  only way *into the game*; everything on the PC the agent does with its own
  tools. The trade is stated plainly: what it reads from the web or chat can steer
  it, and the player accepted that. The prompt goes on stdin, since the character
  export pushes a command line past Windows' 32,767-character limit. Requests run
  off the voice loop, so the pad stays live during a minutes-long job.
- **Addons are installed on the player's terms, as instructions.** GitHub first
  (CurseForge and Wago are fine), the maintainer checked (account age, other
  repositories, stars, fork, commits, tags, the `.toc` listing interface 16001, the
  CurseForge or Wago page linking back where reachable), the files looked at in a
  staging folder before placing (Lua, XML, `.toc` and media only; an executable or
  PC script means stop), the good and the concerning told, and nothing installed
  before the player says yes. Then the agent installs it the way a release would
  (`.pkgmeta` ignores and dotfiles left out), backs up what it replaces, and records
  it in `%LOCALAPPDATA%\wow-companionddons.json`. Not foolproof against a
  determined attacker; it catches the low-grade kind. A restart is the agent's too:
  it offers `/quit` as a button (quitting from addon code is protected, killing the
  process skips the save), waits for the exit, and relaunches (flavour `wowf`).

- **No game → PC channel.** t3code-wow reads an on-screen pixel strip; we skip it.
  It's the complex part and the ToS-grayest part. Context the agent needs (current
  bars, macros) comes from SavedVariables, which the game writes on `/reload` or logout.
- **Never act for the player.** Configuration only, out of combat only. Chat text is
  placed in the box; the player presses send. No automation of play.
- **Reload after touching the bars.** Placing actions from insecure code taints the UI,
  which later surfaces as "Interface action failed because of an AddOn" on an unrelated
  keypress. A reload clears the taint, flushes SavedVariables and resets the slot
  cursor in one move — but the addon cannot ask for one: `ReloadUI()` is **protected**,
  and calling it comes back as `ADDON_ACTION_BLOCKED: WowCompanion called Reload()`.
  (This file claimed the opposite for a while; it was never tested.) So a reload is
  offered as a secure button, like everything else protected. Chat
  insertion taints too, and not harmlessly: opening the edit box from insecure code
  leaves the gamepad focus restore blocked, and **the A and B buttons stop working**
  until the taint clears. It announces itself as one mild "interface action failed"
  notice, which is why it read as cosmetic at first. It is not.
  The blocked call is `SetPreferredGamepadInteractTarget`, the gamepad UI's interact
  targeting — so it lands squarely on the controller player we are building for, and
  it fires whenever that targeting next runs rather than when we taint it, which is
  why it looks intermittent. Corroborated outside this project: Horizon-Suite #489
  reports the same function blocking on the same client, and identifies the cause as
  addon code reparenting, showing or hiding a *Blizzard* frame. That is exactly what
  opening the chat box was, and it is why the player opens it instead of us.
  The continuous bell poll is **not** a taint source: `/wc quiet` stops it, and a fresh
  session with it running interacts cleanly. Worth stating because it was the obvious
  suspect, being the only thing the addon does nonstop, and it was wrong twice over.
  So chat delivery no longer opens anything: it writes only into a box **the player
  opened**, and refuses with a hint when none is open. A box opened by real input
  keeps the secure focus path intact; we only set its text.
  Dictation appends, and the controller's cancel unfocuses the box without
  emptying it, so a discarded line used to come back glued to the next. Saying
  "scratch that" (or clear, cancel, never mind) empties it, focused or not, by
  `SetText("")` alone. A clip that opens with a channel ("party, ...", "to guild
  ...", "slash g ...") is sent as that slash command, since neither Whisper nor a
  controller can produce "/p". Whispering a player by name is not mapped: names
  are first and last here, and where a spoken name ends is a guess.
- **The agent writes Lua; the client is the fence.** This replaced "the model never
  writes Lua". Insecure code cannot cast, target or move — that is what protection
  means — so agent code can do no more for the player than any installed addon.
  `lua` runs a chunk once; `module` also stores it in SavedVariables and reruns it at
  every login, the nearest thing to the agent writing its own addon (new addon
  folders need a game restart). Each runs out of combat in its own environment:
  `print` goes to the window, new globals are allowed, replacing a Blizzard global is
  refused (taint), and a short list of things that are not ours — deleting items,
  sending chat, trading, spending gold, leaving groups, `loadstring`/`getfenv` — is
  refused by name. That list guards against mistakes, not an adversary. Every
  non-login run is followed by the `issecurevariable` diff, so code that taints says
  so. Results, stored modules and taint land in the context export, so the agent sees
  what its code did after the next reload. `cargo run -- think <AddOns> <text>`
  shows its answer without sending anything into the game (it can still act on
  the PC, now that it has every tool).
- **Register a secure button for `"AnyDown"`.** Measured one variable at a time:
  `"AnyUp"` alone runs the wrapper — `PreClick` and `PostClick` both fire — while the
  macro does not, which reads exactly like a permissions refusal and is not one. Both
  edges fire it twice, once per edge. `"AnyDown"` alone fires once. The earlier claim
  here that ordering was the cause was wrong: two things were changed at once and the
  fix was credited to the wrong one.
- **For anything protected, offer a button.** Insecure code cannot call protected
  functions — `ReloadUI()` is one, and asking comes back as "WowCompanion called
  Reload()". A hardware button press is trusted, so build a
  `SecureActionButtonTemplate` button, set `macrotext` on it out of combat, and let
  the player press it. Macro text is the ceiling, which is also the ceiling of what
  the player could type, so it grants nothing new — and `PlaceAction` is *not*
  expressible, so bar rearranging stays outside this door.
- **Addon frames can be gamepad-focusable; it takes three things.**
  `SmartNavigation_MarkFrameFocusable(frame)` (the `SmartNavigation_*` globals
  arrived in 1.60.1, this client's exact patch), registration in `UIPanelWindows`,
  and showing via `ShowUIPanel` — marking alone is not enough, because the focus
  cycle walks registered panels, not frames an addon merely showed. Hide with a plain
  `frame:Hide()`: a programmatic `HideUIPanel` from a click handler is a known taint
  path on this client. Measured working, after three wrong guesses that could have
  been one search.
  A plain Hide leaves the frame in `FrameControlsManager.shownFrames`, so its
  fallthrough catcher keeps the d-pad and face buttons off the bars **after the
  window is closed**. So `OnHide` calls `GamepadMode.FrameControlsManager:FrameHidden(self)`,
  as Blizzard's ColorPickerFrame does (it is SecureHelper-wrapped for such callers).
- **Never leave a bell ringing.** `/reload` puts the addon's cursor back at slot 1, so
  a bell still ringing from the last send is heard again and the command runs a second
  time. That is how the chat taint above turned into A and B staying broken across
  reloads: reloading re-triggered it. Ring a bell only until it is heard, then silence
  it, and clear stale bells before sending.
- Voice: push-to-talk, whole clip transcribed after release (more accurate than
  streaming dictation). Pass a vocabulary prompt (spell names etc.).
- **Not Windows voice typing (Win+H).** It needs "online speech recognition" on, which
  sends mic audio to Microsoft system-wide. Local Whisper keeps a push-to-talk mic —
  which catches whatever was in the room — on the machine, and beats a network round
  trip besides. Note the agent step still sends the transcript off the box: local
  transcription protects the microphone, not the instruction.

## Where we are

The channel works on Windows, end to end, against
`S:\World of Warcraft\_forever_` (client 1.60.1.70862, toc 16001 — the toc is just the
version encoded, so 1.60.1 → 16001). Measured 2026-11-09:

- **10 of 10 messages delivered**, about 1 s from write to arrival. That 1 s is the
  floor of the measurement, not the latency: both sides stamp with second-resolution
  clocks, and the real figure is bounded by the 0.5 s poll plus the 0.15 s
  `IsPlaying` check. Sub-second timestamps on both ends if the number ever matters.
- **Bells behave, and the file lock is bounded.** `always.wav` plays, `never.wav`
  doesn't. The probe runs saw no lock at all; live sending does hit one, and the retry
  loop in `write_reporting` clears it in 100–205 ms over 3–5 tries. So the open Windows
  question — can the helper overwrite a sound the game has open — is answered yes, with
  a retry, and the loop's 2 s ceiling has never been approached.
- **Chat and macros work.** `CreateMacro` and `EditMacro` succeed out of combat, and
  `SetText` on a player-opened chat box works. `ChatFrame_OpenChat` also works, but it
  is the call that broke A and B (see Decisions), so nothing uses it now.
- `FrameXML.log` logs every slot load, including empty ones — a free, precise trace of
  the channel that costs nothing to read.

Three things the real client taught us that a Mac couldn't:

- **Opening chat from a slash command defeats itself.** The Enter that submits the
  command tears the edit box down after the handler returns, so the open has to be
  deferred a tick. Bell-triggered delivery isn't affected, but any slash-command path is.
- **Action slots are not 1–120 here.** They are addressed by number, and the classic
  bars use the low ones, but the **gamepad UI draws 181–272**: top bar 181–184, left
  185–192, right 193–200, bottom 201–208, stance 265–272, with the extra action
  button at 397. The classic bars (1–72) and the multi-bars up to 180 all exist and
  are all hidden. Anything that loops `1, 120` is looking at the wrong bars. Measured
  by walking every frame (`EnumerateFrames`) for an `action` field or attribute; the
  export now labels each filled slot with the bar that draws it.
- **Chords are not bindings.** `GetBindingKey` on a gamepad button's
  `bindingAction` (`ACTIONBUTTON189`) returns nothing, and no frame field names the
  trigger that brings a bar up. Each button's `SlotArt` atlas does name its base
  input, identically on every bar: 1–4 d-pad left/up/right/down, 5–8 square,
  triangle, circle, cross (PS icons, because the pad is in DS5 mode). The modifier
  is learned: a watcher reads `C_GamePad.GetDeviceMappedState` and, when a bar
  button enters its `PUSHED` state, credits that bar with the modifiers held. Keyed
  by bar, since forms page the slots under the same buttons. `state.buttons` counts
  from 1 and `ButtonIndexToBinding` from 0, so it is `index - 1`; the first version
  missed that and learned L2 as "R2" and R2 as "PADLSTICKUP". Measured on this pad:
  top bar no modifier, left L2, right R2, bottom L2+R2. The "StanceBar" frames
  learned R2 as well, and the player explained why: they are not a bar but the
  in-form page of the bar `GamepadStanceBarOverride` names, set here to the R2 bar.
  Switching forms is the L1+L2 wheel. The export prints the form and that setting,
  and the agent says which page it picked and why. The export's
  "controller" section shows what is learned and how many presses lit a button,
  and the agent is told never to guess a `?`.
- **Names are first and last.** The character is "First Last", and
  `UnitName("player")` returns only "First": a whisper addressed by it came back
  "No player named First is currently playing". The API knows surnames
  (`C_PlayerInfo.ShouldDisplaySurname`, `C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator`,
  so the full name carries its own separator). Which form a whisper accepts is not
  yet measured; until it is, nothing addresses a player by name.
- **One client per install.** Two running at once both load slots, both consume bells,
  and both write the same SavedVariables file, so the last to reload wins and the
  measurements quietly lie. Diagnosed the hard way.

**What this client's API actually is.** It is a **retail-11.x-era API behind a 1.60.1
version string**, which is the single most useful thing in this file: `C_ClassTalents`
has hero talents, the spellbook is `C_SpellBook`, names come from
`C_Spell.GetSpellInfo` — and `GetSpellInfo`, `GetSpecialization`, `GetNumSpellTabs` and
`GetSpellBookItemInfo` do not exist here at all. So reach for the *retail* reference,
never a Classic one, and expect anything removed in 11.0 to be gone.

Two local files say it exactly, both regenerated from the live client:

- `api-1.60.1.txt` — **10,957 names**, every global function plus every member of the
  271 `C_*` namespaces. `/wc dump`, then `cargo run -- api <AddOns> <out>`. This is the
  complete truth about what exists; the agent's failure mode is not forgetting what a
  function does, it is confidently calling one that exists in retail and not here.
- `api-1.60.1-signatures.txt` — **8,437 signatures**: 6,621 functions with argument and return
  types, 1,816 events with payloads, plus the structures and enumerations those point
  at (so `SpellBookItemInfo`'s fields and `Enum.SpellBookSpellBank`'s values are stated
  rather than guessed). `/wc docs`, then `cargo run -- apidocs <AddOns> <out>`.

The probe reported "no API documentation tables" and that was a misreading:
`APIDocumentation` is nil *at startup* but `APIDocumentation_LoadUI()` loads it, which
is what `/wc docs` does. The coverage is partial and the gap has a shape — 5,038 of the
names carry a signature, 5,919 do not, and the undocumented half is the old
FrameXML-era C globals, which is to say precisely the ones we depend on: `PlaceAction`,
`HasAction`, `GetActionInfo`, `CreateMacro`, `GetBinding`, `ReloadUI`,
`EnumerateFrames`. For those, the name index proves existence and the retail wiki
supplies the signature.

The docs also carry flags, which `/wc docs` now keeps: `SecretArguments` on most,
`HasRestrictions` on 281, `IsProtectedFunction` on 74 — but only frame methods such as
`Show` and `SetPoint`. Since the globals we lean on are undocumented, the docs cannot
say whether *they* are protected; only calling them can. And existing is not working:
`/wc alive` calls every documented read that needs no arguments and sorts each by
what came back (value / zero / empty / nil / nothing / error / absent), and
`cargo run -- alive <AddOns> <out>` pulls the list.

Dead ends, so nobody re-walks them: `ADDON_ACTION_BLOCKED` never fires for the gamepad
taint (it does fire for a direct protected call such as `ReloadUI()`), and `General.log`
carries nothing. `Logs	aint.log` is **not** a dead end, contrary to what this said:
it appears once something is actually blocked, with full stacks naming our file and
line. Check it whenever "Interface action failed" shows.

**The whole API surface, with the terms of each part:** `docs/api-surface.md`
(summary) and `docs/api-surface.tsv` (all 10,957 names, one row each: tier,
conditions, secret-argument policy, how often Blizzard's UI calls it, our own
measurement, signature). Generated by `tools/api_surface.py` from the client's
docs flags, the wiki's protected/nocombat/hwevent tags (cached in
`docs/api-wiki-tags.tsv`), Blizzard's source and `api-useful.md`; rerun it after a
patch. Look a function up there before using it: its tier says whether addon code
may call it at all, only out of combat, only inside a press, or may get secret
values back. (2026-12-05: the client's docs are read from `docs/wow-ui-source` itself, Blizzard's
generated documentation for the build, no longer dumped in game; keyed by bare name, a
widget method had taken whichever widget's flags came last, so `SetParent`, protected on a
script region, read as an animation's; each method is now its script object's,
`SimpleScriptRegionAPI:SetParent`. The names list is the client's still, through the strip:
`tools/api_names.py`. Build 71309 had given `C_Navigation.GetDistance`
`RequiresPlayerPositionAccess`: nothing where the player's position is hidden, an instance.) This client runs retail 12.0's **secret values** system: in combat
and other restricted contexts many results (`UnitHealth`, auras, cooldowns) come
back opaque to addon code.

**Read Blizzard's code before calling anything.** `docs/wow-ui-source` is a
shallow clone of [Gethe/wow-ui-source](https://github.com/Gethe/wow-ui-source),
branch `forever`, which is this exact build (1.60.1.70862): 2,877 Lua files of the
interface Blizzard ships. How Blizzard calls a function (its arguments, its guards)
is evidence that costs no call and cannot crash the game, which is why it replaced
widening the blind survey: with thousands of functions, surveying by calling means
crashing over and over to learn little. Not committed (gitignored); reclone with
`git clone --depth 1 -b forever` after a patch. `docs/third-party/` holds another
gamepad addon's notes (Improved Forever, MIT), which reached our own taint
conclusions independently.

**Never call the API blind.** The first `/wc alive` called every documented
no-argument read in the client and **crashed it**: an ACCESS_VIOLATION reading
address 0 inside `Wow.exe`. `pcall` catches Lua errors, not a C null dereference.
Seven more calls were refused (`ADDON_ACTION_FORBIDDEN … called UNKNOWN()`). The
survey now covers only the namespaces this project would use and skips anything
flagged `HasRestrictions`. It keeps the running function's name in a plain local,
because a crash report prints the executing Lua frame's locals — which is all that
named "call 58" last time. The A/B breakage is intermittent: it took three identical attempts to see it
once.

What did work is `issecurevariable`. `/wc place <variant>` asks it about all ~265,000
globals and global-table fields, before and after the action, and diffs. The
known-bad control lights up: opening the chat box from addon code newly taints 8
variables, among them `LAST_ACTIVE_CHAT_EDIT_BOX` and `ChatFrame1EditBox.text`. The
gamepad UI reading that state is how A and B break. So attribution *is* reachable
from Lua after all, a variable at a time; it was only the logs that were dead.

Measured: `pickup`; `PlaceAction` into an undrawn slot (4); `PlaceAction` into a
slot the gamepad UI draws (189, left bar 5); `C_ActionBar.PutActionInSlot` into
another (202, bottom bar 2); and a move (`PickupAction` 181, place in 13, and back):
each taints **nothing** and raises no blocked-action notice. So the old claim that placing actions taints the UI was wrong, and bar
placement is now an agent command (`bar`: slot, spell/macro/item/empty, name). Taint lives until `/reload`, so the harness allows one variant per
session; the first run did several in one, and every hand check after `chatopen`
was judging `chatopen`'s taint. `DisplayInterfaceActionBlockedMessage` is hooked
(`hooksecurefunc`), so each "Interface action failed" is now timestamped and pinned
to the test in flight.

## Building

Whisper builds ggml's CUDA backend from source. To build for just the 4090 here, set
`CMAKE_CUDA_ARCHITECTURES=89` in the environment before building Whisper. The release
sets the same variable to a list. When `whisper-rs-sys` 0.15.0 runs its build script,
it passes that variable to CMake as a `-D` definition. Bindgen needs libclang
(`C:\Program Files\LLVM` here).

2026-12-15 — traced the bundled ggml 0.9.5 with CMake 3.21.2, Ninja and CUDA 12.1.66.
Our earlier advice used `CUDAARCHS`. CMake checks it when `enable_language(CUDA)`
runs compiler detection. A nonempty value initializes a missing architecture cache
entry. Even with `-DCMAKE_CUDA_ARCHITECTURES=86`, CMake read `CUDAARCHS=89` during
detection, but the explicit 86 won.

Without an explicit target, ggml chose seven defaults before enabling CUDA.
What happened next depended on [CMP0126](https://cmake.org/cmake/help/v3.21/policy/CMP0126.html).

- With the policy unset (OLD behavior), creating the cache entry from `CUDAARCHS=89`
  removed ggml's local list. Ninja generated flags for 89 alone. Leaving `CUDAARCHS`
  unset kept all seven targets and created no architecture cache entry.
- With the policy set to NEW, ggml's local list still took precedence on that first
  run. Ninja targeted all seven even though CMake cached 89. On the next configure,
  ggml saw the cache entry, skipped its defaults and used 89 alone.

Ordinary reconfiguration skips compiler detection, so CMake never rechecked
`CUDAARCHS`. Changing it to 86 left a cached 89 in use. Setting it for the first
time on reconfigure or clearing just the architecture cache entry left all seven
defaults in use. A new `-D` definition changed the targets on reconfigure.

## The agent

`claude -p` headless, not the API: no key to manage, it draws on the signed-in
subscription, and `--json-schema` constrains it to `say` plus a list of `steps`,
each one of the shapes the addon's dispatch table accepts. Several steps travel as
one `batch` message (one bell), run in order, and each step's result shows in the
window; at most one `press`/`reload`, since only one button can be offered. The
first version allowed one command per answer and told the player to "ask again for
each one", which nobody wants. The model is **Opus** (`run ... agent=sonnet` to
trade back): Sonnet got chords and multi-step requests wrong often enough that
the player noticed. A four-change request takes about 9.5 s on Opus. `session_id` from the
first reply plus `--resume` keeps one thread, which is what makes "put it on the other
bar instead" mean anything. Startup is seconds per utterance — a deliberate trade, and
the reason the agent is spawned *before* the in-game "thinking" announcement, so the
bell wait overlaps the call.

## Next

The pipeline runs end to end: chord → mic → whisper → agent → slot write + bell, with
replies and the offered button arriving in one message. `probe` refuses to run unless
`Wow.exe` is up, which is worth keeping for anything that writes into a live client.

Open:

- **The agent has the context.** The addon exports character, filled action slots,
  empty on-screen slots, every action-bound frame, bound keys, macro bodies and the
  spellbook on every `/reload` and logout (`PLAYER_LOGOUT` fires just before
  SavedVariables is written, the only moment that reaches disk). The helper sends the
  agent the five sections it reasons with (~2.5 KB), once per change, and Whisper's
  prompt is the spellbook and macro names, rebuilt per clip. `cargo run -- context
  <AddOns>` prints exactly what both receive.
- **`PlaceAction` is isolated, and clean.** Every `/wc place` variant except the
  `chatopen` control tainted nothing (see "Where we are"), so bar rearranging is an
  agent command. What the scan cannot see is a hand check under real play: no
  `/wc verdict` has been recorded yet, so the first "Interface action failed" after
  a `bar` command is worth a look at `taint.log`.
- **Never kill the companion; restart it.** `wow-companion restart` closes the mic
  properly and hands over. On 2026-11-09 a night of `taskkill /F` and exits that
  skipped cleanup, each abandoning a live hands-free stream, left the AirPods' voice
  link wedged: Windows listed every device as OK and the mic delivered zero buffers
  (`miccheck` measures it). Now the stream is closed before handover, and a mic that
  delivers nothing for 1.5 s is healed in place: KSPROPERTY_ONESHOT_RECONNECT
  (KSPROPSETID_BtAudio) sent to `IKsControl` on each endpoint's connected filter
  device (not its topology part, which refuses the interface), the same call as
  Sound settings' "Connect", no admin needed, then the mic reopened and the player
  told. Measured accepted by the three AirPods endpoints. `wow-companion reconnect`
  sends it by hand. Push-to-talk feedback is rumble (DualSense report 0x02): beeps
  played over the 8 kHz hands-free link hiss, and opening the mic per press is too
  slow (no audio during a whole press).
- **Devices come and go.** A pad that sleeps or a headset that drops hands-free used
  to end `run`. Now a failed HID read, or a mic stream error other than an underrun
  (`DeviceNotAvailable` is what WASAPI reports), is waited out and reopened every 2 s;
  a clip in progress when the pad vanishes is discarded. Neither has to be present
  at startup either; a missing mic prints the inputs it can see, so a mistyped
  `mic=` is visible as a name absent from that list. Whisper's silence phantoms
  ("Thank you.") are dropped when the clip's RMS is under 0.01, and every clip prints
  its level so that floor can be tuned from real numbers.
- **No file is written live; reloads are the return path.** Measured: `LoggingChat`
  creates `Logs\WoWChatLog.txt` on demand and then writes nothing, not even across
  two reloads. An addon-registered CVar set to a marker, and our own macro edited
  to carry one, changed **zero** files under the client in 25 s: settings and
  macros reach disk at reload or logout, like SavedVariables. (`Screenshot()` does
  write at once, but reading data out of it is the pixel strip by another name,
  the ToS-gray thing this project declined; that is the player's call.) So the
  agent's answer carries `look`: it gets a Reload button offered, and when the save
  lands the helper calls it again with the refreshed context, so one press is the
  whole cost of the agent seeing what its code did.
- **The chat draft survives cancel, by Blizzard's design.** The box closes on
  losing focus only when empty (`ShouldDeactivateChatOnEditFocusLost` is
  `GetText() == ""`), in every chat style; Escape clears it (`ClearChat`), but the
  controller's cancel takes focus instead. Offering `chatStyle classic` was a wrong
  guess made before the source was here to read. The fix: on `EventRegistry`
  "ChatFrame.OnEditBoxFocusLost", which fires before that check, empty the box,
  and Blizzard's own code closes it (`keepChatDraft` turns it off). Dictated
  "/g hi" also runs the box's `ParseText(0)`, which is what typing the space does,
  so the header shows Guild before send. Both new paths get the taint diff the
  first time they run each session (`WowCompanionDB.pathTaint`). Sending from Git
  Bash rewrites a leading `/console` into a Windows path; use `MSYS_NO_PATHCONV=1`.
- **The agent never waits on the player inside a turn.** Its answer is invisible
  until finished, so its first restart sat ten minutes waiting for a Quit press and
  looked hung. Waiting goes to a detached process; the turn ends at once.

---

## From the code's comments (moved 2026-11-11)

History that sat in the addon's comments; the comments now say only what is true.

### Errands.lua
- The raw map API ignores a place's frame `f`, so the first live arrow pointed wrong; positions now come from the nav capability (Polestar's frames). A later "wrong arrow" was a test errand pinned at a different spot than Polestar's target: measure before swapping art.
- Arrow art tried: supertrack chevron (too wide), the tracker's waypoint arrow (curved), NPE_ArrowUp (disliked); the minimap player arrow stayed.
- One grey detail line was unreadable on bright ground: each fact got its colour, the tracker a dark backing. The layout follows Blizzard's objective tracker metrics, set by a design pass from its source.

### Window.lua
- Blizzard's DropdownButton (and a cover over it) stayed out of the controller's focus cycle; the dropdown is plain Buttons.
- A plain Hide left the window on FrameControlsManager's list and the bars dead; OnHide calls FrameHidden.
- L1/R1 once paged the tabs; they became talk-button slots, so the window binds nothing.

### Board.lua
- Anchoring to the 10x10 GamepadPersistentInputLegend put the board on top of the legend; it anchors to the widest visible child background.
- A non-wrapping font string anchored only left and right drew just its first line.
- Hiding the board mid-fight read as a lost panel; it shows in combat (the old hold-until-the-fight-ends path was removed).

### ChatWheel.lua
- The player gave up on a slow line and spoke another, so a "transcribing" tag shows; a 30 s wait looked stuck, so it times out at 6 s.

### Chat.lua
- A Battle.net whisper cannot go out from a macro: the line whispers the friend's character instead.

### Style.lua
- labelStyle reads "Shapes" on this client, not "Shp" (measured); unmatched, the player saw numbered glyphs instead of Sony shapes.

### Bags.lua, BagsStandIn.lua
- BattlepayItemTexture (the store highlight) showed on every slot by default.
- The controller cursor and our own highlight both landed on a slot (two markers, two tooltips).
- The secure child of ContainerFrameCombinedBags replaced the first stand-in (their frame at alpha 0 under ours, mirror mode, cursor anchors).

### Interact.lua
- Earlier combat-interact designs saved `mode`, `takeKey`, `holdTested`, `tapMoved`; `db()` clears them.

### Fonts.lua
- An odd entry in `GetFonts()` raised a Lua error on a font switch; each object is read under pcall.

### Engine.lua
- SecureHelper calls made in a fight showed "Interface action failed" 40 times in one night: the deferred focus helpers.

### Tests.lua
- The first PlaceAction run was spoiled by chatopen's taint living on: one test per UI session.

### Export.lua
- Advice the export now prevents: an off-hand beside a two-hander, a pouch already worn, Skinning called missing.
- StanceBar frames are the in-form page of the bar `GamepadStanceBarOverride` names, not a bar of their own (the player's correction).

### Status.lua
- The first heartbeat used 10 s bells the game held open for good; it moved to `pulse-a.wav` / `pulse-b.wav`.

### Probes.lua
- The first probe called every read-shaped API; one crashed the client in C, seven were ADDON_ACTION_FORBIDDEN, and the crash named only "call 58 of a batch": the name is now held in a local while it runs.

### JobsModel.lua
- The game's and the PC's clocks were measured 2.3 s apart (2026-11-10).

### The Companion window and its messages (the player, 2026-11-10/11)
- Each message got its own controls ("give the individual messages their own panel ... once a message doesn't have anything you can do to it anymore, the majigger goes away"), as small icons on the lines already there; the glowing loot X beside a plain arrow did not match, so both are one flat family.
- A cancel is an intent until the job ends ("I'd like to truly know that it actually got cancelled"); an X on a message already sent read as cancelling the message, so the running job's X sits on the work line.
- Hiding the button under the cursor left the cursor aiming at nothing; Xs scrolled out of view were still reached below the window; the scroll frame did not redraw until the cursor moved; up from the scroll arrow did not reach Cancel (the jump chain).
- A line placed among ones already read made the conversation jump, and a queued line covered the working line: lines only append, the work entry changes in place.
- Two shortcuts' legend lagged the tab; on Errands "square to cancel, cancel what?": they live on the Chat tab only. L3 presses the offered button.
- A Reload from one agent replaced the Quit another had offered: one offer per conversation.
- The window "randomly disappearing and sometimes showing up in combat": secure buttons are stowed for a fight (Stow.lua).
- Replies waited unseen unless checked: the minimap button shows unread news.
- The slate: the two darkest of three tried; Blizzard's tiles first (marble too busy and near black, rock flat grey, the neutral tile wooden planks); brown beside grey read as muddy. The warm off-white for replies was an experiment against halation on a TV.
- Top tabs, not side tabs (tabs on tabs beside the list); the well's shadow; "one panel that you filled with stuff" (ButtonFrameTemplate); the window scale for a TV.

### Other addon comments (2026-11-11)
- Export: a quit released the character mid-export and wrote four "-- nil" lines; the export now says the character was released.
- Fonts: SetFont's false on a first load was measured to mean "loading", not "refused".
- Link: bells asked every frame made the game hold its sound files; at 0.1 s it never did, and 0.5 s was the earlier rate.
- Offer: the click edge was measured one variable at a time: "AnyUp" ran PreClick and PostClick but not the macro, which read like a permissions refusal.

### The companion's comments (src/, crates/, 2026-11-10/11)
- Bells: a small bell polled constantly was locked for good (the window bell); a bell deleted while polled and made again was never heard (223 polls, 0 heard, 2026-11-10); the quiet bell, 10 ms of sound padded to size, could not be emptied once polled; a retry that gave up quietly made a stuck bell look like nothing.
- Slots: a session spent all 64 (progress lines nearly half) and every later reply was lost; there are 512. After a relaunch, messages were counted against the old session and the fresh addon waited on a slot that had already rung (2026-11-10): the cursor's stamp holds the game's start. A ring that reached an idle set across a reload was taken before its slot was written, the old inbox read and the real one never (2026-11-11).
- Twice a retired handler still live in the game kept opening the chat box: a stuck chat box and a half-dead controller. Hence `addon_is_stale`, which held everything but lines, progress and reloads while the addon on disk was newer than the UI session. It went on 2026-11-11: an evening of agents installing addon files dropped the player's dictation ("You are welcome", "Hello") and `heard`, and what it guarded against, our code opening Blizzard's frames, `tools/luarules.py` refuses at the source since 2026-11-10.
- Install emptied every inbox and bell and wiped messages the addon had not read ("Inbox.lua is empty", "slot 4 failed: nil", 2026-11-10). A `"$Exe:"` stopped the release script parsing, unseen until a release (2026-11-11); a test parses it now.
- Messages were Lua text built by `format!`, edited with `replacen` and told apart by their prefix; a field added in front broke a reader elsewhere and lost every reply made while the game was closed (2026-11-11).
- Jobs: while every clip let go during another's hearing joined it, an 11 s transcription swallowed the two messages after it (2026-11-10). A cancel hit the message after the one meant, and a cancelled message the agent had seen was answered as if said (2026-11-10).
- Requests: L1's addon split ran out of steps and stopped dead until someone said "continue" (2026-11-10). An L1 request ended when its announcement failed (the game had closed) while its agent worked on, and the reply was lost (2026-11-11). A background command finishing after a turn woke it again, and its "No change from my last message..." replaced the real answer twice (2026-11-10).
- The voice loop: sending from it froze the buttons and the cues whenever an agent was talking (measured with a request made while another ran). Making a slot's conversation locked the main one, held for a whole request: the voice loop waited minutes, the pad and the rumble dead (2026-11-10).
- Restart: closing the mic before the next copy opened its own let Windows drop the hands-free link, and the first press after every restart recorded silence (seen twice). Both copies read the pad and answered one clip twice (2026-11-10). A game still saving after its window closed counted as a second client beside the new one (2026-11-11).
- Mic: a floor on level dropped a real, quiet sentence (0.0024, the first press after a restart) without a word to the player. The resampler before the sinc doubled each sample of an 8 kHz mic, mirroring the voice into 4-8 kHz, and let half of what a 48 kHz mic heard above 8 kHz fold back into the voice.
- Strip: three `strip --send` reads in a row each returned the one before (2026-11-11); each read names a fresh id. Two developer agents of one session "got each other's text" twice (2026-12-02, 16:41 and 16:42): one had rewritten the other's `probe.py` in the session's shared scratchpad, so the other sent its Lua (companion.log: the PART 1-3 reads went out under fresh ids at those times, never the asker's own Lua) and got that Lua's correct answer; two senders reading 10 markers each at once through the companion matched 20 of 20. What the filing did let through: a read nobody waited for was kept an hour and handed to the next waiter of that id (agent-chosen ids were reused); a read is now filed only for the waiter registered before its Lua went.
- Saves: an edit of ours put a raw newline inside a string and broke a save file for minutes (2026-11-11). We no longer edit saves, and every save the game writes is copied.

## The frame bell trial (2026-11-11)

The player asked for the game to check for messages every frame instead of every
half second ("if it's cheap i'd do it every frame"). Measured first, in game at
120 fps: a check of a missing file cost about a microsecond and moved no frame
time, and the half-second pulse bell played 2 ms after it started. The trial
(PC 850e3ca, game 3a25fb2) rang eight frame bells `f1`..`f8` beside the message
bells, with the message bell's ten-second file, emptied 2 s after each ring.

It broke delivery for the evening. The ten-second bell is streamed and was not
playing a frame after it started, so the game restarted it every frame and never
heard it; a file being played is held, so the PC could not empty it. Left
ringing, `f3` rang again for slot 11, 19...: the game took those slots (an
earlier session's message, skipped), and ran ahead of the PC to slot 26 while the
PC wrote slot 9, so everything after went into slots the game had passed. The
constant restarting also held the heartbeat's pulse bells (the minimap button
went grey). "Beside" was not isolation: the trial shared the game's sound system
and, by taking slots, the message channel's cursor. `/wc frames off` and a
reload restored it. The one real message the frame bell caught arrived in 8 ms.
What came of it: docs/proposals/slot-bells.md (a bell per slot, a set per
session, watched before it takes anything).

## The companion's settings move into the game (2026-11-12)

The talk button lived in two places that could disagree: `ask=` in
settings.toml (the bit the companion reads over HID) and WoW's binding of
`WOWCOMPANION_WINDOW` (the tap that opens the window). On 2026-11-11 the WoW half
was simply empty after 5834a61 and minus did nothing in game. Rejected on the way
(docs/proposals/settings-in-game.md): the game as the truth, which needs either
a name-to-bit database for every pad (SDL's `gamecontrollerdb.txt` has the
DualSense and the Edge with the measured bits, but its lookup and WoW's own
remapping make it a second implementation agreeing by hope) or a screen read per
request (and no talking on loading screens). Chosen: the companion holds every
setting; a button is set by pressing it on our page, so one press gives WoW's
name and the bit, stored together; WoW's binding is a copy the addon writes from
`status`. The setup window's button learning went with it: it guessed buttons by
which bytes stayed still (a counter byte fooled it); buttons now come from the
pad's report descriptor, Sony's layout or the XInput word. Built the same day:
the Lua half 3e9b04f (Main), the Rust half after it. The fallback tag is
`settings-in-game-before`.

## The strip's reads cost frames; a window of ours keeps the game composited (2026-11-12)

With the command-strip watcher on, WoW ran at 116 fps instead of 120, and the
player felt it as stutter (with vsync, a frame shown twice about four times a
second). Lowering every graphics setting to the minimum still gave 116, so it was
not GPU headroom. Turning the watcher off gave 120. The cause: a game in
independent flip hands its frames straight to the display, and every Desktop
Duplication capture made Windows switch it onto the compositor and back, losing
frames at each switch. A 2x2, alpha-2, click-through, never-activated topmost
window over the screen's corner keeps WoW composited all the time, so a capture
switches nothing: 120 fps with the watcher looking twice a second, and 116 again
the moment the window closed. The window now lives with the capture session
(`src/composited.rs`). The cost is a frame reaching the screen up to one refresh
later. With looks cheap, the watcher went to ten looks a second (a press waits
about 50 ms instead of 250), still 120 fps. Considered and left for later: hearing the game through its file opens
(ETW, docs/proposals/etw-signals.md), which needs no capture at all.

## A request outlives the companion copy that started it (2026-11-12)

A restart waited for every request in flight, because an agent's answer came
back on a pipe the starting copy owned: an R2 request held a restart for ten
minutes, settings changes queued behind agents (before they became hot), and a
crash lost the reply in flight. Now an agent starts detached, its prompt a file
for stdin and its stream and complaints files in `runs\<job>\`, with `run.json`
naming its conversation, round and process (id and start time, so a later
process given the same id is not taken for it). Any copy follows the stream to
its answer. At a hand-over or exit the old copy's followers let go of their
runs, any reply already on its way out finishes, and the channel closes; the new
copy takes over (ledger, runs, the game's commands) only once the old one has
exited (the companion lock), so two copies never write the ledger or the slots.
A job running at a start with its run on disk is followed again instead of
ended. The look waiting for a reload moved to a file for the same reason. The
progress courier no longer holds a finished request: it slept 15 s after a
progress line before looking again, so a reply could wait on it (rarely: 1 of
36 replies that followed a progress line went out right after one).

## A session's messages waited on a slot that never rang (2026-11-12)

At 21:11 the player reloaded twice in 23 s, and for the whole session that
followed the game took no message (`channel.taken = 0` in 5,064 plays): Main's
replies, the agents' reads, everything. The cursor took the session from Core's
save time, the bell set from Link's load count. A send landed while the game
was writing its save: Core's file was new and Link's not yet, so the cursor
started over at slot 1 in the old set. At the next send Link's count was new,
the set moved on, and the cursor went on at 2. The game waited on its set's
slot 1. The two readings had been compared on every send since 2026-11-11
(`session.rs`, on trial), 162 agreements and this one pair of disagreements,
which the trial's audit lines showed. Session took over the channel: the cursor,
the set and the slot count come from one reading of Link's save, so they cannot
come apart, and a save that does not parse yet is read again.

## The conversations filled with old copies of the character (2026-11-12)

The player noticed the agents getting worse. Measured from their transcripts:
L1 at 940k tokens of a 1M window, R2 545k, R1 495k, Main 490k, L2 360k. Each
request after a reload carried the whole export, profile and integrations
(28k characters): the companion skipped it only when unchanged, and a reload
always changes it (its time, the press counters and log), and the agents ask for
reloads all the time. L1 had been sent 235 copies. Claude Code compacted only
near the 1M window. The character became a file the agent reads (the message
says it changed and where each section is), the profile moved into the appended
system prompt, and `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=20` makes a conversation
compact at about 200k: measured honoured by `--print` on a resumed session (2%
compacted 27.8k to 5.8k in 12 s), while `CLAUDE_CODE_AUTO_COMPACT_WINDOW` alone
was not. A fresh agent reading the file answered from it at 57k tokens.

## A message stayed "running" above newer ones (2026-11-13)

The player saw Main's work line, its seconds counting, sitting above messages
sent and answered after it. Two messages had been said while Main was busy, and
one run took both. The companion restarted onto a new build during that run. The
run's members were a field of the jobs table, held in memory only; the ledger
keeps each job's id, conversation and state. The copy that took over followed the
run by the job that led it, and its answer ended only that job. The other job
stayed running for good, and the game draws one work line over a conversation's
running jobs, from the oldest. The field is gone: a conversation runs one agent
at a time, so its running jobs are that run's, which the states alone say, and
the game already read them that way.

## The pad buzzed and nothing reached the game (2026-11-13)

From a reload at 16:25 every send failed and the pad buzzed three short pulses
at each one. The game's audit had saved a line cut by bytes inside a "→", so
Link's save was not UTF-8, the companion read it as UTF-8 and gave up, and the
session could not be read. The slot count read 0 when the session could not be
read, and a failed send compared the slots used (also 0) with it and called
every slot spent, which is the alarm. Saves are now read as the bytes the game
wrote (a cut character reads as U+FFFD), all through `savedvars::read`; the slot
count is unknown, not 0, when the save does not read; and the alarm rings where
the cursor finds every slot spent, not from a second reading after a failure.

## The game took slots the companion had not written (2026-11-13)

Dictated lines and replies went missing. The take audit showed the game taking
slots before the PC wrote them, in runs of 2-3, at random moments. Each one read
an earlier session's inbox, so the message the PC wrote there later was never
read, and the old inbox was handled again. A design that carried every
unconfirmed line in every slot was drawn up. The player asked whether it patched
around a bug nobody had found, so the bug was looked for first. A probe beside
the channel ran the channel's own procedure on empty bells nothing writes. From
18:15 to 22:05 the probe played in the same frame as the channel's bell, and it
had the same false rings at the same frames: 26 of 26, run for run. A real sound
never misread.

The cause is in the game's sound system, not in the names or the PC. The game
opens a sound file in the background, and an empty one reads as playing until
that open fails. That is usually within a frame, and several frames at a busy
moment. bells.rs had said an empty file fails "at once". A control bell played
in the same frame was tried and read quiet on one of the next five false takes,
so it went; asking again later was turned down (a delay, and a guessed
threshold). A slot stamped for an earlier session is now dropped, not handled
(docs/proposals/reliable-channel.md).

## One inbox for every slot, tested in the running game (2026-11-14)

A false ring costs a message only because a slot is one message. On slots no
session reaches, with the game running: a slot whose Slot.xml names a file
outside its folder (`..\WowCompanion_S504\Inbox.lua`) loaded that file, and each
load read it as it stood, after it was replaced by a rename. Hard links read
fresh too, but need NTFS, and a rename needs nothing. Timing a load with an
empty inbox opened the game's error window ("File ... Inbox.lua is empty."): the
game reports an empty Lua file as a Lua error, so the one inbox is never empty
and never half written. A slot load costs 2.6-6.5 ms whatever its size up to 50
KB. The inbox went on trial beside the channel (docs/proposals/reliable-channel.md).

In the trial's first session the channel lost six messages to false takes, a
run of five in one second among them, and the player's request with them; the
trial, reading the same writes through its own slots, lost none, and its false
rings cost a slot each. The mailbox became the one inbox, and the slots' own
inboxes, the PC's slot cursor and the session stamp check went.

## The Companion window would not close in a fight (2026-11-14)

The player: "CLOSING WINDOWS SHOULD WORK IN COMBAT". With the window holding
the controller as a fight began, closing it said "Interface action failed" and
left the pad on the closed window, the bars dead, until the fight ended; the
same block was in the record four times the day before. Blizzard's
SmartNavigation hooks the hide of every window it has focused, and the hook
calls a SecureHelper-wrapped function, which refuses addon code in a fight: our
close button and the talk tap hide the window from addon code. Restricted
secure code cannot help (no clock to tell a tap, and no handle on an
unprotected frame in a fight), and the manager's focus switch is not ours to
call. Blizzard's documented way in is `ADDON_RESTRICTION_STATE_CHANGED`: during
its dispatch, as the combat restriction activates, the wrapped calls still
work. So there every open window of ours leaves the controller's focus, and a
window closed in a fight is stowed off screen until the fight ends
(`WC.ShowPanel`, `WC.HidePanel`, Engine.lua). The Companion window, the
settings page and the item view all share it.

## False rings came in bursts (2026-11-14)

The first session on the one inbox spent 39 slots on 14 writes in six minutes:
false rings in runs of up to nine in a second, at quest givers and gossip. After
every ring the poll asked the next bell at once, which the old channel needed to
drain a burst one slot at a time; with one inbox a take reads every newer write,
so the at-once ask only asked the same empty bell again inside the same busy
moment. It went: the next ask waits for the poll's 0.1 s.

## The bags joined the focus cycle (2026-11-14)

Our bags took the pad whenever they were open and were never a UI panel, so
the focus button and the triggers could not reach them: from the bags the
focus button never returned to combat (the player). Out of a fight they are now
a UI panel with no area, and the pad is held while the controller's focus is on
them; in a fight they leave the cycle like every window of ours, and the focus
button's keys switch the pad between them and combat (`WC.ShowPanel`'s
`holds`: the window rejoins after the fight only if it holds the pad then).
Blizzard's bag button opens ours, or gives an open one the pad back.

## The bags became Blizzard's frame wearing ours (2026-11-14)

Our own secure pad drew its own cursor, its own triangle menu and its own
focus handling beside Blizzard's, and each kept drifting from the game's rules.
The trial turned it round: Blizzard's combined bags stay the focused window at
alpha 0, and every stop of theirs is cursor-anchored onto our layout. Lessons:
their grid counts a cell's height from the bottom (short rows above full ones);
their cursor starts on the backpack's bag icon, which had to be anchored before
the first open (at login); menus open beside their unseen buttons and are held
beside ours from an OnUpdate (a timer showed a one-frame flicker). The player
found it better than our bags had ever worked, and it became the only path:
BagsInput.lua, BagsMenu.lua, BagsStandIn.lua and the `Bags` macro went.

## Raid-targeting wheels: the two pieces measured (2026-11-15)

Out of combat and solo, a `SecureGroupHeaderTemplate` header made its member
button with `unit=player`, and a snippet run with `SecureHandlerExecute` read
that unit and set another button to `type=target` with it. Inside the
restricted environment the header's `child1` attribute reads nil;
`GetChildren()` gives the members. A wheel slot whose macrotext is another
wheel's `/click WCWheel_<name> Macro` opened that wheel on release, and its
slots worked (the player's press). Not yet measured: the header's members
following the roster in a group, and either piece in a fight.

## A live two-way path through addon enable states, measured (2026-11-22)

Wisp (github.com/fedeya/wisp-ai, another Forever companion) carries messages both
ways through the character's `WTF/Account/<acc>/<realm id>/<char>/AddOns.txt`:
the game sets helper addons on or off and calls `C_AddOns.SaveAddOns()`, which
writes the file at once; the PC writes it (beside, renamed over) and the game
rereads it with `C_AddOns.ResetAddOns()` and `GetAddOnEnableState`. A trial
(commits 215ebf3, b7739c1, removed after) carried a 16-bit value on 32 bit addons of its
own and echoed it from the PC, one value in flight at a time, beside the channel.

- **The character is `UnitGUID("player")`.** A name ("First", all Forever
  gives) matched no character and nothing was written.
- **What the file holds changes**: before the trial it listed four addons; a
  write after a /reload listed every installed addon, and dropped two Blizzard
  addons' lines (put back by hand). Absent reads as the default (on, for these
  addons).
- **Burst, idle, 60 s:** 2,352 round trips, no losses; round trip 16.4 ms median,
  35 ms worst (two frames at 120 fps). `SaveAddOns` 0.26 ms, `ResetAddOns`
  0.12 ms median but 4.3 ms at the 95th percentile.
- **One a second for 30 min of play, 366 trips in fights:** in a fight
  `ResetAddOns` costs 4.6 ms median (0.2 calm) and `SaveAddOns` 1.6 ms (0.3), so a
  reread every frame, as Wisp polls, would cost half of a 120 fps frame. FPS
  held 119–120 median in fights and out; the frame after a write 8 ms median.
- 54 of ~1,500 slow-run values timed out: each time the PC read the file with
  none of the trial's lines in it (a read while the game was writing it) and,
  keying on the file's time and size, did not read it again. The PC side must
  key on content, as Wisp retries from a fresh read.

Not adopted: the player was unsure of the benefits. What it would give: the
agent reading the game within a turn without the strip, the PC knowing a text
box has focus (typing into the Group Finder box Blizzard locks against addons),
deliveries acknowledged as they land.

## Where a request's time goes, and effort measured (2026-11-22)

567 past requests (the transcripts): a median of 44 s, nearly all of it the
model's own turns (1 round trip 6 s, 2 17 s, 3 31 s; about 80 tokens a second,
mostly thinking). Every agent ran at medium effort though the CLI's settings
said high. What cost round trips that need not: compaction inside a request (70
times, about 50 s each; now done while idle), place lookups relearning Polestar's
database (now `nav.find`), live reads whose Lua failed and waited out the strip's
timeout (49; the game now says why at once), and loading WebSearch and WebFetch
as deferred tools first (17; now loaded from the start). Rereading other addons'
and Blizzard's files was spread thin, no file in more than 9 requests.

Effort: 22 read-only past requests replayed at low, medium and high (`think`,
the game reading only), answers judged blind against the original and the
player's next message. Scores of 66: low 50, medium 56, high 56. Median time: low
46 s, medium 48 s, high 86 s. Main runs at medium, named on the command line.
The longest replays waited on web pages: a hung site took the full 60 s WebFetch
timeout, twice, 120 s of a 208 s answer. WebFetch has no setting for it, so a
hook (`hook fetch`, src/hook.rs) asks the site for a first byte first and refuses
the fetch when none comes in 10 s.

## HDR video (2026-11-18, 2026-11-23)

Recording the desktop with HDR on never came out right. ddagrab's 8-bit output is
blown out (whites about 3x). Its 16-bit output is correct, but ffmpeg (7 and 9.0)
clips it at 1.0 before it can be scaled down, so the picture is flat and grey; the
10-bit path was already clipped too. CPU correction also ran at only 17 fps in 4K.
What works: Windows HDR off while recording (`DisplayConfigSetDeviceInfo`, advanced
colour state), plain ddagrab, HDR back on after. `tools/record.ps1` does this, and
a hidden copy of it restores HDR when ffmpeg ends, however it ends.

## Addon lines in chat break opening chat in a fight (2026-11-24)

"Interface action failed" in bursts of forty: the controller's focus switch, its
binding footer (`SetOverrideBinding*`) and its bar highlights (`SetFrameLevel`,
`SetShown`) all refused, blamed on SimpleController_Bars. The saved stack began at
`OPENCHATSLASH`: the player opened chat in a fight, `ChatFrame1` took the gamepad
focus, and the manager ran tainted. The taint was the chat frame's own state:
`issecurevariable` found `ChatFrame1.visibleLines[n].messageInfo` and its scroll
bar's fields written by whichever addon last added a line (Bars' login notice
then, GearQuest's later). So no addon of ours writes Blizzard's chat frame: the
Simple Controller suite's notices went to a message frame of its own
(`SimpleController.Say`), and the luarules `chat-print` exceptions went with them.

Read again on 2026-12-02: the failure needs the controller UI, chat opened in a
fight, and an addon's line among the visible lines, and any addon's does it;
Polestar and GearQuest print there anyway. Errors shown on our toast were missed,
and probes (agent code's output) crowded the conversation. So problems became one
line each in the chat frame, through `WC.Problem` alone (once per text a session,
kept in the Status tab's Problems list), and probes went only to the run record.

## A window of ours takes the controller in a fight (2026-11-26)

For twelve days the docs and comments said our windows could not hold the
controller's focus in a fight. That was never measured: what was measured
(2026-11-14) is that addon code calling the manager in a fight is refused. The
claim had grown from that into "impossible", and the player asked for proof.
The trial (FocusTrial.lua, removed after): a protected frame inheriting
Blizzard's `GamepadBaseDialogTemplate` and `SecureHandlerStateTemplate`, marked
focusable out of combat, shown by the state driver `[combat] show; hide`. Its
show is secure, so the template's OnShow called the manager's `FrameShown` as
Blizzard's own code. Mid-fight it was in the manager's shown frames and focused,
the player moved focus to and from it with the focus button, the cursor walked
onto its button, and cross ran the button's OnClick ten times in a second.
Nothing was refused and no blocked notice came. The driver's first show came
about a second after `PLAYER_REGEN_DISABLED`, not at once.

The same evening, **a tap told from a hold by secure code** (TapTrial). I had
said secure code has no clock; Blizzard's state driver is one: every 0.2 s it
sets a watched attribute back to its conditional's value when anything changed
it (`resolveDriver` in SecureStateDriver.lua), and that runs our
`_onattributechanged`. A secure button on the talk key (an override binding
over it) set the attribute on press; each set-back counted a step and set it
again while held; let go before the second step was a tap. In fights: taps of
91 to 150 ms counted 0 or 1 steps and showed or hid a protected window on
`GamepadBaseDialogTemplate`; a 2 s talk counted 10 and changed nothing. The
window's `SetBindingClick` from a secure OnShow wrap bound L1 and R1 in the
fight (8 and 10 presses), `ClearBindings` in the OnHide wrap gave them back,
and cross on its button ran 12 times. Then **the keys followed the cursor**: each
button's OnEnter and OnLeave wrapped by secure code (`SecureHandlerWrapScript`,
the window as header) bound L1, R1, cross and circle on the window with
`control:SetBindingClick` and freed them with `control:ClearBindings`. The first
try bound on the buttons themselves, unprotected, and in a fight the restricted
handle to an unprotected frame is refused, silently (0 of 24 entries bound);
with the buttons on `SecureFrameTemplate` and the window owning the bindings,
every entry ran the wrap and cross (a secure action button's macrotext), L1 and
R1 all arrived mid-fight (7, 11, 13 presses), and the character's L1 chords cast
with focus back on it. The controller's own circle failed: SmartNavigation's
`AttemptClose` clicks `activeFrame.CloseButton`, our Lua field, so the click ran
as ours and the secure hide was refused ("Interface action failed"); circle
bound by the wrap to the close button closed it cleanly.

**A protected bag window in a fight** (2026-11-27, a trial since removed). Blizzard's
combined bags bind the face and menu buttons again on every cursor move (their
footer), so triangle could never be only ours there, and the focus button in
them enters the hidden search box (bags <-> search, never gameplay; their
spellbook, talents and professions do the same), which also left L1/R1 targeting
refused (`IsOnlyCoreBindingSetActive`). A window of ours on
`GamepadBaseDialogTemplate, SecureHandlerStateTemplate`, shown by a `[combat]`
state driver while the bags were open, with one `SecureActionButtonTemplate`
cell per bag slot (`type=item`, `item="bag slot"`) whose wrapped OnEnter bound
cross to the cell, triangle to an insecure menu button and circle to a secure
close: in a fight the focus button went to gameplay and back, triangle opened
only our menu, cross used the item. From insecure code in a fight, picking an
item up worked but putting it down (a move, a split) was blocked, and
`UseContainerItem` was blocked. The player wants use on square, as Blizzard's bags.
Trial 2 (the same night): the slots were Blizzard's `ContainerFrameItemButtonTemplate`
made protected (`, SecureFrameTemplate`), each under a protected frame per bag whose
`SetID` is the bag (never the `bagid` attribute: its handler stores the value from
our call), keys bound by the wrapped OnEnter with `control:SetBindingClick(true, key,
name, "LeftButton"/"RightButton")`. In a fight square used, cross picked up, put down
and swapped, a split from our menu (`C_Container.SplitContainerItem`) landed by
cross, and the focus button went to gameplay and back (the player: "that all works").

Trial 3 (2026-11-28, removed): the window made a child of `ContainerFrameCombinedBags`
(ignoring its alpha) showed and hid with theirs, in a fight too, and their frame became
protected. But the focus went to ours and, 0.3 s later, to theirs, every time, in and out
of a fight: their footer then held the focus button (bags and search, never gameplay) and
the controller never reached our window. Riding on their frame brings their focus with it;
the window has to open on its own.

Trial 4 (2026-11-28, the same night): Blizzard's own bag path opening our window. A
protected child of `ContainerFrameCombinedBags` (SecureHandlerShowHideTemplate) arms a
secure clock in its `_onshow` (a state driver's 0.2 s set-back, as the talk button's);
the set-back shows our protected window after the manager has focused theirs
(`ContainerFrame.OpenBag` → `FrameShown`), so ours, shown last, keeps the focus, in and
out of a fight (log: focus ours at 0 and 0.3 s). Use, pick up, put down, split from
our menu and the focus button to gameplay all worked in a fight ("All that seems to
work"). One gap: circle closed only ours, leaving theirs open and focused (invisible).

The real window (2026-11-28): trial 4's opening became Simple Controller: Bags' own
(`Open.lua`), its window `Look.lua`'s, made protected; Skin.lua (Blizzard's frame wearing
ours), the bag icons row, the add-slots cell and the grid switch went with it. The clock
now also hides theirs as ours shows, closing the gap circle left.

## The Companion window drew frames mid-fight (2026-12-01)

`blockedStacks` at 11:09 and 15:14: a line arriving while the player fought with the
Companion window shown, "Interface action failed" nine at a time. The stack ran from
the transcript's turn divider (`ScrollBar.Divider`) to `Style.Run`, whose size-follower
frame was `CreateFrame("Frame", nil, owner)`; SmartNavigation hooks `CreateFrame` and,
given a parent, re-reads that window (`UpdateParent` -> `RefreshButtonGroups` ->
`SecureHelper` `SetAttribute`), refused under the Combat restriction. `WC.ChildFrame`
already made frames with no parent for this reason; `Style.Run`, `Style.Button` and the
lazily made rows (the Status tab's, the Loot tab's icons and vines) did not. They do
now, and `tools/test_window_frames.py` fails on any parented frame while drawing. A
pool of spares made out of a fight, with drawing waiting when none was left, was the
first design; a parentless frame runs none of Blizzard's code, so nothing has to wait.

## A dev-load stayed in the inbox for the session (2026-12-10)

The player felt stutter at every message. WC.Perf: "Link slot load" 65-70 ms at every
incoming message (a 260 ms peak), "Link handle dev_load" 860 ms. The inbox, Mail.lua, was
31.7 MB: write 22 of 65 held one `dev_load` of 75 files, 31.8 MB, 30.3 MB of it the
walking maps' 30 Tiles.lua and 2 Map.lua, which differed from a stale install (the other 43 code
files were 1.4 MB). The game had answered it 5 s after (the PC's `read` of its key went as
write 24), but the inbox kept every write of the session as sent: only a newer message of
the same key (`outdated_by`) ever took one out, and no second dev-load came. Now a write
keeps its number but not what the game will never read again: every write up to an ask
whose strip answer the PC has read (the game draws it only as it applies that write), and a
message past its due. dev-load refuses the data addons' files and a set past 2 MB.

## Moved from CLAUDE.md when it was cut to rules and an index (2026-12-05)

CLAUDE.md now holds rules and a one-line-per-part index; each part's facts are its entry file's
header. The stories its rules carried, kept here:
- The replacement rule (2026-11-10): the send preview gained combat focus and kept minus-to-send
  beside it; the player found it.
- The private-server ban (2026-12-04, "permanently ban all private server code and data"); on
  2026-12-05 our code stopped reading Polestar's databases, whose Codex, NPC data, guides' places
  and gear weights carry private-server databases untagged
  (player/research/polestar-data-loss-2026-12-05.md).
- Changing the channel: on 2026-11-10 five changes in one night (shorter bells, deleting, quiet
  bells, polling more bells) each broke delivery in a new way, the player went most of the night
  without replies, and three sets of bell files were abandoned under new names because the game
  held them open. The frame bells broke delivery for an evening by taking the channel's slots
  (2026-11-11). The slot bells became the channel on 2026-11-11, replacing the message bells
  (`m1`..`m8`, polled every 0.5 s) and the catch-up bells; the one inbox, on 256 slots of its
  own, replaced the slots' own inboxes on 2026-11-14.
- Quick runs on Sonnet at low effort: Haiku was too weak (the player, 2026-11-10). Quick's
  mode (its rules, model, turns and trimmed export) went on 2026-12-07, once each slot chose
  its own engine and model in settings.toml: "that's sort of vestigial" (the player); L2+R2
  is an ordinary conversation, still keyed `quick`.
- The agent's model and effort: Opus at medium, measured against low and high (2026-11-22, above).
- Strategy lists in the agents' wakes: L2 stopped at the dip list it was handed (2026-11-30), the
  player's "a more featureful box"; the terms for designing for the agents date from that day.
- One cursor in our lists: a cancel then a cross cancelled another auction (the Auction critique,
  2026-12-04). Every stop in a list is one of its things: the player, 2026-12-04, "forcing it into
  the existing list box because it's a list" (player/research/grouped-lists-review-2026-12-04.md).
- Rebuilding from a design: the player, 2026-12-04, designers and builders who start from the old
  code polish its shapes; the Auction and Errands tabs were rebuilt from their designs and the old
  tabs deleted.
- A module's saved copies outlived their files (2026-11-28): the module file became the only copy.
