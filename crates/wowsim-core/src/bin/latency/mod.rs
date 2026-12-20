mod slice;

use super::*;
use std::sync::LazyLock;

pub(super) const PER_MS: i64 = 1 << 17;
const BUDGET: i64 = 1000 * PER_MS / 60;
const REFERENCE: usize = 60;
#[cfg(test)]
const TAB: &str = "tab.r1.compendium-counter";
#[cfg(test)]
const MOUSE: &str = "mouse.row.counter-front";
const METRICS: [&str; 17] = [
    "press",
    "press_c",
    "api",
    "widgets",
    "press_alloc",
    "settle",
    "after",
    "after_c",
    "after_api",
    "alloc",
    "peak",
    "peak_c",
    "peak_api",
    "steady",
    "steady_c",
    "steady_api",
    "steady_alloc",
];

#[derive(Clone, Copy, serde::Deserialize)]
struct Limits {
    press: i64,
    api: i64,
    widgets: i64,
    peak: i64,
    peak_api: i64,
    settle: i64,
}

impl Limits {
    fn metrics(self) -> [(&'static str, i64); 6] {
        [
            ("press", self.press),
            ("api", self.api),
            ("widgets", self.widgets),
            ("peak", self.peak),
            ("peak_api", self.peak_api),
            ("settle", self.settle),
        ]
    }
}

#[derive(serde::Deserialize)]
struct Tab {
    name: String,
    screen: String,
    first: Limits,
    repeat: Limits,
}

#[derive(Debug, PartialEq, serde::Deserialize)]
#[serde(untagged)]
enum Action {
    Steps(Vec<V>),
    #[serde(skip)]
    Shoulder {
        button: String,
        to: usize,
    },
}

impl Action {
    fn dispatch(&self, s: &mut Session) -> Result<()> {
        match self {
            Self::Shoulder { button, .. } => s.pad(button, "press", 0.),
            Self::Steps(ops) => ops.iter().try_for_each(|op| input(s, op)),
        }
    }

