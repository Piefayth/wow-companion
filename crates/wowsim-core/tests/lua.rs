#![cfg(feature = "lua")]
use wowsim_core::{
    assets::Assets,
    render::Renderer,
    text::Fonts,
    tree::{Kind, Map, Tree},
    vm::Simulator,
};

#[test]
fn refuses_to_run_under_a_companion_tool() {
    let out = std::process::Command::new(env!("CARGO_BIN_EXE_wowsim"))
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

fn simulator() -> Simulator {
    let bytes = include_bytes!("../../../addon/WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf");
    let font = ab_glyph::FontArc::try_from_slice(bytes).unwrap();
    let mut tree = Tree::new(1280, 800, Fonts::new(font));
    tree.world.maps.insert(
        1454,
        Map {
            name: "Orgrimmar".into(),
            kind: 3,
            parent: 1414,
            bounds: Some((1, [-3680., -5083., 1338., 2274.])),
        },
    );
    Simulator::new(tree, Assets::default(), &[]).unwrap()
}

#[test]
fn strict_51_and_host_extensions() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua.load(r#"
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
 "#).exec()
}

#[test]
fn canonical_handles_events_timer_hooks_and_geometry() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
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
        )
        .exec()?;
    sim.event("TEST", 1)?;
    sim.event("TEST", 2)?;
    sim.tick(0.25)?;
    sim.tick(0.25)?;
    sim.lua
        .load(
            r#"Parent:Hide() local f=Parent:GetChildren()
 assert(f:IsShown() and not f:IsVisible() and trace=="TEST1HUTKX",trace)
 f:SetParent(UIParent) assert(f:IsVisible() and Parent:GetNumChildren()==0)
 "#,
        )
        .exec()
}

