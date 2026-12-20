use super::*;

fn normalize(v: &mut Value) {
    match v {
        Value::Object(m) if m.is_empty() => *v = json!([]),
        Value::Object(m) => m.values_mut().for_each(normalize),
        Value::Array(a) => a.iter_mut().for_each(normalize),
        Value::Number(n) if n.is_f64() => {
            *v = json!(
                format!("{:.4}", n.as_f64().unwrap())
                    .parse::<f64>()
                    .unwrap()
            )
        }
        _ => (),
    }
}
fn compare(path: &str, expected: &Value, actual: &Value) {
    match (expected, actual) {
        (Value::Array(a), Value::Array(b)) => {
            assert_eq!(a.len(), b.len(), "{path}");
            for (i, (x, y)) in a.iter().zip(b).enumerate() {
                compare(&format!("{path}[{i}]"), x, y)
            }
        }
        (Value::Object(a), Value::Object(b)) => {
            assert!(
                a.keys().eq(b.keys()),
                "{path}: expected {:?}, got {:?}",
                a.keys(),
                b.keys()
            );
            for (k, x) in a {
                compare(&format!("{path}.{k}"), x, &b[k])
            }
        }
        _ => assert_eq!(expected, actual, "{path}"),
    }
}
fn result(g: &mut Game, key: &str) -> Value {
    let mut actual = g.eval(&format!("return {key}"));
    normalize(&mut actual);
    actual
}
static GOLDEN: LazyLock<Value> =
    LazyLock::new(|| serde_json::from_str(include_str!("golden.json")).unwrap());
#[test]
fn fixture() {
    let mut g = Game::setup(Input::Planted, false);
    g.fixture("errands");
    g.files("WowCompanion_Items", "Items");
    g.files("WowCompanion_Errands", "Route");
    g.fixture("fixture");
    g.reindex();
    g.exec("reindex('CompendiumBaseline')");
    g.fixture("settle");
    let mut queries = vec![];
    let mut add = |q| {
        if !queries.contains(&q) {
            queries.push(q)
        }
    };
    for key in [
        "vendor",
        "repair",
        "mailbox",
        "bank",
        "flight",
        "inn",
        "auction",
        "stable",
        "class",
        "profession",
        "pet",
        "riding",
        "reagent",
        "general",
        "food",
        "trainer",
        "guildBanker",
        "barber",
        "blackMarketAuctioneer",
        "transmogrifier",
        "itemUpgrade",
        "voidStorage",
        "arcaneReforger",
        "innkeeper",
        "merchant",
        "auctioneer",
        "flight master",
        "stable master",
        "guild bank",
        "banker",
        "warband bank",
        "black market",
        "spirit healer",
        "battlemaster",
        "transmog",
        "reagents",
        "general goods",
        "food and drink",
        "class trainer",
        "profession trainer",
        "pet trainer",
        "riding trainer",
    ] {
        add(key);
        for n in 1..key.len() {
            add(&key[..n])
        }
    }
    for q in [
        "ank",
        "end",
        "pair",
        "rain",
        "mail",
        "box",
        "ight",
        "tab",
        "ding",
        "guild",
        "vault",
        "ban",
        "vend",
        "rep",
        "train",
        "inn",
        "auc",
        "fligh",
        "stab",
        "rid",
        "barb",
        "mog",
        "void",
        "reforg",
        "upgr",
        "reag",
        "gen",
        "ood",
        "prof",
        "clas",
        "trainer:165",
        "trainer:356",
        "trainer:185",
        "trainer:999",
        "",
        "nonexistent_role",
    ] {
        add(q)
    }
    assert_eq!(GOLDEN["role_query_count"], queries.len());
    assert_eq!(GOLDEN["schema_version"], 1);
    g.set("ROLE_QUERIES", &json!(queries));
    g.fixture("roles");
    compare("fixture", &GOLDEN["fixture"], &result(&mut g, "RESULT"));
}
#[test]
fn real_packs() {
    let mut g = Game::setup(Input::Packs, false);
    for pack in [
        "Compendium_Baseline",
        "WowCompanion_Items",
        "Compendium_Spells",
    ] {
        g.toc(pack)
    }
    g.exec("useClock()");
    g.exec(&format!(
        "local a={{}}\n{}\nLIVE_PLACE_RESOLVE=resolve LIVE_PLACE_ARGS=a",
        read("src/mcp/live/place.lua")
    ));
    g.fixture("real_packs");
    assert_eq!(g.eval("return GC_DIFFS"), json!({}));
    compare(
        "real_packs",
        &GOLDEN["real_packs"],
        &result(&mut g, "PACKS_RESULT"),
    );
}

