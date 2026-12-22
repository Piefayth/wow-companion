//! One install lock spans either closed-game maintenance or the writer's entire lifetime.
//! Only a complete, older-than-the-client Ready journal grants a new owner any paths.

use super::{
    ttf::{BLANK, FONT},
    wire,
};
use crate::{
    bells::{self, STREAM_BELLS},
    context::{self, Account, LINK},
    game,
    inbox::Join,
    session::Session,
};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashSet,
    fs::{self, File},
    io,
    path::{Path, PathBuf},
    thread,
    time::{Duration, Instant},
};
use wow_companion_settings::{
    changes::{OWNER, STREAM_STAGE},
    replace_file,
};

use wire::CAPACITY;
const GROUP: u16 = 512;

fn require(ok: bool, why: &'static str) -> io::Result<()> {
    if ok {
        Ok(())
    } else {
        Err(io::Error::other(why))
    }
}

#[derive(Serialize, Deserialize, PartialEq, Debug)]
#[serde(deny_unknown_fields)]
struct Install {
    path: PathBuf,
    volume: u32,
    id: u64,
}

#[cfg(windows)]
mod ntfs {
    use super::*;
    use std::os::windows::{
        fs::{MetadataExt, OpenOptionsExt},
        io::AsRawHandle,
    };
    use windows::Win32::{
        Foundation::HANDLE,
        Storage::FileSystem::{
            BY_HANDLE_FILE_INFORMATION, FILE_FLAG_BACKUP_SEMANTICS, FILE_FLAG_OPEN_REPARSE_POINT,
            FILE_SHARE_READ, FILE_SHARE_WRITE, GetFileInformationByHandle, GetVolumeInformationByHandleW,
        },
    };

    const OPEN_FLAGS: u32 = FILE_FLAG_BACKUP_SEMANTICS.0 | FILE_FLAG_OPEN_REPARSE_POINT.0;

    pub fn plain(path: &Path) -> io::Result<()> {
        require(
            fs::symlink_metadata(path)?.file_attributes() & 0x400 == 0,
            "stream path is a reparse point",
        )
    }

    pub fn pin(path: &Path) -> io::Result<File> {
        File::options()
            .read(true)
            .custom_flags(OPEN_FLAGS)
            .share_mode(FILE_SHARE_READ.0 | FILE_SHARE_WRITE.0)
            .open(path)
    }

    pub fn info(path: &Path, root: bool) -> io::Result<(u32, u64, u32)> {
        let file = File::options().read(true).custom_flags(OPEN_FLAGS).open(path)?;
        let h = HANDLE(file.as_raw_handle());
        let mut x = BY_HANDLE_FILE_INFORMATION::default();
        // SAFETY: file owns h through both calls, buffers are sized by the bindings.
        unsafe {
            GetFileInformationByHandle(h, &mut x).map_err(io::Error::other)?;
            if root {
                let mut name = [0u16; 32];
                GetVolumeInformationByHandleW(h, None, None, None, None, Some(&mut name))
                    .map_err(io::Error::other)?;
                require(
                    name.split(|c| *c == 0)
                        .next()
                        .unwrap()
                        .iter()
                        .copied()
                        .eq("NTFS".encode_utf16()),
                    "stream bank requires NTFS",
                )?;
            }
        }
        require(x.dwFileAttributes & 0x400 == 0, "stream path redirected")?;
        Ok((
            x.dwVolumeSerialNumber,
            (u64::from(x.nFileIndexHigh) << 32) | u64::from(x.nFileIndexLow),
            x.nNumberOfLinks,
        ))
    }

    pub fn lock(path: &Path) -> io::Result<File> {
        File::options()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .share_mode(0)
            .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT.0)
            .open(path)
    }
    pub fn stamp(path: &Path) -> io::Result<u64> {
        Ok(fs::metadata(path)?.last_write_time())
    }
}

