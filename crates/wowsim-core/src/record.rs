//! Each worker accumulates evidence locally. Only completed work crosses a thread boundary.
pub mod evidence;
use evidence::{Binary, DIRECTORY, Digest, Evidence, Input, REFUSALS, Refusal, Test};
use std::{
    cell::RefCell,
    env, fs,
    io::{self, Write},
    path::{Path, PathBuf},
    sync::{Arc, LazyLock, Mutex},
};
use wc_tickets::parallel;

#[derive(Default)]
struct Local {
    inputs: Evidence,
    child_cpu: u64,
    fixtures: std::collections::HashMap<*const Evidence, Arc<Evidence>>,
}

impl Local {
    fn collect(mut self) -> Evidence {
        for fixture in self.fixtures.values() {
            merge(&mut self.inputs, fixture);
        }
        self.inputs
    }
}

thread_local! {
    static CURRENT: RefCell<Option<Local>> = const { RefCell::new(None) };
    static NAME: RefCell<String> = const { RefCell::new(String::new()) };
    /// Why there is no pack, once something here has asked for it in vain.
    static REFUSED: RefCell<Option<String>> = const { RefCell::new(None) };
}

pub(crate) fn active() -> bool {
    CURRENT.with_borrow(Option::is_some)
}

fn merge(to: &mut Evidence, from: &Evidence) {
    to.files.extend(from.files.iter().cloned());
    to.functions.extend(from.functions.iter().cloned());
}

pub(crate) fn inherit(inputs: &Evidence) {
    CURRENT.with_borrow_mut(|slot| {
        if let Some(current) = slot {
            merge(&mut current.inputs, inputs);
        }
    });
}

pub(crate) fn snapshot() -> Evidence {
    CURRENT.with_borrow(|slot| {
        let Some(local) = slot else { return Evidence::default() };
        let mut all = local.inputs.clone();
        for fixture in local.fixtures.values() {
            merge(&mut all, fixture);
        }
        all
    })
}

#[cfg(windows)]
fn cpu_ns() -> u64 {
    use windows_sys::Win32::{Foundation::FILETIME, System::Threading::{GetCurrentThread, GetThreadTimes}};
    let [mut start, mut end, mut kernel, mut user] = [FILETIME::default(); 4];
    let ns = |t: FILETIME| ((u64::from(t.dwHighDateTime) << 32) + u64::from(t.dwLowDateTime)) * 100;
    unsafe {
        assert_ne!(GetThreadTimes(GetCurrentThread(), &mut start, &mut end, &mut kernel, &mut user), 0);
    }
    ns(kernel) + ns(user)
}

#[derive(Default)]
struct Work {
    inputs: Evidence,
    cpu_ns: u64,
}

struct Worker {
    start: u64,
    work: Arc<Mutex<Work>>,
}

impl Worker {
    fn start(work: Arc<Mutex<Work>>) -> Self {
        assert!(CURRENT.replace(Some(Local::default())).is_none());
        Self { start: cpu_ns(), work }
    }
}

impl Drop for Worker {
    fn drop(&mut self) {
        let local = CURRENT.take().unwrap();
        let elapsed = cpu_ns() - self.start + local.child_cpu;
        let inputs = local.collect();
        let mut work = self.work.lock().unwrap();
        work.cpu_ns += elapsed;
        work.inputs.files.extend(inputs.files);
        work.inputs.functions.extend(inputs.functions);
    }
}

struct Recording {
    dir: PathBuf,
    binary: Binary,
    worker: Option<Worker>,
    work: Arc<Mutex<Work>>,
}

/// A test under its name, on this thread and its parallel workers, recorded if asked for.
struct Named {
    _recording: Option<Recording>,
    _scope: parallel::Scope,
}

fn digest(bytes: &[u8]) -> Digest {
    *blake3::hash(bytes).as_bytes()
}

