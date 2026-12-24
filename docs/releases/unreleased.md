# WoW Companion

## Before updating

The mailbox format and the private Compendium archive (format 23) both changed.
Update the companion, addons, and private `Harvest_Archive` (if used) together
while WoW is closed. A running companion cannot switch to this version with
`restart`, and a running WoW client cannot load a recreated startup
`Harvest_Archive` folder on `/reload`.

If you ran a standalone development build that removed chunks after writing
a format 22 checkpoint, back up both saves before updating. Format 23 needs
the original journal or verified copies to rebuild that history. If the old
checkpoint is your only copy, keep that build and its saves together.

1. Wait for all requests to finish and check that every reply appears in chat.
   Exit WoW normally to save your conversations and `Harvest.lua`, then choose
   **Quit** in the companion tray menu or run `wow-companion stop`.
2. Remove `%LOCALAPPDATA%\wow-companion\restart.request` if present. Delete
   `Interface\AddOns\WowCompanion_Mailbox\Mail.lua` in the Forever game folder.
   In `Interface\AddOns\WowCompanion_Link\Signals`, remove `g0-001.wav` through
   `g0-512.wav` if present. Setup recreates missing bells empty. Leftover sounds
   can consume message slots if you log in before the companion starts.
   Keep your game saves. Keep `inbox.json` and `ledger.json` for account-bound mail.
3. If you use a private `Harvest_Archive`, rebuild it while WoW is closed from
   the updated source checkout on the PC holding your journal copies:
   run `wow-companion harvest-archive build` from the checkout root
   and wait for `Built and verified Harvest_Archive`. If verification fails, stop
   before installing. This command leaves your saves and raw journal copies alone.
4. Unzip this release, run its `wow-companion-setup.exe` and choose **Save and install**
   (or run `wow-companion install` from a source checkout). Wait for installation
   to finish. It creates a fresh `Mail.lua` only when the file is missing, and
   preserves `Harvest_Archive` because that folder has no `.wow-companion-owner`.
   If you use **Start with Windows** and changed folders, turn that option off
   and back on in the new Setup. Verify the displayed path uses the new folder.
5. Choose **Start now** or run `wow-companion start`, then launch WoW.

If you are upgrading directly from v0.6.4, the older journals and Link save also
need attention. After step 2, with all replies saved in game, move `inbox.json`
and `ledger.json` from `%LOCALAPPDATA%\wow-companion` to a backup folder. After
step 4, log in with the companion stopped, use `/reload` once to save your
account, then exit WoW normally before step 5.

## Private Harvest archive (format 23)

Format 23 checks each block's address, journal position and contents with Zlib
before the Compendium uses a save or archive. It keeps each creature's sightings
together and records map sizes across client updates. Rebuild the archive
as described in step 3. WoW discovers its startup folder when the game starts.

The Compendium reads the rebuilt archive during addon loading and folds any
newer chunks from your save. A client update no longer needs a rebuild: the
Compendium's checkpoint and the archive stand across client builds.

## Harvest's save stays bounded

Harvest removes a closed journal chunk after the Compendium verifies the
checkpoint that covers it. With Link installed, Harvest also waits for the
companion to confirm its copy in `%LOCALAPPDATA%\wow-companion\harvest`.
Without Link, the checkpoint holds your history. Keep both Harvest and
Harvest_Checklist saves together when backing up or restoring them.

If you already reloaded or launched WoW with the new addons before rebuilding
`Harvest_Archive` (or rebuilt it while WoW was running), the Compendium ignores
older checkpoints and archives, and a running client cannot load the recreated
startup folder. A complete journal can rebuild in game. If earlier chunks were
pruned by an earlier `--prune`, you will see a missing-history warning and only the available
history, while your old checkpoint stays intact. To recover the full history,
exit WoW completely, run `wow-companion harvest-archive build`
from the updated source checkout until `Built and verified Harvest_Archive`
prints, then launch WoW again (a `/reload` will not load it).

## Panels

- Each conversation's panel is one value, numbered where it is kept. A reload, a crash
  or a companion restart shows the same panel, and a page already replaced never comes back.
- Cancelling a reply freezes what that reply sends: its chat, and its panel where it was
  at the press. A panel drafted by anything else (a tool, another conversation, your next
  request) still shows, even an edit to the cancelled reply's own panel.
- A reply's panel now replaces a draft it made earlier in the same reply: a page the reply
  drafted and then restated in its answer shrinks to the answer's first section and grows
  again as the answer streams.
- A panel you close stays closed while its reply keeps writing that page. The next
  reply's page opens.
- A reply page the game cannot show leaves the panel as it was. The problem is recorded.

## Updates

- The tray watcher moves to a new build by itself, as the companion does, so auction
  data, the combat log, player data commits and extensions never stay on an old one.
  A watcher started before this release does not know how: choose **Quit** in its tray
  menu once, then **Start now** in Setup or run `wow-companion start`.

## Crashes

- "The companion stopped unexpectedly" now appears only when the companion before
  this one really stopped without a clean exit, started by the watcher or by hand.
  An error the companion recovered from no longer says it, and the message names
  `crash.log` only when that log holds what stopped it. `crash.log` holds panics only;
  the watcher's own notes are in `failures.log`.
- A failure in the part that sends messages to the game now stops the companion
  (the watcher starts it again, and it resumes what was queued) instead of leaving it
  running with nothing reaching the game.
