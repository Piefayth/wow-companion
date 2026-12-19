GetInventoryItemLink = function(_, slot)
    if slot == 3 then return "|cff0070dd|Hitem:252534:0:0:0:0:0:0:0:60:0:0:0:0|h[Prowler's Leather Shoulders]|h|r" end
    if slot == 12 then return "|cff1eff00|Hitem:11973:0:0:0:0:0:-18:12345:60:0:0:0:0|h[Hematite Link of the Tiger]|h|r" end
end
GetInventoryItemDurability = function() return nil, nil end
C_Item.GetItemInfo = function(link)
    if type(link) == "string" and link:find("11973", 1, true) then return "Hematite Link of the Tiger", link, 2, 43 end
    if type(link) == "string" and link:find("252534", 1, true) then return "Prowler's Leather Shoulders", link, 3, 47 end
    return "item" .. tostring(link)
end
C_Item.GetItemInfoInstant = function(link)
    return tonumber(tostring(link):match("item:(%d+)") or link)
end
