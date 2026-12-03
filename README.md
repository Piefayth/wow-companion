# WoW Companion

Makes World of Warcraft: Forever playable with a controller (or keyboard and mouse), through a
collection of small addons, including agentic integrations (only Claude today)
and streaming dictation.

## You need

* Windows (other platforms WIP)
* WoW: Forever, and a controller or a keyboard and mouse
* (For speech) a microphone; without one, requests are typed
* (For agentic features) [Claude Code](https://claude.com/claude-code), and
  [Python 3.10 or newer](https://www.python.org/downloads/) on PATH for the agents'
  tools (the settings window installs the packages they use)

## Install

Download the [latest release](https://github.com/Piefayth/wow-companion/releases/latest), unzip, run `wow-companion-setup.exe`.

## Update

Quit the companion (its tray icon, Quit), unzip the new release, run its
`wow-companion-setup.exe`, install the addons again from there, then Start. In the game, `/reload`.

## Settings

* Game: Automatically detects your WoW folder, may need to correct manually.
  Once detected, can install the addons through here
* Controller: your controller, or None: keyboard and mouse
* Microphone: Input audio device selection. (Note: Some device + OS + Bluetooth
  card combinations may not support bidirectional audio / will require
  separate input and output devices)
* Speech: Your transcription model
  * Whisper: More accurate, uses GPU, slower, doesn't begin until you stop talking
  * Streaming: Less accurate, uses CPU, faster, begins when you start talking
* Agent: Which Claude model answers, or Off for dictation only
* Python: Checks Python for the agents' tools and installs the packages they use
  (lupa, Pillow) into the companion's own folder, with pip
* Auction data (optional): a free Blizzard API client of your own (create one at
  [develop.battle.net](https://develop.battle.net/access/clients)), its ID and secret,
  and your realm's type; the region is read from the game. Test fetches one snapshot
  of your house. While the companion's watcher runs (Start, or Start with Windows), game
  open or not, it fetches your realm's three houses as Blizzard updates them (about hourly), and the agents' price and market tools read them; nothing is kept past
  Blizzard's 30 days. A full scan in the game (Auctionator's Full Scan with Replicate
  on) is optional and adds the moments you are at the house
* Start: Start now, or Start with Windows

## Controls

Push to talk and each conversation's buttons are set on the Settings tab of
the Companion window (the minimap button opens it) by pressing them: a
controller button, a key or a mouse button. A controller's defaults are below.
With WoW's Enable Controller off (Options > Controls), the windows are used
with the mouse.

* Push to talk: the agent
* Tap push to talk: opens the Companion window
* Push to talk + L1 / L2 / R1 / R2: separate conversations
* Push to talk + L2+R2: quick agent (faster model, for chat and links)
* Push to talk + L1+R1: dictation, no agent, into the chat box. With Simple
  Controller: Keyboard, into the focused text box instead; with Simple
  Controller: Wheels, on the channel picked with the right stick

The Simple Controller addons (bars, wheels, bags, keyboard, interact) are
separate, installed on their own; the companion works with them when they are.

## Uninstall

Settings window (wow-companion-setup.exe), Uninstall.

## Note

Agentic features run Claude Code with every tool and no permission prompts: it
can change files on your PC. Transcription is local.
