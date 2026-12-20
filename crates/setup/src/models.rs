//! Getting a speech model onto a new PC: which Whisper model suits it, the
//! streaming engine's model, and a download that is checked before it
//! is used.
//!
//! Whisper's files are whisper.cpp's own, from Hugging Face, pinned to one commit
//! and checked against the SHA-256 Hugging Face lists for them; the streaming
//! model is k2-fsa's sherpa-onnx release archive, checked against the SHA-256 of
//! the copy the benchmark measured. A moved or changed file fails loudly instead
//! of loading as something else. A download is written to `<name>.part` and
//! renamed only once it checks out, so a cancelled or broken one never looks like
//! a model; the next try resumes it.

use std::{
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
    process::Command,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    thread,
};

use sha2::{Digest, Sha256};

pub struct Model {
    pub file: &'static str,
    pub name: &'static str,
    pub about: &'static str,
    pub bytes: u64,
    sha256: &'static str,
    /// where it is downloaded from, pinned (a commit, a release)
    url: &'static str,
}

pub const MODELS: &[Model] = &[
    Model {
        file: "ggml-large-v3-turbo.bin",
        name: "Large (turbo)",
        about: "the most accurate; for a graphics card with 4 GB or more",
        bytes: 1_624_555_275,
        sha256: "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69",
        url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo.bin",
    },
    Model {
        file: "ggml-large-v3-turbo-q5_0.bin",
        name: "Large (turbo, compressed)",
        about: "nearly as accurate, a third of the size; for a smaller graphics card",
        bytes: 574_041_195,
        sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2",
        url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q5_0.bin",
    },
    Model {
        file: "ggml-small.bin",
        name: "Small",
        about: "for the CPU: quick enough without a graphics card, less accurate",
        bytes: 487_601_967,
        sha256: "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b",
        url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small.bin",
    },
];

/// The streaming engine's model (docs/proposals/streaming-speech.md):
/// NVIDIA's Nemotron streaming 0.6B (160 ms chunks, int8) as k2-fsa's sherpa-onnx
/// release packs it. An archive: unpacked into a folder named after it, then
/// deleted. Licensed by NVIDIA Corporation under the NVIDIA Open Model License,
/// which the window shows before the download.
pub const STREAMING: Model = Model {
    file: "sherpa-onnx-nemotron-speech-streaming-en-0.6b-160ms-int8-2026-04-25.tar.bz2",
    name: "Nemotron streaming (NVIDIA)",
    about: "the streaming engine: runs on the CPU, so the game keeps the graphics card",
    bytes: 463_945_198,
    sha256: "0ae73a41cd51599dc7cac9ac083d9d35de53d762ca45923505fde47a3751814b",
    url: "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemotron-speech-streaming-en-0.6b-160ms-int8-2026-04-25.tar.bz2",
};
pub const STREAMING_LICENSE: &str = "https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/";

/// The folder the streaming model unpacks into: the archive's own name.
pub fn streaming_folder() -> Option<PathBuf> {
    Some(folder()?.join(STREAMING.file.trim_end_matches(".tar.bz2")))
}

pub fn by_file(file: &str) -> Option<&'static Model> {
    MODELS.iter().chain([&STREAMING]).find(|model| model.file == file)
}

/// The model to offer: the small one on the CPU, the compressed large one on a
/// card with under 4 GB, otherwise the full large one.
pub fn recommended(cpu: bool, video_memory: Option<u64>) -> &'static Model {
    if cpu {
        &MODELS[2]
    } else if video_memory.is_some_and(|bytes| bytes < 4 * 1024 * 1024 * 1024 - 64 * 1024 * 1024) {
        &MODELS[1]
    } else {
        &MODELS[0]
    }
}

/// The largest graphics card memory Windows reports, or None if it can't say.
/// Windows caps this figure at 4 GB, which is fine: it only has to tell a small
/// card from a big one.
pub fn video_memory() -> Option<u64> {
    use std::os::windows::process::CommandExt;
    let out = Command::new("powershell")
        .args(["-NoProfile", "-Command", "(Get-CimInstance Win32_VideoController).AdapterRAM"])
        .creation_flags(crate::NO_WINDOW)
        .output()
        .ok()?;
    String::from_utf8_lossy(&out.stdout).lines().filter_map(|line| line.trim().parse::<u64>().ok()).max()
}

/// The PCI vendors of this PC's display adapters, as the OS lists them (Win32_VideoController,
/// the same probe as `video_memory`): NVIDIA's is 10DE.
fn adapter_vendors() -> Vec<String> {
    use std::os::windows::process::CommandExt;
    let Ok(out) = Command::new("powershell")
        .args(["-NoProfile", "-Command", "(Get-CimInstance Win32_VideoController).PNPDeviceID"])
        .creation_flags(crate::NO_WINDOW)
        .output()
    else {
        return Vec::new();
    };
    vendors(&String::from_utf8_lossy(&out.stdout))
}

