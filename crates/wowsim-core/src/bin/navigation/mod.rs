//! Navigation probes run the production scheduler against the same Arrow fixture as the tests.
use super::*;
use clap::Parser;
use std::process::{Command, Stdio};
use wowsim_core::offline::{self, arrow};
mod experience;
mod guides;
mod score;
mod trips;

#[derive(Parser)]
#[command(name = "wowsim")]
enum Probe {
    PlanReplay(trips::Plan),
    ArrowFollow(trips::Follow),
    NavExperience(experience::Options),
    CheckNavExperience { report: PathBuf },
    AuditServiceApproach(guides::Services),
    AuditNpcGuides(guides::Audit),
}

pub(super) fn run(cmd: String, args: impl Iterator<Item = String>) -> Result<()> {
    match Probe::parse_from(["wowsim".to_string(), cmd].into_iter().chain(args)) {
        Probe::PlanReplay(o) => trips::plan(o),
        Probe::ArrowFollow(o) => trips::follow(o),
        Probe::NavExperience(o) => experience::execute(o),
        Probe::CheckNavExperience { report } => experience::verify(report),
        Probe::AuditServiceApproach(o) => guides::services(o),
        Probe::AuditNpcGuides(o) => guides::audit(o),
    }
}

fn observations(mut visit: impl FnMut(&V) -> Result<()>) -> Result<()> {
    let mut child = Command::new(installation::companion()?)
        .args(["harvest", "snapshot"])
        .stdout(Stdio::piped())
        .spawn()?;
    let result = (|| -> Result<()> {
        let mut lines = io::BufReader::new(child.stdout.take().unwrap()).lines();
        lines.next().ok_or("missing manifest")??;
        for line in lines {
            let row: V = serde_json::from_str(&line?)?;
            for r in row[1].as_array().ok_or("invalid journal chunk")? {
                visit(r)?
            }
        }
        Ok(())
    })();
    if result.is_err() {
        let _ = child.kill();
    }
    let status = child.wait()?;
    result?;
    if !status.success() {
        return Err("Harvest snapshot failed".into());
    }
    Ok(())
}

fn capture(path: &Path) -> Result<()> {
    let maps = installation::regions(&installation::gamedata(&installation::build()?.version)?)?;
    let mut walks = vec![];
    let mut points: Vec<V> = vec![];
    let (mut side, mut speed) = (V::Null, V::Null);
    let mut number = 0;
    observations(|r| {
        let i = number;
        number += 1;
        let kind = r["kind"].as_str().ok_or("missing observation kind")?;
        let pos = match kind {
            "ride" | "jump" | "back" | "flew" | "instance" => None,
            "session" => {
                if r["start"] != "chunk" {
                    points.clear();
                    speed = V::Null;
                }
                side = r["faction"].clone();
                return Ok(());
            }
            "speed" => {
                speed = r.clone();
                if r["ghost"] == true {
                    points.clear()
                }
                return Ok(());
            }
            "interaction" => r["inst"]
                .as_i64()
                .zip(r["north"].as_f64())
                .zip(r["west"].as_f64())
                .map(|((c, x), y)| (c as i32, x, y)),
            "at" => r["map"].as_u64().and_then(|m| maps.get(&m)).and_then(|m| {
                Some((
                    m.c,
                    m.north - r["y"].as_f64()? * m.height / 1000.,
                    m.west - r["x"].as_f64()? * m.width / 1000.,
                ))
            }),
            _ => return Ok(()),
        };
        let ms = r["ms"].as_u64().unwrap_or_default();
        let Some((c, x, y)) = pos.filter(|(c, _, _)| matches!(c, 0 | 1 | 2991) && ms > 0) else {
            points.clear();
            return Ok(());
        };
        if points
            .last()
            .is_some_and(|p| p["c"] != c || p["ms"].as_u64().unwrap() >= ms)
        {
            points.clear()
        }
        let pace = |key: &str, default| speed[key].as_f64().filter(|v| *v != 0.).unwrap_or(default);
        let point = json!({"c":c,"x":x,"y":y,"ms":ms,"z":r["z"],"ze":r["ze"],"run":pace("run",7.),"swim":pace("swim",4.72)});
        if kind == "interaction" {
            if points
                .iter()
                .any(|p| p["x"].as_f64() != Some(x) || p["y"].as_f64() != Some(y))
            {
                points.push(point.clone());
                walks.push(json!({"name":format!("{}-{i}",r["what"].as_str().ok_or("missing interaction")?),"side":side,"samples":points}));
            }
            points.clear()
        }
        points.push(point);
        Ok(())
    })?;
    let mut out = BufWriter::new(fs::File::create_new(path)?);
    serde_json::to_writer(&mut out, &walks)?;
    out.flush()?;
    println!("{} walks", walks.len());
    Ok(())
}

fn field(v: &V) -> String {
    match v {
        V::String(s) => s.clone(),
        V::Null | V::Bool(false) => String::new(),
        _ => v.to_string(),
    }
}
