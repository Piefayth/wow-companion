use super::*;
pub(super) mod capture;
pub(super) mod diff;
pub(super) mod loading;
pub(super) mod stream;
use image::{Image, sheet};

pub(super) const ORDER: [(&str, &str); 20] = [
    ("compendium:home", "populated"),
    ("compendium:item", "cold"),
    ("compendium:item", "populated"),
    ("compendium:npc", "populated"),
    ("compendium:recipe", "populated"),
    ("compendium:zone", "populated"),
    ("compendium:quest", "populated"),
    ("counter:front", "empty"),
    ("counter:front", "populated"),
    ("counter:sell", "empty"),
    ("counter:sell", "loading"),
    ("counter:sell", "populated"),
    ("counter:posts", "empty"),
    ("counter:posts", "populated"),
    ("mailbox:inbox", "empty"),
    ("mailbox:inbox", "populated"),
    ("errands:front", "empty"),
    ("errands:front", "active"),
    ("agent:chat", "transcript"),
    ("agent:panel", "live_v2"),
];
pub(super) const FILMS: [&str; 2] = ["sell_items_async", "agent_panel_stream"];

pub(super) fn command(cmd: &str, args: Vec<String>, root: Option<&Path>) -> Result<V> {
    let mut args = args.iter().map(String::as_str);
    let (mut out, mut before, mut after) = (None, None, None);
    let (mut list, mut identical) = (false, false);
    let mut options = capture::Options {
        size: "medium",
        mode: "controller",
        screens: None,
        cols: 4,
    };
    let mut scenario = None;
    let mut suite = None;
    let mut only = Vec::new();
    let mut compare = None;
    while let Some(arg) = args.next() {
        let mut value = || args.next().ok_or_else(|| format!("missing value for {arg}"));
        match arg {
            "--list" if cmd != "diff" => list = true,
            "--json" => {}
            "--out" => out = Some(Path::new(value()?)),
            "--before" if cmd == "diff" => before = Some(Path::new(value()?)),
            "--after" if cmd == "diff" => after = Some(Path::new(value()?)),
            "--include-identical" if cmd == "diff" => identical = true,
            "--scenario" if cmd == "filmstrip" => scenario = Some(value()?),
            "--suite" if cmd == "filmstrip" => suite = Some(value()?),
            "--only" if cmd == "filmstrip" => only.push(value()?),
            "--compare" if cmd == "filmstrip" => compare = Some(Path::new(value()?)),
            "--screens" if cmd == "storyboard" => options.screens = Some(value()?),
            "--cols" if cmd == "storyboard" => options.cols = value()?.parse()?,
            "--mode" if cmd != "diff" => options.mode = value()?,
            "--size" if cmd != "diff" => options.size = value()?,
            _ => return Err(format!("unknown {cmd} option {arg}").into()),
        }
    }
    if suite.is_some() && scenario.is_some() {
        return Err("choose a filmstrip suite or scenario".into());
    }
    if suite.is_none() && (!only.is_empty() || compare.is_some()) {
        return Err("--only and --compare require --suite".into());
    }
    if list {
        return Ok(match cmd {
            "storyboard" => json!({"storyboard":ORDER.map(|(screen,state)|json!({"screen":screen,"state":state}))}),
            "filmstrip" => json!({"filmstrips":FILMS,"suites":[loading::SUITE]}),
            _ => return Err("unknown list".into()),
        });
    }
    let out = out.ok_or("missing --out")?;
    fs::create_dir_all(out)?;
    let start = Instant::now();
    let mut report = if cmd == "diff" {
        diff::compare(
            before.ok_or("missing --before")?,
            after.ok_or("missing --after")?,
            out,
            identical,
        )?
    } else {
        let root = root.ok_or("set WOWSIM_ADDONS to the addon folder to load")?;
        if !matches!(options.mode, "controller" | "mouse")
            || !matches!(options.size, "small" | "medium" | "large")
            || options.cols == 0
        {
            return Err("expected controller or mouse, small/medium/large and positive --cols".into());
        }
        let mut report = match cmd {
            "storyboard" => options.storyboard(root, out)?,
            "filmstrip" => match suite {
                None => options.filmstrip(root, out, scenario.unwrap_or(FILMS[0]))?,
                Some(loading::SUITE) => loading::run(root, out, &options, &only, compare)?,
                Some(name) => return Err(format!("unknown suite {name}").into()),
            },
            _ => return Err("unknown visual command".into()),
        };
        report["mode"] = json!(options.mode);
        report["window_size"] = json!(options.size);
        report["total_wall_ms"] = json!(start.elapsed().as_secs_f64() * 1000.);
        report
    };
    let path = out.join(format!("{cmd}.json"));
    report["manifest_path"] = json!(path);
    report["out_dir"] = json!(out);
    fs::write(path, serde_json::to_vec_pretty(&report)?)?;
    Ok(report)
}

pub(super) fn print_summary(report: &V) {
    if let Some(names) = report["filmstrips"].as_array() {
        for name in names {
            println!("{}", name.as_str().unwrap());
        }
        return;
    }
    if let Some(list) = report["storyboard"].as_array() {
        for pair in list {
            println!(
                "{} [{}]",
                pair["screen"].as_str().unwrap(),
                pair["state"].as_str().unwrap()
            );
        }
        return;
    }
    if let Some(frames) = report["frames"].as_array() {
        for f in frames {
            println!(
                "[{}] {}   {:.2}% changed   SSIM {:.4}",
                f["status"].as_str().unwrap(),
                f["label"].as_str().unwrap(),
                100. * f["changed_ratio_prev"].as_f64().unwrap(),
                f["ssim_prev"].as_f64().unwrap()
            );
        }
    } else if let Some(entries) = report["entries"].as_array() {
        for e in entries {
            print!(
                "[{}] {} [{}]",
                e["status"].as_str().unwrap(),
                e["screen"].as_str().unwrap(),
                e["state"].as_str().unwrap()
            );
            if let Some(ssim) = e["ssim"].as_f64() {
                println!(
                    "   {:.2}% changed   SSIM {ssim:.4}",
                    100. * e["changed_ratio"].as_f64().unwrap()
                );
            } else {
                println!("   {} overlaps   {} overflows", e["overlap_count"], e["overflow_count"]);
            }
        }
    }
    for key in ["contact_sheet", "filmstrip_png", "diff_sheet", "manifest_path"] {
        if let Some(path) = report[key].as_str() {
            println!("{path}");
        }
    }
}