#[cfg(not(windows))]
mod ntfs {
    use super::*;
    fn unsupported<T>() -> io::Result<T> {
        Err(io::ErrorKind::Unsupported.into())
    }
    pub fn plain(_: &Path) -> io::Result<()> {
        unsupported()
    }
    pub fn pin(_: &Path) -> io::Result<File> {
        unsupported()
    }
    pub fn info(_: &Path, _: bool) -> io::Result<(u32, u64, u32)> {
        unsupported()
    }
    pub fn lock(_: &Path) -> io::Result<File> {
        unsupported()
    }
    pub fn stamp(_: &Path) -> io::Result<u64> {
        unsupported()
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(deny_unknown_fields)]
struct Owner {
    pid: u32,
    created: String,
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Clone, Copy)]
#[serde(rename_all = "lowercase")]
enum Mode {
    Building,
    Ready,
    Active,
    Disabled,
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Clone, Copy)]
#[serde(deny_unknown_fields)]
struct Pending {
    seq: u16,
    first: u16,
    count: u16,
}

#[derive(Serialize, Deserialize, Debug, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct State {
    v: u8,
    install: Install,
    // Which install provisioned the files. A UI reload changes the reader,
    // not the process that owns these paths or the cursor it has spent.
    build: String,
    pub generation: u32,
    capacity: u16,
    owner: Option<Owner>,
    account: Option<Account>,
    mode: Mode,
    pub next_slot: u16,
    pub next_seq: u16,
    pending: Option<Pending>,
    #[serde(skip_serializing_if = "Option::is_none")]
    crc32: Option<String>,
}

impl State {
    fn crc(&self) -> io::Result<String> {
        Ok(format!(
            "{:08x}",
            crc32fast::hash(&serde_json::to_vec(self)?)
        ))
    }

    fn save(&mut self, path: &Path) -> io::Result<()> {
        self.crc32 = Some(self.crc()?);
        let bytes = serde_json::to_vec(self);
        self.crc32 = None;
        replace_file(path, bytes?)
    }

    fn read(path: &Path) -> io::Result<Self> {
        ntfs::plain(path)?;
        require(
            fs::metadata(path)?.len() <= 65536,
            "oversize stream journal",
        )?;
        let bytes = fs::read(path)?;
        let mut s: Self = serde_json::from_slice(&bytes)?;
        require(
            serde_json::to_vec(&s)? == bytes,
            "noncanonical stream journal",
        )?;
        let crc = s.crc32.take();
        require(
            crc == Some(s.crc()?)
                && s.v == crate::wire::VERSION
                && s.generation != 0
                && s.capacity == CAPACITY
                && !s.build.is_empty(),
            "invalid stream journal",
        )?;
        let cursor = |slot: u16, seq: u16| {
            seq > 0 && seq <= slot && slot <= CAPACITY + 1 && slot - 1 <= 6 * (seq - 1)
        };
        require(cursor(s.next_slot, s.next_seq), "invalid stream cursor")?;
        if let Some(p) = s.pending {
            require(
                cursor(p.first, p.seq)
                    && (1..=6).contains(&p.count)
                    && p.first + p.count == s.next_slot
                    && p.seq + 1 == s.next_seq,
                "invalid pending batch",
            )?;
        }
        let bound = s.account.is_some()
            && s.owner.as_ref().is_some_and(|o| {
                o.pid > 0
                    && o.created
                        .parse::<u64>()
                        .is_ok_and(|n| n > 0 && n.to_string() == o.created)
            });
        require(
            match s.mode {
                Mode::Active | Mode::Disabled => bound,
                Mode::Building | Mode::Ready => {
                    s.account.is_none()
                        && s.owner.is_none()
                        && s.next_slot == 1
                        && s.pending.is_none()
                }
            },
            "inconsistent stream owner",
        )?;
        Ok(s)
    }
}

struct Root {
    addons: PathBuf,
    stream: PathBuf,
    signals: PathBuf,
    journal: PathBuf,
    _locks: [File; 2],
}

