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
    assert!(error.contains("tools/harvest_archive.py was run by our Rust and cannot run wowsim"), "{out:?}");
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
 f:SetAttribute("type","macro")
 f:SetScript("OnClick",function() assert(IsHardwareEvent()) clicked=true end)
 RegisterStateDriver(f,"fight","[combat,harm] hostile; [help][combat] combat; free")
 local ok,why=pcall(f.Click,f)
 assert(not ok and why:find("ADDON_ACTION_FORBIDDEN"))
 assert(not CreateFrame("Frame",nil,nil,"NotSecureFrameTemplate"):IsProtected())
 "#,
        )
        .exec()?;
    sim.combat(true)?;
    sim.lua.load(r#"assert(Secure:GetAttribute("state-fight")=="combat")
 assert(not pcall(UnregisterStateDriver,Secure,"fight"))
 for _,fn in ipairs({Secure.Hide,Secure.ClearAllPoints,Secure.SetWidth,Secure.SetParent,Secure.Disable}) do
    local ok,err=pcall(fn,Secure,1)
    assert(not ok and err:find("ADDON_ACTION_BLOCKED"))
 end"#).exec()?;
    sim.click(640., 400., "LeftButton")?;
    sim.combat(false)?;
    sim.lua.load(r#"assert(clicked and not IsHardwareEvent() and Secure:GetAttribute("state-fight")=="free")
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
    for positive in [false, true] {
        if positive {
            sim.lua.load("C_Sound.probe=true").exec()?
        }
        sim.lua.load("WowCompanion_TaintAudit.Start()").exec()?;
        for _ in 0..8 {
            sim.tick(0.016)?
        }
        let result: mlua::Table = sim
            .lua
            .load("return WowCompanion_TaintAudit.result")
            .eval()?;
        assert!(result.get::<bool>("done")?);
        assert_eq!(result.get::<u32>("count")?, positive as u32);
    }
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

#[test]
fn snapshot_and_restore_eliminates_all_cross_test_leaks() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load(
            r#"
        local shared = 10
        local box = { a = 1, b = { nested = "clean" } }
        function get_state() return shared, box.a, box.b.nested end
        function set_shared(v) shared = v end
        function mutate_box(a, n) box.a, box.b.nested, box.extra = a, n, "leak" end

        local env = { tag = "orig" }
        function read_env() return tag end
        setfenv(read_env, env)

        local frame = CreateFrame("Frame", "SnapFrame", UIParent)
        frame:SetSize(100, 40)
        frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 10, -20)
        frame.custom = "before"
        local fired = 0
        frame:RegisterEvent("SNAP_TEST")
        frame:SetScript("OnEvent", function() fired = fired + 1 end)
        function get_fired() return fired end
    "#,
        )
        .exec()?;
    let snap = sim.snapshot()?;
    let serial_before: String = sim.lua.load("return tostring({})").eval()?;
    let time_before: f64 = sim.lua.load("return GetTime()").eval()?;
    sim.restore(&snap)?;

    // Plant heavy mutations across globals, upvalues, fenv, metatables, widgets, events, timers, combat.
    sim.lua
        .load(
            r#"
        LEAKED_GLOBAL = { poison = true }
        set_shared(999)
        mutate_box(77, "dirty")
        setfenv(read_env, { tag = "mutated" })
        SnapFrame:SetSize(500, 500)
        SnapFrame.custom = "after"
        SnapFrame.leakedField = true
        SnapFrame:Hide()
        local rogue = CreateFrame("Frame", "RogueFrame", UIParent)
        rogue:SetSize(20, 20)
        rogue:Show()
        C_Timer.After(0.01, function() LEAKED_TIMER = true end)
        C_Sound.probe = 123
    "#,
        )
        .exec()?;
    sim.combat(true)?;
    sim.event("SNAP_TEST", ())?;
    sim.tick(0.5)?;
    assert_eq!(sim.lua.load("return get_fired()").eval::<i32>()?, 1);
    assert_eq!(sim.lua.load("return LEAKED_TIMER").eval::<bool>()?, true);

    // Restore snapshot: every single mutation must vanish without a trace.
    sim.restore(&snap)?;
    let serial_after: String = sim.lua.load("return tostring({})").eval()?;
    let time_after: f64 = sim.lua.load("return GetTime()").eval()?;
    assert_eq!(serial_before, serial_after);
    assert_eq!(time_before, time_after);
    sim.lua
        .load(
            r#"
        assert(LEAKED_GLOBAL == nil, "leaked global")
        assert(LEAKED_TIMER == nil, "leaked timer")
        assert(C_Sound.probe == nil, "leaked blizzard table write")
        assert(RogueFrame == nil, "leaked named frame")
        assert(not InCombatLockdown(), "leaked combat state")
        local s, a, n = get_state()
        assert(s == 10 and a == 1 and n == "clean", tostring(s).."/"..tostring(a).."/"..tostring(n))
        assert(read_env() == "orig", "leaked fenv")
        assert(SnapFrame:IsShown() and SnapFrame:GetWidth() == 100 and SnapFrame:GetHeight() == 40)
        assert(SnapFrame.custom == "before" and SnapFrame.leakedField == nil)
        assert(get_fired() == 0, "leaked upvalue counter")
    "#,
        )
        .exec()?;
    // Timer from before restore must not fire on subsequent tick.
    sim.tick(1.0)?;
    sim.lua
        .load("assert(LEAKED_TIMER == nil, 'stale timer fired after restore')")
        .exec()?;
    // Repeat restore to confirm snapshots are reusable and non-destructive.
    sim.restore(&snap)?;
    assert_eq!(sim.lua.load("return GetTime()").eval::<f64>()?, time_before);
    Ok(())
}

