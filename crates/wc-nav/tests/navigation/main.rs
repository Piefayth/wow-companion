#[macro_use]
extern crate wc_tickets;

use anyhow::Result;
use fastrand::Rng;
use mlua::{Function, Lua, ObjectLike, Table};
use std::path::Path;
use wc_nav::{harness::install_kept, places::lua_runtime};

mod crown;
mod plan;
mod route;

fn game(files: &[&str]) -> Result<Lua> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap();
    let lua = lua_runtime()?;
    install_kept(&lua, root)?;
    lua.load("WC={} Harvest={}").exec()?;
    for file in files {
        lua.load(root.join("addon").join(format!("{file}.lua"))).exec()?;
    }
    Ok(lua)
}

#[derive(Debug, PartialEq)]
struct Crumb(String, Option<usize>, Option<String>);

fn crumbs(t: &Table) -> mlua::Result<Vec<Crumb>> {
    t.sequence_values::<Table>()
        .map(|c| {
            let c = c?;
            let place = c.get::<Option<Table>>("place")?;
            Ok(Crumb(
                c.get("text")?,
                c.get("at")?,
                place.map(|p| p.get("id")).transpose()?,
            ))
        })
        .collect()
}
#[derive(Default)]
struct Entry {
    name: String,
    path: Vec<String>,
    memory: Option<(Option<String>, Option<String>, usize, usize)>,
}

