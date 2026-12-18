use super::*;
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

struct Temp(PathBuf);
impl Temp {
    fn new(name: &str) -> Self {
        static NEXT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("target").join(format!(
            "wowsim {name} {} {}",
            std::process::id(),
            NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
        ));
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::create_dir(&path).unwrap();
        Self(path)
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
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