#[test]
fn combat_and_hardware_boundaries() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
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
        )
        .exec()?;
    sim.combat(true)?;
    sim.lua.load(r#"assert(Secure:GetAttribute("state-fight")=="combat")
 for _,fn in ipairs({UnregisterStateDriver,Secure.Hide,Secure.ClearAllPoints,Secure.SetWidth,Secure.SetParent,Secure.Disable}) do
    local before=#SIM_REFUSED
    fn(Secure,1)
    assert(#SIM_REFUSED==before+1 and SIM_REFUSED[#SIM_REFUSED]:find("^ADDON_ACTION_BLOCKED"))
 end
 assert(Secure:IsShown() and Secure:IsEnabled())"#).exec()?;
    sim.click(640., 400., "LeftButton")?;
    sim.combat(false)?;
    sim.lua.load(r#"assert(clicked and ran==1 and posts==2 and not IsHardwareEvent() and Secure:GetAttribute("state-fight")=="free")
 Secure:Hide()"#).exec()
}
#[test]
fn companion_pages_and_real_taint_audit() -> mlua::Result<()> {
    let sim = simulator();
    let names = sim.boot(&std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon"))?;
    assert!(names.contains(&"Harvest_Checklist".into()));
    assert!(names.contains(&"WowCompanion_Window".into()));
    sim.lua.load(include_str!("../src/session.lua")).exec()?;
    sim.lua
        .load(
            r#"
 assert(C_AddOns.IsAddOnLoaded("WowCompanion_Travel"))
 local w=assert(WC.Companion.window())
 for n,p in pairs(w.pages) do assert(not p.failed,p.failed) end
 Navigate("compendium:home")
 assert(w:IsVisible())
 Resize("medium")
 "#,
        )
        .exec()?;
    let assets = sim.lua.app_data_ref::<Assets>().unwrap();
    let mut renderer = Renderer::new(&assets, 1280, 800);
    for label in ["Home", "No messages yet"] {
        if label != "Home" {
            sim.lua.load(r#"Navigate("chat")"#).exec()?
        }
        for _ in 0..8 {
            sim.tick(0.016)?
        }
        sim.lua
            .load(
                r#"local l,b,w,h=WowCompanionLog:GetRect()
 assert(l==260 and b==140 and w==760 and h==520)
 for _,problem in ipairs(WC.Problems()) do error(problem.text) end"#,
            )
            .exec()?;
        let tree = sim.lua.app_data_ref::<Tree>().unwrap();
        assert!(
            tree.widgets().any(|(_, w)| w.kind == Kind::FontString
                && w.solved().visible
                && w.spec().text.value.contains(label)),
            "{label}"
        );
        assert!(
            renderer
                .render(&tree)
                .chunks_exact(4)
                .any(|p| p != [14, 15, 18, 255])
        );
    }
    // Used as in the game: run before and after a write. Each write into a table one of Blizzard's
    // globals reached before the first addon is a new line (finding 12: the controls manager,
    // EventRegistry and the chat frame were never walked).
    let audit = || -> mlua::Result<(u32, Vec<String>)> {
        sim.lua.load("WowCompanion_TaintAudit.Start()").exec()?;
        for _ in 0..8 {
            sim.tick(0.016)?
        }
        let result: mlua::Table = sim
            .lua
            .load("return WowCompanion_TaintAudit.result")
            .eval()?;
        assert!(result.get::<bool>("done")?);
        Ok((result.get("count")?, result.get("hits")?))
    };
    let (before, _) = audit()?;
    sim.lua
        .load("C_Sound.probe=true GamepadMode.FrameControlsManager.probe=true")
        .exec()?;
    let (after, hits) = audit()?;
    assert_eq!(after, before + 2, "{hits:?}");
    for path in ["C_Sound.probe", "GamepadMode.FrameControlsManager.probe"] {
        assert!(hits.iter().any(|h| h.ends_with(&format!("\t{path}"))), "{path}: {hits:?}");
    }
    Ok(())
}

/// The measured combat cases (docs/taint-model.md, docs/game-code-rules.md), each refused case with
/// its accepted control.
#[test]
fn measured_combat_cases() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(include_str!("security_cases.lua"))
        .exec()?;
    sim.lua.load("cases(false)").exec()?;
    sim.combat(true)?;
    sim.lua.load("cases(true)").exec()?;
    sim.combat(false)?;
    sim.lua.load("cases(false)").exec()
}

/// security.lua's protected templates are exactly those Blizzard's XML marks protected="true",
/// directly or through what they inherit (docs/wow-ui-source, the pinned revision).
#[test]
fn protected_templates_follow_blizzards_xml() {
    use std::collections::{BTreeMap, BTreeSet};
    let here = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let common = std::process::Command::new("git")
        .args(["rev-parse", "--path-format=absolute", "--git-common-dir"])
        .current_dir(&here)
        .output()
        .unwrap();
    let main = std::path::PathBuf::from(String::from_utf8(common.stdout).unwrap().trim()).join("..");
    let ui = [here, main]
        .map(|r| r.join("docs/wow-ui-source/Interface"))
        .into_iter()
        .find(|p| p.is_dir())
        .expect("Blizzard's UI source is not cloned (docs/wow-ui-source in the main checkout)");
    fn attr<'a>(tag: &'a str, name: &str) -> Option<&'a str> {
        let at = tag.find(&format!(" {name}=\""))? + name.len() + 3;
        tag[at..].split('"').next()
    }
    let mut templates: BTreeMap<String, (Vec<String>, bool)> = BTreeMap::new();
    // the game's UI only: an addon whose TOC says `## AllowLoad: Glue` is the login screen's
    let mut dirs: Vec<std::path::PathBuf> = std::fs::read_dir(ui.join("AddOns"))
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|addon| {
            !std::fs::read_dir(addon).unwrap().any(|f| {
                let f = f.unwrap().path();
                f.extension().is_some_and(|e| e == "toc")
                    && String::from_utf8_lossy(&std::fs::read(&f).unwrap())
                        .lines()
                        .any(|l| l.trim().eq_ignore_ascii_case("## AllowLoad: Glue"))
            })
        })
        .collect();
    while let Some(dir) = dirs.pop() {
        for entry in std::fs::read_dir(dir).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                dirs.push(path);
            } else if path.extension().is_some_and(|e| e == "xml") {
                let text = String::from_utf8_lossy(&std::fs::read(&path).unwrap()).into_owned();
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
    fn protected(name: &str, all: &BTreeMap<String, (Vec<String>, bool)>, depth: u32) -> bool {
        depth < 64
            && all.get(name).is_some_and(|(parents, own)| {
                *own || parents.iter().any(|p| protected(p, all, depth + 1))
            })
    }
    let derived: BTreeSet<&str> = templates
        .keys()
        .filter(|n| protected(n, &templates, 0))
        .map(String::as_str)
        .collect();
    let model = include_str!("../src/security.lua");
    let list = model.split("local PROTECTED_TEMPLATES = {}").nth(1).unwrap();
    let list = &list[list.find("[[").unwrap() + 2..list.find("]]").unwrap()];
    let listed: BTreeSet<&str> = list.split_whitespace().collect();
    assert_eq!(listed, derived);
}

/// The audit's queue keeps every table it took: once its head was taken, Lua 5.1's `#queue`
/// may name the empty front as the border, and a push there was never walked.
#[test]
fn taint_audit_walks_every_table_it_queues() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
            r#"
 TaintProbe={}
 for i=1,300 do TaintProbe[i]={inner={mine=true}} end
 function issecurevariable(t,k)
    if k==nil then return t=="TaintProbe" end
    if k=="mine" then return false,"Probe" end
    return true
 end
 "#,
        )
        .exec()?;
    sim.lua
        .load(include_str!("../../../addon/WowCompanion_Agent/TaintAudit.lua"))
        .exec()?;
    sim.lua.load("WowCompanion_TaintAudit.Start()").exec()?;
    let result: mlua::Table = sim.lua.load("return WowCompanion_TaintAudit.result").eval()?;
    for _ in 0..10_000 {
        if result.get::<bool>("done")? {
            break;
        }
        sim.tick(0.016)?
    }
    assert!(result.get::<bool>("done")?);
    assert_eq!(result.get::<u32>("count")?, 300);
    Ok(())
}