#[test]
fn snapshot_rejects_live_coroutines_and_restores_full_companion_boot() -> mlua::Result<()> {
    let sim = simulator();
    sim.lua
        .load("LIVE_CO = coroutine.create(function() coroutine.yield(1) end) coroutine.resume(LIVE_CO)")
        .exec()?;
    let err = sim.snapshot().err().expect("live coroutine must fail snapshot");
    assert!(err.to_string().contains("live coroutine"), "{err}");

    // Finish the coroutine -> dead coroutine is immutable and snapshots cleanly.
    sim.lua.load("coroutine.resume(LIVE_CO)").exec()?;
    let _ = sim.snapshot()?;

    // Full production Companion boot -> snapshot -> mutate -> restore -> clean taint & state.
    let full = simulator();
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
    full.boot(&root)?;
    full.lua.load(include_str!("../src/session.lua")).exec()?;
    let snap = full.snapshot()?;
    let widgets_before = full.lua.app_data_ref::<Tree>().unwrap().widgets().count();
    full.lua
        .load(
            r#"
        C_Sound.probe = "taint"
        PLANTED_LEAK = 42
        Navigate("compendium:home")
        Resize("large")
    "#,
        )
        .exec()?;
    full.tick(0.5)?;
    assert!(full.lua.app_data_ref::<Tree>().unwrap().widgets().count() > widgets_before);

    full.restore(&snap)?;
    assert_eq!(
        full.lua.app_data_ref::<Tree>().unwrap().widgets().count(),
        widgets_before
    );
    full.lua
        .load(
            r#"
        assert(PLANTED_LEAK == nil and C_Sound.probe == nil)
        assert(not WowCompanionLog or not WowCompanionLog:IsVisible())
        WowCompanion_TaintAudit.Start()
    "#,
        )
        .exec()?;
    for _ in 0..8 {
        full.tick(0.016)?;
    }
    let count: u32 = full
        .lua
        .load("return WowCompanion_TaintAudit.result.count")
        .eval()?;
    assert_eq!(count, 0);

    // Restoring with GC must also restore Lua stack/CallInfo/string-table capacities so
    // allocation measurements repeat byte-for-byte across resets (no period-2 stack growth drift).
    let measure = r#"
        collectgarbage("collect")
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
        full.restore_with_gc(&snap, true)?;
        allocs.push(full.lua.load(measure).eval::<f64>()?);
    }
    assert_eq!(allocs[0], allocs[1]);
    assert_eq!(allocs[1], allocs[2]);
    assert_eq!(allocs[2], allocs[3]);
    Ok(())
}
