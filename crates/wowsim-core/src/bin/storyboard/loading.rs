use super::*;
use regex::Regex;

pub const SUITE: &str = "compendium_loading";
const NAMES: [&str; 7] = [
    "01_cold_home",
    "02_cold_zone_list",
    "03_cold_item_cache",
    "04_cold_npc",
    "05_cold_recipe",
    "06_cold_quest",
    "07_find_search",
];
fn rows(v: &V) -> &[V] {
    v.as_array().map(Vec::as_slice).unwrap_or_default()
}
pub fn rules(frames: &[V], home: bool) -> Vec<&'static str> {
    let mut rules = vec![];
    let first = &frames[0];
    let last = frames.last().unwrap();
    let stuck = last["bar_shown"] == true
        && (last["ui_waiting"] == true
            || Regex::new(r"(^|[^\d.])0%")
                .unwrap()
                .is_match(last["bar_text"].as_str().unwrap_or_default()));
    let waiting = rows(&last["placeholder_texts"]).iter().any(|text| {
        let low = text.as_str().unwrap().to_lowercase();
        ["working out", "building the search", "reading records"]
            .iter()
            .any(|s| low.contains(s))
    });
    let visible = rows(&last["visible_texts"]);
    if stuck
        || waiting
        || visible
            .iter()
            .any(|s| matches!(s.as_str().unwrap().trim(), "…" | "..."))
    {
        rules.push("loading.no_settled_loading_leak");
    }
    let positions = rows(&first["row_ys"])
        .iter()
        .filter_map(|r| {
            let name = r["name"].as_str()?;
            (!name.trim().is_empty()).then_some((name, r["y"].as_f64()?))
        })
        .collect::<BTreeMap<_, _>>();
    if rows(&last["row_ys"]).iter().any(|r| {
        positions
            .get(r["name"].as_str().unwrap())
            .is_some_and(|y| (r["y"].as_f64().unwrap() - y).abs() > 8.)
    }) {
        rules.push("loading.no_cross_frame_row_jump");
    }
    let early = rows(&first["visible_texts"]);
    if !home
        && early.iter().any(|s| s == "Search")
        && early.iter().any(|s| s == "Close")
        && !early.iter().rev().take(6).any(|s| s == "Home")
    {
        rules.push("loading.no_stale_home_footer");
    }
    let raw = Regex::new(r"\b(?:Map|Area|Faction)\s+\d+\b").unwrap();
    if visible.iter().any(|text| {
        let s = text.as_str().unwrap().trim();
        raw.is_match(s) || s.starts_with(", …") || s.starts_with(", ...")
    }) {
        rules.push("loading.no_raw_internal_ids");
    }
    rules
}
fn capture(s: &mut Session, name: &str, out: &Path) -> Result<V> {
    let home = matches!(name, "01_cold_home" | "07_find_search");
    if matches!(name, "03_cold_item_cache" | "07_find_search") {
        s.run_until_settled(1. / 60., 600)?;
    }
    if name == "03_cold_item_cache" {
        s.sim.exec("EvictItem(13468)")?;
    }
    s.sim.exec("WC.Companion.ShowTab('Compendium')")?;
    s.sim.exec(match name {
        "01_cold_home"|"07_find_search"=>"WC.Companion.Open('compendium',HarvestChecklist.BookPlaces.home())",
        "02_cold_zone_list"=>"WC.Companion.Open('compendium',HarvestChecklist.BookPlaces.list('zone',1454,'Orgrimmar'))",
        "03_cold_item_cache"=>"WC.Companion.Open('thing','item:13468')",
        "04_cold_npc"=>"WC.Companion.Open('thing','npc:11737')",
        "05_cold_recipe"=>"WC.Companion.Open('thing','recipe:10621')",
        "06_cold_quest"=>"WC.Companion.Open('thing','quest:8318')",
        _=>return Err("unknown compendium page".into())
    })?;
    if name == "07_find_search" {
        s.sim.exec("HarvestChecklist.BookIndex.search('lotus')")?;
    }
    let mut frames = vec![];
    let mut images = vec![];
    let mut snap = |s: &mut Session, dt, count| -> Result<()> {
        s.tick(dt, count)?;
        let mut frame = s
            .sim
            .eval_json(include_str!("loading.lua"), "@loading", &V::Null)?;
        let (render, image) = s.render(1, Some(40.), None)?;
        frame["non_blank_coverage"] = render["non_blank_coverage"].clone();
        images.push(image.unwrap());
        frames.push(frame);
        Ok(())
    };
    snap(s, 0.016, 1)?;
    match name {
        "01_cold_home" => {
            snap(s, 0.05, 2)?;
            snap(s, 0.05, 12)?;
            s.run_until_settled(1. / 60., 600)?;
            snap(s, 1. / 60., 0)?;
        }
        "03_cold_item_cache" => {
            snap(s, 0.1, 6)?;
            s.sim.exec("CacheItem(13468) FIRE('GET_ITEM_INFO_RECEIVED',13468,true) FIRE('TOOLTIP_DATA_UPDATE',1)")?;
            snap(s, 0.05, 8)?;
            snap(s, 0.1, 10)?;
        }
        "07_find_search" => {
            for n in [2, 7, 30] {
                snap(s, 0.05, n)?;
            }
            s.wait_until(
                0.05,
                600,
                "return not HarvestChecklist.BookStore.finding()",
            )?;
            snap(s, 0.05, 0)?;
        }
        _ => {
            let zone = name == "02_cold_zone_list";
            let npc = name == "04_cold_npc";
            snap(s, 0.05, if zone || npc { 4 } else { 5 })?;
            if npc {
                snap(s, 0.05, 12)?;
            }
            s.run_until_settled(1. / 60., 600)?;
            snap(s, 0.05, 0)?;
        }
    }
    let path = out.join(format!("{name}.png"));
    let cells = images
        .iter()
        .enumerate()
        .map(|(i, img)| (format!("{name}  t{i}"), Some(img)))
        .collect::<Vec<_>>();
    sheet(&path, 2, &cells)?;
    let violations = rules(&frames, home)
        .into_iter()
        .map(|rule| json!({"rule":rule,"screen":name,"severity":"error"}))
        .collect::<Vec<_>>();
    Ok(json!({"name":name,"frames":frames,"filmstrip_png":path,"violations":violations}))
}
pub(crate) fn run(
    root: &Path,
    out: &Path,
    opts: &capture::Options,
    only: &[&str],
    compare: Option<&Path>,
) -> Result<V> {
    if let Some(bad) = only.iter().find(|n| !NAMES.contains(n)) {
        return Err(format!("unknown scenario {bad}").into());
    }
    let pack = pack::Pack::load(root, &[])?;
    let mut scenarios = vec![];
    for name in NAMES {
        if !only.is_empty() && !only.contains(&name) {
            continue;
        }
        scenarios.push(with_session(&pack, |s| {
            wowsim_core::offline::public_player(s.sim)?;
            s.run(&json!({"op":"boot"}))?;
            s.run(&json!({"op":"size","size":opts.size}))?;
            s.run(&json!({"op":"mode","mode":opts.mode}))?;
            capture(s, name, out)
        })?);
    }
    let after = total(&scenarios)?;
    let mut report =
        json!({"suite":SUITE,"ok":after==0,"total_violations":after,"scenarios":scenarios});
    if let Some(path) = compare {
        report["comparison"] = comparison(path, &scenarios)?;
    }
    Ok(report)
}
fn total(scenarios: &[V]) -> Result<usize> {
    scenarios.iter().try_fold(0, |n, s| {
        Ok(n + s["violations"]
            .as_array()
            .ok_or("missing violations")?
            .len())
    })
}
pub fn comparison(path: &Path, scenarios: &[V]) -> Result<V> {
    let after = total(scenarios)?;
    let old: V = serde_json::from_slice(&wowsim_core::record::read(path)?)?;
    let mut full = 0;
    let mut before = 0;
    let mut unrun = vec![];
    for row in old["scenarios"].as_array().ok_or("missing scenarios")? {
        let n = row["violations"]
            .as_array()
            .ok_or("missing violations")?
            .len();
        full += n;
        if scenarios.iter().any(|s| s["name"] == row["name"]) {
            before += n
        } else {
            unrun.push(&row["name"])
        }
    }
    Ok(
        json!({"before_total":before,"before_full_total":full,"after_total":after,"improved":after<before,"all_clear":after==0&&unrun.is_empty(),"unrun_before_scenarios":unrun}),
    )
}
