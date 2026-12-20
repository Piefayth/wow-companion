use super::*;

#[derive(clap::Args)]
struct Common {
    #[arg(long, default_value_t = 60.)]
    fps: f64,
    #[arg(long)]
    busy: bool,
    #[arg(long)]
    list: bool,
    trips: Vec<String>,
}

#[derive(clap::Args)]
pub(super) struct Plan {
    #[command(flatten)]
    common: Common,
    #[arg(long,num_args=0..=1,default_missing_value="5")]
    saved: Option<usize>,
}

#[derive(clap::Args)]
pub(super) struct Follow {
    #[command(flatten)]
    common: Common,
    #[arg(long, default_value_t = 7.)]
    speed: f64,
    #[arg(long, default_value_t = 180.)]
    turn: f64,
    #[arg(long, default_value_t = 400.)]
    seconds: f64,
    #[arg(long)]
    fight: Option<f64>,
    #[arg(long)]
    cut: bool,
    #[arg(long)]
    csv: Option<PathBuf>,
    #[arg(long)]
    walk: Option<PathBuf>,
}

fn trips(opt: &Common, kind: &str) -> Result<Vec<(String, V)>> {
    if !(opt.fps > 0. && opt.fps.is_finite()) {
        return Err("expected positive fps".into());
    }
    let sets: BTreeMap<String, Vec<(String, V)>> =
        serde_json::from_str(include_str!("trips.json"))?;
    let rows = &sets[kind];
    if opt.list {
        for (name, r) in rows {
            println!("{name} {r}")
        }
        return Ok(vec![]);
    }
    let mut out = vec![];
    let mut add = |name: &str| -> Result<()> {
        let (_, r) = rows
            .iter()
            .find(|(k, _)| k == name)
            .ok_or_else(|| format!("unknown trip {name}"))?;
        let known = if kind == "plan_replay" || r[7] == true {
            arrow::MASTERS
        } else {
            &[]
        };
        out.push((
            name.to_owned(),
            json!({"c":r[0],"x":r[1],"y":r[2],"z":r[3],"to":{"c":r[4],"x":r[5],"y":r[6]},
            "known":known,"run":7,"swim":4.72,"side":"Horde","now":1796500000,"jumps":[]}),
        ));
        Ok(())
    };
    if opt.trips.is_empty() {
        for (name, _) in rows {
            add(name)?
        }
    } else {
        for name in &opt.trips {
            add(name)?
        }
    }
    Ok(out)
}