    fn limits(&self, visit: usize) -> Option<Limits> {
        let Self::Shoulder { to, .. } = self else {
            return None;
        };
        let tab = &SUITE.tabs[*to];
        Some([tab.first, tab.repeat][visit])
    }
}

#[derive(serde::Deserialize)]
struct Case {
    mode: String,
    screen: String,
    setup: Vec<V>,
    action: Action,
    fixture: Vec<String>,
    observe: usize,
    check: String,
}
#[derive(serde::Deserialize)]
struct Suite {
    helpers: String,
    fixtures: BTreeMap<String, String>,
    tabs: Vec<Tab>,
    scenarios: BTreeMap<String, Case>,
}
static SUITE: LazyLock<Suite> = LazyLock::new(|| {
    let mut suite: Suite = serde_json::from_str(include_str!("../../latency.json")).unwrap();
    let n = suite.tabs.len();
    for (i, from) in suite.tabs.iter().enumerate() {
        for (button, to) in [("R1", (i + 1) % n), ("L1", (i + n - 1) % n)] {
            let id = format!("tab.{button}.{}-{}", from.name, suite.tabs[to].name).to_lowercase();
            let case = Case {
                mode: "controller".into(),
                screen: from.screen.clone(),
                setup: vec![],
                action: Action::Shoulder {
                    button: button.into(),
                    to,
                },
                fixture: vec![],
                observe: 120,
                check: String::new(),
            };
            assert!(suite.scenarios.insert(id, case).is_none());
        }
    }
    suite
});

fn login(
    s: &mut Session,
    count: bool,
    saves: &[PathBuf],
    build: Option<&str>,
    frames: Option<u32>,
) -> Result<()> {
    wowsim_core::offline::public_player(s.sim)?;
    s.run(&json!({"op":"probe","per_ms":if count {json!(PER_MS)}else{json!(false)}}))?;
    let temp;
    let history;
    let files = if saves.is_empty() {
        // Reload the writer's own blocks so the measured login has cold directories.
        temp = Temp::create(&env::temp_dir(), "latency-history")?;
        history = temp.0.join("history.lua");
        let start = s.sim.snapshot();
        let mut fixture = wowsim_core::record::read_to_string(s.pack.fixtures())?;
        fixture.push('\n');
        fixture.push_str(include_str!("history.lua"));
        s.sim.call_global_noargs("Populate")?;
        s.pack.boot(s.sim, 0, Some(&fixture))?;
        s.wait_until(1. / 60., 600, "return HarvestChecklistDB.checkpoint ~= nil")?;
        check_diagnostics(s)?;
        save(
            s,
            &json!([
                "HarvestDB",
                "HarvestCharacterDB",
                "HarvestChecklistDB",
                "WowCompanionDB"
            ]),
            &history,
        )?;
        s.sim.restore(&start);
        std::slice::from_ref(&history)
    } else {
        saves
    };
    s.run(&json!({
        "op":"boot", "frames":frames, "saves":files, "build":build,
        "fixtures":saves.is_empty().then(||s.pack.fixtures())
    }))?;
    Ok(())
}

fn boot(s: &mut Session, count: bool, saves: &[PathBuf], build: Option<&str>) -> Result<()> {
    login(s, count, saves, build, None)?;
    s.sim.exec_named(&SUITE.helpers, "@input_latency_helpers")?;
    Ok(())
}

fn script(s: &mut Session, code: &str) -> Result<V> {
    Ok(s.sim.eval_json(code, "@session", &V::Null)?)
}

fn check_diagnostics(s: &mut Session) -> Result<()> {
    script(
        s,
        "local d=Diagnostics(true) assert(not d.errors[1],d.errors[1]) assert(not d.problems[1],d.problems[1])",
    )?;
    Ok(())
}

fn input(s: &mut Session, op: &V) -> Result<()> {
    if matches!(op["op"].as_str(), Some("click" | "wheel")) {
        let xy = script(
            s,
            &format!("return Centre({})", op["target"].as_str().unwrap()),
        )?;
        let scale = script(s, "return UIParent:GetEffectiveScale()")?
            .as_f64()
            .unwrap();
        s.run(&json!({"op":"mouse","action":op["op"],"button":op["button"],"delta":op["delta"],
        "x":xy[0].as_f64().ok_or("missing target x")?*scale,"y":s.height as f64-xy[1].as_f64().ok_or("missing target y")?*scale}))?;
    } else {
        s.run(op)?;
    }
    Ok(())
}

impl Case {
    fn open(&self, s: &mut Session) -> Result<usize> {
        script(s, "_INPUT_LATENCY.Arm()")?;
        s.run(&json!({"op":"size","size":"medium"}))?;
        s.run(&json!({"op":"mode","mode":self.mode}))?;
        s.run(&json!({"op":"goto","screen":self.screen}))?;
        let mut waits = 0;
        let mut settle = |s: &mut Session| {
            waits += 1;
            s.tick(1. / 60., 120)
        };
        settle(s)?;
        for op in &self.setup {
            if let Some(code) = op.as_str() {
                script(s, code)?;
            } else if op["op"] == "wait" {
                settle(s)?;
            } else {
                input(s, op)?
            }
        }
        if !self.setup.is_empty() {
            settle(s)?;
        }
        check_diagnostics(s)?;
        Ok(waits)
    }
    fn measure(&self, s: &mut Session, profile: bool, alloc: bool) -> Result<V> {
        s.sim.eval_json(
            "_INPUT_LATENCY.Press(...)",
            "@session",
            &json!({"observe":self.observe,"profile":profile,"alloc":alloc}),
        )?;
        let out = if let Action::Shoulder { to, .. } = self.action {
            self.switch(s, &SUITE.tabs[to])?
        } else {
            self.action.dispatch(s)?;
            let n = script(s, "return _INPUT_LATENCY.Remaining()")?
                .as_u64()
                .unwrap();
            s.tick(1. / 60., n + REFERENCE as u64)?;
            script(s, "return _INPUT_LATENCY.Disarm()")?
        };
        check_diagnostics(s)?;
        Ok(out)
    }
    fn switch(&self, s: &mut Session, to: &Tab) -> Result<V> {
        let mut paint = inspect::PaintChanges::default();
        paint.update(s.sim.tree_mut());
        let timeline = |s: &mut Session, mut paint: inspect::PaintChanges| {
            (0..self.observe + REFERENCE)
                .map(|_| {
                    s.sim.tick(1. / 60.)?;
                    Ok(paint.update(s.sim.tree_mut()))
                })
                .collect::<Result<Vec<_>>>()
        };
        let start = s.sim.snapshot();
        let idle = timeline(s, paint.clone())?;
        check_diagnostics(s)?;
        s.sim.restore(&start);

        let before = s.sim.tree().widgets().count();
        self.action.dispatch(s)?;
        let widgets = s.sim.tree().widgets().count() - before;
        let changes = timeline(s, paint)?;
        let mut out = script(s, "return _INPUT_LATENCY.Disarm()")?;
        let tab = script(s, "return Live().tab")?;
        if tab != to.name {
            return Err(format!("expected {}, landed on {tab}", to.name).into());
        }
        out["widgets"] = json!(widgets);
        out["settle"] = json!(
            changes
                .iter()
                .zip(idle)
                .rposition(|(change, background)| change.is_some() && *change != background)
                .map_or(0, |i| i + 1)
        );
        Ok(out)
    }
    fn replay(
        &self,
        s: &mut Session,
        fixtures: bool,
        profile: bool,
        alloc: bool,
    ) -> Result<[V; 2]> {
        if fixtures && !self.fixture.is_empty() {
            script(
                s,
                &self
                    .fixture
                    .iter()
                    .map(|k| SUITE.fixtures[k].as_str())
                    .collect::<String>(),
            )?;
        }
        let mut phase = |warm| {
            self.open(s)?;
            let out = self.measure(s, profile && warm, alloc)?;
            if fixtures && !self.check.is_empty() {
                script(s, &self.check)?;
            }
            Ok::<_, Box<dyn std::error::Error>>(out)
        };
        Ok([phase(false)?, phase(true)?])
    }
}
#[derive(Debug, PartialEq, Clone)]
struct Summary {
    screen: V,
    observe: usize,
    values: BTreeMap<&'static str, i64>,
}
impl Summary {
    fn new(out: &V) -> Self {
        let observe = out["observe"].as_u64().unwrap() as usize;
        let mut values = BTreeMap::from([("settle", out["settle"].as_i64().unwrap())]);
        if let Some(widgets) = out["widgets"].as_i64() {
            values.insert("widgets", widgets);
        }
        let mut frames = 0;
        for p in out["phases"].as_array().unwrap() {
            let frame = p["name"] == "frame";
            let keys = if !frame {
                ["press", "press_c", "api", "press_alloc"]
            } else if frames < observe {
                ["after", "after_c", "after_api", "alloc"]
            } else {
                ["steady", "steady_c", "steady_api", "steady_alloc"]
            };
            for (key, field) in keys.into_iter().zip(["ours", "blocks", "api", "bytes"]) {
                *values.entry(key).or_default() += p[field].as_i64().unwrap();
            }
            if frame {
                for (key, field) in [("peak", "ours"), ("peak_c", "blocks"), ("peak_api", "api")] {
                    let v = values.entry(key).or_default();
                    *v = (*v).max(p[field].as_i64().unwrap());
                }
                frames += 1;
            }
        }
        assert_eq!(frames, observe + REFERENCE);
        Self {
            screen: out["screen"].clone(),
            observe,
            values,
        }
    }
    fn unsettled(&self) -> bool {
        self.values["settle"] >= self.observe as i64
    }
    fn physics(&self, limits: Option<Limits>) -> Vec<String> {
        let mut errors = vec![];
        if self.unsettled() {
            errors.push(format!(
                "unsettled: {}/{}",
                self.values["settle"], self.observe
            ));
        }
        let tab;
        let caps: &[_] = if let Some(limits) = limits {
            tab = limits.metrics();
            &tab
        } else {
            &[("press", BUDGET), ("peak", BUDGET)]
        };
        for &(key, limit) in caps {
            if self.values[key] > limit {
                errors.push(format!(
                    "frame budget exceeded: {key} {} > {limit}",
                    self.values[key]
                ));
            }
        }
        errors
    }
    fn describe(&self) -> String {
        let mut text = format!("screen={}", self.screen);
        for m in METRICS {
            if let Some(value) = self.values.get(m) {
                text += &format!(" {m}={value}");
            }
        }
        text
    }
    fn compare(&self, b: &Self) -> Vec<String> {
        assert_eq!(self.observe, b.observe);
        if self.unsettled() || b.unsettled() {
            return vec![format!(
                "unsettled: {} -> {}",
                b.values["settle"], self.values["settle"]
            )];
        }
        let mut changes = vec![];
        if self.screen != b.screen {
            changes.push(format!(
                "behaviour change:\n  base {}\n  head {}",
                b.describe(),
                self.describe()
            ));
        }
        for m in METRICS {
            let Some(new) = self.values.get(m) else {
                continue;
            };
            let old = &b.values[m];
            if new > old {
                changes.push(format!("{m} {old} -> {new}"));
            }
        }
        changes
    }
}

#[cfg(test)]
#[path = "../../../tests/sim/latency.rs"]
mod tests;

use clap::Parser;
use std::process::Command;

#[derive(Parser)]
#[command(name = "wowsim input-latency")]
struct Options {
    #[arg(long)]
    saves: bool,
    /// Check each startup frame against the scheduler budget before opening a screen.
    #[arg(long, value_name = "FRAMES", requires = "saves",
        conflicts_with_all = ["startup", "frames", "time", "profile", "alloc", "base", "ids"])]
    slice: Option<std::num::NonZeroUsize>,
    #[arg(long,conflicts_with_all=["alloc","profile","base","startup"])]
    time: bool,
    #[arg(long, conflicts_with = "alloc")]
    profile: bool,
    #[arg(long, conflicts_with = "startup")]
    alloc: bool,
    #[arg(long,num_args=0..=1,default_missing_value="compendium:home")]
    startup: Option<String>,
    #[arg(long, requires = "startup")]
    setup: Option<String>,
    #[arg(long, default_value_t = 36000)]
    frames: u64,
    #[arg(long,num_args=0..,requires="startup")]
    alone: Vec<u64>,
    #[arg(long,requires_all=["startup","saves"])]
    logout: Option<PathBuf>,
    #[arg(long, requires = "saves")]
    saves_from: Option<PathBuf>,
    #[arg(long, requires = "saves")]
    archive: Option<PathBuf>,
    #[arg(long, requires = "saves")]
    journal_through: Option<u64>,
    #[arg(long, requires = "startup")]
    eval: Option<String>,
    #[arg(long, conflicts_with = "startup")]
    base: Option<String>,
    ids: Vec<String>,
}

