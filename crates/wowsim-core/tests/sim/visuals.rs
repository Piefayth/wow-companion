use super::*;
use image::Image;
use storyboard::{FILMS, ORDER, command};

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

fn assert_clean(e: &V) {
    assert_eq!(e["lua_errors"], json!([]), "{e}");
    assert_eq!(e["wc_problems"], json!([]), "{e}");
    assert_eq!(e["overlap_count"], 0, "{e}");
    assert_eq!(e["overflow_count"], 0, "{e}");
    assert_eq!(e["is_blank_flash"], false);
    assert!(e["non_blank_coverage"].as_f64().unwrap() > 0.05 && e["pixel_std"].as_f64().unwrap() > 5.);
}

fn film(name: &str) -> Vec<V> {
    let tmp = Temp::new(name);
    let report = command(
        "filmstrip",
        vec![
            "--out".into(),
            tmp.0.to_str().unwrap().into(),
            "--scenario".into(),
            name.into(),
        ],
        Some(&root()),
    )
    .unwrap();
    assert_eq!(report["ok"], true, "{report}");
    assert_eq!(report["total_frames"], 4);
    assert_eq!(report["unique_frames"], 4);
    assert_eq!(report["duplicate_frames"], 0);
    assert_eq!(report["blank_flashes"], 0);
    assert_eq!(report["transitions"], 3);
    assert!(wowsim_core::record::is_file(tmp.0.join("filmstrip.png")));
    let mut manifest = read(&tmp.0.join("filmstrip.json"));
    let frames = manifest["frames"].as_array_mut().unwrap();
    assert_eq!(frames.len(), 4);
    let mut images = vec![];
    for f in frames.iter() {
        assert_clean(f);
        let img = Image::read(&tmp.0.join(f["png_path"].as_str().unwrap())).unwrap();
        assert!(!images.contains(&img.pixels));
        images.push(img.pixels);
    }
    for f in &frames[1..] {
        assert!(f["changed_ratio_prev"].as_f64().unwrap() > 0.);
    }
    std::mem::take(frames)
}

#[test]
fn agent_panel_stream() {
    let frames = film(FILMS[1]);
    assert_eq!(frames[0]["state_trace"]["panel_open"], false);
    for f in &frames[1..] {
        assert_eq!(f["state_trace"]["panel_open"], true);
        assert_eq!(f["state_trace"]["panel_title"], "Orgrimmar Raid Prep");
        assert!(
            f["changed_ratio_prev"].as_f64().unwrap() > 0.05 && f["ssim_prev"].as_f64().unwrap() < 0.98,
            "{f}"
        );
    }
}

#[test]
fn sell_items_async() {
    let frames = film(FILMS[0]);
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
}

fn read(path: &Path) -> V {
    serde_json::from_slice(&wowsim_core::record::read(path).unwrap()).unwrap()
}
fn save(out: &Path, entries: &[V]) {
    fs::write(
        out.join("storyboard.json"),
        serde_json::to_vec(&json!({"ok":true,"entries":entries})).unwrap(),
    )
    .unwrap();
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
        None,
    )
    .unwrap();
    assert!(wowsim_core::record::is_file(out.0.join("diff_sheet.png")));
    let manifest = read(&out.0.join("diff.json"));
    assert_eq!(manifest["ok"], report["ok"]);
    report
}
fn mutated_storyboard() -> (Temp, [V; 2]) {
    let after = Temp::new("mutated");
    let entries = session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot","fixtures":s.pack.fixtures()}));
        s.do_op(json!({"op":"size","size":"medium"}));
        s.lua(
            r#"
            function GetMoney() return 9998877 end
            FIRE("PLAYER_MONEY")
            WC.Errands.Add({plan="Silithus Farm",step=1,text="Farm Stonelash Flayers for Rugged Leather",
                place={map=1451,x=44,y=52,name="Silithus"},done={have={item=8170,count=60}}})
        "#,
        );
        [8, 17].map(|i| {
            let (meta, _) = storyboard::capture::screen_frame(s, &after.0, ORDER[i]).unwrap();
            assert_clean(&meta);
            meta
        })
    });
    (after, entries)
}

