# How players run alts for gold, and what they ask for (web research, 2026-11-26)

Reddit refused every fetch; demand judged from download counts, forum likes and
features authors keep rebuilding. Conflict: this pass found TSM's CurseForge page
listing a Forever flavour; forever.md's kami-labs list says no Forever build.

## TSM, the reference design
- Groups of items, operations on groups; every operation can ignore characters or
  faction-realms: that is how "which alt does what" is said (no roles).
- Auctioning: duration, post cap, keep in bags, "don't post after N expires",
  min/max/normal price, undercut, rules when the competition is under min / over max,
  cancel undercut, cancel to repost higher. Blizzard throttles cancels (~60 s each after ~50).
- Crafting: min restock, max restock, min profit; restock counts inventory on every
  character (guild banks optional); the **Task List** gathers the queue's materials
  across characters: "log on X, take from bank, mail mats to the crafter, buy at AH".
- Warehousing: bank <-> bags by group, with quantities to move/keep.
- Mailing: groups to a target Name-Realm, restock the target to a max, per-run cap.
  Reported: resend to alts often misses items.
- Ledger: inventory by location over all characters (mail, AH, guild bank) with value;
  revenue, expenses (postage, repairs), failed auctions. **Sales are recorded only
  when the AH mail is collected**; another mail UI can lose them.
- Dashboard: gold over time for chosen characters (sampled only while each is online).

## Other tools
- Journalator (AH, vendor, mail history, monthly summary, CSV).
- Gold over time: Accountant Classic, All the Gold, Advanced Gold Tracker.
- Which alt has what: Altoholic, BagSync, Syndicator (API Baganator uses).
- Mail expiry trackers rebuilt again and again (Mail Expiry Tracker, Chainmail,
  Legacy Mail Ledger, Alts Forever's login warning).
- **FlipQueue** (retail): each item routed to the best character; at login that
  character's tasks (take, post, collect, buy, check mail, deposit), kept by events.
- **Alts Forever** (74.9k, Forever): every character's level, gold, professions, mail
  expiry, lockouts; tooltip counts (bags, bank, mail, worn); alts viewed as last seen;
  search owned or craftable; at the mailbox, which characters can use the mats.
- Classic guild bank-alt catalogues with requests (GBankClassic-Revived, TOGBankClassic).

## Classic facts that hold for Forever
- Own-account mail instant; AH gold 1 hour. **AH, quest and NPC mail is deleted at 30
  days with its contents** (player mail returns). Mailbox shows 50/100, more hidden.
- Neutral AH the only cross-faction route. Gold cap per character.

## Pain points, repeated
Mail lost to expiry after time away; mail opens only on the alt it was sent to;
hours a week shuffling gold and mats; no cross-faction mail; reposting is tedious;
bank-alt bag space; walking AH <-> bank; postage and deposits eating cheap items.

## What no addon can do
Data is as of each character's last login with each window opened (bank, mailbox,
professions). Posting/buying/cancelling are clicks. Saves are per account.
Workarounds: "as last seen" counts, login warnings, a per-character task list at login.

## Ranked by evidence
1. Which alt has item X (tooltip counts, search). 2. Bulk open mail, quick send to
alts. 3. Post/cancel by price rules. 4. Mail expiry warnings per character (highest
stakes). 5. Sales and profit history. 6. Gold across characters over time.
7. Crafting queue that knows mats on every alt and makes a gathering list.
8. Stock levels: bank to bags, restock an alt by mail. 9. Per-alt to-do at login.
10. Expired/cancelled tracking, stop after N expires. 11. Bank-alt catalogues.
12. Sale rate / volume for keep vs sell. 13. Cross-account sync.