fn profile(p: &V) {
    for key in ["incl", "self", "lines", "api"] {
        if let Some(t) = p[key].as_object() {
            let mut rows: Vec<_> = t.iter().collect();
            rows.sort_by_key(|(_, v)| std::cmp::Reverse(v.as_u64()));
            for (name, v) in rows.iter().take(30) {
                println!("{key:6} {v:>12}  {name}")
            }
        }
    }
}

fn save(s: &mut Session, names: &V, path: &Path) -> Result<()> {
    let data = s.sim.eval_json(include_str!("save.lua"), "@save", names)?;
    fs::write(path, data.as_str().ok_or("invalid save")?)?;
    Ok(())
}

fn logout(s: &mut Session, root: &Path, saves: &[PathBuf], out: &Path) -> Result<()> {
    let mut waited = 0;
    while script(s, include_str!("keeping.lua"))? != true {
        if waited >= 36000 {
            return Err("the Compendium's work did not finish".into());
        }
        s.tick(1. / 60., 60)?;
        waited += 60;
    }
    script(s, "FIRE('PLAYER_LOGOUT')")?;
    fs::create_dir_all(out)?;
    for file in saves.iter().filter(|p| p.ends_with("Harvest.lua")) {
        wowsim_core::record::copy(file, out.join("Harvest.lua"))?;
    }
    for dir in installation::files(root)? {
        let name = dir.file_name().unwrap().to_string_lossy();
        let toc = dir.join(format!("{name}.toc"));
        if name == "Harvest" || !wowsim_core::record::is_file(&toc) {
            continue;
        }
        let toc = wowsim_core::boot::parse(&wowsim_core::record::read_to_string(&toc)?);
        let Some(vars) = toc.metadata.get("SavedVariables") else {
            continue;
        };
        let names=s.sim.eval_json("local out={} for _,n in ipairs(...) do if _G[n]~=nil then out[#out+1]=n end end return out",
            "@present",&json!(vars.split(',').map(str::trim).collect::<Vec<_>>()))?;
        if names.is_array() {
            save(s, &names, &out.join(format!("{name}.lua")))?;
        }
    }
    Ok(())
}