impl Root {
    fn open(addons: &Path, data: &Path, build: impl FnOnce() -> io::Result<String>) -> io::Result<Self> {
        let link = addons.join(LINK);
        let signals = link.join("Signals");
        for p in link.ancestors().chain([signals.as_path(), data]) {
            if !p.as_os_str().is_empty() {
                ntfs::plain(p)?
            }
        }
        build()?;
        let locks = [
            ntfs::lock(&signals.join("stream.lock"))?,
            ntfs::lock(&data.join("stream.lock"))?,
        ];
        Ok(Self {
            addons: addons.into(),
            stream: link.join("Stream"),
            signals,
            journal: data.join("stream.json"),
            _locks: locks,
        })
    }

    fn install(&self) -> io::Result<Install> {
        let (volume, id, _) = ntfs::info(&self.addons, true)?;
        Ok(Install {
            path: self.addons.canonicalize()?,
            volume,
            id,
        })
    }

    fn verify(&self, state: &State) -> io::Result<()> {
        require(self.install()? == state.install, "wrong stream install")?;
        context::stream_build(&self.addons)?;
        Ok(())
    }

    fn bell(&self, j: u16) -> PathBuf {
        self.signals.join(bells::stream_name(j))
    }

    fn provision(&self, build: impl Fn() -> io::Result<String>, closed: impl Fn() -> io::Result<()>) -> io::Result<()> {
        closed()?;
        let current = build()?;
        if !self.stream.try_exists()? {
            fs::create_dir(&self.stream)?;
        }
        // The first bank is staged elsewhere, leaving its destination parent empty.
        let _stream = ntfs::pin(&self.stream)?;
        ntfs::plain(&self.stream)?;
        let install = self.install()?;
        let mut highest = State::read(&self.journal).map_or(0, |s| s.generation);
        let mut old = Vec::new();
        for entry in fs::read_dir(&self.stream)? {
            let entry = entry?;
            let name = entry.file_name().to_string_lossy().into_owned();
            if name.len() != 8 {
                continue;
            }
            if let Ok(g) = u32::from_str_radix(&name, 16) {
                highest = highest.max(g);
                ntfs::plain(&entry.path())?;
                if entry.path().join(OWNER).is_file() {
                    old.push(entry.path())
                }
            }
        }
        let generation = highest
            .checked_add(1)
            .ok_or_else(|| io::Error::other("generation exhausted"))?;
        let mut state = State {
            v: crate::wire::VERSION,
            install,
            build: current,
            generation,
            capacity: CAPACITY,
            owner: None,
            account: None,
            mode: Mode::Building,
            next_slot: 1,
            next_seq: 1,
            pending: None,
            crc32: None,
        };
        let stage = self.addons.parent().unwrap().join(STREAM_STAGE);
        closed()?;
        state.save(&self.journal)?;
        if stage.try_exists()? {
            ntfs::plain(&stage)?;
            retry_closed(&stage, "clear stage", &closed, || remove_tree(&stage))?;
        }
        fs::create_dir(&stage)?;
        File::create_new(stage.join(OWNER))?;
        replace_file(stage.join("Cal.ttf"), FONT.calibration())?;
        let bank = stage.join("Bank");
        fs::create_dir(&bank)?;
        let mut groups = HashSet::new();
        let starts: Vec<u16> = (1..=CAPACITY).step_by(GROUP.into()).collect();
        let results: Vec<io::Result<(u32, u64, u32, u64)>> = thread::scope(|scope| {
            let handles: Vec<_> = starts
                .chunks(2)
                .map(|chunk| {
                    let bank = &bank;
                    scope.spawn(move || {
                        let mut out = Vec::with_capacity(chunk.len());
                        for &first in chunk {
                            let res = (|| {
                                let base = slot(bank, first);
                                replace_file(&base, BLANK)?;
                                for i in first + 1..first + GROUP {
                                    fs::hard_link(&base, slot(bank, i))?;
                                }
                                let (volume, id, links) = ntfs::info(&base, false)?;
                                let len = fs::metadata(&base)?.len();
                                Ok((volume, id, links, len))
                            })();
                            out.push(res);
                        }
                        out
                    })
                })
                .collect();
            handles
                .into_iter()
                .flat_map(|h| h.join().unwrap())
                .collect()
        });
        for res in results {
            let (volume, id, links, len) = res?;
            require(
                volume == state.install.volume
                    && groups.insert(id)
                    && links == u32::from(GROUP)
                    && len == BLANK.len() as u64,
                "bad stream hard-link group",
            )?;
        }
        for j in 1..=STREAM_BELLS {
            closed()?;
            let path = self.bell(j);
            ntfs::plain(&self.signals)?;
            if path.try_exists()? {
                single(&path)?;
            }
            bells::empty(&path)?;
            idle(&path)?;
        }
        let dest = self.stream.join(format!("{generation:08x}"));
        retry_closed(&stage, "promote bank", &closed, || fs::rename(&stage, &dest))?;
        closed()?;
        for path in old {
            retry_closed(&path, "retire bank", &closed, || fs::rename(&path, &stage))?;
            retry_closed(&stage, "remove retired bank", &closed, || remove_tree(&stage))?;
        }
        require(
            build()? == state.build && self.install()? == state.install,
            "install changed while provisioning",
        )?;
        closed()?;
        state.mode = Mode::Ready;
        state.save(&self.journal)
    }
}

