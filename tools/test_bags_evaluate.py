"""Disposal requires a complete equipment comparison, including every possible slot."""
from pathlib import Path

import luagame


def main():
    lua = luagame.runtime()
    lua.execute("""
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
    """)
    lua.execute((Path(__file__).resolve().parents[1] / "addon/WowCompanion_Bags/BagsEvaluate.lua")
                .read_text(encoding="utf-8"))
    lua.execute("""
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
    """)


if __name__ == "__main__":
    main()
