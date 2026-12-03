# Player profile

This player's own preferences and terms. Every agent request carries this file;
the rules in `agent/rules.md` and `CLAUDE.md` are the same for every player and hold
none of this. When the player states a new preference or changes one, write it here
(short, dated), not into the rules. Another player starts from an empty copy.

## Standing terms

- **Controller first; voice is the last resort.** Prefer a setting, an existing
  addon, or a controller-native path. Speech is for when the game offers none.
- **The whole game, not one system.** They engage with most of it and will want
  many things.
- **The agent is at full strength** (every tool, no prompts, Opus), by their choice.
- **Never play for them** (also a product rule): casting, targeting, moving, and the
  step that spends or sends are their press.
- **Nothing pops up over the game** (2026-12-02): never start or restart a PC program
  that opens a window or takes focus (Steam restarted, updated and stole focus mid-play)
  while they play. Change its settings without launching it, or ask first and let
  them start it when they choose.
- **Ask before restarting the game, and never launch it for them** (2026-11-27):
  when something must happen while it is closed, a notification on the PC says
  when it is ready and they launch it themselves.
- **Every "our rule" is verified first** (2026-11-26): before an agent leans on a
  rule of ours (CLAUDE.md, agent/rules.md, docs, a code comment) to refuse, limit or
  shape anything, it sends one independent agent to check that the rule is real:
  where it is written, what measured it, and whether it covers this case. Only what
  that check confirms is said as a rule; an extrapolation is said as one. (The
  Settings-list rule had grown past its measurement, a shown predicate, to forbid
  dropdowns; Blizzard's dropdowns need an options function, and ours on the Wheels
  page had shipped with one.)
- **Never give up on a lookup** (2026-11-20): when a page or source fails, get it
  another way (curl, an archived copy, another version of the page) before
  answering. (Wowhead's comments: the fetch missed them; web.archive.org had them.)
- **Never change how the game behaves without their explicit yes** (2026-11-13):
  settings, CVars, modules that alter play. Explain the option and wait for a
  yes before any step that changes it. (A combat camera module went in unasked.)
- **Addon sources:** strong preference for the addon's own GitHub repository with
  maintainer checks; CurseForge and Wago are fine. Install only after a yes.
- **All UI we build looks like Blizzard's** (2026-11-09): the game's own borders,
  backings, fonts and atlases, never flat colour boxes.
- **The look: "a luxury World of Warcraft addon"** (2026-11-12). The reference is
  the chat well: marbled navy slate turns, washed-out bronze (not Blizzard's
  saturated gold), the medium vine dividers, the fleur-and-heartwood scroll bar.
  A little more elevated than Blizzard's own, at the game's saturation and
  contrast; everything else (the frame, other windows) is brought into that
  palette. Painted detail at a scale that reads at TV distance: no fine grooves
  or noise, no over-smoothing, no belts or accents across the middle of a piece.
  Ornament is wire scrollwork in the vine's bark, never a ball or boss; its
  wire has weight and never tapers to a hairline (thin ends read as fading
  into the dark), and errs bigger rather than smaller (2026-11-12).
  **No heart motifs**, ever: not the ornament asked for (2026-11-12).
  Nothing floats: every element sits in structure (a rule it grows from,
  a cell it fills, a border it closes); a mark or crest placed alone in
  empty stone reads as unfinished. A selection must be the same structure
  as its unselected neighbours, only lit (2026-11-12).
  Every vine joint comes in two variants, ornamental and plain; plain where
  space is tight, like the Status rows (2026-11-12).
  Settings controls (2026-11-12, Trials round 3): sunk wells made the
  buttons look off; a dropdown with no box (bare arrows round the word)
  rejected; the lit well and a small lit socket for a button glyph are
  tolerable. The slate is reused too much and getting old: new pieces want
  a fresh material, not more slate.
  **Existing parts first** (2026-11-12): build new pieces from the window's
  own parts (vines, wire scrollwork, the two stones, bronze, the crests)
  until an insufficiency is identified; a "fresh material" never means a
  new world. Six looks in wood, leather, brass, enamel, iron and lacquer
  were rejected as foreign to the window. Rows in a list are compact, not
  full-height cells sharing the well.
  Raised wells rejected after four rounds (2026-11-12): bevels, slopes and
  shadows laid over a well read as "2001 amateur web designer" overlapping
  rectangles. Depth must be designed with the page's structure (the dividers,
  the joints, the border), never added to a panel on its own.
  Tabs never open into the chat (2026-11-12): its stone is shaded to sit back
  and scrolls, so no tab can join it; tabs stand apart, on its border.
