local function verdict() return WC.BagsEval.Of(0, 1) end
        assert(verdict() == "keep" and asked == "ring")
        levels.ring, levels.worn12 = 9, nil
        assert(verdict() == "keep" and asked == "worn12")
        levels.worn12 = hidden
        assert(verdict() == "keep")
        levels.worn12 = 12
        assert(verdict() == "sell")
        provider = { upgrade = function() end }
        assert(verdict() == "keep")
        provider.upgrade = function() return false end
        assert(verdict() == "sell")
        levels.ring = nil
        assert(verdict() == "keep")
        levels.ring, provider = 11, nil
        assert(verdict() == "equip")
        GetInventoryItemLink = function() error("restricted") end
        assert(verdict() == "keep")
