//! Re-execute addon files over the same native frames, as a development reload does.
use super::Result;
use wowsim_core::{offline, pack, record};

#[test]
fn background() -> Result<()> {
    let root = offline::addon();
    for (name, test) in [
        ("@runner.lua", include_str!("runner.lua")),
        ("@hold.lua", include_str!("hold.lua")),
    ] {
        let mut sim = pack::load_headless(Default::default())?;
        for (file, rel) in [
            ("Startup", "WowCompanion/Startup.lua"),
            ("Background", "WowCompanion/Background.lua"),
            ("WindowKeys", "WowCompanion_Window/WindowKeys.lua"),
        ] {
            let source = record::read_addon_string(&root.join(rel))?;
            sim.exec_host(&format!("function {file}(...)\n{source}\nend"), &format!("@{file}.lua"))?;
        }
        sim.exec_host(test, name)?;
    }
    Ok(())
}

#[test]
fn background_store() -> Result<()> {
    let mut sim = pack::load_headless(Default::default())?;
    let root = offline::addon();
    sim.manage_addons(root, &[], Default::default())?;
    sim.load_addon("Harvest_Checklist")?;
    let store = record::read_addon_string(&root.join("Harvest_Checklist/BookStore.lua"))?;
    sim.exec_host(&format!("function BookStore(...)\n{store}\nend"), "@BookStore.lua")?;
    sim.exec_host(include_str!("store.lua"), "@store.lua")?;
    Ok(())
}