fn newest(accounts: &Path, name: &str) -> Option<Vec<u8>> {
    let mut saves = vec![];
    if wowsim_core::record::is_dir(&accounts) {
        for dir in wowsim_core::record::read_dir(accounts).unwrap() {
            let p = dir.unwrap().path().join("SavedVariables").join(name);
            if wowsim_core::record::try_exists(&p).unwrap() {
                saves.push((wowsim_core::record::metadata(&p).unwrap().modified().unwrap(), p))
            }
        }
    }
    saves.sort_unstable();
    let (time, p) = saves.pop()?;
    assert!(
        saves.last().is_none_or(|(t, _)| t != &time),
        "ambiguous {name} saves"
    );
    Some(wowsim_core::record::read(p).unwrap())
}

fn load_save(g: &mut Game, bytes: &[u8], name: &str) {
    let src = std::str::from_utf8(bytes)
        .unwrap()
        .trim_start_matches('\u{feff}');
    g.set("SAVE", &json!(src));
    g.exec(&format!("local env={{}} setfenv(assert(loadstring(SAVE,'@{name}')),env)() SAVE=nil for k,v in pairs(env) do _G[k]=v end"));
}

fn publish(path: &Path, bytes: &[u8]) {
    let tmp = path.with_extension(format!("{}.tmp", std::process::id()));
    fs::write(&tmp, bytes).unwrap();
    let result = wowsim_core::record::hard_link(&tmp, path);
    fs::remove_file(tmp).unwrap();
    if let Err(err) = result {
        assert_eq!(err.kind(), std::io::ErrorKind::AlreadyExists)
    }
}