/// The `VEN_` part of each PNP device ID listed (one a line); a non-PCI adapter has none.
fn vendors(listing: &str) -> Vec<String> {
    listing
        .lines()
        .filter_map(|id| id.to_ascii_uppercase().split('&').find_map(|part| part.split('\\').last()?.strip_prefix("VEN_").map(String::from)))
        .collect()
}

/// The speech backend this PC's adapters take, as the releases build it: an NVIDIA adapter
/// CUDA, with the compute capability its driver reports (`nvidia-smi`); another PCI graphics
/// adapter Vulkan; none the CPU. None when an NVIDIA adapter's driver names no capability:
/// the backend is then not known, and stays unset.
pub fn gpu_engine() -> Option<wow_companion_settings::Engine> {
    use std::os::windows::process::CommandExt;
    use wow_companion_settings::Engine;
    let vendors = adapter_vendors();
    if vendors.iter().any(|v| v == "10DE") {
        let out = Command::new("nvidia-smi")
            .args(["--query-gpu=compute_cap", "--format=csv,noheader"])
            .creation_flags(crate::NO_WINDOW)
            .output()
            .ok()
            .filter(|out| out.status.success())?;
        let capability = String::from_utf8_lossy(&out.stdout).lines().next()?.trim().replace('.', "");
        return Engine::parse(&format!("cuda:{capability}"));
    }
    Some(if vendors.is_empty() { Engine::Cpu } else { Engine::Vulkan })
}

/// Stable across release folders. Discovery is read-only.
pub fn folder() -> Option<PathBuf> {
    Some(wow_companion_settings::dir()?.join("models"))
}

