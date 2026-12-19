WC.Saved = function() end
        WC.Has = function() return true end
        WC.Market.Rule = function() return { margin = 1.25, gain = 200, length = 1 } end
        WC.Market.Worth = function(p, v, q)
            local r = WC.Market.Rule()
            local net = WC.House.Pays(p)
            return net >= r.margin * v and q * (net - v) >= r.gain
        end
        C_Item = {GetItemInfoInstant=function() return 1,nil,nil,"",nil,7 end}
        C_Container.GetContainerItemEquipmentSetInfo=function() return false end
        C_Container.GetContainerItemQuestInfo=function() return {} end
