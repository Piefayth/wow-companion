//! Trusted local simulator. stdio accepts one JSON command per line. batch reads an array.
mod archive;
mod storyboard;
#[cfg(test)]
#[path = "../../tests/sim/mod.rs"]
mod tests;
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
    text::Fonts,
    tree::{Rect, Tree},
    vm::{Simulator, Snapshot},
};
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

struct SessionSnapshot {
    sim: Snapshot,
    width: u32,
    height: u32,
}

struct Session<'a> {
    sim: &'a mut Simulator,
    pack: &'a pack::Pack,
    paint: Renderer<'a>,
    width: u32,
    height: u32,
    snapshots: BTreeMap<String, SessionSnapshot>,
}
impl Session<'_> {
    fn tick(&mut self, dt: f64, n: u64) -> Result<()> {
        for _ in 0..n {
            self.sim.tick(dt)?
        }
        Ok(())
    }
    fn advance(&mut self, seconds: f64) -> Result<()> {
        if seconds > 0. {
            let n = (seconds * 60.).ceil() as u64;
            self.tick(seconds / n as f64, n)?
        }
        Ok(())
    }
    fn pad(&mut self, k: &str, action: &str, hold: f64) -> Result<()> {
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
                        .call_global_bool("PanelFocus", matches!(k, "R2" | "PADRTRIGGER" | "RT"))?;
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
        let s = |k: &str| q[k].as_str().unwrap_or_default();
        let n = |k: &str| q[k].as_f64().unwrap_or_default();
        let pos = (n("x") as f32, self.height as f32 - n("y") as f32);
        let flag = |k: &str| q[k] == true;
        let op = s("op");
        match op {
            "boot" => {
                if let Some(full) = q["build"].as_str() {
                    let (version, build) = full
                        .rsplit_once('.')
                        .filter(|(v, b)| !v.is_empty() && !b.is_empty())
                        .ok_or("missing client build")?;
                    self.sim.call_global_str2("SetBuildInfo", version, build)?;
                }
                let rich = flag("rich");
                if rich {
                    self.sim.call_global_noargs("Populate")?;
                }
                if let Some(files) = q["saves"].as_array() {
                    for file in files {
                        let path = Path::new(file.as_str().ok_or("save path")?);
                        wowsim_core::record::file(path);
                        let name = path.file_name().ok_or("save filename")?.to_string_lossy();
                        self.sim
                            .exec_file_named(path, &format!("@SavedVariables/{name}"))?;
                    }
                    self.sim.call_global_noargs("SavesLoaded")?;
                }
                let start = Instant::now();
                let names = self.pack.boot(
                    self.sim,
                    q["frames"].as_u64().unwrap_or(3) as u32,
                    rich.then_some(include_str!("../fixtures.lua")),
                )?;
                self.sim.call_global_noargs("VerifyArchive")?;
                if rich {
                    self.sim.call_global_noargs("StartSession")?;
                }
                return Ok(json!({"addons":names,"boot_ms":start.elapsed().as_secs_f64()*1000.}));
            }
            "probe" => {
                self.sim.call_host_chunk_json(
                    include_str!("../input_latency.lua"),
                    "@input_latency.lua",
                    &q["per_ms"],
                )?;
                return Ok(V::Bool(true));
            }
            "snapshot" => {
                let name = q["name"].as_str().unwrap_or("default").to_owned();
                let start = Instant::now();
                let snap = self.sim.snapshot();
                let arena_bytes = snap.arena_bytes();
                self.snapshots.insert(
                    name.clone(),
                    SessionSnapshot {
                        sim: snap,
                        width: self.width,
                        height: self.height,
                    },
                );
                return Ok(json!({
                    "name": name,
                    "arena_bytes": arena_bytes,
                    "snapshot_ms": start.elapsed().as_secs_f64() * 1000.
                }));
            }
            "restore" => {
                let name = q["name"].as_str().unwrap_or("default");
                let snap = self
                    .snapshots
                    .get(name)
                    .ok_or_else(|| format!("unknown snapshot {name}"))?;
                let start = Instant::now();
                self.sim.restore(&snap.sim);
                self.width = snap.width;
                self.height = snap.height;
                self.paint.reset(self.width, self.height);
                return Ok(json!({"name":name,"restore_ms":start.elapsed().as_secs_f64()*1000.}));
            }
            "script" => {
                return Ok(self.sim.eval_json(s("code"), s("name"), &q["args"])?);
            }
            "tick" => {
                self.tick(n("dt"), q["frames"].as_u64().unwrap_or(1))?;
                return Ok(V::Null);
            }
            "advance" => {
                self.advance(n("seconds"))?;
                return Ok(V::Null);
            }
            "size" => self.sim.call_global_str("Resize", s("size"))?,
            "mode" => self.sim.call_global_bool("Mode", s("mode") == "mouse")?,
            "goto" => {
                self.sim
                    .call_global_str_opt_u64("Navigate", s("screen"), q["arg"].as_u64())?;
                self.tick(0.05, 14)?;
                if s("screen") == "more" {
                    self.pad("PAD4", "press", 0.)?;
                }
            }
            "combat" => self.sim.combat(flag("combat"))?,
            "display" => {
                let w = n("width") as u32;
                let h = n("height") as u32;
                let scale = q["scale"].as_f64().unwrap_or(1.) as f32;
                if !(1..=8192).contains(&w) || !(1..=8192).contains(&h) || scale <= 0. {
                    return Err("invalid display".into());
                }
                self.width = w;
                self.height = h;
                self.paint.reset(w, h);
                self.sim.tree_mut().display(w, h, scale, flag("hidpi"));
                self.sim.event("DISPLAY_SIZE_CHANGED", ())?;
                self.sim.event("UI_SCALE_CHANGED", ())?;
            }
            "pad" => self.pad(
                &s("button").to_ascii_uppercase(),
                q["action"].as_str().unwrap_or("press"),
                n("hold_s"),
            )?,
            "mouse" | "key" => {
                self.sim.call_global_bool3(
                    "SetModifiers",
                    flag("shift"),
                    flag("ctrl"),
                    flag("alt"),
                )?;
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
                    self.sim.key(k, text)?;
                } else {
                    let button = q["button"].as_str().unwrap_or("LeftButton");
                    if s("action") == "click" {
                        self.sim.click(pos.0, pos.1, button)?
                    } else {
                        self.sim
                            .mouse(pos.0, pos.1, button, s("action"), n("delta") as i32)?
                    }
                }
            }
            "audit" | "inspect" | "layout" | "region" | "render" | "hit" => {
                self.sim.tree_mut().solve();
                match op {
                    "audit" => return Ok(inspect::audit(self.sim.tree())),
                    "hit" => {
                        let t = self.sim.tree_mut();
                        return Ok(t
                            .hit(pos.0, pos.1)
                            .map_or(V::Null, |i| inspect::region(t, i)));
                    }
                    "inspect" => return Ok(inspect::stack(self.sim.tree(), pos.0, pos.1)),
                    "layout" => {
                        let t = self.sim.tree();
                        return Ok(V::Array(
                            t.widgets().map(|(i, _)| inspect::region(t, i)).collect(),
                        ));
                    }
                    "region" => {
                        let id = self.sim.global_node(s("name"))?;
                        return Ok(inspect::region(self.sim.tree(), id));
                    }
                    _ => {}
                }
                let count = q["repeat"].as_u64().unwrap_or(1).max(1);
                let crop = flag("crop");
                let crop_rect = if crop {
                    let id = self.sim.global_node("WowCompanionLog")?;
                    let t = self.sim.tree();
                    let r = t[id].solved().rect;
                    let p = n("pad") as f32;
                    let rect = t[t.root()].solved().rect.intersect(Rect {
                        l: r.l - p,
                        b: r.b - p,
                        r: r.r + p,
                        t: r.t + p,
                    });
                    if rect.width() < 1. || rect.height() < 1. {
                        return Err("empty crop".into());
                    }
                    Some(rect)
                } else {
                    None
                };
                let t = self.sim.tree();
                if count > 1 {
                    self.paint.render(t);
                }
                let start = Instant::now();
                for _ in 0..count {
                    self.paint.render(t);
                }
                let ms = start.elapsed().as_secs_f64() * 1000. / count as f64;
                if !s("path").is_empty() {
                    let path = Path::new(s("path"));
                    if let Some(dir) = path.parent() {
                        fs::create_dir_all(dir)?;
                    }
                    self.paint.png(
                        BufWriter::new(fs::File::create(path)?),
                        crop_rect,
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
            self.sim.pointer(pos.0, pos.1)?;
        }
        Ok(V::Bool(true))
    }
}
/// Prints what a session's simulator defines of the game's API, `crates/wowsim-core/host_apis.txt`
/// (`wc-dev sim-api-gaps` reads it): read off the VM after a boot with no addons and an empty
/// pack, every global function and every function of a global table without a metatable
/// (namespaces, not frames). The session's own verbs (session.lua) are not the game's.
fn host_apis() -> Result<()> {
    let empty = env::temp_dir().join(format!("wowsim-host-apis-{}", std::process::id()));
    fs::create_dir(&empty)?;
    let mut sim = pack::assemble(Tree::new(0, 0, Fonts::default()), Assets::default(), &[], &json!({}))?;
    let booted = sim.boot_with(&empty, &[], 0, None);
    fs::remove_dir(&empty)?;
    booted?;
    let names = sim.eval_json(
        r#"local out={}
for k,v in next,_G do
    if type(k)=="string" then
        if type(v)=="function" then out[#out+1]=k
        elseif type(v)=="table" and v~=_G and getmetatable(v)==nil then
            for m,f in next,v do
                if type(m)=="string" and type(f)=="function" then out[#out+1]=k.."."..m end
            end
        end
    end
end
table.sort(out)
return out"#,
        "@host_apis.lua",
        &V::Null,
    )?;
    let mut out = BufWriter::new(io::stdout().lock());
    writeln!(out, "# Written by `wowsim host-apis`; tests/lua.rs holds it current.")?;
    for name in names.as_array().ok_or("host-apis: not a list")? {
        writeln!(out, "{}", name.as_str().ok_or("host-apis: not a name")?)?;
    }
    Ok(())
}
fn main() -> Result<()> {
    wowsim_core::record::init();
    // wow_companion_settings::TOOL: a Python tool the companion's Rust runs never runs our Rust in turn
    if let Some(script) = env::var_os("WOW_COMPANION_TOOL") {
        return Err(format!(
            "tools/{} was run by our Rust and cannot run wowsim in turn (Rust -> Python -> Rust)",
            script.to_string_lossy()
        )
        .into());
    }
    let mut args = env::args().skip(1);
    let command = args.next().unwrap_or_else(|| "stdio".into());
    if matches!(command.as_str(), "storyboard" | "filmstrip" | "diff") {
        println!("{}", storyboard::command(&command, args.collect())?);
        return Ok(());
    }
    // Always named: a built-in default would be the checkout this exe was built in, which a
    // copy of the exe run for another tree (wc-dev plant's overlay) would load instead.
    let root = PathBuf::from(env::var_os("WOWSIM_ADDONS").ok_or("set WOWSIM_ADDONS to the addon folder to load")?);
    let extra: Vec<PathBuf> = env::var_os("WOWSIM_EXTRA_ADDONS")
        .map(|v| {
            env::split_paths(&v)
                .filter(|p| !p.as_os_str().is_empty())
                .collect()
        })
        .unwrap_or_default();
    if command == "harvest-archive" {
        return archive::run(&root, args.collect());
    }
    if command == "host-apis" {
        return host_apis();
    }
    let pack = pack::Pack::load(&root, &extra)?;
    with_session(&pack, |session| commands(session, &command, args))
}

fn with_session<T>(pack: &pack::Pack, f: impl FnOnce(&mut Session) -> Result<T>) -> Result<T> {
    let mut sim = pack.simulator()?;
    sim.exec_host(include_str!("../session.lua"), "@session.lua")?;
    let art = sim.assets_rc();
    f(&mut Session {
        sim: &mut sim,
        pack,
        paint: Renderer::new(&art, 1280, 800),
        width: 1280,
        height: 800,
        snapshots: BTreeMap::new(),
    })
}

fn commands(session: &mut Session, command: &str, mut args: impl Iterator<Item = String>) -> Result<()> {
    match command {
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
