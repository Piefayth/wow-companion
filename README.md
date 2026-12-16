# WoW Companion

Makes World of Warcraft: Forever playable with a controller (or keyboard and mouse), through a
collection of small addons, including agentic integrations (Claude Code, with optional Codex and Antigravity CLI support)
and streaming dictation.

## You need

* Windows (other platforms WIP)
* WoW: Forever, and a controller or a keyboard and mouse
* (For speech) a microphone; without one, requests are typed
* For agents, install and sign in to the command-line program you use. The default,
  [Claude Code](https://claude.com/claude-code), uses your Claude subscription.
  Install it in PowerShell with `irm https://claude.ai/install.ps1 | iex`, then run
  `claude` to sign in. You can also choose Gemini through Antigravity CLI (`agy`)
  or Codex per conversation in **Chat → More → Conversation → Model**.
* Agent tools need [Python 3.10 or newer](https://www.python.org/downloads/) on PATH.
  Setup installs the packages they use. Dictation alone needs no agent or Python.

## Install

Already using WoW Companion? Follow **Update** below before installing this release.

For a first install, unzip the [latest release](https://github.com/Piefayth/wow-companion/releases/latest),
run `wow-companion-setup.exe` and choose **Save and install**. When it finishes, choose
**Start now**, fully restart WoW and use `/reload` when prompted to save your account.

Install the addons only that way (or `wow-companion install <the game's Interface\AddOns folder>`):
copying the release's `addon` folders into the game by hand cannot work, since the companion
reaches the game through 512 slot addons, sound files and the mailbox's `Mail.lua` that
install writes.

## Update

**One-time mailbox update.** The new companion refuses the previous format of
`Mail.lua`. Install preserves an existing copy, so a restart or `/reload` alone
will leave messages stuck.

1. Let all requests finish and check that the replies are in chat. Exit WoW normally
   so it saves them. Quit the old companion from its tray icon or run `wow-companion stop`.
2. Once stopped, remove `%LOCALAPPDATA%\wow-companion\restart.request` if present.
   In the Forever game folder delete `Interface\AddOns\WowCompanion_Mailbox\Mail.lua`.
   In `Interface\AddOns\WowCompanion_Link\Signals`, remove the bell files
   `g0-001.wav` through `g0-512.wav` if present. Setup recreates missing bells
   empty. A leftover sound can use up a message slot before the companion starts.
   Keep your SavedVariables and the companion's `inbox.json` and `ledger.json`.
3. Unzip the new release. In its `wow-companion-setup.exe`, choose **Save and install**
   and wait for success. This creates an empty mailbox for the companion to rebuild.
   If you moved to a new folder and use **Start with Windows**, turn it off
   and back on in the new Setup. Check that the path shown points to the new folder.
4. Choose **Start now** (or run `wow-companion start`) to start the watcher, then
   launch WoW. The watcher starts the companion as the game opens.

**Coming directly from v0.6.4?** That release also predates account-bound mail.
After step 2, once all replies are saved in game, move the old `inbox.json` and
`ledger.json` from `%LOCALAPPDATA%\wow-companion` to a backup folder. After step 3,
keep the companion stopped, log in once, use `/reload` to save the account and
exit WoW normally. Then do step 4.

## Settings

* Game: the game's folder, found from Battle.net's own record of where Forever is
  installed; else paste it (World of Warcraft, or the `_forever_` folder in it). Install
  puts the addons in its `Interface\AddOns`, making that folder when a fresh game has none
* Controller: your controller, or None: keyboard and mouse
* Microphone: Input audio device selection. (Note: Some device + OS + Bluetooth
  card combinations may not support bidirectional audio / will require
  separate input and output devices)
* Speech: Your transcription model
  * Whisper: More accurate, uses GPU, slower, doesn't begin until you stop talking
  * Streaming: Less accurate, uses CPU, faster, begins when you start talking
* **Agent** sets the default Claude model. Off keeps dictation and local Compendium browsing.
* Python: Checks Python for the agents' tools and installs the packages they use
  (lupa, Pillow) into the companion's own folder, with pip
* Auction data (optional): a free Blizzard API client of your own (create one at
  [develop.battle.net](https://develop.battle.net/access/clients)), its ID and secret,
  and your realm's type; the region is read from the game. Test fetches one snapshot
  of your house. While the companion's watcher runs (Start, or Start with Windows), game
  open or not, it fetches your realm's three houses as Blizzard updates them (about hourly), and the agents' price and market tools read them; nothing is kept past
  Blizzard's 30 days. A scan in the game (Scan on the Companion window's Counter tab)
  is optional and adds the moments you are at the house
* Start: Start now, or Start with Windows

## Controls

Push to talk and the voice shortcuts are set on the Settings tab of
the Companion window (the minimap button opens it) by pressing them: a
controller button, a key or a mouse button. A controller's defaults are below.
With WoW's Enable Controller off (Options > Controls), the windows are used
with the mouse.

* Tap Talk to open the Companion window. In Chat, use D-pad left or right
  to change conversations. Press the top face button or right-click for **More**
  (**Panels**, **Conversation** for Model, Compact, Rename, Voice shortcut and
  Hold to archive, **Tabs** for New conversation, Move and Restore archived, and
  **Hold to start over**).
* Hold Talk for Main. L1, L2, R1, R2 and L2+R2 jump to favorites.
  For any other conversation, keep holding Talk, tap the same shoulder twice,
  then step with either shoulder. The board shows who will receive your words.
  Release Talk to send.
* Push to talk + L1+R1: dictation, no agent, into the chat box. With Simple
  Controller: Keyboard, into the focused text box instead; with Simple
  Controller: Wheels, on the channel picked with the right stick

The Simple Controller addons (bars, wheels, bags, keyboard, interact) are
separate, installed on their own; the companion works with them when they are.

## Uninstall

Settings window (wow-companion-setup.exe), Uninstall.

## Privacy

Transcription runs on your PC. By default **Harvest** records your route, loot and
other gameplay locally, even with agents off. Sharing is off by default. If you enable
it in Setup with a contributor token, all unsent and future journal entries for the
selected install go to the destination shown there.

**Agent requests** send your words, player profile, findings and conversation notes to
the provider for that conversation (Anthropic for Claude, Google for Gemini, OpenAI
for Codex). Agents can send file contents, including your character details, bags
and recent chat, to that provider. They can also search the web, run commands and
change files on your PC without asking first.

The companion downloads models, Python packages and game data. It queries Blizzard's
API if you enable auction data.

## Licence

The code is GPL-3.0-or-later; data the companion records or publishes is CC BY-SA 4.0. Data
from other sources keeps its own licence and credit. See [LICENSE](LICENSE).
