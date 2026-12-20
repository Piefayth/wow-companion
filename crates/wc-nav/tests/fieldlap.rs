//! Exercise installed `FieldLap.lua` against two HUDs in Lua 5.1.

#[macro_use]
extern crate wc_tickets;

use mlua::Table;
use std::path::PathBuf;

use wc_nav::{fieldlap, harness, places};

fn checkout() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_path_buf()
}

fn parse_allow_gate(src: &str) -> Option<(String, String)> {
    // Match `first~="<A>" or <var>~="<B>"`
    let idx = src.find("first~=\"")?;
    let rest = &src[idx + 8..];
    let end1 = rest.find('"')?;
    let first = rest[..end1].to_string();
    let rest2 = &rest[end1 + 1..];
    let idx2 = rest2.find("~=\"")?;
    let rest3 = &rest2[idx2 + 3..];
    let end2 = rest3.find('"')?;
    let last = rest3[..end2].to_string();
    Some((first, last))
}

fn table_to_trace(t: &Table) -> fieldlap::TraceData {
    let schema: i64 = t.get("schema").unwrap();
    let result: String = t.get("result").unwrap();
    let rows_t: Table = t.get("rows").unwrap();
    let mut rows = Vec::new();
    for i in 1..=rows_t.raw_len() {
        rows.push(rows_t.get::<String>(i).unwrap());
    }
    let events_t: Table = t.get("events").unwrap();
    let mut events = Vec::new();
    for i in 1..=events_t.raw_len() {
        events.push(events_t.get::<String>(i).unwrap());
    }
    fieldlap::TraceData {
        schema,
        result,
        rows,
        events,
    }
}

