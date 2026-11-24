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

- **Wheel management on Wheels' settings page** (the player, 2026-11-24): the
  wheels listed by name (not as macros), each Four-way or Eight-way (eight-way is
  opt-in: its diagonals are hard to hit; new wheels are four-way). A wheel switched
  to four-way keeps its extra slots stored, hidden, back if switched again.
- **Eight-way wheel art matching our four-way art** (the player, 2026-11-24): a
  round of options from `tools/make_ring4_art.py`'s style, picked, then shipped
  (art rule in CLAUDE.md: each round committed, a line in docs/looks.md).

- **Simple Controller core** (the player, 2026-11-23). The extended bind / Edit
  Action Bars screen (today Bars' `Editor.lua`: Blizzard's screen remade on frames of
  ours, reached by bare Square on Blizzard's, which hands over through its own Back)
  moves into a core addon, `SimpleController`, that Bars and Wheels require (the sites
  install required dependencies). Addons register their slots in it: Bars its chords
  and extras; Wheels its wheels, where binding onto a wheel's slot opens it to flick
  and an empty slot offers "New wheel" in the footer. Wheels' "Place on a wheel"
  keybinding goes (the player: no dedicated keybind, everything behind a context).
  Spin and Keyboard stay standalone. Enabled with nothing using it, the core says so
  at login (our own notice, not Blizzard's chat frame). Order: the editor finished
  and committed in Bars, then moved out, then Wheels on it.

- **Redesign the offered button** (the player, 2026-11-15: "we really need to redesign the whole button offerings thing"). One button per answer made a change that needs a /reload and the button that uses it two turns: the buy button came before its Reload, raised a Lua error, and had to be asked for again. And a two-press button (WCAHBuy: price, then buy) showed its price only as a toast the player never saw: the first press looked like it did nothing. The button itself should show what the next press will do.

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
  is the opposite). Simple Controller is their name (SimpleController_Bars, _Spin, _Wheels to come); Bars is the first; the keyboard and the wheels are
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