#[test]
fn storyboard_and_visual_diff() {
    for (cmd, key, values) in [
        (
            "storyboard",
            "storyboard",
            json!(ORDER.map(|(screen, state)| json!({"screen":screen,"state":state}))),
        ),
        ("filmstrip", "filmstrips", json!(FILMS)),
    ] {
        let args = ["--out", "unused", "--list", "--json"].map(String::from);
        assert_eq!(command(cmd, args.into(), None).unwrap()[key], values);
    }
    let mutated = std::thread::spawn(wc_tickets::parallel::worker(mutated_storyboard));
    let tmp = Temp::new("storyboard");
    let out = &tmp.0;
    let report = command(
        "storyboard",
        vec!["--out".into(), out.to_str().unwrap().into()],
        Some(&root()),
    )
    .unwrap();
    assert_eq!(report["failed"], 0, "{report}");
    assert_eq!(report["total"], ORDER.len());
    let manifest = read(&out.join("storyboard.json"));
    assert_eq!(manifest["ok"], true);
    assert_eq!(manifest["entries"].as_array().unwrap().len(), ORDER.len());
    let entries = manifest["entries"].as_array().unwrap();
    assert!(entries.len() >= 20);
    for (e, (screen, state)) in entries.iter().zip(ORDER) {
        assert_eq!(e["screen"], screen);
        assert_eq!(e["state"], state);
        assert_clean(e);
    }
    let frames: Vec<_> = entries
        .iter()
        .map(|e| {
            let image = Image::read(&out.join(e["png_path"].as_str().unwrap())).unwrap();
            assert_eq!(e["width"], image.w);
            assert_eq!(e["height"], image.h);
            image
        })
        .collect();
    let path = Path::new(manifest["contact_sheet"].as_str().unwrap());
    let contact = Image::read(path).unwrap();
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
    let (after, changed) = mutated.join().unwrap();
    let mut subset = [7, 8, 16, 17].map(|i| entries[i].clone());
    save(out, &subset);
    for i in [7, 16] {
        let file = entries[i]["png_path"].as_str().unwrap();
        wowsim_core::record::copy(out.join(file), after.0.join(file)).unwrap();
    }
    [subset[1], subset[3]] = changed;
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

#[test]
fn review_pack_diff() {
    let a = Temp::new("before");
    let b = Temp::new("after");
    let out = Temp::new("review");
    let png = a.0.join("packet.png");
    let mut buf = BufWriter::new(fs::File::create(&png).unwrap());
    wowsim_core::render::png(&tiny_skia::Pixmap::new(12, 12).unwrap(), &mut buf).unwrap();
    drop(buf);
    wowsim_core::record::copy(&png, b.0.join("packet.png")).unwrap();
    let entry = |state: &str| json!({"screen":"counter:front","state":state,"status":"PASS","png_path":"packet.png"});
    let mut before = [
        "mouse",
        "populated",
        "removed",
        "empty",
        "errors",
        "improved",
        "fail",
        "same",
    ]
    .map(entry);
    let mut after = [
        "added",
        "populated",
        "mouse",
        "empty",
        "errors",
        "improved",
        "fail",
        "same",
    ]
    .map(entry);
    before[5]["overflow_count"] = json!(1);
    after[1]["overlap_count"] = json!(1);
    after[2]["overflow_count"] = json!(1);
    after[4]["lua_errors"] = json!(["failure"]);
    after[6]["status"] = json!("FAIL");
    save(&a.0, &before);
    save(&b.0, &after);
    let diff = command(
        "diff",
        vec![
            "--before".into(),
            a.0.to_str().unwrap().into(),
            "--after".into(),
            b.0.to_str().unwrap().into(),
            "--out".into(),
            out.0.to_str().unwrap().into(),
            "--include-identical".into(),
            "--json".into(),
        ],
        None,
    )
    .unwrap();
    assert_eq!(diff["ok"], false);
    assert_eq!(diff["regressed"], 4);
    assert_eq!(diff["improved"], 1);
    assert_eq!(diff["added"], 1);
    assert_eq!(diff["removed"], 1);
    assert_eq!(diff["identical"], 2);
    let rows = diff["entries"].as_array().unwrap();
    assert_eq!(rows[0]["state"], "empty");
    assert_eq!(rows[1]["state"], "populated");
    assert_eq!(rows[2]["state"], "mouse");
    assert_eq!(rows[2]["after_overflows"], 1);
    assert_eq!(rows[4]["after_lua_errors"], 1);
    let sheet = Image::read(&out.0.join("diff_sheet.png")).unwrap();
    assert_eq!(sheet.h, rows.len() * 316);
    assert_eq!(sheet.w, 3 * 420);
}
