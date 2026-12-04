-- The price capability (see Engine.lua, Capabilities), copper per item:
-- auction(link) that exact version's price (random-suffix gear differs by far),
-- auction(itemID) the lowest of any version; kind(link) names the version (both
-- from the house's reads: WowCompanion_Market's Price.lua); vendor(item) what a
-- vendor pays, 0 for an item no vendor buys.

-- Built in: the game knows what a vendor pays (C_Item.GetItemInfo's sell price,
-- 0 when it has none; nil until the item is cached, then the caller asks again).
WC.Provide("price", "builtin", {
	vendor = function(id)
		return (select(11, C_Item.GetItemInfo(id)))
	end,
}, { rank = 0 })