pub fn maintain(addons: &Path, build: impl Fn() -> io::Result<String>) -> io::Result<()> {
    let closed = || {
        require(
            game::client(addons)?.is_none(),
            "game started during stream maintenance",
        )
    };
    if closed().is_err() {
        return Ok(());
    }
    Root::open(addons, &wow_companion_settings::made_dir()?, &build)?.provision(build, closed)
}

fn retry_closed(
    path: &Path,
    what: &str,
    closed: &impl Fn() -> io::Result<()>,
    mut attempt: impl FnMut() -> io::Result<()>,
) -> io::Result<()> {
    let start = Instant::now();
    let limit = Duration::from_secs(5);
    let mut tries = 0u32;
    loop {
        closed()?;
        tries += 1;
        match attempt() {
            Ok(()) => {
                if tries > 1 {
                    println!("  {} was held; {what} after {tries} tries ({:?})", path.display(), start.elapsed());
                }
                return Ok(());
            }
            Err(err)
                if start.elapsed() < limit
                    && (err.kind() == io::ErrorKind::PermissionDenied
                        || matches!(err.raw_os_error(), Some(5 | 32))) =>
            {
                thread::sleep(Duration::from_millis(25));
            }
            Err(err) => return Err(err),
        }
    }
}

fn remove_tree(dir: &Path) -> io::Result<()> {
    // A stop before marking or after unmarking leaves only an empty folder.
    let marker = dir.join(OWNER);
    if !marker.try_exists()? { return fs::remove_dir(dir); }
    require(marker.is_file(), "foreign stream staging path")?;
    let bank = dir.join("Bank");
    if bank.is_dir() {
        let files: Vec<PathBuf> = fs::read_dir(&bank)?
            .map(|e| e.map(|e| e.path()))
            .collect::<io::Result<_>>()?;
        if !files.is_empty() {
            let chunk = files.len().div_ceil(8);
            thread::scope(|scope| -> io::Result<()> {
                let handles: Vec<_> = files
                    .chunks(chunk)
                    .map(|batch| {
                        scope.spawn(move || -> io::Result<()> {
                            for p in batch {
                                match fs::remove_file(p) {
                                    Ok(()) => {}
                                    Err(e) if e.kind() == io::ErrorKind::NotFound => {}
                                    Err(e) => return Err(e),
                                }
                            }
                            Ok(())
                        })
                    })
                    .collect();
                for h in handles {
                    h.join().unwrap()?;
                }
                Ok(())
            })?;
        }
        fs::remove_dir(bank)?;
    }
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        if entry.file_name() != OWNER { fs::remove_file(entry.path())?; }
    }
    fs::remove_file(marker)?;
    fs::remove_dir(dir)
}

