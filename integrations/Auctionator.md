# Auctionator

Auction prices from the player's own scans.

Prices from the player's auction house scans, via
`Auctionator.API.v1` (callerID is a string naming you, e.g. 'WowCompanion'):
`GetAuctionPriceByItemID(callerID, itemID)`, `GetVendorPriceByItemID`,
`GetAuctionAgeByItemID` (days since seen). Nil means never scanned: ask them to
open the auction house once. Source: AddOns/Auctionator/Source/API.

Whether Forever's neutral house is the faction house's market is unsettled
(2026-11-19): one pair of Auctionator scans minutes apart matched on 3,297 of
3,387 items, but the player buys things on one that the other lacks, and a
guide says the faction houses are per faction with a 15% cut at the neutral
ones. Settle it with live reads (C_AuctionHouse) of the same items at both
houses before trusting either price book for the other.
