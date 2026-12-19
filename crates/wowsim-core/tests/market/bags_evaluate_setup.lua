function CreateFrame() return { SetScript = function() end } end
        local secret = {}
        issecretvalue = function(v) return v == secret end
        WC = {
            Saved = function() end,
            ItemAsk = function(link) asked = link end,
            Has = function(cap) return cap == "gear" and provider end,
            Use = function() return provider end,
        }
        C_Container = {
            GetContainerItemInfo = function() return { itemID=20, hyperlink="ring" } end,
            GetContainerItemEquipmentSetInfo = function() return false end,
            GetContainerItemQuestInfo = function() return {} end,
        }
        levels = { worn11=10, worn12=12 }
        C_Item = {
            GetItemInfoInstant = function() return 20, nil, nil, "INVTYPE_FINGER", nil, 4 end,
            GetDetailedItemLevelInfo = function(link) return levels[link] end,
        }
        GetInventoryItemLink = function(_, slot) return "worn" .. slot end
        hidden = secret
