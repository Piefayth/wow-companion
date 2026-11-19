# Auctionator

Auction prices from the player's own scans.

Prices from the player's auction house scans, via
`Auctionator.API.v1` (callerID is a string naming you, e.g. 'WowCompanion'):
`GetAuctionPriceByItemID(callerID, itemID)`, `GetVendorPriceByItemID`,
`GetAuctionAgeByItemID` (days since seen). Nil means never scanned: ask them to
open the auction house once. Source: AddOns/Auctionator/Source/API.

Patched for Forever (addons.json lists the patches): each auction house has its
own prices, a book per faction (the character's) and one neutral book every
faction shares. `Auctionator.Databases.faction` and `.neutral` (each with
`:GetPrice(dbKey)`, dbKey the item ID as a string), `Auctionator.State.House`
the one open ("faction" away from any); the API reads the house open. An
Auctionator update drops the patch.
