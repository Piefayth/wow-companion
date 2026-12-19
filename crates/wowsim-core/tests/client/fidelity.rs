use super::*;

fn compare(path: &str, expected: &V, actual: &V) -> usize {
    if let Some(obj) = expected.as_object() {
        assert_eq!(
            obj.keys().collect::<Vec<_>>(),
            actual
                .as_object()
                .unwrap_or_else(|| panic!("{path}: {actual}"))
                .keys()
                .collect::<Vec<_>>(),
            "{path}: {actual}"
        );
        return obj
            .iter()
            .map(|(k, v)| compare(&format!("{path}.{k}"), v, &actual[k]))
            .sum();
    }
    if let (Some(a), Some(b)) = (expected.as_f64(), actual.as_f64()) {
        assert!((a - b).abs() <= 0.005, "{path}: {a} != {b}");
    } else {
        assert_eq!(expected, actual, "{path}");
    }
    1
}

#[test]
fn atlas_size_uses_member_metadata_with_and_without_a_packed_image() {
    let probe = r#"
        local name = "House-Drawing-Stone-BG"
        local info = assert(C_Texture.GetAtlasInfo(name))
        local full = assert(C_Texture.GetAtlasInfo(name .. "_2x"))
        assert(info.width == 600 and info.height == 400)
        assert(full.width == 1200 and full.height == 800)
        assert(C_Texture.GetAtlasInfo("unit_barmask_2x"))
        assert(C_Texture.GetAtlasInfo("unit_barmask") == nil)
        local quest = assert(C_Texture.GetAtlasInfo("questnormal"))
        assert(quest.width == 32 and quest.height == 32)
        local check = assert(C_Texture.GetAtlasInfo("auctionhouse-icon-checkmark"))
        assert(check.width == 9 and check.height == 11)
        -- A zero-area duplicate follows the usable cursor in UiTextureAtlasMember.
        local cursor = assert(C_Texture.GetAtlasInfo("cursor_transmogrify_128"))
        assert(cursor.width == 128 and cursor.height == 128)
        assert(C_Texture.GetAtlasInfo("Missing-WoWSim-Atlas") == nil)
        local t = UIParent:CreateTexture()
        t:SetSize(13, 17)
        C_Texture.GetAtlasInfo = function() error("SetAtlas requested a table") end
        assert(t:SetAtlas("unit_barmask", true) == nil)
        assert(t:GetWidth() == 13 and t:GetHeight() == 17)
        t:SetAtlas(nil, true)
        assert(t:GetWidth() == 13 and t:GetHeight() == 17)
        t:SetAtlas(name, false)
        assert(t:GetWidth() == 13 and t:GetHeight() == 17)
        t:SetAtlas(name, true)
        assert(t:GetWidth() == info.width and t:GetHeight() == info.height)
        t:SetAtlas("questnormal", true)
        assert(t:GetWidth() == quest.width and t:GetHeight() == quest.height)
        t:SetAtlas("auctionhouse-icon-checkmark", true)
        assert(t:GetWidth() == check.width and t:GetHeight() == check.height)
        t:SetAtlas("cursor_transmogrify_128", true)
        assert(t:GetWidth() == cursor.width and t:GetHeight() == cursor.height)
    "#;
    platform(&BTreeMap::new(), &[], false).exec(probe).unwrap();
    session(&root(), &[], |s| s.sim.exec(probe).unwrap());
}

#[test]
fn golden() {
    let mut sim = platform(&BTreeMap::new(), &[], false);
    let result = sim
        .eval_json(
            include_str!("../../../../tools/wowsim/probe.lua"),
            "@probe",
            &V::Null,
        )
        .unwrap();
    let actual: V = serde_json::from_str(result.as_str().unwrap()).unwrap();
    let expected: V = serde_json::from_str(include_str!(
        "../../../../tools/wowsim/forever_1601_golden.json"
    ))
    .unwrap();
    assert!(compare("", &expected, &actual) >= 220);
}

#[test]
fn blizzard_data_and_shared_xml() {
    let mut sim = platform(&BTreeMap::new(), &[], false);
    let base = sim.snapshot();
    for _ in 0..2 {
        sim.restore(&base);
        sim.exec(r#"local before = debug.instructions()
assert((Enum.ItemQuality.Common) == 1)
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
assert(AVAILABLE=="Available")
assert((#SIM_LUA_ERRORS) == 0)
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
assert(debug.instructions() > before)
for _,n in ipairs({"AnchorUtil","FrameUtil","EventUtil","SecondsFormatter","ChatFrameUtil","PixelUtil","ItemLocation","AuraUtil","MapUtil","CVarCallbackRegistry","SOUNDKIT"}) do assert(_G[n]~=nil,n) end"#).unwrap();
    }
}

#[test]
fn framexml_templates_includes_scripts_and_mixins() {
    let tmp = Temp::new("XmlDemo");
    let module = tmp.0.join("XmlDemo");
    fs::create_dir(&module).unwrap();
    fs::write(
        module.join("XmlDemo.toc"),
        r##"## Interface: 16001
## Title: XML Demo
Mixins.lua
Root.xml
Main.lua
"##,
    )
    .unwrap();
    fs::write(
            module.join("Mixins.lua"),
            r##"XML_LOG = {}
DemoBoxMixin = {}
function DemoBoxMixin:OnDemoLoad() self.loadedByMixin = true XML_LOG[#XML_LOG+1] = 'mixin:' .. tostring(self:GetName()) end
"##,
        ).unwrap();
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
    )
    .unwrap();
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
    )
    .unwrap();
    fs::write(
        module.join("Included.lua"),
        r##"XML_INCLUDED = 42
"##,
    )
    .unwrap();
    fs::write(
        module.join("Main.lua"),
        r##"DemoDynFrame = CreateFrame("Frame", "DemoDynFrame", UIParent, "DemoBoxTemplate")
"##,
    )
    .unwrap();
    let specs = specs(&tmp.0, |_| true);
    run(
        &specs,
        &eager(&specs),
        false,
        r##"assert((XML_INCLUDED) == 42)
assert(DemoStaticFrame ~= nil and DemoStaticFrame.loadedByMixin == true)
assert((DemoStaticFrame:GetWidth()) == 240)
assert((DemoStaticFrame.Title:GetText()) == "Hello XML")
assert((DemoStaticFrameTitle:GetText()) == "Hello XML")
assert(DemoDynFrame ~= nil and DemoDynFrame.loadedByMixin == true)
assert((DemoDynFrame.Title:GetText()) == "Hello XML")"##,
    );
}
#[test]
fn framexml_full_tags_inheritance_and_animations() {
    let tmp = Temp::new("XmlFull");
    let module = tmp.0.join("XmlFull");
    fs::create_dir(&module).unwrap();
    fs::write(
        module.join("XmlFull.toc"),
        r##"## Interface: 16001
Mixins.lua
Full.xml
"##,
    )
    .unwrap();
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
    )
    .unwrap();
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
        ).unwrap();
    let specs = specs(&tmp.0, |_| true);
    run(
        &specs,
        &eager(&specs),
        false,
        r##"assert(table.concat(ORDER, "|") == "pre:4|base:42|mid:true",table.concat(ORDER,"|"))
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
    );
}