#[derive(Clone, Default)]
pub enum Download {
    #[default]
    Idle,
    Running { file: &'static str, done: u64, total: u64 },
    Checking { file: &'static str },
    Done(PathBuf),
    Failed(String),
}

/// Download `model` on a thread, reporting into `state`; `cancel` stops it
/// (keeping the part for a resume).
pub fn start(model: &'static Model, state: Arc<Mutex<Download>>, cancel: Arc<AtomicBool>) {
    cancel.store(false, Ordering::Relaxed);
    *state.lock().unwrap() = Download::Running { file: model.file, done: 0, total: model.bytes };
    thread::spawn(move || {
        let result = fetch(model, &state, &cancel).and_then(|path| {
            if model.file == STREAMING.file {
                *state.lock().unwrap() = Download::Checking { file: model.file };
                unpack_streaming(&path)
            } else {
                Ok(path)
            }
        });
        *state.lock().unwrap() = match result {
            Ok(path) => Download::Done(path),
            Err(why) => Download::Failed(why),
        };
    });
}

fn hash_part(hasher: &mut Sha256, part: &Path) -> Result<(), String> {
    let mut existing = fs::File::open(&part).map_err(|e| e.to_string())?;
    let mut buffer = vec![0u8; 1 << 20];
    loop {
        let n = existing.read(&mut buffer).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        hasher.update(&buffer[..n]);
    }
    Ok(())
}

fn fetch(model: &'static Model, state: &Mutex<Download>, cancel: &AtomicBool) -> Result<PathBuf, String> {
    let dir = folder().ok_or("No folder to save the model in.")?;
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let path = dir.join(model.file);
    let part = dir.join(format!("{}.part", model.file));

    // resume what an earlier try left, hashing it again from the start
    let mut have = fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
    if have > model.bytes {
        have = 0;
    }
    if have == model.bytes {
        let mut hasher = Sha256::new();
        hash_part(&mut hasher, &part)?;
        if hex(&hasher.finalize()) == model.sha256 {
            fs::rename(part, &path).map_err(|e| e.to_string())?;
            return Ok(path);
        }
        have = 0;
    }
    let url = model.url;
    let mut request = ureq::get(url);
    if have > 0 {
        request = request.header("Range", &format!("bytes={have}-"));
    }
    let response = request.call().map_err(|e| format!("Could not reach {url}: {e}"))?;
    if response.status() != 206 {
        // the server sent the whole file: start over
        have = 0;
    }
    let mut hasher = Sha256::new();
    let mut out = if have > 0 {
        hash_part(&mut hasher, &part)?;
        fs::OpenOptions::new().append(true).open(&part).map_err(|e| e.to_string())?
    } else {
        fs::File::create(&part).map_err(|e| format!("Could not write {}: {e}", part.display()))?
    };

    let mut reader = response.into_body().into_reader();
    let mut buffer = vec![0u8; 1 << 16];
    let mut done = have;
    loop {
        if cancel.load(Ordering::Relaxed) {
            return Err("Cancelled. Download again to pick up where it stopped.".into());
        }
        let n = reader.read(&mut buffer).map_err(|e| format!("The download broke off: {e}. Try again to resume."))?;
        if n == 0 {
            break;
        }
        out.write_all(&buffer[..n]).map_err(|e| format!("Could not write the model: {e}"))?;
        hasher.update(&buffer[..n]);
        done += n as u64;
        *state.lock().unwrap() = Download::Running { file: model.file, done, total: model.bytes };
    }
    drop(out);

    *state.lock().unwrap() = Download::Checking { file: model.file };
    let digest = hex(&hasher.finalize());
    if done != model.bytes || digest != model.sha256 {
        let _ = fs::remove_file(&part);
        return Err(format!(
            "The downloaded file is not the expected model ({done} bytes, SHA-256 {digest}), so it was deleted. Try again."
        ));
    }
    fs::rename(&part, &path).map_err(|e| format!("Could not put the model in place: {e}"))?;
    Ok(path)
}

/// Unpack the checked streaming archive: its four model files into
/// `streaming_folder()`, then the bpe.vocab made from its tokens, then the
/// archive is deleted. Any file missing from the archive is an error by name.
fn unpack_streaming(archive: &Path) -> Result<PathBuf, String> {
    use wow_companion_settings::stream_model::{missing, write_bpe_vocab, FILES};
    let target = streaming_folder().ok_or("No folder to unpack the model into.")?;
    fs::create_dir_all(&target).map_err(|e| format!("Could not make {}: {e}", target.display()))?;
    let file = fs::File::open(archive).map_err(|e| e.to_string())?;
    let mut entries = tar::Archive::new(bzip2::read::BzDecoder::new(file));
    for entry in entries.entries().map_err(|e| format!("The archive could not be read: {e}"))? {
        let mut entry = entry.map_err(|e| format!("The archive could not be read: {e}"))?;
        let path = entry.path().map_err(|e| e.to_string())?.into_owned();
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else { continue };
        if FILES.contains(&name) {
            entry.unpack(target.join(name)).map_err(|e| format!("Could not unpack {name}: {e}"))?;
        }
    }
    write_bpe_vocab(&target).map_err(|e| format!("Could not write the model's bpe.vocab: {e}"))?;
    let gone = missing(&target);
    if !gone.is_empty() {
        return Err(format!("The archive lacked {}; nothing was changed in your settings.", gone.join(", ")));
    }
    fs::remove_file(archive).map_err(|e| {
        format!("The model is ready, but its download {} could not be deleted ({e}): delete it by hand.", archive.display())
    })?;
    Ok(target)
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_adapter_s_vendor_is_read_from_its_device_id() {
        let listing = "PCI\\VEN_10DE&DEV_2684&SUBSYS_165B10DE&REV_A1\\4&22F77229&0&0008\r\npci\\ven_1002&dev_73bf\nROOT\\BASICDISPLAY\\0000\n";
        assert_eq!(vendors(listing), ["10DE", "1002"]);
    }

    #[test]
    fn the_cpu_gets_small_and_a_small_card_the_compressed_large() {
        assert_eq!(recommended(true, None).file, "ggml-small.bin");
        assert_eq!(recommended(false, Some(2 * 1024 * 1024 * 1024)).file, "ggml-large-v3-turbo-q5_0.bin");
        // Windows reports a big card as 4 GB (0xFFF00000)
        assert_eq!(recommended(false, Some(0xFFF0_0000)).file, "ggml-large-v3-turbo.bin");
        assert_eq!(recommended(false, None).file, "ggml-large-v3-turbo.bin");
    }

    /// The real thing: start the small model, cancel it partway, resume, check.
    /// `wc-dev verify --suite setup -- download --ignored` (fetches 488 MB).
    #[test]
    #[ignore]
    fn download_cancels_resumes_and_checks() {
        let model = by_file("ggml-small.bin").unwrap();
        let state = Arc::new(Mutex::new(Download::Idle));
        let cancel = Arc::new(AtomicBool::new(false));
        let watcher = {
            let (state, cancel) = (Arc::clone(&state), Arc::clone(&cancel));
            thread::spawn(move || loop {
                if let Download::Running { done, .. } = *state.lock().unwrap() {
                    if done > 50_000_000 {
                        cancel.store(true, Ordering::Relaxed);
                        return;
                    }
                }
                thread::sleep(std::time::Duration::from_millis(20));
            })
        };
        let first = fetch(model, &state, &cancel);
        watcher.join().unwrap();
        assert!(first.unwrap_err().starts_with("Cancelled"));
        let part = folder().unwrap().join("ggml-small.bin.part");
        let kept = fs::metadata(&part).unwrap().len();
        assert!(kept > 50_000_000, "kept {kept}");
        cancel.store(false, Ordering::Relaxed);
        let path = fetch(model, &state, &cancel).unwrap();
        assert_eq!(fs::metadata(&path).unwrap().len(), model.bytes);
        assert!(!part.exists());
        println!("resumed from {kept} bytes, saved {}", path.display());
    }

    #[test]
    fn hex_is_lowercase_and_padded() {
        assert_eq!(hex(&[0x0a, 0xff]), "0aff");
    }
}
