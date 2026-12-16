# WoW Companion

## Before updating

The mailbox format changed. Update the companion and addons together. A running
companion cannot switch to this version with `restart`.

1. Wait for all requests to finish and check that every reply appears in chat.
   Exit WoW normally to save your conversations, then choose **Quit** in the
   companion tray menu or run `wow-companion stop`.
2. Remove `%LOCALAPPDATA%\wow-companion\restart.request` if present. Delete
   `Interface\AddOns\WowCompanion_Mailbox\Mail.lua` in the Forever game folder.
   In `Interface\AddOns\WowCompanion_Link\Signals`, remove `g0-001.wav` through
   `g0-512.wav` if present. Setup recreates missing bells empty. Leftover sounds
   can consume message slots if you log in before the companion starts.
   Keep your game saves. Keep `inbox.json` and `ledger.json` for account-bound mail.
3. Unzip this release, run its `wow-companion-setup.exe` and choose **Save and install**.
   Wait for installation to finish. It creates a fresh `Mail.lua` only when the file is missing.
   If you use **Start with Windows** and changed folders, turn that option off
   and back on in the new Setup. Verify the displayed path uses the new folder.
4. Choose **Start now** or run `wow-companion start`, then launch WoW.

If you are upgrading directly from v0.6.4, the older journals and Link save also
need attention. After step 2, with all replies saved in game, move `inbox.json`
and `ledger.json` from `%LOCALAPPDATA%\wow-companion` to a backup folder. After
step 3, log in with the companion stopped, use `/reload` once to save your
account, then exit WoW normally before step 4.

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
