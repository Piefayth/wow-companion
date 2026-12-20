use super::{addon, kept, signatures, simulator};
use crate::{
    lua_ffi::{self as ffi, LUA_GLOBALSINDEX, Result, lua_State},
    vm::Simulator,
};
use serde_json::{Value, json};
use std::{ffi::c_int, sync::OnceLock};

pub const MASTERS: &[u32] = &[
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
            let bytes = crate::record::lua(&addon().join(&rel), &format!("@{rel}"))
                .map_err(|e| format!("{rel}: {e}"))?;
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
            ffi::lua_pushboolean(l, crate::record::is_dir(addon().join(name)) as c_int);
            Ok(1)
        })
    }
}

pub fn file(sim: &mut Simulator, rel: &str) -> Result<()> {
    sim.exec_file_named(&addon().join(rel), &format!("@{rel}"))
}
pub fn case(sim: &mut Simulator, name: &str) -> Result<()> {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/addons/arrow");
    sim.exec_file(&std::path::Path::new(path).join(format!("{name}.lua")))
}

pub fn game() -> Result<Simulator> {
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

pub fn mesh(walk: Option<&std::path::Path>) -> Result<Simulator> {
    let mut sim = game()?;
    for name in ["TravelData", "Travel", "Plan", "Walk"] {
        if let ("Walk", Some(path)) = (name, walk) {
            sim.exec_file_named(path, "@Walk.lua")?
        } else {
            file(&mut sim, &format!("WowCompanion_Travel/{name}.lua"))?;
        }
    }
    file(&mut sim, "WowCompanion_Nav/Arrow.lua")?;
    unsafe {
        ffi::set_field_cfunc(sim.raw_state(), LUA_GLOBALSINDEX, c"LoadMap", load_map);
        ffi::set_field_cfunc(sim.raw_state(), LUA_GLOBALSINDEX, c"HasMap", has_map);
    }
    sim.exec("C_AddOns.IsAddOnLoadable=HasMap C_AddOns.LoadAddOn=LoadMap Enum.CompressionMethod={Zlib=1}")?;
    Ok(sim)
}
pub fn runner(fps: f64, walk: Option<&std::path::Path>) -> Result<Simulator> {
    let mut sim = mesh(walk)?;
    sim.exec(&format!(
        "FPS={fps} FRAMES=7200 WC.Kept=function() return {{}} end"
    ))?;
    file(&mut sim, "WowCompanion/Background.lua")?;
    sim.exec_named(
        concat!(
            "return (function(...)\n",
            include_str!("../../tests/addons/arrow/plan_replay.lua"),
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
