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
Patched (2026-11-23, a trial): the 15 minutes between full (replicate) scans
are kept per house, `TimeOfLastReplicateScan[<faction or Neutral>]` in
`AUCTIONATOR_SAVEDVARS`, not one time for every house and character
(Source_ModernAH/FullScan/Mixins/Frame.lua). Whether the server agrees shows
in the Market save: a second house's scan within 15 minutes with its full count
of listings. If it comes back empty, the server holds one limit and the patch
goes.
