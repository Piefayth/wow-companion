local c, id = HarvestChecklist, 12336
local original = C_Item.GetItemIconByID
C_Item.GetItemIconByID = function() end
assert(c.BookFormat.itemName(id))
assert(c.BookPlaces.itemRow(id).icon == c.BookFormat.NO_ICON)
assert(c.BookFormat.askedItems[id], "the icon alone must subscribe the row to item arrival")
C_Item.GetItemIconByID = original
c.BookStore.dirty("item", id)
assert(not c.BookFormat.askedItems[id])
assert(c.BookPlaces.itemRow(id).icon == original(id))
