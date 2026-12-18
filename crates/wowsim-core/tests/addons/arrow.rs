mod navigation;

use super::fixtures::{addon, kept, signatures, simulator};
use serde_json::{Value, json};
use std::{
    f64::consts::{PI, TAU},
    ffi::c_int,
    fs,
    sync::OnceLock,
};
use wowsim_core::{
    assets::Assets,
    lua_ffi::{self as ffi, LUA_GLOBALSINDEX, Result, lua_State},
    vm::Simulator,
};

const MASTERS: &[u32] = &[
    10, 11, 13, 17, 18, 20, 21, 22, 23, 25, 29, 30, 38, 40, 42, 44, 48, 53, 55, 56, 58, 61, 69, 70,
    72, 75, 76, 77, 79, 80, 559, 3203, 3242,
];

unsafe extern "C-unwind" fn load_map(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let name = ffi::arg_string(l, 1)?;
            let id = name
                .strip_prefix("WowCompanion_Walk")
                .ok_or("unexpected map name")?;
            let file = if id.contains('_') {
                "Tiles.lua"
            } else {
                "Map.lua"
            };
            let rel = format!("{name}/{file}");
            let bytes = fs::read(addon().join(&rel)).map_err(|e| format!("{rel}: {e}"))?;
            ffi::load_chunk(l, &bytes, &format!("@{rel}"))
                .and_then(|()| ffi::pcall(l, 0, 0))
                .map_err(|e| e.0)?;
            ffi::lua_pushboolean(l, 1);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn has_map(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let name = ffi::arg_string(l, 1)?;
            ffi::lua_pushboolean(l, addon().join(name).is_dir() as c_int);
            Ok(1)
        })
    }
}

fn file(sim: &mut Simulator, rel: &str) -> Result<()> {
    sim.exec_file_named(&addon().join(rel), &format!("@{rel}"))
}
fn case(sim: &mut Simulator, name: &str) -> Result<()> {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/addons/arrow");
    sim.exec_file(&std::path::Path::new(path).join(format!("{name}.lua")))
}

fn game() -> Result<Simulator> {
    static METHODS: OnceLock<Value> = OnceLock::new();
    let methods = METHODS.get_or_init(|| {
        let mut methods = json!({});
        for line in signatures().lines() {
            if let Some((_, method)) = line.split_once('(').and_then(|(n, _)| n.split_once(':')) {
                methods[method] = json!(true);
            }
        }
        methods
    });
    let mut sim = simulator()?;
    sim.call_host_chunk_json(
        r#"
        local methods=...
        function Widget(k) return methods[k] end
        function Unknown(k) error("unknown widget method "..k,3) end
        CPU_MS=debugprofilestop
        WORK_INSTRUCTIONS=debug.instructions
    "#,
        "@methods",
        methods,
    )?;
    kept(&mut sim)?;
    case(&mut sim, "stand_in")?;
    sim.exec("InstallKept(WC) function WC.Saved(_, name) _G[name] = _G[name] or {} end")?;
    Ok(sim)
}

fn mesh() -> Result<Simulator> {
    let mut sim = game()?;
    for name in ["TravelData", "Travel", "Plan", "Walk"] {
        file(&mut sim, &format!("WowCompanion_Travel/{name}.lua"))?;
    }
    file(&mut sim, "WowCompanion_Nav/Arrow.lua")?;
    unsafe {
        ffi::set_field_cfunc(sim.raw_state(), LUA_GLOBALSINDEX, c"LoadMap", load_map);
        ffi::set_field_cfunc(sim.raw_state(), LUA_GLOBALSINDEX, c"HasMap", has_map);
    }
    sim.exec("C_AddOns.IsAddOnLoadable=HasMap C_AddOns.LoadAddOn=LoadMap Enum.CompressionMethod={Zlib=1}")?;
    Ok(sim)
}
fn runner(fps: u32) -> Result<Simulator> {
    let mut sim = mesh()?;
    sim.exec(&format!(
        "FPS={fps} FRAMES=7200 WC.Kept=function() return {{}} end"
    ))?;
    file(&mut sim, "WowCompanion/Background.lua")?;
    sim.exec_named(
        concat!(
            "return (function(...)\n",
            include_str!("arrow/plan_replay.lua"),
            "\nend)(LoadMap,HasMap)"
        ),
        "@plan_replay.lua",
    )?;
    sim.exec_host(
        r#"
        -- A simulated competitor owns its entire granted slice. Advance the
        -- same clock the scheduler reads without burning CPU in a spin loop.
        HEARTH={name="Hearthstone",cast=10,c=1,x=1677.59,y=-4315.71,z=61.17}
        local elapsed,work=0,CPU_MS
        function CPU_MS() return elapsed+work() end
        function ConsumeSlice(stop)
            BUSY=BUSY+1
            elapsed=elapsed+math.max(0,stop-debugprofilestop())
        end
    "#,
        "@scheduler",
    )?;
    Ok(sim)
}