#[test]
fn breadcrumbs() -> Result<()> {
    let lua = game(&["WowCompanion/Nav"])?;
    let n = lua.globals().get::<Table>("WC")?.get::<Table>("Nav")?;
    let name = lua.load("return function(p) return p.id end").eval::<Function>()?;
    let fits: Function = lua.load(r#"
        return function(room)
            return function(words)
                local width=0
                for _,s in ipairs(words) do width=width+#s+3 end
                return width<=room
            end
        end
    "#).eval()?;
    let place = |id: &str| lua.create_table_from([("id", id)]);
    let mut rng = Rng::with_seed(71346);
    for run in 0..300 {
        let nav: Table = n.call_function("New", place("home")?)?;
        let mut model = vec![Entry {
            name: "home".into(),
            ..Entry::default()
        }];
        for step in 0..rng.usize(1..60) {
            match rng.usize(0..100) {
                0..50 => {
                    let id = format!("p{}", rng.usize(0..12));
                    let mut path = Vec::new();
                    let mut how = None;
                    if rng.usize(0..5) < 2 {
                        path.push("home".into());
                        for _ in 0..rng.usize(0..3) {
                            let q = loop {
                                let q = format!("p{}", rng.usize(0..12));
                                if q != id {
                                    break q;
                                }
                            };
                            if !path.contains(&q) {
                                path.push(q)
                            }
                        }
                        if rng.usize(0..5) == 0 {
                            path.push(format!("words{}", rng.usize(0..3)))
                        }
                        let h = lua.create_table()?;
                        let p = lua.create_table()?;
                        for q in &path {
                            if q.starts_with("words") {
                                p.push(q.as_str())?
                            } else {
                                p.push(place(q)?)?
                            }
                        }
                        h.set("path", p)?;
                        h.set("across", true)?;
                        how = Some(h);
                    }
                    let e: Table = nav.call_method("Push", (place(&id)?, how))?;
                    if let Some(i) = model.iter().position(|e| e.name == id) {
                        model.truncate(i + 1)
                    } else {
                        assert_eq!(e.get::<usize>("row")?, 1);
                        assert_eq!(e.get::<usize>("scroll")?, 0);
                        assert!(!e.contains_key("cursor")?);
                        model.push(Entry {
                            name: id,
                            path,
                            memory: None,
                        });
                    }
                }
                50..75 => {
                    let top: Option<Table> = nav.call_method("Pop", ())?;
                    if model.len() == 1 {
                        assert!(top.is_none())
                    } else {
                        model.pop();
                    }
                }
                75..85 => {
                    let i = rng.usize(1..=model.len());
                    nav.call_method::<()>("PopTo", i)?;
                    model.truncate(i)
                }
                85..90 => {
                    nav.call_method::<()>("Reset", ())?;
                    model.truncate(1)
                }
                _ => {
                    let e: Table = nav.call_method("Top", ())?;
                    let f = [Some("all"), Some("vendor"), None][rng.usize(0..3)];
                    let c = [Some("npc:1"), Some("npc:2"), None][rng.usize(0..3)];
                    let (row, scroll) = (rng.usize(1..9), rng.usize(0..300));
                    e.set("filter", f)?;
                    e.set("cursor", c)?;
                    e.set("row", row)?;
                    e.set("scroll", scroll)?;
                    model.last_mut().unwrap().memory = Some((f.map(str::to_owned), c.map(str::to_owned), row, scroll));
                }
            }
            assert_eq!(nav.call_method::<usize>("Depth", ())?, model.len());
            let under = nav.call_method::<Option<Table>>("Under", ())?;
            assert_eq!(
                under.map(|e| e.get::<Table>("place")?.get::<String>("id")).transpose()?,
                model.iter().rev().nth(1).map(|e| e.name.clone())
            );
            let start = model.iter().rposition(|e| !e.path.is_empty()).unwrap_or(0);
            assert_eq!(n.call_function::<usize>("Run", &nav)?, start + 1);
            assert_eq!(
                n.call_function::<bool>("BackLeaves", &nav)?,
                start > 0 && start + 1 == model.len()
            );
            let mut expected = Vec::new();
            for q in &model[start].path {
                let at = if q.starts_with("words") {
                    Some(start + 1)
                } else {
                    model[..start].iter().position(|e| &e.name == q).map(|i| i + 1)
                };
                expected.push(Crumb(q.clone(), at, at.is_none().then(|| q.clone())));
            }
            for (i, entry) in model.iter().enumerate() {
                let e = nav.call_method::<Table>("Entry", i + 1)?;
                assert_eq!(
                    e.get::<Table>("place")?.get::<String>("id")?,
                    entry.name,
                    "{run}/{step}"
                );
                if let Some(m) = &entry.memory {
                    assert_eq!(
                        &(e.get("filter")?, e.get("cursor")?, e.get("row")?, e.get("scroll")?),
                        m
                    )
                }
                if i >= start {
                    expected.push(Crumb(entry.name.clone(), Some(i + 1), None))
                }
            }
            let trail: Table = n.call_function("Crumbs", (&nav, &name))?;
            assert_eq!(crumbs(&trail)?, expected, "{run}/{step}");
            let folded: Table = n.call_function("Fold", (trail, fits.call::<Function>(rng.usize(10..120))?))?;
            let got = crumbs(&folded)?;
            assert_eq!(got.first(), expected.first());
            assert_eq!(got.last(), expected.last());
            for (i, c) in got.iter().enumerate() {
                if !folded.get::<Table>(i + 1)?.contains_key("fold")? {
                    assert!(expected.contains(c))
                }
            }
        }
        let len = rng.usize(1..8);
        let words: Vec<_> = (0..len)
            .map(|i| format!("crumb{i}{}", "x".repeat(rng.usize(0..12))))
            .collect();
        let room = rng.usize(10..120);
        let actual = crumbs(&n.call_function("Fold", (words.clone(), fits.call::<Function>(room)?))?)?;
        let entry = |i: usize| Crumb(words[i].clone(), Some(i + 1), None);
        if len <= 2 || words.iter().map(|w| w.len() + 3).sum::<usize>() <= room {
            assert_eq!(actual, (0..len).map(entry).collect::<Vec<_>>());
        } else {
            assert_eq!(actual.first(), Some(&entry(0)));
            assert_eq!(actual.last(), Some(&entry(len - 1)));
            if len > 3 {
                let fold = |i| Crumb(format!("{i} more"), None, None);
                let mut want = vec![entry(0), fold(len - 3), entry(len - 2), entry(len - 1)];
                if want.iter().map(|c| c.0.len() + 3).sum::<usize>() > room {
                    want = vec![entry(0), fold(len - 2), entry(len - 1)]
                }
                assert_eq!(actual, want);
            }
        }
    }
    Ok(())
}
