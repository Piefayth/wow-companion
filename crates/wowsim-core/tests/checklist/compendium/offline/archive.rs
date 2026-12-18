use super::*;
use std::{collections::BTreeSet, path::PathBuf, process::Command};

fn paths(dir: &Path) -> BTreeSet<PathBuf> {
    let mut all = BTreeSet::new();
    for entry in fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            all.extend(paths(&path))
        }
        all.insert(path);
    }
    all
}

fn compare(cold: &str, archive: &str) {
    let mut g = world(0, &[]);
    g.exec(cold);
    g.exec(archive);
    g.exec(include_str!("archive_items.lua"));
}

#[test]
fn pruned_journal() -> std::io::Result<()> {
    let root = std::env::temp_dir().join(format!("wc-pruned-journal-{}", std::process::id()));
    fs::create_dir(&root)?;
    let first = root.join("WTF/Account/First/SavedVariables");
    fs::create_dir_all(&first)?;
    let mut g = Game::journal_world(&Input::Planted, "");
    g.fixture("literal");
    let f = g.eval(include_str!("archive_chunks.lua"));
    let chunks = f["chunks"].as_array().unwrap();
    let manifest = f["manifest"].as_str().unwrap();
    let save = f["save"].as_str().unwrap();
    let build = f["build"].as_str().unwrap();
    let make = |chunks: &[Value]| {
        let mut g = world(20261214, chunks);
        g.exec(manifest);
        g
    };
    let cold = |rows: &[Value]| {
        let mut g = make(rows);
        g.exec("C.Read() finish()");
        if rows.len() == 3 {
            g.exec(include_str!("archive_full.lua"))
        }
        g.eval("return SAVE_LITERAL(HarvestChecklistDB.checkpoint)")
            .as_str()
            .unwrap()
            .to_owned()
    };
    let expected = cold(chunks);
    let prefix = cold(&chunks[..2]);
    let archive = root.join("harvest/A");
    let addons = root.join("AddOns");
    let target = addons.join("Harvest_Archive");
    let old = target.join("Init.lua");
    let sv = first.join("Harvest.lua");
    fs::create_dir_all(&target)?;
    fs::create_dir_all(&archive)?;
    fs::write(&old, "HarvestArchiveDB={format=18}")?;
    fs::write(&sv, save)?;
    for (i, text) in chunks[..2].iter().enumerate() {
        fs::write(
            archive.join(format!("{}.txt", i + 1)),
            text.as_str().unwrap(),
        )?;
    }
    let gd = root.join("gamedata").join(build);
    fs::create_dir_all(&gd)?;
    fs::write(
        gd.join("UiMap.csv"),
        "Name_lang,ID,ParentUiMapID,Type\nTest Zone,7,1,3\n",
    )?;
    fs::write(
        gd.join("UiMapAssignment.csv"),
        "UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_3,Region_4,UiMapID,OrderIndex,MapID\n0,0,1,1,0,0,260,380,7,0,0\n",
    )?;
    let run = |mode: &str, ok: bool| {
        let out = Command::new(env!("CARGO_BIN_EXE_wowsim"))
            .args(["harvest-archive", mode])
            .arg(&root)
            .arg(&addons)
            .arg(&sv)
            .arg(build)
            .env("WOWSIM_ADDONS", Path::new(ROOT).join("addon"))
            .output()
            .unwrap();
        assert_eq!(out.status.success(), ok, "{out:?}");
        String::from_utf8(if ok { out.stdout } else { out.stderr }).unwrap()
    };
    let listed = paths(&root);
    assert!(run("status", true).contains("copied_through=2"));
    assert_eq!(paths(&root), listed);
    let first = archive.join("1.txt");
    let planted = chunks[0].as_str().unwrap();
    fs::write(&first, planted.replace("character=c1", "character=c2"))?;
    assert!(run("build", false).contains("digest mismatch") && old.is_file());
    fs::write(first, planted)?;
    assert!(run("build", true).contains("cut=2,"));
    assert!(!old.exists());
    assert_eq!(fs::read_to_string(&sv)?, save);
    assert!(!fs::read_to_string(target.join("Harvest_Archive.toc"))?.contains("LoadOnDemand"));
    let body = fs::read_to_string(target.join("Archive.lua"))?;
    compare(
        &format!("HarvestChecklistDB={{checkpoint={prefix}}}"),
        &body,
    );
    g.exec(save);
    g.set(
        "copies",
        &json!([
            fs::read_to_string(archive.join("1.txt"))?,
            fs::read_to_string(archive.join("2.txt"))?
        ]),
    );
    let verified = g.eval(&format!(
        "local function verify(...)\n{}\nend return verify(HarvestDB,copies,HarvestDB.seq).chunks",
        include_str!("../../../../src/bin/archive/verify.lua")
    ));
    assert_eq!(verified, f["chunks"]);
    for (n, exp) in [(2, prefix), (3, expected)] {
        let mut g = make(&[]);
        g.exec(&body);
        g.exec(&format!("HarvestDB.seq={n} EXPECTED={exp}"));
        if n == 3 {
            g.exec(save)
        }
        g.exec(include_str!("archive_replay.lua"));
    }
    let mut g = make(&[]);
    g.exec(save);
    g.exec(include_str!("archive_missing.lua"));
    fs::remove_dir_all(root)
}
