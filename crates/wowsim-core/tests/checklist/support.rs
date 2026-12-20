use serde_json::Value;
use std::path::Path;
use wowsim_core::{pack::load_headless, record, vm::Simulator};
pub(super) const ROOT: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../");
pub(super) fn read(file: &str) -> String {
    record::read_to_string(&Path::new(ROOT).join(file))
        .unwrap_or_else(|e| panic!("{file}: {e}"))
        .replace('\r', "")
}
pub(super) fn addon(file: &str) -> String {
    read(&format!("addon/{file}"))
}
pub(super) fn block<'a>(source: &'a str, tag: &str) -> &'a str {
    source
        .split_once(&format!("-- {tag} >>>"))
        .unwrap()
        .1
        .split_once('\n')
        .unwrap()
        .1
        .split_once(&format!("-- <<< {tag}"))
        .unwrap()
        .0
}
pub(super) struct Game(pub(super) Simulator);
impl Game {
    pub(super) fn new() -> Self {
        let mut g = Game(load_headless(Default::default()).unwrap());
        let startup = addon("WowCompanion/Startup.lua");
        g.exec(&format!(
            "local function kept(WC)\n{}\nend
        setmetatable(_G,{{__newindex=function(t,k,v)
            if k=='WC' and type(v)=='table' and not rawget(v,'Kept') then kept(v) end
            rawset(t,k,v)
        end}})",
            block(&startup, "kept")
        ));
        g
    }
    #[track_caller]
    pub(super) fn exec(&mut self, code: &str) {
        self.0.exec(code).unwrap()
    }
    #[track_caller]
    pub(super) fn eval(&mut self, code: &str) -> Value {
        self.0.eval_json(code, "=check", &Value::Null).unwrap()
    }
    pub(super) fn set(&mut self, key: &str, v: &Value) {
        self.0
            .call_chunk_json(&format!("{key}=..."), "@fixture", v)
            .unwrap()
    }
    pub(super) fn fixture(&mut self, file: &str) {
        let path = format!("crates/wowsim-core/tests/checklist/{file}.lua");
        self.0
            .exec_file_named(&Path::new(ROOT).join(path), &format!("={file}"))
            .unwrap()
    }
    pub(super) fn files(&mut self, dir: &str, names: &str) {
        for name in names.split_whitespace() {
            let file = format!("{dir}/{name}.lua");
            self.0
                .exec_file_named(&Path::new(ROOT).join("addon").join(&file), &format!("@{name}.lua"))
                .unwrap()
        }
    }
    pub(super) fn model() -> Self {
        let mut g = Self::new();
        g.exec("Harvest={}");
        g.files("Harvest", "Model");
        g
    }
    pub(super) fn stage() -> Self {
        let mut g = Self::model();
        g.fixture("stage");
        g
    }
    pub(super) fn load_checklist(&mut self) {
        self.files("WowCompanion", "Background");
        self.files(
            "Harvest_Checklist",
            "Game Grid Sources Records Checkpoint Checklist",
        );
        self.fixture("rules");
    }
}
