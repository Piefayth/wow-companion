//! Offline nav experience engine. The launcher supplies the same game stand-in as test_arrow.
extern crate wowsim_core;
use base64::{Engine, engine::general_purpose::STANDARD};
use flate2::read::ZlibDecoder;
use mlua::{Function, Lua, LuaSerdeExt, Result, Table};
use serde_json::{Value, json};
use std::{
    f64::consts::{PI, TAU},
    fs,
    io::{self, Read},
    path::Path,
    time::Instant,
};
mod score;
use score::{Frame, Stats};

fn game(input: &Value) -> Result<Lua> {
    let l = Lua::new();
    let g = l.globals();
    let epoch = Instant::now();
    g.set(
        "clock",
        l.create_function(move |_, ()| Ok(epoch.elapsed().as_secs_f64() * 1000.))?,
    )?;
    g.set(
        "available",
        l.create_function(|_, n: String| Ok(Path::new("addon").join(n).is_dir()))?,
    )?;
    g.set(
        "loadPackage",
        l.create_function(|l, n: String| {
            let file = if n.matches('_').count() == 1 {
                "Map.lua"
            } else {
                "Tiles.lua"
            };
            l.load(Path::new("addon").join(n).join(file).as_path())
                .exec()?;
            Ok(true)
        })?,
    )?;
    g.set(
        "inflate",
        l.create_function(|l, s: mlua::String| {
            let raw = STANDARD
                .decode(s.as_bytes())
                .map_err(mlua::Error::external)?;
            let mut bytes = Vec::new();
            ZlibDecoder::new(raw.as_slice()).read_to_end(&mut bytes)?;
            l.create_string(bytes)
        })?,
    )?;
    // (luagame's STRICT takes a predicate for each name set: none known, the bare widgets' methods)
    let has: (mlua::Function, mlua::Function) = l
        .load("local k, w = ... return function(n) return k[n] == true end, function(n) return w[n] == true end")
        .call((l.create_table()?, l.to_value(&input["widget"])?))?;
    l.load(input["strict"].as_str().unwrap()).call::<()>(has)?;
    l.load(input["harness"].as_str().unwrap()).exec()?;
    for name in [
        "Travel/TravelData",
        "Travel/Travel",
        "Travel/Plan",
        "Travel/Walk",
        "Nav/Arrow",
    ] {
        l.load(Path::new(&format!("addon/WowCompanion_{name}.lua")))
            .exec()?;
    }
    l.load(Path::new("addon/WowCompanion/Background.lua"))
        .exec()?;
    l.load(Path::new("crates/wowsim-core/examples/nav_experience/hud.lua")).exec()?;
    Ok(l)
}

const DT: f64 = 1. / 60.;
const TURN: f64 = PI * DT;
fn wrap(rad: f64) -> f64 {
    (rad + PI).rem_euclid(TAU) - PI
}
fn xy(t: &Table) -> Result<(f64, f64)> {
    Ok((t.get("x")?, t.get("y")?))
}

// Advance the real frame queue between observations without inventing intermediate
// positions. Compare only the hand actually visible when the next chord starts.
fn replay(g: &Table, rows: Table, stats: &mut Stats) -> Result<Value> {
    let tick: Function = g.get("tick")?;
    let pose: Function = g.get("pose")?;
    let mut observations = Vec::new();
    let mut prev = xy(&rows.get(1)?)?;
    let mut facing = 0.;
    let mut time = 0.;
    let mut dt = DT;
    let mut speed = 0.;
    let origin = rows.get::<Table>(1)?.get::<f64>("ms")?;
    for i in 1..=rows.raw_len() {
        let point = rows.get::<Table>(i)?;
        let pos = xy(&point)?;
        if i > 1 {
            pose.call::<()>(point)?;
        }
        let frame = Frame::read(&tick, time, dt, facing, speed)?;
        let bearing = frame.angle.map(|a| a + facing);
        stats.see(
            &frame,
            bearing,
            time,
            pos,
            (pos.0 - prev.0, pos.1 - prev.1),
            i == rows.raw_len(),
        );
        observations.push(json!({"s":time,"xy":pos,"hand":bearing,"mode":frame.mode,"issue":frame.issue,"to":frame.target}));
        if i == rows.raw_len() {
            break;
        }
        let next: Table = rows.get(i + 1)?;
        let until = (next.get::<f64>("ms")? - origin) / 1000.;
        let (x, y) = xy(&next)?;
        let delta = (x - pos.0, y - pos.1);
        if (x, y) != pos {
            stats.chord(bearing, delta);
            facing = delta.1.atan2(delta.0);
        }
        speed = delta.0.hypot(delta.1) / (until - time);
        let mut t = time;
        while t + DT < until {
            t += DT;
            let f = Frame::read(&tick, t, DT, facing, 0.)?;
            stats.see(&f, f.angle.map(|a| a + facing), t, pos, (0., 0.), false);
        }
        dt = until - t;
        time = until;
        prev = pos;
    }
    Ok(json!({"observations":observations,"s":time,"result":"observed"}))
}