fn startup(s: &mut Session, opt: &Options, screen: &str) -> Result<()> {
    if let Some(code) = &opt.setup {
        script(s, code)?;
    }
    script(s, "_INPUT_LATENCY.Arm()")?;
    s.run(&json!({"op":"size","size":"medium"}))?;
    s.run(&json!({"op":"mode","mode":"controller"}))?;
    s.sim.eval_json(concat!("local a=... local alone={} for _,n in ipairs(a.alone) do alone[n]=true end _INPUT_LATENCY.Startup((function(...)\n",
        include_str!("watch.lua"),"\nend)(alone),a)"),"@watch",&json!({"profile":opt.profile,"every":4096,"alone":opt.alone}))?;
    s.run(&json!({"op":"goto","screen":screen}))?;
    for n in (0..opt.frames).step_by(60) {
        s.tick(1. / 60., 60.min(opt.frames - n))?;
        if script(
            s,
            "local m=WC.Kept('Startup').marks return not not (m['Journal folded'] and m['Pack claims ready'] and m['Zone places found'] and m['Compendium warm'])",
        )? == true
        {
            break;
        }
    }
    let out = script(s, "return _INPUT_LATENCY.Disarm()")?;
    let mut work = 0;
    let mut heavy = vec![];
    let mut buckets = [0; 4];
    let mut last = None;
    let mut ready = false;
    for (i, row) in out["phases"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|r| r["name"] == "frame")
        .enumerate()
    {
        let ours = row["ours"].as_u64().unwrap();
        work += ours;
        heavy.push((ours, i + 1));
        if !ready {
            buckets[[0.10, 0.18, 0.5]
                .partition_point(|&p| ours as f64 >= p * PER_MS as f64 * 1000. / 60.)] += 1;
        }
        let watch = &row["watch"];
        if last.is_none_or(|(_, rows)| rows != &watch["rows"]) {
            last = Some((i + 1, &watch["rows"]))
        }
        for mark in watch["marks"].as_array().into_iter().flatten() {
            println!(
                "frame {} {mark}, {work} instructions, clock {}",
                i + 1,
                watch["clock"]
            );
            if mark == "Journal folded" {
                ready = true;
                println!(
                    "journal phases (ms) {}, frames by share <10%, <18%, <50%, >=50% {buckets:?}",
                    watch["phases"]
                );
            }
        }
    }
    heavy.sort_unstable_by(|a, b| b.cmp(a));
    println!(
        "{} frames, {work} instructions, last list change {last:?}, heaviest (instructions, frame) {:?}",
        heavy.len(),
        &heavy[..5.min(heavy.len())]
    );
    for part in out["profiles"].as_array().into_iter().flatten() {
        println!("through {} {}", part["upto"], part["label"]);
        profile(&part["profile"]);
    }
    profile(&out["profile"]);
    if let Some(code) = &opt.eval {
        println!("{:#}", script(s, code)?)
    }
    Ok(())
}

