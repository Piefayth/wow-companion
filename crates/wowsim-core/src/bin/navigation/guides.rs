use super::*;

#[derive(clap::Args)]
pub(super) struct Services {
    #[arg(long)]
    journal: bool,
    #[arg(long, conflicts_with = "cities")]
    guides: Option<PathBuf>,
    #[arg(long)]
    cities: bool,
}
#[derive(clap::Args)]
pub(super) struct Audit {
    #[arg(long)]
    journal: bool,
    #[arg(long)]
    csv: Option<PathBuf>,
    #[arg(long)]
    compare: Option<PathBuf>,
}

fn chunks(s: &mut Simulator, pack: &str, prefix: &str) -> Result<()> {
    for file in installation::files(&offline::addon().join(pack))? {
        if file
            .file_name()
            .unwrap()
            .to_string_lossy()
            .starts_with(prefix)
            && file.extension().is_some_and(|e| e == "lua")
        {
            s.exec_file(&file)?;
        }
    }
    Ok(())
}

fn runtime(journal: bool) -> Result<Simulator> {
    let mut s = arrow::runner(60., None)?;
    s.exec("Harvest={} CompendiumEGLink={npc={},flight={}} HarvestChecklist={BookFormat={TRAINER={}}} WC.Perf.Wrap=function(_,fn) return fn end")?;
    for name in [
        "Harvest/Model",
        "Harvest_Checklist/Grid",
        "Harvest_Checklist/Sources",
        "Harvest_Checklist/Places",
        "Harvest_Checklist/Claims",
        "Harvest_Checklist/Book",
        "Harvest_Checklist/Find",
        "Harvest_Checklist/BookIndex",
    ] {
        arrow::file(&mut s, &format!("{name}.lua"))?;
    }
    for prefix in ["Data_npc_", "Data_flight_"] {
        chunks(&mut s, "Compendium_EGLink", prefix)?;
    }
    s.exec_named(
        concat!(
            include_str!("reader.lua"),
            "\n",
            include_str!("service.lua")
        ),
        "@service",
    )?;
    let build = "1.60.1.71346";
    let mut art = BTreeMap::new();
    for r in table(build, "UiMapXMapArt")? {
        if r["PhaseID"] == "0" {
            art.insert(
                r["UiMapID"].parse::<u64>()?,
                r["UiMapArtID"].parse::<u64>()?,
            );
        }
    }
    let mut maps = json!({});
    for (id, m) in regions(build)? {
        if matches!(m.c, 0 | 1 | 2991) && m.width > 0. && m.height > 0. {
            maps[id.to_string()] = json!([m.c, art.get(&id), m.north, m.west, m.width, m.height]);
        }
    }
    s.call_chunk_json(
        "for id,m in pairs(...) do maps[tonumber(id)]=m end",
        "@regions",
        &maps,
    )?;
    if journal {
        observations(|r| Ok(s.call_chunk_json("read(...)", "@journal", r)?))?;
    }
    Ok(s)
}