fn slot(bank: &Path, n: u16) -> PathBuf {
    bank.join(format!("{n:05}.ttf"))
}

fn single(path: &Path) -> io::Result<()> {
    require(ntfs::info(path, false)?.2 == 1, "stream file is shared")
}

pub fn idle(path: &Path) -> io::Result<()> {
    single(path)?;
    require(fs::metadata(path)?.len() == 0, "stream bell is busy")
}

pub struct Bank {
    root: Root,
    dir: PathBuf,
    pub state: State,
    font: Vec<u8>,
}

impl Bank {
    pub fn open(addons: &Path) -> io::Result<Self> {
        let data = wow_companion_settings::made_dir()?;
        for p in [
            data.join("stream.lock"),
            addons.join(LINK).join("Signals/stream.lock"),
        ] {
            ntfs::plain(&p)?;
        }
        let root = Root::open(addons, &data, || context::stream_build(addons))?;
        let (account, pid, created) = Session::now(addons)?.owner(addons)?;
        require(game::supported(addons)?, "unsupported client build")?;
        Self::bind(root, account, pid, created)
    }

    fn bind(root: Root, account: Account, pid: u32, created: u64) -> io::Result<Self> {
        let mut state = State::read(&root.journal)?;
        require(pid != 0 && created != 0, "missing game identity")?;
        root.verify(&state)?;
        let owner = Owner {
            pid,
            created: created.to_string(),
        };
        match state.mode {
            Mode::Ready => {
                require(
                    ntfs::stamp(&root.journal)? < created,
                    "game started before bank was ready",
                )?;
                state.owner = Some(owner);
                state.account = Some(account);
                state.mode = Mode::Active;
            }
            Mode::Active => require(
                state.owner.as_ref() == Some(&owner) && state.account.as_ref() == Some(&account),
                "wrong stream owner",
            )?,
            _ => return Err(io::Error::other("stream bank unavailable")),
        }
        let generation = root.stream.join(format!("{:08x}", state.generation));
        let dir = generation.join("Bank");
        for p in [&root.stream, &generation, &dir] {
            ntfs::plain(p)?
        }
        let cal = generation.join("Cal.ttf");
        single(&cal)?;
        require(
            generation.join(OWNER).is_file() && fs::read(cal)? == FONT.calibration(),
            "stream calibration changed",
        )?;
        let mut bank = Self {
            root,
            dir,
            state,
            font: vec![0; BLANK.len()],
        };
        if let Some(p) = bank.state.pending {
            let end = p.first + p.count - 1;
            for i in p.first..=end {
                let path = slot(&bank.dir, i);
                let valid = single(&path)
                    .and_then(|()| fs::read(path))
                    .and_then(|f| FONT.extract(&f))
                    .is_ok_and(|bytes| wire::valid(&bytes, bank.state.generation, p.seq, i, end));
                if !valid {
                    bank.disable()?;
                    return Err(io::Error::other("incomplete stream transaction"));
                }
            }
        }
        bank.finish()?;
        Ok(bank)
    }

    pub fn check(&self) -> io::Result<()> {
        let s = &self.state;
        self.root.verify(s)?;
        require(
            self.join().live() && State::read(&self.root.journal)? == *s,
            "stream ownership changed",
        )
    }

    pub fn join(&self) -> Join {
        let s = &self.state;
        let owner = s.owner.as_ref().unwrap();
        Join {
            addons: self.root.addons.clone(),
            account: s.account.clone().unwrap(),
            pid: owner.pid,
            created: owner.created.parse().unwrap(),
            generation: s.generation,
            capacity: s.capacity,
            next_slot: s.next_slot,
            next_seq: s.next_seq,
            on_write: super::joined,
        }
    }

