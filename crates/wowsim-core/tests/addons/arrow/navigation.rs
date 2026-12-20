use super::{case, file, game, mesh};
use serde_json::json;
use std::time::Instant;
use wowsim_core::{lua_ffi::Result, vm::Simulator};

fn hud() -> Result<Simulator> {
    let mut sim = game()?;
    file(&mut sim, "WowCompanion_Nav/Arrow.lua")?;
    Ok(sim)
}

#[test]
fn display() -> Result<()> {
    let mut sim = hud()?;
    case(&mut sim, "hud")?;
    if let Some(path) = std::env::var_os("WC_FIELDLAP_POSES") {
        let mut csv = csv::Reader::from_reader(std::io::Cursor::new(wowsim_core::record::read(path).unwrap()));
        let rows: Vec<Pose> = csv.deserialize().map(|r| r.unwrap()).collect();
        sim.call_chunk_json(include_str!("poses.lua"), "@poses", &json!(rows))?;
    }
    Ok(())
}

#[derive(serde::Deserialize, serde::Serialize)]
struct Pose {
    leg: u32,
    seconds: f64,
    facing: f64,
    companion_state: String,
    companion_angle: String,
    speed: f64,
    polestar_state: String,
    polestar_angle: String,
}

#[test]
fn incidents() -> Result<()> {
    let Some(player) = wow_companion_settings::player_dir() else {
        eprintln!("Companion data home unavailable, skipping incidents");
        return Ok(());
    };
    let path = player.join("addons/WowCompanion_Preferences/ArrowIncidents.lua");
    if !wowsim_core::record::try_exists(&path)? {
        eprintln!("Private recorder absent, skipping {}", path.display());
        return Ok(());
    }
    let mut sim = hud()?;
    sim.call_chunk_json(
        include_str!("recorder.lua"),
        "@recorder",
        &json!(wowsim_core::record::read_to_string(path)?),
    )?;
    let start = Instant::now();
    sim.exec("measure()")?;
    eprintln!("{:.2} us per normal HUD sample", start.elapsed().as_secs_f64() * 10.);
    case(&mut sim, "incidents")
}

#[test]
fn corpse() -> Result<()> {
    for (name, with_aim) in [
        ("ghost_walk", false),
        ("cross_zone", false),
        ("ghost_reload", false),
        ("restore_crown", true),
        ("saved_reload", true),
        ("secret_corpse", true),
        ("saved_npc", true),
    ] {
        let mut sim = game()?;
        for f in ["TravelData", "Travel", "Plan"] {
            file(&mut sim, &format!("WowCompanion_Travel/{f}.lua"))?;
        }
        case(&mut sim, "corpse")?;
        if with_aim {
            case(&mut sim, "aim")?;
            file(&mut sim, "WowCompanion/Aim.lua")?;
            sim.exec("AIM_MODULE:Enable()")?;
        }
        file(&mut sim, "WowCompanion_Nav/Arrow.lua")?;
        sim.exec("ARROW_FRAME.IsVisible=ARROW_FRAME.IsShown ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end")?;
        case(&mut sim, name)?;
    }
    Ok(())
}

#[test]
fn stability() -> Result<()> {
    enum Job {
        DropRing,
        Pinned(&'static str),
        Mesh(&'static str),
    }
    let jobs = [
        Job::DropRing,
        Job::Pinned("jump_landing"),
        Job::Pinned("corridor"),
        Job::Mesh("parity"),
        Job::Mesh("silithus"),
        Job::Mesh("terrain"),
        Job::Mesh("transit"),
        Job::Mesh("ghost_plan"),
    ];
    wc_tickets::par_try_for_each(&jobs, usize::MAX, |job| match job {
        Job::DropRing => case(&mut hud()?, "drop_ring"),
        Job::Pinned(name) => {
            let mut sim = mesh()?;
            case(&mut sim, "pins")?;
            file(&mut sim, "WowCompanion_Pins/Pins.lua")?;
            file(&mut sim, "WowCompanion_Pins/Route.lua")?;
            case(&mut sim, "route")?;
            case(&mut sim, name)
        }
        Job::Mesh(name) => case(&mut mesh()?, name),
    })
}

#[test]
fn transport() -> Result<()> {
    enum Job {
        Case(&'static str),
        Entrances,
    }
    let jobs = [
        Job::Case("transport"),
        Job::Case("horde_tram"),
        Job::Case("ghost_tram"),
        Job::Entrances,
    ];
    wc_tickets::par_try_for_each(&jobs, usize::MAX, |job| match job {
        Job::Case(name) => case(&mut mesh()?, name),
        Job::Entrances => {
            let manifest: serde_json::Value =
                serde_json::from_str(include_str!("../../../../wc-nav/audit_manifest.json")).unwrap();
            mesh()?.call_chunk_json(include_str!("entrances.lua"), "@entrances", &manifest)
        }
    })
}

#[test]
fn sliced_plans() -> Result<()> {
    enum Job {
        Script(&'static str, &'static str),
        Paced,
    }
    let jobs = [
        Job::Script("bounds", include_str!("bounds.lua")),
        Job::Script("region", include_str!("region.lua")),
        Job::Paced,
    ];
    wc_tickets::par_try_for_each(&jobs, usize::MAX, |job| match job {
        Job::Script(name, script) => {
            let mut sim = mesh()?;
            sim.exec("debugprofilestop=CPU_MS")?;
            case(&mut sim, "plan_pair")?;
            let stats = sim.eval_json(script, name, &json!(null))?;
            eprintln!("{name}: {stats}");
            Ok(())
        }
        Job::Paced => {
            let mut sim = mesh()?;
            sim.exec("debugprofilestop=CPU_MS WC.Problem=error")?;
            file(&mut sim, "WowCompanion/Background.lua")?;
            case(&mut sim, "paced")
        }
    })
}