type Results = BTreeMap<String, [Summary; 2]>;
fn measure(
    root: &Path,
    opt: &Options,
    saves: &[PathBuf],
    extra: &[PathBuf],
    build: Option<&str>,
    before: Option<&Results>,
    head: bool,
) -> Result<Results> {
    let pack = pack::Pack::load(root, extra)?;
    with_session(&pack, |s| {
        boot(s, !opt.time, saves, build)?;
        let mut rows = Results::new();
        if let Some(screen) = &opt.startup {
            startup(s, opt, screen)?;
            if let Some(out) = &opt.logout {
                logout(s, root, saves, out)?;
            }
            return Ok(rows);
        }
        let snap = s.sim.snapshot();
        let mut failures = vec![];
        for id in &opt.ids {
            let case = &SUITE.scenarios[id];
            let mut sample = || {
                s.sim.restore(&snap);
                case.replay(s, saves.is_empty(), head && opt.profile, head && opt.alloc)
            };
            if opt.time {
                let mut ms = [0.; 5];
                for t in &mut ms {
                    *t = sample()?[1]["phases"]
                        .as_array()
                        .unwrap()
                        .iter()
                        .filter(|v| v["name"] != "frame")
                        .map(|v| v["ms"].as_f64().unwrap())
                        .sum::<f64>();
                }
                ms.sort_by(f64::total_cmp);
                println!(
                    "{id} warm median {:.3} ms ({:.3}..{:.3})",
                    ms[2], ms[0], ms[4]
                );
                continue;
            }
            let trace = match sample() {
                Ok(t) => t,
                Err(e) => {
                    eprintln!("{id}: {e}");
                    failures.push(id.as_str());
                    continue;
                }
            };
            let totals = trace.each_ref().map(Summary::new);
            if head {
                for (i, phase) in ["cold", "warm"].iter().enumerate() {
                    println!(
                        "{id} {phase} {}{}",
                        totals[i].describe(),
                        if totals[i].unsettled() {
                            " UNSETTLED"
                        } else {
                            ""
                        }
                    );
                    if let Some(b) = before {
                        for change in totals[i].compare(&b[id][i]) {
                            println!("  {change}")
                        }
                    }
                    for violation in totals[i].physics(case.action.limits(i)) {
                        println!("  {violation}");
                    }
                }
                if opt.profile {
                    profile(&trace[1]["profile"])
                }
                if opt.alloc {
                    let sites = script(s, "return debug.allocreport()")?;
                    for site in sites
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter(|p| p["bytes"] != 0)
                    {
                        println!("{site}")
                    }
                }
            }
            rows.insert(id.clone(), totals);
        }
        if !failures.is_empty() {
            return Err(format!("failed inputs: {}", failures.join(", ")).into());
        }
        Ok(rows)
    })
}

