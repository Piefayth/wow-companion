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

1. **rc2 for the friend** once the in-game UI is a little better (the player,
   2026-11-12). Built and tried since rc1: the companion's settings in game
   (docs/proposals/settings-in-game.md), hot settings, the game kept composited
   while the screen is read, requests that outlive a restart (src/runs.rs).

- **Redesign the offered button** (the player, 2026-11-15: "we really need to redesign the whole button offerings thing"). One button per answer made a change that needs a /reload and the button that uses it two turns: the buy button came before its Reload, raised a Lua error, and had to be asked for again. And a two-press button (WCAHBuy: price, then buy) showed its price only as a toast the player never saw: the first press looked like it did nothing. The button itself should show what the next press will do.

- **Wheels as their own addon** (the player, 2026-11-23), the same niche as Chord
  Bars. One entry in Blizzard's Keybindings, "Place on a wheel", replaces the
  Companion button's tap (WowCompanion_Wheel/Tap.lua); placing onto an empty bar
  slot makes a new wheel there (the player: "making the wheel is the act of
  assigning to an empty bar"), placing onto a wheel adds to it as now. The ring
  (Core's Ring.lua: look, stick aim, camera hold) moves into the addon, and the
  chat wheel builds on it instead of keeping a copy. Agents still fill wheels
  through its API.

- **Crossed chords in Chord Bars** (the player, 2026-11-23): L1+R2 and R1+L2 as
  two more bars, with a setting "use my action pages 2-3 for them" (page 2 is
  209-236, all ours now; page 3, 237-264, is free). First measure them out of
  combat with a probe while the player holds them (the player: later). Chord Bars
  itself (addon/ChordBars) is built: it should feel like a normal addon, unlike
  ControllerForever, which replaces Blizzard's controller layer. Its name is open
  (maybe a suite with the keyboard and wheels).

## Later

- **The chat wheel configurable** (the player, 2026-11-11: "eventually"): which
  channels and in what order, on the settings page, and/or paged like other
  wheels.
- **Fonts from the folder** (puntable): install generates the font list from
  `Fonts/`, as it does Modules.lua, so dropping in a .ttf is enough.
- **Paged wheels** (the player, 2026-11-11, designed, not built): 8 slots a page,
  any number of pages; L1/R1 flip while the wheel is open and wrap around; page
  dots and a page name; it reopens on the last page used; positions never move
  (muscle memory). Combat-safe: every page's secure buttons are made ahead and
  flipping shows another set. Wheels stay the player's own: none ships.
- **The game reaching the PC through its file opens** (the player, 2026-11-12:
  "we should test that at some point"): Windows' event tracing hears which files
  the game plays, with no screen read; could replace the command strip and some
  reloads. The test is in docs/proposals/etw-signals.md.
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
  is the opposite). Chord Bars is the first; the keyboard and the wheels are
  candidates.
- **The data strip is the live game-to-PC path** (the player, 2026-11-10;
  replaces "no live pixel channel" of 2026-11-09): colour cells our code draws,
  read by the companion. Reloads stay the path for the full export.
- **Opus for every conversation; Quick (L2+R2) is Sonnet at low effort** (the
  player, 2026-11-10: Haiku was too weak).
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
