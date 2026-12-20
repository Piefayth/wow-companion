//! Local UI workbench. One event loop owns both simulators and their renderers.
use super::*;
use clap::Parser;
use std::time::{Duration, SystemTime};
use tiny_http::{Header, Method, Request, Response, Server};

#[derive(Parser)]
#[command(name = "wowsim workbench")]
struct Options {
    #[arg(long, default_value = "127.0.0.1")]
    host: String,
    #[arg(long, default_value_t = 8765)]
    port: u16,
    #[arg(long, default_value = "compendium:home")]
    screen: String,
    #[arg(long, default_value = "medium")]
    size: String,
    #[arg(long, default_value = "controller")]
    mode: String,
    #[arg(long, default_value = "default")]
    res: String,
    #[arg(long)]
    ui_scale: Option<f64>,
    #[arg(long)]
    hidpi: bool,
    #[arg(long)]
    real_saves: bool,
    #[arg(long)]
    compare: Option<PathBuf>,
    #[arg(long)]
    no_watch: bool,
    #[arg(long)]
    open: bool,
}

const SCREENS: &[&str] = &[
    "chat",
    "more",
    "panel",
    "compendium:home",
    "compendium:nearby",
    "compendium:zone",
    "compendium:silithus",
    "compendium:services",
    "compendium:professions",
    "compendium:browse",
    "compendium:spells",
    "compendium:recipe",
    "compendium:item",
    "compendium:npc",
    "compendium:quest",
    "compendium:spell",
    "compendium:chart",
    "compendium:map",
    "counter:front",
    "counter:sell",
    "counter:buy_front",
    "counter:buy_shelf",
    "counter:buy_item",
    "counter:posts",
    "counter:bids",
    "counter:inbox",
    "counter:send",
    "errands:front",
    "errands:plan",
    "settings",
];

fn display(q: &V, current: &V) -> Result<V> {
    let (w, h, scale, hd) = match q["preset"].as_str() {
        Some("default") => (1280, 800, 1., false),
        Some("720p") => (1280, 720, 1., true),
        Some("1080p") => (1920, 1080, 1., true),
        Some("1440p") => (2560, 1440, 0.85, true),
        Some("4k") => (3840, 2160, 0.71, true),
        Some(size) => {
            let (w, h) = size.split_once('x').ok_or("unknown resolution")?;
            (
                w.parse::<u64>()?.max(320),
                h.parse::<u64>()?.max(240),
                1.,
                true,
            )
        }
        None => (
            q["width"]
                .as_u64()
                .unwrap_or_else(|| current["width"].as_u64().unwrap()),
            q["height"]
                .as_u64()
                .unwrap_or_else(|| current["height"].as_u64().unwrap()),
            current["scale"].as_f64().unwrap(),
            true,
        ),
    };
    Ok(
        json!({"op":"display","width":w,"height":h,"scale":q["ui_scale"].as_f64().unwrap_or(scale).clamp(0.4,2.),"hidpi":q["hidpi"].as_bool().unwrap_or(hd)}),
    )
}

type Changes = BTreeMap<PathBuf, SystemTime>;
fn scan(dir: &Path, files: &mut Changes) -> io::Result<()> {
    for entry in wowsim_core::record::read_dir(dir)? {
        let entry = entry?;
        let path = entry.path();
        if entry.file_type()?.is_dir() {
            scan(&path, files)?
        } else if path.extension().is_some_and(|e| e == "lua") {
            files.insert(path, wowsim_core::record::metadata(entry.path())?.modified()?);
        }
    }
    Ok(())
}

struct App<'a, 'b, 'c> {
    main: &'a mut Session<'b>,
    other: Option<&'a mut Session<'c>>,
    root: PathBuf,
    files: Changes,
    display: V,
    state: V,
    rendered: u64,
    seq: u64,
}

fn start(s: &mut Session, state: &V, display: &V, saves: &[PathBuf]) -> Result<V> {
    let fixtures = saves.is_empty().then(|| s.pack.fixtures());
    let boot = s.run(&json!({"op":"boot","fixtures":fixtures,"saves":saves}))?;
    s.run(display)?;
    for (op, key) in [("size", "size"), ("mode", "mode"), ("goto", "screen")] {
        s.run(&json!({"op":op,(key):state[key]}))?;
    }
    if state["combat"] == true {
        s.run(&json!({"op":"combat","combat":true}))?;
    }
    Ok(boot["boot_ms"].clone())
}