#[test]
fn fieldlap_and_companion_hud() {
    let root = checkout();
    let Some(player) = wow_companion_settings::player_dir() else {
        eprintln!("skip fieldlap: companion data home unavailable");
        return;
    };
    let src_path = player
        .join("addons")
        .join("WowCompanion_Preferences")
        .join("FieldLap.lua");
    if !src_path.is_file() {
        eprintln!("skip fieldlap: private addon absent ({})", src_path.display());
        return;
    }
    let src_text = std::fs::read_to_string(&src_path).unwrap();
    let (allow_first, allow_last) =
        parse_allow_gate(&src_text).expect("character gate not found in FieldLap.lua");

    let lua = places::lua_runtime().unwrap();
    harness::install_kept(&lua, &root).unwrap();
    lua.load(harness::ARROW_STAND_IN).exec().unwrap();
    let arrow_src = std::fs::read(root.join("addon/WowCompanion_Nav/Arrow.lua")).unwrap();
    lua.load(&arrow_src).set_name("Arrow.lua").exec().unwrap();
    lua.load(
        r#"
        Maps[3010] = {name = "lab", cont = 1, north0 = 20, west0 = 40}
        Fight = true; PROVIDED.aim(3010, 0, 0, "slope fixture")
        realObservation = WC.Arrow.Observation
        t = 0; first = 'Other'; last = 'Tester'; n = 50.10244152 * 100; w = 68.65806612 * 100
        function unit(x) return x end
        WC = {Module = function() mod = {Event = function(self, k, f) events[k] = f end}; return mod end, Say = function(s) msg = s end}
        events = {}; providers = {}; function WC.Provide(k, n, o) providers[n] = o end
        function WC.Use(k) return k == 'nav' and nav or providers.Polestar end
        function WC.Has() return 'WowCompanion_Nav' end
        function UnitName() return first, last end
        function UnitPosition() return n, w, 0, 1 end
        function GetPlayerFacing() return 0 end
        function GetUnitSpeed() return 7 end
        GetTimePreciseSec = function() return t end
        GetServerTime = function() return 9 end
        GetBuildInfo = function() return '1', '71309' end
        C_AddOns = {GetAddOnMetadata = function() return 'test' end}
        InCombatLockdown = function() return false end; issecretvalue = function() return false end; SlashCmdList = {}
        function frame()
            return {Show = function(self) self.shown = true end, Hide = function(self) self.shown = false end, SetScript = function(self, k, f) self[k] = f end,
            GetNumPoints = function() return 1 end, GetPoint = function() return 'TOP', UIParent, 'TOP', 0, -150 end,
            ClearAllPoints = function() end, SetPoint = function(self, s) self.anchor = s end, GetEffectiveScale = function() return 1 end,
            GetCenter = function() return 200 end, GetWidth = function() return 800 end, IsVisible = function() return true end,
            GetEffectiveAlpha = function() return 1 end, IsShown = function() return true end}
        end
        CreateFrame = function() watcher = frame(); return watcher end; UIParent = frame(); hud = frame()
        WC.Arrow = {Display = function() return token, 'route', 0, hud end}
        nav = {world = function(_, x, y) return 1, x * 100, y * 100 end, aim = function(_, x, y) token = {}; gx = x * 100; gy = y * 100; return true end,
            release = function() token = nil end}
        a = {frame = frame(), dial = frame(), body = frame(), GetMode = function() return mode or 'travel' end, IsBusy = function() return false end, GetAngle = function() return 0.2 end}
        Polestar = {Get = function(k) return k == 'nav.arrow' end, ArrowHidden = function() return false end,
            Nav = {arrow = a, IsOverride = function() return who ~= nil end, IsHeld = function() return false end, HiddenWithGuide = function() return false end,
            API = {Active = function() return who ~= nil, who end, Navigate = function(owner, _, x, y) who = owner; px = x; py = y; return true end,
            Cancel = function(owner) if owner == who then who = nil end end}}}
        "#,
    )
    .exec()
    .unwrap();
    let nav_prov = std::fs::read(root.join("addon/WowCompanion/Providers/Nav.lua")).unwrap();
    lua.load(&nav_prov).set_name("Providers/Nav.lua").exec().unwrap();
    lua.load(&src_text).set_name("FieldLap.lua").exec().unwrap();
    lua.globals().set("ALLOW_FIRST", allow_first).unwrap();
    lua.globals().set("ALLOW_LAST", allow_last).unwrap();
    lua.load(
        r#"
        mod:Enable(); events.PLAYER_LOGIN(); assert(not WC.FieldLap)
        first = ALLOW_FIRST; last = 'WrongLast'; events.PLAYER_LOGIN(); assert(not WC.FieldLap)
        last = ALLOW_LAST; events.PLAYER_LOGIN(); assert(WC.FieldLap)
        who = 'player'; WC.FieldLap(); assert(not WCLapLog and who == 'player'); who = nil
        token = {}; WC.FieldLap(); assert(not WCLapLog and token); token = nil
        local start = n; n = 0; WC.FieldLap(); assert(token and not WCLapLog and not who); local staging = token; WC.FieldLap(); assert(token == staging); WC.FieldLap('stop'); assert(not token); n = 0; WC.FieldLap(); n = start
        WC.FieldLap(); assert(WCLapLog and hud.anchor == 'LEFT')
        for i = 1, 4 do
            assert(math.abs(px * 10000 - gx) < 1e-8 and math.abs(py * 10000 - gy) < 1e-8)
            t = t + 0.13; watcher:OnUpdate(.02); WC.FieldLap(); assert(WCLapLog.result == 'recording' and gx ~= n)
            WC.FieldLap('mark'); n = gx; w = gy; t = t + .11; mode = 'arrived'; watcher:OnUpdate(.03); WC.FieldLap(); mode = nil
        end
        assert(WCLapLog.result == 'complete' and #WCLapLog.rows == 8 and not token and not who and not watcher.shown and hud.anchor == 'TOP')
        saved = WCLapLog; WC.FieldLap(); assert(saved == WCLapLog)
        WC.FieldLap('new'); local other = {}; token = other; who = 'new user aim'; t = t + 0.2; watcher:OnUpdate(.02)
        assert(WCLapLog.result == 'destination replaced' and who == 'new user aim' and token == other)
        "#,
    )
    .exec()
    .unwrap();

    let saved: Table = lua.globals().get("saved").unwrap();
    let (rows, out) = fieldlap::report(&table_to_trace(&saved)).unwrap();
    assert_eq!(rows.len(), 8);
    assert_eq!(out.len(), 17);
    assert_eq!(
        out.iter().filter(|s| s.contains("no visible needle 1/2")).count(),
        4,
        "{out:?}"
    );

    // Without Travel, Arrow refuses to fabricate a bearing ("Travel unavailable").
    let a_lua = places::lua_runtime().unwrap();
    harness::install_kept(&a_lua, &root).unwrap();
    a_lua.load(harness::ARROW_STAND_IN).exec().unwrap();
    a_lua.load(&arrow_src).set_name("Arrow.lua").exec().unwrap();
    a_lua
        .load(
            r#"
            function LOAD_TRAVEL() end
            ARROW_FRAME.IsVisible = function(self) return self:IsShown() end
            ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
            Maps[3010] = {name = "lab", cont = 1, north0 = 20, west0 = 40}
            local id, m, a = WC.Arrow.Display(); assert(id == nil and a == nil)
            PROVIDED.aim(3010, 0, 0, "test")
            id, m, a = WC.Arrow.Display(); assert(id and a == nil)
            ARROW_FRAME:OnUpdate()
            local live, mode, angle = WC.Arrow.Display(); assert(live == id and mode == "Travel unavailable" and angle == nil)
            "#,
        )
        .exec()
        .unwrap();

    // Actual Companion HUD on synthetic ground
    let m = harness::one_scene(&root, harness::ground_default(0.0), vec![], &[]).unwrap();
    let w_lua = harness::game(&root, &m, true).unwrap();
    w_lua
        .load(
            r#"
            ARROW_FRAME.IsVisible = function(self) return self:IsShown() end
            ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
            Player.north, Player.west = 10, 10
            Maps[3010] = {name = "lab", cont = 1, north0 = 30, west0 = 50}
            local id, m, a = WC.Arrow.Display(); assert(id == nil and a == nil)
            PROVIDED.aim(3010, 0, 0, "test")
            id, m, a = WC.Arrow.Display(); assert(id and a == nil)
            for i = 1, 40 do ARROW_FRAME:OnUpdate(1/60); RunJobs(100); if select(3, WC.Arrow.Display()) then break end end
            local live, mode, angle = WC.Arrow.Display(); assert(live == id and angle and math.abs(angle - math.atan2(40, 20)) < 0.00001, tostring(mode) .. "," .. tostring(angle))
            Player.taxi = true; ARROW_FRAME:OnUpdate(1/60); assert(select(3, WC.Arrow.Display()) == nil)
            PROVIDED.aim(3010, 0, 0, "test"); assert(WC.Arrow.Display() ~= id and select(3, WC.Arrow.Display()) == nil)
            PROVIDED.release(); assert(WC.Arrow.Display() == nil)
            "#,
        )
        .exec()
        .unwrap();

    // Hill (schema 2)
    lua.load(
        r#"
        token = nil; who = nil; IsFalling = function() return fall or false end
        IsSwimming = function() return false end; IsFlying = IsSwimming; IsMounted = function() return mount or false end
        WC.Arrow.Observation = realObservation
        local city = WCLapLog
        WC.FieldLap('slope'); assert(token and not WCSlopeLog); n = gx; w = gy
        mount = true; WC.FieldLap('slope'); assert(not WCSlopeLog); mount = false
        WC.FieldLap('slope'); local hill = WCSlopeLog[1]; assert(hill.schema == 2 and #hill.rows == 1)
        local x, y = gx, gy; WC.FieldLap('slope'); assert(gx == x and gy == y and hill.events[2]:find('player ended short', 1, true))
        WC.FieldLap('slope'); assert(#hill.events == 3); n = gx; w = gy; WC.FieldLap('slope')
        local basex, basey = gx, gy; n = gx; w = gy; WC.FieldLap('slope'); assert(gx == x and gy == y)
        local before = #hill.rows; t = t + 0.01; fall = true; watcher:OnUpdate(.01); assert(#hill.rows == before + 1)
        n = x; w = y; WC.FieldLap('slope'); assert(gx == x and gy == y)
        t = t + .01; fall = false; watcher:OnUpdate(.01); WC.FieldLap('slope')
        n = gx; w = gy; WC.FieldLap('slope'); n = gx; w = gy; WC.FieldLap('slope')
        assert(hill.result == 'complete' and city == WCLapLog and not token and not who); sh = hill
        WC.FieldLap('slope'); n = gx; w = gy; WC.FieldLap('slope'); events.PLAYER_LEAVING_WORLD()
        assert(WCSlopeLog[1] == hill and WCSlopeLog[2].result == 'left world' and WCLapLog == city)
        WC.FieldLap('slope'); WC.Arrow.Observation = function() error('unreadable sample') end
        t = t + .11; watcher:OnUpdate(.01)
        assert(WCSlopeLog[3].result:find('unreadable sample', 1, true) and not watcher.shown and not token and not who)
        "#,
    )
    .exec()
    .unwrap();

    let sh: Table = lua.globals().get("sh").unwrap();
    let (srows, sout) = fieldlap::slope_report(&table_to_trace(&sh), |_, _| Some((0.0, 1.22))).unwrap();
    assert_eq!(sout.iter().filter(|v| v.contains("at endpoint")).count(), 3);
    assert!(sout[1].contains("ended short"));
    assert!(srows.iter().any(|(r, _, _)| r[13] == "1"));
    assert!(srows.iter().all(|(r, _, _)| r[17] == "-"));
}
