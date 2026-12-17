//! Offline nav experience engine. The launcher supplies the same game stand-in as test_arrow.
use base64::{Engine, engine::general_purpose::STANDARD};
use flate2::read::ZlibDecoder;
use serde_json::{Value, json};
use std::{
    f64::consts::{PI, TAU},
    ffi::{CStr, c_int, c_void},
    fs,
    io::{self, Read},
    path::Path,
    ptr,
    time::Instant,
};
use wowsim_core::{
    arena::Arena,
    lua_ffi::{self as ffi, Error, LUA_GLOBALSINDEX, Result, lua_State},
};
mod score;
use score::{Frame, Stats};

struct VmState {
    arena: Arena,
    epoch: Instant,
}

struct LuaVm {
    l: *mut lua_State,
    state: *mut VmState,
}

impl Drop for LuaVm {
    fn drop(&mut self) {
        unsafe {
            ffi::lua_close(self.l);
            drop(Box::from_raw(self.state));
        }
    }
}

unsafe extern "C" fn vm_alloc(
    ud: *mut c_void,
    ptr: *mut c_void,
    osize: usize,
    nsize: usize,
) -> *mut c_void {
    unsafe { (*(&raw mut (*ud.cast::<VmState>()).arena)).realloc(ptr, osize, nsize) }
}

unsafe fn vm_state(l: *mut lua_State) -> *mut VmState {
    let mut ud = ptr::null_mut();
    unsafe { ffi::lua_getallocf(l, &mut ud) };
    ud.cast()
}

unsafe fn open_lib(l: *mut lua_State, name: &CStr, open: ffi::lua_CFunction) -> Result<()> {
    unsafe {
        ffi::lua_pushcfunction(l, open);
        ffi::lua_pushstring(l, name.as_ptr());
        ffi::pcall(l, 1, 0)
    }
}

unsafe fn exec_file(l: *mut lua_State, path: &Path) -> Result<()> {
    let bytes = fs::read(path)?;
    let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes);
    let name = format!("@{}", path.display());
    unsafe {
        ffi::load_chunk(l, bytes, &name)?;
        ffi::pcall(l, 0, 0)
    }
}

unsafe extern "C-unwind" fn fn_clock(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let ms = (*(&raw const (*vm_state(l)).epoch)).elapsed().as_secs_f64() * 1000.;
            ffi::lua_pushnumber(l, ms);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn fn_available(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let n = ffi::arg_string(l, 1)?;
            ffi::lua_pushboolean(l, Path::new("addon").join(n).is_dir() as c_int);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn fn_load_package(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let n = ffi::arg_string(l, 1)?;
            let file = if n.matches('_').count() == 1 {
                "Map.lua"
            } else {
                "Tiles.lua"
            };
            exec_file(l, &Path::new("addon").join(n).join(file)).map_err(|e| e.0)?;
            ffi::lua_pushboolean(l, 1);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn fn_inflate(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let s = ffi::arg_bytes(l, 1)?;
            let raw = STANDARD.decode(&s).map_err(|e| e.to_string())?;
            let mut bytes = Vec::new();
            ZlibDecoder::new(raw.as_slice())
                .read_to_end(&mut bytes)
                .map_err(|e| e.to_string())?;
            ffi::push_bytes(l, &bytes);
            Ok(1)
        })
    }
}

