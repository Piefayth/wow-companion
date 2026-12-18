use super::*;
use storyboard::{FILMS, Image, ORDER, command, sheet};

#[test]
fn image_metrics() {
    let a = Image::solid(64, 48, [40, 80, 120]);
    let mut b = Image::solid(64, 48, [40, 80, 120]);
    let (same, _) = a.diff(&b);
    assert_eq!(same["ssim"], 1.);
    assert_eq!(same["size_changed"], false);
    for k in ["mae", "rmse", "max_abs_diff", "changed_pixels"] {
        assert_eq!(same[k].as_f64(), Some(0.));
    }
    for y in 10..30 {
        b.pixels[y * 64 + 10..y * 64 + 40].fill([220, 40, 40]);
    }
    let (diff, heat) = a.diff(&b);
    assert_eq!((heat.w, heat.h), (64, 48));
    assert_eq!(diff["size_changed"], false);
    assert!(
        diff["mae"].as_f64().unwrap() > 5.
            && diff["changed_pixels"].as_u64().unwrap() > 500
            && diff["ssim"].as_f64().unwrap() < 0.95
    );
    let (resized, _) = a.diff(&Image::solid(80, 60, [40, 80, 120]));
    assert_eq!(resized["size_changed"], true);
    assert!(resized["changed_pixels"].as_u64().unwrap() > 0);
    assert_eq!(a.coverage(), (0., 0.));
    let (coverage, std) = b.coverage();
    assert!(coverage > 0.15 && std > 20.);
}

fn capture(s: &mut Session, out: &Path, name: &str) -> (Image, V) {
    let file = format!("{name}.png");
    let path = out.join(&file);
    s.do_op(json!({"op":"render","crop":true,"pad":40,"path":path}));
    s.clean();
    let audit = s.do_op(json!({"op":"audit"}));
    assert_eq!(audit["overlap_count"], 0, "{name} {audit}");
    assert_eq!(audit["overflow_count"], 0, "{name} {audit}");
    let image = Image::read(&path).unwrap();
    let (coverage, std) = image.coverage();
    assert!(coverage > 0.05 && std > 5., "{name}: {coverage} {std}");
    let meta = json!({"png_path":file,"width":image.w,"height":image.h,"non_blank_coverage":coverage,"pixel_std":std,
        "overlap_count":audit["overlap_count"],"overflow_count":audit["overflow_count"],"status":"PASS"});
    (image, meta)
}

