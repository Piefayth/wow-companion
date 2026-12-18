use super::*;
#[test]
fn golden() {
    client(|py| {
        let probe = py.import("wowsim.fidelity")?;
        let file = probe.getattr("GOLDEN_JSON")?.extract::<PathBuf>()?;
        assert!(file.is_file());
        let live = py
            .import("json")?
            .call_method1("loads", (fs::read_to_string(file)?,))?;
        let diff = probe.call_method1(
            "diff_probes",
            (live, probe.call_method0("run_probe_in_wowsim")?),
        )?;
        assert!(diff.get_item("mismatches")?.is_empty()?, "{diff}");
        assert!(diff.get_item("total_contracts")?.ge(220)?);
        Ok(())
    })
}
#[test]
fn controller() {
    client(|py| {
        let m = py.import("wowsim.boot")?;
        let dir = path(py, root().join("addon"))?;
        let addons = m.call_method1("discover_companion_addons", (&dir,))?;
        let sc = m.call_method1("controller_addons", (&dir,))?;
        assert!(sc.len()? >= 8);
        let all = py.import("builtins")?.getattr("list")?.call1((addons,))?;
        all.call_method1("extend", (&sc,))?;
        let s = Sim::new(py, kw!(py, addons = all))?;
        let r = s.boot()?;
        assert!(r.getattr("wc_problems")?.is_empty()?);
        for n in sc.try_iter()? {
            assert!(r.getattr("addons_loaded")?.contains(n?)?)
        }
        s.lua(r#"local controller = C_AddOns.GetAddOnLocalTable("SimpleController")
assert(controller.Needed())
local built = false
controller.EachActionButton(function(button)
    assert(button.IconMask and button.Count and button.cooldown)
    built = true
end)
assert(built)
assert(SimpleControllerKeyboard~=nil and SimpleControllerRing~=nil and SimpleControllerBagsFrame~=nil)"#)?;
        Ok(())
    })
}
#[test]
fn framexml_templates_includes_scripts_and_mixins() {
    client(|py| {
        let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
        let dir: PathBuf = tmp.getattr("name")?.extract()?;
        let module = dir.join("XmlDemo");
        fs::create_dir(&module)?;
        fs::write(
            module.join("XmlDemo.toc"),
            r##"## Interface: 16001
## Title: XML Demo
Mixins.lua
Root.xml
Main.lua
"##,
        )?;
        fs::write(
            module.join("Mixins.lua"),
            r##"XML_LOG = {}
DemoBoxMixin = {}
function DemoBoxMixin:OnDemoLoad() self.loadedByMixin = true XML_LOG[#XML_LOG+1] = 'mixin:' .. tostring(self:GetName()) end
"##,
        )?;
        fs::write(
            module.join("Templates.xml"),
            r##"<Ui xmlns="http://www.blizzard.com/wow/ui/">
  <Frame name="DemoBoxTemplate" mixin="DemoBoxMixin" virtual="true">
    <Size x="240" y="120"/>
    <Layers>
      <Layer level="OVERLAY">
        <FontString name="$parentTitle" parentKey="Title" text="Hello XML"/>
      </Layer>
    </Layers>
    <Scripts>
      <OnLoad method="OnDemoLoad"/>
    </Scripts>
  </Frame>
</Ui>
"##,
        )?;
        fs::write(
            module.join("Root.xml"),
            r##"<Ui xmlns="http://www.blizzard.com/wow/ui/">
  <Include file="Templates.xml"/>
  <Script file="Included.lua"/>
  <Frame name="DemoStaticFrame" inherits="DemoBoxTemplate" parent="UIParent">
    <Anchors><Anchor point="CENTER" x="10" y="-5"/></Anchors>
  </Frame>
</Ui>
"##,
        )?;
        fs::write(
            module.join("Included.lua"),
            r##"XML_INCLUDED = 42
"##,
        )?;
        fs::write(
            module.join("Main.lua"),
            r##"DemoDynFrame = CreateFrame("Frame", "DemoDynFrame", UIParent, "DemoBoxTemplate")
"##,
        )?;
        let s = Sim::new(
            py,
            kw!(py, addon_root = path(py, &dir)?, addons = vec!["XmlDemo"]),
        )?;
        let rep = s.call_method("boot", (), kw!(py, initial_frames = 3).as_ref())?;
        assert!(rep.getattr("lua_errors")?.is_empty()?, "{rep}");
        s.lua(
            r##"assert((XML_INCLUDED) == 42)
assert(DemoStaticFrame ~= nil and DemoStaticFrame.loadedByMixin == true)
assert((DemoStaticFrame:GetWidth()) == 240)
assert((DemoStaticFrame.Title:GetText()) == "Hello XML")
assert((DemoStaticFrameTitle:GetText()) == "Hello XML")
assert(DemoDynFrame ~= nil and DemoDynFrame.loadedByMixin == true)
assert((DemoDynFrame.Title:GetText()) == "Hello XML")"##,
        )?;
        Ok(())
    })
}
#[test]
fn framexml_full_tags_inheritance_and_animations() {
    client(|py| {
        let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
        let dir: PathBuf = tmp.getattr("name")?.extract()?;
        let module = dir.join("XmlFull");
        fs::create_dir(&module)?;
        fs::write(
            module.join("XmlFull.toc"),
            r##"## Interface: 16001
Mixins.lua
Full.xml
"##,
        )?;
        fs::write(
            module.join("Mixins.lua"),
            r##"ORDER = {}
BaseMixin = {}
function BaseMixin:BaseLoad() ORDER[#ORDER+1] = 'base:' .. tostring(self.numKey) end
MidMixin = {}
function MidMixin:MidLoad() ORDER[#ORDER+1] = 'mid:' .. tostring(self.flagKey) end
ChildMixin = {}
function ChildMixin:PreLoad() ORDER[#ORDER+1] = 'pre:' .. tostring(self.epicVal) end
MyIntrinsicMixin = {}
function MyIntrinsicMixin:OnIntrinsicLoad() self.fromIntrinsic = true end
"##,
        )?;
        fs::write(
            module.join("Full.xml"),
            r##"<Ui xmlns="http://www.blizzard.com/wow/ui/">
  <FontFamily name="TestFamilyFont">
    <Member alphabet="roman">
      <Font font="Fonts\FRIZQT__.TTF" outline="NORMAL">
        <FontHeight><AbsValue val="16"/></FontHeight>
        <Color r="1" g="0.8" b="0" a="1"/>
      </Font>
    </Member>
  </FontFamily>
  <Font name="TestSubFont" inherits="TestFamilyFont">
    <FontHeight><AbsValue val="20"/></FontHeight>
  </Font>
  <Frame name="TestIntrinsicFrame" mixin="MyIntrinsicMixin" intrinsic="true">
    <Scripts><OnLoad method="OnIntrinsicLoad"/></Scripts>
  </Frame>
  <Frame name="GrandBase" mixin="BaseMixin" virtual="true">
    <Size x="300" y="180"/>
    <Scripts><OnLoad method="BaseLoad"/></Scripts>
  </Frame>
  <Frame name="MidBase" inherits="GrandBase" mixin="MidMixin" virtual="true">
    <Scripts><OnLoad method="MidLoad" inherit="append"/></Scripts>
  </Frame>
  <Frame name="FullBox" inherits="MidBase" mixin="ChildMixin" parent="UIParent">
    <KeyValues>
      <KeyValue key="strKey" value="hello" type="string"/>
      <KeyValue key="numKey" value="42" type="number"/>
      <KeyValue key="flagKey" value="true" type="boolean"/>
      <KeyValue key="epicVal" value="Enum.ItemQuality.Epic" type="global"/>
    </KeyValues>
    <Attributes>
      <Attribute name="unit" value="player" type="string"/>
      <Attribute name="slot" value="5" type="number"/>
    </Attributes>
    <Backdrop bgFile="Interface\DialogFrame\UI-DialogBox-Background" edgeFile="Interface\Tooltips\UI-Tooltip-Border" tile="true">
      <EdgeSize><AbsValue val="16"/></EdgeSize>
      <TileSize><AbsValue val="32"/></TileSize>
      <BackgroundInsets><AbsInset left="4" right="4" top="4" bottom="4"/></BackgroundInsets>
      <Color r="0.1" g="0.2" b="0.3" a="0.9"/>
      <BorderColor r="0.8" g="0.7" b="0.2" a="1"/>
    </Backdrop>
    <Layers>
      <Layer level="BACKGROUND">
        <Texture name="$parentBg" parentKey="Bg" parentArray="Items">
          <Color r="0.2" g="0.4" b="0.6" a="0.8"/>
          <TexCoords left="0.1" right="0.9" top="0.2" bottom="0.8"/>
        </Texture>
        <Texture parentArray="Items" file="Interface\Icons\INV_Misc_QuestionMark"/>
      </Layer>
      <Layer level="OVERLAY">
        <FontString name="$parentLabel" parentKey="Label" inherits="TestSubFont" text="ITEM_LEVEL"/>
      </Layer>
    </Layers>
    <Animations>
      <AnimationGroup parentKey="FadeAnim" looping="REPEAT" setToFinalAlpha="true">
        <Alpha parentKey="A" fromAlpha="0" toAlpha="1" duration="0.5" order="1"/>
        <Translation parentKey="T" offsetX="10" offsetY="-20" duration="0.25" order="1"/>
        <Scale parentKey="S" fromScaleX="0.5" fromScaleY="0.5" toScaleX="1.5" toScaleY="1.5" duration="0.4" order="2">
          <Origin point="TOPLEFT" x="2" y="-3"/>
        </Scale>
        <Rotation parentKey="R" degrees="90" duration="0.3" order="2"/>
      </AnimationGroup>
    </Animations>
    <Scripts>
      <OnLoad method="PreLoad" inherit="prepend"/>
    </Scripts>
  </Frame>
  <TestIntrinsicFrame name="MyIntrinsicObj" parent="UIParent"/>
</Ui>
"##,
        )?;
        let s = Sim::new(
            py,
            kw!(py, addon_root = path(py, &dir)?, addons = vec!["XmlFull"]),
        )?;
        let rep = s.call_method("boot", (), kw!(py, initial_frames = 0).as_ref())?;
        assert!(rep.getattr("lua_errors")?.is_empty()?, "{rep}");
        s.lua(
            r##"assert((table.concat(ORDER, '|')) == "pre:4|base:42|mid:true")
assert((FullBox.strKey) == "hello")
assert((FullBox:GetAttribute('unit')) == "player")
assert((FullBox:GetAttribute('slot')) == 5)
assert(((select(2, TestFamilyFont:GetFont()))) == 16)
assert(((select(3, TestFamilyFont:GetFont()))) == "OUTLINE")
assert(((select(2, TestSubFont:GetFont()))) == 20)
assert((FullBox.Label:GetText()) == "Item Level %d")
assert((#FullBox.Items) == 2)
assert((FullBoxBg == FullBox.Bg) == true)
assert(math.abs(((select(1, FullBox.Bg:GetTexCoord())))-0.1) < 0.00005)
assert(math.abs(((select(5, FullBox.Bg:GetTexCoord())))-0.9) < 0.00005)
assert((FullBox:GetBackdrop().edgeSize) == 16)
assert(math.abs(((select(1, FullBox:GetBackdropColor())))-0.1) < 0.00005)
assert((FullBox.FadeAnim:GetLooping()) == "REPEAT")
assert(FullBox.FadeAnim:IsSetToFinalAlpha())
assert(math.abs((FullBox.FadeAnim.A:GetToAlpha())-1.0) < 0.00005)
assert(math.abs((FullBox.FadeAnim.A:GetDuration())-0.5) < 0.00005)
assert(((select(1, FullBox.FadeAnim.T:GetOffset()))) == 10)
assert(((select(2, FullBox.FadeAnim.T:GetOffset()))) == -20)
assert(math.abs(((select(1, FullBox.FadeAnim.S:GetScaleTo())))-1.5) < 0.00005)
assert(((select(1, FullBox.FadeAnim.S:GetOrigin()))) == "TOPLEFT")
assert((FullBox.FadeAnim.R:GetDegrees()) == 90)
assert(MyIntrinsicObj.fromIntrinsic == true)
assert(CreateFrame("TestIntrinsicFrame", nil, UIParent).fromIntrinsic == true)"##,
        )?;
        Ok(())
    })
}
fn warm_only<'py, T>(py: Python<'py>, run: impl FnOnce() -> PyResult<T>) -> PyResult<T> {
    let stack = py.import("contextlib")?.call_method0("ExitStack")?;
    let patch = py.import("unittest.mock")?.getattr("patch")?;
    for (m, attr) in [
        ("luagame", "bytecode"),
        ("wowsim.blizzard_data", "extract_enums_and_constants"),
        ("wowsim.blizzard_data", "extract_global_strings_from_casc"),
    ] {
        let err = py
            .import("builtins")?
            .getattr("AssertionError")?
            .call1((attr,))?;
        let guard = patch.call_method(
            "object",
            (py.import(m)?, attr),
            kw!(py, side_effect = err).as_ref(),
        )?;
        stack.call_method1("enter_context", (guard,))?;
    }
    let result = run();
    stack.call_method0("close")?;
    result
}
#[test]
fn blizzard_data() {
    client(|py| {
        let m = py.import("wowsim.blizzard_data")?;
        let ui = py.import("luagame")?.getattr("ui")?;
        let install = |lua: &Obj| -> PyResult<()> {
            m.call_method1("install_enums_and_constants", (lua,))?;
            m.call_method1("install_global_strings", (lua,))?;
            Ok(())
        };
        install(&ui.call0()?)?;
        let lua = ui.call0()?;
        py.import("work_budget")?
            .call_method1("install_clock", (&lua,))?;
        let work = || {
            lua.call_method1("eval", ("WORK_INSTRUCTIONS()",))?
                .extract::<u64>()
        };
        let before = work()?;
        warm_only(py, || install(&lua))?;
        assert!(work()? > before);
        lua.call_method1(
            "execute",
            (r#"assert((Enum.ItemQuality.Common) == 1)
assert((Enum.ItemQuality.Epic) == 4)
assert((Enum.ItemQualityMeta.NumValues) == 9)
assert((Enum.AddOnRestrictionType.Combat) == 0)
assert((Constants.InventoryConstants.NumBagSlots) == 4)
assert((Constants.MacroConsts.MAX_ACCOUNT_MACROS) == 120)
assert((Constants.CurrencyConsts.MAX_CURRENCY_QUANTITY) == 100000000)
local count=0 for _ in pairs(Enum) do count=count+1 end assert(count>800)
assert(ITEM_LEVEL=="Item Level %d")
assert(ITEM_LEVEL_ALT=="Item Level %d (%d)")
assert(ITEM_MIN_LEVEL=="Requires Level %d")
assert(ITEM_PET_KNOWN=="Collected (%d/%d)")
assert(TOOLTIP_UNIT_LEVEL=="Level %s")
assert(LEVEL_GAINED=="Level %d")
assert(MOUSE_LABEL=="Mouse")
assert(UNKNOWN=="Unknown")
assert(AVAILABLE=="Available")"#,),
        )?;
        let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
        let dir: PathBuf = tmp.getattr("name")?.extract()?;
        let fb = m.call_method(
            "load_global_strings",
            (),
            kw!(
                py,
                cache_dir = path(py, &dir)?,
                wow_root = path(py, dir.join("nonexistent"))?
            )
            .as_ref(),
        )?;
        assert!(
            fb.get_item("ITEM_LEVEL")?.eq("Item Level %d")?
                && fb.get_item("UNKNOWN")?.eq("Unknown")?
        );
        Ok(())
    })
}
#[test]
fn shared_xml() {
    client(|py| {
        let spawn = py.import("wowsim.client")?.getattr("spawn_base_vm")?;
        spawn.call0()?;
        assert!(
            !py.import("wowsim.blizzard_shared")?
                .getattr("_PRE_SHARED_BC")?
                .is_none()
        );
        let lua = warm_only(py, || spawn.call0())?;
        lua.call_method1("execute",(r#"assert((#SIM_LUA_ERRORS) == 0)
assert((WOW_PROJECT_ID) == 18)
assert((WOW_PROJECT_CAMELOT) == 18)
assert((NUM_BAG_SLOTS) == 4)
assert((INVSLOT_HEAD) == 1)
assert((MAX_CLASSES) == 9)
assert((DRUID_BEAR_FORM) == 8)
assert((RAID_CLASS_COLORS.SHAMAN.colorStr) == "ff0070dd")
assert((CreateColor(1, 0.5, 0, 1):GenerateHexColor()) == "ffff8000")
assert(ITEM_QUALITY_COLORS[4] ~= nil and ITEM_QUALITY_COLORS[4].hex ~= nil)
assert(NORMAL_FONT_COLOR ~= nil and NORMAL_FONT_COLOR.GetRGB ~= nil)
assert(PowerBarColor.MANA ~= nil and PowerBarColor.MANA.b > 0.9)
assert((Clamp(15, 0, 10)) == 10)
assert(math.abs((Lerp(10, 20, 0.25))-12.5) < 0.000005)
assert((Round(2.6)) == 3)
assert((CreateVector2D(3, 4):GetLength()) == 5)
local t={10,20,30,20}
assert(tDeleteItem(t,20)*100+#t==202)
local pool=CreateFramePool('Frame',UIParent)
local f,new=pool:Acquire()
assert(new==true and pool:GetNumActive()==1)
pool:Release(f)
assert(pool:GetNumActive()==0)
local hit,owner=nil,{}
EventRegistry:RegisterCallback('M2_TEST_EVT',function(_,v) hit=v end,owner)
EventRegistry:TriggerEvent('M2_TEST_EVT','ok')
EventRegistry:UnregisterCallback('M2_TEST_EVT',owner)
assert(hit=='ok')
for _,n in ipairs({"AnchorUtil","FrameUtil","EventUtil","SecondsFormatter","ChatFrameUtil","PixelUtil","ItemLocation","AuraUtil","MapUtil","CVarCallbackRegistry","SOUNDKIT"}) do assert(_G[n]~=nil,n) end"#,))?;
        Ok(())
    })
}
