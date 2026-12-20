use super::*;
#[path = "../client/mod.rs"]
mod client;
mod book;
mod canvas;
mod chat;
mod stability;
mod standalone;
#[path = "../shared/taint.rs"]
mod taint;
mod stream;
mod thirdparty;
#[path = "../shared/platform.rs"]
mod platform;
mod visuals;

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

thread_local! {
    static DEFAULT_PACK: std::cell::OnceCell<pack::Pack> = const { std::cell::OnceCell::new() };
}

pub(crate) fn with_default_pack<T>(f: impl FnOnce(&pack::Pack) -> T) -> T {
    DEFAULT_PACK.with(|cell| f(cell.get_or_init(|| pack::Pack::load(&root(), &[]).unwrap())))
}

/// Cap concurrent heavy simulator VMs inside the `--bin wowsim` test process, scaling with
/// `RUST_TEST_THREADS` (set by `wc-tickets`) up to 8 (~1.6 GiB peak, well under wc-dev's 4 GiB cap).
pub(crate) fn vm_budget() -> usize {
    static BUDGET: std::sync::LazyLock<usize> = std::sync::LazyLock::new(|| {
        std::env::var("RUST_TEST_THREADS")
            .ok()
            .and_then(|s| s.parse::<usize>().ok())
            .filter(|&n| n > 0)
            .unwrap_or_else(|| {
                std::thread::available_parallelism()
                    .map(usize::from)
                    .unwrap_or(4)
            })
            .clamp(1, 8)
    });
    *BUDGET
}

fn vm_permit() -> VmPermit {
    let limit = vm_budget();
    if VM_HELD.with(|held| held.get()) {
        return VmPermit(false);
    }
    let (lock, cvar) = &*VM_LIMIT;
    let mut active = lock.lock().unwrap_or_else(|e| e.into_inner());
    while *active >= limit {
        active = cvar.wait(active).unwrap_or_else(|e| e.into_inner());
    }
    *active += 1;
    drop(active);
    VM_HELD.with(|held| held.set(true));
    VmPermit(true)
}

pub(crate) fn session<T>(root_dir: &Path, extra: &[PathBuf], f: impl FnOnce(&mut Session) -> T) -> T {
    let _permit = vm_permit();
    if extra.is_empty() && root_dir == root() {
        with_default_pack(|pack| prepared(pack, f))
    } else {
        prepared(&pack::Pack::load(root_dir, extra).unwrap(), f)
    }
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
    fn page_ready(&mut self) {
        self.wait_until(
            1. / 60.,
            600,
            "local u=WowCompanionCompendium.BookUI return u.page:IsVisible() and u.model ~= nil and not (u.waiting or u.model.waiting or HarvestChecklist.BookStore.pending('Compendium paint'))",
        )
        .unwrap();
    }
    fn frames(&mut self, n: u64) {
        self.tick(1. / 60., n).unwrap()
    }
    fn audit_client(&mut self) {
        taint::clean(self.sim).unwrap();
        self.clean()
    }
    pub(crate) fn clean(&mut self) {
        self.lua("assert(not SIM_REFUSED[1], SIM_REFUSED[1])");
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
