use super::*;
use std::{fs, io, path::Path, rc::Rc};
#[path = "../shared/journal.rs"]
mod verified;
#[test]
fn digest() {
    let mut g = model();
    let mut r = Random::new(20261216);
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
        let sum = bytes.iter().fold(u64::from(root.unwrap_or(1)), |n, &b| {
            (n * 65599 + u64::from(b)) % 4294967291
        });
        let offsets = (1..=size)
            .step_by(4096)
            .map(|i| (i + 4095).min(size).to_string())
            .collect::<Vec<_>>()
            .join(",");
        assert_eq!(got, json!([sum, offsets]), "{size}")
    }
}

#[test]
fn journal_queries() -> io::Result<()> {
    let tmp = Temp::new("journal");
    let root = &tmp.0;
    let save = root.join("synthetic.lua");
    let first = "0 session time=10 install=A schema=31 start=login\n1 level 41\n2 count";
    let second = "0 session time=20 install=A schema=31 start=chunk\n3 level 42\n4 count";
    let m=model().call("local m={install='A',generation='g1',cut=0,bytes=0,roots={}} for i,text in ipairs(...) do M.Commit(m,i,#text,M.Digest(text)) end return m",&json!([first,second]));
    let put = |generation: &str, corrupt: u64, pruned: bool| {
        let head = if pruned {
            "[2]=".into()
        } else {
            format!("{first:?},")
        };
        fs::write(&save,format!(r#"HarvestDB={{["install"]="A",["seq"]=2,["chunks"]={{{head}{second:?}}},["manifest"]={{["install"]="A",["generation"]="{generation}",["cut"]=2,["bytes"]={},["root"]={},["roots"]={{{},{}}}}}}}"#,m["bytes"],m["root"],m["roots"][0].as_u64().unwrap()+corrupt,m["root"])).unwrap()
    };

    put("G", 0, false);
    let mut j = Index::default();
    let refresh = |j: &mut Index| j.refresh(&save, root);
    assert!(refresh(&mut j)?);
    let last = j.last("level");
    assert_eq!(last["at"], 23);
    assert!(!refresh(&mut j)?);
    assert!(Rc::ptr_eq(&last, &j.last("level offer")));
    let older = root.join("1.txt");
    fs::write(root.join("2.txt"), second)?;
    refresh(&mut j)?;
    assert!(Rc::ptr_eq(&last, &j.last("level")));
    assert_eq!(j.journal.copied_through(), 0);
    put("G", 0, true);
    assert!(refresh(&mut j).is_err());
    fs::write(&older, first)?;
    refresh(&mut j)?;
    assert!(Rc::ptr_eq(&last, &j.last("level")));
    assert_eq!(j.journal.copied_through(), 2);
    assert_eq!(j.keys(), [1, 2]);
    let snap = root.join("snap");
    fs::create_dir(&snap)?;
    let a = snap.join("1.txt");
    let b = snap.join("2.txt");
    fs::write(&a, first)?;

    assert_eq!(j.prefix(&[&a])?, BTreeMap::from([(1, first)]));
    fs::write(&b, first)?;
    assert!(j.prefix(&[&b]).is_err());
    assert!(j.prefix(&[&a, &b]).is_err());
    fs::write(&older, first.replace("41", "40"))?;
    assert!(refresh(&mut j).is_err());
    fs::write(&older, first)?;
    put("G", 0, false);
    refresh(&mut j)?;
    assert!(Rc::ptr_eq(&last, &j.last("level")));
    fs::write(&older, first.replace("41", "40"))?;
    assert!(refresh(&mut j).is_err());
    fs::write(&older, first)?;
    let tail = root.join("3.txt");
    fs::write(&tail, second)?;
    assert!(refresh(&mut j).is_err());
    fs::remove_file(tail)?;
    put("G", 1, false);
    assert!(refresh(&mut j).is_err());
    put("H", 0, false);
    refresh(&mut j)?;

    assert_eq!(j.journal.generation(), "H");
    assert!(!Rc::ptr_eq(&last, &j.last("level")));
    fs::write(root.join("0.txt"), "0 session start=carried time=1")?;
    refresh(&mut j)?;
    assert_eq!(j.keys(), [0, 1, 2]);
    fs::write(&save, "HarvestDB={}")?;
    refresh(&mut j)?;
    assert!(j.keys().is_empty());
    let chunk = "0 session schema=31 install=A time=1\n1 container 42 - - - 1\n1 trainer 42 1 2 3 0 - -/10/1/2/available/99,-/2/1/2/available/98,99/4/1/2/available/- 4 3\n3 unit plate 42 99";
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

    assert!(walked(array(&walk), &BTreeMap::from([(1, (1000., 500.))])).contains("on foot 5.0 yd"));
    let requests = b"[\"rates\"]\n[\"trainers\"]\n[\"check\"]\n[\"bad-action\"]\n[\"trainers\",\"98\"]\n";

    let mut out = vec![];
    serve(&BTreeMap::from([(3, chunk)]), &requests[..], &mut out)?;
    let replies = String::from_utf8(out)
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str::<(i32, String)>(l).unwrap())
        .collect::<Vec<_>>();
    assert_eq!(
        replies.iter().map(|r| r.0).collect::<Vec<_>>(),
        [0, 0, 0, 1, 0],
        "{replies:?}"
    );
    assert!(replies[0].1.contains("1 busy") && replies[0].1.contains("0 item trials, 0 coin trials"));
    for word in ["item 99", "item 98", "spell 99", "10 training points"] {
        assert!(replies[1].1.contains(word));
    }
    assert!(replies[2].1.contains("chunk 3 line 4") && !replies[4].1.contains("item 99"));

    Ok(())
}

#[derive(Default)]
struct Index {
    journal: verified::Journal,
    rows: BTreeMap<u32, Vec<Rc<Value>>>,
}

impl Index {
    fn refresh(&mut self, save: &Path, dir: &Path) -> io::Result<bool> {
        let prev = self.journal.generation().to_owned();
        let old = self.journal.chunks().clone();
        if !self.journal.refresh(save, dir)? {
            return Ok(false);
        }
        self.rows
            .retain(|n, _| prev == self.journal.generation() && old.get(n) == self.journal.chunks().get(n));
        for (&n, s) in self.journal.chunks() {
            self.rows
                .entry(n)
                .or_insert_with(|| records(&[s]).into_iter().map(Rc::new).collect());
        }
        Ok(true)
    }
    fn last(&self, kinds: &str) -> Rc<Value> {
        self.rows
            .values()
            .flatten()
            .rev()
            .find(|r| kind(r) == "session" || kinds.split_whitespace().any(|k| kind(r) == k))
            .unwrap()
            .clone()
    }
    fn keys(&self) -> Vec<u32> {
        self.rows.keys().copied().collect()
    }
    fn prefix(&self, paths: &[&Path]) -> io::Result<BTreeMap<u32, &str>> {
        paths
            .iter()
            .zip(1..)
            .map(|(path, n)| {
                let text = wowsim_core::record::read_to_string(path)?;
                let expected = self.journal.chunks().get(&n);
                if path.file_stem().unwrap() != n.to_string().as_str() || expected != Some(&text) {
                    return Err(io::Error::other("archive conflict or gap"));
                }
                Ok((n, expected.unwrap().as_str()))
            })
            .collect()
    }
}
fn serve(
    chunks: &BTreeMap<u32, &str>,
    input: impl io::BufRead,
    mut output: impl io::Write,
) -> io::Result<()> {
    let rows = records(&chunks.values().collect::<Vec<_>>());
    for line in input.lines() {
        let args: Vec<String> = serde_json::from_str(&line?)?;
        let only = args.get(1).map(|s| s.parse::<u64>().unwrap());
        let mut text = String::new();
        let mut status = 0;
        match args[0].as_str() {
            "rates" => {
                for (id, t) in facts(&rows).containers {
                    text += &format!(
                        "item {id} {} busy, {} item trials, {} coin trials\n",
                        t.busy, t.items, t.coins
                    );
                }
            }
            "trainers" => {
                for r in rows.iter().filter(|r| kind(r) == "trainer") {
                    for row in array(&r["rows"]) {
                        if let Some(id) = only
                            && r["npc"] != id
                            && row["item"] != id
                            && row["spell"] != id
                        {
                            continue;
                        }
                        let service = if row["spell"].is_null() { "item" } else { "spell" };
                        let unit = if r["type"] == 3 {
                            "training points"
                        } else {
                            "copper"
                        };
                        text += &format!("{service} {} {} {unit}\n", row[service], row["cost"]);
                    }
                }
            }
            "check" => {
                for (n, chunk) in chunks {
                    for (i, reason) in impossible(&records(&[chunk])) {
                        text += &format!("chunk {n} line {} {reason}\n", i + 1);
                    }
                }
            }
            _ => {
                status = 1;
                text = "unknown action".into()
            }
        }
        writeln!(output, "{}", json!([status, text]))?;
    }
    Ok(())
}
