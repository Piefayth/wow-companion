use super::*;
use crate::limits::LUA_FILE_BYTES;
use sha2::{Digest, Sha256};

#[test]
fn precompute() {
    let mut g = pack_world(17);
    g.projection();
    for source in ["EGLink", "DropTables", "Baseline"] {
        let dir = format!("Compendium_{source}");
        let toc = addon(&format!("{dir}/{dir}.toc"));
        let indices = toc
            .lines()
            .filter(|s| s.starts_with("Data_Index"))
            .collect::<Vec<_>>();
        assert_eq!(indices.len(), 1);
        if source == "Baseline" {
            let folder = Path::new(ROOT).join("addon").join(&dir);
            assert_eq!(
                wowsim_core::record::read_dir(&folder)
                    .unwrap()
                    .filter(|f| f
                        .as_ref()
                        .unwrap()
                        .file_name()
                        .to_str()
                        .unwrap()
                        .starts_with("Data_Index_"))
                    .count(),
                1
            );
            for file in toc.lines().filter(|s| s.ends_with(".lua")) {
                let data = wowsim_core::record::read(&folder.join(file)).unwrap();
                assert!(!data.contains(&b'\r') && data.len() < LUA_FILE_BYTES, "{file}");
            }
            g.toc(&dir);
        }
        let pack = format!("Compendium{source}");
        g.set("PACK_NAME", &json!(pack));
        let body = g.eval(include_str!("regenerate.lua"));
        let body = body.as_str().unwrap();
        assert_eq!(
            indices[0],
            format!(
                "Data_Index_{:.16}.lua",
                format!("{:x}", Sha256::digest(body))
            )
        );
        assert!(body.len() < LUA_FILE_BYTES);
        assert_eq!(addon(&format!("{dir}/{}", indices[0])), body);
        assert!(g.eval(include_str!("constants.lua")).as_u64().unwrap() < 131072);
    }
    g.fixture("compendium/demand");
}
#[test]
fn travel() {
    let mut g = empty();
    g.exec("cpu=WOWSIM_WALL_MS");
    g.fixture("compendium/travel");
    let mut g = Game::setup(Input::Journal(json!([]), 17), true);
    g.files("WowCompanion_Panels", "PanelBuild");
    g.fixture("compendium/evidence");
}
#[test]
fn eglink_gaps() {
    let mut g = pack_world(0);
    for gap in [
        include_str!("gap4.lua"),
        include_str!("gap6.lua"),
        include_str!("gap8.lua"),
    ] {
        assert_eq!(g.eval(gap), json!({}));
    }
    let mut g = pack_world(0);
    g.files("WowCompanion_Items", "Items Data");
    g.exec(
        "assert(not HarvestChecklist.Claims.BaselineHas()); HarvestChecklist.Claims.Generation()",
    );
    g.toc("Compendium_Baseline");
    g.fixture("compendium/baseline");
}
#[test]
fn spell_catalog() {
    let mut g = Game::new();
    g.files("Harvest_Checklist", "Spells");
    g.exec("assert(not HarvestChecklist.Spells.Has(1))");
    g.files("Harvest_Checklist", "Sources");
    for file in addon("Compendium_Spells/Compendium_Spells.toc")
        .lines()
        .filter(|s| s.ends_with(".lua"))
    {
        let source = addon(&format!("Compendium_Spells/{file}"));
        let constants =
            g.0.eval_json(
                include_str!("spell_chunk.lua"),
                &format!("@{file}"),
                &json!(source),
            )
            .unwrap();
        assert!(constants.as_u64().unwrap() < 262143, "{file}: {constants}");
    }
    g.exec("local p=CompendiumSpells.shipped assert(p.schema==1 and p.build and p.counts.total>0)");
    g.fixture("compendium/spell_catalog");
    g.fixture("compendium/spell_mine");
    g.exec("local n=0 HarvestChecklist.Spells.Each(function(_,_,_,seen) if seen then n=n+1 end end) assert(n==3)");
    g.fixture("compendium/spell_casters");
}
#[test]
fn optional_spell_packs() {
    for local_first in [true, false] {
        let mut g = empty();
        g.exec("CompendiumSpells={}");
        g.fixture("compendium/spell_search");
        if local_first {
            g.fixture("compendium/spell_mine");
            g.exec("assert(S.Has(1) and S.Get(1).name=='Spell #1' and S.Get(1).kinds==3 and #S.OfItem(100)==0)");
            g.fixture("compendium/spell_data");
        } else {
            g.fixture("compendium/spell_data");
            g.exec("assert(S.Has(1) and not S.Get(55) and #S.OfCreature(20)==0)");
            g.fixture("compendium/spell_mine");
        }
        g.fixture("compendium/spell_filters");
        g.files("Harvest_Checklist", "Spells Sources");
        g.exec(
            "assert(S==HarvestChecklist.Spells and S.Get(1).seen and S.PlayerCast(19049))
 CompendiumSpells.mine=nil
 local seen=0 S.Each(function(_,_,_,obs) if obs then seen=seen+1 end end)
 assert(not S.Get(4) and seen==0)
 CompendiumSpells.shipped=nil
 S.Each(function() error('stale catalog') end)",
        );
    }
}
#[test]
fn plate_contract() {
    empty().fixture("compendium/plate_contract")
}
#[test]
fn passes() {
    let mut g = empty();
    g.fixture("spatial");
    g.fixture("compendium/passes")
}
#[test]
fn drop_geography() {
    claimed().fixture("compendium/drop_geography")
}
#[test]
fn orgrimmar() {
    let mut g = maps::bookmap();
    for file in addon("Compendium_EGLink/Compendium_EGLink.toc")
        .lines()
        .filter(|f| f.starts_with("Data_Init_") || f.starts_with("Data_npc_"))
    {
        g.files("Compendium_EGLink", file.strip_suffix(".lua").unwrap());
    }
    g.fixture("compendium/orgrimmar");
}

