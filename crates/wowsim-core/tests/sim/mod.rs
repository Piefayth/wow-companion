use super::*;
#[path = "../client/mod.rs"]
mod client;
mod book;
mod canvas;
mod chat;
mod stability;
mod stream;
mod thirdparty;
mod visuals;

// Forever 1.60.1.71346 CASC build, shared by the UI indexes and Blizzard strings.
const UI_BUILD_KEY: &str = "c92e92629e8cc3b3e5c28db0b6429cc4";

pub(crate) fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon")
}

struct VmPermit(bool);

impl Drop for VmPermit {
    fn drop(&mut self) {
        if self.0 {
            VM_HELD.with(|held| held.set(false));
            let (lock, cvar) = &*VM_LIMIT;
            let mut active = lock.lock().unwrap_or_else(|e| e.into_inner());
            *active -= 1;
            cvar.notify_one();
        }
    }
}

static VM_LIMIT: std::sync::LazyLock<(std::sync::Mutex<usize>, std::sync::Condvar)> =
    std::sync::LazyLock::new(|| (std::sync::Mutex::new(0), std::sync::Condvar::new()));

thread_local! {
    static VM_HELD: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Cap concurrent heavy simulator VMs inside the `--bin wowsim` test process so 24-thread
/// test execution stays safely below wc-dev's 4 GiB per-process memory cap.
fn vm_permit() -> VmPermit {
    const MAX_CONCURRENT_VMS: usize = 4;
    if VM_HELD.with(|held| held.get()) {
        return VmPermit(false);
    }
    let (lock, cvar) = &*VM_LIMIT;
    let mut active = lock.lock().unwrap_or_else(|e| e.into_inner());
    while *active >= MAX_CONCURRENT_VMS {
        active = cvar.wait(active).unwrap_or_else(|e| e.into_inner());
    }
    *active += 1;
    drop(active);
    VM_HELD.with(|held| held.set(true));
    VmPermit(true)
}

pub(crate) fn session<T>(root: &Path, extra: &[PathBuf], f: impl FnOnce(&mut Session) -> T) -> T {
    let _permit = vm_permit();
    prepared(&pack::Pack::load(root, extra).unwrap(), f)
}
pub(crate) fn prepared<T>(pack: &pack::Pack, f: impl FnOnce(&mut Session) -> T) -> T {
    let _permit = vm_permit();
    with_session(pack, |s| Ok(f(s))).unwrap()
}

impl Session<'_> {
    pub(crate) fn do_op(&mut self, q: V) -> V {
        self.run(&q).unwrap_or_else(|e| panic!("{q}: {e}"))
    }
    pub(crate) fn lua(&mut self, code: &str) -> V {
        self.sim
            .eval_json(code, "@session", &V::Null)
            .unwrap_or_else(|e| panic!("{code}: {e}"))
    }
    fn frames(&mut self, n: u64) {
        self.tick(1. / 60., n).unwrap()
    }
    pub(crate) fn clean(&mut self) {
        self.lua("local d=Diagnostics() assert(not d.errors[1],d.errors[1]) assert(not d.problems[1],d.problems[1])");
    }
}

impl Temp {
    pub(crate) fn new(name: &str) -> Self {
        let target = Path::new(env!("CARGO_MANIFEST_DIR")).join("target");
        fs::create_dir_all(&target).unwrap();
        Self::create(&target, name).unwrap()
    }
}

pub(crate) fn mirror(from: &Path, to: &Path, file: fn(&Path, &Path)) {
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
