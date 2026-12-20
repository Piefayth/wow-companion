use super::score::{self, Frame, Stats};
use serde_json::{Value, json};
use std::{
    f64::consts::{PI, TAU},
    fs,
    path::PathBuf,
};
use wowsim_core::{
    lua_ffi::{self as ffi, Error, LUA_GLOBALSINDEX, Result, lua_State},
    offline::arrow,
    vm::Simulator,
};

fn game() -> Result<Simulator> {
    let mut sim = arrow::mesh(None)?;
    arrow::file(&mut sim, "WowCompanion/Background.lua")?;
    sim.exec_named(include_str!("hud.lua"), "@hud.lua")?;
    Ok(sim)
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

fn run(vm: &Simulator, r: &Value) -> Result<Value> {
    let l = vm.raw_state();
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

#[derive(clap::Args)]
pub(super) struct Options {
    #[arg(long)]
    capture: Option<PathBuf>,
    #[arg(long)]
    walks: Option<PathBuf>,
    #[arg(long)]
    json: Option<PathBuf>,
    #[arg(long)]
    list: bool,
    names: Vec<String>,
}
pub(super) fn execute(args: Options) -> super::Result<()> {
    if let Some(path) = args.capture {
        return super::capture(&path);
    }
    let mut vm = game()?;
    vm.call_chunk_json("masters=...", "@masters", &json!(arrow::MASTERS))?;
    let cases = vm.eval_json(include_str!("cases.lua"), "@cases.lua", &Value::Null)?;
    let mut trips = cases.as_array().ok_or("expected array of trips")?.clone();
    if let Some(path) = args.walks {
        trips.extend(serde_json::from_slice::<Vec<Value>>(&wowsim_core::record::read(path)?)?)
    }
    trips.sort_by_key(|r| r["name"].to_string());
    for name in &args.names {
        if !trips.iter().any(|r| r["name"] == *name) {
            return Err(format!("unknown trip {name}. See --list").into());
        }
    }
    let mut scores = vec![];
    for r in trips {
        let name = r["name"].as_str().ok_or("missing name")?;
        if !args.names.is_empty() && !args.names.iter().any(|n| n == name) {
            continue;
        }
        if args.list {
            println!("{name}");
            continue;
        }
        let row = run(&game()?, &r).map_err(|e| format!("{name}: {e}"))?;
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
        if let Some(path) = args.json {
            fs::write(path, serde_json::to_vec_pretty(&report)?)?
        }
    }
    Ok(())
}

fn check(r: &Value) -> bool {
    let name = r["name"].as_str().unwrap_or("");
    let visible = r["visible"] == true || r["visible"].as_u64().is_some_and(|v| v > 0);
    if name.starts_with("passage-")
        || name.starts_with("coast-")
        || matches!(
            name,
            "pier-lip"
                | "pier-return"
                | "harbor"
                | "lift"
                | "org-to-bluff"
                | "capitals"
                | "ragefire"
                | "gnomeregan"
                | "to-flight"
                | "t303-2-1"
                | "ferry-mounted"
        )
    {
        let goal = if matches!(name, "gnomeregan" | "ragefire") {
            "entrance"
        } else {
            "near"
        };
        if !visible || r["result"] != goal || ["gaps", "stale", "noLine"].iter().any(|k| r[k] != 0)
        {
            return false;
        }
    }
    match name {
        "t303-2-1" | "ferry-mounted" => r["choice"] == "slower declined",
        "harbor" => r["taken"] == json!(["ride"]),
        "lift" => r["taken"] == json!(["lift"]),
        "gossip-474771" | "gossip-448445" => r["routes"].as_array().is_some_and(|routes| {
            routes.iter().skip(1).all(|route| {
                let p = &route["plan"];
                let c = &p["change"];
                c["reason"] == p["why"]
                    && ["oldPrice", "newPrice", "oldBearing", "newBearing"]
                        .iter()
                        .all(|k| c[k].is_number())
            })
        }),
        "gossip-455805" => visible && !r["issues"].to_string().contains("Need your floor"),
        "mailInfo-493829" | "auctioneer-475440" | "auctioneer-408801" | "cenarion-mailbox"
        | "orgrimmar-mailbox" => {
            visible
                && r["startContact"] == "exact"
                && r["goalContact"] == "exact"
                && (!name.ends_with("-mailbox") || (r["result"] == "near" && r["gaps"] == 0))
        }
        _ => !name.is_empty(),
    }
}
pub(super) fn verify(path: PathBuf) -> super::Result<()> {
    let report: Value = serde_json::from_slice(&wowsim_core::record::read(path)?)?;
    let failures: Vec<_> = report["trips"]
        .as_array()
        .ok_or("expected trips")?
        .iter()
        .filter(|r| !check(r))
        .map(|r| format!("{} {} {}", r["name"], r["result"], r["issues"]))
        .collect();
    if failures.is_empty() {
        Ok(())
    } else {
        Err(failures.join("\n").into())
    }
}
