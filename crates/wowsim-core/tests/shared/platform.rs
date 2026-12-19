use serde_json::{Value as V, json};
use std::{
    collections::BTreeSet,
    path::{Path, PathBuf},
    sync::LazyLock,
};
use wowsim_core::{pack, record, vm::Simulator};

fn root() -> PathBuf {
    wowsim_core::offline::addon().to_owned()
}
pub fn text(path: &Path) -> String {
    let bytes = record::read_addon(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    String::from_utf8_lossy(&bytes)
        .trim_start_matches('\u{feff}')
        .into()
}

pub static UI: LazyLock<PathBuf> = LazyLock::new(|| pack::ui::source().unwrap());

static DATA: LazyLock<V> = LazyLock::new(|| {
    let cache = pack::cache_dir().unwrap();
    let data = |p: PathBuf| serde_json::from_str::<V>(&text(&p)).unwrap();
    let enums = data(cache.join("enums.json"));
    let strings = data(cache.join("global_strings.json"));
    let atlases = data(cache.join("atlases.json"));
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
    json!({"atlases":atlases,"enums":enums,"strings":strings,"colors":engine,"methods":methods})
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