fn frame(s: &mut Session, crop: bool) -> Result<tiny_skia::Pixmap> {
    let rect = s.crop(crop.then_some(40.))?;
    s.paint.render(s.sim.tree());
    Ok(s.paint.frame(rect).into_owned())
}

fn diff(a: &mut tiny_skia::Pixmap, b: &tiny_skia::Pixmap) -> f64 {
    let (w, h) = (a.width() as usize, a.height() as usize);
    let (bw, bh) = (b.width() as usize, b.height() as usize);
    let mut changed = 0;
    for (i, p) in a.data_mut().chunks_exact_mut(4).enumerate() {
        let x = (2 * (i % w) + 1) * bw / (2 * w);
        let y = (2 * (i / w) + 1) * bh / (2 * h);
        let offset = (y * bw + x) * 4;
        if p.iter()
            .zip(&b.data()[offset..])
            .any(|(&v, &u)| v.abs_diff(u) > 4)
        {
            p.copy_from_slice(&[255, 48, 64, 255]);
            changed += 1;
        } else {
            for v in &mut p[..3] {
                *v = (*v as f32 * 0.35) as u8
            }
            p[3] = 255
        }
    }
    changed as f64 * 100. / (w * h) as f64
}

impl App<'_, '_, '_> {
    fn boot(&mut self, real: bool) -> Result<()> {
        let saves = if real {
            installation::saves(&self.root)?
        } else {
            vec![]
        };
        let reset = |s: &mut Session| -> Result<V> {
            if self.seq > 0 {
                *s.sim = s.pack.simulator()?;
                s.sim
                    .exec_host(include_str!("../../session.lua"), "@session.lua")?;
            }
            start(s, &self.state, &self.display, &saves)
        };
        let ms = reset(self.main)?;
        if let Some(other) = &mut self.other {
            reset(other)?;
        }
        self.state["boot_ms"] = ms;
        self.state["real_saves"] = json!(real);
        self.seq += 1;
        Ok(())
    }

    fn state(&mut self) -> Result<V> {
        if self.rendered != self.seq {
            let s = &mut self.state;
            let draw = self.main.run(&json!({"op":"render"}))?;
            let audit = self.main.run(&json!({"op":"audit"}))?;
            let diag = self
                .main
                .sim
                .eval_json("return Diagnostics()", "@diagnostics", &V::Null)?;
            let errors: Vec<_> = ["errors", "problems"]
                .into_iter()
                .flat_map(|k| diag[k].as_array().into_iter().flatten())
                .collect();
            let d = &self.display;
            s["canvas_size"] = json!([d["width"], d["height"]]);
            s["ui_scale"] = d["scale"].clone();
            s["hidpi"] = d["hidpi"].clone();
            s["pixel_ratio"] = json!(if d["hidpi"] == true {
                d["height"].as_f64().unwrap() / 768.
            } else {
                1.
            });
            s["frame_seq"] = json!(self.seq);
            s["render_calls"] = json!(s["render_calls"].as_u64().unwrap_or(0) + 1);
            s["render_ms"] = draw["render_ms"].clone();
            s["missing_assets"] = json!(draw["missing"].as_array().unwrap().len());
            s["overlaps"] = audit["overlap_count"].clone();
            s["overflows"] = audit["overflow_count"].clone();
            s["visible_fontstrings"] = audit["visible_fontstrings"].clone();
            s["lua_error_count"] = json!(errors.len());
            s["lua_errors"] = json!(&errors[..errors.len().min(10)]);
            s["live"] = self
                .main
                .sim
                .eval_json("return Live()", "@live", &V::Null)?;
            self.rendered = self.seq;
        }
        Ok(self.state.clone())
    }

    fn reload(&mut self, mut paths: Vec<PathBuf>) -> Result<V> {
        if paths.is_empty() {
            let mut current = Changes::new();
            scan(&self.root, &mut current)?;
            paths.extend(
                current
                    .iter()
                    .filter(|(k, v)| self.files.get(*k) != Some(*v))
                    .map(|(k, _)| k.clone()),
            );
            self.files = current;
        }
        let mut names = vec![];
        for path in &mut paths {
            *path = wowsim_core::record::canonicalize(&*path)?;
            if path.extension().is_none_or(|x| x != "lua") {
                return Err("expected addon Lua file".into());
            }
            names.push(format!(
                "addon/{}",
                path.strip_prefix(&self.root)?
                    .to_string_lossy()
                    .replace('\\', "/")
            ));
        }
        let start = Instant::now();
        let mut errors = vec![];
        let mut count = 0;
        if !paths.is_empty() {
            let s = &mut self.main;
            let before = s.sim.eval_json(
                "debug.counter() return debug.instructions()",
                "@start",
                &V::Null,
            )?;
            for path in paths {
                if let Err(e) = s.sim.exec_file(&path) {
                    errors.push(e.to_string())
                }
            }
            s.tick(0.05, 2)?;
            count = s
                .sim
                .eval_json("return debug.instructions()", "@end", &V::Null)?
                .as_u64()
                .unwrap()
                - before.as_u64().unwrap();
            self.state["last_reload_files"] = json!(names);
            self.state["hot_reload_ms"] = json!(start.elapsed().as_secs_f64() * 1000.);
            self.state["hot_reload_instructions"] = json!(count);
            self.seq += 1;
        }
        Ok(
            json!({"reloaded":names,"errors":errors,"hot_reload_instructions":count,"hot_reload_ms":start.elapsed().as_secs_f64()*1000.}),
        )
    }

    fn post(&mut self, op: &str, mut q: V) -> Result<V> {
        if !q.is_object() {
            return Err("expected a JSON object".into());
        }
        q["op"] = json!(op);
        match op {
            "reload" => {
                return self.reload(match q.get("files") {
                    Some(v) => serde_json::from_value(v.clone())?,
                    None => vec![],
                });
            }
            "inspect" => return self.main.run(&q),
            "snapshot" => {
                let dir = PathBuf::from(
                    env::var_os("WC_UI_THINK_DIR")
                        .unwrap_or_else(|| env::temp_dir().join("wc-workbench").into_os_string()),
                )
                .join("proof/snapshots");
                fs::create_dir_all(&dir)?;
                let name = q["name"]
                    .as_str()
                    .filter(|s| !s.is_empty())
                    .unwrap_or(self.state["screen"].as_str().unwrap());
                let safe = name.replace(
                    |c: char| !c.is_alphanumeric() && !matches!(c, '-' | '_'),
                    "_",
                );
                let path = dir.join(format!(
                    "{safe}_{}.png",
                    SystemTime::now()
                        .duration_since(SystemTime::UNIX_EPOCH)?
                        .as_nanos()
                ));
                let img = frame(self.main, true)?;
                wowsim_core::render::png(&img, BufWriter::new(fs::File::create_new(&path)?))?;
                return Ok(json!({"saved":path,"size":[img.width(),img.height()]}));
            }
            "saves" => {
                self.boot(q["real_saves"] == true)?;
                return self.state();
            }
            "display" => q = display(&q, &self.display)?,
            "tick" => q = json!({"op":"advance","seconds":q["seconds"].as_f64().unwrap_or(0.2)}),
            "size" if q["width"].is_u64() && q["height"].is_u64() => {
                q["size"] = json!(format!("{}x{}", q["width"], q["height"]))
            }
            "size" | "goto" | "combat" | "mode" | "mouse" | "key" | "pad" => (),
            _ => return Err("unknown workbench operation".into()),
        }
        let key = if op == "goto" { "screen" } else { op };
        if matches!(key, "screen" | "size" | "mode") && !q[key].is_string() {
            return Err("expected a string".into());
        }
        self.main.run(&q)?;
        if let Some(other) = &mut self.other {
            other.run(&q)?;
        }
        match key {
            "screen" | "size" | "mode" | "combat" => self.state[key] = q[key].clone(),
            "display" => self.display = q,
            _ => (),
        }
        self.seq += 1;
        self.state()
    }

    fn request(&mut self, req: &mut Request) -> Result<(&'static str, Vec<u8>)> {
        let (path, query) = req.url().split_once('?').unwrap_or((req.url(), ""));
        let data = match (req.method(), path) {
            (Method::Get, "/" | "/index.html") => {
                return Ok((
                    "text/html; charset=utf-8",
                    include_bytes!("index.html").to_vec(),
                ));
            }
            (Method::Get, "/api/state") => self.state()?,
            (Method::Get, "/api/frame") => {
                let args: BTreeMap<_, _> =
                    query.split('&').filter_map(|x| x.split_once('=')).collect();
                let crop = matches!(args.get("crop"), Some(&("1" | "true" | "yes")));
                let which = args.get("which").copied().unwrap_or("main");
                let mut img = match (&mut self.other, which) {
                    (Some(other), "compare") => frame(other, crop)?,
                    _ => frame(self.main, crop)?,
                };
                if let (Some(other), "diff") = (&mut self.other, which) {
                    self.state["diff_pct"] = json!(diff(&mut img, &frame(other, crop)?))
                }
                let mut bytes = vec![];
                wowsim_core::render::png(&img, &mut bytes)?;
                return Ok(("image/png", bytes));
            }
            (Method::Post, path) if path.starts_with("/api/") => {
                let op = path[5..].to_string();
                self.post(&op, serde_json::from_reader(req.as_reader())?)?
            }
            _ => return Err("unknown request".into()),
        };
        Ok(("application/json", serde_json::to_vec(&data)?))
    }
}

