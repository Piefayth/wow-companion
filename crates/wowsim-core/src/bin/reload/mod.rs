use super::*;
use clap::Parser;
use installation::files;
use wowsim_core::offline::reload::{self, catalogue};

#[derive(Parser)]
#[command(name = "wowsim load-all")]
struct Options {
    /// Use the checked-in Harvest fixture and no installed files.
    #[arg(long,conflicts_with_all=["repo","character"])]
    fixture: bool,
    /// Overlay the checkout on the installed addons.
    #[arg(long)]
    repo: bool,
    #[arg(long)]
    character: Option<String>,
    #[arg(long)]
    all: bool,
    #[arg(long, default_value_t = 3600)]
    frames: u64,
    #[arg(long,num_args=0..=1,default_missing_value="home",value_parser=["nearby","home"])]
    open: Option<String>,
    #[arg(long)]
    search: Option<String>,
    #[arg(long)]
    thing: Option<String>,
    #[arg(long)]
    heat: bool,
    #[arg(long,num_args=0..)]
    again: Option<Vec<String>>,
    #[arg(long)]
    keep: Vec<String>,
}

fn character(who: Option<&str>) -> Result<(PathBuf, PathBuf)> {
    let mut newest = None;
    for account in files(&installation::accounts()?)?
        .into_iter()
        .filter(|p| p.is_dir())
    {
        for realm in files(&account)?.into_iter().filter(|p| p.is_dir()) {
            for dir in files(&realm)? {
                let saves = dir.join("SavedVariables");
                if !saves.is_dir() {
                    continue;
                }
                if let Some(who) = who {
                    if dir.file_name().is_some_and(|n| n == who) {
                        return Ok((account, dir));
                    }
                    continue;
                }
                for file in files(&saves)?
                    .into_iter()
                    .filter(|p| p.extension().is_some_and(|e| e == "lua"))
                {
                    let mtime = file.metadata()?.modified()?;
                    if newest.as_ref().is_none_or(|(time, _)| mtime > *time) {
                        newest = Some((mtime, (account.clone(), dir.clone())))
                    }
                }
            }
        }
    }
    newest
        .map(|p| p.1)
        .ok_or("no matching character in WTF/Account".into())
}

fn maps(build: &str) -> Result<V> {
    let dir = wow_companion_settings::dir()
        .ok_or("missing settings directory")?
        .join("gamedata")
        .join(build);
    let mut data = json!({});
    for (id, m) in installation::load_maps(&dir)? {
        let mut entry = json!({"name":m.name,"parent":m.parent,"type":m.kind});
        if let Some((instance, [left, right, bottom, top])) = m.bounds {
            entry["inst"] = json!(instance);
            entry["left"] = json!(left);
            entry["right"] = json!(right);
            entry["bottom"] = json!(bottom);
            entry["top"] = json!(top);
        }
        data[id.to_string()] = entry;
    }
    Ok(data)
}

const KEPT: &str = "target/load_all";
fn installed(opt: &Options, root: &Path, config: &mut V) -> Result<V> {
    let (account, dir) = character(opt.character.as_deref())?;
    let who = dir.file_name().unwrap().to_string_lossy();
    let (player, realm) = who.split_once('-').ok_or("expected Character-Realm")?;
    let build = installation::build()?;
    let (version, number) = build.rsplit_once('.').ok_or("invalid client build")?;
    config["version"] = json!(version);
    config["build"] = json!(number);
    config["player"] = json!(player);
    config["realm"] = json!(realm);
    config["maps"] = maps(&build).unwrap_or_else(|e| {
        eprintln!("no client map tables: {e}");
        json!({})
    });
    let folder = installation::addons()?;
    let mut specs = catalogue(&folder)?;
    for spec in specs.as_object_mut().unwrap().values_mut() {
        spec["root"] = json!(folder)
    }
    if opt.repo || opt.again.is_some() {
        for (name, spec) in catalogue(root)?.as_object().unwrap() {
            if !specs[name].is_null() || spec["meta"]["Group"] == "WowCompanion" {
                specs[name] = spec.clone();
                specs[name]["ours"] = json!(true);
                specs[name]["generated"] = json!(folder);
            }
        }
    }
    let enabled = dir.join("AddOns.txt");
    if enabled.is_file() {
        for line in fs::read_to_string(enabled)?.lines() {
            if let Some((name, state)) = line.trim().split_once(':') {
                if !specs[name].is_null() {
                    specs[name]["enabled"] = json!(state.trim() == "enabled")
                }
            }
        }
    }
    for (name, spec) in specs.as_object_mut().unwrap() {
        let mut saves = vec![];
        let file = format!("{name}.lua");
        for (scope, base, key) in [
            ("account", &account, "SavedVariables"),
            ("character", &dir, "SavedVariablesPerCharacter"),
        ] {
            if spec["meta"][key].is_null() {
                continue;
            }
            let kept = Path::new(KEPT).join(&file);
            let path = if opt.keep.contains(name) && kept.is_file() {
                kept
            } else {
                base.join("SavedVariables").join(&file)
            };
            if path.is_file() {
                saves.push(json!({"scope":scope,"path":path}))
            }
        }
        spec["saves"] = json!(saves);
    }
    Ok(specs)
}