#[test]
fn callbacks_can_register_earlier_frames_without_repeating_dispatch() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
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
        )
        .exec()?;
    sim.event("TEST", ())?;
    sim.event("TEST", ())?;
    sim.lua.load(r#"assert(trace=="1bcabc",trace)"#).exec()
}

#[test]
fn recoloring_text_repaints_without_layout() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
            r#"
        local f=UIParent:CreateFontString("Label")
        f:SetPoint("CENTER")
        f:SetText("A|cffff0000B|rC")
        f:SetTextColor(0,1,0)
    "#,
        )
        .exec()?;
    sim.tick(0.)?;
    let assets = sim.lua.app_data_ref::<Assets>().unwrap();
    let mut renderer = Renderer::new(&assets, 1280, 800);
    let mut colors = vec![];
    for next in [false, true] {
        if next {
            sim.lua.load("Label:SetTextColor(0,0,1)").exec()?;
        }
        let mut t = sim.lua.app_data_mut::<Tree>().unwrap();
        assert!(!t.solve());
        let mut channels = [false; 3];
        for p in renderer.render(&t).chunks_exact(4) {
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
fn backdrop_metamethod_reentry_and_zero_text_scale() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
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
        .exec()
}

#[test]
fn ambiguous_map_bounds_keep_the_parent() -> mlua::Result<()> {
    let font = ab_glyph::FontArc::try_from_slice(include_bytes!(
        "../../../addon/WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf"
    ))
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
    let sim = Simulator::new(tree, Assets::default(), &[])?;
    sim.lua
        .load(
            r#"
        local at=C_Map.GetMapInfoAtPosition
        assert(at(1,.2,.5).mapID==2)
        assert(at(1,.5,.5).mapID==1)
        assert(at(1,.8,.5).mapID==3)
    "#,
        )
        .exec()
}

#[test]
fn hardware_edges_drag_wheel_and_editing() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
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
        )
        .exec()?;
    sim.click(20., 20., "RightButton")?;
    for action in ["down", "move", "up", "wheel"] {
        sim.mouse(30., 25., "LeftButton", action, -1)?;
    }
    sim.key("A", "a")?;
    sim.key("B", "b")?;
    sim.key("BACKSPACE", "")?;
    sim.lua.load(r#"
        assert(f:GetText()=="a",f:GetText())
        local log=table.concat(events,",")
        assert(log=="RightButton,RightButton,click,LeftButton,LeftButton,stop,LeftButton,-1,A,B,BACKSPACE",log)
    "#).exec()
}

