-- Solo player and host APIs. Inventory and services live in inventory.lua.
local function empty() end
local function no() return false end
local function zero() return 0 end
LUA_ERRORS={}
function geterrorhandler() return function(e) table.insert(LUA_ERRORS,tostring(e)) end end
function debugstack(co) if type(co)=="thread" then return debug.traceback(co) end return debug.traceback() end
GetTimePreciseSec=GetTime
function time() return 1797336000+math.floor(GetTime()) end
GetServerTime=time
function GetGameTime() return 12,0 end
function GetLocale() return "enUS" end
local clientVersion,clientBuild="1.60.1","0"
function SetBuildInfo(v,b) clientVersion,clientBuild=v,b end
function GetBuildInfo() return clientVersion,clientBuild,"",16001 end
function GetScreenWidth() return UIParent:GetWidth() end
function GetScreenHeight() return UIParent:GetHeight() end

function GetFramerate() return 60 end
function wipe(t) for k in pairs(t) do t[k]=nil end return t end
table.wipe=wipe
tinsert,tremove,sort=table.insert,table.remove,table.sort
format,strmatch,gmatch,strfind,strsub,strlen,strlower,strupper,gsub=string.format,string.match,string.gmatch,string.find,string.sub,string.len,string.lower,string.upper,string.gsub
floor,ceil,abs,min,max,mod,random=math.floor,math.ceil,math.abs,math.min,math.max,math.fmod,math.random
function strtrim(s) return (s:gsub("^%s+",""):gsub("%s+$","")) end
function strsplittable(d,s,n)
    if d=="" then return {s} end
    local result,start={},1
    local pattern="["..d:gsub("(%W)","%%%1").."]"
    while not n or #result+1<n do
        local i=s:find(pattern,start)
        if not i then break end
        result[#result+1]=s:sub(start,i-1)
        start=i+1
    end
    result[#result+1]=s:sub(start)
    return result
end
function strsplit(...) return unpack(strsplittable(...)) end
function strjoin(d,...) local out={} for i=1,select("#",...) do out[i]=tostring(select(i,...)) end return table.concat(out,d) end
function strconcat(...) return strjoin("",...) end
string.trim,string.split,string.splittable,string.join=strtrim,strsplit,strsplittable,strjoin
function Mixin(t,...)
    for i=1,select("#",...) do for k,v in pairs(select(i,...)) do t[k]=v end end
    return t
end
function CreateFromMixins(...) return Mixin({},...) end
function CreateAndInitFromMixin(mixin,...)
    local obj=CreateFromMixins(mixin)
    obj:Init(...)
    return obj
end
function CopyTable(settings,shallow)
    local copy={}
    for k,v in pairs(settings) do
        if type(v)=="table" and not shallow then copy[k]=CopyTable(v)
        else copy[k]=v end
    end
    return copy
end
function tIndexOf(tbl,item)
    for i,v in ipairs(tbl) do if item==v then return i end end
end
function tContains(tbl,item)
    for _,v in pairs(tbl) do if item==v then return true end end
    return false
end
function securecall(fn,...)
    if type(fn)=="string" then fn=_G[fn] end
    if type(fn)=="function" then return fn(...) end
end
function strlenutf8(s)
    s=tostring(s or "")
    local n=0
    for i=1,#s do
        local b=s:byte(i)
        if b<128 or b>=192 then n=n+1 end
    end
    return n
end
function BreakUpLargeNumbers(largeNumber,natural)
    local n=tonumber(largeNumber)
    if not n then return tostring(largeNumber or "") end
    local neg=n<0
    n=abs(n)
    local intPart=floor(n)
    local frac=n-intPart
    local s=tostring(intPart)
    local out=s:reverse():gsub("(%d%d%d)","%1,"):reverse():gsub("^,","")
    if not natural and frac>0 then
        local f=tostring(frac):match("%.%d+")
        if f then out=out..f end
    end
    return neg and ("-"..out) or out
end
function FormatPercentage(percentage,roundToNearestInteger)
    if roundToNearestInteger then percentage=Round(percentage*100)
    else percentage=percentage*100 end
    return format("%d%%",percentage)
end
function CreateAtlasMarkup(atlasName,width,height,offsetX,offsetY,r,g,b)
    if r or g or b then
        return format("|A:%s:%d:%d:%d:%d:%d:%d:%d|a",atlasName,height or 0,width or 0,offsetX or 0,offsetY or 0,r or 0,g or 0,b or 0)
    end
    return format("|A:%s:%d:%d:%d:%d|a",atlasName,height or 0,width or 0,offsetX or 0,offsetY or 0)
end
-- Blizzard's FormattingUtil.lua with colorblind mode off, coins as the client's icon strings.
function GetMoneyString(money,separateThousands,checkGoldThreshold,showZeroAsGold,color)
    local gold=floor(money/10000)
    local silver=floor((money-gold*10000)/100)
    local copper=money%100
    local goldString=format("%s|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",separateThousands and BreakUpLargeNumbers(gold) or gold)
    local silverString=format("%d|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",silver)
    local copperString=format("%d|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",copper)
    if showZeroAsGold and money==0 then
        return color and color:WrapTextInColorCode(goldString) or goldString
    end
    if checkGoldThreshold and gold>10 then copper=0 end
    local moneyString,separator="",""
    if gold>0 then moneyString,separator=goldString," " end
    if silver>0 then moneyString,separator=moneyString..separator..silverString," " end
    if copper>0 or moneyString=="" then moneyString=moneyString..separator..copperString end
    return color and color:WrapTextInColorCode(moneyString) or moneyString
end
AnchorMixin={}
function AnchorMixin:Init(point,relativeTo,relativePoint,x,y) self:Set(point,relativeTo,relativePoint,x,y) end
function AnchorMixin:Set(point,relativeTo,relativePoint,x,y)
    self.point,self.relativeTo,self.relativePoint,self.x,self.y=point,relativeTo,relativePoint,x,y
end
function AnchorMixin:SetRelativeTo(relativeTo) self.relativeTo=relativeTo end
function AnchorMixin:SetOffsets(x,y) self.x,self.y=x,y end
function AnchorMixin:SetFromPoint(region,pointIndex) self:Set(region:GetPoint(pointIndex)) end
function AnchorMixin:Get() return self.point or "TOPLEFT",self.relativeTo,self.relativePoint or "TOPLEFT",self.x or 0,self.y or 0 end
function AnchorMixin:GetRelativeTo() return self.relativeTo end
function AnchorMixin:SetPoint(region,clearAllPoints)
    if clearAllPoints then region:ClearAllPoints() end
    region:SetPoint(self:Get())
end
function AnchorMixin:SetPointWithExtraOffset(region,clearAllPoints,extraX,extraY)
    if clearAllPoints then region:ClearAllPoints() end
    local p,rel,rp,x,y=self:Get()
    region:SetPoint(p,rel,rp,x+(extraX or 0),y+(extraY or 0))
end
function CreateAnchor(point,relativeTo,relativePoint,x,y)
    return CreateAndInitFromMixin(AnchorMixin,point,relativeTo,relativePoint or point,x or 0,y or 0)
end
function Clamp(x,a,b) return max(a,min(x,b)) end
function Round(x) return floor(x+0.5) end
function CreateColor(r,g,b,a)
    local c={r=r,g=g,b=b,a=a or 1}
    function c:GetRGBA() return self.r,self.g,self.b,self.a end
    function c:GetRGB() return self.r,self.g,self.b end
    return c
end
local registeredFonts={}
function CreateFont(name)
    local f={face=[[Fonts\FRIZQT__.TTF]],height=12,flags="",color={1,1,1,1}}
    function f:SetFont(face,h,flags) self.face,self.height,self.flags=face,h,flags return true end
    function f:GetFont() return self.face,self.height,self.flags end
    function f:SetTextColor(...) self.color={...} end
    function f:GetTextColor() return unpack(self.color) end
    function f:SetShadowOffset(...) self.offset={...} end
    function f:SetShadowColor(...) self.shadow={...} end
    function f:CopyFontObject(o) if type(o)=="string" then o=_G[o] end self:SetFont(o:GetFont()) self:SetTextColor(o:GetTextColor()) end
    if name then
        _G[name]=f
        registeredFonts[#registeredFonts+1]=name
    end
    return f
end
function GetFonts()
    local out={}
    for i=1,#registeredFonts do out[i]=registeredFonts[i] end
    return out
end
for name,size in pairs({GameFontNormal=12,GameFontHighlight=12,GameFontHighlightSmall=10,GameFontNormalSmall=10,GameFontNormalLarge=16,GameFontHighlightLarge=16,GameFontDisableSmall=10,ChatFontNormal=14,NumberFontNormal=12}) do CreateFont(name).height=size end
local manager={}
GamepadMode={FrameControlsManager=manager}
local mouse=false
function SetMouseMode(v) mouse=v end
InputUtil={IsGamepadUIEnabled=function() return not mouse end}
function manager:SetFocus(f)
    local old=self.focusedFrame
    if old and old~=f and old.FrameGlow then old.FrameGlow:Hide() end
    self.focusedFrame=f
    self.isUIFocused=f~=nil
    if f and f.FrameGlow then f.FrameGlow:SetShown(not mouse) end
end
function manager:GetFocusedFrame() return self.focusedFrame end
function manager:FrameShown(f) self:SetFocus(f) end
function manager:FrameHidden(f) if self.focusedFrame==f then self:SetFocus(nil) end end
function manager:ClearFocus() self:SetFocus(nil) end
function ShowUIPanel(f) manager:FrameShown(f) f:Show() end
function HideUIPanel(f) manager:FrameHidden(f) f:Hide() end
UIPanelLayoutFrame=CreateFrame("Frame","UIPanelLayoutFrame",UIParent)
function GetUIPanelLayoutAttribute(name) return UIPanelLayoutFrame:GetAttribute(name) end
function SetUIPanelAttribute(frame,name,value)
    if not frame then return end
    frame:SetAttribute("UIPanelLayout-"..name,value)
end
function ButtonFrameTemplate_HidePortrait(self)
    if not self then return end
    if self.SetBorder then self:SetBorder("ButtonFrameTemplateNoPortrait") end
    if self.SetPortraitShown then self:SetPortraitShown(false)
    elseif self.portrait then self.portrait:Hide() end
end
function ChatEdit_GetActiveWindow() return nil end
function SetItemRef() end
function hooksecurefunc(t,name,fn)
    if type(t)=="string" then t,name,fn=_G,t,name end
    local orig=assert(t[name],name)
    -- the engine writes the hook securely: the original runs first and stays Blizzard's (taint model)
    SIM_HOOK(t,name,function(...)
        local args,n={...},select("#",...)
        local function finish(...)
            fn(unpack(args,1,n))
            return ...
        end
        return finish(orig(...))
    end)
end

Enum={UITextureVertex={TopLeft=1,BottomLeft=2,TopRight=3,BottomRight=4},BagIndex={Backpack=0},ItemQuality={Poor=0,Common=1,Uncommon=2,Rare=3,Epic=4,Legendary=5}}
Enum.PlayerInteractionType={TradePartner=1,Merchant=5,Banker=8,GuildBanker=10,MailInfo=17,Auctioneer=21,Trainer=7,TaxiNode=6}
Enum.TooltipDataLineType={QuestTitle=17}
Enum.TooltipDataType={Item=0,Spell=1,Unit=2}
Enum.AddOnRestrictionType={Combat=0,Encounter=1,ChallengeMode=2,PvPMatch=3,Map=4,Chat=5}
Enum.AddOnRestrictionState={Inactive=0,Activating=1,Active=2}
Enum.InputDeviceInterfaceType={Mkb=0,Gamepad=1}
Enum.AuctionHouseSortOrder={Price=0,Name=1,Level=2,Bid=3,Buyout=4,TimeRemaining=5}
Enum.ItemClass={Weapon=2,Armor=4,Recipe=9}
Enum.CompressionMethod={Deflate=0,Zlib=1,Gzip=2}
Enum.ItemCommodityStatus={Unknown=0,Item=1,Commodity=2}
Enum.AuctionHouseNotification={BidPlaced=0,AuctionRemoved=1,AuctionWon=2,AuctionOutbid=3,AuctionSold=4,AuctionExpired=5}
Enum.AuctionStatus={Active=0,Sold=1}
Enum.BankType={Character=0,Guild=1,Account=2}
C_InputInterfaceStyle={GetCurrentStyle=function() return mouse and Enum.InputDeviceInterfaceType.Mkb or Enum.InputDeviceInterfaceType.Gamepad end}
C_RestrictedActions={IsAddOnRestrictionActive=function(k) return k==Enum.AddOnRestrictionType.Combat and InCombatLockdown() end}
NUM_TOTAL_EQUIPPED_BAG_SLOTS=4
TooltipDataProcessor={AddTooltipPostCall=empty}
Enum.FlightPathFaction={Neutral=0,Horde=1,Alliance=2}
Enum.FlightPathState={Current=0,Reachable=1,Unreachable=2}
Enum.GamepadStanceBarOverride={None=1,Page1LeftBar=2,Page1RightBar=3,Page1BottomBar=4,Page2TopBar=5,Page2LeftBar=6,Page2RightBar=7,Page2BottomBar=8,Page3TopBar=9,Page3LeftBar=10,Page3RightBar=11,Page3BottomBar=12}
Enum.InventoryType={IndexNonEquipType=0,IndexHeadType=1,IndexNeckType=2,IndexShoulderType=3,IndexBodyType=4,IndexChestType=5,IndexWaistType=6,IndexLegsType=7,IndexFeetType=8,IndexWristType=9,IndexHandType=10,IndexFingerType=11,IndexTrinketType=12,IndexWeaponType=13,IndexShieldType=14,IndexRangedType=15,IndexCloakType=16,Index2HweaponType=17,IndexBagType=18,IndexTabardType=19,IndexRobeType=20,IndexWeaponmainhandType=21,IndexWeaponoffhandType=22,IndexHoldableType=23,IndexAmmoType=24,IndexThrownType=25,IndexRangedrightType=26,IndexQuiverType=27,IndexRelicType=28,IndexProfessionToolType=29,IndexProfessionGearType=30,IndexEquipablespellOffensiveType=31,IndexEquipablespellUtilityType=32,IndexEquipablespellDefensiveType=33,IndexEquipablespellWeaponType=34}
Enum.LootSlotType={None=0,Item=1,Money=2,Currency=3}
Enum.QuestFrequency={Default=0,Daily=1,Weekly=2,ResetByScheduler=3}
Enum.SpellBookItemType={None=0,Spell=1,FutureSpell=2,PetAction=3,Flyout=4}
Enum.SpellBookSpellBank={Player=0,Pet=1}
Enum.SuperTrackingMapPinType={AreaPOI=0,QuestOffer=1,TaxiNode=2,DigSite=3,HousingPlot=4}
Enum.SuperTrackingType={Quest=0,UserWaypoint=1,Corpse=2,Scenario=3,Content=4,PartyMember=5,MapPin=6,Vignette=7}
Enum.TradeskillRelativeDifficulty={Optimal=0,Medium=1,Easy=2,Trivial=3}
Enum.TrainerType={General=0,TalentsObsolete=1,Tradeskills=2,Pet=3}
Enum.UIMapType={Cosmic=0,World=1,Continent=2,Zone=3,Dungeon=4,Micro=5,Orphan=6}
Enum.VignetteType={Normal=0,PvPBounty=1,Torghast=2,Treasure=3,FyrakkFlight=4}

StaticPopupSpecial_Show,StaticPopupSpecial_Hide=ShowUIPanel,HideUIPanel
StaticPopup_Show,StaticPopup_Hide=empty,empty
ChatFrameUtil={ActivateChat=empty,OpenChat=empty}
TakeTaxiNode,SendMailFrame_SendMail,DisplayInterfaceActionBlockedMessage=empty,empty,empty
C_SpellBook={GetNumSpellBookSkillLines=zero}
C_TooltipInfo={GetUnit=empty,GetItemByID=empty,GetHyperlink=empty,GetBagItem=empty,GetSpellByID=empty,GetTrainerService=empty}
C_TooltipComparison={GetItemComparisonDelta=function() return {} end}
local superTrack={kind=nil,questID=0,mapPin=nil,content=nil,vignette=nil,userWaypoint=false}
C_SuperTrack={
    IsSuperTrackingAnything=function() return superTrack.kind~=nil end,
    GetHighestPrioritySuperTrackingType=function() return superTrack.kind end,
    IsSuperTrackingUserWaypoint=function() return superTrack.userWaypoint end,
    GetSuperTrackedQuestID=function() return superTrack.questID end,
    GetSuperTrackedMapPin=function()
        if superTrack.mapPin then return superTrack.mapPin.type,superTrack.mapPin.typeID end
    end,
    GetSuperTrackedContent=function()
        if superTrack.content then return superTrack.content.type,superTrack.content.id end
    end,
    GetSuperTrackedVignette=function() return superTrack.vignette end,
    SetSuperTrackedQuestID=function(id)
        superTrack={kind=id and id~=0 and Enum.SuperTrackingType.Quest or nil,questID=id or 0,userWaypoint=false}
    end,
    SetSuperTrackedUserWaypoint=function(on)
        superTrack={kind=on and Enum.SuperTrackingType.UserWaypoint or nil,questID=0,userWaypoint=not not on}
    end,
    SetSuperTrackedMapPin=function(pinType,typeID)
        superTrack={kind=Enum.SuperTrackingType.MapPin,questID=0,mapPin={type=pinType,typeID=typeID},userWaypoint=false}
    end,
    ClearSuperTrackedMapPin=function()
        if superTrack.kind==Enum.SuperTrackingType.MapPin then superTrack={kind=nil,questID=0,userWaypoint=false} end
    end,
    SetSuperTrackedContent=function(trackableType,trackableID)
        superTrack={kind=Enum.SuperTrackingType.Content,questID=0,content={type=trackableType,id=trackableID},userWaypoint=false}
    end,
    SetSuperTrackedVignette=function(guid)
        superTrack={kind=guid and Enum.SuperTrackingType.Vignette or nil,questID=0,vignette=guid,userWaypoint=false}
    end,
}
C_Navigation={GetDistance=empty}
C_Bank={FetchPurchasedBankTabIDs=function() return {} end}
C_PlayerInteractionManager={IsInteractingWithNpcOfType=no}
UnitXP,UnitXPMax,GetUnitSpeed,GetPlayerFacing=zero,zero,zero,zero
GetXPExhaustion,GetProfessions,GetShapeshiftFormID,GetCursorInfo=empty,empty,empty,empty
IsFalling,UnitOnTaxi,UnitIsPVP,UnitCanAttack=no,no,no,no
function UnitClassBase() return "SHAMAN",7 end
function UnitPosition(u)
    local id=C_Map.GetBestMapForUnit(u)
    if not id then return end
    local inst,p=C_Map.GetWorldPosFromMapPos(id,C_Map.GetPlayerMapPosition(id,u))
    if p then return p.x,p.y,0,inst end
end
function CreateVector2D(x,y) return {x=x,y=y,GetXY=function(v) return v.x,v.y end} end
local function none() return {} end
C_Reputation={GetNumFactions=zero,GetFactionDataByIndex=empty,GetFactionDataByID=empty}
C_Calendar={GetNumDayEvents=zero,GetMonthInfo=empty,GetDayEvent=empty}
C_DateAndTime={GetCurrentCalendarTime=function() return {year=2026,month=12,monthDay=15,weekday=3,hour=12,minute=0} end}
C_VignetteInfo={GetVignettes=none,GetVignetteInfo=empty,GetVignettePosition=empty}
C_TaxiMap={GetTaxiNodesForMap=none,GetAllTaxiNodes=none,ShouldMapShowTaxiNodes=no}
GetNumRoutes,TaxiGetNodeSlot,TaxiNodeCost=zero,zero,zero
C_AreaPoiInfo={GetAreaPOIForMap=none,GetAreaPOIInfo=empty}
C_QuestLine={GetAvailableQuestLines=none,GetQuestLineInfo=empty}
C_GossipInfo={GetNumOptions=zero,GetOptions=none,GetAvailableQuests=none,GetActiveQuests=none}
C_QuestInfoSystem={GetQuestRewardCurrencies=none,GetQuestRewardSpells=none}
local CLASS_INFO={
    [1]={className="Warrior",classFile="WARRIOR",classID=1},
    [2]={className="Paladin",classFile="PALADIN",classID=2},
    [3]={className="Hunter",classFile="HUNTER",classID=3},
    [4]={className="Rogue",classFile="ROGUE",classID=4},
    [5]={className="Priest",classFile="PRIEST",classID=5},
    [7]={className="Shaman",classFile="SHAMAN",classID=7},
    [8]={className="Mage",classFile="MAGE",classID=8},
    [9]={className="Warlock",classFile="WARLOCK",classID=9},
    [11]={className="Druid",classFile="DRUID",classID=11},
}
local CREATURE_TYPES={
    [1]="Beast",[2]="Dragonkin",[3]="Demon",[4]="Elemental",[5]="Giant",[6]="Undead",
    [7]="Humanoid",[8]="Critter",[9]="Mechanical",[10]="Not specified",[11]="Totem",
}
C_CreatureInfo={
    GetClassInfo=function(id) return CLASS_INFO[id] end,
    GetCreatureTypeInfo=function(id) local n=CREATURE_TYPES[id] if n then return {name=n,id=id} end end,
}
C_SkillInfo={GetNumSkillLines=zero,GetSkillLineInfo=empty}
function GetProfessionInfo() end
C_Trainer={GetTrainerType=function() return Enum.TrainerType.General end}
GetNumTrainerServices,GetTrainerServiceInfo,GetTrainerServiceCost,GetTrainerServiceSkillReq=zero,empty,zero,empty
function GetTrainerServiceTypeFilter() return true end
local stock,repair={},nil
function OpenMerchant(entries,cost)
    stock,repair=entries,cost
    FIRE("MERCHANT_SHOW")
end
function CloseMerchant()
    stock,repair={},nil
    FIRE("MERCHANT_CLOSED")
end
function GetMerchantNumItems() return #stock end
function GetMerchantItemID(i) return stock[i] and stock[i].id end
function CanMerchantRepair() return repair~=nil end
GetMerchantItemCostInfo,GetMerchantItemCostItem=zero,empty
function BuyMerchantItem(i,n)
    assert(IsHardwareEvent(),"ADDON_ACTION_FORBIDDEN: BuyMerchantItem")
    local item=stock[i]
    assert(item.cost*n<=GetMoney())
    SetMoney(GetMoney()-item.cost*n)
    AddBagItem(item.id,item.count*n)
end
function RepairAllItems()
    assert(IsHardwareEvent(),"ADDON_ACTION_FORBIDDEN: RepairAllItems")
    SetMoney(GetMoney()-repair)
    repair=0
end
GetNumBuybackItems,GetBuybackItemLink=zero,empty
C_MerchantFrame={GetItemInfo=empty}
function CanLootUnit() return false,false end
IsFishingLoot=no
GetNumLootItems,GetLootSlotInfo,GetLootSlotLink,GetLootSourceInfo=zero,empty,empty,empty
function GetLootSlotType() return Enum.LootSlotType.None end
C_UnitAuras={GetPlayerAuraBySpellID=empty,GetAuraDataByIndex=empty,GetAuraDataByAuraInstanceID=empty,GetAuraDataBySpellName=empty}
C_AddOnProfiler={
    IsEnabled=function() return true end,
    GetAddOnMetric=zero,
    GetApplicationMetric=zero,
    GetOverallMetric=zero,
    GetTopKAddOnsForMetric=none,
    MeasureCall=function(fn,...)
        local t0=debugprofilestop()
        local function finish(...)
            return {elapsedMilliseconds=debugprofilestop()-t0,allocatedBytes=0},...
        end
        return finish(fn(...))
    end,
}

Settings={VarType={Boolean="boolean"},Default={True=true,False=false},CreateCheckbox=empty,RegisterAddOnCategory=empty}
function Settings.RegisterVerticalLayoutCategory(name) return {GetID=function() return name end} end
function Settings.RegisterCanvasLayoutCategory(_,name) return Settings.RegisterVerticalLayoutCategory(name) end
function Settings.RegisterAddOnSetting(category,id,key,db,kind,label,default)
    if db[key]==nil then db[key]=default end
    return {SetValueChangedCallback=function(self,callback) self.callback=callback end}
end
local logging=false
function LoggingCombat(v) if v~=nil then logging=v end return logging end
function PanelTemplates_SetNumTabs(frame, numTabs)
	frame.numTabs = numTabs
	-- Match Blizzard SharedUIPanelTemplates.lua: focus glow sits a level under the first tab so idle plaques stand in front of it
	if frame.FrameGlow and frame.Tabs and frame.Tabs[1] then
		frame.FrameGlow:SetFrameLevel(math.max(0, frame.Tabs[1]:GetFrameLevel() - 1))
	end
end

function PanelTemplates_SetTab(f,id) f.selectedTab=id end
function PanelTemplates_GetSelectedTab(f) return f.selectedTab end
function GetBindingText(k) return k end
function GetBindingName(binding) return _G["BINDING_NAME_"..tostring(binding)] or binding end
function GetCVarDefault() end
SMART_NAV_INPUT_DIRECTION={
    UP={x=0,y=1,dirKey="up"},DOWN={x=0,y=-1,dirKey="down"},
    LEFT={x=-1,y=0,dirKey="left"},RIGHT={x=1,y=0,dirKey="right"},
}
SmartNavigation={UpdateParent=empty,targets={},IsForbidden=function() return false end,GetCurrentButton=function(self) return self.currentButton end}
function SmartNavigation:SetTargetButtonForFrame(frame,btn) self.targets[frame]=btn end
function SmartNavigation:AttemptClose(frame) frame:Hide() end
function SmartNavigation_MarkFrameFocusable(f) if f then f.smartNavigationCanFocus=true end end
function SmartNavigation_MarkFrameIgnored(f,dontPropagate)
    if not f then return end
    if dontPropagate then f.smartNavigationIgnoredDontPropagate=true
    else f.smartNavigationIgnored=true end
end
function SmartNavigation_IsFrameFocusable(f) return f and f.smartNavigationCanFocus==true end
function SmartNavigation_IsFrameIgnored(f)
    if not f or f.smartNavigationIgnoredDontPropagate then return true end
    while f do
        if f.smartNavigationIgnoredDontPropagate then return false end
        if f.smartNavigationIgnored then return true end
        f=f:GetParent()
    end
    return false
end
function SmartNavigation_ClearIgnoreStatus(f)
    if not f then return end
    f.smartNavigationIgnored=nil
    f.smartNavigationIgnoredDontPropagate=nil
end
function SmartNavigation_MarkFrameSubSection(f,key) if f then f.smartNavigationFocusKey=key end end
function SmartNavigation_MarkScrollFrameMaintainPreviousButtonOnScroll(f)
    if f then f.smartNavMaintainPreviousButtonOnScroll=true end
end
function SmartNavigation_SetCustomCursorAnchorPointForFrame(f,anchor)
    if not f then return end
    local p,rel,rp,x,y
    if anchor then p,rel,rp,x,y=anchor:Get() end
    f["smartNavigationCustomCursorAnchor-point"]=p
    f["smartNavigationCustomCursorAnchor-relativeTo"]=rel
    f["smartNavigationCustomCursorAnchor-relativePoint"]=rp
    f["smartNavigationCustomCursorAnchor-x"]=x
    f["smartNavigationCustomCursorAnchor-y"]=y
end
function SmartNavigation_AddJumpNavigationOverride(button,direction,override)
    if button and direction then button["smartNavigationOverride-"..direction.dirKey]=override end
end
function SmartNavigation_AddIgnoreInputNavigationOverride(button,direction)
    SmartNavigation_AddJumpNavigationOverride(button,direction,true)
end
function SmartNavigation_ClearJumpNavigationOverridesInDirection(button,direction)
    if button and direction then button["smartNavigationOverride-"..direction.dirKey]=nil end
end
Constants={}
C_Traits={GetConfigIDByTreeID=empty,GetNodeInfo=empty}
local TRADESKILL_NAMES={
    [129]="First Aid",[164]="Blacksmithing",[165]="Leatherworking",[171]="Alchemy",
    [182]="Herbalism",[185]="Cooking",[186]="Mining",[197]="Tailoring",
    [202]="Engineering",[333]="Enchanting",[356]="Fishing",[393]="Skinning",
}
C_TradeSkillUI={
    IsTradeSkillReady=no,
    GetAllRecipeIDs=none,
    GetFilteredRecipeIDs=none,
    GetTradeSkillDisplayName=function(line) return TRADESKILL_NAMES[line] end,
    GetRecipeInfo=empty,
    GetRecipeCooldown=empty,
    GetTradeSkillLineForRecipe=empty,
    GetBaseProfessionInfo=empty,
    IsTradeSkillLinked=function() return false,nil end,
    IsTradeSkillGuild=no,
    IsNPCCrafting=no,
    GetOnlyShowMakeableRecipes=no,
    GetOnlyShowSkillUpRecipes=no,
    GetOnlyShowFirstCraftRecipes=no,
    GetShowLearned=function() return true end,
    GetRecipeItemNameFilter=function() return "" end,
    AnyRecipeCategoriesFiltered=no,
    AreAnyInventorySlotsFiltered=no,
    IsRecipeSourceTypeFiltered=no,
    IsAnyRecipeFromSource=no,
}
local function one() return 1 end
C_GameRules={GetForeverExperiencePreset=one,GetCurrentGameModeRecordID=one,IsHardcoreActive=no,GetActiveGameMode=one}
C_Calendar.OpenCalendar=empty
C_QuestLine.RequestQuestLinesForMap=empty
C_Minimap={GetNumTrackingTypes=zero,GetViewRadius=function() return 100 end}

TOOLTIP_UPDATE_TIME=0.2

C_MapExplorationInfo={GetExploredAreaIDsAtPosition=none}
C_DeathInfo={GetGraveyardsForMap=none,GetCorpseMapPosition=empty}
C_NamePlate={GetNamePlates=none,GetNamePlateForUnit=empty}
C_CurrencyInfo={
    GetCurrencyListSize=zero,
    GetCurrencyInfo=empty,
    GetCoinTextureString=function(amount) return GetMoneyString(amount) end,
}
C_AddOns={}
C_Texture={}
C_Sound={IsPlaying=no}
C_GamePad={GetDeviceMappedState=function() return {buttons={}} end,ButtonIndexToBinding=empty,IsEnabled=InputUtil.IsGamepadUIEnabled,GetActiveDeviceID=function() return 1 end}
local maps=...
C_Map={GetMapArtID=empty,GetUserWaypoint=empty}
function C_Map.GetMapInfo(id) return maps[id] end
function C_Map.GetMapInfoAtPosition(id,x,y)
    local found
    for _,m in pairs(maps) do
        if m.parentMapID==id then
            local l,r,t,b=C_Map.GetMapRectOnMap(m.mapID,id)
            if l and l<=x and x<r and t<=y and y<b then
                -- Intersecting child rectangles identify only their common parent.
                -- A nil answer tells the caller that map data is still loading.
                if found then return maps[id] end
                found=m
            end
        end
    end
    return found or maps[id]
end
function C_Map.GetMapWorldSize(id)
    local m=maps[id]
    if m and m.instance then return m.width,m.height end
    return 0,0
end
function C_Map.GetMapChildrenInfo(id)
    local out={}
    for _,m in pairs(maps) do if m.parentMapID==id then out[#out+1]=m end end
    return out
end
function C_Map.GetWorldPosFromMapPos(id,p)
    local m=maps[id]
    if m and m.instance then
        local w,h=C_Map.GetMapWorldSize(id)
        return m.instance,CreateVector2D(m.top-p.y*h,m.left-p.x*w)
    end
end
function C_Map.GetMapRectOnMap(id,parent)
    local m,p=maps[id],maps[parent]
    if m and p and m.instance and m.instance==p.instance then
        local w,h=C_Map.GetMapWorldSize(parent)
        return (p.left-m.left)/w,(p.left-m.right)/w,(p.top-m.top)/h,(p.top-m.bottom)/h
    end
end
function C_Map.GetBestMapForUnit(u) if UnitExists(u) then return (PlayerPosition()) end end
function C_Map.GetFallbackWorldMapID() return 947 end
function C_Map.GetAreaInfo() return nil end
function C_Map.GetMapHighlightInfoAtPosition() return nil end
function C_Map.GetMapPosFromWorldPos(continentID,worldPos,overrideUiMapID)
    if not worldPos then return nil end
    local wx,wy=worldPos.x,worldPos.y
    if overrideUiMapID then
        local m=maps[overrideUiMapID]
        if m and m.instance==continentID then
            local w,h=C_Map.GetMapWorldSize(overrideUiMapID)
            if w~=0 and h~=0 then
                return overrideUiMapID,CreateVector2D((m.left-wy)/w,(m.top-wx)/h)
            end
        end
        return nil
    end
    for id,m in pairs(maps) do
        if m.instance==continentID and m.mapType==3 then
            local w,h=C_Map.GetMapWorldSize(id)
            if w~=0 and h~=0 then
                local x,y=(m.left-wy)/w,(m.top-wx)/h
                if x>=0 and x<=1 and y>=0 and y<=1 then
                    return id,CreateVector2D(x,y)
                end
            end
        end
    end
end
function C_Map.GetPlayerMapPosition(id,u)
    local map,x,y=PlayerPosition()
    if id==map and UnitExists(u) then return CreateVector2D(x,y) end
end
local quests,completed={},{}
function AcceptQuestRecord(id,name,goal)
    quests[id]={name=name,goal=goal,count=0}
    FIRE("QUEST_ACCEPTED",id)
    FIRE("QUEST_LOG_UPDATE")
end
function ProgressQuest(id,n)
    quests[id].count=n
    FIRE("QUEST_LOG_UPDATE")
end
function TurnInQuest(id)
    assert(quests[id].count>=quests[id].goal)
    quests[id],completed[id]=nil,true
    FIRE("QUEST_TURNED_IN",id)
    FIRE("QUEST_LOG_UPDATE")
end
C_QuestLog={
    GetQuestsOnMap=none,GetNumQuestWatches=zero,GetNumQuestLogEntries=zero,
    IsQuestFlaggedCompleted=function(id) return completed[id]==true end,
    GetAllCompletedQuestIDs=function()
        local ids={}
        for id in pairs(completed) do ids[#ids+1]=id end
        return ids
    end,
    GetInfo=empty,GetLogIndexForQuestID=empty,GetQuestObjectives=none,
    GetTitleForQuestID=function(id) return quests[id] and quests[id].name end,
    IsComplete=function(id) local q=quests[id] return q~=nil and q.count>=q.goal end,
    IsFailed=no,IsOnQuest=function(id) return quests[id]~=nil end,
    ReadyForTurnIn=no,RequestLoadQuestByID=empty,UnitIsRelatedToActiveQuest=no,
}
function GetQuestLink(id)
    local title=C_QuestLog.GetTitleForQuestID(id)
    if title then return format("|cffffff00|Hquest:%d:60|h[%s]|h|r",id,title) end
end
GetQuestLogQuestText,GetQuestID=function() return "","" end,zero
IsQuestCompletable=no
GetNumActiveQuests,GetActiveTitle,GetActiveQuestID=zero,empty,zero
GetNumAvailableQuests,GetAvailableQuestInfo=zero,empty
GetNumQuestChoices,GetNumQuestItems,GetNumQuestRewards,GetQuestItemInfo=zero,zero,zero,empty
GetRewardMoney,GetRewardXP,GetRewardSkillPoints=zero,zero,zero
C_ChatInfo={RegisterAddonMessagePrefix=function() return true end,InChatMessagingLockdown=no}
local cvars={uiScale="1",gamePadEnable="1",nameplateMaxDistance="45",Sound_EnableAllSound="1"}
function GetCVar(k) return cvars[k] end
function GetCVarBool(k) return cvars[k]=="1" end
function SetCVar(k,v) cvars[k]=tostring(v) end
C_CVar={GetCVar=GetCVar,SetCVar=SetCVar,GetCVarBool=GetCVarBool}
GameTooltip=CreateFrame("GameTooltip","GameTooltip",UIParent)
GameTooltip:Hide()
Minimap=CreateFrame("Frame","Minimap",UIParent)
Minimap:SetSize(140,140)
Minimap:SetPoint("TOPRIGHT")
DEFAULT_CHAT_FRAME={AddMessage=function(_,text) print(text) end}
SlashCmdList,UIPanelWindows,UISpecialFrames,StaticPopupDialogs,SOUNDKIT={},{},{},{},{}
NUM_BAG_SLOTS,BACKPACK_CONTAINER,MAX_PARTY_MEMBERS=4,0,4
function UnitExists(u) return u=="player" end
function UnitName(u) if UnitExists(u) then return "Thrall" end end
UnitFullName=UnitName
function GetRealmName() return "Dreamscythe" end
GetNormalizedRealmName=GetRealmName
function UnitGUID(u) if UnitExists(u) then return "Player-1-00000001" end end
function UnitClass() return "Shaman","SHAMAN",7 end
function UnitRace() return "Orc","Orc",2 end
function UnitFactionGroup() return "Horde","Horde" end
function UnitLevel() return 60 end
function UnitSex() return 2 end
UnitIsPlayer=UnitExists
UnitAffectingCombat=InCombatLockdown
function GetZoneText() local map=maps[PlayerPosition()] return map and map.name or "" end
GetRealZoneText,GetSubZoneText=GetZoneText,GetZoneText
function GetInstanceInfo() return "Kalimdor","none",0,"",0,0,false,1 end
local DIFFICULTIES={
    [1]={"Normal","party",false,false,false,false,nil,false,1,5,true},
    [2]={"Heroic","party",true,false,true,false,nil,false,1,5,true},
    [9]={"40 Player","raid",false,false,false,false,nil,false,1,40,true},
    [148]={"20 Player","raid",false,false,false,false,nil,false,1,20,true},
}
function GetDifficultyInfo(id)
    local d=DIFFICULTIES[id]
    if d then return unpack(d,1,11) end
end
function GetGameMessageInfo() end
function GetBindLocation() return "Orgrimmar" end
function GetMaxPlayerLevel() return 60 end
IsXPUserDisabled,IsIndoors=no,no
local keyBindings={}
function GetCurrentBindingSet() return 1 end
function SetBinding(key,cmd)
    if not key then return false end
    keyBindings[key]=cmd
    return true
end
function SetBindingClick(key,btn,mouseBtn)
    if not key then return false end
    keyBindings[key]=btn and ("CLICK "..btn..":"..(mouseBtn or "LeftButton")) or nil
    return true
end
function SaveBindings() end
function GetBindingKey(cmd)
    for k,v in pairs(keyBindings) do if v==cmd then return k end end
end
function GetBindingAction(key) return keyBindings[key] or "" end
function SetOverrideBinding() end
function IsKeyDown() return false end
function IsModifiedClick() return false end
GetNumGroupMembers,GetNumSubgroupMembers=zero,zero
GetNumFactions,GetNumSkillLines,GetNumQuestLogEntries,GetNumSpellTabs,GetNumBindings=zero,zero,zero,zero,zero
local shift,ctrl,alt=false,false,false
function SetModifiers(s,c,a) shift,ctrl,alt=s,c,a end
function IsShiftKeyDown() return shift end
function IsControlKeyDown() return ctrl end
function IsAltKeyDown() return alt end
function IsModifierKeyDown() return shift or ctrl or alt end
function GetMouseFoci() return {GetMouseFocus()} end
IsInGroup,IsInRaid,IsLoggedIn,IsInGuild,IsPlayerMoving=no,no,no,no,no
function IsInInstance() return false,"none" end
local dead=false
function SetDead(value)
    dead=value
    FIRE(value and "PLAYER_DEAD" or "PLAYER_ALIVE")
end
function UnitIsDead(unit) return unit=="player" and dead end
UnitIsDeadOrGhost=UnitIsDead
UnitIsGhost,IsMounted,IsFlying,IsSwimming=no,no,no,no
function ReloadUI()
    FIRE("PLAYER_LOGOUT")
end
function UnitHealth(u) return UnitExists(u) and 4200 or 0 end
function UnitHealthMax(u) return UnitExists(u) and 4200 or 0 end
function UnitPower(u) return UnitExists(u) and 3600 or 0 end
function UnitPowerMax(u) return UnitExists(u) and 3600 or 0 end
function UnitPowerType() return 0,"MANA",0,0,1 end
UnitIsConnected=UnitExists
function UnitIsUnit(a,b) return a~=nil and a==b and UnitExists(a) end
function UnitReaction(a,b) if UnitExists(a) and UnitExists(b) then return 5 end end
function UnitClassification() return "normal" end
function UnitCreatureType(u) if UnitExists(u) then return "Humanoid",7 end end
UnitPlayerControlled=UnitExists
UnitIsTapDenied,UnitInRaid,UnitHasVehicleUI,UnitTargetsVehicleInRaidUI,UnitHasIncomingResurrection=no,no,no,no,no
function UnitInRange(u) return UnitExists(u),UnitExists(u) end
UnitThreatSituation,UnitPhaseReason,UnitGetIncomingHeals,UnitGetTotalAbsorbs,UnitGetTotalHealAbsorbs=empty,empty,zero,zero,zero
function UnitGroupRolesAssigned() return "NONE" end
CheckInteractDistance=no
C_FriendList={GetNumFriends=zero,GetFriendInfoByIndex=empty}
function BNGetNumFriends() return 0,0,0,0 end
C_BattleNet={GetFriendAccountInfo=empty}
function GetNumGuildMembers() return 0,0,0 end
GetGuildRosterInfo,GetChannelName=empty,function() return 0,nil,false end
RegionalUniqueNamesEnabled,IsActiveBattlefieldArena=no,no
C_PvP={IsBattleground=no}
GetActionInfo,GetActionText=empty,function() return "" end
HasAction=no
GetMacroInfo,GetMacroBody,GetMacroItem,GetMacroSpell=empty,empty,empty,empty
function GetMacroIndexByName() return 0 end
function GetNumMacros() return 0,0 end
CreateMacro,DeleteMacro,PickupAction,PickupMacro,PlaceAction=zero,empty,empty,empty,empty
GetShapeshiftForm,GetNumShapeshiftForms,GetShapeshiftFormInfo=zero,zero,empty
GetFlyoutInfo,GetFlyoutSlotInfo=empty,empty
function SecureCmdOptionParse(s) return s end
SpellCanTargetItem=no
RegisterUnitWatch,SetRaidTargetIconTexture,GetRaidTargetIndex,GetReadyCheckStatus=empty,empty,empty,empty
issecretvalue,issecrettable=no,no
PlaySound,PlaySoundFile,StopSound,ClearOverrideBindings,SetOverrideBindingClick=empty,empty,empty,empty,empty