fn game(input: &Value) -> Result<LuaVm> {
    let state = Box::into_raw(Box::new(VmState {
        arena: Arena::new(),
        epoch: Instant::now(),
    }));
    let l = unsafe { ffi::lua_newstate(vm_alloc, state.cast()) };
    if l.is_null() {
        unsafe { drop(Box::from_raw(state)) };
        return Err(Error("lua_newstate failed".into()));
    }
    let vm = LuaVm { l, state };
    unsafe {
        ffi::protect(l, |l| {
            open_lib(l, c"", ffi::luaopen_base)?;
            open_lib(l, c"table", ffi::luaopen_table)?;
            open_lib(l, c"math", ffi::luaopen_math)?;
            open_lib(l, c"string", ffi::luaopen_string)?;
            open_lib(l, c"debug", ffi::luaopen_debug)?;
            open_lib(l, c"os", ffi::luaopen_os)?;
            ffi::init_traceback(l);

            ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"clock", fn_clock);
            ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"available", fn_available);
            ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"loadPackage", fn_load_package);
            ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"inflate", fn_inflate);

            // (luagame's STRICT takes a predicate for each name set: none known, the bare widgets' methods)
            ffi::load_chunk(
                l,
                b"local k, w = ... return function(n) return k[n] == true end, function(n) return w[n] == true end",
                "@has",
            )?;
            ffi::lua_newtable(l);
            ffi::push_json(l, &input["widget"]);
            ffi::pcall(l, 2, 2)?;
            ffi::load_chunk(l, input["strict"].as_str().unwrap().as_bytes(), "@strict")?;
            ffi::lua_insert(l, -3);
            ffi::pcall(l, 2, 0)?;

            ffi::load_chunk(
                l,
                input["harness"].as_str().unwrap().as_bytes(),
                "@harness",
            )?;
            ffi::pcall(l, 0, 0)?;
            for name in [
                "Travel/TravelData",
                "Travel/Travel",
                "Travel/Plan",
                "Travel/Walk",
                "Nav/Arrow",
            ] {
                exec_file(l, Path::new(&format!("addon/WowCompanion_{name}.lua")))?;
            }
            exec_file(l, Path::new("addon/WowCompanion/Background.lua"))?;
            exec_file(
                l,
                Path::new("crates/wowsim-core/examples/nav_experience/hud.lua"),
            )?;
            Ok(())
        })?;
    }
    Ok(vm)
}

const DT: f64 = 1. / 60.;
const TURN: f64 = PI * DT;
fn wrap(rad: f64) -> f64 {
    (rad + PI).rem_euclid(TAU) - PI
}
fn xy(v: &Value) -> Result<(f64, f64)> {
    Ok((
        v["x"].as_f64().ok_or_else(|| Error("missing x".into()))?,
        v["y"].as_f64().ok_or_else(|| Error("missing y".into()))?,
    ))
}

// Advance the real frame queue between observations without inventing intermediate
// positions. Compare only the hand actually visible when the next chord starts.
fn replay(l: *mut lua_State, rows: &[Value], stats: &mut Stats) -> Result<Value> {
    let mut observations = Vec::new();
    let mut prev = xy(&rows[0])?;
    let mut facing = 0.;
    let mut time = 0.;
    let mut dt = DT;
    let mut speed = 0.;
    let origin = rows[0]["ms"]
        .as_f64()
        .ok_or_else(|| Error("missing ms".into()))?;
    for (idx, point) in rows.iter().enumerate() {
        let pos = xy(point)?;
        if idx > 0 {
            unsafe {
                ffi::protect(l, |l| {
                    ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"pose".as_ptr());
                    ffi::push_json(l, point);
                    ffi::pcall(l, 1, 0)
                })?;
            }
        }
        let frame = Frame::read(l, time, dt, facing, speed)?;
        let bearing = frame.angle.map(|a| a + facing);
        stats.see(
            &frame,
            bearing,
            time,
            pos,
            (pos.0 - prev.0, pos.1 - prev.1),
            idx + 1 == rows.len(),
        );
        observations.push(json!({"s":time,"xy":pos,"hand":bearing,"mode":frame.mode,"issue":frame.issue,"to":frame.target}));
        if idx + 1 == rows.len() {
            break;
        }
        let next = &rows[idx + 1];
        let until = (next["ms"]
            .as_f64()
            .ok_or_else(|| Error("missing ms".into()))?
            - origin)
            / 1000.;
        let (x, y) = xy(next)?;
        let delta = (x - pos.0, y - pos.1);
        if (x, y) != pos {
            stats.chord(bearing, delta);
            facing = delta.1.atan2(delta.0);
        }
        speed = delta.0.hypot(delta.1) / (until - time);
        let mut t = time;
        while t + DT < until {
            t += DT;
            let f = Frame::read(l, t, DT, facing, 0.)?;
            stats.see(&f, f.angle.map(|a| a + facing), t, pos, (0., 0.), false);
        }
        dt = until - t;
        time = until;
        prev = pos;
    }
    Ok(json!({"observations":observations,"s":time,"result":"observed"}))
}