#[test]
fn setting_controls_step_and_report_changes() -> mlua::Result<()> {
    simulator()
        .lua
        .load(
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
        .exec()
}

// The order `pairs` visits tables keyed by objects a shared maker made and by frames CreateFrame made (the simulator's
// own Lua shim, the maker of every frame), after another file made `before` of each through the same makers: the order
// is the tables' own operations', never how many objects those makers made before.
fn order_after(before: u32) -> String {
    let sim = simulator();
    sim.lua.load("function MAKE() return {} end").set_name("Maker.lua").exec().unwrap();
    sim.lua
        .load("local n = ... for _ = 1, n do local _ = MAKE() local _ = CreateFrame('Frame') end")
        .set_name("Other.lua")
        .call::<()>(before)
        .unwrap();
    sim.lua
        .load(
            r#"
            local made, frames, seen = {}, {}, {}
            for i = 1, 40 do made[MAKE()] = i frames[CreateFrame("Frame")] = i end
            for _, i in pairs(made) do seen[#seen + 1] = i end
            for _, i in pairs(frames) do seen[#seen + 1] = i end
            return table.concat(seen, " ")
            "#,
        )
        .set_name("Keys.lua")
        .eval()
        .unwrap()
}

#[test]
fn pairs_order_does_not_depend_on_objects_made_before() {
    let none = order_after(0);
    for before in [1, 7, 300] {
        assert_eq!(order_after(before), none, "after {before} made by the same makers in another file");
    }
}

#[test]
fn extra_addon_folders_load_beside_root_and_reject_invalid_paths() -> mlua::Result<()> {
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

    let res = (|| -> mlua::Result<()> {
        let sim = simulator();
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
        sim.lua
            .load(
                r#"
            assert(C_AddOns.IsAddOnLoaded("Harvest_Archive"))
            assert(HarvestArchiveDB and HarvestArchiveDB.build == "71427")
            SetBuildInfo("1.60.1", "71427")
            local v, b, _, iface = GetBuildInfo()
            assert(v == "1.60.1" and b == "71427" and iface == 16001)
        "#,
            )
            .exec()?;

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
fn screen_fingerprint_tracks_visible_changes_only() -> mlua::Result<()> {
    simulator()
        .lua
        .load(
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
        .exec()
}

#[test]
fn counter_tracks_coroutines_across_setup_measured_and_unmeasured_resumes() -> mlua::Result<()> {
    let sim = simulator();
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
    sim.lua.load(chunk).set_name("@Review/Body.lua").exec()
}

#[test]
fn attribution_follows_loader_and_library_closures() -> mlua::Result<()> {
    let sim = simulator();
    let lua = &sim.lua;
    let host = wowsim_core::vm::host(
        lua,
        "@Looks/LikeAddon.lua",
        "return function(n) local s=0 for i=1,n do s=s+i end end",
    )?;
    lua.globals()
        .set("host_loop", host.call::<mlua::Function>(())?)?;
    lua.load(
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
    )
    .set_name("@session")
    .exec()
}

#[test]
fn secure_handlers_and_numbered_macros_are_addon_work() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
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
        )
        .exec()?;
    sim.combat(true)?;
    sim.lua
        .load("assert(TestSecure:GetAttribute('mode')=='combat')")
        .exec()?;
    sim.combat(false)?;
    for name in ["TestSecure", "TestMacro"] {
        let press = |n: i32| -> mlua::Result<i64> {
            sim.lua
                .load("n=... TestSecure:SetAttribute('n',n) debug.counter(true)")
                .call::<()>(n)?;
            sim.pad(name, false)?;
            sim.lua.load("return debug.counter()").eval()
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
    sim.lua
        .load("assert(total==20100 and TestSecure:GetAttribute('sum')==total)")
        .exec()
}
