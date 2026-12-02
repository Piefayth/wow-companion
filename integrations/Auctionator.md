# Auctionator

Auction prices from the player's own scans.

Prices from the player's auction house scans, via
`Auctionator.API.v1` (callerID is a string naming you, e.g. 'WowCompanion'):
`GetAuctionPriceByItemID(callerID, itemID)`, `GetAuctionAgeByItemID` (days
since seen). `GetVendorPriceByItemID` is what a merchant **charges** (cached at
merchants), not what one pays: that is `C_Item.GetItemInfo`'s sell price. Nil means never scanned: ask them to
open the auction house once. Source: AddOns/Auctionator/Source/API.

Forever's auction houses are separate markets (each faction's, and the neutral
houses, which take a 15% cut). Auctionator keeps one price book per realm and
faction (`<realm> <Faction>` in its saved variables): a scan at a neutral house
is filed in the faction's book, so its prices mix the two markets.
The 15 minutes between full (replicate) scans are the server's, across the
account: tried 2026-11-23 with a per-house timer, a different character's scan
at another house within 15 minutes got no list and no error, and the scan sat
at 10% until the house was closed. Auctionator's one timer is right.
