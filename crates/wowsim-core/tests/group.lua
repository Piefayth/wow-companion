-- Synthetic inputs to the declaration model. Exercise both answers for identity
-- and comparison predicates without asserting a live mapping for unobserved units.
K=Enum.AddOnRestrictionType
local G=SimpleController_Group
local function bars(context,u)
    SIM_MEASURE_SECRET(context,"SecretWhenUnitHealthMaxRestricted",true,u)
    SIM_MEASURE_SECRET(context,"SecretWhenUnitPowerRestricted",true,u,0)
    SIM_MEASURE_SECRET(context,"SecretWhenUnitPowerMaxRestricted",true,u,0)
end
local function sample(context,hidden)
    local function member(u)
        bars(context,u)
        SIM_MEASURE_SECRET(context,"SecretWhenUnitIdentityRestricted",hidden,u)
        SIM_MEASURE_SECRET(context,"SecretWhenUnitNameIdentityRestricted",hidden,u)
        for _,other in ipairs({"target","player"}) do
            SIM_MEASURE_SECRET(context,"SecretWhenUnitComparisonRestricted",hidden,u,other)
        end
    end
    for _,u in ipairs(G.PARTY) do member(u) end
    for _,u in ipairs(G.RaidUnits()) do member(u) end
end
for _,context in ipairs({{},{"Combat"}}) do
    sample(context,false)
    for _,u in ipairs({"pet","raidpet1","raidpet2"}) do bars(context,u) end
end
for _,context in ipairs({{"Map"},{"Map","Encounter"},{"Map","Encounter","Combat"},{"PvPMatch"},{"PvPMatch","Combat"}}) do
    sample(context,true)
end
for _,u in ipairs({"party2","player","pet"}) do
    SIM_MEASURE_SECRET({"Combat"},"SecretWhenUnitComparisonRestricted",false,"target",u)
end
SIM_MEASURE_SECRET({"Combat"},"SecretWhenUnitComparisonRestricted",false,"player","raid2")