    pub fn bell(&self, j: u16) -> io::Result<PathBuf> {
        ntfs::plain(&self.root.signals)?;
        let path = self.root.bell(j);
        bells::patiently(&path, "inspect stream bell", || single(&path))?;
        Ok(path)
    }

    pub fn reserve(&mut self, count: u16) -> io::Result<()> {
        let s = &mut self.state;
        require(
            s.pending.is_none() && (1..=6).contains(&count) && s.next_slot + count <= CAPACITY + 1,
            "stream bank exhausted",
        )?;
        s.pending = Some(Pending {
            first: s.next_slot,
            count,
            seq: s.next_seq,
        });
        s.next_slot += count;
        s.next_seq += 1;
        s.save(&self.root.journal)
    }

    pub fn swap(&mut self, n: u16, frame: &[u8]) -> io::Result<()> {
        for p in self.dir.ancestors().take_while(|p| *p != self.root.addons) {
            ntfs::plain(p)?;
        }
        let path = slot(&self.dir, n);
        ntfs::plain(&path)?;
        require(fs::read(&path)? == BLANK, "stream slot is not blank")?;
        FONT.encode(frame, &mut self.font)?;
        bells::patiently(&path, "publish font", || replace_file(&path, &self.font))
    }

    pub fn finish(&mut self) -> io::Result<()> {
        self.state.pending = None;
        self.state.save(&self.root.journal)
    }

    pub fn disable(&mut self) -> io::Result<()> {
        self.state.mode = Mode::Disabled;
        self.state.save(&self.root.journal)
    }
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;
    use std::cell::Cell;

    fn chat_frames(count: u8, gen_id: u32, seq: u16, first: u16) -> io::Result<Vec<Vec<u8>>> {
        let mut batch = wire::Batch::new(first, count as usize);
        let mut lane = wire::Lane::default();
        let mut v = wire::example(0);
        v.preview = "ab".repeat(500 * count as usize - 24);
        lane.offer(v.draft_bytes());
        while lane.dirty() { assert!(lane.emit(&mut batch)); }
        batch.frames(gen_id, seq)
    }

