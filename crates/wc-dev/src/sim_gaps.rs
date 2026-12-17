//! Game APIs our handwritten addons read that WoWSim does not define: the addons' parsed
//! reads of names in the catalog (`docs/api-surface.tsv`) against the list WoWSim prints of
//! what it defines (`crates/wowsim-core/host_apis.txt`, `wowsim host-apis`, held current by
//! WoWSim's own test). `tools/sim_api_gaps_known.txt` lists the gaps; it only shrinks.
use crate::{
    Command,
    addons::Addons,
    bindings::{File, Kind},
    graph::{Graph, Set},
    lua::Analyses,
    ratchet, source,
};
use anyhow::{Context, Result};
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
};

const CATALOG_PATH: &str = "docs/api-surface.tsv";
const SIM_APIS_PATH: &str = "crates/wowsim-core/host_apis.txt";

pub type Catalog = BTreeMap<String, String>;

pub fn parse_catalog(tsv: &str) -> Catalog {
    let mut out = Catalog::new();
    for line in tsv.lines().skip(1) {
        let mut cols = line.split('\t');
        let Some(name) = cols.next().map(str::trim) else {
            continue;
        };
        if name.is_empty() || name.contains(':') {
            continue;
        }
        let tier = cols.next().unwrap_or("").trim().to_owned();
        out.insert(name.to_owned(), tier);
    }
    out
}

fn load_catalog() -> Result<Catalog> {
    let text = source::read(CATALOG_PATH).with_context(|| format!("reading {CATALOG_PATH}"))?;
    Ok(parse_catalog(&text))
}

fn resolve_links(links: &Graph, path: &str) -> Set {
    fn visit(links: &Graph, p: &str, seen: &mut Set, out: &mut Set) {
        let mut prefix = p;
        loop {
            if let Some(targets) = links.get(prefix) {
                if prefix.len() < p.len() || !prefix.contains('.') {
                    if seen.insert(prefix.into()) {
                        for q in targets {
                            visit(links, &format!("{q}{}", &p[prefix.len()..]), seen, out);
                        }
                        seen.remove(prefix);
                    }
                    return;
                }
            }
            let Some((parent, _)) = prefix.rsplit_once('.') else {
                break;
            };
            prefix = parent;
        }
        if !p.starts_with('$') {
            out.insert(p.into());
        }
    }
    let mut out = Set::new();
    visit(links, path, &mut Set::new(), &mut out);
    out
}

fn file_links(file: &File<'_>) -> Graph {
    let mut links = Graph::new();
    for (from, targets) in &file.links {
        for to in targets {
            if from != to && !to.starts_with("$p") {
                links.entry(from.clone()).or_default().insert(to.clone());
            }
        }
    }
    links
}

/// What WoWSim defines of the game's API, as WoWSim itself lists it.
fn load_sim_apis() -> Result<Set> {
    let text = source::read(SIM_APIS_PATH).with_context(|| format!("reading {SIM_APIS_PATH}"))?;
    Ok(text
        .lines()
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.starts_with('#'))
        .map(String::from)
        .collect())
}

/// Extract every catalog game API read by handwritten addon files.
pub fn collect_addon_calls(
    files: &[(&Path, &File<'_>)],
    catalog: &Catalog,
) -> BTreeMap<String, Set> {
    let mut called: BTreeMap<String, Set> = BTreeMap::new();
    for &(path, file) in files {
        let links = file_links(file);
        let display = path.to_string_lossy().replace('\\', "/");
        for a in &file.accesses {
            if a.kind != Kind::Read {
                continue;
            }
            for resolved in resolve_links(&links, &a.path) {
                if catalog.contains_key(&resolved) {
                    called.entry(resolved).or_default().insert(display.clone());
                }
            }
        }
    }
    called
}

pub fn run(cmd: &Command, addons: &Addons, parsed: &Analyses<'_>) -> Result<bool> {
    let catalog = load_catalog()?;
    let implemented = load_sim_apis()?;

    let mut files: Vec<(PathBuf, &File<'_>)> = Vec::new();
    for (name, addon) in &addons.parts {
        for (_, path) in addon.handwritten(name) {
            if let Some(file) = parsed.get(&path) {
                files.push((path, file));
            }
        }
    }
    let refs: Vec<(&Path, &File<'_>)> = files.iter().map(|(p, f)| (p.as_path(), *f)).collect();
    let called = collect_addon_calls(&refs, &catalog);

    let mut gaps = Set::new();
    for api in called.keys() {
        if !implemented.contains(api) {
            gaps.insert(api.clone());
        }
    }

    if let Command::SimApiGaps { list: true } = cmd {
        println!(
            "{} game APIs called by handwritten addons; {} implemented in WoWSim; {} gaps:",
            called.len(),
            called.len() - gaps.len(),
            gaps.len()
        );
        for api in &gaps {
            let tier = catalog.get(api).map_or("", String::as_str);
            let callers: Vec<&str> = called[api].iter().map(String::as_str).collect();
            println!("  {api:<48} [{tier:<12}] {}", callers.join(", "));
        }
        return Ok(true);
    }

    ratchet(
        "sim_api_gaps",
        &gaps,
        &format!(" ({} called, {} implemented)", called.len(), called.len() - gaps.len()),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{bindings, lexer};

    fn test_catalog() -> Catalog {
        parse_catalog(
            "name\ttier\tdocumented\tconditions\tsecret_args\tforever_uses\tblizzard_uses\tours\tsignature\n\
             GetTime\tread\tyes\t\t\t10\t10\t\tGetTime() -> time: number\n\
             C_Map.GetBestMapForUnit\tread\tyes\t\t\t10\t10\t\tC_Map.GetBestMapForUnit(unitToken: string)\n\
             C_Item.GetItemInfo\tread\tyes\t\t\t10\t10\t\tC_Item.GetItemInfo(item: number)\n\
             CopyTable\tblizzard-lua\tno\t\t\t10\t10\t\t\n\
             SimpleFrameAPI:SetScale\tread\tyes\t\t\t10\t10\t\tSimpleFrameAPI:SetScale(scale: number)\n",
        )
    }

    #[test]
    fn skips_methods_and_respects_local_shadowing() {
        let catalog = test_catalog();
        assert!(!catalog.contains_key("SimpleFrameAPI:SetScale"));

        let src = r#"
            local function GetTime() return 0 end
            local M = C_Map
            local x = GetTime() + M.GetBestMapForUnit("player")
            local y = CopyTable({})
        "#;
        let code = lexer::lex(src);
        let file = bindings::analyze(&code.tokens).unwrap();
        let called = collect_addon_calls(&[(Path::new("addon/Test/A.lua"), &file)], &catalog);
        assert!(!called.contains_key("GetTime"), "shadowed local must not register as game API");
        assert!(called.contains_key("C_Map.GetBestMapForUnit"));
        assert!(called.contains_key("CopyTable"));
        assert!(!called.contains_key("C_Item.GetItemInfo"));
    }
}