impl Drop for Recording {
    fn drop(&mut self) {
        self.worker.take();
        let name = NAME.with_borrow(Clone::clone);
        if std::thread::panicking() {
            return;
        }
        let work = std::mem::take(&mut *self.work.lock().unwrap());
        let test = Test {
            name,
            binary: self.binary,
            cpu_ns: work.cpu_ns,
            evidence: work.inputs,
        };
        leave(&self.dir, &test);
    }
}

/// Write `row` to a file of its own. Readers take every file in `dir`, whatever its name.
fn leave(dir: &Path, row: &impl serde::Serialize) {
    fs::create_dir_all(dir).unwrap();
    let mut file = tempfile::NamedTempFile::new_in(dir).unwrap();
    file.write_all(&bincode::serialize(row).unwrap()).unwrap();
    file.keep().unwrap();
}

/// Tell the verifier that the running test fails for want of the run's pack.
pub(crate) fn refuse(reason: &str) {
    REFUSED.set(Some(reason.into()));
    let test = NAME.with_borrow(Clone::clone);
    if let Some(dir) = env::var_os(REFUSALS).filter(|_| !test.is_empty()) {
        leave(Path::new(&dir), &Refusal { test, reason: reason.into() });
    }
}

fn start(name: &str, binary: fn(Digest) -> Binary) -> Named {
    static HASH: LazyLock<Digest> = LazyLock::new(|| digest(&fs::read(env::current_exe().unwrap()).unwrap()));
    NAME.set(name.into());
    let recording = env::var_os(DIRECTORY).map(|dir| {
        let work = Arc::new(Mutex::new(Work::default()));
        Recording { dir: dir.into(), binary: binary(*HASH), worker: Some(Worker::start(work.clone())), work }
    });
    let workers = recording.as_ref().map(|r| r.work.clone());
    let parent = name.to_owned();
    let scope = parallel::on_worker(move || {
        NAME.set(parent.clone());
        Box::new(workers.clone().map(Worker::start))
    });
    Named { _recording: recording, _scope: scope }
}

pub fn test(name: &str) -> impl Sized + use<> {
    start(name, Binary::Harness)
}

const PARENT: &str = "WC_SIM_PARENT";

pub fn companion() -> PathBuf {
    let exe = Path::new(env!("CARGO_MANIFEST_DIR")).ancestors().nth(2).unwrap().join(evidence::COMPANION);
    observe(&exe, || Input::Companion);
    exe
}

pub fn simulator(exe: &str) -> std::process::Command {
    let mut cmd = std::process::Command::new(exe);
    NAME.with_borrow(|name| {
        if !name.is_empty() {
            cmd.env(PARENT, name);
        }
    });
    cmd
}

pub fn child() -> Option<impl Sized> {
    Some(start(&env::var(PARENT).ok()?, Binary::Simulator))
}

/// Include the work of a test executable run with its own output directory.
pub fn adopt(child: &Test) {
    CURRENT.with_borrow_mut(|slot| {
        if let Some(local) = slot {
            merge(&mut local.inputs, &child.evidence);
            local.child_cpu += child.cpu_ns;
        }
    });
}

fn capture<T>(build: impl FnOnce() -> T) -> (T, Evidence) {
    let outer = CURRENT.replace(Some(Local::default()));
    let value = build();
    (value, CURRENT.replace(outer).unwrap().collect())
}

/// Retain the dependencies of a lazily built fixture for every consumer, and why it had no pack.
pub struct Cached<T>(T, Option<Arc<Evidence>>, Option<String>);

impl<T> Cached<T> {
    pub fn new(build: impl FnOnce() -> T) -> Self {
        let outer = REFUSED.take();
        let (value, inputs) = if active() {
            let (value, inputs) = capture(build);
            (value, Some(Arc::new(inputs)))
        } else {
            (build(), None)
        };
        Self(value, inputs, REFUSED.replace(outer))
    }

    pub fn into_inner(self) -> T {
        self.get();
        self.0
    }

    pub fn get(&self) -> &T {
        CURRENT.with_borrow_mut(|current| {
            if let (Some(local), Some(inputs)) = (current, &self.1) {
                local.fixtures.entry(Arc::as_ptr(inputs)).or_insert_with(|| inputs.clone());
            }
        });
        if let Some(reason) = &self.2 {
            refuse(reason);
        }
        &self.0
    }
}

