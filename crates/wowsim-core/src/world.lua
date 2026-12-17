-- Solo player and host APIs. Inventory and services live in inventory.lua.
local function empty() end
local function no() return false end
local function zero() return 0 end
LUA_ERRORS={}
function geterrorhandler() return function(e) table.insert(LUA_ERRORS,tostring(e)) end end
function debugstack() return debug.traceback() end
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
function Clamp(x,a,b) return max(a,min(x,b)) end
function Round(x) return floor(x+0.5) end
function CreateColor(r,g,b,a)
    local c={r=r,g=g,b=b,a=a or 1}
    function c:GetRGBA() return self.r,self.g,self.b,self.a end
    function c:GetRGB() return self.r,self.g,self.b end
    return c
end
function CreateFont(name)
    local f={face=[[Fonts\FRIZQT__.TTF]],height=12,flags="",color={1,1,1,1}}
    function f:SetFont(face,h,flags) self.face,self.height,self.flags=face,h,flags return true end
    function f:GetFont() return self.face,self.height,self.flags end
    function f:SetTextColor(...) self.color={...} end
    function f:GetTextColor() return unpack(self.color) end
    function f:SetShadowOffset(...) self.offset={...} end
    function f:SetShadowColor(...) self.shadow={...} end
    function f:CopyFontObject(o) if type(o)=="string" then o=_G[o] end self:SetFont(o:GetFont()) self:SetTextColor(o:GetTextColor()) end
    _G[name]=f
    return f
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
C_RestrictedActions={IsAddOnRestrictionActive=function(k) return k==0 and InCombatLockdown() end}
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
C_TooltipInfo={GetUnit=empty,GetItemByID=empty}
C_SuperTrack={IsSuperTrackingAnything=no,GetSuperTrackedQuestID=zero,GetSuperTrackedMapPin=empty}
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
C_Calendar={GetNumDayEvents=zero,GetMonthInfo=empty}
C_DateAndTime={GetCurrentCalendarTime=function() return {year=2026,month=12,monthDay=15,weekday=3,hour=12,minute=0} end}
C_VignetteInfo={GetVignettes=none}
C_TaxiMap={GetTaxiNodesForMap=none,ShouldMapShowTaxiNodes=no}
C_AreaPoiInfo={GetAreaPOIForMap=none}
C_QuestLine={GetAvailableQuestLines=none}
C_GossipInfo={GetNumOptions=zero}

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
function GetCVarDefault() end
SmartNavigation={UpdateParent=empty,targets={}}
function SmartNavigation:SetTargetButtonForFrame(frame,btn) self.targets[frame]=btn end
function SmartNavigation:AttemptClose(frame) frame:Hide() end
-- Blizzard_GamepadSmartNavigation/Utility.lua: a frame's mark for the controller's walk
local focusable,ignored={},{}
function SmartNavigation_MarkFrameFocusable(f) focusable[f]=true end
function SmartNavigation_IsFrameFocusable(f) return focusable[f]==true end
function SmartNavigation_MarkFrameIgnored(f) ignored[f]=true end
function SmartNavigation_IsFrameIgnored(f) return ignored[f]==true end
Constants={}
C_Traits={GetConfigIDByTreeID=empty,GetNodeInfo=empty}
C_TradeSkillUI={IsTradeSkillReady=no,GetAllRecipeIDs=none}
local function one() return 1 end
C_GameRules={GetForeverExperiencePreset=one,GetCurrentGameModeRecordID=one,IsHardcoreActive=no,GetActiveGameMode=one}
C_Calendar.OpenCalendar=empty
C_QuestLine.RequestQuestLinesForMap=empty
C_SuperTrack.GetHighestPrioritySuperTrackingType=empty
C_SuperTrack.IsSuperTrackingUserWaypoint=no
C_SuperTrack.GetSuperTrackedContent=empty
C_SuperTrack.GetSuperTrackedVignette=empty
C_Minimap={GetNumTrackingTypes=zero}

TOOLTIP_UPDATE_TIME=0.2

C_MapExplorationInfo={GetExploredAreaIDsAtPosition=none}
C_DeathInfo={GetGraveyardsForMap=none}
C_NamePlate={GetNamePlates=none,GetNamePlateForUnit=empty}
C_CurrencyInfo={GetCurrencyListSize=zero,GetCurrencyInfo=empty}
C_AddOns={}
C_Texture={}
C_Sound={}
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
    if m and m.instance then return m.left-m.right,m.top-m.bottom end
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
function C_Map.GetPlayerMapPosition(id,u)
    local map,x,y=PlayerPosition()
    if id==map and UnitExists(u) then return CreateVector2D(x,y) end
end
C_QuestLog={GetQuestsOnMap=none,GetNumQuestWatches=zero,GetNumQuestLogEntries=zero,IsQuestFlaggedCompleted=no,GetAllCompletedQuestIDs=function() return {} end}
C_ChatInfo={RegisterAddonMessagePrefix=function() return true end}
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
STANDARD_TEXT_FONT=[[Fonts\FRIZQT__.TTF]]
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
function GetBindingKey() end
function GetBindingAction() return "" end
GetNumGroupMembers,GetNumSubgroupMembers=zero,zero
GetNumFactions,GetNumSkillLines,GetNumQuestLogEntries,GetNumSpellTabs,GetNumBindings=zero,zero,zero,zero,zero
local shift,ctrl,alt=false,false,false
function SetModifiers(s,c,a) shift,ctrl,alt=s,c,a end
function IsShiftKeyDown() return shift end
function IsControlKeyDown() return ctrl end
function IsAltKeyDown() return alt end
function IsModifierKeyDown() return shift or ctrl or alt end
function GetMouseFoci() return {GetMouseFocus()} end
IsInGroup,IsInRaid,IsInInstance,IsLoggedIn,IsInGuild,IsPlayerMoving=no,no,no,no,no,no
UnitIsDeadOrGhost,UnitIsDead,UnitIsGhost,IsMounted,IsFlying,IsSwimming=no,no,no,no,no,no
issecretvalue,issecrettable=no,no
PlaySound,PlaySoundFile,StopSound,ClearOverrideBindings,SetOverrideBindingClick=empty,empty,empty,empty,empty