#[test]
fn scripted_routes() -> Result<()> {
    for name in [
        "footing_and_drawn",
        "challenge_costs",
        "pending_pairs",
        "floor_unknown",
        "jump_first",
        "recovery_and_paint",
    ] {
        let mut sim = game()?;
        file(&mut sim, "WowCompanion_Nav/Arrow.lua")?;
        case(&mut sim, name)?;
    }
    let mut sim = simulator()?;
    kept(&mut sim)?;
    case(&mut sim, "errands")?;
    sim.exec("InstallKept(WC) WC.Saved=function(_,n) _G[n]={} end WC.Module=function() return {} end WC.Safely=function(_,fn,...) return fn(...) end")?;
    file(&mut sim, "WowCompanion/Aim.lua")?;
    file(&mut sim, "WowCompanion_Errands/Route.lua")?;
    case(&mut sim, "errands_check")
}

fn travel() -> Result<Simulator> {
    let mut sim = game()?;
    let mut files = Vec::new();
    for name in ["TravelData", "Travel", "Plan"] {
        files.push(fs::read_to_string(
            addon().join(format!("WowCompanion_Travel/{name}.lua")),
        )?);
    }
    files.push(include_str!("arrow/walk.lua").into());
    sim.call_host_chunk_json(
        "local files=... function LOAD_TRAVEL() for _,src in ipairs(files) do assert(loadstring(src))() end end",
        "@lazy",
        &json!(files),
    )?;
    Ok(sim)
}

#[test]
fn flight_charts() -> Result<()> {
    let mut sim = travel()?;
    sim.exec("Maps[3000]={name='Here',cont=1,north0=0,west0=0} Player.speed=7 Player.run=7 LOAD_TRAVEL()")?;
    file(&mut sim, "WowCompanion_Nav/Arrow.lua")?;
    case(&mut sim, "charts")?;
    case(&mut sim, "chart_replay")
}

#[test]
fn display() -> Result<()> {
    fn sessions(first: bool) -> Result<bool> {
        let mut sim = travel()?;
        file(&mut sim, "WowCompanion_Nav/Arrow.lua")?;
        let last = sim
            .eval_json(include_str!("arrow/display.lua"), "@display", &json!(first))?
            .as_bool()
            .unwrap();
        if last {
            case(&mut sim, "challenges")?;
            case(&mut sim, "carried_stops")?;
        }
        Ok(last)
    }
    let other = std::thread::spawn(|| sessions(false));
    let here = sessions(true);
    let there = other.join().unwrap();
    assert_ne!(here?, there?, "expected one set of crown checks");
    Ok(())
}

#[test]
fn floor_routes() -> Result<()> {
    mesh()?.exec_named(
        concat!(
            include_str!("arrow/floors.lua"),
            include_str!("arrow/floor_routes.lua")
        ),
        "@floor_routes",
    )
}

#[test]
fn floor_guide() -> Result<()> {
    let mut sim = mesh()?;
    case(&mut sim, "contacts")?;
    file(&mut sim, "WowCompanion/Aim.lua")?;
    case(&mut sim, "guide")?;
    for name in [
        "Harvest_Checklist/Grid",
        "Harvest_Checklist/Places",
        "Harvest_Checklist/BookStore",
        "WowCompanion_Compendium/BookGuide",
    ] {
        file(&mut sim, &format!("{name}.lua"))?;
    }
    case(&mut sim, "guide_start")?;
    sim.exec_named(
        concat!(
            include_str!("arrow/floors.lua"),
            include_str!("arrow/floor_guide.lua")
        ),
        "@floor_guide",
    )
}

#[test]
fn floor_dispatch() -> Result<()> {
    for start in [
        [-2064.300048828125, -369.3000183105469, -6.5],
        [-1276.5, 95.4000015258789, 128.886],
    ] {
        mesh()?.call_chunk_json(
            include_str!("arrow/floor_dispatch.lua"),
            "@floor_dispatch",
            &json!(start),
        )?;
    }
    Ok(())
}
#[test]
fn moving_cold_start() -> Result<()> {
    let mut sim = mesh()?;
    sim.call_chunk_json(
        "WowCompanionNavKnown={} for _,n in ipairs(...) do WowCompanionNavKnown[n]=true end",
        "@masters",
        &json!(MASTERS),
    )?;
    case(&mut sim, "moving_cold_start")
}
#[test]
fn loader() -> Result<()> {
    let mut sim = runner(60)?;
    sim.exec("RUNNER=Made[#Made]")?;
    file(&mut sim, "Harvest_Checklist/Sources.lua")?;
    case(&mut sim, "loader")
}
#[test]
fn narrow_passage() -> Result<()> {
    case(&mut mesh()?, "narrow_passage")
}
#[test]
fn tour_contacts() -> Result<()> {
    case(&mut mesh()?, "tour_contacts")
}
#[test]
fn target_moves() -> Result<()> {
    case(&mut mesh()?, "target_moves")
}

