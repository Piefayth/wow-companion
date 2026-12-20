#![cfg(feature = "lua")]

#[macro_use]
extern crate wowsim_harness;

use serde_json::Value as Json;
#[path = "shared/taint.rs"]
mod taint;
#[path = "shared/temp.rs"]
mod temp;
use wowsim_core::{
    assets::Assets,
    lua_ffi::Result,
    render::Renderer,
    text::Fonts,
    tree::{Kind, Map, Tree},
    vm::Simulator,
};

#[test]
fn refuses_to_run_under_a_companion_tool() {
    let out = wowsim_core::record::simulator(env!("CARGO_BIN_EXE_wowsim"))
        .env("WOW_COMPANION_TOOL", "harvest_archive.py")
        .output()
        .unwrap();
    assert!(!out.status.success(), "{out:?}");
    let error = String::from_utf8_lossy(&out.stderr);
    assert!(
        error.contains("tools/harvest_archive.py was run by our Rust and cannot run wowsim"),
        "{out:?}"
    );
}

#[test]
fn host_apis_are_current() {
    let out = wowsim_core::record::simulator(env!("CARGO_BIN_EXE_wowsim"))
        .env_remove("WOWSIM_ADDONS")
        .arg("host-apis")
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    let listed =
        wowsim_core::record::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/host_apis.txt")).unwrap();
    assert!(
        String::from_utf8_lossy(&out.stdout) == listed.replace("\r\n", "\n"),
        "crates/wowsim-core/host_apis.txt is stale: write `wowsim host-apis` into it"
    );
}

fn tree() -> Tree {
    let bytes = wowsim_core::record::read(
        &wowsim_core::offline::addon().join("WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf"),
    )
    .unwrap();
    let font = ab_glyph::FontArc::try_from_vec(bytes).unwrap();
    Tree::new(1280, 800, Fonts::new(font))
}

fn simulator() -> Simulator {
    let mut tree = tree();
    tree.world.maps.insert(
        1454,
        Map {
            name: "Orgrimmar".into(),
            kind: 3,
            parent: 1414,
            bounds: Some((1, [-3680., -5083., 1338., 2274.])),
        },
    );
    wowsim_core::pack::simulator(tree, Assets::default(), &[]).unwrap()
}