fn setup(s: &mut Session, rich: bool) {
    s.do_op(json!({"op":"boot","rich":rich}));
    s.do_op(json!({"op":"size","size":"medium"}));
}
fn sell(s: &mut Session) {
    s.lua(include_str!("sell.lua"));
    setup(s, false);
}
fn film(s: &mut Session, name: &str, mut step: impl FnMut(&mut Session, usize) -> V) -> Vec<V> {
    let tmp = Temp::new(name);
    let mut images = Vec::<Image>::new();
    let mut frames = vec![];
    for i in 0..4 {
        let trace = step(s, i);
        let (image, mut meta) = capture(s, &tmp.0, &format!("{name}{i}"));
        meta["state_trace"] = trace;
        assert!(images.iter().all(|p| p.pixels != image.pixels), "duplicate {name} {i}");
        if let Some(prev) = images.last() {
            let (diff, _) = prev.diff(&image);
            assert_ne!(diff["changed_pixels"], 0);
            meta["diff"] = diff;
        }
        images.push(image);
        frames.push(meta);
    }
    let png = tmp.0.join("filmstrip.png");
    sheet(&png, &images).unwrap();
    let path = tmp.0.join("filmstrip.json");
    fs::write(&path, serde_json::to_vec(&frames).unwrap()).unwrap();
    assert!(png.is_file() && path.is_file());
    assert_eq!(frames.len(), 4);
    assert_eq!(frames.iter().filter(|f| !f["diff"].is_null()).count(), 3);
    frames
}
#[test]
fn agent_panel_stream() {
    stream::connected(FILMS[1], include_str!("draft.json"), |s| {
        let frames = film(s, FILMS[1], |s, i| {
            if i > 0 {
                stream::deliver(s);
            }
            s.tick(0.05, if i == 0 { 5 } else { 10 }).unwrap();
            s.lua("return {open=not not WC.Panel.IsOpen(''),title=WC.Panel.Title('')}")
        });
        assert_eq!(frames[0]["state_trace"]["open"], false);
        for f in &frames[1..] {
            assert_eq!(f["state_trace"]["open"], true);
            assert_eq!(f["state_trace"]["title"], "Orgrimmar Raid Prep");
            assert!(
                f["diff"]["changed_ratio"].as_f64().unwrap() > 0.05 && f["diff"]["ssim"].as_f64().unwrap() < 0.98,
                "{f}"
            );
        }
    })
}
#[test]
fn sell_items_async() {
    session(&root(), &[], |s| {
        sell(s);
        let frames = film(s, FILMS[0], |s, i| {
            s.lua(["SellOpen()", "Deliver(13468)", "Deliver(15417,12363)", "Resolve()"][i]);
            s.tick(0.05, if i == 3 { 14 } else { 5 }).unwrap();
            let mut trace = s.lua("return Trace()");
            let cached: Vec<_> = [13468, 15417, 12363]
                .into_iter()
                .filter(|id| trace["cached"][id.to_string()] == true)
                .collect();
            trace["cached_ids"] = json!(cached);
            trace
        });
        let traces = frames.iter().map(|f| &f["state_trace"]).collect::<Vec<_>>();
        let ids = ["13468", "15417", "12363"];
        assert_eq!(traces[0]["plan_ready"], 0, "{traces:?}");
        assert_eq!(traces[3]["plan_ready"], 3, "{traces:?}");
        for (i, wave) in [vec![], vec![13468], vec![13468, 15417, 12363]].into_iter().enumerate() {
            assert_eq!(traces[i]["cached_ids"], json!(wave));
        }
        let rows = |i: usize| &traces[i]["rows"];
        for i in 0..4 {
            assert_eq!(rows(i).as_object().unwrap().len(), 3);
            for (id, price) in ids.into_iter().zip([885000, 85000, 485000]) {
                assert!(rows(i)[id].is_object());
                assert_eq!(
                    rows(i)[id]["asking"],
                    if i == 3 { json!(price) } else { V::Null },
                    "{traces:?}"
                );
            }
        }
        for (i, changed) in [&ids[..1], &ids[1..], &ids[..]].into_iter().enumerate() {
            assert_eq!(
                ids.into_iter()
                    .filter(|&k| rows(i)[k] != rows(i + 1)[k])
                    .collect::<Vec<_>>(),
                changed,
                "{traces:?}"
            );
        }
        assert_eq!(rows(1)["13468"]["right"], "Reading");
        for id in &ids[1..] {
            assert_eq!(rows(2)[id]["right"], "Waiting");
        }
    })
}

fn read(path: &Path) -> V {
    serde_json::from_slice(&fs::read(path).unwrap()).unwrap()
}
fn save(out: &Path, entries: &[V]) {
    fs::write(
        out.join("storyboard.json"),
        serde_json::to_vec(&json!({"ok":true,"entries":entries})).unwrap(),
    )
    .unwrap();
}

