use super::fixtures::{addon, install, simulator, spec};
use serde_json::{Value, json};
use std::{
    collections::{HashMap, HashSet},
    env, fs,
    path::PathBuf,
};
use wowsim_core::{
    lua_ffi::Result,
    vm::{Simulator, Snapshot},
};

fn catalog() -> Result<Value> {
    let mut specs = json!({});
    for suffix in ["", "_Link", "_Window", "_Panels", "_Settings", "_Agent"] {
        let name = format!("WowCompanion{suffix}");
        let mut entry = spec(addon(), &name)?;
        let files = entry["files"].as_array_mut().unwrap();
        files.retain(|f| !matches!(f.as_str().unwrap(), "Build.lua" | "Modules.lua"));
        for file in files {
            let source =
                wowsim_core::record::read_addon_string(&addon().join(&name).join(file.as_str().unwrap()))?;
            *file = json!({"name": file, "source": source.trim_start_matches('\u{feff}')});
        }
        specs[name] = entry;
    }
    Ok(specs)
}

// Read the drawn position, including both checksums, without inspecting Link state.
fn cursor(sim: &mut Simulator) -> Option<Value> {
    let tree = sim.tree();
    let (strip, _) = tree
        .widgets()
        .find(|(_, w)| w.name.as_deref() == Some("WowCompanionStrip"))?;
    let mut cells = HashMap::new();
    for (_, w) in tree
        .widgets()
        .filter(|(_, w)| w.parent() == Some(strip) && w.spec().shown)
    {
        let [x, y] = w.spec().anchors[0].offset;
        let [r, g, b, _] = w.paint.solid.unwrap().map(|v| (v * 255.).round() as usize);
        cells.insert((x / 4. + y * 64.) as usize, (r << 16) | (g << 8) | b);
    }
    if !tree[strip].spec().shown || !cells.contains_key(&0) {
        return None;
    }
    assert_eq!((cells[&0], cells[&1]), (0xc0ffee, 0x123456));
    let mut bytes = Vec::new();
    let (mut a, mut b) = (0, 0);
    for i in 0..cells[&2] {
        let v = (cells[&(5 + i / 3)] >> (16 - 8 * (i % 3))) & 255;
        a = (a + v) & 0xffffff;
        b = (b + a) & 0xffffff;
        bytes.push(v as u8);
    }
    assert_eq!((a, b), (cells[&3], cells[&4]));
    let msg = sim
        .eval_json(
            r#"local bytes = string.char(unpack(...))
               local msg = WC.Wire.Value(bytes)
               assert(WC.Wire.Check(msg, "Strip0", nil, #bytes))
               return msg"#,
            "@position",
            &json!(bytes),
        )
        .expect("invalid strip position");
    Some(json!([msg["owner"], msg["loads"], msg["read"]]))
}

type Destination = (u64, u64);
#[derive(Default)]
struct Delivery {
    at: Destination,
    through: u64,
    highest: u64,
    status: Option<u64>,
    actions: HashSet<String>,
    writes: HashMap<(Destination, u64), Vec<String>>,
}

impl Delivery {
    fn drain(&mut self, sim: &mut Simulator, step: &Value, expected: Vec<String>) -> Result<()> {
        let got = sim.eval_json(
            "local a=REPLAY_APPLIED REPLAY_APPLIED={} return a",
            "@applied",
            &Value::Null,
        )?;
        let mut actual = Vec::new();
        for msg in got.as_array().into_iter().flatten() {
            if msg == false {
                self.status = None;
                continue;
            }
            let mut text = msg.as_str().unwrap();
            if let Some(n) = text.strip_prefix('s') {
                let n = n.parse().unwrap();
                assert!(n >= self.highest, "R3: {n} after {}", self.highest);
                self.highest = n;
                self.status = Some(n);
                continue;
            }
            if let Some((key, n)) = text.split_once("<s") {
                assert!(n.parse::<u64>().unwrap() <= self.highest, "R4: {text}");
                text = key;
            }
            if text.starts_with('a') {
                assert!(self.actions.insert(text.to_owned()), "P2: repeated {text}")
            }
            actual.push(text);
        }
        assert_eq!(actual, expected, "R1 at {:?}", self.at);
        assert_eq!(self.status, step["status"].as_u64(), "R3 at {:?}", self.at);
        if let Some(panel) = step["panel"].as_array() {
            let page = panel[1]
                .as_u64()
                .map_or(json!(false), |n| json!(format!("p{n}")));
            assert_eq!(
                sim.eval_json("return {Panel()}", "@panel", &Value::Null)?,
                json!([panel[0], page, false]),
                "R5"
            );
        }
        Ok(())
    }
}

fn replay(sim: &mut Simulator, fresh: &Snapshot, trace: &[Value], collision: bool) -> Result<()> {
    let mut delivery = Delivery::default();
    let (mut sent, mut outcomes, mut ended) = (HashMap::new(), HashMap::new(), HashMap::new());
    let mut rung = HashSet::<(u64, u64)>::new();
    let (mut fact, mut previous, mut save) = (Value::Null, Value::Null, Value::Null);
    let (mut mail, mut published, mut jobs) = (&Value::Null, &Value::Null, &Value::Null);
    let mut stale = None;
    let mut loads = 0;
    for step in trace {
        let num = |key: &str| step[key].as_u64().unwrap();
        if let Some(game) = step["game"].as_str() {
            let reload = game == "reload";
            if reload || game == "close" {
                sim.event("PLAYER_LOGOUT", ())?;
                save = sim.eval_json("return Save()", "@save", &Value::Null)?;
                if !reload {
                    continue;
                }
            }
            loads += 1;
            if !reload {
                delivery.at.1 += 1
            }
            sim.restore(fresh);
            let uptime = if collision { 2 } else { loads };
            delivery.at.0 = sim
                .eval_json(
                    "local s=...; mail=s[4] return Boot(s[1],s[2],s[3])",
                    "@login",
                    &json!([save, uptime, reload, mail]),
                )?
                .as_u64()
                .unwrap();
            delivery.through = 0;
            delivery.status = None;
            stale = None;
            jobs = published;
            let startup = step["startup"]
                .as_array()
                .unwrap()
                .iter()
                .map(|m| format!("l{}", &m.as_str().unwrap()[1..]))
                .collect();
            delivery.drain(sim, step, startup)?;
            fact = cursor(sim).unwrap_or_default();
        } else if let Some(next) = step.get("mail") {
            mail = next;
            published = &step["ranks"];
        } else if step.get("clear").is_some() {
            rung.retain(|&(set, n)| set != num("clear") || n <= num("after"));
        } else if let Some(r) = step.get("ring") {
            rung.insert((r[0].as_u64().unwrap(), r[1].as_u64().unwrap()));
        } else if step.get("slot").is_some() || step.get("quiet").is_some() {
            sim.call_host_chunk_json(
                "local s=...; mail,rung,falseRing,reads=s[1],s[2],s[3],{}",
                "@poll",
                &json!([mail, rung, step["falseRing"]]),
            )?;
            // SLOW starts the sound, ASK samples it on a separate frame.
            sim.tick(0.5)?;
            sim.tick(0.02)?;
            let reads =
                sim.eval_json("return #reads>0 and reads or nil", "@reads", &Value::Null)?;
            if let Some(current) = cursor(sim) {
                fact = current
            }
            if step.get("quiet").is_some() {
                assert!(reads.is_null(), "unexpected slot {reads}");
            } else {
                let due = (num("set"), num("due"));
                let read = step["read"].as_u64();
                assert_eq!(
                    reads,
                    json!([[num("slot"), due, read.map_or(json!(false), Value::from)]]),
                    "slot at {:?}",
                    delivery.at
                );
                if step["falseRing"] == false {
                    assert_ne!(stale, Some(due), "polled stale bell again");
                    if read.unwrap_or(0) == 0 {
                        assert!(stale.is_none() && due.1 == 1, "extra stale read");
                        stale = Some(due);
                    }
                }
                let mut expected = Vec::new();
                if step["admitted"] == true {
                    while delivery.through < read.unwrap_or(0) {
                        delivery.through += 1;
                        if let Some(batch) = delivery.writes.get(&(delivery.at, delivery.through)) {
                            expected.extend_from_slice(batch)
                        }
                    }
                }
                delivery.drain(sim, step, expected)?;
                jobs = published;
            }
        } else if let Some(want) = step.get("observed") {
            assert_eq!(
                if step["delayed"] == true {
                    &previous
                } else {
                    &fact
                },
                want,
                "cursor"
            );
        } else if step.get("sent").is_some() {
            let key = num("sent");
            let prefix = match step["kind"].as_str().unwrap() {
                "notice" => 'm',
                "receipt" => 'n',
                "action" => 'a',
                "line" => 'l',
                k => panic!("{k}"),
            };
            let admission = (
                step["process"].as_u64().map(|p| (num("session"), p)),
                format!("{prefix}{key}"),
            );
            assert!(
                sent.insert(key, admission).is_none(),
                "R0: duplicate admission {key}"
            );
        } else if step.get("outcome").is_some() {
            let key = num("outcome");
            let n = step["write"].as_u64();
            assert!(
                outcomes.insert(key, n).is_none(),
                "R0: second decision {key}"
            );
            if let Some(n) = n {
                let (at, name) = &sent[&key];
                assert_eq!(*at, Some(delivery.at), "F11: {name}");
                let batch = delivery.writes.entry((delivery.at, n)).or_default();
                if name.starts_with('a') {
                    batch.push(format!("l{key}"))
                }
                batch.push(name.clone());
            }
        } else if let Some(reason) = step.get("end") {
            previous = fact.take();
            ended.insert(delivery.at, (reason, delivery.through));
        } else {
            panic!("unexpected {step}")
        }
        if jobs.as_array().is_some_and(|r| !r.is_empty()) {
            sim.call_host_chunk_json(r#"
                local model=WC.Jobs.Model()
                for _, pair in ipairs(...) do
                    local job=model:Job(pair[1])
                    assert(job and model.RANK[job.state]==pair[2], "R6: job "..pair[1].." expected rank "..pair[2])
                end"#,"@ranks",jobs)?;
        }
    }
    for (key, (at, name)) in sent {
        let outcome = outcomes
            .get(&key)
            .unwrap_or_else(|| panic!("R0: unaccounted {name}"));
        if let Some(n) = outcome {
            let (reason, taken) = ended
                .get(&at.unwrap())
                .unwrap_or_else(|| panic!("R0: missing destination {at:?}"));
            assert!(
                *reason != "ready" || taken >= n,
                "R0: missing {name} at {at:?}"
            );
        }
    }
    Ok(())
}

#[test]
fn channel_replay() -> Result<()> {
    let root = env::var_os("WC_REPLAY_TRACES")
        .map(PathBuf::from)
        .unwrap_or_else(|| addon().with_file_name("tools/channel_traces"));
    let mut traces = Vec::new();
    for path in fs::read_dir(root)? {
        let path = path?.path();
        if let Some(seed) = path
            .file_name()
            .unwrap()
            .to_str()
            .unwrap()
            .strip_prefix("seed-")
            .and_then(|s| s.strip_suffix(".json"))
        {
            traces.push((seed.parse::<u64>().unwrap(), path));
        }
    }
    traces.sort();
    let count = env::var("WC_REPLAY_SEEDS").map_or(traces.len(), |s| s.parse().unwrap());
    traces.truncate(count);
    assert!(!traces.is_empty(), "no replay traces selected");
    let specs = catalog()?;
    let size = traces
        .len()
        .div_ceil(std::thread::available_parallelism()?.get());
    std::thread::scope(|scope| {
        let workers: Vec<_> = traces
            .chunks(size)
            .map(|batch| scope.spawn(|| run(&specs, batch)))
            .collect();
        for worker in workers {
            worker.join().unwrap()?;
        }
        Ok(())
    })
}

fn run(specs: &Value, traces: &[(u64, PathBuf)]) -> Result<()> {
    let mut sim = simulator()?;
    install(&mut sim, specs)?;
    sim.exec_host(include_str!("channel.lua"), "@channel.lua")?;
    let fresh = sim.snapshot();
    for (seed, path) in traces {
        eprintln!("seed-{seed}");
        let trace: Vec<Value> = serde_json::from_slice(&fs::read(path)?).unwrap();
        replay(&mut sim, &fresh, &trace, false)?;
        if *seed == 204 {
            replay(&mut sim, &fresh, &trace, true)?
        }
    }
    Ok(())
}
