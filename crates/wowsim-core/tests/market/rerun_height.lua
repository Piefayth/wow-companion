Enum.SuperTrackingMapPinType = {TaxiNode=1}
Enum.SuperTrackingType = {Quest=1,UserWaypoint=2,Content=3,Vignette=4,MapPin=5}
function debugprofilestop() return 0 end
function IsFalling() return false end
FAILED = false
local function none() end
C_SuperTrack = {
    GetHighestPrioritySuperTrackingType=function() if PIN then return 5 end end,
    GetSuperTrackedQuestID=none, IsSuperTrackingUserWaypoint=none, GetSuperTrackedContent=none,
    GetSuperTrackedVignette=none, GetSuperTrackedMapPin=function() if PIN then return 1,PIN end end,
    SetSuperTrackedMapPin=function(_,id) assert(not COMBAT) PIN=id end,
    ClearSuperTrackedMapPin=function() assert(not COMBAT and not FAILED) PIN=nil end,
}
C_Navigation={GetDistance=function() return PIN == 1 and 20 or 10 end}
function UnitPosition() return 0,0,0,1 end
Harvest.Anchors={[1]={1,0,0,0, 2,0,0,10}}
function TICK()
    for i=1,6 do
        NOW=NOW+.01
        local frame=Harvest.Frame("Height")
        if frame:IsShown() then frame:GetScript("OnUpdate")() end
    end
end