fn checkpoint(home: &Path, harvest: &[u8], dir: &Path) -> Vec<u8> {
    let mut key = blake3::Hasher::new();
    key.update(harvest);
    for file in [
        "Harvest/Model",
        "WowCompanion/Background",
        "WowCompanion/Startup",
        "Harvest_Checklist/Harvest_Checklist",
    ] {
        let ext = if file.ends_with("Harvest_Checklist") {
            "toc"
        } else {
            "lua"
        };
        key.update(addon(&format!("{file}.{ext}")).as_bytes());
    }
    for file in addon("Harvest_Checklist/Harvest_Checklist.toc")
        .lines()
        .map(str::trim)
        .filter(|s| s.ends_with(".lua"))
    {
        key.update(addon(&format!("Harvest_Checklist/{file}")).as_bytes());
    }
    for source in [
        include_str!("checkpoint.lua"),
        include_str!("game.lua"),
        include_str!("../../src/bin/archive/verify.lua"),
    ] {
        key.update(source.as_bytes());
    }
    let path = dir.join(format!("saves-cp-{}.lua", key.finalize().to_hex()));
    if wowsim_core::record::try_exists(&path).unwrap() {
        return wowsim_core::record::read(path).unwrap();
    }

    let mut g = Game::setup(Input::Checkpoint, false);
    load_save(&mut g, harvest, "Harvest.lua");
    let id = g.eval("return HarvestDB.install");
    let id = id.as_str().unwrap();
    assert!(Regex::new("^[a-zA-Z0-9_-]+$").unwrap().is_match(id));
    let dir = home.join("harvest").join(id);
    g.exec("copies={}");
    if wowsim_core::record::is_dir(&dir) {
        for file in wowsim_core::record::read_dir(dir).unwrap() {
            let p = file.unwrap().path();
            if p.extension().is_none_or(|x| x != "txt") {
                continue;
            }
            let stem = p.file_stem().unwrap().to_str().unwrap();
            if !stem.bytes().all(|x| x.is_ascii_digit()) {
                continue;
            }
            let n = stem.parse::<u32>().unwrap();
            assert_eq!(stem, n.to_string());
            g.set(
                &format!("copies[{n}]"),
                &json!(wowsim_core::record::read_to_string(p).unwrap()),
            );
        }
    }
    g.exec(&format!("for i,v in pairs(copies) do assert(i<=HarvestDB.seq and (not HarvestDB.chunks[i] or HarvestDB.chunks[i]==v),'conflicting archive chunk '..i) end
 local function verify(...)\n{}\nend
 HarvestDB.chunks=verify(HarvestDB,copies,HarvestDB.seq).chunks copies=nil",include_str!("../../src/bin/archive/verify.lua")));
    g.fixture("checkpoint");
    let cp = g.eval("return CP_LUA");
    let bytes = cp.as_str().unwrap().as_bytes();
    publish(&path, bytes);
    bytes.to_vec()
}

fn characterization_cache_dir() -> std::path::PathBuf {
    let system_drive = std::env::var("SYSTEMDRIVE").unwrap_or_else(|_| "C:".into());
    if let Some(drive) = Path::new(ROOT).to_str().and_then(|s| s.get(..2))
        && drive.as_bytes()[1] == b':'
        && !drive.eq_ignore_ascii_case(system_drive.trim())
    {
        return std::path::PathBuf::from(format!("{drive}\\wc-cache\\compendium-characterization"));
    }
    std::env::temp_dir().join("compendium-characterization")
}

#[test]
fn personal() {
    use sha2::{Digest, Sha256};
    let Some(home) = wow_companion_settings::dir() else {
        return;
    };
    let settings = home.join("settings.toml");
    if !wowsim_core::record::try_exists(&settings).unwrap() {
        return;
    }
    let text = wowsim_core::record::read_to_string(settings).unwrap();
    let Some(m) = Regex::new(r#"(?m)^addons\s*=\s*"(.*)""#)
        .unwrap()
        .captures(&text)
    else {
        return;
    };
    let addons = m[1].replace("\\\\", "\\").replace("\\\"", "\"");
    let accounts = Path::new(&addons)
        .ancestors()
        .nth(2)
        .unwrap()
        .join("WTF/Account");
    let Some(harvest) = newest(&accounts, "Harvest.lua") else {
        return;
    };
    let loot = newest(&accounts, "WowCompanion_Loot.lua");
    let mut hash = Sha256::new();
    for (name, bytes) in [
        ("Harvest.lua", Some(&harvest)),
        ("WowCompanion_Loot.lua", loot.as_ref()),
    ] {
        if let Some(b) = bytes {
            hash.update(name);
            hash.update([0]);
            hash.update(Sha256::digest(b))
        }
    }
    let id = format!("{:x}", hash.finalize());
    let dir = characterization_cache_dir();
    let path = dir.join(format!("saves-golden-v3-{}.json", &id[..24]));
    fs::create_dir_all(&dir).unwrap();
    let cp = checkpoint(&home, &harvest, &dir);
    let mut g = Game::setup(Input::Packs, false);
    for pack in ["Compendium_Baseline", "WowCompanion_Items"] {
        g.toc(pack)
    }
    load_save(&mut g, &harvest, "Harvest.lua");
    load_save(&mut g, &cp, "checkpoint.lua");
    if let Some(bytes) = loot {
        load_save(&mut g, &bytes, "WowCompanion_Loot.lua")
    }
    g.set(
        "SAVES_CORPUS",
        &json!([
            "a",
            "ba",
            "ban",
            "bank",
            "rep",
            "repair",
            "repairs",
            "vend",
            "vendor",
            "inn",
            "innkeeper",
            "auc",
            "auction",
            "mail",
            "mailbox",
            "flight",
            "trainer",
            "riding",
            "guild",
            "guild bank",
            "quest",
            "copper",
            "linen",
            "potion",
            "stone",
        ]),
    );
    g.fixture("personal");
    let actual = result(&mut g, "SAVES_RESULT");
    assert!(actual["census"]["npcs"].as_u64().unwrap() > 0);
    assert_eq!(
        actual["search"]
            .as_object()
            .map_or_else(|| actual["search"].as_array().unwrap().len(), |v| v.len()),
        25
    );
    if !wowsim_core::record::try_exists(&path).unwrap() {
        publish(&path, &serde_json::to_vec_pretty(&actual).unwrap());
    }
    let expected = serde_json::from_slice(&wowsim_core::record::read(path).unwrap()).unwrap();
    compare("personal", &expected, &actual);
}
