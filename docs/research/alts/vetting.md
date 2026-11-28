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

## Correction, and what their controller code teaches (read by hand, 2026-11-26)
The first pass called every hook a taint risk. Wrong: our measured harm (taint-model.md) was
an addon's own call to a protected purchase going through a hooked C_AuctionHouse function.
Post-hooks on TakeInboxItem/SendMail, which are not protected, are not that case. Only
measuring says; thousands of controller players say they work.

- Alts Forever Gamepad.lua: `fcm:FrameShown`/`FrameHidden` from its own window's OnShow/OnHide
  hooks, out of combat, pcall'd (our ban came from firing the manager's events and ShowUIPanel
  from a secure snippet, not this call: worth measuring). `SmartNavigationCloseHandler` on its
  frame for B. Menus: MenuUtil menus with addon entries taint under the gamepad
  (MenuProxy.OnShow reads them; SetPreferredGamepadInteractTarget blamed later), so it draws
  its own. Frames are prebuilt while windows are closed: the navigator rebuilds an open window
  when a frame is created in it, from the creating addon's code.
- Kerzo gamepad.lua: priority override bindings to proxy buttons while its window is up
  (our pattern); yields the pad when Blizzard has another window focused, read from
  `FrameControlsManager.focusedFrame` and `GamepadSharedUtility.InputBindingManager.bindingSetStack`;
  d-pad repeat; glyphs from `C_GamePad.GetDeviceMappedState().labelStyle`; closes Blizzard
  panels with `securecall(HideUIPanel, f)`.
- ForeverMail Controller.lua: on `SECURE_TRANSFER_CONFIRM_SEND_MAIL` it hands the pad to
  Blizzard's cursor (`SetGamePadCursorControl(true)`, checked with
  `CanAutoSetGamePadCursorControl`) and takes it back on `SECURE_TRANSFER_CANCEL`: the way
  gold mail stays the player's press on a controller.
