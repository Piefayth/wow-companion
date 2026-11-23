# Auctionator

Auction prices from the player's own scans.

Prices from the player's auction house scans, via
`Auctionator.API.v1` (callerID is a string naming you, e.g. 'WowCompanion'):
`GetAuctionPriceByItemID(callerID, itemID)`, `GetAuctionAgeByItemID` (days
since seen). `GetVendorPriceByItemID` is what a merchant **charges** (cached at
merchants), not what one pays: that is `C_Item.GetItemInfo`'s sell price. Nil means never scanned: ask them to
open the auction house once. Source: AddOns/Auctionator/Source/API.

Forever's auction houses are separate markets (the player buys things at one
the other lacks; the neutral houses take a 15% cut). Patched (2026-11-19): a
price book per house, `PvE Horde` and `PvE Neutral` in the saved variables,
picked by the auctioneer's faction as the house opens; `Auctionator.Database`
and every API read are the house the player stands at, else the faction's.
Unproven until a neutral scan leaves the faction book's day unchanged.
The 15 minutes between full (replicate) scans are the server's, across the
account: tried 2026-11-23 with a per-house timer, a different character's scan
at another house within 15 minutes got no list and no error, and the scan sat
at 10% until the house was closed. Auctionator's one timer is right; it stays.
