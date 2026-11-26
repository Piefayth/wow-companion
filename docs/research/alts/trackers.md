# Alt inventory trackers, read from their source (2026-11-26)

Shallow clones read in C:\tmp\wowinv\. [inference] marks what was not read in code.

## Who has a Forever build
- Altoholic_Forever 1.60.005 (Thaoky, Interface 16001, 14 Oct) on DataStore.
- BagSync (Xruptor, 16001; #479 keyed characters by UnitName, first names collided on Forever).
- BagBrother (Bagnon's cache, 16001).
- Syndicator/Baganator (plusmouse's GitHub gone; mirrors from 2024 read).
- **Alts Forever** (KadmaiDev/AltsForever, MIT, v1.13.0 26 Nov, ~75k): Forever-native.
- Expiry only: TOGTools, ChainMail, Mail Expiry Tracker, plusmouse's ExpiryTracker.
- AdiBags: no alt data. ArkInventory: source CurseForge-only. TSM: not public.

## When they record
- Bags: BAG_UPDATE (DataStore pauses it during AUCTION_MULTISELL).
- Bank: only while open (BANKFRAME_OPENED / PLAYER_INTERACTION_MANAGER_FRAME_SHOW with
  Banker or AccountBanker; PLAYERBANKSLOTS_CHANGED, BANK_TABS_CHANGED,
  PLAYER_ACCOUNT_BANK_TAB_SLOTS_CHANGED). BagBrother saves at bank close.
  Trap: BAG_UPDATE for bank tabs while closed (portals) returns nil: never wipe on nil.
- Mail: MAIL_SHOW, MAIL_INBOX_UPDATE; rescan on BAG_UPDATE while open (taking an
  attachment can't be seen otherwise). GetInboxText marks a mail read: avoid.
- Auctions: OWNED_AUCTIONS_UPDATED, AUCTION_HOUSE_AUCTION_CREATED; Syndicator queries
  owned auctions after AUCTION_HOUSE_THROTTLED_SYSTEM_READY; expiry/cancel moves the
  item to predicted mail; purchases added to the buyer's mail.
- Gold PLAYER_MONEY; equipment PLAYER_EQUIPMENT_CHANGED.

## Tricks
1. Mail sent to your own alt is credited to the alt's mailbox at once. They all do it
   with hooksecurefunc on SendMail (and ReturnInboxItem), confirmed on MAIL_SEND_SUCCESS,
   dropped on MAIL_FAILED. **We may not hook the game's API** (CLAUDE.md): capture what
   is attached from MAIL_SEND_INFO_UPDATE / GetSendMailItem before the send, credit on
   MAIL_SEND_SUCCESS.
2. AH outcomes as predicted mail (expired, cancelled, bought; TSM's PendingMail).
3. TSM SaleHint: a sale invoice names only the item; keep name+stack+price -> exact item
   for 33 days.
4. Expiry as absolute time: daysLeft + time seen, counted down offline; split "returned"
   from "deleted" (Alts Forever: deleted when wasReturned or not canReply; AH and NPC
   mail can't be replied to).
5. DataStore whispers mail to a guildmate's alt to their DataStore (guild comm).

## What none can know
Bank, guild bank only after a visit; mail only after opening the mailbox, auctions after
visiting the AH. Mail from others and AH sales unknown till the next visit. Every addon
loops GetInboxNumItems' first return, so mail past the visible 50/100 is never recorded
[inference]. Gold sent to alts not credited [inference].

## Pain points (issue trackers)
FPS drops at login rebuilding item caches (BagSync #444), at collecting mail (#97,
ArkInventory #690); counts lost or wrong (Altoholic #69 portals, #91; BagSync #416,
#481 on Forever); data wiped on version changes (ArkInventory); 12.0 secret values in
tooltips in combat (Altoholic #104). Requests: an account "Warband" pseudo-character,
highlight the current character, cross-realm/BNet.

## For this player
Syndicator (Baganator's backend) hooksecurefunc's C_AuctionHouse.PostItem/PostCommodity/
PlaceBid/ConfirmCommoditiesPurchase (2024 mirror): the hook class we found refusing
purchases. Not installed here now (integrations); never recommend it without checking.
