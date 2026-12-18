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
