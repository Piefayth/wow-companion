use super::super::world;
use super::*;
use std::{collections::BTreeSet, process::Command};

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
fn pruned_journal() {
    offline(|py| {
        let (_tmp, root) = temp(py)?;
        let h = py.import("harvest")?;
        let game = py.import("game")?;
        let _client = patch(&game, "client", &constant(py, &root)?)?;
        let accounts = root.join("WTF/Account");
        let first = accounts.join("First/SavedVariables");
        let second = accounts.join("Second/SavedVariables");
        fs::create_dir_all(&first)?;
        fs::create_dir_all(&second)?;
        let link = "WowCompanion_Link.lua";
        fs::write(first.join(link), "")?;
        fs::hard_link(first.join(link), second.join(link))?;
        let err = h
            .getattr("saves")?
            .call_method1("newest", ("WowCompanion_Link",))
            .unwrap_err();
        assert!(
            err.is_instance_of::<pyo3::exceptions::PyValueError>(py)
                && err.to_string().contains("ambiguous account")
        );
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
        let _store = patch(&h, "store", &constant(py, &archive)?)?;
        let journal = h.call_method0("Journal")?;
        journal.call_method0("refresh")?;
        let values = journal.getattr("chunks")?.call_method0("values")?;
        assert_eq!(
            value(&py.get_type::<PyList>().call1((values,))?)?,
            f["chunks"]
        );
        assert_eq!(journal.getattr("copied_through")?.extract::<u32>()?, 2);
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
        Ok(())
    })
}