pub(super) fn run(args: impl Iterator<Item = String>) -> Result<()> {
    let opt = Options::parse_from(std::iter::once("workbench".to_string()).chain(args));
    let root = wowsim_core::record::canonicalize(env::var_os("WOWSIM_ADDONS").unwrap_or_else(|| "addon".into()))?;
    let pack = pack::Pack::load(&root, &[])?;
    let server = Server::http((opt.host.as_str(), opt.port)).map_err(|e| e.to_string())?;
    let serve = |main: &mut Session, other: Option<&mut Session>| -> Result<()> {
        let mut app = App {
            main,
            other,
            root: root.clone(),
            files: Changes::new(),
            rendered: 0,
            seq: 0,
            display: display(
                &json!({"preset":opt.res,"ui_scale":opt.ui_scale,"hidpi":opt.hidpi.then_some(true)}),
                &V::Null,
            )?,
            state: json!({"screen":opt.screen,"size":opt.size,"mode":opt.mode,"combat":false,"screens":SCREENS,
                "compare_enabled":opt.compare.is_some(),"compare_worktree":opt.compare,"diff_pct":0,
                "hot_reload_ms":0,"hot_reload_instructions":0,"last_reload_files":[]}),
        };
        app.boot(opt.real_saves)?;
        app.state()?;
        scan(&root, &mut app.files)?;
        let url = format!("http://{}/", server.server_addr());
        println!("{url}");
        io::stdout().flush()?;
        if opt.open {
            #[cfg(windows)]
            std::process::Command::new("explorer.exe")
                .arg(&url)
                .spawn()?;
            #[cfg(not(windows))]
            std::process::Command::new("xdg-open").arg(&url).spawn()?;
        }
        let period = Duration::from_millis(200);
        let mut last = Instant::now();
        loop {
            if !opt.no_watch && last.elapsed() >= period {
                if let Err(e) = app.reload(vec![]) {
                    eprintln!("{e}")
                }
                last = Instant::now();
            }
            let Some(mut req) = server.recv_timeout(period)? else {
                continue;
            };
            let (status, kind, data) = match app.request(&mut req) {
                Ok((kind, data)) => (200, kind, data),
                Err(e) => (
                    400,
                    "application/json",
                    serde_json::to_vec(&json!({"error":e.to_string()}))?,
                ),
            };
            let response = Response::from_data(data)
                .with_status_code(status)
                .with_header(Header::from_bytes("Content-Type", kind).unwrap())
                .with_header(Header::from_bytes("Cache-Control", "no-store").unwrap());
            if let Err(e) = req.respond(response) {
                eprintln!("{e}")
            }
        }
    };
    with_session(&pack, |main| match &opt.compare {
        None => serve(main, None),
        Some(tree) => with_session(&pack::Pack::load(&tree.join("addon"), &[])?, |other| {
            serve(main, Some(other))
        }),
    })
}