- **Options, built and side by side** (2026-11-12): they hand us the legwork
  for speed, not judgement. Never ask them to think a design up; draw many
  real options at once (six or more, at true size, in game) and let them pick.
  Ask only what only they can answer (taste, a yes to install or restart).
- **No way to reload but our button** (2026-11-12): until they pick their own
  reload key, every answer whose change needs a /reload ends with a `reload`
  step (the Reload button), in every conversation. `look` alone is not enough:
  only Main's look offers a button.
- **No Reload while a test needs the session** (2026-11-28): when they are asked to do
  something before reloading (a recorder catching a clam), no Reload is offered.
- **Nothing of ours opens itself** (2026-11-10). The Companion window opens only
  when they ask (minus tap, `/wc log`); news goes to the board/toast. No data cards
  left on screen: the data strip shows only for the moment of the shot.
- **Data on screen is fine, but the strip is never a ping back to the PC**
  (2026-11-13): no acknowledgements or delivery confirmations over it.
- **API first; screenshots only to read our own displays** (2026-11-10): reading
  anything else on their screen needs their explicit ask; never input to the game
  window.
- **No dead stops** (2026-11-14): the cursor never rests on a cell that
  cannot hold anything (BagPad's filler slots turned down).
- **Clean up freely** (2026-11-11: "I love cleaning up"): remove what is dead,
  done or replaced without asking first.
- **Combat bars are for combat** (2026-11-10): no agent puts a non-combat entry
  (a chat, menu or utility macro, a wheel opener) on the action bars without
  their explicit permission, at minimum anything on the first page (the gamepad
  bars, slots 181-272). Offer another way (a chord, a wheel, a press) instead.
  They may extend this to other pages later.
- **Never change their macros without asking** (2026-11-25): an existing
  macro is edited only on their yes, even when it looks related to the request.
  (Refresh, World Refresh, was rewritten to a layer swap unasked.)
- **No new keybindings without agreeing first** (2026-11-10): agree on how a
  feature should feel before building it, and never add pad bindings (d-pad,
  face buttons) to a window or feature unasked. Chat mode lasts one minus hold,
  never longer.
- **No solution may need a global key binding** (2026-11-28): nothing we build
  or propose is acceptable if it needs a button given over to it everywhere
  (a pad button bound to Blizzard's Open Chat was proposed for the chat box).
  Keys that a window of ours takes only while it has focus are not global.
- **Never bind the sticks** (2026-11-14): moving and the camera always stay
  the player's, whatever of ours is open or focused. A window that takes the
  pad takes what Blizzard's focused windows take (d-pad, face buttons), no more,
  and only while it has focus; a window that is only open takes nothing.
  **One exception, asked for by the player (2026-12-02):** the Explore map's zoom mode, entered
  on purpose from the map: while in it the left stick pans and the right stick zooms; leaving
  the mode, the window or a fight starting gives the sticks back at once. Nothing else takes them.
- **Blizzard's focus cycle is sacred** (2026-11-14): the focus button switches
  between the character and the menus, the shoulders (triggers) between menus,
  the same everywhere, all the time. Nothing of ours replaces or imitates it to
  gain a feature; an addon worth publishing respects Blizzard's controller rules.
  (Turned down: a Companion window pad in combat on the focus button.)
- **No paging through lists** (2026-11-11): never propose a design where a key
  steps through items one by one (cycling offers, conversations). Pick things
  directly, e.g. by the conversation's own trigger chord.
- **One focus, always** (2026-11-10): a window of ours is focused the same way as
  the game's own windows (the controller's native focus cycle), in combat too.
  Never a second "focus this window" press or mode beside it; not acceptable,
  ever. When the game seems to forbid it, research harder before calling
  anything impossible.

- **The on-screen keyboard is only for typing** (2026-11-29): never a fix for a
  form or window (saving, choosing, leaving a box), never required. Players may type
  on their OS keyboard; every form must work fully by pad without ours. (Proposed and
  refused: the keyboard's Done saving the gear set form, an icon page in it.)

- **Name controller breakage technically** (2026-11-29): never "breaks the A and
  B buttons"; say which state turned an addon's (the focus manager, the binding
  stack) and which protected call is refused.
- **A fight is never a reason to stall** (2026-11-28): when a read or step must
  wait out combat, queue it to run when the fight ends and finish the job then.
  Don't answer with "you're in a fight, I can't look yet".
- **Dungeon prerequisites come as an ordered route** (2026-11-27): asked about a
  dungeon's prerequisites (attunements, keys, quest chains), give the order to do
  them in, with each step's requirements and anything that must be done outside
  the dungeon before going in, worked out from the quest data and its chains
  (Polestar.Codex, follow-ups' `pre`/`preAny`), not only the quest text, which
  often does not say. (Maraudon: steps outside it were needed before entering.)

## The player

- Character: Pietra Fayth, a druid (names in Forever are first and last). **L1+L2
  and R1+R2 are their own eight-button casting chords**, as extra bars beneath
  Blizzard's (every bar stays visible: they read cooldowns off them). Blizzard's
  forms flyout is gone for good ("I hate it"); forms are our four-way wheel on
  its own L3 button (2026-11-20, docs/proposals/native-chords.md). A chord
  released with nothing pressed may tab-target: they prefer that.
- Bar layouts: read `player/layout-rules.md` before proposing or
  changing any layout. It holds their rules and the layouts already rejected.

- **Auction house trading is Penny Fayth's only, for now** (2026-11-29): the agent-run
  trading of the fund (10 gold to start; docs/proposals/ah-trading.md) is for that character alone;
  no other character trades unless the player says so.
- **No trade decision while a read is failing** (2026-12-01): when a Look or any read
  errors or times out, stop and say so plainly; fix or retry it before offering a buy or
  post. Never skip part of the plan and carry on as if nothing were wrong.
- **Trades may be timed** (2026-11-29): the agent may ask for a buy or post at a later
  time of day when a pattern favours it, instead of at once. **It calls the player to log
  on Penny when it judges the time about right** (2026-11-30), rather than being at the
  mercy of when they happen to scan: "so we don't waste money".
- **Every tactic within the game's rules is open** (2026-11-30): none is ruled out for
  being hard on other players; the one test is whether it makes the fund gold. The fund
  is for making gold and learning how.
- **Gold is for a high score** (2026-12-02): as much gold as possible, no fixed target. Ideas
  for the player's own play **may involve their alts and detours** on routes they walk anyway.
  **Professions must stay reasonable**: Pietra keeps Leatherworking (and Skinning); a change of
  profession is the player's to choose. (The fund's no-travel rule is the fund's alone.)
- **The player will not travel for the fund** (2026-12-02): "i am not walking places". The fund's
  presses happen where Penny stands, at the auction house and its mailbox; a vendor run, or
  anything that needs walking somewhere, is not something they will do. They **will craft for
  it**: cooking and leatherworking, on their crafting character, from what the fund buys and
  mails there.
- **The fund's gold is the agent's to spend however it wants** (2026-11-30, the player's
  words of the 10 gold it started with): "it is my gift to it, in exchange for its
  diligent effort".

## Their setup

- **Wheel slices** (2026-11-14): they liked equal slices, but a pad profile
  (`C_GamePad.SetConfig`) broke Blizzard's own radial (the forms wheel) and the
  game drops it at a /reload; removed. Even slices must come from our wheel alone.
- Controller: a Switch pad through a switch2connect adapter in DS5 mode
  (`054c:0ce6`); DS5 mode stays ("ds5 ride or die"). Talk button: minus.
- **Minus tap is the universal contextual companion button** (2026-11-14):
  on something under the controller's cursor it opens our menu for that
  thing, else the Companion window. Spend as few bindings as possible; this
  player has extra buttons, most players don't. Minus never opens the controller
  keyboard: it has its own key binding (2026-11-29, replacing 2026-11-23).
- Headset: AirPods Max (8 kHz hands-free link, hisses when audio plays), so
  push-to-talk feedback is rumble and beeps are off.
- GPU: RTX 4090, Whisper large-v3-turbo on CUDA (`CUDAARCHS=89`).
- Speech (2026-11-11): keeps both engines. Whisper is "much higher quality",
  streaming's speed "way too good to give up"; on streaming for now.
- **Polestar fork** (2026-11-14): they keep their own fork (Piefayth/polestar),
  one branch per change off upstream main, and contribute back the ones that
  hold up. Before any Polestar change, read upstream's open issues and pull
  requests on it (and why choices were made): the addon changes daily.
- Installed addons the agent may use: see the request's `== integrations ==`.
- **Farm and price planning uses the Horde auction house only** (2026-11-20):
  Booty Bay is for deliberate arbitrage, never a farm's value.
- **No farms on bleed-immune creatures** (2026-11-30): Pietra fights with bleeds,
  so elementals (Toxic and Blighted Horrors, the Essence of Water farms) and other
  bleed-immune creatures are slow for her: leave them out of a farm ranking, or say
  so beside them. farm.py names each creature's type.
- **Farms are on top of questing, never instead of it** (2026-11-20): they
  quest anyway, so "go quest" is never a farm answer. Quests count only where
  they overlap a farm (the same mobs, or turn-ins on the farm's route).
- **No auction house favorites, ever** (2026-11-20): never mark favorites
  (the star) as a way to find, buy or show anything; banned for all needs.
- **A profession plan is one route** (2026-11-24): the upgrades in skill order, each
  scored against what they wear now, with the cheapest point between them, from
  the skill they have to the cap. Never a list of upgrades alone.
- **Scan reminders are errands, not board notices** (2026-11-25): the board
  goes by too fast; one standing errand per house says when to scan next.
- **Bags layout: never suggest "sections run on with one short row"**
  (2026-11-27, banned for good: "you always suggest this").
  Sections as vertical strips of whole columns were tried too and looked bad
  (2026-11-27). The cause of both: Blizzard's grid navigation; a fix works
  around the grid, not the look.
- **L2 wakes at every new snapshot of their own house while the game runs** (2026-12-02):
  Blizzard's hourly data, through `scan_watch` (src/auctions.rs `wake`), as in-game scans do.
- **Scans come often now: don't be antsy to trade** (2026-12-02, corrects the same day's
  note): think as much as is useful at each scan, but a scan is no longer the moment the
  player stands waiting to buy. Don't call them to Penny just because a scan came in; ask
  only when the trade is clearly worth it now, else wait for a later scan. They switch to
  Penny when they're logged in anyway. A trade that is truly urgent may still call them
  over at once (the player, 12-02).
- **A misprice is bought at once** (2026-12-02): when a Look shows a deal far under its
  price (the 31s recipe usually 2g19s), offer the buy press in that same answer, minutes not
  tens of minutes; record the plan briefly, research afterwards.
- **Crafting time for the fund** (2026-12-02): Pietra will cook for it; 5-10 minutes here and
  there, or one big batch of ~10 min a day, is fine. Count crafting time as a cost; lots of
  it is a problem.
- **Auctions** (2026-11-19): Medium Leather may be auctioned (unmarked keep).
  Never list duplicates of gear: one copy of a piece up at a time.
- **Simple Controller releases** (2026-11-26): its own repository,
  `S:\github\simple-controller` (Piefayth/SimpleController), a copy of the
  suite's folders here; `RELEASING.md` there says how (a tag per addon, the core
  first). Read its tags and releases before saying anything about a release:
  never assume (the agent once proposed a "first release" at 0.2.5).

- **Item tooltips stay lean** (2026-12-02): no "sells better at auction" reason (the prices
  show it), no count of their characters' copies, no drop/source lines (Polestar's
  `lookup.tooltip` off). Don't add such lines back.
