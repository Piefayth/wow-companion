# Alts, bank, mail and selling across characters: research (2026-11-26)

The player started using a bank alt and asked for deep research before asking for
features. Five passes, each its own file:

- `client-api.md`: what this client allows (bank tabs, account bank server-gated, mail calls and tiers).
- `forever.md`: Forever's rules (instant own mail, 30+30 days, no warband bank yet) and its addons.
- `trackers.md`: Altoholic/DataStore, BagSync, BagBrother, Syndicator, Alts Forever, read from code.
- `mail.md`: Postal, TSM Mailing, Journalator, BulkMail, Blizzard's Open All, read from code.
- `workflows.md`: how gold-makers run alts, and the features asked for most.

## What is true
- No API sees another character. Everything about an alt is what that character saw
  and saved, as of then: bank only after a visit, mail only after opening the box, AH
  sales only when their mail is taken. A good tracker counts down what it knows
  (expiry as absolute time) and predicts what it can (mail sent to its own alts,
  expired/cancelled/bought auctions as incoming mail).
- **AH and NPC mail is deleted at 30 days with its gold and items**; player mail returns.
  The costliest loss players report.
- Own-account mail is instant on Forever; no warband bank yet (the client has it, server-gated).
- Mail taking and item sending need no press; gold and COD go through Blizzard's
  confirmation (protected or secure transfer): the player's press. To measure.
- Taking gold from strangers' mail is a risk on Forever (Economy Hold griefing).
- Our rule holds: no hooks on the game's API; the events carry everything (MAIL_SEND_INFO_UPDATE
  and GetSendMailItem before a send, MAIL_SEND_SUCCESS, CLOSE_INBOX_ITEM, MAIL_FAILED).

## What we already have that this joins
Errands are account-wide, keyed per character; Market scans are account-wide; the Bags'
verdicts (auction, vendor, keep) and AuctionPost; MailTake; the agent reads the export.
Missing: any record of a character's bank, mail, auctions or gold for another to see.

## The design I would build
1. **One ledger of every character** (account-wide, keyed by full name): bags, bank
   (at each visit), mail (at each open: items, gold, sender, absolute expiry, returned or
   deleted, pending sales), owned auctions, gold. Mail sent to an own character is
   credited to its mailbox at MAIL_SEND_SUCCESS. Exported for the agents ("which alt has
   it", profession plans counting every alt's mats), item tooltips' counts.
2. **Expiry becomes errands**: a character's mail that will be deleted is a dated errand
   ("log Bank Alt, take the AH mail by Dec 3"), the profile's rule for reminders.
3. **The mailbox on the controller**: one press takes by kind (sold, expired, bought,
   own alts, other), keeps free slots, never takes gold or COD from a stranger. Each
   sold invoice is a **real sale into the Market's evidence** (today it only estimates
   what sold from scans), the buyer's purchase likewise.
4. **Sending by rule**: a section of the bags' verdicts (Auction, mats for a craft) to a
   named character, keeping N; "everything for the poster" as one press per mail.
5. **Per-character to-do at login**: the plan's steps already go per character; a step
   can name the character that must do it.
6. The account bank, if Forever turns it on: one more location in the ledger.

Before building: vet ForeverMail (controller support claimed), Alts Forever (MIT, the
closest to 1 and 2) and Kerzo Postal Suite; the player prefers an addon's feature to ours.
To measure in game: C_Bank.CanViewBank(2), C_PlayerInfo.IsAccountBankEnabled(),
SetSendMailMoney from our code, inbox shown 50 or 100, AH proceeds delay now.
