use serde_json::{Value as V, json};
use std::{
    collections::BTreeSet,
    fs,
    path::{Path, PathBuf},
    sync::LazyLock,
    time::UNIX_EPOCH,
};
use wowsim_core::{pack, vm::Simulator};

/// Find the newest `<prefix>-*.<ext>` file in `cache` (so WoW client build-key updates never
/// break tests against a freshly built asset cache).
pub fn cached_file(cache: &Path, prefix: &str, ext: &str) -> PathBuf {
    fs::read_dir(cache)
        .unwrap_or_else(|e| panic!("{}: {e}", cache.display()))
        .flatten()
        .map(|e| e.path())
        .filter(|p| {
            p.file_name()
                .and_then(|n| n.to_str())
                .is_some_and(|n| n.starts_with(prefix) && n.ends_with(ext))
        })
        .max_by_key(|p| p.metadata().and_then(|m| m.modified()).ok())
        .unwrap_or_else(|| panic!("no {prefix}*{ext} in {}", cache.display()))
}

fn root() -> PathBuf {
    wowsim_core::offline::addon().to_owned()
}
pub fn text(path: &Path) -> String {
    let bytes = fs::read(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    String::from_utf8_lossy(&bytes)
        .trim_start_matches('\u{feff}')
        .into()
}

pub static UI: LazyLock<PathBuf> = LazyLock::new(|| {
    let local = root().parent().unwrap().join("docs/wow-ui-source");
    let base = if local.is_dir() {
        local
    } else {
        let git = std::process::Command::new("git")
            .args(["rev-parse", "--path-format=absolute", "--git-common-dir"])
            .output()
            .unwrap();
        assert!(git.status.success());
        Path::new(String::from_utf8(git.stdout).unwrap().trim())
            .parent()
            .unwrap()
            .join("docs/wow-ui-source")
    };
    base.join("Interface/AddOns")
});

static DATA: LazyLock<V> = LazyLock::new(|| {
    let cache = pack::cache_dir();
    let ui = &*UI;
    let docs = ui.join("Blizzard_APIDocumentationGenerated");
    let mut files = vec![];
    for e in fs::read_dir(&docs).unwrap() {
        let e = e.unwrap();
        let name = e.file_name().into_string().unwrap();
        if name.ends_with(".lua") {
            let meta = e.metadata().unwrap();
            let time = meta
                .modified()
                .unwrap()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos();
            files.push(format!("{name}:{time}:{}", meta.len()));
        }
    }
    files.sort();
    let key = sha1_smol::Sha1::from(files.join("\n") + "|v5")
        .digest()
        .to_string();
    let data = |p: PathBuf| serde_json::from_str::<V>(&text(&p)).unwrap();
    let enums = data(cache.join(format!("blizzard_enums-{}.json", &key[..16])));
    let strings = data(cached_file(&cache, "global_strings-", ".json"));
    let engine = data(
        root()
            .parent()
            .unwrap()
            .join("tools/wowsim/forever_1601_engine_data.json"),
    );
    let signatures = include_str!("../../../../docs/api-1.60.1-signatures.txt");
    let methods: BTreeSet<_> = signatures
        .lines()
        .filter_map(|l| l.split_once('(')?.0.split_once(':').map(|v| v.1))
        .collect();
    json!({"enums":enums,"strings":strings,"colors":engine,"methods":methods})
});

pub fn platform() -> Simulator {
    let mut sim = pack::load_headless(Default::default()).unwrap();
    sim.call_host_chunk_json(include_str!("../sim/platform.lua"), "@platform", &DATA)
        .unwrap();
    sim.exec_host(include_str!("../addons/load_all/client.lua"), "@client")
        .unwrap();
    sim.exec_host(
        include_str!("../../../../tools/luagame_ui.lua"),
        "@luagame_ui",
    )
    .unwrap();
    sim.exec_host(
        include_str!("../../../../tools/wowsim/xml_helpers.lua"),
        "@xml_helpers",
    )
    .unwrap();
    sim.exec_host(include_str!("../sim/framexml.lua"), "@framexml")
        .unwrap();
    sim.exec_host(
        &format!(
            "local function setup(...)\n{}\nend setup(Host)",
            include_str!("../../../../tools/wowsim/sim_base.lua")
        ),
        "@sim_base",
    )
    .unwrap();
    sim.exec_host(
        include_str!("../../../../tools/wowsim/pre_shared.lua"),
        "@pre_shared",
    )
    .unwrap();
    let bliz = &*UI;
    for file in include_str!("../../../../tools/wowsim/shared_core.txt").lines() {
        let path = bliz.join(file);
        if path.is_file() {
            let owner = file.split('/').next().unwrap();
            sim.exec_host(
                &format!(
                    "local function chunk(...)\n{}\nend Shared({owner:?},chunk)",
                    text(&path)
                ),
                &format!("@{file}"),
            )
            .unwrap();
        }
    }
    sim
}
