# This client's bank, mail and cross-character API (1.60.1, read 2026-11-26)

Read from docs/api-1.60.1-signatures.txt, docs/api-surface.tsv and Blizzard's UI
for this build. Nothing here measured in game yet.

## Mail
- Every old global mail call exists. Tier: read or change; **SetSendMailMoney and
  SetSendMailCOD are protected** (a mail with gold goes through Blizzard's secure
  transfer confirmation, C_SecureTransfer.SendMail, UseSecureEnvironment). So: our
  code can attach items and send them; gold or COD mail is the player's own press in
  Blizzard's frame.
- C_Mail: CanCheckInbox (bool, seconds until allowed), HasInboxMoney, IsCommandPending,
  SetOpeningAll, GetCraftingOrderMailInfo.
- Events: MAIL_SHOW, MAIL_CLOSED, MAIL_INBOX_UPDATE, MAIL_SEND_INFO_UPDATE,
  MAIL_SEND_SUCCESS, MAIL_SUCCESS(itemID?), MAIL_FAILED(itemID?), MAIL_LOCK_SEND_ITEMS,
  MAIL_UNLOCK_SEND_ITEMS, MAIL_OPEN_ALL_CANCELED, CLOSE_INBOX_ITEM, UPDATE_PENDING_MAIL.
- MailFrame.lua constants: ATTACHMENTS_MAX_SEND=12, ATTACHMENTS_MAX_RECEIVE=16,
  MAX_COD_AMOUNT=10000 (gold), inbox MAX_INBOX_SIZE=100.
- Blizzard's Open All: SetOpeningAll(true), then TakeInboxMoney / TakeInboxItem one at
  a time, waiting on MAIL_INBOX_UPDATE / MAIL_FAILED, skipping COD and GM mail, never
  while C_Mail.IsCommandPending().
- Send tab hidden on trial accounts.

## Bank
- Forever has its own bank frame (Blizzard_UIPanels_Game Camelot/BankFrame.lua) with
  two tabs: Character (BankType 0) and **Account (BankType 2)**, each shown only when
  C_Bank.CanViewBank(type). Gated by the server, not the game type: **whether the
  account (warband) bank is live in Forever is unmeasured**. C_PlayerInfo.IsAccountBankEnabled exists.
- Bank storage is purchased tabs that hold bags (Enum.BagIndex CharacterBankTab_1..9 =
  6..14, AccountBankTab_1..9 = 15..23). No reagent bank.
- Moving: C_Container.UseContainerItem(bag, slot, unit, bankType) (Blizzard deposits to
  the account bank this way), PickupContainerItem, C_Bank.AutoDepositItemsIntoBank,
  C_Container.SortBank(type). Gold: C_Bank.DepositMoney / WithdrawMoney (account bank).
- C_Item.GetItemCount(item, includeBank, includeUses, includeReagentBank, includeAccountBank).

## Guild bank
- UI ships (Blizzard_GuildBankUI), all the usual calls, server gate
  C_GuildBank.IsGuildBankEnabled().

## Cross-character
- No API lists the account's characters or their bags. Only currencies:
  C_CurrencyInfo.FetchCurrencyDataFromAccountCharacters. Everything else about an alt
  is known only by saving what each character saw, account-wide.

## What we have now
- MailTake.lua (take an errand's items out of the mail). No sending, no inbox record.
- Export: the current character's bags only; no bank, mail or other characters.
- Account-wide saves already: Errands (keyed Name-Realm), Market scans, Bags marks, Loot.

## To settle in game (one lua read at a banker)
C_Bank.CanViewBank(2), C_PlayerInfo.IsAccountBankEnabled(),
C_GuildBank.IsGuildBankEnabled(), C_Bank.FetchNumPurchasedBankTabs(0) and (2).