fn follow(l: *mut lua_State, r: &Value, stats: &mut Stats) -> Result<Value> {
    let mut pos = xy(&r["from"])?;
    let mut run = r["run"]
        .as_f64()
        .ok_or_else(|| Error("missing run".into()))?;
    let mut facing = 0.;
    let mut speed = 0.;
    let mut previous = pos;
    let mut stop = String::from("horizon");
    let mut paid = 0.;
    let mut taken = Vec::new();
    let mut elapsed = 0.;
    let mut last_target = None;
    let mut perturb = r["move"].as_str().unwrap_or_default().to_owned();
    let mut steering = 0;
    let mut hold = 0;
    let mut first = true;
    let mut blocked = None;
    let mut incident = Value::Null;
    let mut visited = std::collections::HashMap::new();
    let mut returns = 0;
    let mut furthest = 0.;
    let mut last_move = 0.;
    let mut last_raw = None;
    let mut yards = 0.;
    let mut min_left = None::<f64>;
    loop {
        let now = elapsed + paid;
        let frame = Frame::read(l, now, DT, facing, speed)?;
        let bearing = frame.angle.map(|a| a + facing);
        let delta = (pos.0 - previous.0, pos.1 - previous.1);
        previous = pos;
        // arrow_follow's near-end convention. A withdrawn hand can leave stale yards.
        let reached = frame.left.is_some_and(|d| d < 3.)
            && frame.mode == "route"
            && (frame.angle.is_some() || frame.left == Some(0.));
        let act = frame.action.as_deref();
        let board = act == Some("jump")
            || reached && matches!(act, Some("lift" | "ride" | "flight" | "portal"));
        let finish = reached && (act.is_none() || act == Some("enter"));
        stats.see(&frame, bearing, now, pos, delta, board || finish);
        if stats.thrashing() {
            stop = "route thrash".into();
            break;
        }
        if finish {
            stop = if act.is_some() { "entrance" } else { "near" }.into();
            break;
        }
        if frame.target.is_some() {
            last_raw = frame.target
        }
        if let Some(left) = frame.left {
            min_left = Some(min_left.map_or(left, |v| v.min(left)))
        }
        if delta != (0., 0.) {
            yards += delta.0.hypot(delta.1);
            last_move = elapsed;
            if let Some(seq) = frame.seq {
                let state = (seq, pos.0.to_bits(), pos.1.to_bits());
                if let Some(then) = visited.insert(state, elapsed) {
                    returns += 1;
                    furthest = f64::max(furthest, elapsed - then);
                }
            }
        }
        // arrow_follow's observation horizon, excluding time aboard.
        if elapsed >= 400. {
            break;
        }
        if board {
            let (x, y, fare): (f64, f64, f64) = unsafe {
                ffi::protect(l, |l| {
                    ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"board".as_ptr());
                    ffi::pcall(l, 0, 3)?;
                    Ok((
                        ffi::arg_f64(l, -3).map_err(Error)?,
                        ffi::arg_f64(l, -2).map_err(Error)?,
                        ffi::arg_f64(l, -1).map_err(Error)?,
                    ))
                })?
            };
            paid += fare;
            taken.push(act.unwrap().to_string());
            pos = (x, y);
            previous = pos;
            speed = 0.;
            first = true;
            min_left = None;
            stats.landed();
            elapsed += DT;
            continue;
        }
        elapsed += DT;
        speed = 0.;
        let Some(hand) = bearing else {
            if !frame.busy && frame.mode != "planning" && frame.mode != "route" {
                stop = frame.mode;
                break;
            }
            continue;
        };
        if first {
            facing = hand;
            first = false
        }
        steering += 1;
        // Scripted player inputs, in seconds of steering. One half second is a keyboard quarter-turn.
        if steering == 60 {
            match perturb.as_str() {
                "wrong" | "stand" => hold = 30,
                "mount" => run = 14.,
                _ => {}
            }
        }
        if perturb == "overshoot" && last_target.is_some() && last_target != frame.target {
            hold = 30;
            perturb.clear()
        }
        last_target = frame.target;
        if hold > 0 {
            hold -= 1;
            if perturb == "stand" {
                continue;
            }
            if perturb == "wrong" {
                facing += TURN
            }
        } else {
            facing += wrap(hand - facing).clamp(-TURN, TURN)
        }
        speed = if frame.wet { 4.72 } else { run };
        let dest = (
            pos.0 + facing.cos() * DT * speed,
            pos.1 + facing.sin() * DT * speed,
        );
        let (x, y, reason): (Option<f64>, Option<f64>, Option<String>) = unsafe {
            ffi::protect(l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"move".as_ptr());
                ffi::lua_pushnumber(l, dest.0);
                ffi::lua_pushnumber(l, dest.1);
                ffi::lua_pushnumber(l, run);
                ffi::pcall(l, 3, 3)?;
                let x = if ffi::lua_type(l, -3) == ffi::LUA_TNIL {
                    None
                } else {
                    Some(ffi::arg_f64(l, -3).map_err(Error)?)
                };
                let y = if ffi::lua_type(l, -2) == ffi::LUA_TNIL {
                    None
                } else {
                    Some(ffi::arg_f64(l, -2).map_err(Error)?)
                };
                let reason = ffi::opt_string(l, -1).map_err(Error)?;
                Ok((x, y, reason))
            })?
        };
        if let Some(reason) = reason {
            speed = 0.;
            stats.blocked += 1;
            let state = (pos, hand, facing, frame.target, frame.seq);
            let target = frame.target.unwrap();
            let ray: (Option<bool>, Option<f64>) = unsafe {
                ffi::protect(l, |l| {
                    ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"sight".as_ptr());
                    ffi::lua_createtable(l, 2, 0);
                    ffi::lua_pushnumber(l, target.0);
                    ffi::lua_rawseti(l, -2, 1);
                    ffi::lua_pushnumber(l, target.1);
                    ffi::lua_rawseti(l, -2, 2);
                    ffi::pcall(l, 1, 2)?;
                    let ok = if ffi::lua_type(l, -2) == ffi::LUA_TNIL {
                        None
                    } else {
                        Some(ffi::lua_toboolean(l, -2) != 0)
                    };
                    let d = if ffi::lua_type(l, -1) == ffi::LUA_TNIL {
                        None
                    } else {
                        Some(ffi::arg_f64(l, -1).map_err(Error)?)
                    };
                    Ok((ok, d))
                })?
            };
            incident = json!({"ray":ray,"s":now,"xy":pos,"hand":hand,"facing":facing,"target":frame.target,"left":frame.left});
            if hold == 0 && !frame.busy && blocked == Some(state) {
                stop = reason;
                break;
            }
            blocked = Some(state)
        } else {
            blocked = None;
            pos = (x.unwrap(), y.unwrap());
        }
    }
    Ok(
        json!({"result":stop,"s":elapsed+paid,"carried":paid,"end":pos,"taken":taken,
        "lastBlock":incident,"lastTarget":last_raw,"revisits":returns,"maxReturnS":furthest,
        "walked":yards,"minLeft":min_left,"sinceMoveS":elapsed-last_move}),
    )
}

