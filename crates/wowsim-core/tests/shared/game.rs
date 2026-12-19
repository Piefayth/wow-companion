use serde_json::{Value, json};
use std::{path::Path, sync::OnceLock};
use wowsim_core::{pack::load_headless, record, vm::Simulator};
pub const ROOT: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../");
pub fn read(path: &str) -> String {
    record::read_addon_string(&Path::new(ROOT).join(path))
        .unwrap_or_else(|e| panic!("{path}: {e}"))
        .replace('\r', "")
}
pub fn addon(name: &str) -> String {
    read(&format!("addon/WowCompanion{name}.lua"))
}
pub fn block<'a>(src: &'a str, tag: &str) -> &'a str {
    src.split_once(&format!("-- {tag} >>>"))
        .unwrap()
        .1
        .split_once('\n')
        .unwrap()
        .1
        .split_once(&format!("-- <<< {tag}"))
        .unwrap()
        .0
}
pub fn function<'a>(src: &'a str, start: &str) -> &'a str {
    let line = src
        .lines()
        .find(|l| l.trim_start().starts_with(start))
        .unwrap_or_else(|| panic!("missing {start}"));
    let tail = &src[src.find(line).unwrap()..];
    let end = format!("\n{}end\n", &line[..line.len() - line.trim_start().len()]);
    &tail[..tail.find(&end).unwrap() + end.len()]
}
pub struct Game(Simulator);
impl From<Simulator> for Game {
    fn from(sim: Simulator) -> Self {
        Self(sim)
    }
}
impl Game {
    pub fn new() -> Self {
        static METHODS: OnceLock<Value> = OnceLock::new();
        let methods = METHODS.get_or_init(|| {
            let mut methods = json!({});
            for line in include_str!("../../../../docs/api-1.60.1-signatures.txt").lines() {
                if let Some((_, method)) = line.split_once('(').and_then(|(n, _)| n.split_once(':'))
                {
                    methods[method] = json!(true)
                }
            }
            methods
        });
        let mut g = Self(load_headless(Default::default()).unwrap());
        g.run(include_str!("../addons/load_all/client.lua"));
        g.0.call_chunk_json(include_str!("../market/base.lua"), "@base", methods)
            .unwrap();
        g.kept();
        g
    }
    pub fn kept(&mut self) {
        let startup = addon("/Startup");
        self.run(&format!(
            "local function kept(WC)\n{}\nend
 local mt=getmetatable(_G) or {{}}
 mt.__newindex=function(t,k,v)
 if k=='WC' and type(v)=='table' and not rawget(v,'Kept') then kept(v) end
 rawset(t,k,v) end
 setmetatable(_G,mt)",
            block(&startup, "kept")
        ));
    }
    #[track_caller]
    pub fn run(&mut self, s: &str) {
        self.0.exec(s).unwrap()
    }
    pub fn fixture(&mut self, name: &str) {
        self.scenario("market", name)
    }
    pub fn scenario(&mut self, suite: &str, name: &str) {
        self.0
            .exec_file(
                &Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("tests/{suite}/{name}.lua")),
            )
            .unwrap()
    }
    pub fn files(&mut self, dir: &str, files: &str) {
        let private = if dir == "_Market" {
            "Market or {}"
        } else {
            "{}"
        };
        for name in files.split_whitespace() {
            let path = format!("{dir}/{name}");
            self.0
                .exec_named(
                    &format!(
                        "(function(...)\n{}\nend)('WowCompanion{dir}',{private})",
                        addon(&path)
                    ),
                    &format!("@{name}.lua"),
                )
                .unwrap()
        }
    }
    pub fn eval(&mut self, s: &str) -> Value {
        self.call(s, &Value::Null)
    }
    pub fn call(&mut self, s: &str, v: &Value) -> Value {
        self.0.eval_json(s, "=observation", v).unwrap()
    }
    pub fn engine(&mut self, names: &str) {
        let src = addon("/Engine");
        for name in names.split_whitespace() {
            self.run(function(&src, &format!("function WC.{name}(")))
        }
    }
    pub fn presses(&mut self) {
        self.fixture("debugstack");
        self.run(&format!(
            "WC = WC or {{}}\n{}",
            block(&addon("/Engine"), "gate")
        ));
        self.run("if not WC.InCombat then function WC.InCombat() return InCombatLockdown and InCombatLockdown() == true or false end end");
        self.engine("CombatOff")
    }
    pub fn offers(&mut self) {
        self.run(&format!(
            "local E = WC.Errands\n{}",
            block(&addon("_Errands/Errands"), "offers")
        ))
    }
    pub fn ui() -> Self {
        let mut g = Self::new();
        g.run(include_str!("../../../../tools/luagame_ui.lua"));
        g.run("UIParent._pw,UIParent._ph=1280,800");
        g
    }
}
