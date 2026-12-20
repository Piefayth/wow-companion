//! Headless addon sessions shared by the developer commands and integration tests.
pub mod arrow;
pub mod reload;
use crate::{assets::Assets, lua_ffi::Result, text::Fonts, tree::Tree, vm::Simulator};
use serde_json::{Value, json};
use std::path::Path;

pub fn addon() -> &'static Path {
    Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../addon"))
}

/// Synthetic character for scenarios requiring a public name, identity and
/// walking speed at login. Other units and restriction sets stay unmeasured.
pub fn public_player(sim: &mut Simulator) -> Result<()> {
    sim.exec_host(
        r#"
        SIM_MEASURE_SECRET({}, "SecretWhenUnitIdentityRestricted", false, "player")
        SIM_MEASURE_SECRET({}, "SecretWhenUnitNameIdentityRestricted", false, "player")
        SIM_MEASURE_SECRET({}, "SecretWhenUnitStatsRestricted", false, "player")
        "#,
        "@public_player",
    )
}

pub fn simulator() -> Result<Simulator> {
    crate::pack::simulator(
        Tree::new(1280, 800, Fonts::default()),
        Assets::default(),
        &[],
    )
}

pub fn spec(root: &Path, name: &str) -> Result<Value> {
    let toc = crate::boot::parse(&crate::record::read_to_string(
        root.join(name).join(format!("{name}.toc")),
    )?);
    Ok(
        json!({"meta":toc.metadata, "requires":toc.required, "optional":toc.optional, "files":toc.files}),
    )
}

pub fn install(sim: &mut Simulator, specs: &Value) -> Result<()> {
    sim.call_host_chunk_json("Specs = ...", "@catalog", specs)?;
    sim.exec_host(
        concat!(
            "Install = function(...)\n",
            include_str!("../addons.lua"),
            "\nend"
        ),
        "@addons.lua",
    )
}

pub fn kept(sim: &mut Simulator) -> Result<()> {
    let startup = crate::record::read_to_string(&addon().join("WowCompanion/Startup.lua"))?;
    let body = startup
        .split_once("-- kept >>>")
        .unwrap()
        .1
        .split_once('\n')
        .unwrap()
        .1
        .split_once("-- <<< kept")
        .unwrap()
        .0;
    sim.exec_host(
        &format!("function InstallKept(WC)\n{body}\nend"),
        "@kept.lua",
    )
}

pub fn signatures() -> &'static str {
    include_str!("../../../../docs/api-1.60.1-signatures.txt")
}