function clean()
    assert(#SIM_REFUSED==0,SIM_REFUSED[1])
    local writes=SIM_FRAME_WRITES()
    assert(#writes==0,table.concat(writes,"\n"))
    for _,frame in ipairs({BuffFrame,CompactRaidFrameManager}) do
        assert(issecurevariable(frame.footer,"bindings"))
    end
    for _,line in ipairs(SimpleControllerGroupDB.log) do
        assert(not (line:find("ERR") or line:find("TAINT") or line:find("ADDON_ACTION")),line)
    end
end

FIRE("PLAYER_LOGIN")
clean()
local cells=G.Cells()
assert(#cells==45)
local anchors={}
local function checkAuras(c)
    assert(c.anchorID and not anchors[c.anchorID])
    anchors[c.anchorID]=true
    assert(#c.auras==4)
    for i,key in ipairs({"debuffs","mine","dispels","edge"}) do
        local a=c.auras[i]
        assert(a:GetUnit()==c.unit and a:GetParent()==c.over and a:GetAuraGroupFrameCount(key)==10)
        local slot=a:GetAuraGroupFrame(key,1)
        assert(slot:GetDispelTypeTextureCount()==(key=="mine" and 0 or 1))
        local _,options=slot:GetDispelTypeTexture(1)
        local style=Enum.CustomAuraButtonDispelTypeTextureStyle
        if key=="edge" then
            assert(options.style==style.PreserveAsset and slot:GetWidth()==c.health:GetWidth() and slot:GetHeight()==c.health:GetHeight())
        else
            assert(slot:GetIcon() and slot:GetDurationCooldown():GetReverse() and slot:GetApplicationCount())
            assert(key=="mine" or options.style==style.Border)
        end
    end
end
for _,c in ipairs(cells) do SIM_SECURE(checkAuras,c) end

function faded()
    assert(SmartNavigation:GetAlpha()==0 and PartyFrame:GetAlpha()==0)
    for _,holder in ipairs({CompactPartyFrame,CompactRaidFrameContainer}) do
        assert(holder:IsVisible() and holder:GetAlpha()==0)
        local cell=holder:GetChildren()
        assert(cell.selectionHighlight:GetAlpha()==0 and cell.readyCheckIcon:GetAlpha()==0)
    end
end

local groups={}
for i=1,40,5 do groups[#groups+1]={i,i+1,i+2,i+3,i+4} end
function roster(last)
    groups[8][5]=last
    SetRoster("raid",unpack(groups))
end

function vehicle(index,shown,watched)
    local c=_G["SimpleControllerGroupRaid"..index]
    assert(c.shown==shown)
    for _,a in ipairs(c.auras) do assert(a:GetUnit()==watched) end
end

local party,raid,ring=SimpleControllerGroupParty,SimpleControllerGroupRaid,SimpleControllerGroupRing
local function auraOwners(c)
    local owner=UnitGUID(c.unit)
    for _,a in ipairs(c.auras) do
        assert(SIM_AURA_OWNER(a)==owner,"stale auras on "..c.unit)
    end
end
function visible(p,r)
    assert(party:IsShown()==(p>0) and raid:IsShown()==(r>0))
    for i,c in ipairs(cells) do
        assert(c:IsVisible()==(i<=p or i>5 and i<=5+r),c.unit)
        assert(c:IsShown()==UnitExists(c.unit),c.unit)
        if c:IsVisible() then SIM_SECURE(auraOwners,c) end
    end
end

function crown(unit)
    for _,c in ipairs(cells) do
        local icon=c.leader
        assert(icon:IsVisible()==(c.unit==unit),c.unit)
        if c.unit==unit then
            assert(icon:GetParent()==c.over and icon:GetAtlas()=="UI-HUD-UnitFrame-Player-Group-LeaderIcon")
            assert(icon:GetLeft()>c.role:GetRight() and icon:GetRight()<math.min(c.marker:GetLeft(),c.ready:GetLeft()))
        end
    end
end

local presses=0
function selected(c)
    presses=presses+1
    assert(used==presses,c.unit)
    SIM_SECURE(function()
        assert(UnitIsUnit(c.unit,"target") and c.mark:GetAlpha()==1,c.unit)
    end)
    assert(issecretvalue(c.health:GetValue()) and issecretvalue(c.power:GetValue()))
    assert(ring:IsVisible() and select(2,ring:GetPoint(1))==c and select(2,ring:GetPoint(2))==c)
    assert(ring:GetNumPoints()==2 and ring:GetLeft()==c:GetLeft()-6 and ring:GetRight()==c:GetRight()+6)
    assert(ring:GetTop()==c:GetTop()+6 and ring:GetBottom()==c:GetBottom()-6)
end

-- Only the observer may inspect the secret values. Events and presses run as usual.
local function painted(c)
    local u=c.unit
    local function barValue(bar,value,max)
        local low,high=bar:GetMinMaxValues()
        assert(issecretvalue(high) and low==0 and high==max,u)
        assert(issecretvalue(bar:GetValue()) and bar:GetValue()==value,u)
    end
    local max=UnitHealthMax(u)
    barValue(c.health,UnitHealth(u),max)
    barValue(c.heal,UnitGetIncomingHeals(u),max)
    barValue(c.absorb,UnitGetTotalAbsorbs(u),max)
    barValue(c.healAbsorb,UnitGetTotalHealAbsorbs(u),max)
    barValue(c.power,UnitPower(u,0),UnitPowerMax(u,0))
    assert(issecretvalue(c.name:GetText()) and c.name:GetText()==UnitName(u),u)
    assert(issecretvalue(c:GetAlpha()) and c:GetAlpha()==1,u)
    assert(issecretvalue(c.mark:GetAlpha()) and c.mark:GetAlpha()==(UnitIsUnit(u,"target") and 1 or 0),u)
end
function repaint(p,r,leader)
    visible(p,r)
    assert(InCombatLockdown())
    SetGroupLeader(leader)
    assert(issecretvalue(UnitIsGroupLeader(leader)))
    crown()
    for _,c in ipairs(cells) do
        if c:IsVisible() then
            for _,s in ipairs({c.health,c.heal,c.absorb,c.healAbsorb,c.power}) do s:SetValue(1) end
            c.name:SetText("")
            for _,event in ipairs({"UNIT_HEALTH","UNIT_POWER_UPDATE","UNIT_NAME_UPDATE","UNIT_IN_RANGE_UPDATE"}) do
                FIRE(event,c.unit)
            end
            SIM_SECURE(painted,c)
        end
    end
end
