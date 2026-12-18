use super::*;

#[test]
fn digest() {
    let mut g = model();
    let mut r = Random::new(20261216);
    with_tools(|py| {
        let h = py.import("harvest")?;
        for size in (0..40).chain(4088..4104).chain([8192, 8199, 12289]) {
            let bytes = (0..size).map(|_| r.below(256) as u8).collect::<Vec<_>>();
            let high = r.int(1, 4294967290);
            let root = r.pick(&[None, Some(1), Some(high)]);
            let got = g.call(
                r#"
 local v=...
 local text,at={},{}
 for i,b in ipairs(v.bytes) do text[i]=string.char(b) end
 local sum=M.Digest(table.concat(text),v.root,function(n) at[#at+1]=n end)
 return {sum,table.concat(at,',')}"#,
                &json!({"bytes":bytes,"root":root}),
            );
            let sum = h
                .call_method1("digest", (PyBytes::new(py, &bytes), root.unwrap_or(1)))?
                .extract::<u32>()?;
            let offsets = (1..=size)
                .step_by(4096)
                .map(|i| (i + 4095).min(size).to_string())
                .collect::<Vec<_>>()
                .join(",");
            assert_eq!(got, json!([sum, offsets]), "{size}")
        }
        Ok(())
    })
}

#[test]
fn journal_queries() {
    with_tools(|py| {
        let h = py.import("harvest")?;
        let saves = py.import("saves")?;
        let tmp = Temp::new("journal");
        let root = &tmp.0;
        let save = root.join("synthetic.lua");
        let first = "0 session time=10 install=A schema=31 start=login\n1 level 41\n2 count";
        let second = "0 session time=20 install=A schema=31 start=chunk\n3 level 42\n4 count";
        let m = manifest(&mut model(), &[first.into(), second.into()]);
        let put = |generation: &str, corrupt: u64, pruned: bool| {
            let head = if pruned {
                "[2]=".into()
            } else {
                format!("{first:?},")
            };
            fs::write(&save,format!(r#"HarvestDB={{["install"]="A",["seq"]=2,["chunks"]={{{head}{second:?}}},["manifest"]={{["install"]="A",["generation"]="{generation}",["cut"]=2,["bytes"]={},["root"]={},["roots"]={{{},{}}}}}}}"#,m["bytes"],m["root"],m["roots"][0].as_u64().unwrap()+corrupt,m["root"])).unwrap()
        };
        let _newest = patch(
            &saves,
            "newest",
            &constant(py, py.import("pathlib")?.call_method1("Path", (&save,))?)?,
        )?;
        let _store = patch(
            &h,
            "store",
            &constant(py, py.import("pathlib")?.call_method1("Path", (root,))?)?,
        )?;
        put("G", 0, false);
        let j = h.call_method0("Journal")?;
        let refresh = || j.call_method0("refresh");
        let reject = || assert!(refresh().unwrap_err().is_instance_of::<PyValueError>(py));
        let level = |what: &str| j.call_method1("select", (what,))?.get_item(-1);
        let keys = || {
            j.getattr("chunks")?
                .call_method0("keys")?
                .try_iter()?
                .map(|v| v?.extract::<u32>())
                .collect::<PyResult<Vec<_>>>()
        };
        refresh()?;
        let last = level("level")?;
        assert!(last.get_item("at")?.eq(23)?);
        {
            let _variables = patch(&saves, "variables", py.None().bind(py))?;
            let _parse = patch(&h, "parse_line", py.None().bind(py))?;
            refresh()?;
            assert!(level("level offer")?.is(&last));
        }
        let older = root.join("1.txt");
        let later = root.join("2.txt");
        fs::write(later, second)?;
        refresh()?;
        assert!(level("level")?.is(&last) && j.getattr("copied_through")?.eq(0)?);
        put("G", 0, true);
        reject();
        fs::write(&older, first)?;
        refresh()?;
        assert!(level("level")?.is(&last) && j.getattr("copied_through")?.eq(2)?);
        assert_eq!(keys()?, [1, 2]);
        let snap = root.join("snap");
        fs::create_dir(&snap)?;
        let a = snap.join("1.txt");
        let b = snap.join("2.txt");
        fs::write(&a, first)?;
        let a = py.import("pathlib")?.call_method1("Path", (a,))?;
        let prefix = |paths| h.call_method1("archive_prefix", (paths, j.getattr("chunks")?, "A"));
        assert!(prefix(vec![a.clone()])?.eq(BTreeMap::from([(1, first)]))?);
        fs::write(&b, first)?;
        let b = py.import("pathlib")?.call_method1("Path", (b,))?;
        for paths in [vec![b.clone()], vec![a, b]] {
            assert!(
                prefix(paths)
                    .unwrap_err()
                    .is_instance_of::<PyValueError>(py)
            );
        }
        fs::write(&older, first.replace("41", "40"))?;
        reject();
        fs::write(&older, first)?;
        put("G", 0, false);
        refresh()?;
        assert!(level("level")?.is(&last));
        fs::write(&older, first.replace("41", "40"))?;
        reject();
        fs::write(&older, first)?;
        let tail = root.join("3.txt");
        fs::write(&tail, second)?;
        reject();
        fs::remove_file(tail)?;
        put("G", 1, false);
        reject();
        put("H", 0, false);
        refresh()?;
        assert!(
            j.getattr("prefix")?.get_item("generation")?.eq("H")? && !level("level")?.is(&last)
        );
        fs::write(root.join("0.txt"), "0 session start=carried time=1")?;
        refresh()?;
        assert_eq!(keys()?, [0, 1, 2]);
        fs::write(save, "HarvestDB={}")?;
        refresh()?;
        assert!(keys()?.is_empty());
        let db = PyDict::new(py);
        db.set_item("install", "A")?;
        db.set_item("schema", 31)?;
        j.setattr("db", db)?;
        j.setattr("chunks",BTreeMap::from([(3,"0 session schema=31 install=A time=1\n1 container 42 - - - 1\n1 trainer 42 1 2 3 0 - -/10/1/2/available/99,-/2/1/2/available/98,99/4/1/2/available/- 4 3\n3 unit plate 42 99")]))?;
        let io = py.import("io")?;
        let sys = py.import("sys")?;
        let point = json!({"kind":"at","map":1,"x":0,"y":0,"as":null});
        let mut next = point.clone();
        next["x"] = json!(3);
        next["y"] = json!(8);
        let mut taxi = point.clone();
        taxi["x"] = json!(10);
        taxi["as"] = json!("taxi");
        let mut end = point.clone();
        end["y"] = json!(30);
        let walk = json!([point,{"kind":"session","start":"chunk"},next,taxi,end]);
        {
            let _yards = patch(
                &h,
                "map_yards",
                &constant(py, BTreeMap::from([(1, (1000, 500))]))?,
            )?;
            let out = io.call_method0("StringIO")?;
            let _stdout = patch(&sys, "stdout", &out)?;
            h.call_method1(
                "print_path",
                (py.import("json")?
                    .call_method1("loads", (walk.to_string(),))?,),
            )?;
            assert!(out.call_method0("getvalue")?.contains("on foot 5.0 yd")?);
        }
        let requests =
            b"[\"rates\"]\n[\"trainers\"]\n[\"check\"]\n[\"bad-action\"]\n[\"trainers\",\"98\"]\n";
        let input = io.call_method1(
            "TextIOWrapper",
            (io.call_method1("BytesIO", (PyBytes::new(py, requests),))?,),
        )?;
        let out = io.call_method0("StringIO")?;
        let _stdin = patch(&sys, "stdin", &input)?;
        let _stdout = patch(&sys, "stdout", &out)?;
        let _refresh = patch(&j, "refresh", &constant(py, py.None())?)?;
        h.call_method1("serve", (&j,))?;
        let replies = out
            .call_method0("getvalue")?
            .extract::<String>()?
            .lines()
            .map(|line| serde_json::from_str::<(i32, String)>(line).unwrap())
            .collect::<Vec<_>>();
        assert_eq!(
            replies.iter().map(|r| r.0).collect::<Vec<_>>(),
            [0, 0, 0, 1, 0],
            "{replies:?}"
        );
        assert!(
            replies[0].1.contains("1 busy")
                && replies[0].1.contains("0 item trials, 0 coin trials")
        );
        for word in ["item 99", "item 98", "spell 99", "10 training points"] {
            assert!(replies[1].1.contains(word));
        }
        assert!(replies[2].1.contains("chunk 3 line 4") && !replies[4].1.contains("item 99"));
        Ok(())
    })
}