#[test]
fn published_chunks() {
    use std::collections::BTreeSet;
    for pack in [
        "Compendium_Spells",
        "Compendium_DropTables",
        "Compendium_EGLink",
    ] {
        let dir = Path::new(ROOT).join("addon").join(pack);
        let manifest = addon(&format!("{pack}/{pack}.toc"));
        let mut listed = BTreeSet::new();
        for file in manifest.lines().filter_map(|line| {
            line.strip_prefix("## X-Data-License: ")
                .or_else(|| line.ends_with(".lua").then_some(line))
        }) {
            assert!(listed.insert(file.to_owned()), "{file}");
            let data = wowsim_core::record::read(&dir.join(file)).unwrap();
            let stem = Path::new(file).file_stem().unwrap().to_str().unwrap();
            if let Some((_, digest)) = stem.rsplit_once('_')
                && digest.len() == 16
            {
                assert_eq!(
                    digest,
                    &format!("{:x}", Sha256::digest(&data))[..16],
                    "{file}"
                );
            } else {
                assert!(
                    Regex::new(r"^Data(_[a-zA-Z]+\d+)?$")
                        .unwrap()
                        .is_match(stem),
                    "{file}"
                );
            }
            assert!(!data.is_empty());
        }
        assert!(!listed.is_empty());
        let present = wowsim_core::record::read_dir(dir)
            .unwrap()
            .map(|f| f.unwrap().file_name().into_string().unwrap())
            .filter(|f| f.ends_with(".lua") || f.starts_with("LICENSE-DATA_"))
            .collect::<BTreeSet<_>>();
        assert_eq!(listed, present);
    }
}
#[test]
fn eglink_records() {
    claimed().fixture("compendium/eglink_records");
}

#[test]
fn place_evidence() {
    empty().fixture("compendium/place_evidence");
}