fn storyboard(out: &Path) -> Vec<V> {
    let mut entries = vec![V::Null; ORDER.len()];
    let mut take = |s: &mut Session, i: usize| {
        let (screen, state) = ORDER[i];
        if i < 18 && i != 10 {
            s.do_op(json!({"op":"goto","screen":screen,"arg":if screen=="compendium:item"{json!(13468)}else{V::Null}}));
        }
        let (_, mut meta) = capture(s, out, &i.to_string());
        meta["screen"] = json!(screen);
        meta["state"] = json!(state);
        entries[i] = meta;
    };
    session(&root(), &[], |s| {
        setup(s, false);
        s.lua("FIRE('AUCTION_HOUSE_SHOW') FIRE('PLAYER_INTERACTION_MANAGER_FRAME_SHOW',Enum.PlayerInteractionType.Auctioneer) FIRE('MAIL_SHOW') FIRE('MAIL_INBOX_UPDATE')");
        for i in [7, 9, 12, 14, 16] {
            take(s, i);
        }
    });
    session(&root(), &[], |s| {
        sell(s);
        take(s, 1);
        s.lua("SellOpen()");
        s.tick(0.05, 14).unwrap();
        take(s, 10);
    });
    session(&root(), &[], |s| {
        setup(s, true);
        for i in [0, 2, 3, 4, 5, 6, 8, 11, 13, 15, 17] {
            take(s, i);
        }
    });
    stream::connected("story", include_str!("draft.json"), |s| {
        take(s, 18);
        for _ in 0..3 {
            stream::deliver(s);
        }
        s.tick(0.05, 10).unwrap();
        take(s, 19);
    });
    save(out, &entries);
    entries
}
fn compare(a: &Path, b: &Path) -> V {
    let out = Temp::new("diff");
    let report = command(
        "diff",
        vec![
            "--before".into(),
            a.to_str().unwrap().into(),
            "--after".into(),
            b.to_str().unwrap().into(),
            "--out".into(),
            out.0.to_str().unwrap().into(),
            "--json".into(),
        ],
    )
    .unwrap();
    assert!(out.0.join("diff_sheet.png").is_file());
    let manifest = read(&out.0.join("diff.json"));
    assert_eq!(manifest["ok"], report["ok"]);
    report
}
#[test]
fn storyboard_and_visual_diff() {
    for (cmd, key, values) in [
        ("storyboard", "storyboard", json!(ORDER)),
        ("filmstrip", "filmstrips", json!(FILMS)),
    ] {
        let args = ["--out", "unused", "--list", "--json"].map(String::from);
        assert_eq!(command(cmd, args.into()).unwrap()[key], values);
    }
    let tmp = Temp::new("storyboard");
    let out = &tmp.0;
    let entries = storyboard(out);
    let manifest = read(&out.join("storyboard.json"));
    assert_eq!(manifest["ok"], true);
    assert_eq!(manifest["entries"].as_array().unwrap().len(), ORDER.len());
    assert!(entries.len() >= 20);
    let frames: Vec<_> = entries
        .iter()
        .map(|e| {
            let image = Image::read(&out.join(e["png_path"].as_str().unwrap())).unwrap();
            assert_eq!(e["width"], image.w);
            assert_eq!(e["height"], image.h);
            image
        })
        .collect();
    let path = out.join("contact_sheet.png");
    sheet(&path, &frames).unwrap();
    let contact = Image::read(&path).unwrap();
    assert!(contact.w > 1000 && contact.h > 800);
    for (a, b) in [
        (1, 2),
        (7, 8),
        (9, 10),
        (10, 11),
        (12, 13),
        (14, 15),
        (16, 17),
        (18, 19),
    ] {
        let (metrics, _) = frames[a].diff(&frames[b]);
        assert!(
            metrics["changed_pixels"].as_u64().unwrap() > 500 && metrics["ssim"].as_f64().unwrap() < 0.995,
            "{:?} {metrics}",
            ORDER[a]
        );
    }
    drop(frames);
    let same = compare(out, out);
    assert_eq!(same["ok"], true);
    assert_eq!(same["identical"], ORDER.len());
    assert_eq!(same["changed"], 0);
    assert_eq!(same["regressed"], 0);
    for e in same["entries"].as_array().unwrap() {
        assert_eq!(e["status"], "identical");
        assert_eq!(e["mae"], 0.);
        assert_eq!(e["ssim"], 1.);
        assert_eq!(e["changed_pixels"], 0);
    }
    let after = Temp::new("mutated");
    let mut subset = [7, 8, 16, 17].map(|i| entries[i].clone());
    save(out, &subset);
    for i in [7, 16] {
        let file = format!("{i}.png");
        fs::copy(out.join(&file), after.0.join(file)).unwrap();
    }
    session(&root(), &[], |s| {
        setup(s, true);
        s.lua(
            r#"
            function GetMoney() return 9998877 end
            FIRE("PLAYER_MONEY")
            WC.Errands.Add({plan="Silithus Farm",step=1,text="Farm Stonelash Flayers for Rugged Leather",
                place={map=1451,x=44,y=52,name="Silithus"},done={have={item=8170,count=60}}})
        "#,
        );
        for i in [8, 17] {
            s.do_op(json!({"op":"goto","screen":ORDER[i].0}));
            capture(s, &after.0, &i.to_string());
        }
    });
    save(&after.0, &subset);
    let diff = compare(out, &after.0);
    assert_eq!(diff["ok"], true);
    assert!(diff["changed"].as_u64().unwrap() >= 2, "{diff}");
    let e = &diff["entries"];
    assert_eq!(e[2]["status"], "identical");
    assert_eq!(e[3]["status"], "changed");
    assert!(e[3]["changed_pixels"].as_u64().unwrap() > 100 && e[3]["ssim"].as_f64().unwrap() < 0.999);
    assert_eq!(e[1]["status"], "changed");
    subset[0]["overlap_count"] = json!(2);
    subset[0]["status"] = json!("FAIL");
    save(&after.0, &subset);
    let reg = compare(out, &after.0);
    assert_eq!(reg["ok"], false);
    assert_eq!(reg["regressed"], 1);
}