pub struct Fixture<T>(std::sync::OnceLock<Cached<T>>, fn() -> T);

impl<T> Fixture<T> {
    pub const fn new(build: fn() -> T) -> Self {
        Self(std::sync::OnceLock::new(), build)
    }
}

impl<T> std::ops::Deref for Fixture<T> {
    type Target = T;
    fn deref(&self) -> &T {
        self.0.get_or_init(|| Cached::new(self.1)).get()
    }
}

#[cfg(feature = "lua")]
#[unsafe(no_mangle)]
unsafe extern "C" fn wowsim_hit(source: *const std::ffi::c_char, slot: u32, data: *const u8, size: usize) {
    let source = unsafe { std::ffi::CStr::from_ptr(source) }.to_string_lossy();
    let hash = digest(unsafe { std::slice::from_raw_parts(data, size) });
    CURRENT.with_borrow_mut(|current| {
        if let Some(local) = current {
            local.inputs.functions.insert((source.into_owned(), slot, hash));
        }
    });
}

fn path_key(path: &Path) -> String {
    static ROOT: LazyLock<PathBuf> = LazyLock::new(|| {
        Path::new(env!("CARGO_MANIFEST_DIR")).ancestors().nth(2).unwrap().to_owned()
    });
    let abs = std::path::absolute(path).unwrap();
    let text = abs.to_string_lossy();
    let path = Path::new(text.trim_start_matches(r"\\?\"));
    path.strip_prefix(&*ROOT).unwrap_or(path).to_string_lossy().replace('\\', "/")
}

fn observe(path: &Path, input: impl FnOnce() -> Input) {
    CURRENT.with_borrow_mut(|current| {
        if let Some(local) = current {
            local.inputs.files.insert((path_key(path), input()));
        }
    });
}

fn error(e: &io::Error) -> Input {
    if e.kind() == io::ErrorKind::NotFound { Input::Missing } else { Input::Error(e.to_string()) }
}

fn bytes(path: &Path, kind: impl FnOnce(Digest) -> Input) -> io::Result<Vec<u8>> {
    let result = fs::read(path);
    observe(path, || match &result {
        Ok(b) => kind(digest(b)),
        Err(e) => error(e),
    });
    result
}

pub fn lua(path: &Path, source: &str) -> io::Result<Vec<u8>> {
    bytes(path, |hash| Input::Lua(hash, source.into()))
}

pub fn read(path: impl AsRef<Path>) -> io::Result<Vec<u8>> {
    bytes(path.as_ref(), Input::Data)
}

pub fn read_to_string(path: impl AsRef<Path>) -> io::Result<String> {
    String::from_utf8(read(path)?).map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))
}

pub fn canonicalize(path: impl AsRef<Path>) -> io::Result<PathBuf> {
    probe(path.as_ref());
    fs::canonicalize(path)
}

pub fn symlink_metadata(path: impl AsRef<Path>) -> io::Result<fs::Metadata> {
    probe(path.as_ref());
    fs::symlink_metadata(path)
}

pub fn hard_link(from: impl AsRef<Path>, to: impl AsRef<Path>) -> io::Result<()> {
    probe(from.as_ref());
    fs::hard_link(from, to)
}

pub fn copy(from: impl AsRef<Path>, to: impl AsRef<Path>) -> io::Result<u64> {
    probe(from.as_ref());
    fs::copy(from, to)
}

pub fn is_file(path: impl AsRef<Path>) -> bool {
    metadata(path).is_ok_and(|m| m.is_file())
}

pub fn is_dir(path: impl AsRef<Path>) -> bool {
    metadata(path).is_ok_and(|m| m.is_dir())
}

pub fn exists(path: impl AsRef<Path>) -> bool {
    try_exists(path).unwrap_or(false)
}