fn saved(max: usize) -> Result<Vec<(String, V)>> {
    let mut sim = offline::simulator()?;
    let mut rows = vec![];
    let mut dirs = vec![installation::accounts()?];
    while let Some(dir) = dirs.pop() {
        for path in installation::files(&dir)? {
            if wowsim_core::record::symlink_metadata(&path)?.is_dir() {
                dirs.push(path);
                continue;
            }
            if !path.ends_with("SavedVariables/WowCompanion.lua") {
                continue;
            }
            sim.exec("WowCompanionDB=nil")?;
            sim.exec_file(&path)?;
            let data=sim.eval_json(r#"
                local p=WowCompanionDB and WowCompanionDB.perf
                local out={}
                for _,t in pairs(p and p.traces and p.traces.plan or {}) do
                    for _,e in pairs(t.starts or {}) do
                        if e.known and e.to then
                            out[#out+1]={t.when or 0,t.destination.." ("..(e.reason or "first")..")",
                                {c=e.c,x=e.x,y=e.y,z=e.z,ze=e.ze,to=e.to,known=e.known,run=e.run,swim=e.swim,side=e.side,now=e.now,jumps=e.jumps or {}}}
                        end
                    end
                end
                return out"#,"@saved",&V::Null)?;
            rows.extend(data.as_array().into_iter().flatten().cloned());
        }
    }
    rows.sort_by_key(|r| std::cmp::Reverse(r[0].as_u64()));
    if rows.is_empty() {
        println!("no saved plan traces")
    }
    Ok(rows
        .into_iter()
        .take(max)
        .map(|r| (field(&r[1]), r[2].clone()))
        .collect())
}

pub(super) fn plan(opt: Plan) -> Result<()> {
    let runs = match opt.saved {
        Some(n) if !opt.common.list => saved(n)?,
        _ => trips(&opt.common, "plan_replay")?,
    };
    for (label, req) in runs {
        let mut sim = arrow::runner(opt.common.fps, None)?;
        let result = sim.eval_json(
            "local a=... busy(a.busy) return {replay(a.req,a.label)}",
            "@plan",
            &json!({"req":req,"label":label,"busy":opt.common.busy}),
        )?;
        println!(
            "{label} {}\n{} frames, {:.1}s, {} ms elapsed in handlers, {} ms worst frame",
            field(&result[0]),
            result[1],
            result[1].as_f64().unwrap() / opt.common.fps,
            result[2],
            result[3]
        );
    }
    Ok(())
}

const COLUMNS: &str = "t north west facing tx ty dist raw shown mode kind socket poly why left first plans k replan blocked back behind fight drawnBehind drawnFirst stale on challenges swaps arrowMs jobsMs";

fn angle(a: f64, b: f64) -> f64 {
    (((a - b).to_degrees() + 180.).rem_euclid(360.) - 180.).abs()
}

fn report(name: &str, rows: &[V], opt: &Follow) {
    let n = rows.len();
    if n == 0 {
        println!("{name} no frames");
        return;
    }
    let last = &rows[n - 1];
    let radius = if opt.turn > 0. {
        opt.speed / opt.turn.to_radians()
    } else {
        0.
    };
    let count = |idx: usize| rows.iter().filter(|r| r[idx] == 1).count();
    let missing = |idx: usize| rows.iter().filter(|r| r[idx] == false).count();
    let max = |idx: usize| {
        rows.iter()
            .filter_map(|r| r[idx].as_f64())
            .fold(0., f64::max)
    };
    println!(
        "{name} {n} frames, {:.1}s, hidden {}, socket {}, held {}, off mesh {}, plans {}, challenges {}, swaps {}, blocked {}, left {}",
        n as f64 / opt.common.fps,
        missing(8),
        count(11),
        rows.iter().filter(|r| r[10] == "held").count(),
        missing(12),
        last[16],
        last[27],
        last[28],
        last[19],
        last[14]
    );
    for jobs in [false, true] {
        let mut ms: Vec<_> = rows
            .iter()
            .map(|r| r[29].as_f64().unwrap() + if jobs { r[30].as_f64().unwrap() } else { 0. })
            .collect();
        ms.sort_by(f64::total_cmp);
        println!(
            "{} elapsed mean {:.3} p99 {:.3} max {:.3} ms",
            if jobs { "with jobs" } else { "arrow" },
            ms.iter().sum::<f64>() / n as f64,
            ms[n * 99 / 100],
            ms[n - 1]
        )
    }
    let past = |idx: usize, d: f64| {
        rows.iter()
            .filter(|r| r[idx].as_f64().is_some_and(|v| v > d))
            .count()
    };
    let back: Vec<_> = rows.iter().filter(|r| r[20] == 1).collect();
    let passed: Vec<_> = back
        .iter()
        .filter(|r| r[21].as_f64().unwrap_or_default() > radius || r[10] == "held")
        .collect();
    println!(
        "needle back {} on corridor {}, past {:.1} yd circle {} first {:?}, behind {} max {:.1}, in combat {}",
        back.len(),
        back.iter().filter(|r| r[26] == 1).count(),
        radius,
        passed.len(),
        passed.first().map(|r| &r[0]),
        past(21, 0.),
        max(21),
        count(22)
    );
    println!(
        "route drawn {} behind {} past circle {} max {:.1}, begins away {} max {:.1}, stale {}",
        n - missing(23),
        past(23, 1.),
        past(23, radius),
        max(23),
        past(24, 0.),
        max(24),
        count(25)
    );
    let mut angles: Vec<_> = rows
        .iter()
        .filter_map(|r| Some(angle(r[8].as_f64()?, r[3].as_f64()?)))
        .collect();
    angles.sort_by(f64::total_cmp);
    let m = angles.len();
    if m > 0 {
        println!(
            "needle angle median {:.1} p95 {:.1} max {:.1} over 45° {}",
            angles[m / 2],
            angles[m * 95 / 100],
            angles[m - 1],
            angles.iter().filter(|&&a| a > 45.).count()
        )
    }
    let width = ((opt.common.fps / 2.) as usize).max(1);
    let mut i = 0;
    while i < n.saturating_sub(width) {
        let (a, b) = (&rows[i], &rows[i + width]);
        if let Some((x, y)) = a[7].as_f64().zip(b[7].as_f64()) {
            let turn = angle(x, y);
            if turn > 30. {
                println!(
                    "swing {}-{} {:.1}° at {},{} from {},{} {} yd to {},{} {} yd",
                    a[0], b[0], turn, a[1], a[2], a[4], a[5], a[6], b[4], b[5], b[6]
                );
                i += width;
                continue;
            }
        }
        i += 1;
    }
}

pub(super) fn follow(opt: Follow) -> Result<()> {
    for (name, request) in trips(&opt.common, "arrow_follow")? {
        let mut sim = arrow::runner(opt.common.fps, opt.walk.as_deref())?;
        sim.exec_named(
            concat!(
                "return (function(...)\n",
                include_str!("../../../tests/addons/arrow/follow.lua"),
                "\nend)(ConsumeSlice)"
            ),
            "@follow",
        )?;
        let data=sim.eval_json("local a=... return follow(a.request,a.speed,a.turn,a.seconds,a.busy,a.fight,a.cut,nil,5)","@ride",
            &json!({"request":request,"speed":opt.speed,"turn":opt.turn.to_radians(),"seconds":opt.seconds,"busy":opt.common.busy,"fight":opt.fight,"cut":opt.cut}))?;
        if env::var_os("FOLLOW_PATH").is_some() {
            sim.exec(r#"local fixed = {}
                for i,k in pairs(CORRIDOR.at) do fixed[k]=i end
                for i,q in ipairs(PATH) do
                    local item=fixed[i]
                    print("path",i,q.x,q.y,q.z,q.drop and "drop" or "",item or "",item and CORRIDOR.items[item][1] or "")
                end"#)?;
        }
        let rows = data.as_array().ok_or("invalid follow trace")?;
        report(&name, rows, &opt);
        if let Some(path) = &opt.csv {
            let stem = path
                .file_stem()
                .ok_or("missing CSV name")?
                .to_string_lossy();
            let mut csv =
                csv::Writer::from_path(path.with_file_name(format!("{stem}-{name}.csv")))?;
            csv.write_record(COLUMNS.split_whitespace())?;
            for row in rows {
                csv.write_record(row.as_array().unwrap().iter().map(field))?
            }
            csv.flush()?;
        }
    }
    Ok(())
}