fn walking() -> Result<Simulator> {
    let mut sim = mesh()?;
    file(&mut sim, "WowCompanion/Background.lua")?;
    sim.exec("debugprofilestop=CPU_MS WC.Problem=error WowCompanionNavKnown={}")?;
    Ok(sim)
}
#[test]
fn durotar_leg_11() -> Result<()> {
    let mut sim = walking()?;
    sim.exec("Harvest={Height=function(done) done(Player.z) return true end}")?;
    case(&mut sim, "durotar")
}
#[test]
fn first_direction() -> Result<()> {
    let mut sim = walking()?;
    case(&mut sim, "first_way")?;
    sim.exec(r#"
        for _,w in ipairs(Made) do if w.kind=="FontString" then WORDS=w break end end
        for id,e in pairs(WC.Travel.Data.nodes) do
            if e.c==1 and (e.side=="H" or e.side=="B") then WowCompanionNavKnown[id]=true end
        end
        local org=WC.Travel.Data.nodes[23]
        local frames,words=firstWay(org.x+30,org.y+20,1580,-4420,false,6000)
        assert(not frames and words=="Need your floor", words)
        Harvest={Height=function(done) done(Player.z) return true end}
        for _,goal in ipairs({{1580,-4420,-1.671},{330,-4700,17},{-1250,60}}) do
            for _,walking in ipairs({false,true}) do
                Player.z=30.9
                local frames,words,result=firstWay(org.x+30,org.y+20,goal[1],goal[2],walking,6000,goal[3])
                assert(frames and result=="first direction" and words=="Planning route...",result..": "..tostring(words))
            end
        end
    "#)
}

#[test]
fn walking_cost() -> Result<()> {
    let mut sim = walking()?;
    sim.exec("Harvest={Height=function(done) done(Player.z) return true end}")?;
    case(&mut sim, "walking")?;
    sim.exec("for _,id in ipairs({23,2}) do local search,total,peak=measure(id) assert(search==0 and total>=peak and peak>0) end")
}

fn request(x: f64, y: f64, z: Option<f64>, tx: f64, ty: f64) -> Value {
    json!({"c":1,"x":x,"y":y,"z":z,"to":{"c":1,"x":tx,"y":ty},"known":MASTERS,"run":7,"swim":4.72,"side":"Horde","now":1796500000,"jumps":[]})
}

fn contention(fps: u32) -> Result<()> {
    let trip = request(1707.59, -4295.71, Some(30.9), -1250., 60.);
    for tier in [0, 1, 3] {
        runner(fps)?.call_chunk_json(
            r#"
                local args=...
                WC.Schedule({key="contender",step=function(stop)
                    ConsumeSlice(stop)
                    return false
                end},args[1])
                FRAMES=600
                local text,frames=replay(args[2],"competing")
                assert(BUSY>0 and frames<FRAMES and TRACES[1].share.frames>0,text)
                assert(TRACES[1].result=="first direction" and LAST.way.legs[1].kind=="walk",text)
            "#,
            "@contention",
            &json!([tier, trip]),
        )?;
    }
    Ok(())
}
#[test]
fn contention_30hz() -> Result<()> {
    contention(30)
}
#[test]
fn contention_60hz() -> Result<()> {
    contention(60)
}

fn stationary(x: f64, y: f64, z: f64, ze: f64, jumps: bool) -> Result<()> {
    let mut sim = runner(60)?;
    let fresh = sim.snapshot();
    let trip = request(x, y, Some(z), -1198.700073, 29.6);
    for busy in [0, 4] {
        sim.restore(&fresh);
        sim.call_chunk_json(
            include_str!("arrow/stationary.lua"),
            "@stationary",
            &json!([trip, ze, jumps, busy]),
        )?;
    }
    Ok(())
}

#[test]
fn upper_walk() -> Result<()> {
    stationary(-6865.800293, 737.600037, 45.695947, 0.074429, false)
}
#[test]
fn upper_jump() -> Result<()> {
    stationary(-6865.800293, 737.600037, 45.695947, 0.074429, true)
}
#[test]
fn lower_walk() -> Result<()> {
    stationary(-6838., 736.200012, 41.986875, 0.057870, false)
}
#[test]
fn lower_jump() -> Result<()> {
    stationary(-6838., 736.200012, 41.986875, 0.057870, true)
}
#[test]
fn cross_continent_landing() -> Result<()> {
    let trip = request(-12400., 160., None, 1677.59, -4315.71);
    runner(60)?.call_chunk_json(include_str!("arrow/landing.lua"), "@landing", &trip)
}

fn gadgetzan(x: f64, y: f64) -> Value {
    let mut trip = request(x, y, None, -7126.2, -3799.8);
    trip["to"]["z"] = json!(9.078);
    trip
}

fn follow(trip: Value, cut: bool, point: Option<[f64; 2]>) -> Result<()> {
    let mut sim = runner(if point.is_some() { 60 } else { 30 })?;
    if trip["to"].get("z").is_some() {
        sim.call_chunk_json("local z=... local aim=PROVIDED.aim function PROVIDED.aim(map,x,y,name) return aim(map,x,y,name,{z=z}) end","@height",&trip["to"]["z"])?;
    }
    sim.exec_named(
        concat!(
            "return (function(...)\n",
            include_str!("arrow/follow.lua"),
            "\nend)(ConsumeSlice)"
        ),
        "@follow.lua",
    )?;
    sim.call_chunk_json(
        include_str!("arrow/ride.lua"),
        "@ride",
        &json!([trip, cut, point]),
    )
}

fn on_foot(x: f64, y: f64, tx: f64, ty: f64) -> Value {
    let mut trip = request(x, y, None, tx, ty);
    trip["known"] = json!([]);
    trip
}

#[test]
fn coast_starved() -> Result<()> {
    follow(on_foot(300., -4700., -800., -4900.), false, None)
}
#[test]
fn barrens_starved() -> Result<()> {
    follow(on_foot(-450., -2650., -2350., -1950.), false, None)
}
#[test]
fn silithus_starved() -> Result<()> {
    follow(on_foot(-7740.01, 1495.98, -6811.39, 836.74), false, None)
}
#[test]
fn silithus_cut() -> Result<()> {
    follow(on_foot(-7740.01, 1495.98, -6811.39, 836.74), true, None)
}
#[test]
fn gadgetzan_cut() -> Result<()> {
    follow(gadgetzan(-7619.8, 1392.2), true, None)
}
#[test]
fn live_points() -> Result<()> {
    for point in [[-7010.6, 1043.1], [-7064.6, 915.1]] {
        follow(gadgetzan(-7325.9, 964.4), false, Some(point))?;
    }
    Ok(())
}

#[test]
fn needle_art() {
    let tilt = 52_f64.to_radians().sin();
    assert!(128. * 2_f64.sqrt() * (PI / 64. / tilt).sin() <= 16.);
    for look in ["Arrowhead", "Broad"] {
        let mut headings = Vec::new();
        for sheet in ["Body1", "Body2", "Body3", "Body4", "Shine"] {
            let name = format!("{look}{sheet}-5");
            let path = addon().join(format!("WowCompanion_Nav/Art/{name}.tga"));
            let mut assets = Assets::default();
            assets.decode(&name, &fs::read(path).unwrap()).unwrap();
            let image = assets.get(&name).unwrap();
            assert_eq!((image.width(), image.height()), (1024, 1024));
            if sheet == "Shine" {
                continue;
            }
            for cell in 0..16 {
                let mut tip = None;
                let (mut sx, mut sy, mut count) = (0_f64, 0_f64, 0_f64);
                for y in 0..256 {
                    let row = (cell / 4 * 256 + y) * 1024 + cell % 4 * 256;
                    for x in 0..256 {
                        let alpha = image.pixels()[row + x].alpha();
                        if alpha == 0 {
                            continue;
                        }
                        assert!(
                            (8..248).contains(&x) && (8..248).contains(&y),
                            "{name} {cell} margin"
                        );
                        let dx = x as f64 - 127.5;
                        let dy = 127.5 - y as f64;
                        if alpha == 255 {
                            let d = dx * dx + (dy / tilt).powi(2);
                            if tip.is_none_or(|(max, _)| d > max) {
                                tip = Some((d, (-dx).atan2(dy / tilt)))
                            }
                        }
                        if alpha > 128 && x % 2 == 0 && y % 2 == 0 {
                            sx += dx;
                            sy += dy;
                            count += 1.;
                        }
                    }
                }
                assert!(sx.hypot(sy) <= 6. * count, "{name} {cell} centroid");
                headings.push(tip.unwrap().1)
            }
        }
        let worst = |angles: &[f64]| {
            angles
                .iter()
                .enumerate()
                .map(|(i, h)| {
                    let diff = h - i as f64 * TAU / 64.;
                    diff.sin().atan2(diff.cos()).abs().to_degrees()
                })
                .fold(0., f64::max)
        };
        assert!(worst(&headings) <= 8., "{look}");
        headings.rotate_left(16);
        assert!(worst(&headings) > 8., "quarter turn control");
    }
}