    #[test]
    fn ntfs_launch_races_transactions_and_takeover() -> io::Result<()> {
        let base = std::env::temp_dir().join(format!("wc-stream-{}", std::process::id()));
        fs::create_dir(&base)?;
        let addons = base.join("Interface/AddOns");
        let link = addons.join(LINK);
        fs::create_dir_all(link.join("Signals"))?;
        fs::create_dir(addons.join(context::AGENT))?;
        File::create_new(addons.join(context::AGENT).join(OWNER))?;
        File::create_new(link.join(OWNER))?;
        let stamp = |build| crate::install::stamp(&addons, build);
        let build = || context::stream_build(&addons);
        stamp("test")?;
        let open = || Root::open(&addons, &base, build);
        let root = open()?;
        assert!(open().is_err());
        assert!(
            root.provision(build, || Err(io::Error::other("live install")))
                .is_err()
        );
        assert!(!root.journal.exists());
        let stage = base.join("Interface").join(STREAM_STAGE);
        fs::create_dir(&stage)?;
        let foreign = stage.join("other");
        fs::write(&foreign, b"untouched")?;
        assert!(remove_tree(&stage).is_err());
        assert_eq!(fs::read(&foreign)?, b"untouched");
        fs::remove_file(foreign)?;
        root.provision(build, || {
            if root.stream.try_exists()? {
                assert!(fs::remove_dir(&root.stream).is_err());
            }
            Ok(())
        })?;
        let dir = root.stream.join("00000001/Bank");
        let starts: Vec<u16> = (1..=CAPACITY).step_by(GROUP.into()).collect();
        let group_ids: Vec<u64> = thread::scope(|scope| {
            let handles: Vec<_> = starts
                .chunks(2)
                .map(|chunk| {
                    let dir = &dir;
                    scope.spawn(move || -> io::Result<Vec<u64>> {
                        let mut ids = Vec::with_capacity(chunk.len());
                        for &first in chunk {
                            let mut id = 0;
                            for n in first..first + GROUP {
                                let path = slot(dir, n);
                                let (_, file, links) = ntfs::info(&path, false)?;
                                if n == first {
                                    id = file;
                                    assert_eq!(fs::metadata(&path)?.len(), BLANK.len() as u64);
                                }
                                assert_eq!((file, links), (id, 512));
                            }
                            ids.push(id);
                        }
                        Ok(ids)
                    })
                })
                .collect();
            handles
                .into_iter()
                .map(|h| h.join().unwrap())
                .collect::<io::Result<Vec<_>>>()
        })?
        .into_iter()
        .flatten()
        .collect();
        let groups: HashSet<u64> = group_ids.into_iter().collect();
        assert_eq!(groups.len(), 16);
        for j in 1..=16 {
            idle(&root.bell(j))?;
        }
        let journal = root.journal.clone();
        let account = Account(base.join("account"));
        let created = ntfs::stamp(&journal)? + 1;
        let bind = |root| Bank::bind(root, account.clone(), 77, created);
        assert!(Bank::bind(root, account.clone(), 77, created - 1).is_err());
        let mut bank = bind(open()?)?;
        for count in 1..=6 {
            let k = bank.state.next_slot;
            let q = bank.state.next_seq;
            let frames = chat_frames(count, 1, q, k)?;
            assert_eq!(frames.len(), count as usize);
            let end = k + u16::from(count) - 1;
            let mut step = 0;
            let advanced = Cell::new(false);
            let bell = bank.bell(q)?;
            super::super::publish(
                &mut bank,
                &frames,
                |_| {
                    idle(&bell)?;
                    if step > 0 {
                        assert!(advanced.get());
                        assert_eq!(
                            State::read(&journal)?.pending,
                            Some(Pending {
                                seq: q,
                                first: k,
                                count: count.into()
                            })
                        );
                        for i in k..=end {
                            assert_eq!(fs::read(slot(&dir, i))? != BLANK, end - i < step - 1);
                        }
                    }
                    step += 1;
                    Ok(())
                },
                |join| {
                    let j = join.unwrap();
                    assert_eq!((j.next_slot, j.next_seq), (end + 1, q + 1));
                    advanced.set(true);
                },
            )?;
            assert_eq!(step, u16::from(count) + 2);
            assert_eq!(fs::read(bell)?, bells::bell());
            assert!(State::read(&journal)?.pending.is_none());
        }
        // An install must not re-provision a live bank or spend a path.
        // Simulate both an uninterrupted writer and takeover mid-batch.
        let k = bank.state.next_slot;
        let q = bank.state.next_seq;
        let before = fs::read(&journal)?;
        stamp("ui-update")?;
        bank.root.verify(&bank.state)?;
        assert_eq!(context::stream_build(&addons)?, "ui-update");
        assert_eq!(fs::read(&journal)?, before);
        let frames = chat_frames(1, 1, q, k)?;
        bank.reserve(1)?;
        bank.swap(k, &frames[0])?;
        drop(bank);
        let held = open()?;
        fs::remove_file(link.join(context::BUILD_FILE))?;
        assert!(bind(held).is_err());
        assert!(open().is_err());
        stamp("another-update")?;
        assert!(Bank::bind(open()?, account.clone(), 77, created + 1).is_err());
        assert!(Bank::bind(open()?, Account(base.clone()), 77, created).is_err());
        let mut bank = bind(open()?)?;
        assert_eq!(bank.state.build, "test");
        assert_eq!(context::stream_build(&addons)?, "another-update");
        assert_eq!(bank.state.generation, 1);
        assert_eq!(bank.state.next_seq, q + 1);
        assert_eq!(bank.state.next_slot, k + 1);
        assert!(bank.state.pending.is_none());
        idle(&bank.bell(q)?)?;
        let before = std::time::Instant::now();
        let mut cleanup = super::super::leftover(&bank)?;
        let latest = cleanup.iter().copied().flatten().max().unwrap();
        super::super::clean(
            &mut bank,
            &mut cleanup,
            before + super::super::COOLDOWN - std::time::Duration::from_millis(1),
        )?;
        for j in 1..=6 {
            assert_eq!(fs::metadata(bank.bell(j)?)?.len(), 192044);
        }
        super::super::clean(&mut bank, &mut cleanup, latest)?;
        for j in 1..=16 {
            idle(&bank.bell(j)?)?;
        }
        let missing = slot(&dir, k + 1);
        fs::remove_file(missing)?;
        let frames = chat_frames(1, 1, q+1, k+1)?;
        assert!(super::super::publish(&mut bank, &frames, |_| Ok(()), |_| {}).is_err());
        idle(&bank.bell(q + 1)?)?;
        drop(bank);
        assert!(bind(open()?).is_err());
        assert_eq!(State::read(&journal)?.mode, Mode::Disabled);
        let bytes = fs::read_to_string(&journal)?;
        for bad in [
            bytes.replace("test", "evil"),
            bytes.replace("\"v\":2", "\"v\":2,\"extra\":1"),
            "{}".to_owned(),
        ] {
            fs::write(&journal, bad)?;
            assert!(bind(open()?).is_err());
        }
        fs::remove_file(&journal)?;
        assert!(bind(open()?).is_err());
        let root = open()?;
        assert!(
            root.provision(build, || require(!root.stream.join("00000002").exists(), "racing launch"))
                .is_err()
        );
        assert_eq!(State::read(&journal)?.mode, Mode::Building);
        assert!(dir.exists());
        root.provision(build, || Ok(()))?;
        assert!(!dir.exists());
        assert_eq!(State::read(&journal)?.generation, 3);
        drop(root);

        // Each crash starts with its own clean journal snapshot. A single
        // missing successor or an unpublished first slot forbids recovery.
        let ready = fs::read(&journal)?;
        let frames = chat_frames(6, 3, 1, 1)?;
        let new_owner = || Bank::bind(open()?, account.clone(), 99, u64::MAX);
        let mut bank = new_owner()?;
        bank.reserve(6)?;
        let reservation = fs::read(&journal)?;
        for n in (1..=6).rev() {
            drop(bank);
            assert!(new_owner().is_err());
            // Restore the pre-crash image and continue the interrupted writer.
            fs::write(&journal, &reservation)?;
            let root = open()?;
            let state = State::read(&journal)?;
            bank = Bank {
                dir: root.stream.join("00000003/Bank"),
                root,
                state,
                font: vec![0; BLANK.len()],
            };
            bank.swap(n, &frames[n as usize - 1])?;
        }
        drop(bank);
        let bank = new_owner()?;
        assert_eq!(bank.state.next_slot, 7);
        let path = bank.bell(1)?;
        idle(&path)?;
        bells::ring(&path)?;
        drop(bank);
        fs::write(&journal, &reservation)?;
        let mut bank = new_owner()?;
        assert_eq!(bank.state.next_seq, 2);
        let mut cleanup = super::super::leftover(&bank)?;
        let due = cleanup[0].unwrap();
        use std::os::windows::fs::OpenOptionsExt;
        let held = File::options().read(true).share_mode(1).open(&path)?;
        assert!(super::super::clean(&mut bank, &mut cleanup, due).is_err());
        assert_eq!(State::read(&journal)?.mode, Mode::Disabled);
        drop(held);
        drop(bank);
        fs::write(&journal, &ready)?;
        let mut invalid = State::read(&journal)?;
        invalid.next_slot = 8;
        invalid.save(&journal)?;
        assert!(new_owner().is_err());
        remove_tree(&base.join("Interface/AddOns/WowCompanion_Link/Stream/00000003"))?;
        fs::remove_dir_all(base)
    }
}