#[test]
fn secret_values_in_lua() -> Result<()> {
    simulator().exec(r##"
        local b, n, s, t = secretwrap(false, 7, "word", {})
        assert(hasanysecretvalues(1, nil, b) and not hasanysecretvalues(false, nil, 7))
        assert(issecretvalue(b) and issecretvalue(n) and issecretvalue(s) and issecrettable(t))
        assert(not issecretvalue(false) and not issecretvalue(7) and not issecretvalue("word"))
        assert(not canaccessvalue(b) and canaccessvalue(true))
        local a = {n, b, s}
        collectgarbage()
        assert(issecretvalue(a[1]) and issecretvalue(a[2]) and issecretvalue(a[3]))
        local function check(...)
            assert(select("#", ...) == 4)
            local one,two,three,four = ...
            assert(one == nil and two == 7 and three == nil and four == nil)
        end
        check(scrubsecretvalues(b, 7, nil, s))
        for _,expr in ipairs({
            "if b then return 1 end", "return not b", "return b and 1", "return b or 1",
            "return n == n", "return n ~= nil", "return 1 < n", "return n <= 2",
            "return n+1", "return 2-n", "return n*2", "return 3/n", "return 3%n",
            "return n^2", "return -n", "return s..'a'..'b'", "return #s", "return #t",
            "return t[s]", "t[n] = 1", "return rawget(t,s)", "rawset(t,n,1)",
            "return rawequal(s,s)", "for i=1,n do end", "assert(n)"
        }) do
            local fn=assert(loadstring("local b,n,s,t=... " .. expr))
            local ok,err=pcall(fn,b,n,s,t)
            assert(not ok and err:find("secret value"), expr)
        end
        SIM_SECURE(function(v)
            assert(issecure() and canaccessvalue(v) and v + 1 == 8)
            assert(not pcall(SIM_INSECURE,function() return v+1 end))
            assert(issecure())
        end, n)
        assert(not issecure() and not canaccessvalue(n))
    "##)
}

#[test]
fn secret_restrictions() -> Result<()> {
    let mut sim = simulator();
    sim.exec(r#"
        local K,S,R=Enum.AddOnRestrictionType,Enum.AddOnRestrictionState,C_RestrictedActions
        local count=0
        local f=CreateFrame("Frame")
        f:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
        f:SetScript("OnEvent",function(_,event,k,state)
            assert(event=="ADDON_RESTRICTION_STATE_CHANGED")
            count=count+1
            assert(state==(count%2==1 and S.Activating or S.Inactive))
            assert(R.GetAddOnRestrictionState(k)==state and not R.IsAddOnRestrictionActive(k))
            assert(not InCombatLockdown())
        end)
        for _,k in pairs(K) do
            assert(R.GetAddOnRestrictionState(k)==S.Inactive)
            SIM_RESTRICT(k,true)
            SIM_RESTRICT(k,true)
            assert(R.IsAddOnRestrictionActive(k) and R.GetAddOnRestrictionState(k)==S.Active)
            assert(InCombatLockdown()==(k==K.Combat))
            assert(C_ChatInfo.InChatMessagingLockdown()==(k==K.Chat))
            SIM_RESTRICT(k,false)
        end
        assert(count==12)
        f:UnregisterAllEvents()
        assert(C_Secrets.HasSecretRestrictions())
        local function unknown(fn,...)
            local ok,err=pcall(fn,...)
            local context=R.IsAddOnRestrictionActive(K.Map) and "Map" or "none"
            assert(not ok and err:find("unmeasured") and err:find(context),err)
        end
        unknown(C_Secrets.ShouldCooldownsBeSecret)
        unknown(C_Spell.GetSpellCooldown,1)
        unknown(UnitGUID,"player")
        unknown(UnitHealthMax,"player")
        SIM_MEASURE_SECRET({}, "SecretWhenCooldownsRestricted",false,1)
        unknown(C_Secrets.ShouldCooldownsBeSecret)
        SIM_RESTRICT(K.Map,true)
        unknown(C_Secrets.ShouldCooldownsBeSecret)
        unknown(C_Spell.GetSpellCooldown,1)
        SIM_MEASURE_SECRET({"Map"}, "ShouldCooldownsBeSecret",true)
        assert(C_Secrets.ShouldCooldownsBeSecret())
        unknown(C_Spell.GetSpellCooldown,1)
        SIM_MEASURE_SECRET({"Map"}, "SecretWhenCooldownsRestricted",true,1)
        unknown(C_Secrets.ShouldSpellCooldownBeSecret,1)
        SIM_MEASURE_SECRET({"Map"}, "ShouldSpellCooldownBeSecret",true,1)
        assert(C_Secrets.ShouldSpellCooldownBeSecret(1))
        unknown(C_Secrets.ShouldActionCooldownBeSecret,1)
        unknown(C_Secrets.ShouldSpellCooldownBeSecret,2)
        unknown(C_Spell.GetSpellCooldown,2)
        local cd=C_Spell.GetSpellCooldown(1)
        assert(issecretvalue(cd.startTime) and issecretvalue(cd.duration) and cd.isEnabled==true)
        SIM_MEASURE_SECRET({"Map"}, "SecretWhenUnitComparisonRestricted",true,"player","target")
        unknown(C_Secrets.ShouldUnitComparisonBeSecret,"player","party1")
        unknown(UnitIsUnit,"party1","target")
        unknown(C_Secrets.ShouldUnitComparisonBeSecret,"player","target")
        SIM_MEASURE_SECRET({"Map"}, "ShouldUnitComparisonBeSecret",true,"player","target")
        assert(C_Secrets.ShouldUnitComparisonBeSecret("player","target"))
        local same=UnitIsUnit("player","target")
        assert(issecretvalue(same) and not pcall(function() if same then return true end end))
        unknown(C_Secrets.ShouldUnitHealthMaxBeSecret,"player")
        unknown(UnitHealthMax,"player")
        SIM_MEASURE_SECRET({"Map"}, "SecretWhenUnitIdentityRestricted",false,"party2")
        assert(not issecretvalue(UnitClass("party2")))
        SIM_MEASURE_SECRET({"Map"}, "ShouldUnitIdentityBeSecret",false,"party2")
        assert(not C_Secrets.ShouldUnitIdentityBeSecret("party2"))
        SIM_MEASURE_SECRET({"Map"}, "SecretWhenUnitIdentityRestricted",true,"target")
        SIM_MEASURE_SECRET({"Map"}, "ShouldUnitIdentityBeSecret",true,"target")
        assert(C_Secrets.ShouldUnitIdentityBeSecret("target") and issecretvalue(UnitClass("target")))
        unknown(UnitClass,"party1")
        assert(select('#',UnitGUID("party1"))==0)
        assert(not pcall(SIM_MEASURE_SECRET,{"Map"},"SecretWhenUnitIdentityRestricted",false,"target"))
        unknown(C_Secrets.ShouldUnitIdentityBeSecret,"player")
        unknown(UnitGUID,"player")
        SIM_RESTRICT(K.Encounter,true)
        unknown(C_Secrets.ShouldCooldownsBeSecret)
        SIM_MEASURE_SECRET({"Encounter","Map"}, "ShouldCooldownsBeSecret",false)
        assert(not C_Secrets.ShouldCooldownsBeSecret())
        SIM_RESTRICT(K.Encounter,false)
        assert(C_Secrets.ShouldCooldownsBeSecret())
        SIM_RESTRICT(K.Map,false)
        assert(not issecretvalue(C_Spell.GetSpellCooldown(1).duration))
        assert(issecretvalue(cd.duration))
        f:RegisterEvent("UNIT_IN_RANGE_UPDATE")
        f:SetScript("OnEvent",function(_,_,unit,inRange)
            assert(issecretvalue(unit) and issecretvalue(inRange))
            assert(not pcall(function() return not inRange end))
            count=count+1
        end)
        FIRE("UNIT_IN_RANGE_UPDATE","party1",false)
        assert(count==13)
        f:RegisterEvent("CHAT_MSG_SAY")
        f:SetScript("OnEvent",function(_,_,text,author,language)
            assert(issecretvalue(text) and issecretvalue(author) and language=="Common")
            count=count+1
        end)
        SIM_RESTRICT(K.Chat,true)
        SIM_MEASURE_SECRET({"Chat"}, "SecretInChatMessagingLockdown",true,"hi","name","Common")
        FIRE("CHAT_MSG_SAY","hi","name","Common")
        assert(count==14)
    "#)?;
    sim.combat(true)?;
    sim.exec("assert(InCombatLockdown() and C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.Combat))")?;
    sim.combat(false)
}

#[test]
fn secret_widgets() -> Result<()> {
    simulator().exec(r#"
        local function refused(name,...)
            local ok,err=pcall(...)
            assert(not ok and err:find(name.." cannot accept a secret argument",1,true),err)
        end
        local bar=CreateFrame("StatusBar",nil,UIParent)
        bar:SetSize(50,30)
        bar:SetPoint("CENTER")
        local hp=UnitHealth("player")
        assert(issecretvalue(hp))
        bar:SetMinMaxValues(0,hp)
        bar:SetValue(hp)
        assert(issecretvalue(bar:GetValue()))
        local ok,err=pcall(bar.SetValue,bar,1,secretwrap(0))
        assert(not ok and err:find("SetValue argument 2 must never be secret"),err)
        local button=CreateFrame("Button")
        refused("Click",button.Click,button,secretwrap("LeftButton"))
        refused("Click",SIM_SECURE,button.Click,button,secretwrap("LeftButton"))
        local slider=CreateFrame("Slider")
        refused("SetValue",slider.SetValue,slider,hp)
        local box=CreateFrame("CheckButton")
        assert(box:IsObjectType("Button") and box:IsObjectType("Frame"))
        refused("Click",box.Click,box,secretwrap("LeftButton"))
        refused("SetChecked",box.SetChecked,box,secretwrap(false))
        local line=bar:CreateLine()
        assert(not line:IsObjectType("Frame"))
        SIM_SECRET_ANCHOR(line,true)
        assert(issecretvalue(line:GetSize()))
        local label=bar:CreateFontString()
        label:SetText(hp)
        assert(issecretvalue(label:GetText()))
        refused("SetWidth",bar.SetWidth,bar,hp)
        SIM_SECURE(bar.SetWidth,bar,secretwrap(80))
        assert(bar:GetWidth()==80)
        refused("UnitExists",UnitExists,secretwrap("player"))
        refused("GetAtlasInfo",C_Texture.GetAtlasInfo,secretwrap("atlas"))
        SIM_RESTRICT(Enum.AddOnRestrictionType.Combat,true)
        assert(not bar:IsAnchoringSecret() and not issecretvalue(bar:GetWidth()))
        SIM_SECRET_ANCHOR(bar,true)
        assert(bar:IsAnchoringSecret())
        for _,method in ipairs({"GetRect","GetCenter","GetSize","GetWidth","GetRight","GetPoint","IsMouseOver"}) do
            local values={bar[method](bar)}
            assert(#values>0,method)
            for _,v in ipairs(values) do assert(issecretvalue(v),method) end
        end
        assert(not issecretvalue(UIParent:GetSize()))
        SIM_SECRET_ANCHOR(bar,false)
        assert(bar:GetWidth()==80)
    "#)
}

#[test]
fn strict_51_and_host_extensions() -> Result<()> {
    let mut sim = simulator();
    sim.exec(r#"
 assert(_VERSION=="Lua 5.1")
 local env={answer=42}
 local f=assert(loadstring("return answer"))
 setfenv(f,env)
 assert(getfenv(f)==env and f()==42 and debug.getinfo(f).what=="main" and debug.getinfo(function() end).what=="Lua")
 assert(type(newproxy(true))=="userdata")
 assert(loadstring(string.dump(function() return 5 end))()==5)
 for _,mode in ipairs({"k","v","kv"}) do
    local t=setmetatable({},{__mode=mode})
    if mode~="v" then t[{}]=true end
    if mode~="k" then t[1]={} end
    collectgarbage() collectgarbage()
    assert(not next(t))
 end
 local c=coroutine.create(function() coroutine.yield("ok") return pcall(coroutine.yield) end)
 assert(select(2,coroutine.resume(c))=="ok")
 local done,ok,err=coroutine.resume(c)
 assert(done and not ok and err:find("yield") and coroutine.status(c)=="dead")
 local co=coroutine.create(function() string.gsub("a",".",coroutine.yield) end)
 local res,why=coroutine.resume(co)
 assert(not res and why:match("yield"))
 assert(bit.bxor(7,3)==4 and bit.band(12,6)==4 and bit.bor(2,8)==10)
 assert(bit.bnot(0)==4294967295 and bit.rshift(-1,31)==1 and bit.lshift(1,31)==2147483648)
 local a,b,c=strsplit(",","a,,b,c",3)
 assert(a=="a" and b=="" and c=="b,c")
 assert(strtrim(strjoin(":",unpack({" hello","world "})))=="hello:world")
 local x={} tinsert(x,7) assert(tremove(x)==7 and next(wipe({one=1}))==nil)
 "#)
}

#[test]
fn canonical_handles_events_timer_hooks_and_geometry() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
 local a=CreateFrame("Frame","Parent",UIParent)
 a:SetPoint("CENTER") a:SetSize(120,40)
 local f=CreateFrame("Button",nil,a)
 a.label=f:CreateFontString()
 f:SetAllPoints()
 a.label:SetPoint("CENTER") a.label:SetText("Hello")
 assert(type(a)=="userdata" and f:GetParent()==Parent and f:GetParent().label==a.label)
 assert(f:GetLeft()==580 and f:GetRight()==700 and f:GetBottom()==380 and f:GetTop()==420)
 assert(f:GetWidth()==120 and f:GetHeight()==40 and a.label:GetStringWidth()>0)
 f:ClearAllPoints() assert(f:GetPoint()==nil)
 f:SetPoint("TOPLEFT","Parent","TOPLEFT",3,0)
 f:SetPoint("TOPLEFT",a,1,-2)
 f:SetPoint("RIGHT",-5,0)
 f:SetHeight(10)
 assert(f:GetNumPoints()==2 and f:GetWidth()==114 and f:GetTop()==418)
 assert(select(2,f:GetPoint())==a and f:GetHeight()==10)
 trace=""
 f:SetScript("OnEvent",function(self,event,k) trace=trace..event..k self:UnregisterEvent(event) end)
 f:RegisterEvent("TEST")
 f:HookScript("OnEvent",function() trace=trace.."H" end)
 f:SetScript("OnUpdate",function(self,dt) trace=trace.."U" self:SetScript("OnUpdate",nil) end)
 f:SetScript("OnHide",function() trace=trace.."X" end)
 C_Timer.After(0.25,function() trace=trace.."T" end)
 C_Timer.NewTicker(0.25,function(t) trace=trace.."K" t:Cancel() end)
 "#,
    )?;
    sim.event("TEST", 1)?;
    sim.event("TEST", 2)?;
    sim.tick(0.25)?;
    sim.tick(0.25)?;
    sim.exec(
        r#"Parent:Hide() local f=Parent:GetChildren()
 assert(f:IsShown() and not f:IsVisible() and trace=="TEST1HUTKX",trace)
 f:SetParent(UIParent) assert(f:IsVisible() and Parent:GetNumChildren()==0)
 "#,
    )
}

#[test]
fn auction_posts_complete_once_per_listing_without_confirmation() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
        SetBag(0, 16, {{id=8170,count=20},{id=14047,count=1}})
        local f=CreateFrame("Frame")
        f:RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED")
        receipts={}
        f:SetScript("OnEvent", function(_, _, id) table.insert(receipts,id) end)
        local leather=ItemLocation:CreateFromBagAndSlot(0,1)
        local cloth=ItemLocation:CreateFromBagAndSlot(0,2)
        assert(C_AuctionHouse.PostCommodity(leather,1,20,1400)==false)
        assert(C_AuctionHouse.PostItem(cloth,2,1,100,200)==false)
        assert(#receipts==0)
        "#,
    )?;
    sim.tick(1. / 60.)?;
    sim.exec("assert(#receipts==2 and receipts[1]~=receipts[2])")
}

#[test]
fn action_button_cooldowns_and_texture_ids() -> Result<()> {
    simulator().exec(
        r#"
        local button=CreateFrame("Button",nil,UIParent,"ActionButtonTemplate")
        assert(button.cooldown and button.chargeCooldown and button.cooldown~=button.chargeCooldown)
        for _,cd in ipairs({button.cooldown,button.chargeCooldown}) do
            assert(cd:IsObjectType("Cooldown") and cd:IsObjectType("Frame"))
            cd:SetSwipeColor(0,0,0)
            cd:SetDrawEdge(false)
            cd:Clear()
            assert(not cd:IsShown())
        end
        local icon=button.icon
        icon:SetTexture(134256)
        assert(icon:GetTextureFileID()==134256)
        icon:SetTexture("Interface/Icons/INV_Gizmo_02")
        assert(icon:GetTextureFileID()==nil)
        "#,
    )
}

#[test]
fn combat_and_hardware_boundaries() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
 local f=CreateFrame("Button","Secure",UIParent,"SecureActionButtonTemplate")
 f:SetSize(100,50) f:SetPoint("CENTER")
 f:SetAttribute("type","macro") f:SetAttribute("macrotext","/run ran=(ran or 0)+1")
 f:SetScript("PostClick",function() posts=(posts or 0)+1 clicked=IsHardwareEvent() end)
 RegisterStateDriver(f,"fight","[combat,harm] hostile; [help][combat] combat; free")
 f:Click()
 assert(posts==1 and not ran and SIM_REFUSED[#SIM_REFUSED]=="press: Secure macro")
 assert(not CreateFrame("Frame",nil,nil,"NotSecureFrameTemplate"):IsProtected())
 "#,
    )?;
    sim.combat(true)?;
    sim.exec(
        r#"assert(Secure:GetAttribute("state-fight")=="combat")
 for _,fn in ipairs({UnregisterStateDriver,Secure.Hide,Secure.ClearAllPoints,Secure.SetWidth,Secure.SetParent,Secure.Disable}) do
    local before=#SIM_REFUSED
    fn(Secure,1)
    assert(#SIM_REFUSED==before+1 and SIM_REFUSED[#SIM_REFUSED]:find("^ADDON_ACTION_BLOCKED"))
 end
 assert(Secure:IsShown() and Secure:IsEnabled())"#,
    )?;
    sim.click(640., 400., "LeftButton")?;
    sim.combat(false)?;
    sim.exec(
        r#"assert(clicked and ran==1 and posts==2 and not IsHardwareEvent() and Secure:GetAttribute("state-fight")=="free")
 Secure:Hide()"#,
    )
}

#[test]
fn secure_group_boundaries() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
        local holder = CreateFrame("Frame")
        local cell = CreateFrame("Button","Cell",holder,"SecureUnitButtonTemplate")
        cell:SetPoint("CENTER",holder)
        local picture = holder:CreateTexture("Picture")
        local label = holder:CreateFontString()
        assert(holder:IsObjectType("Region") and picture:IsObjectType("Region") and not picture:IsObjectType("Frame"))
        local function refused(fn,...)
            local ok,err = pcall(fn,...)
            assert(not ok and err:find("Cannot anchor protected frames to regions",1,true))
        end
        refused(cell.SetPoint,cell,"CENTER","Picture")
        refused(holder.SetAllPoints,holder,label)
        assert(select(2,cell:GetPoint())==holder and holder:GetNumPoints()==0)
        CreateFrame("Frame",nil,holder):SetAllPoints(picture)
        label:SetPoint("LEFT",picture,"RIGHT")
        local other = CreateFrame("Frame")
        assert(not other:IsProtected())
        cell:SetAllPoints(other)
        refused(other.SetPoint,other,"LEFT",picture)
        cell:ClearAllPoints()
        assert(not other:IsProtected())
        cell:SetParent(other)
        assert(not holder:IsProtected() and other:IsProtected())
        cell:SetParent(holder)
        assert(holder:IsProtected() and not other:IsProtected())

        cell:SetAttribute("*type1","target")
        cell:SetAttribute("unit","party1")
        RegisterUnitWatch(cell)
        assert(UnitWatchRegistered(cell) and not cell:IsShown() and cell:GetAttribute("statehidden"))
        cell:SetAttribute("unit","player")
        assert(cell:IsShown())
        cell:SetAttribute("unit","party1")
        cell:SetScript("OnShow",function() assert(not issecure()) end)
        local state = CreateFrame("Frame","State",nil,"SecureHandlerStateTemplate")
        state:SetAttribute("unit","target")
        RegisterUnitWatch(state,true)
        assert(state:GetAttribute("state-unitexists")==false and state:IsShown())
        RegisterStateDriver(state,"mode","[combat,group:party] party; [group:raid] raid; [nogroup] solo; other")
        assert(state:GetAttribute("state-mode")=="solo")
        RegisterStateDriver(state,"last","[nocombat] free")
        RegisterStateDriver(state,"current","[nocombat] free; nil")
        assert(state:GetAttribute("state-last")=="free" and state:GetAttribute("state-current")=="free")
        assert(SecureCmdOptionParse("[@player,exists][nohelp][vehicleui] yes; no")=="no")
        local macro=CreateFrame("Button","Relay",nil,"SecureActionButtonTemplate")
        macro:SetAttribute("type","macro")
        macro:SetAttribute("macrotext","/click Relay\n/click [group:party] Cell")
        "#,
    )?;
    sim.combat(true)?;
    sim.exec(
        r#"
        assert(State:GetAttribute("state-last")=="free" and State:GetAttribute("state-current")==nil)
        local plain = CreateFrame("Frame")
        plain:SetAttribute("unit","party1")
        RegisterUnitWatch(plain)
        assert(UnitWatchRegistered(plain) and not plain:IsShown())
        UnregisterUnitWatch(plain)
        assert(not UnitWatchRegistered(plain))
        UnregisterUnitWatch(Cell)
        assert(UnitWatchRegistered(Cell) and SIM_REFUSED[#SIM_REFUSED]=="ADDON_ACTION_BLOCKED: UnregisterUnitWatch()")
        RegisterUnitWatch(Cell,true)
        assert(SIM_REFUSED[#SIM_REFUSED]=="ADDON_ACTION_BLOCKED: RegisterUnitWatch()")
        SetRoster("party",{1,2})
        assert(Cell:IsShown() and State:GetAttribute("state-mode")=="party")
        Cell:Click()
        assert(not UnitExists("target") and SIM_REFUSED[#SIM_REFUSED]=="press: Cell target")
        Cell:Hide()
        assert(Cell:IsShown() and SIM_REFUSED[#SIM_REFUSED]:find("ADDON_ACTION_BLOCKED"))
        "#,
    )?;
    sim.pad("Relay", false)?;
    sim.exec(
        r#"
        SIM_MEASURE_SECRET({"Combat"},"SecretWhenUnitComparisonRestricted",false,"target","party1")
        assert(UnitIsUnit("target","party1") and State:GetAttribute("state-unitexists"))
        SetRoster("raid",{1},{2})
        assert(State:GetAttribute("state-mode")=="raid" and not Cell:IsShown())
        "#,
    )?;
    sim.combat(false)?;
    sim.exec("UnregisterUnitWatch(Cell) SetRoster('party',{1,2}) assert(not Cell:IsShown())")
}

#[test]
fn secure_group_aura_slots() -> Result<()> {
    simulator().exec(r#"
        local a=CreateFrame("AuraContainer",nil,UIParent,"CustomAuraContainerTemplate")
        local saved, size
        local function denied(fn,...)
            local ok,err=pcall(fn,...)
            assert(not ok and err:find("Attempt to access forbidden object",1,true),err)
        end
        local function initialize(slot)
            assert(not issecure() and slot:GetParent()==a and slot:IsObjectType("Button"))
            if saved then denied(size,saved,8,8) end
            saved,size=slot,slot.SetSize
            slot:SetSize(12,12)
            local texture=slot:CreateTexture()
            slot:AddDispelTypeTexture(texture,{style=Enum.CustomAuraButtonDispelTypeTextureStyle.Border})
            local t,opts=slot:GetDispelTypeTexture(1)
            assert(t==texture and opts.style==0)
        end
        SIM_SECURE(a.AddAuraGroup,a,"test","HARMFUL",{maxFrameCount=1,initializeFrame=initialize})
        assert(a:GetAuraGroupFrameCount("test")==10 and saved==a:GetAuraGroupFrame("test",10))
        denied(saved.IsForbidden,saved)
        denied(saved.GetDispelTypeTextureCount,saved)
        denied(UIParent.GetName,saved)
        denied(size,saved,8,8)
        denied(saved.SetPoint,saved,"CENTER")
        local ok,err=pcall(a.AddAuraGroup,a,"fail","HELPFUL",{initializeFrame=function(slot)
            saved=slot
            error("initializer failed")
        end})
        assert(not ok and err:find("initializer failed") and not a:HasAuraGroup("fail"))
        denied(saved.Show,saved)
        SIM_RESTRICT(Enum.AddOnRestrictionType.Combat,true)
        a:SetUnit("pet")
        assert(a:GetUnit()=="pet" and #SIM_REFUSED==0)
    "#)
}

#[test]
fn secure_group_cursor() -> Result<()> {
    use wowsim_core::{lua_ffi as ffi, record, vm::PushArgs};

    struct Addon<'a>(&'a str);
    impl PushArgs for Addon<'_> {
        unsafe fn push(self, l: *mut ffi::lua_State) -> i32 {
            unsafe {
                ffi::push_str(l, self.0);
                ffi::lua_getfield(l, ffi::LUA_GLOBALSINDEX, c"ns".as_ptr());
            }
            2
        }
    }

    fn press(sim: &mut Simulator, direction: &str, cell: &str) -> Result<()> {
        let key = format!("PADD{direction}");
        sim.pad(&key, true)?;
        sim.exec(&format!("selected(SimpleControllerGroup{cell})"))?;
        sim.pad(&key, false)
    }

    let mut sim = simulator();
    sim.exec(r#"
        for _,name in ipairs({"CompactPartyFrame","CompactRaidFrameContainer","PartyFrame"}) do
            local holder=CreateFrame("Frame",name,UIParent)
            local cell=CreateFrame("Button",nil,holder,"CompactUnitFrameTemplate")
            cell.selectionHighlight=cell:CreateTexture()
            cell.readyCheckIcon=cell:CreateTexture()
        end
        for _,name in ipairs({"BuffFrame","CompactRaidFrameManager"}) do
            local f=CreateFrame("Frame",name,UIParent)
            f.footer=CreateFrame("Frame",nil,f)
            f.footer.bindings={}
        end
    "#)?;
    // Take the client's taint snapshot before loading the controller suite.
    sim.boot_with(&temp::Temp::new("group").0, &[], 0, None)?;
    let root = wowsim_core::offline::addon();
    let toc = record::read_to_string(root.join("SimpleController_Group/SimpleController_Group.toc"))?;
    for (addon, files) in [
        ("SimpleController", vec!["Core.lua".into(), "Keys.lua".into()]),
        ("SimpleController_Bars", vec!["Model.lua".into(), "API.lua".into()]),
        ("SimpleController_Group", wowsim_core::boot::parse(&toc).files),
    ] {
        sim.exec("ns={}")?;
        for file in files {
            sim.call_file(&root.join(addon).join(&file), &format!("@{addon}/{file}"), Addon(addon))?;
        }
        sim.exec(&format!("{addon} = ns"))?;
    }
    sim.exec(
        r#"
        local bars = SimpleController_Bars
        bar = GamepadMainActionBarFramePageUnitFriendlyTargetingActionBar
        bar:SetFrameLevel(bars.ACTIVE_LEVEL)
        local keys = CreateFrame("Frame",nil,UIParent,"SecureHandlerBaseTemplate")
        keys:SetAttribute("cb-step",SimpleController.STEP)
        keys:SetAttribute("cb-pick",SimpleController.PICK)
        keys:SetAttribute("cb-hear",bars.HEAR)
        keys:SetAttribute("cb-count",0)
        keys:SetAttribute("cb-kinds","s")
        keys:SetFrameRef("shows1",bar)
        bars.OnGroupCursor(function(f) keys:SetFrameRef("group",f) end)
        local consume = CreateFrame("Button","Consume")
        consume:SetScript("OnClick",function() used=(used or 0)+1 end)
        for i=1,4 do
            local b=CreateFrame("Button",SimpleController.KEYS[i],UIParent,"SecureActionButtonTemplate")
            b:RegisterForClicks("AnyDown","AnyUp")
            b:SetAttribute("type","macro")
            b:SetAttribute("cb-friendly",1)
            b:SetAttribute("cb-consume","/click Consume LeftButton")
            b:SetFrameRef("bar1",bar)
            b:SetFrameRef("keys",keys)
            SecureHandlerWrapScript(b,"OnClick",keys,bars.FireSnippet(i,1))
        end
        "#,
    )?;
    sim.exec_named(include_str!("group.lua"), "@group.lua")?;
    sim.exec(
        r#"
        visible(0,0)
        SetRoster("raid",{1,2,3})
        visible(0,3)
        SetRoster("raid",{1,4,2,3})
        visible(0,4)
        SetRoster("party",{1,2,3})
        visible(3,0)
        SetGroupLeader("player")
        crown("player")
        local heal=SimpleControllerGroupParty1.healAbsorb
        heal:SetValue(heal:GetWidth())
        assert(heal:GetStatusBarTexture():GetRight()==heal:GetRight())
        bar:Show()
        "#,
    )?;
    sim.tick(2.1)?;
    sim.exec("faded() clean()")?;
    press(&mut sim, "DOWN", "Party1")?;
    sim.combat(true)?;
    press(&mut sim, "DOWN", "Party2")?;
    sim.exec(
        r#"
        SetGroupLeader("party1")
        crown("party1")
        SetRoster("party",{1,3,2,4,5})
        visible(5,0)
        crown("party2")
        assert(UnitIsUnit("target","party2"))
        SetRoster("party",{1,3})
        visible(2,0)
        crown()
        SetRoster("raid",{2,1,3,4,5},{6})
        visible(0,6)
        SetGroupLeader("raid6")
        crown("raid6")
        assert(UnitIsUnit("player","raid2") and GetNumGroupMembers()==6)
        "#,
    )?;
    press(&mut sim, "RIGHT", "Raid1")?;
    press(&mut sim, "DOWN", "Raid6")?;
    press(&mut sim, "UP", "Raid1")?;
    press(&mut sim, "LEFT", "Raid5")?;
    sim.exec(r#"
        SetVehicleUI("player",true,true)
        vehicle(2,"raidpet2","raid2")
        SetGroupLeader("raid2")
        crown("raid2")
    "#)?;
    press(&mut sim, "RIGHT", "Raid1")?;
    press(&mut sim, "RIGHT", "Raid2")?;
    sim.exec(
        r#"
        SIM_SECURE(bar.Hide,bar)
        assert(not SimpleControllerGroupRing:IsVisible() and UnitIsUnit("target","player") and SmartNavigation:GetAlpha()==1)
        "#,
    )?;
    sim.pad("SimpleControllerGroupRaid2", false)?;
    sim.exec(
        r#"
        assert(UnitIsUnit("target","pet") and not UnitIsUnit("target","player"))
        vehicle(2,"raidpet2","raid2")
        roster(40)
        visible(0,40)
        vehicle(1,"raidpet1","raid1")
        "#,
    )?;
    sim.combat(false)?;
    sim.exec(r#"
        vehicle(1,"raidpet1","raidpet1")
        SetVehicleUI("player",false)
        vehicle(1,"raid1","raid1")
        clean()
        SetRoster()
        visible(0,0)
        SetRoster("party",{1,2})
        visible(2,0)
        SetGroupLeader("player")
        crown("player")

        SIM_RESTRICT(K.Map,true)
        SetRoster("party",{1,2,3,4,5})
        visible(5,0)
        crown()
        bar:Show()
    "#)?;
    press(&mut sim, "DOWN", "Party1")?;
    sim.exec("SIM_RESTRICT(K.Encounter,true)")?;
    sim.combat(true)?;
    sim.exec("repaint(5,0,'party1')")?;
    press(&mut sim, "DOWN", "Party2")?;
    sim.exec("clean()")?;
    sim.combat(false)?;
    sim.exec(r#"
        SIM_RESTRICT(K.Encounter,false)
        SetRoster()
        visible(0,0)
        SIM_RESTRICT(K.Map,false)
        SIM_RESTRICT(K.PvPMatch,true)
        roster(40)
        visible(0,40)
    "#)?;
    sim.combat(true)?;
    sim.exec("repaint(0,40,'raid40')")?;
    press(&mut sim, "RIGHT", "Raid1")?;
    press(&mut sim, "UP", "Raid36")?;
    press(&mut sim, "LEFT", "Raid40")?;
    sim.exec("roster(nil) visible(0,39)")?;
    press(&mut sim, "RIGHT", "Raid1")?;
    sim.exec("roster(41) visible(0,40)")?;
    press(&mut sim, "LEFT", "Raid5")?;
    press(&mut sim, "UP", "Raid40")?;
    sim.tick(2.1)?;
    sim.exec(
        r#"
        SIM_SECURE(function() assert(SimpleControllerGroupRaid40.name:GetText()=="Player41") end)
        SetRoster()
        visible(0,0)
        clean()
        "#,
    )?;
    sim.combat(false)?;
    sim.exec("SIM_RESTRICT(K.PvPMatch,false) SetRoster('party',{1,2}) visible(2,0) clean()")
}

#[test]
fn companion_pages_and_real_taint_audit() -> Result<()> {
    let mut tree = tree();
    let build = wowsim_core::installation::build().unwrap();
    tree.world.maps = wowsim_core::installation::load_maps(
        &wowsim_core::installation::gamedata(&build.version).unwrap(),
    )
    .unwrap();
    let mut sim = wowsim_core::pack::simulator(tree, Assets::default(), &[])?;
    wowsim_core::offline::public_player(&mut sim)?;
    let names = sim.boot(&std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon"))?;
    assert!(names.contains(&"Harvest_Checklist".into()));
    assert!(names.contains(&"WowCompanion_Window".into()));
    sim.exec_named(include_str!("../src/session.lua"), "@session.lua")?;
    sim.exec(
        r#"
 assert(C_AddOns.IsAddOnLoaded("WowCompanion_Travel"))
 local w=assert(WC.Companion.window())
 for n,p in pairs(w.pages) do assert(not p.failed,p.failed) end
 Navigate("compendium:home")
 assert(w:IsVisible())
 Resize("medium")
 "#,
    )?;
    let assets = sim.assets_rc();
    let mut renderer = Renderer::new(&assets, 1280, 800);
    for label in ["Home", "No messages yet"] {
        if label != "Home" {
            sim.exec(r#"Navigate("chat")"#)?;
        }
        sim.exec("WaitSettled(0.016, 600)")?;
        sim.tree_mut().solve();
        sim.exec(
            r#"local l,b,w,h=WowCompanionLog:GetRect()
 assert(l==260 and b==140 and w==760 and h==520)
 for _,problem in ipairs(WC.Problems()) do error(problem.text) end"#,
        )?;
        let tree = sim.tree();
        assert!(
            tree.widgets().any(|(_, w)| w.kind == Kind::FontString
                && w.solved().visible
                && w.spec().text.value.contains(label)),
            "{label}"
        );
        assert!(
            renderer
                .render(tree)
                .chunks_exact(4)
                .any(|p| p != [14, 15, 18, 255])
        );
    }
    let clean = taint::clean(&mut sim)?;
    sim.exec("C_Sound.probe=true GamepadMode.FrameControlsManager.probe=true")?;
    let after = taint::writes(&mut sim)?;
    assert_eq!(after.len(), clean.len() + 2, "{after:?}");
    for path in ["C_Sound.probe", "GamepadMode.FrameControlsManager.probe"] {
        assert!(after.iter().any(|h| h.ends_with(&format!("\t{path}"))), "{path}: {after:?}");
    }
    sim.exec("UIParent.probeField = true")?;
    let after = taint::writes(&mut sim)?;
    assert_eq!(after.len(), clean.len() + 3, "{after:?}");
    assert!(after.contains(&"Addon\tUIParent.probeField".to_string()), "{after:?}");
    Ok(())
}

/// The measured combat cases (docs/taint-model.md, docs/game-code-rules.md), each refused case with
/// its accepted control.
#[test]
fn measured_combat_cases() -> Result<()> {
    let mut sim = simulator();
    sim.exec_named(include_str!("security_cases.lua"), "@security_cases.lua")?;
    sim.exec("cases(false)")?;
    sim.combat(true)?;
    sim.exec("cases(true)")?;
    sim.combat(false)?;
    sim.exec("cases(false)")
}

/// security.lua's protected templates are exactly those Blizzard's XML marks protected="true",
/// directly or through what they inherit (docs/wow-ui-source, the pinned revision).
#[test]
fn protected_templates_follow_blizzards_xml() {
    use std::collections::{BTreeMap, BTreeSet};
    let ui = wowsim_core::pack::ui::source().unwrap();
    fn attr<'a>(tag: &'a str, name: &str) -> Option<&'a str> {
        let at = tag.find(&format!(" {name}=\""))? + name.len() + 3;
        tag[at..].split('"').next()
    }
    let mut templates: BTreeMap<String, (Vec<String>, bool)> = BTreeMap::new();
    // the game's UI only: an addon whose TOC says `## AllowLoad: Glue` is the login screen's
    let mut dirs: Vec<std::path::PathBuf> = wowsim_core::record::read_dir(ui)
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|addon| {
            !wowsim_core::record::read_dir(addon).unwrap().any(|f| {
                let f = f.unwrap().path();
                f.extension().is_some_and(|e| e == "toc")
                    && String::from_utf8_lossy(&wowsim_core::record::read(&f).unwrap())
                        .lines()
                        .any(|l| l.trim().eq_ignore_ascii_case("## AllowLoad: Glue"))
            })
        })
        .collect();
    while let Some(dir) = dirs.pop() {
        for entry in wowsim_core::record::read_dir(dir).unwrap() {
            let path = entry.unwrap().path();
            if wowsim_core::record::is_dir(&path) {
                dirs.push(path);
            } else if path.extension().is_some_and(|e| e == "xml") {
                let text = String::from_utf8_lossy(&wowsim_core::record::read(&path).unwrap()).into_owned();
                for tag in text.split('<').skip(1).map(|t| t.split('>').next().unwrap_or("")) {
                    let tag = tag.replace(['\n', '\r', '\t'], " ");
                    if attr(&tag, "virtual") != Some("true") {
                        continue;
                    }
                    let Some(name) = attr(&tag, "name") else { continue };
                    let parents = attr(&tag, "inherits")
                        .map(|i| i.split(',').map(|p| p.trim().to_string()).collect())
                        .unwrap_or_default();
                    templates.insert(name.to_string(), (parents, attr(&tag, "protected") == Some("true")));
                }
            }
        }
    }
    let mut derived = BTreeSet::new();
    loop {
        let before = derived.len();
        for (name, (parents, own)) in &templates {
            if *own || parents.iter().any(|p| derived.contains(p.as_str())) {
                derived.insert(name.as_str());
            }
        }
        if derived.len() == before {
            break;
        }
    }
    let model = include_str!("../src/security.lua");
    let list = model.split("local PROTECTED_TEMPLATES = {}").nth(1).unwrap();
    let list = &list[list.find("[[").unwrap() + 2..list.find("]]").unwrap()];
    let listed: BTreeSet<&str> = list.split_whitespace().collect();
    assert_eq!(listed, derived);
}

/// The audit's queue keeps every table it took: once its head was taken, Lua 5.1's `#queue`
/// may name the empty front as the border, and a push there was never walked.
#[test]
fn taint_audit_walks_every_table_it_queues() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
 TaintProbe={}
 for i=1,300 do TaintProbe[i]={inner={mine=true}} end
 function issecurevariable(t,k)
    if k==nil then return t=="TaintProbe" end
    if k=="mine" then return false,"Probe" end
    return true
 end
 "#,
    )?;
    let audit = wowsim_core::record::read_to_string(
        &wowsim_core::offline::addon().join("WowCompanion_Agent/TaintAudit.lua"),
    )?;
    sim.exec(&audit)?;
    sim.exec("WowCompanion_TaintAudit.Start()")?;
    for _ in 0..10_000 {
        let done = sim.eval_json("return WowCompanion_TaintAudit.result.done", "@check", &Json::Null)?;
        if done == Json::Bool(true) {
            break;
        }
        sim.tick(0.016)?;
    }
    let result = sim.eval_json("return WowCompanion_TaintAudit.result", "@check", &Json::Null)?;
    assert_eq!(result["done"], Json::Bool(true));
    assert_eq!(result["count"], Json::from(300u64));
    Ok(())
}

#[test]
fn callbacks_can_register_earlier_frames_without_repeating_dispatch() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
 local a,b,c=CreateFrame("Frame"),CreateFrame("Frame"),CreateFrame("Frame")
 trace=""
 a:SetScript("OnEvent",function() trace=trace.."a" end)
 b:SetScript("OnEvent",function() trace=trace.."b" a:RegisterEvent("TEST") end)
 c:SetScript("OnEvent",function() trace=trace.."c" end)
 b:RegisterEvent("TEST")
 c:RegisterEvent("TEST")
 local slider=CreateFrame("Slider")
 slider:SetScript("OnValueChanged",function(self,v) assert(self:GetValue()==v) trace=trace..v end)
 slider:SetValue(1)
 slider:SetValue(1)
 "#,
    )?;
    sim.event("TEST", ())?;
    sim.event("TEST", ())?;
    sim.exec(r#"assert(trace=="1bcabc",trace)"#)
}

#[test]
fn recoloring_text_repaints_without_layout() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
        local f=UIParent:CreateFontString("Label")
        f:SetPoint("CENTER")
        f:SetText("A|cffff0000B|rC")
        f:SetTextColor(0,1,0)
    "#,
    )?;
    sim.tick(0.)?;
    let assets = sim.assets_rc();
    let mut renderer = Renderer::new(&assets, 1280, 800);
    let mut colors = vec![];
    for next in [false, true] {
        if next {
            sim.exec("Label:SetTextColor(0,0,1)")?;
        }
        assert!(!sim.tree_mut().solve());
        let mut channels = [false; 3];
        for p in renderer.render(sim.tree()).chunks_exact(4) {
            for i in 0..3 {
                channels[i] |= p[i] == 255;
            }
        }
        colors.push(channels);
    }
    assert_eq!(colors, [[true, true, false], [true, false, true]]);
    Ok(())
}

#[test]
fn backdrop_metamethod_reentry_and_zero_text_scale() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
        local f = CreateFrame("Frame", nil, UIParent)
        f:SetSize(40, 20)
        local bg = setmetatable({}, {
            __index = function(_, k)
                assert(f:GetWidth() == 40)
                if k == "edgeSize" then
                    f:SetHeight(24)
                    return 8
                end
            end,
        })
        f:SetBackdrop(bg)
        assert(f:GetHeight() == 24)
        local label = f:CreateFontString()
        label:SetPoint("CENTER")
        label:SetText("Hello")
        label:SetTextScale(0)
        assert(label:GetStringWidth() == 0 and label:GetStringHeight() == 0)
    "#,
    )
}

#[test]
fn ambiguous_map_bounds_keep_the_parent() -> Result<()> {
    let font = ab_glyph::FontArc::try_from_vec(
        wowsim_core::record::read(
            &wowsim_core::offline::addon().join("WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf"),
        )
        .unwrap(),
    )
    .unwrap();
    let mut tree = Tree::new(100, 100, Fonts::new(font));
    for (id, parent, left, right) in [(1, 0, 100., 0.), (2, 1, 100., 30.), (3, 1, 60., 0.)] {
        tree.world.maps.insert(
            id,
            Map {
                name: id.to_string(),
                kind: 3,
                parent,
                bounds: Some((1, [left, right, 0., 100.])),
            },
        );
    }
    let mut sim = wowsim_core::pack::simulator(tree, Assets::default(), &[])?;
    sim.exec(
        r#"
        local at=C_Map.GetMapInfoAtPosition
        assert(at(1,.2,.5).mapID==2)
        assert(at(1,.5,.5).mapID==1)
        assert(at(1,.8,.5).mapID==3)
    "#,
    )
}

#[test]
fn hardware_edges_drag_wheel_and_editing() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
        events={}
        local function record(_,s) events[#events+1]=s end
        f=CreateFrame("EditBox",nil,UIParent)
        f:SetSize(120,60)
        f:SetPoint("BOTTOMLEFT")
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnMouseDown",record)
        f:SetScript("OnMouseUp",record)
        f:SetScript("OnMouseWheel",record)
        f:SetScript("OnDragStart",record)
        f:SetScript("OnDragStop",function() record(nil,"stop") end)
        f:SetScript("OnKeyDown",record)
        f:SetScript("OnClick",function() record(nil,"click") end)
    "#,
    )?;
    sim.click(20., 20., "RightButton")?;
    for action in ["down", "move", "up", "wheel"] {
        sim.mouse(30., 25., "LeftButton", action, -1)?;
    }
    sim.key("A", "a")?;
    sim.key("B", "b")?;
    sim.key("BACKSPACE", "")?;
    sim.exec(
        r#"
        assert(f:GetText()=="a",f:GetText())
        local log=table.concat(events,",")
        assert(log=="RightButton,RightButton,click,LeftButton,LeftButton,stop,LeftButton,-1,A,B,BACKSPACE",log)
    "#,
    )
}

#[test]
fn setting_controls_step_and_report_changes() -> Result<()> {
    simulator().exec(
        r#"
        local s=CreateFrame("Frame",nil,UIParent,"MinimalSliderWithSteppersTemplate")
        s:Init(4,0,10,5)
        local values={}
        s:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_,v)
            table.insert(values,v)
        end,s)
        s:OnStepperClicked(true)
        s:OnStepperClicked(false)
        assert(values[1]==6 and values[2]==4)
        local f=CreateFrame("Frame",nil,UIParent,"Metal2DropdownWithSteppersAndLabelTemplate")
        local d=f.Dropdown
        local at,paint=1,0
        d:RegisterCallback(DropdownButtonMixin.Event.OnUpdate,function() paint=paint+1 end,d)
        d:SetupMenu(function(_,root)
            for i=1,3 do
                root:CreateRadio(tostring(i),function(v) return at==v end,function(v)
                    at=v
                    d:SignalUpdate()
                end,i)
            end
        end)
        f.IncrementButton:Click()
        assert(at==2 and paint==1)
        f.DecrementButton:Click()
        f.DecrementButton:Click()
        assert(at==1 and paint==2)
    "#,
    )
}

#[test]
fn full_companion_boot_arena_restore_is_byte_exact() -> Result<()> {
    let mut full = simulator();
    wowsim_core::offline::public_player(&mut full)?;
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
    full.boot(&root)?;
    full.exec_named(include_str!("../src/session.lua"), "@session.lua")?;
    let snap = full.snapshot();
    let widgets_before = full.tree().widgets().count();
    let gc_before = full.eval_json("return collectgarbage('count')", "@gc", &Json::Null)?;
    full.restore(&snap);

    full.exec(
        r#"
        C_Sound.probe = "taint"
        PLANTED_LEAK = 42
        Navigate("compendium:home")
        Resize("large")
    "#,
    )?;
    full.tick(0.5)?;
    assert!(full.tree().widgets().count() > widgets_before);

    full.restore(&snap);
    assert_eq!(full.tree().widgets().count(), widgets_before);
    assert_eq!(
        full.eval_json("return collectgarbage('count')", "@gc", &Json::Null)?,
        gc_before
    );
    full.restore(&snap);
    full.exec(
        r#"
        assert(PLANTED_LEAK == nil and C_Sound.probe == nil)
        assert(not WowCompanionLog or not WowCompanionLog:IsVisible())
    "#,
    )?;
    taint::clean(&mut full)?;
    // Exact repeatability without running GC on restore.
    let measure = r#"
        collectgarbage("stop")
        local b = collectgarbage("count")
        local function deep(n)
            if n == 0 then return { a = "str_" .. n, b = n } end
            local t = deep(n - 1)
            t[n] = "s" .. n
            return t
        end
        local _ = deep(120)
        local d = (collectgarbage("count") - b) * 1024
        collectgarbage("restart")
        return d
    "#;
    let mut allocs = Vec::new();
    for _ in 0..4 {
        full.restore(&snap);
        allocs.push(full.eval_json(measure, "@m", &Json::Null)?);
    }
    assert_eq!(allocs[0], allocs[1]);
    assert_eq!(allocs[1], allocs[2]);
    assert_eq!(allocs[2], allocs[3]);
    Ok(())
}

#[test]
fn lua_errors_through_rust_frames_unwind_cleanly() -> Result<()> {
    let mut sim = simulator();
    // Every compression kind (including 0, 1, 2, 9 and out-of-range values) must
    // return (false, message) cleanly across repeated calls without heap corruption.
    sim.exec(
        r#"
        local kinds = { -1, 0, 1, 2, 3, 4, 5, 9, 10, 42, 255 }
        for iter = 1, 50 do
            for _, k in ipairs(kinds) do
                local ok, err = pcall(C_EncodingUtil.DecompressString, "garbage", k)
                assert(ok == false, "expected error for kind " .. tostring(k))
                assert(type(err) == "string" and #err > 0, "expected error message for kind " .. tostring(k))
            end
        end
        -- Valid round-trip still works cleanly after error stress.
        for _, k in ipairs({ 0, 1, 2 }) do
            local packed = C_EncodingUtil.CompressString("hello world", k)
            assert(C_EncodingUtil.DecompressString(packed, k) == "hello world")
        end
        -- Metamethod error inside SetBackdrop unwinds cleanly.
        local f = CreateFrame("Frame", nil, UIParent)
        local bad = setmetatable({}, {
            __index = function() error("meta boom") end,
        })
        local ok, err = pcall(f.SetBackdrop, f, bad)
        assert(ok == false and type(err) == "string" and err:find("meta boom", 1, true), tostring(err))
    "#,
    )?;

    // Verify a Rust Drop value inside a host callback is dropped exactly once when a
    // Lua C API call inside that callback raises a Lua error (C++ exception unwind).
    use std::sync::atomic::{AtomicUsize, Ordering};
    use wowsim_core::lua_ffi as ffi;

    static DROPS: AtomicUsize = AtomicUsize::new(0);
    struct DropGuard;
    impl Drop for DropGuard {
        fn drop(&mut self) {
            DROPS.fetch_add(1, Ordering::SeqCst);
        }
    }

    unsafe extern "C-unwind" fn host_calls_erroring_index(l: *mut ffi::lua_State) -> std::ffi::c_int {
        unsafe {
            ffi::callback(l, |l| {
                let _guard = DropGuard;
                let _owned = vec![1u8; 256];
                ffi::lua_getfield(l, 1, c"boom".as_ptr());
                Ok(1)
            })
        }
    }

    unsafe {
        let l = sim.raw_state();
        ffi::set_field_cfunc(l, ffi::LUA_GLOBALSINDEX, c"HostIndex", host_calls_erroring_index);
    }
    DROPS.store(0, Ordering::SeqCst);
    sim.exec(
        r#"
        local bad = setmetatable({}, { __index = function() error("index boom") end })
        for i = 1, 10 do
            local ok, err = pcall(HostIndex, bad)
            assert(ok == false and type(err) == "string" and err:find("index boom", 1, true), tostring(err))
        end
    "#,
    )?;
    assert_eq!(DROPS.load(Ordering::SeqCst), 10);
    Ok(())
}

#[test]
fn forged_userdata_with_widget_metatable_is_refused() -> Result<()> {
    let mut sim = simulator();
    // 1. 0-byte newproxy() with widget handle metatable.
    sim.exec(
        r#"
        local u = newproxy()
        debug.setmetatable(u, getmetatable(UIParent))
        local ok, err = pcall(UIParent.SetAlpha, u, 0.5)
        assert(ok == false, "forged 0-byte proxy must fail")
        assert(type(err) == "string" and err:find("expected widget handle", 1, true), tostring(err))
    "#,
    )?;

    // 2. 8-byte forged userdata carrying UIParent's exact raw NodeId bits AND handle metatable.
    use wowsim_core::lua_ffi as ffi;
    unsafe {
        let l = sim.raw_state();
        ffi::lua_getfield(l, ffi::LUA_GLOBALSINDEX, c"UIParent".as_ptr());
        let real_bits = *(ffi::lua_touserdata(l, -1) as *const u64);
        let forged = ffi::lua_newuserdata(l, std::mem::size_of::<u64>()) as *mut u64;
        *forged = real_bits;
        assert_ne!(ffi::lua_getmetatable(l, -2), 0);
        ffi::lua_setmetatable(l, -2);
        ffi::lua_setfield(l, ffi::LUA_GLOBALSINDEX, c"ForgedWidget".as_ptr());
        ffi::lua_pop(l, 1);
    }
    sim.exec(
        r#"
        assert(getmetatable(ForgedWidget) == getmetatable(UIParent))
        local ok, err = pcall(UIParent.SetAlpha, ForgedWidget, 0.5)
        assert(ok == false, "forged 8-byte userdata with widget metatable must fail")
        assert(type(err) == "string" and err:find("expected widget handle", 1, true), tostring(err))
        assert(UIParent:GetAlpha() == 1)
    "#,
    )
}

#[test]
fn panicking_host_function_becomes_lua_error() -> Result<()> {
    use std::sync::atomic::{AtomicUsize, Ordering};
    use wowsim_core::lua_ffi as ffi;

    static PANIC_DROPS: AtomicUsize = AtomicUsize::new(0);
    struct DropGuard;
    impl Drop for DropGuard {
        fn drop(&mut self) {
            PANIC_DROPS.fetch_add(1, Ordering::SeqCst);
        }
    }

    unsafe extern "C-unwind" fn panicking_host(l: *mut ffi::lua_State) -> std::ffi::c_int {
        unsafe {
            ffi::callback(l, |_l| {
                let _guard = DropGuard;
                panic!("deliberate host panic");
            })
        }
    }

    let mut sim = simulator();
    unsafe {
        ffi::set_field_cfunc(
            sim.raw_state(),
            ffi::LUA_GLOBALSINDEX,
            c"PanicHost",
            panicking_host,
        );
    }
    PANIC_DROPS.store(0, Ordering::SeqCst);
    sim.exec(
        r#"
        local ok, err = pcall(PanicHost)
        assert(ok == false, "panicking host function must return false from pcall")
        assert(type(err) == "string" and err:find("deliberate host panic", 1, true), tostring(err))
        -- VM stays healthy after catching the host panic.
        assert(1 + 2 == 3)
    "#,
    )?;
    assert_eq!(PANIC_DROPS.load(Ordering::SeqCst), 1);
    Ok(())
}

// The order `pairs` visits tables keyed by objects a shared maker made and by frames CreateFrame made (the simulator's
// own Lua shim, the maker of every frame), after another file made `before` of each through the same makers: the order
// is the tables' own operations', never how many objects those makers made before.
fn order_after(before: u32) -> String {
    let mut sim = simulator();
    sim.exec_named("function MAKE() return {} end", "Maker.lua")
        .unwrap();
    sim.call_chunk_json(
        "local n = ... for _ = 1, n do local _ = MAKE() local _ = CreateFrame('Frame') end",
        "Other.lua",
        &serde_json::json!(before),
    )
    .unwrap();
    sim.eval_json(
        r#"
        local made, frames, seen = {}, {}, {}
        for i = 1, 40 do made[MAKE()] = i frames[CreateFrame("Frame")] = i end
        for _, i in pairs(made) do seen[#seen + 1] = i end
        for _, i in pairs(frames) do seen[#seen + 1] = i end
        return table.concat(seen, " ")
        "#,
        "Keys.lua",
        &serde_json::Value::Null,
    )
    .unwrap()
    .as_str()
    .unwrap()
    .to_owned()
}

#[test]
fn pairs_order_does_not_depend_on_objects_made_before() {
    let none = order_after(0);
    for before in [1, 7, 300] {
        assert_eq!(
            order_after(before),
            none,
            "after {before} made by the same makers in another file"
        );
    }
}

#[test]
fn extra_addon_folders_load_beside_root_and_reject_invalid_paths() -> Result<()> {
    let addon_root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let tmp = std::env::temp_dir().join(format!(
        "wowsim-extra-{}-{stamp}",
        std::process::id()
    ));
    let archive = tmp.join("Harvest_Archive");
    std::fs::create_dir_all(&archive)?;
    std::fs::write(
        archive.join("Harvest_Archive.toc"),
        "## Interface: 16001\n## Group: WowCompanion\nArchive.lua\n",
    )?;
    std::fs::write(
        archive.join("Archive.lua"),
        "HarvestArchiveDB = { format = 20, build = \"71427\" }\n",
    )?;

    let res = (|| -> Result<()> {
        let mut sim = simulator();
        wowsim_core::offline::public_player(&mut sim)?;
        let names = sim.boot_with(&addon_root, std::slice::from_ref(&archive), 1, None)?;
        let arch_pos = names
            .iter()
            .position(|n| n == "Harvest_Archive")
            .expect("Harvest_Archive loaded");
        let check_pos = names
            .iter()
            .position(|n| n == "Harvest_Checklist")
            .expect("Harvest_Checklist loaded");
        assert!(
            arch_pos < check_pos,
            "Harvest_Archive must load before Harvest_Checklist"
        );
        sim.exec(
            r#"
            assert(C_AddOns.IsAddOnLoaded("Harvest_Archive"))
            assert(HarvestArchiveDB and HarvestArchiveDB.build == "71427")
            SetBuildInfo("1.60.1", "71427")
            local v, b, _, iface = GetBuildInfo()
            assert(v == "1.60.1" and b == "71427" and iface == 16001)
        "#,
        )?;

        let missing = tmp.join("NoSuchAddon");
        std::fs::create_dir_all(&missing)?;
        let err = simulator()
            .boot_with(&addon_root, &[missing], 1, None)
            .unwrap_err()
            .to_string();
        assert!(err.contains("missing TOC"), "{err}");

        let dup = tmp.join("Harvest");
        std::fs::create_dir_all(&dup)?;
        std::fs::write(dup.join("Harvest.toc"), "## Interface: 16001\n")?;
        let err = simulator()
            .boot_with(&addon_root, &[dup], 1, None)
            .unwrap_err()
            .to_string();
        assert!(err.contains("duplicate addon Harvest"), "{err}");
        Ok(())
    })();
    let _ = std::fs::remove_dir_all(&tmp);
    res
}

#[test]
fn screen_fingerprint_tracks_visible_changes_only() -> Result<()> {
    simulator().exec(
        r#"
        local f = CreateFrame("Frame", nil, UIParent)
        f:SetSize(80, 40)
        f:SetPoint("TOPLEFT", 10, -10)
        local label = f:CreateFontString()
        label:SetAllPoints()
        local function change(node, method, ...)
            local before = ScreenFingerprint()
            node[method](node, ...)
            assert(before ~= ScreenFingerprint(), method)
        end
        change(label, "SetText", "alpha")
        change(label, "SetFont", "alternate.ttf", 12)
        change(label, "SetFont", "alternate.ttf", 14)
        change(label, "SetFont", "alternate.ttf", 14, "OUTLINE")
        change(label, "SetJustifyH", "RIGHT")
        change(label, "SetShadowColor", 1, 0, 0, 1)
        change(label, "SetShadowOffset", 1, 2)
        change(f, "SetAlpha", 0.5)
        change(f, "SetScale", 2)
        change(f, "SetClipsChildren", true)
        change(f, "SetFrameStrata", "HIGH")
        change(f, "SetFrameLevel", f:GetFrameLevel()+1)
        change(f, "SetBackdrop", {bgFile="bg", edgeFile="edge", edgeSize=1})
        change(f, "SetBackdropBorderColor", 0, 0, 0)
        change(label, "Hide")
        local hidden = ScreenFingerprint()
        label:SetText("hidden change")
        local timer = CreateFrame("Frame")
        timer:SetScript("OnUpdate", function() end)
        assert(ScreenFingerprint() == hidden)

        local pin = UIParent:CreateTexture()
        pin:SetAllPoints(f)
        change(pin, "SetTexture", "pin")
        change(pin, "SetTexCoord", 0, 0.5, 0, 1)
        change(pin, "SetRotation", 1)
        change(pin, "SetVertexOffset", 1, 2, 3)
        change(pin, "SetHorizTile", true)
        change(pin, "SetDesaturation", 0.5)
        change(pin, "SetBlendMode", "ADD")
        change(pin, "SetGradient", "VERTICAL", CreateColor(1,0,0,1), CreateColor(0,0,1,1))
        change(pin, "SetDrawLayer", "OVERLAY")
        change(pin, "SetDrawLayer", "OVERLAY", 1)
        local mask = f:CreateMaskTexture()
        mask:SetAllPoints()
        mask:SetTexture("mask")
        change(pin, "AddMaskTexture", mask)
        change(mask, "SetTexture", "other")
        change(pin, "RemoveMaskTexture", mask)
        local line = CreateFrame("Frame"):CreateLine()
        line:SetStartPoint("TOPLEFT", f)
        change(line, "SetEndPoint", "BOTTOMRIGHT", f)
        change(line, "SetThickness", 2)
    "#,
    )
}

#[test]
fn counter_tracks_coroutines_across_setup_measured_and_unmeasured_resumes() -> Result<()> {
    let mut sim = simulator();
    let chunk = r#"
        local function make_worker()
            return coroutine.create(function(n, calls)
                while true do
                    local s = 0
                    for i = 1, n do s = s + i end
                    for _ = 1, calls do GetTime() end
                    n, calls = coroutine.yield(s)
                end
            end)
        end

        local function resume(co, n, calls)
            local ok, sum = coroutine.resume(co, n, calls)
            assert(ok and sum == n * (n + 1) / 2)
        end

        local function measure(co, n, calls, profile)
            local before = debug.instructions()
            debug.counter(true, profile)
            resume(co, n, calls)
            local ours, api = debug.counter()
            assert(api == calls)
            return ours, debug.instructions() - before
        end

        debug.counter()
        local pre = make_worker()
        resume(pre, 1000, 3)
        local empty, clock = measure(pre, 0, 0)
        local n, calls = 10000, 5
        local loop, loop_clock = measure(pre, n, 0)
        -- Each sum iteration executes ADD and FORLOOP.
        assert(loop - empty == 2 * n and loop_clock - clock == loop - empty)
        local full, full_clock = measure(pre, n, calls)
        -- GETGLOBAL, CALL and FORLOOP belong to the addon. Only the VM clock
        -- also includes the simulator's Lua implementation of GetTime.
        assert(full - loop == 3 * calls and full_clock - loop_clock > full - loop)

        local function disarmed(co)
            resume(co, n, calls)
            local ours, api = debug.counter()
            assert(ours == 0 and api == 0)
        end
        disarmed(pre)
        assert(measure(pre, 0, 0) == empty)

        local function create_measured(steps)
            debug.counter(true)
            local co = make_worker()
            resume(co, steps, calls)
            local ours, api = debug.counter()
            assert(api == calls)
            return ours, co
        end
        local first, born_armed = create_measured(n)
        assert(first - create_measured(0) == loop - empty)
        disarmed(born_armed)
        local again, again_clock = measure(born_armed, n, calls)
        assert(again == full and again_clock == full_clock)

        local samples, names = 0, 0
        local profiled, profile_clock = measure(pre, n, calls, function(v)
            if type(v) == "number" then samples = samples + v
            else names = names + 1 end
        end)
        assert(samples > 0 and names == calls)
        assert(profiled == full and profile_clock == full_clock)

        debug.counter(false)
        local paused = debug.instructions()
        resume(pre, n, calls)
        assert(debug.instructions() == paused)
        debug.counter()
        resume(pre, n, calls)
        assert(debug.instructions() > paused)
    "#;
    sim.exec_named(chunk, "@Review/Body.lua")
}

#[test]
fn attribution_follows_loader_and_library_closures() -> Result<()> {
    let mut sim = simulator();
    sim.exec_host(
        "function host_loop(n) local s=0 for i=1,n do s=s+i end end",
        "@Looks/LikeAddon.lua",
    )?;
    sim.exec_named(
        r#"
        local function measure(f,n)
            debug.counter(true)
            f(n)
            return debug.counter()
        end
        local body = "return function(n) local s=0 for i=1,n do s=s+i end end"
        for _,f in ipairs({loadstring(body)(),loadstring(body,"@widgets.lua")()}) do
            assert(measure(f,200) - measure(f,0) == 400)
        end
        assert(measure(host_loop,200) == measure(host_loop,0))
        local values = {}
        for i=1,200000 do values[i]=200001-i end
        local sort=table.sort
        local _,api,empty=measure(sort,{})
        local _,sorted_api,sorted=measure(sort,values)
        assert(values[1]==1 and sorted>empty and api==0 and sorted_api==0)
        local _,calls=measure(function() pcall(GetTime) end)
        assert(calls==1)
    "#,
        "@session",
    )
}

#[test]
fn secure_handlers_and_numbered_macros_are_addon_work() -> Result<()> {
    let mut sim = simulator();
    sim.exec(
        r#"
        local b=CreateFrame("Button","TestSecure",UIParent,
            "SecureHandlerClickTemplate,SecureHandlerShowHideTemplate,SecureHandlerStateTemplate")
        SecureHandlerExecute(b,"seen=0")
        b:SetAttribute("_onstate-fight", [[self:SetAttribute("mode",newstate)]])
        RegisterStateDriver(b,"fight","[combat] combat; free")
        b:SetAttribute("_onhide", [[seen=seen+1]])
        b:SetAttribute("_onshow", [[self:SetAttribute("shown",seen)]])
        b:Hide()
        b:Show()
        assert(b:GetAttribute("shown")==1)
        SecureHandlerWrapScript(b,"PreClick",b,[[owner:SetAttribute("pressed",button)]])
        b:SetAttribute("_onclick", [[
            assert(not _G and not debug and not loadstring and not self.Click)
            assert(self:GetAttribute("pressed")==button)
            local s=0 for i=1,self:GetAttribute("n") do s=s+i end
            self:SetAttribute("sum",s)
        ]])
        local macro=CreateFrame("Button","TestMacro",UIParent,"SecureActionButtonTemplate")
        macro:SetAttribute("type1","macro")
        macro:SetAttribute("macrotext1","/run local s=0 for i=1,n do s=s+i end total=s")
    "#,
    )?;
    sim.combat(true)?;
    sim.exec("assert(TestSecure:GetAttribute('mode')=='combat')")?;
    sim.combat(false)?;
    for name in ["TestSecure", "TestMacro"] {
        let mut press = |n: i32| -> Result<i64> {
            sim.call_chunk_json(
                "n=... TestSecure:SetAttribute('n',n) debug.counter(true)",
                "@press",
                &serde_json::json!(n),
            )?;
            sim.pad(name, false)?;
            Ok(sim
                .eval_json("return debug.counter()", "@count", &serde_json::Value::Null)?
                .as_i64()
                .unwrap())
        };
        let cold = press(0)?;
        let warm = press(0)?;
        // Only secure handlers build and cache the snippet closures on first use.
        if name == "TestSecure" {
            assert!(cold > warm);
        } else {
            assert_eq!(cold, warm);
        }
        assert_eq!(press(200)? - warm, 400);
    }
    sim.exec("assert(total==20100 and TestSecure:GetAttribute('sum')==total)")
}

/// The game API stand-in's CBOR is native (a C call in the game, never Lua instructions). cbor.lua
/// is the same codec for the Lua-only runtimes (tools/luagame.py, crates/wc-nav): byte for byte the
/// same encoding, and each reads what the other wrote.
#[test]
fn native_cbor_matches_the_lua_codec() -> Result<()> {
    let mut sim = simulator();
    sim.exec(concat!(
        "LUA_CBOR=(function()\n",
        include_str!("../src/cbor.lua"),
        "\nreturn {serialize=serialize,decode=decode} end)()"
    ))?;
    sim.exec(
        r#"
 local N,L=C_EncodingUtil,LUA_CBOR
 local function same(a,b)
    if type(a)~="table" or type(b)~="table" then return a==b or a~=a and b~=b end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
 end
 local bytes={} for i=0,255 do bytes[#bytes+1]=string.char(i) end
 local deep={} local t=deep for i=1,40 do t.next={i} t=t.next end
 local values={0,1,23,24,255,256,65535,65536,4294967295,4294967296,2^53,2^53+2,-1,-24,-25,-256,-257,-2^53,-2^53-2,
    0.5,-1.5,1e300,-1e-300,4.9e-324,1/0,-1/0,"","abc",table.concat(bytes),true,false,
    {},{1,2,3},{1.5,"x",false},{a=1},{[0]=1},{[2]=2},{[1]=1,[3]=3},{[2.5]="x"},{1,2,n=2},deep,{{},{{}},{a={b={c={}}}}}}
 for i,v in ipairs(values) do
    local n,l=N.SerializeCBOR(v),L.serialize(v)
    -- a map's order is its table's: one table walked by both gives the same bytes
    assert(n==l,"value "..i.." encoded differently")
    assert(same(N.DeserializeCBOR(l),v) and same(L.decode(n),v),"value "..i.." read back differently")
 end
 local nan=N.DeserializeCBOR(N.SerializeCBOR(0/0)) assert(nan~=nan and N.SerializeCBOR(0/0)==L.serialize(0/0))
 assert(N.SerializeCBOR(-0)==L.serialize(-0) and N.SerializeCBOR(print)==L.serialize(print))
 -- what other writers write: half and single floats, a tag, a simple value, byte strings
 local function hex(h) return (h:gsub("%x%x",function(x) return string.char(tonumber(x,16)) end)) end
 for _,h in ipairs({"f93c00","f9c400","f97c00","f9fc00","f90001","fa3fc00000","fa7f800000","fa00000001",
    "c101","f818","4401020304","9f","f6","f7","1b0020000000000001","3b0020000000000001"}) do
    local okN,n=pcall(N.DeserializeCBOR,hex(h))
    local okL,l=pcall(L.decode,hex(h))
    if okN then assert(okL and same(n,l),h.." read differently") end
 end
 assert(not pcall(N.DeserializeCBOR,hex("830102")),"a short array is refused")
 "#,
    )
}