fn run(vm: &LuaVm, r: &Value) -> Result<Value> {
    let l = vm.l;
    unsafe {
        ffi::protect(l, |l| {
            ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"begin".as_ptr());
            ffi::push_json(l, r);
            ffi::pcall(l, 1, 0)
        })?;
    }
    let mut stats = Stats::default();
    let mut row = match r["samples"].as_array() {
        Some(rows) => replay(l, rows, &mut stats)?,
        None => follow(l, r, &mut stats)?,
    };
    let quote: Value = unsafe {
        ffi::protect(l, |l| {
            ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"compare".as_ptr());
            ffi::push_json(l, r);
            ffi::pcall(l, 1, 1)?;
            ffi::to_json(l, -1)
        })?
    };
    let best = quote["best"].as_f64();
    let ground = quote["ground"].as_f64();
    let direct = quote["direct"].as_f64();
    let lower = quote["lower"].as_f64();
    let travel = row["taken"].as_array().is_some_and(|v| {
        v.iter()
            .any(|k| matches!(k.as_str(), Some("ride" | "lift" | "flight")))
    });
    let completed = matches!(
        row["result"].as_str(),
        Some("observed" | "near" | "entrance")
    );
    let mut costs = json!({
        "name": r["name"].as_str().ok_or_else(|| Error("missing name".into()))?,
        "start": xy(&r["from"])?,
        "startMap": r["from"]["c"].as_i64().ok_or_else(|| Error("missing from.c".into()))? as i32,
        "goal": xy(&r["to"])?,
        "goalMap": r["to"]["c"].as_i64().ok_or_else(|| Error("missing to.c".into()))? as i32,
        "best": best,
        "ground": ground,
        "startContact": quote["origin"].as_str(),
        "goalContact": quote["goal"].as_str(),
        "direct": direct,
        "drops": quote["drops"].as_u64().map(|v| v as u32),
        "walkLower": lower,
        "choice": score::choice(direct, ground, lower, travel),
        "gapS": best.filter(|_| completed).map(|v| row["s"].as_f64().unwrap() - v)
    });
    row.as_object_mut()
        .unwrap()
        .append(costs.as_object_mut().unwrap());
    stats.finish(&mut row);
    Ok(row)
}

