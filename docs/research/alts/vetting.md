# Forever mail and alt addons, vetted from code (2026-11-26)

Read only, from C:\tmp\vet\ (nothing installed or run).

- **Alts Forever 1.13.0** (KadmaiDev, GitHub, MIT, 76K, daily releases, account Sept 2026).
  Every alt (full "First Last" keys): bags, bank, mail with expiry (returned/deleted), worn,
  gold history, professions; tooltips; login expiry warning; no auctions. API:
  `AltsForever.Count(itemID)`, `DataVersion()`. Against our rules: `hooksecurefunc("SendMail")`,
  calls `FrameControlsManager:FrameShown` directly, writes a field on Blizzard's XP bar,
  SetText on SendMailNameEditBox; addon-whisper sync every 10 min with trusted chars.
- **ForeverMail 1.0.75** (Loyftwa, CurseForge only, no source repo, 60K). Own mailbox,
  type filters, rule sending (keep/max), own pad navigation. Against our rules: hooks
  ReturnInboxItem/DeleteInboxItem and the bag button clicks; MailFrame alpha 0 re-set every
  0.1 s, writes `SendMailFrame.sendMode`; Open All takes strangers' gold.
- **Kerzo Postal Suite 4.4.0** (Kerzo, CurseForge only, 54K, 42k lines). Folders, rules on
  open (confirm banner), Unknown Sender Protection, alt mailboxes, 72 h expiry alert,
  Forever gamepad file (priority override bindings on the pad while open, hides
  SmartNavigation.Pointer). Against our rules: hooks TakeInboxItem/AutoLootMailItem and bag
  clicks, prints to Blizzard's chat frame, replaces a Titan Panel global.
- Bears Mailbox (220 downloads, no pad code), Ultimate Postal (hooks SendMail), BetterPostal
  not found.

None is clean; each hook is the class that taints focus or got purchases refused. A real
answer for any of them is the taint audit before and after installing.
