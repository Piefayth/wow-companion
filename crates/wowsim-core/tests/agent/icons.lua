local asks = 0
C_Item.IsItemDataCachedByID = function() return false end
C_Item.RequestLoadItemDataByID = function() asks = asks + 1 end
C_Item.GetItemIconByID = function() return nil end
for id, icon in pairs({[12335]=134116, [12336]=134095, [12337]=134084}) do
    assert(WC.ItemName(id):find("Gemstone", 1, true))
    assert(HarvestChecklist.Game.ItemIcon(id) == icon)
    local to = "item:" .. id
    local page = WC.PanelBuild.Build({sections={{kind="plan",steps={{to=to}}}}})
    assert(page.items[1].icon == icon and not page.items[1].atlas)
    page = WC.PanelBuild.Build({sections={{kind="list",entries={{to=to}}}}})
    assert(page.items[1].icon == icon)
end
assert(asks == 0)
WowCompanionItems.Get = function() return "Name alone" end
assert(WC.ItemName(12335) == "Name alone" and asks == 0)
assert(not WC.ItemIcon(12335) and not HarvestChecklist.Game.ItemIcon(12335) and asks == 1)
C_Item.GetItemIconByID = function() return 123 end
assert(WC.ItemIcon(12335) == 123)
C_Item.GetItemIconByID = function() return SECRET end
assert(not WC.ItemIcon(12335) and asks == 1)