pub(super) fn run(args: impl Iterator<Item = String>) -> Result<()> {
    let opt = Options::parse_from(std::iter::once("load-all".to_string()).chain(args));
    let root = Path::new("addon").canonicalize()?;
    let only = opt.again.as_ref().map(|names| {
        names
            .iter()
            .map(|n| n.replace('\\', "/").trim_start_matches("addon/").to_owned())
            .collect::<Vec<_>>()
    });
    let mut config = json!({"root":root,"installed":!opt.fixture,"all":opt.all,"frames":opt.frames,"report":true,
        "player":"Kaelor","realm":"Nightslayer","version":"1.60.1","build":"0","open":opt.open,
        "search":opt.search,"thing":opt.thing,"heat":opt.heat,"again":only});
    if config["open"].is_null() && (opt.search.is_some() || opt.thing.is_some()) {
        config["open"] = json!("home")
    }
    let specs = if opt.fixture {
        let mut specs = catalogue(&root)?;
        for spec in specs.as_object_mut().unwrap().values_mut() {
            spec["ours"] = json!(true)
        }
        specs
    } else {
        installed(&opt, &root, &mut config)?
    };
    let start = Instant::now();
    let (mut sim, metrics) = reload::run(specs, &config, reload::client_names)?;
    println!(
        "{} frames in {:.2}s, heap {:.1} MiB, {} instructions, peak {} per frame, {} per handler",
        opt.frames,
        start.elapsed().as_secs_f64(),
        metrics["heapKB"].as_f64().unwrap() / 1024.,
        metrics["frames"],
        metrics["peak_frame"],
        metrics["peak_handler"]
    );
    for (k, v) in metrics.as_object().unwrap() {
        if k.starts_with("errors ") {
            println!(
                "{k} {}",
                v[0].as_str()
                    .unwrap_or_default()
                    .lines()
                    .next()
                    .unwrap_or_default()
            )
        } else if k.starts_with("map frame ") || k == "dependency" {
            println!("{k} {v}")
        }
    }
    let report = Path::new("target/load_all/metrics.json");
    fs::create_dir_all(KEPT)?;
    fs::write(report, serde_json::to_vec_pretty(&metrics)?)?;
    println!("{}", report.display());
    for name in opt.keep {
        if !root.join(&name).join(format!("{name}.toc")).is_file()
            || Path::new(&name)
                .file_name()
                .is_none_or(|n| n != name.as_str())
        {
            return Err(format!("unknown addon {name}").into());
        }
        let names=sim.eval_json(r#"local spec=assert(Specs[...]) local names={}
            for _,key in ipairs({"SavedVariables","SavedVariablesPerCharacter"}) do
                for n in (spec.meta[key] or ""):gmatch("[%w_]+") do if _G[n]~=nil then names[#names+1]=n end end
            end return names"#,"@keep",&json!(name))?;
        let text = sim.eval_json(include_str!("../latency/save.lua"), "@save", &names)?;
        fs::write(
            Path::new(KEPT).join(format!("{name}.lua")),
            text.as_str().ok_or("invalid save")?,
        )?;
    }
    if let Some(only) = only {
        let result = &metrics["again"];
        let broken = result["broken"].as_object();
        let mut lines = vec![];
        for kind in ["refused", "broken"] {
            for (path, why) in result[kind].as_object().into_iter().flatten() {
                let line = format!("{path}: {}\n", why.as_str().unwrap());
                print!("{line}");
                lines.push(line);
            }
        }
        println!("{} files checked", result["files"]);
        if only.is_empty() {
            lines.sort();
            let header = "# What wow-companion dev-load refuses (src/dev_load.rs), each with why. Written by\n# wowsim load-all --again (a whole run), never by hand.\n";
            wow_companion_settings::replace_file(
                "tools/dev_load_refused.txt",
                format!("{header}{}", lines.concat()).as_bytes(),
            )?;
        }
        if broken.is_some_and(|b| !b.is_empty()) {
            return Err("files failed their second load".into());
        }
    }
    Ok(())
}