pub(super) fn run(args: impl Iterator<Item = String>) -> Result<()> {
    let mut opt = Options::parse_from(std::iter::once("input-latency".to_string()).chain(args));
    let root = wowsim_core::record::canonicalize(env::var_os("WOWSIM_ADDONS").unwrap_or_else(|| "addon".into()))?;
    if opt.ids.is_empty() && opt.slice.is_none() {
        opt.ids = SUITE.scenarios.keys().cloned().collect()
    }
    for id in &opt.ids {
        if !SUITE.scenarios.contains_key(id) {
            return Err(
                format!("unknown scenario {id}, known: {:?}", SUITE.scenarios.keys()).into(),
            );
        }
    }
    let mut saves = vec![];
    let mut extra = vec![];
    let mut build = None;
    let tmp = Temp::create(&env::temp_dir(), "latency")?;
    if opt.saves {
        extra.push(match &opt.archive {
            Some(p) => p.clone(),
            None => installation::addons()?.join("Harvest_Archive"),
        });
        build = Some(installation::build()?.version);
        let paths = match &opt.saves_from {
            Some(dir) => installation::files(dir)?
                .into_iter()
                .filter(|p| p.extension().is_some_and(|e| e == "lua"))
                .collect(),
            None => installation::saves(&root)?,
        };
        if paths.is_empty() {
            return Err("no saves found".into());
        }
        for path in paths {
            let copy = tmp.0.join(path.file_name().unwrap());
            wowsim_core::record::copy(path, &copy)?;
            saves.push(copy);
        }
        if let Some(seq) = opt.journal_through {
            with_session(&pack::Pack::load(&root, &[])?, |s| {
                let path = tmp.0.join("Harvest.lua");
                s.sim.exec_file(&path)?;
                s.sim
                    .eval_json(include_str!("journal.lua"), "@journal", &json!(seq))?;
                save(s, &json!(["HarvestDB"]), &path)
            })?;
        }
    }
    if let Some(frames) = opt.slice {
        let pack = pack::Pack::load(&root, &extra)?;
        return slice::run(&pack, frames.get(), &saves, build.as_deref());
    }
    let before = if let Some(base) = &opt.base {
        let archive = tmp.0.join("base.tar");
        if !Command::new("git")
            .args(["archive", "--format=tar", "-o"])
            .arg(&archive)
            .arg("--end-of-options")
            .arg(base)
            .arg("addon")
            .status()?
            .success()
            || !Command::new("tar")
                .arg("-xf")
                .arg(archive)
                .arg("-C")
                .arg(&tmp.0)
                .status()?
                .success()
        {
            return Err(format!("cannot extract {base}").into());
        }
        wowsim_core::record::copy(root.join("../crates/wowsim-core/src/fixtures.lua"), {
            let dir = tmp.0.join("crates/wowsim-core/src");
            fs::create_dir_all(&dir)?;
            dir.join("fixtures.lua")
        })?;
        Some(measure(
            &tmp.0.join("addon"),
            &opt,
            &saves,
            &extra,
            build.as_deref(),
            None,
            false,
        )?)
    } else {
        None
    };
    measure(
        &root,
        &opt,
        &saves,
        &extra,
        build.as_deref(),
        before.as_ref(),
        true,
    )?;
    Ok(())
}
