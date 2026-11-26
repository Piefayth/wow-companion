# Mail addons and the mailbox's rules, read from source (2026-11-26)

Read: Postal (Midnight fork r664), TSM 4.14.54 (mirror), Journalator, BulkMail2,
Blizzard's MailFrame.lua for this build. Clones in /tmp/mailr/.

## Rules
- 12 attachments sent, 16 slots received (taken ones leave gaps), COD max 10,000 g,
  body 500 chars. Inbox shows the first 100 (Forever guides say 50: measure), the rest
  stay on the server. Refresh: `C_Mail.CanCheckInbox()` says the wait; no constant needed.
- Same-account mail instant; another account's with items/gold 1 h; AH sale gold 1 h as
  a "Sale Pending" mail (GetInboxInvoiceInfo `seller_temp_invoice`, money 0 in the header).
- Expiry 30 days; AH and system mail is deleted with its contents.
  `InboxItemCanDelete(i)` says delete vs return (Postal's DoNotWant).
- TakeInboxItem is a request; fails on full bags, unique limit, or a pending command
  (ERR_MAIL_DATABASE_ERROR comes from overlapping requests: wait on IsCommandPending).
- Take/AutoLoot need no click (Blizzard and Postal run them from OnUpdate). SendMail
  needs no click from addon code (TSM, BulkMail send from timers), one at a time until
  MAIL_SEND_SUCCESS/MAIL_FAILED. **SetSendMailMoney/COD: our tsv says protected, TSM calls
  it from a thread: measure.** Gold to or from a stranger raises Blizzard's secure transfer
  dialog, accepted only by the player.
- Blizzard's own Open All in this build: SetOpeningAll(true), >= 0.15 s apart, waits on
  IsCommandPending, skips GM and COD, skips an item after MAIL_FAILED(itemID), restarts when
  GetInboxNumItems changes, stops on no free slot.

## Postal (read)
OpenAll walks backwards (indexes don't shift), moves on only when the inbox's summed
items+gold change; keep N free slots; ERR_INV_FULL -> only what fits existing stacks;
types from AUCTION_*_MAIL_SUBJECT; refreshes for mail past the shown ones. Select
(checkboxes, return only what InboxItemCanDelete says returns). BlackBook (alts, friends,
recent). QuickAttach (attach by trade-goods class). DoNotWant (return/delete icon).
Forward. Rake (gold taken this visit). TradeBlock.

## TSM Mailing (read)
Mail types from GetInboxInvoiceInfo (seller, seller_temp_invoice, buyer), then header
(GM, COD), crafting orders, subject patterns (cancelled, expired, outbid). Open by
filter (sold, bought, cancelled, expired, other), keep free slots, Ctrl skips gold.
Send groups: target, keep, max, restock counting the target's bags+bank; splits stacks;
auto-resend loop; "mail disenchantables"; "send excess gold to banker". Accounting
replaces the take/send globals (we never do); sale time = time() + (daysLeft - 30) days.

## Others
Journalator logs on CLOSE_INBOX_ITEM from cached headers/invoices (misses TSM's opens;
Forever #131: only sent mail tracked). BulkMail2: autosend rules by item, type, class;
pokes Blizzard's frame (against our taint rules). Newer for Forever: Bears Mailbox,
Letterbox (Ultimate Postal), **Kerzo Postal Suite** (rules, folders, Unknown Sender
Protection), BetterPostal, ForeverMail (forever.md).

## Pain points
Open All slow and erroring; the 50/100 cap stalls it; accounting addons miss each
other's opens; rules not across factions; strangers' and COD mail must never be
taken automatically.

## Workflows
Poster lists, its expireds come back to it; crafter mails output to the poster;
gatherers mail by type to the crafter/disenchanter; excess gold to one banker;
the bank alt restocks the poster to a target.
