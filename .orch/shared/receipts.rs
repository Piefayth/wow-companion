//! A receipt binds the digest we verified to the installed file's identity and OS change record.
//! Only the installer saves receipts. On a miss both readers check the bytes.
use ring::digest;
use std::{collections::HashSet, fs, io::{self, Read}, path::Path};

pub(super) const CACHE: &str = "install.receipts";
pub(super) type Hash = [u8; 32];

/// The initial Modules.lua contributes to the build, but can change during play.
#[derive(serde::Serialize, serde::Deserialize)]
pub(super) enum Content {
    Fixed(Hash),
    Live(Option<Hash>),
}

pub(super) type Entry = (std::path::PathBuf, Content);

#[derive(Default)]
pub(super) struct Receipts {
    previous: HashSet<Hash>,
    current: Vec<u8>,
}

impl AsRef<[u8]> for Receipts {
    fn as_ref(&self) -> &[u8] { &self.current }
}

impl Receipts {
    pub(super) fn load(path: &Path) -> Self {
        let bytes = fs::read(path).unwrap_or_default();
        Self {
            previous: bytes.chunks_exact(size_of::<Hash>()).map(|chunk| chunk.try_into().unwrap()).collect(),
            current: Vec::new(),
        }
    }

    pub(super) fn matches(&mut self, path: &Path, expected: Hash) -> io::Result<bool> {
        let mut options = fs::File::options();
        options.read(true);
        #[cfg(windows)]
        {
            use std::os::windows::fs::OpenOptionsExt;
            use windows::Win32::Storage::FileSystem::{FILE_SHARE_DELETE, FILE_SHARE_READ};
            // Keep these bytes stable while allowing an install to replace the path.
            options.share_mode((FILE_SHARE_READ | FILE_SHARE_DELETE).0);
        }
        let mut file = match options.open(path) {
            Ok(file) => file,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(false),
            Err(e) => return Err(e),
        };
        let receipt = receipt(&file, expected);
        if !receipt.is_some_and(|key| self.previous.contains(&key)) {
            // An existing file can be arbitrarily larger than the one being installed.
            let mut buffer = [0; 64 * 1024];
            let mut hash = digest::Context::new(&digest::SHA256);
            loop {
                let len = file.read(&mut buffer)?;
                if len == 0 { break }
                hash.update(&buffer[..len]);
            }
            if hash.finish().as_ref() != expected.as_ref() { return Ok(false) }
        }
        if let Some(key) = receipt { self.current.extend(key); }
        Ok(true)
    }
}

#[cfg(windows)]
fn receipt(file: &fs::File, expected: Hash) -> Option<Hash> {
    use std::os::windows::io::AsRawHandle;
    use windows::Win32::{Foundation::HANDLE, Storage::FileSystem::{
        BY_HANDLE_FILE_INFORMATION, FILE_BASIC_INFO, FileBasicInfo, GetFileInformationByHandle, GetFileInformationByHandleEx,
    }};
    let handle = HANDLE(file.as_raw_handle());
    let mut id = BY_HANDLE_FILE_INFORMATION::default();
    let mut basic = FILE_BASIC_INFO::default();
    // SAFETY: file owns the handle. FileBasicInfo receives exactly one FILE_BASIC_INFO.
    unsafe {
        GetFileInformationByHandle(handle, &mut id).ok()?;
        GetFileInformationByHandleEx(handle, FileBasicInfo, (&raw mut basic).cast(), size_of::<FILE_BASIC_INFO>() as u32).ok()?;
    }
    if basic.ChangeTime == 0 { return None }
    let mut key = digest::Context::new(&digest::SHA256);
    key.update(expected.as_ref());
    for word in [id.dwVolumeSerialNumber, id.nFileIndexHigh, id.nFileIndexLow, id.nFileSizeHigh, id.nFileSizeLow] {
        key.update(&word.to_le_bytes());
    }
    for time in [basic.CreationTime, basic.LastWriteTime, basic.ChangeTime] {
        key.update(&time.to_le_bytes());
    }
    Some(key.finish().as_ref().try_into().unwrap())
}

#[cfg(not(windows))]
fn receipt(_: &fs::File, _: Hash) -> Option<Hash> {
    None
}
