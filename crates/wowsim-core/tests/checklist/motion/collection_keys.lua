SC.AddExtras({first=25,keys=function() return {[3]="PADPADDLE4"} end,bar=CreateFrame(),
    copy=function() return {bar=CreateFrame(),buttons={}} end})
idle()
journal()
owned=false; idle(); owned=true
wrapped=true; idle(); wrapped=false
typing=true; idle(); typing=false
held="PADLTRIGGER"; idle(); held=nil
suspended=true; idle(); suspended=false
locked=true; idle(); locked=false
GamepadMode.FrameControlsManager.isUIFocused=false; idle()
GamepadMode.FrameControlsManager.isUIFocused=true
cursor=8; idle(); assert(cursor==8); cursor=nil
placed="Mount macro"
square(); preview("Pony",77); press("PAD2"); assert(placed=="Mount macro")
focus=row.DragButton
square(); display=42; press("PADPADDLE4"); assert(refusal and placed=="Mount macro" and not cursor)
display=22; square(); press("PADPADDLE4"); assert(placed==22 and not cursor)
update(); assert(bound); fight(); assert(not bound)
square(); fight(); assert(placed==22 and not cursor)
PetJournal={ScrollBox=CreateFrame()}
local pet=CreateFrame(nil,nil,PetJournal.ScrollBox)
pet.dragButton=CreateFrame(nil,nil,pet)
pet.owned,pet.petID=true,"id"
C_PetJournal={PetIsRevoked=function() return revoked end,PetNeedsFanfare=function() return false end,
    GetPetInfoByPetID=function() return 3,"Milo",nil,nil,nil,nil,nil,"Cat",78 end,
    PickupPet=function(id) cursor=id end}
focus=pet.dragButton
revoked=true; idle(); revoked=false
square(); preview("Milo",78); press("PADPADDLE4"); assert(placed=="id" and not cursor)
ToyBox={iconsFrame=CreateFrame(),fanfareToys={}}
focus=CreateFrame(nil,nil,ToyBox.iconsFrame); focus.itemID=50
function PlayerHasToy(id) return id==50 and owned end
C_ToyBox={GetToyInfo=function(id) return id,"Ball",79 end,PickupToyBoxItem=function(id) cursor=id end}
owned=false; idle(); owned=true
square(); preview("Ball",79); press("PADPADDLE4"); assert(placed==50 and not cursor)
update(); assert(bound); CollectionsJournal:Hide(); idle()
-- Square on Blizzard's editor must still hand a normal macro to the same slot.
InputFunctionBindingButton_PAD2=CreateFrame()
GamepadActionBarEditFrame=CreateFrame()
GamepadActionBarEditFrame.activeMode="BIND_ACTION"
GamepadActionBarEditFrame.pickupFunc=function(index) assert(index==13); cursor="macro" end
GamepadActionBarEditFrame.pickupParams={13}
function GetMacroInfo(i) assert(i==13); return "Ride",80 end
update(); assert(bound=="CLICK InputFunctionBindingButton_PAD2:LeftButton")
held="PAD3"; GamepadActionBarEditFrame:Hide(); update(); held=nil
preview("Ride",80); press("PADPADDLE4"); assert(placed=="macro" and not cursor)