pub(super) fn services(opt: Services) -> Result<()> {
    let mut s = runtime(opt.journal)?;
    if let Some(path) = opt.guides {
        let guides: Vec<V> = serde_json::from_slice(&fs::read(path)?)?;
        for g in guides {
            let out=s.eval_json(r#"local id,map,x,y,role,name=unpack(...) assert(map==1456)
                local pin=goal(id,map,x,y,role)
                return {id,name,role,pin.surfaces and "3D" or "map",run(WC.Travel.Data.transfers[4171].stops[1],pin)}"#,"@guide",&g)?;
            println!("{out}");
        }
    } else {
        let mut data = s.eval_json(
            if opt.cities {
                "return cities()"
            } else {
                "return flights()"
            },
            "@service",
            &V::Null,
        )?;
        let rows = data.as_array_mut().ok_or("missing service rows")?;
        rows.sort_by_key(|r| (r[0].as_u64(), r[1].as_u64()));
        if opt.cities {
            for city in [1456, 1454, 1458] {
                let mut counts = BTreeMap::new();
                for r in rows.iter().filter(|r| r[1] == city) {
                    let status = r[4].as_str().unwrap();
                    *counts.entry(status).or_insert(0) += 1;
                    if status != "reachable" {
                        println!("{r}")
                    }
                }
                println!("{city} {counts:?}")
            }
        } else {
            for r in rows.iter().filter(|r| r[3] != "walk") {
                println!("{r}")
            }
            println!(
                "{} flight NPC/map pairs, {} endpoint walks",
                rows.len(),
                rows.iter().filter(|r| r[3] == "walk").count()
            );
        }
    }
    Ok(())
}

const HEADER: [&str; 9] = [
    "npc", "name", "map", "role", "source", "status", "evidence", "east_yd", "south_yd",
];
type Row = [String; 9];

fn inventory(s: &mut Simulator) -> Result<Vec<Row>> {
    arrow::file(s, "Compendium_DropTables/Data.lua")?;
    chunks(s, "Compendium_DropTables", "Data_mob")?;
    s.exec_named(include_str!("guides.lua"), "@guides")?;
    for name in [
        "Compendium_Places/Data.lua",
        "Harvest_Checklist/Fused.lua",
        "Harvest_Checklist/BookStore.lua",
    ] {
        arrow::file(s, name)?;
    }
    s.exec_named(include_str!("bind.lua"), "@bind")?;
    for name in [
        "Harvest_Checklist/Provide.lua",
        "WowCompanion/Aim.lua",
        "WowCompanion_Panels/PanelBuild.lua",
    ] {
        arrow::file(s, name)?;
    }
    s.exec_named(include_str!("audit.lua"), "@audit")?;
    let cases = s.eval_json("return census()", "@census", &V::Null)?;
    let mut rows = vec![];
    for case in cases.as_array().ok_or("empty NPC census")? {
        let result = s
            .eval_json("return inspect(unpack(...))", "@inspect", case)
            .map_err(|e| format!("npc {} map {}: {e}", case[0], case[1]))?;
        for r in result.as_array().ok_or("invalid NPC report")? {
            rows.push(std::array::from_fn(|i| field(&r[i])));
        }
    }
    Ok(rows)
}

fn changes(prior: &[Row], rows: &[Row]) -> Result<BTreeMap<Vec<String>, usize>> {
    let checks = |data: &[Row]| {
        let mut counts = [BTreeMap::new(), BTreeMap::new()];
        for r in data.iter().filter(|r| !r[6].is_empty()) {
            let mut add = |i: usize, k| {
                *counts[i]
                    .entry(
                        [0, 2, 3, 7, 8, k]
                            .iter()
                            .map(|&j| r[j].clone())
                            .collect::<Vec<_>>(),
                    )
                    .or_insert(0usize) += 1
            };
            add(usize::from(r[5] != "reachable"), 5);
            if r[6] == "3D" {
                add(0, 6)
            }
        }
        counts
    };
    let [passed, failed] = checks(prior);
    if passed.is_empty() {
        return Err("no successful controls in previous audit".into());
    }
    let [now, bad] = checks(rows);
    let mut out = BTreeMap::new();
    for (a, b) in [(passed, now), (bad, failed)] {
        for (key, n) in a {
            let prev = b.get(&key).copied().unwrap_or_default();
            if n > prev {
                *out.entry(key).or_default() += n - prev
            }
        }
    }
    Ok(out)
}

pub(super) fn audit(opt: Audit) -> Result<()> {
    let rows = inventory(&mut runtime(opt.journal)?)?;
    let mut counts = BTreeMap::new();
    for r in &rows {
        *counts.entry((&r[3], &r[5])).or_insert(0) += 1
    }
    for ((role, status), n) in counts {
        println!("{role} {status} {n}")
    }
    let mut failed = false;
    if let Some(path) = opt.compare {
        if opt
            .csv
            .as_ref()
            .is_some_and(|p| p.exists() && p.canonicalize().ok() == path.canonicalize().ok())
        {
            return Err("keep prior CSV separate".into());
        }
        let mut csv = csv::Reader::from_path(path)?;
        if !csv.headers()?.iter().eq(HEADER) {
            return Err("expected guide audit CSV".into());
        }
        let prior: Vec<Row> = csv.deserialize().collect::<csv::Result<_>>()?;
        for (k, n) in changes(&prior, &rows)? {
            println!("review {} {n}", k.join(" "));
            failed = true
        }
    }
    if let Some(path) = opt.csv {
        let mut out = csv::Writer::from_path(path)?;
        out.write_record(HEADER)?;
        for r in rows {
            out.write_record(r)?;
        }
        out.flush()?;
    }
    if failed {
        return Err("guide coverage changed".into());
    }
    Ok(())
}

#[test]
fn thunder_bluff() -> Result<()> {
    runtime(false)?.exec_named(include_str!("thunder_bluff.lua"), "@thunder_bluff")?;
    Ok(())
}

#[test]
fn npc_guides() -> Result<()> {
    let mut sim = runtime(false)?;
    let flights = sim.eval_json("return flights()", "@flights", &V::Null)?;
    let flights = flights.as_array().unwrap();
    assert!(!flights.is_empty());
    for r in flights {
        assert_eq!(r[3], "walk", "{r}")
    }
    sim.exec_named(include_str!("test_guides.lua"), "@test_guides")?;
    let rows = inventory(&mut sim)?;
    sim.exec("coverage()")?;
    let tested: std::collections::BTreeSet<_> = rows
        .iter()
        .filter(|r| r[3] == "flight" && r[6] == "3D")
        .map(|r| (r[0].clone(), r[2].clone()))
        .collect();
    for r in flights {
        assert!(tested.contains(&(field(&r[0]), field(&r[1]))), "{r}")
    }
    Ok(())
}

#[test]
fn guide_compare() -> Result<()> {
    let good = [
        "1",
        "A",
        "1",
        "bank",
        "personal",
        "reachable",
        "3D",
        "1.0",
        "2.0",
    ]
    .map(String::from);
    let edge = [
        "1", "A", "1", "bank", "personal", "boundary", "XY", "1.0", "2.0",
    ]
    .map(String::from);
    let prior = [good.clone(), edge.clone()];
    assert!(changes(&prior, &[edge.clone(), good.clone()])?.is_empty());
    assert!(changes(&prior, &[good.clone(), good])?.is_empty());
    assert_eq!(changes(&prior, &[edge.clone(), edge.clone()])?.len(), 3);
    assert_eq!(changes(&prior, &[edge])?.len(), 2);
    Ok(())
}