#[test]
fn honor_vendors() {
    let mut g = pack_world(17);
    g.exec(
        r#"
local C = HarvestChecklist
local B, FX, Store, P, List = C.Book, C.BookIndex, C.BookStore, C.BookPlaces, C.BookListModel
C.Read()
for i = 1, 200 do TICK(0.05, true); if C.Ready() and Store.known() then break end end
assert(C.Ready() and Store.known())

-- Browse -> Services includes Honor vendors and opens the honor pick list.
local browse = List.of({ place = P.list("browse", nil, "Browse") })
local hasServices
for _, r in ipairs(browse.items) do if r.key == "browse:services" then hasServices = true end end
assert(hasServices, "Browse must include Services")

local services = List.of({ place = P.list("services", nil, "Services") })
local honorRow
for _, r in ipairs(services.items) do if r.key == "pick:honor" then honorRow = r end end
assert(honorRow and honorRow.name == "Honor vendors" and honorRow.dest.place.arg == "honor")
assert(honorRow.icon == C.BookFormat.NO_ICON, "expected NO_ICON fallback when currency icon is absent")
local oldCurrency = C_CurrencyInfo.GetCurrencyInfo
C_CurrencyInfo.GetCurrencyInfo = function(id)
    if id == Constants.CurrencyConsts.HONOR_CURRENCY_ID then return { name = "Honor", iconFileID = 1455894 } end
    return oldCurrency(id)
end
assert(FX.pickIcon(FX.pick("honor")) == 1455894, "expected live Honor currency icon")
C_CurrencyInfo.GetCurrencyInfo = oldCurrency

-- Real EGLink pack: Honor vendors (currency 1792) are listed; other currency/coin vendors are not.
local list = List.of({ place = P.list("pick", "honor", "Honor vendors") })
local found = {}
for _, r in ipairs(list.items) do if r.e and r.e.npc then found[r.e.npc] = true end end
for _, id in ipairs({ 12792, 12793, 14581 }) do
    assert(found[id], "expected EGLink honor vendor " .. id)
end
for _, id in ipairs({ 12796, 14828, 227853, 248197 }) do
    assert(not found[id], "unexpected non-honor vendor " .. id)
end

-- Harvest vendor records: live table currencies, journal-restored string currencies, non-honor, and unchecked.
local pick = assert(FX.pick("honor"))
local function check(npc, rows, want)
    local e = B.blank(npc)
    e.windows.merchant = 1
    if rows ~= nil then e.vendor = { rows = rows } end
    assert(FX.answers(e, pick) == want, ("npc %d: got %s want %s"):format(npc, FX.answers(e, pick), want))
end
check(900001, { { item = 1, currencies = { [1792] = 7500 } } }, "yes")
check(900002, { { item = 1, currencies = "1792*7500" } }, "yes")
check(900003, { { item = 1, currencies = "515*10+1792*500" } }, "yes")
check(900004, { { item = 1, currencies = "17920*10" } }, "no")
check(900005, { { item = 1, currencies = { [515] = 10 } } }, "no")
check(900006, { { item = 1, currencies = "" } }, "no")
check(900007, nil, "unchecked")
"#,
    );
}

#[test]
fn catalog_db2() {
    let mut g = Game::new();
    g.toc("Compendium_Spells");
    let build = g.eval("return CompendiumSpells.shipped.build");
    let build = build.as_str().unwrap();
    let mut rows = json!({});
    for row in db2(build, "SpellName") {
        rows[&row["ID"]] = json!([row["Name_lang"].trim(), 0, false, 0]);
    }
    for (file, [a, b]) in [
        ("SpellMisc", ["SchoolMask", "Attributes_0"]),
        ("SpellCooldowns", ["RecoveryTime", "CategoryRecoveryTime"]),
    ] {
        for row in db2(build, file) {
            if row["DifficultyID"] != "0" {
                continue;
            }
            let Some(entry) = rows.get_mut(&row["SpellID"]) else {
                continue;
            };
            let a = row[a].parse::<i64>().unwrap();
            let b = row[b].parse::<i64>().unwrap();
            if file == "SpellMisc" {
                entry[1] = json!(a);
                entry[2] = json!(b & 32 != 0);
            } else {
                entry[3] = json!(a.max(b))
            }
        }
    }
    g.set("DB2", &rows);
    g.exec(
        "local p=CompendiumSpells.shipped local n=0
 for id,row in pairs(p.spells) do
 local r=assert(DB2[tostring(id)],id)
 assert(row[1]==r[1] and #row[1]>0,id)
 assert((row[2].school or 0)==r[2] and (row[2].passive or false)==r[3],id)
 assert((row[2].cdMs or 0)==r[4],id)
 n=n+1
 end
 assert(n==p.counts.total)",
    );
}
