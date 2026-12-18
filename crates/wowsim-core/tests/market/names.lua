want("the item table names Light Leather's one id", table.concat(WowCompanionItems.Named('Light Leather'), ','), "2318")
want("a name no item has: none", #WowCompanionItems.Named('No Such Thing Here'), 0)
want("a name's part is no name", #WowCompanionItems.Named('Light Leat'), 0)
