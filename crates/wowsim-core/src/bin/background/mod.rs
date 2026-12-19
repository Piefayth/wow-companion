//! Re-execute addon files over the same native frames, as a development reload does.
use super::Result;
use wowsim_core::pack;

#[test]
fn background() -> Result<()> {
    for (name, test) in [
        ("@runner.lua", include_str!("runner.lua")),
        ("@hold.lua", include_str!("hold.lua")),
    ] {
        let mut sim = pack::load_headless(Default::default())?;
        for (file, source) in [
            ("Startup", include_str!("../../../../../addon/WowCompanion/Startup.lua")),
            ("Background", include_str!("../../../../../addon/WowCompanion/Background.lua")),
            ("WindowKeys", include_str!("../../../../../addon/WowCompanion_Window/WindowKeys.lua")),
        ] {
            sim.exec_host(&format!("function {file}(...)\n{source}\nend"), &format!("@{file}.lua"))?;
        }
        sim.exec_host(test, name)?;
    }
    Ok(())
}

#[test]
fn background_store() -> Result<()> {
    let mut sim = pack::load_headless(Default::default())?;
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
    sim.manage_addons(&root, &[], Default::default())?;
    sim.load_addon("Harvest_Checklist")?;
    sim.exec_host(concat!("function BookStore(...)\n",
        include_str!("../../../../../addon/Harvest_Checklist/BookStore.lua"), "\nend"), "@BookStore.lua")?;
    sim.exec_host(include_str!("store.lua"), "@store.lua")?;
    Ok(())
}