pub fn try_exists(path: impl AsRef<Path>) -> io::Result<bool> {
    probe(path.as_ref());
    path.as_ref().try_exists()
}

pub fn probe(path: &Path) {
    observe(path, || match fs::read(path) {
        Ok(b) => Input::Probe(digest(&b)),
        Err(_) if path.is_dir() => Input::Folder,
        Err(e) => error(&e),
    });
}

pub fn metadata(path: impl AsRef<Path>) -> io::Result<fs::Metadata> {
    probe(path.as_ref());
    fs::metadata(path)
}

pub fn read_dir(path: impl AsRef<Path>) -> io::Result<impl Iterator<Item = io::Result<fs::DirEntry>>> {
    let path = path.as_ref();
    let result = fs::read_dir(path);
    let entries = match result {
        Ok(entries) => entries,
        Err(e) => {
            observe(path, || error(&e));
            return Err(e);
        }
    };
    let entries = entries.collect::<Vec<_>>();
    observe(path, || {
        let mut names = Vec::new();
        for entry in &entries {
            match entry {
                Ok(entry) => names.push(entry.file_name()),
                Err(e) => return error(e),
            }
        }
        Input::Directory(evidence::listing(names))
    });
    Ok(entries.into_iter())
}

#[cfg(all(test, feature = "lua"))]
mod tests {
    use super::*;

    #[test]
    fn records_of_one_test_from_one_process_all_survive() {
        let dir = tempfile::tempdir().unwrap();
        for cpu_ns in [1, 2] {
            let binary = Binary::Simulator([0; 32]);
            leave(dir.path(), &Test { name: "agent::load".into(), binary, cpu_ns, evidence: Evidence::default() });
        }
        let mut left: Vec<_> = read_dir(dir.path()).unwrap().map(|file| {
            let test: Test = bincode::deserialize(&read(file.unwrap().path()).unwrap()).unwrap();
            (test.name, test.cpu_ns)
        }).collect();
        left.sort();
        assert_eq!(left, [("agent::load".into(), 1), ("agent::load".into(), 2)]);
    }

    #[test]
    fn a_value_built_without_the_pack_refuses_each_consumer() {
        let built = Cached::new(|| Cached::new(|| refuse("old game data")).get().to_owned());
        assert_eq!(REFUSED.take(), None, "building asks for nobody");
        for _ in 0..2 {
            built.get();
            assert_eq!(REFUSED.take().as_deref(), Some("old game data"));
        }
        Cached::new(|| ()).get();
        assert_eq!(REFUSED.take(), None);
    }

    #[test]
    fn restored_workers_inherit_boot_without_sibling_calls() {
        let path = env::temp_dir().join(format!("sim-{}.lua", std::process::id()));
        let missing = path.with_extension("absent");
        fs::write(&path, "function f() return 1 end function g() return 2 end").unwrap();
        let ((mut sim, boot), inputs) = capture(|| {
            let mut sim = crate::offline::simulator().unwrap();
            sim.exec_file_named(&path, "@test").unwrap();
            assert!(!exists(&missing));
            let boot = sim.snapshot();
            (sim, boot)
        });
        inherit(&inputs);
        fs::remove_file(&path).unwrap();
        let run = |sim: &mut crate::vm::Simulator, source| {
            capture(|| {
                sim.restore(&boot);
                sim.exec(source).unwrap();
            }).1
        };
        let a = run(&mut sim, "assert(coroutine.wrap(f)() == 1)");
        let b = run(&mut sim, "return g()");
        for (evidence, expected) in [(a, vec![0, 1]), (b, vec![0, 2])] {
            inherit(&evidence);
            let mut hits: Vec<_> = evidence.functions.iter()
                .filter(|(s, ..)| s == "@test").map(|(_, i, _)| *i).collect();
            hits.sort();
            assert_eq!(hits, expected);
            assert!(evidence.files.contains(&(path_key(&missing), Input::Missing)));
            assert!(evidence.files.iter().any(|(p, v)| p == &path_key(&path) && matches!(v, Input::Lua(..))));
        }
    }
}
