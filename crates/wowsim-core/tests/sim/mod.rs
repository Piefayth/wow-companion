use super::*;
mod book;
mod canvas;
mod chat;
mod latency;
mod stability;
mod stream;
mod thirdparty;
mod visuals;

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon")
}

fn session<T>(root: &Path, extra: &[PathBuf], f: impl FnOnce(&mut Session) -> T) -> T {
    prepared(&pack::Pack::load(root, extra).unwrap(), f)
}
fn prepared<T>(pack: &pack::Pack, f: impl FnOnce(&mut Session) -> T) -> T {
    with_session(pack, |s| Ok(f(s))).unwrap()
}

impl Session<'_> {
    fn do_op(&mut self, q: V) -> V {
        self.run(&q).unwrap_or_else(|e| panic!("{q}: {e}"))
    }
    fn lua(&mut self, code: &str) -> V {
        self.sim
            .eval_json(code, "@session", &V::Null)
            .unwrap_or_else(|e| panic!("{e}"))
    }
    fn frames(&mut self, n: u64) {
        self.tick(1. / 60., n).unwrap()
    }
    fn clean(&mut self) {
        self.lua("local d=Diagnostics() assert(not d.errors[1],d.errors[1]) assert(not d.problems[1],d.problems[1])");
    }
}

impl Temp {
    fn new(name: &str) -> Self {
        let target = Path::new(env!("CARGO_MANIFEST_DIR")).join("target");
        fs::create_dir_all(&target).unwrap();
        Self::create(&target, name).unwrap()
    }
}

fn mirror(from: &Path, to: &Path, file: fn(&Path, &Path)) {
    fs::create_dir(to).unwrap();
    for entry in fs::read_dir(from).unwrap() {
        let e = entry.unwrap();
        let path = to.join(e.file_name());
        if e.file_type().unwrap().is_dir() {
            mirror(&e.path(), &path, file);
        } else {
            file(&e.path(), &path);
        }
    }
}
