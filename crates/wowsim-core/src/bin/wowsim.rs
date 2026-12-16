//! Trusted local simulator. stdio accepts one JSON command per line. batch reads an array.
use mlua::{Function, LuaSerdeExt};
use serde_json::{Value as V, json};
use std::{
    collections::BTreeMap,
    env, fs,
    io::{self, BufRead, BufWriter, Write},
    path::{Path, PathBuf},
    time::Instant,
};
use wowsim_core::{
    assets::Assets,
    inspect, pack,
    render::Renderer,
    snapshot::Snapshot,
    tree::{NodeId, Rect, Tree},
    vm::Simulator,
};
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

struct SessionSnapshot {
    sim: Snapshot,
    width: u32,
    height: u32,
}

struct Session<'a> {
    sim: &'a Simulator,
    root: &'a Path,
    assets: &'a Assets,
    paint: Renderer<'a>,
    width: u32,
    height: u32,
    snapshots: BTreeMap<String, SessionSnapshot>,
}
impl Session<'_> {
    fn tick(&self, dt: f64, n: u64) -> Result<()> {
        for _ in 0..n {
            self.sim.tick(dt)?
        }
        Ok(())
    }
    fn advance(&self, seconds: f64) -> Result<()> {
        if seconds > 0. {
            let n = (seconds * 60.).ceil() as u64;
            self.tick(seconds / n as f64, n)?
        }
        Ok(())
    }
    fn pad(&self, k: &str, action: &str, hold: f64) -> Result<()> {
        let name = match k {
            "CROSS" | "PAD1" | "A" => "WCWinCross",
            "CIRCLE" | "PAD2" | "B" => "WCWinBack",
            "SQUARE" | "PAD3" | "X" => "WCWinSquare",
            "TRIANGLE" | "PAD4" | "Y" => "WCWinTriangle",
            "UP" | "PADDUP" => "WCWinUp",
            "DOWN" | "PADDDOWN" => "WCWinDown",
            "LEFT" | "PADDLEFT" => "WCWinLeft",
            "RIGHT" | "PADDRIGHT" => "WCWinRight",
            "L1" | "PADLSHOULDER" | "LB" => "WCWinTabPrev",
            "R1" | "PADRSHOULDER" | "RB" => "WCWinTabNext",
            "L2" | "R2" | "PADLTRIGGER" | "PADRTRIGGER" | "LT" | "RT" => {
                if action != "up" {
                    self.sim
                        .lua
                        .globals()
                        .get::<Function>("PanelFocus")?
                        .call::<()>(matches!(k, "R2" | "PADRTRIGGER" | "RT"))?;
                }
                return Ok(());
            }
            _ => return Err(format!("unknown button {k}").into()),
        };
        if action != "up" {
            self.sim.pad(name, true)?;
        }
        if action == "press" {
            self.advance(hold)?;
        }
        if action != "down" {
            self.sim.pad(name, false)?;
        }
        Ok(())
    }
    fn run(&mut self, q: &V) -> Result<V> {
        let sim = self.sim;
        let l = &sim.lua;
        let g = l.globals();
        let func = |k| g.get::<Function>(k);
        let s = |k: &str| q[k].as_str().unwrap_or_default();
        let n = |k: &str| q[k].as_f64().unwrap_or_default();
        let pos = (n("x") as f32, self.height as f32 - n("y") as f32);
        let flag = |k: &str| q[k] == true;
        let op = s("op");
        match op {
            "boot" => {
                let rich = flag("rich");
                if rich {
                    func("Populate")?.call::<()>(())?;
                }
                if let Some(files) = q["saves"].as_array() {
                    for file in files {
                        let path = Path::new(file.as_str().ok_or("save path")?);
                        l.load(path).exec()?;
                    }
                }
                let start = Instant::now();
                let names = sim.boot_with(
                    self.root,
                    q["frames"].as_u64().unwrap_or(3) as u32,
                    rich.then_some(include_str!("../fixtures.lua")),
                )?;
                if rich {
                    func("StartSession")?.call::<()>(())?;
                }
                return Ok(json!({"addons":names,"boot_ms":start.elapsed().as_secs_f64()*1000.}));
            }
            "snapshot" => {
                let name = q["name"].as_str().unwrap_or("default").to_owned();
                let start = Instant::now();
                let snap = sim.snapshot()?;
                self.snapshots.insert(
                    name.clone(),
                    SessionSnapshot {
                        sim: snap,
                        width: self.width,
                        height: self.height,
                    },
                );
                return Ok(json!({"name":name,"snapshot_ms":start.elapsed().as_secs_f64()*1000.}));
            }
            "restore" => {
                let name = q["name"].as_str().unwrap_or("default");
                let snap = self
                    .snapshots
                    .get(name)
                    .ok_or_else(|| format!("unknown snapshot {name}"))?;
                let start = Instant::now();
                sim.restore_with_gc(&snap.sim, flag("gc"))?;
                if self.width != snap.width || self.height != snap.height {
                    self.width = snap.width;
                    self.height = snap.height;
                    self.paint = Renderer::new(self.assets, self.width, self.height);
                } else {
                    self.paint.missing.clear();
                }
                return Ok(json!({"name":name,"restore_ms":start.elapsed().as_secs_f64()*1000.}));
            }
            "script" => {
                let v = l
                    .load(s("code"))
                    .set_name(s("name"))
                    .call::<mlua::Value>(l.to_value(&q["args"])?)?;
                return Ok(l.from_value(v)?);
            }
            "tick" => {
                self.tick(n("dt"), q["frames"].as_u64().unwrap_or(1))?;
                return Ok(V::Null);
            }
            "advance" => {
                self.advance(n("seconds"))?;
                return Ok(V::Null);
            }
            "size" => func("Resize")?.call::<()>(s("size"))?,
            "mode" => func("Mode")?.call::<()>(s("mode") == "mouse")?,
            "goto" => {
                func("Navigate")?.call::<()>((s("screen"), q["arg"].as_u64()))?;
                self.tick(0.05, 14)?;
                if s("screen") == "more" {
                    self.pad("PAD4", "press", 0.)?;
                }
            }
            "combat" => sim.combat(flag("combat"))?,
            "display" => {
                let w = n("width") as u32;
                let h = n("height") as u32;
                let scale = q["scale"].as_f64().unwrap_or(1.) as f32;
                if !(1..=8192).contains(&w) || !(1..=8192).contains(&h) || scale <= 0. {
                    return Err("invalid display".into());
                }
                self.width = w;
                self.height = h;
                self.paint = Renderer::new(self.assets, w, h);
                {
                    let mut t = l.app_data_mut::<Tree>().unwrap();
                    t.display(w, h, scale, flag("hidpi"));
                }
                sim.event("DISPLAY_SIZE_CHANGED", ())?;
                sim.event("UI_SCALE_CHANGED", ())?;
            }
            "pad" => self.pad(
                &s("button").to_ascii_uppercase(),
                q["action"].as_str().unwrap_or("press"),
                n("hold_s"),
            )?,
            "mouse" | "key" => {
                func("SetModifiers")?.call::<()>((flag("shift"), flag("ctrl"), flag("alt")))?;
                if op == "key" {
                    let k = s("key");
                    let text = if s("text").is_empty()
                        && k.chars().count() == 1
                        && !flag("ctrl")
                        && !flag("alt")
                    {
                        k
                    } else {
                        s("text")
                    };
                    sim.key(k, text)?;
                } else {
                    let button = q["button"].as_str().unwrap_or("LeftButton");
                    if s("action") == "click" {
                        sim.click(pos.0, pos.1, button)?
                    } else {
                        sim.mouse(pos.0, pos.1, button, s("action"), n("delta") as i32)?
                    }
                }
            }
            "audit" | "inspect" | "layout" | "region" | "render" | "hit" => {
                let mut t = l.app_data_mut::<Tree>().unwrap();
                t.solve();
                match op {
                    "audit" => return Ok(inspect::audit(&t)),
                    "hit" => {
                        return Ok(t
                            .hit(pos.0, pos.1)
                            .map_or(V::Null, |i| inspect::region(&t, i)));
                    }
                    "inspect" => return Ok(inspect::stack(&t, pos.0, pos.1)),
                    "layout" => {
                        return Ok(V::Array(
                            t.widgets().map(|(i, _)| inspect::region(&t, i)).collect(),
                        ));
                    }
                    "region" => return Ok(inspect::region(&t, g.get::<NodeId>(s("name"))?)),
                    _ => {}
                }
                let count = q["repeat"].as_u64().unwrap_or(1).max(1);
                if count > 1 {
                    self.paint.render(&t);
                }
                let start = Instant::now();
                for _ in 0..count {
                    self.paint.render(&t);
                }
                let ms = start.elapsed().as_secs_f64() * 1000. / count as f64;
                let mut rect = t[t.root()].solved().rect;
                if flag("crop") {
                    let r = t[g.get::<NodeId>("WowCompanionLog")?].solved().rect;
                    let p = n("pad") as f32;
                    rect = rect.intersect(Rect {
                        l: r.l - p,
                        b: r.b - p,
                        r: r.r + p,
                        t: r.t + p,
                    });
                    if rect.width() < 1. || rect.height() < 1. {
                        return Err("empty crop".into());
                    }
                }
                if !s("path").is_empty() {
                    let path = Path::new(s("path"));
                    if let Some(dir) = path.parent() {
                        fs::create_dir_all(dir)?;
                    }
                    self.paint.png(
                        BufWriter::new(fs::File::create(path)?),
                        flag("crop").then_some(rect),
                    )?;
                }
                return Ok(
                    json!({"render_ms":ms,"missing":self.paint.missing,"frame_count":t.widgets().count()}),
                );
            }
            _ => return Err(format!("unknown operation {op}").into()),
        }
        self.tick(1. / 60., 3)?;
        if op == "mouse" && s("action") == "wheel" {
            sim.pointer(pos.0, pos.1)?;
        }
        Ok(V::Bool(true))
    }
}
fn main() -> Result<()> {
    // wow_companion_settings::TOOL: a Python tool the companion's Rust runs never runs our Rust in turn
    if let Some(script) = env::var_os("WOW_COMPANION_TOOL") {
        return Err(format!("tools/{} was run by our Rust and cannot run wowsim in turn (Rust -> Python -> Rust)", script.to_string_lossy()).into());
    }
    let mut args = env::args().skip(1);
    let command = args.next().unwrap_or_else(|| "stdio".into());
    let root = env::var_os("WOWSIM_ADDONS")
        .map(PathBuf::from)
        .unwrap_or_else(|| Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon"));
    let sim = pack::load(&root)?;
    sim.lua
        .load(include_str!("../session.lua"))
        .set_name("@session.lua")
        .exec()?;
    let art = sim.lua.app_data_ref::<Assets>().unwrap();
    let mut session = Session {
        sim: &sim,
        assets: &art,
        root: &root,
        paint: Renderer::new(&art, 1280, 800),
        width: 1280,
        height: 800,
        snapshots: BTreeMap::new(),
    };
    match command.as_str() {
        "stdio" => {
            for line in io::stdin().lock().lines() {
                let line = line?;
                let result = serde_json::from_str(&line)
                    .map_err(Into::into)
                    .and_then(|v| session.run(&v));
                let reply = match result {
                    Ok(v) => json!({"result":v}),
                    Err(e) => json!({"error":e.to_string()}),
                };
                writeln!(io::stdout(), "{reply}")?;
            }
        }
        "batch" => {
            let commands: Vec<V> = serde_json::from_reader(io::stdin())?;
            let result: Vec<_> = commands
                .iter()
                .map(|v| session.run(v))
                .collect::<Result<_>>()?;
            println!("{}", V::Array(result));
        }
        "capture" => {
            let screen = args
                .next()
                .ok_or("expected SCREEN OUTPUT.png [SIZE] [MODE]")?;
            let path = args.next().ok_or("expected OUTPUT.png")?;
            for q in [
                json!({"op":"boot","rich":true}),
                json!({"op":"size","size":args.next().unwrap_or("medium".into())}),
                json!({"op":"mode","mode":args.next().unwrap_or("controller".into())}),
                json!({"op":"goto","screen":screen}),
                json!({"op":"tick","frames":120,"dt":1./60.}),
                json!({"op":"render","path":path,"crop":true,"pad":40}),
                json!({"op":"audit"}),
            ] {
                println!("{}", session.run(&q)?);
            }
        }
        _ => return Err("expected stdio, batch or capture".into()),
    }
    Ok(())
}