fn follow(g: &Table, r: &Table, stats: &mut Stats) -> Result<Value> {
    let tick: Function = g.get("tick")?;
    let step: Function = g.get("move")?;
    let from: Table = r.get("from")?;
    let mut pos = xy(&from)?;
    let mut run: f64 = r.get("run")?;
    let mut facing = 0.;
    let mut speed = 0.;
    let mut previous = pos;
    let mut stop = String::from("horizon");
    let mut paid = 0.;
    let mut taken = Vec::new();
    let mut elapsed = 0.;
    let mut last_target = None;
    let mut perturb = r.get::<Option<String>>("move")?.unwrap_or_default();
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
        let frame = Frame::read(&tick, now, DT, facing, speed)?;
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
            let (x, y, fare): (f64, f64, f64) = g.get::<Function>("board")?.call(())?;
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
        let (x, y, reason): (Option<f64>, Option<f64>, Option<String>) =
            step.call((dest.0, dest.1, run))?;
        if let Some(reason) = reason {
            speed = 0.;
            stats.blocked += 1;
            let state = (pos, hand, facing, frame.target, frame.seq);
            let ray: (Option<bool>, Option<f64>) =
                g.get::<Function>("sight")?.call(frame.target.unwrap())?;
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

fn run(l: &Lua, r: Table) -> Result<Value> {
    let g = l.globals();
    g.get::<Function>("begin")?.call::<()>(r.clone())?;
    let mut stats = Stats::default();
    let mut row = match r.get::<Option<Table>>("samples")? {
        Some(rows) => replay(&g, rows, &mut stats)?,
        None => follow(&g, &r, &mut stats)?,
    };
    let from: Table = r.get("from")?;
    let to: Table = r.get("to")?;
    let quote: Table = g.get::<Function>("compare")?.call(r.clone())?;
    let best = quote.get::<Option<f64>>("best")?;
    let ground = quote.get::<Option<f64>>("ground")?;
    let direct = quote.get::<Option<f64>>("direct")?;
    let lower = quote.get::<Option<f64>>("lower")?;
    let travel = row["taken"].as_array().is_some_and(|v| {
        v.iter()
            .any(|k| matches!(k.as_str(), Some("ride" | "lift" | "flight")))
    });
    let completed = matches!(
        row["result"].as_str(),
        Some("observed" | "near" | "entrance")
    );
    let mut costs = json!({"name":r.get::<String>("name")?,"start":xy(&from)?,"startMap":from.get::<i32>("c")?,
        "goal":xy(&to)?,"goalMap":to.get::<i32>("c")?,"best":best,"ground":ground,
        "startContact":quote.get::<Option<String>>("origin")?,"goalContact":quote.get::<Option<String>>("goal")?,
        "direct":direct,"drops":quote.get::<Option<u32>>("drops")?,"walkLower":lower,
        "choice":score::choice(direct,ground,lower,travel),
        "gapS":best.filter(|_|completed).map(|v|row["s"].as_f64().unwrap()-v)});
    row.as_object_mut()
        .unwrap()
        .append(costs.as_object_mut().unwrap());
    stats.finish(&mut row);
    Ok(row)
}

fn main() -> Result<()> {
    let input: Value = serde_json::from_reader(io::stdin()).map_err(mlua::Error::external)?;
    let lua = game(&input)?;
    lua.globals()
        .set("masters", lua.to_value(&input["masters"])?)?;
    let cases: Table = lua.load(include_str!("cases.lua")).eval()?;
    let mut trips = cases
        .sequence_values::<Table>()
        .map(|r| lua.from_value::<Value>(mlua::Value::Table(r?)))
        .collect::<Result<Vec<_>>>()?;
    trips.extend(input["rows"].as_array().unwrap().iter().cloned());
    trips.sort_by_key(|r| r["name"].to_string());
    let names = input["names"].as_array().unwrap();
    for name in names {
        if !trips.iter().any(|r| r["name"] == *name) {
            return Err(mlua::Error::runtime(format!(
                "unknown trip {name}. See --list"
            )));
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
        let l = game(&input)?;
        let v = l.to_value_with(
            &r,
            mlua::SerializeOptions::new().serialize_unit_to_null(false),
        )?;
        let row = run(&l, v.as_table().unwrap().clone())
            .map_err(|e| mlua::Error::runtime(format!("{name}: {e}")))?;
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