fn main() -> Result<()> {
    let input: Value = serde_json::from_reader(io::stdin()).map_err(|e| Error(e.to_string()))?;
    let vm = game(&input)?;
    let cases_val: Value = unsafe {
        ffi::protect(vm.l, |l| {
            ffi::push_json(l, &input["masters"]);
            ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"masters".as_ptr());
            ffi::load_chunk(l, include_bytes!("cases.lua"), "@cases.lua")?;
            ffi::pcall(l, 0, 1)?;
            ffi::to_json(l, -1)
        })?
    };
    let mut trips = cases_val
        .as_array()
        .ok_or_else(|| Error("cases.lua did not return an array".into()))?
        .clone();
    trips.extend(input["rows"].as_array().unwrap().iter().cloned());
    trips.sort_by_key(|r| r["name"].to_string());
    let names = input["names"].as_array().unwrap();
    for name in names {
        if !trips.iter().any(|r| r["name"] == *name) {
            return Err(Error(format!("unknown trip {name}. See --list")));
        }
    }
    let mut scores = vec![];
    for r in trips {
        if !names.is_empty() && !names.contains(&r["name"]) {
            continue;
        }
        let name = r["name"].as_str().unwrap();
        if input["listing"] == true {
            println!("{name}");
            continue;
        }
        let trip_vm = game(&input)?;
        let row = run(&trip_vm, &r).map_err(|e| Error(format!("{name}: {e}")))?;
        println!(
            "{name} {} {:.2}s best {} gaps {} blocked {} swaps {}",
            row["result"],
            row["s"].as_f64().unwrap(),
            row["best"],
            row["gaps"],
            row["blocked"],
            row["swaps"]
        );
        scores.push(row)
    }
    if !scores.is_empty() {
        let report = score::report(scores);
        println!("{}", report["overall"]);
        let path = input["out"].as_str().unwrap();
        if !path.is_empty() {
            fs::write(path, serde_json::to_vec_pretty(&report).unwrap())?
        }
    }
    Ok(())
}
