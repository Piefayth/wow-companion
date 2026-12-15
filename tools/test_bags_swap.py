"""Identity, cursor and combat at the actual asynchronous bag pickup."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
import luagame


def main():
    lua = luagame.runtime()
    lua.execute("""
        WC={Module=function() return {} end, Saved=function() end, Say=function(s) said=s end,
            Press=function(_,fn,...) fn(...) end}
        function CreateFrame(kind)
          assert(kind=="Frame")
          return {SetScript=function(_,k,f) tick=f end}
        end
        CONTAINER_SLOTS="%d Slot %s"
        C_TooltipInfo={GetBagItem=function() return {lines={{leftText="Bag"}}} end}
        GetTime=function() return 0 end
        InCombatLockdown=function() return combat end
        GetCursorInfo=function() return cursor end
        GetInventoryItemID=function() end
        ItemLocation={CreateFromBagAndSlot=function() return {IsValid=function() return true end} end,
            CreateFromEquipmentSlot=function() return {IsValid=function() return false end} end}
        C_Item={GetItemInfoInstant=function() return 10,nil,nil,"INVTYPE_BAG",nil,1 end,
            GetItemGUID=function() return guid end}
        C_Container={GetContainerNumSlots=function(b) return b==0 and 1 or 0 end,
            GetContainerItemInfo=function() return {itemID=10,itemName="Bag",hyperlink="item:10"} end,
            ContainerIDToInventoryID=function(b) return 20+b end,
            PickupContainerItem=function() pickups=pickups+1 end}
        ClearCursor=function() cleared=true end
        pickups=0
    """)
    bags = Path(__file__).resolve().parents[1] / "addon/WowCompanion_Bags"
    for name in ("BagsEvaluate.lua", "BagSwap.lua"):
        lua.execute((bags / name).read_text(encoding="utf-8"))
    lua.execute("""
        for _, change in ipairs({function() cursor="item" end, function() guid="other" end,
                function() combat=true end}) do
            cursor, guid, combat = nil, "original", false
            WCSwapBag(10, 1)
            assert(tick,said)
            change()
            tick(nil,1)
            assert(not tick and not cleared and pickups==0 and said:find("bags or cursor changed"),said)
        end
    """)
    print("bag swap refused cursor, same-ID replacement and combat")


if __name__ == "__main__":
    main()
