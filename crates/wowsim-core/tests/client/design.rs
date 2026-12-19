use super::*;
use regex::Regex;
use storyboard::loading;
fn ledger() -> V {
    serde_json::from_slice(&fs::read(root().join("../docs/ui-taste.json")).unwrap()).unwrap()
}
fn brief(data: &V, screens: &[&str], critic: Option<&str>) -> String {
    let mut out = format!("# {}\n", screens.join(", "));
    for p in data["design_principles"].as_array().unwrap() {
        if critic.is_none_or(|c| p["category"] == c) {
            out.push_str(&format!(
                "- {} — {}\n",
                p["id"].as_str().unwrap(),
                p["rule"].as_str().unwrap()
            ));
        }
    }
    if let Some(c) = critic {
        out.push_str(&format!("## {c}\n"));
        for rule in data["critic_rubrics"][c].as_array().unwrap() {
            out.push_str(&format!("- {}\n", rule.as_str().unwrap()));
        }
    }
    out
}
fn reject(data: &mut V, verdict: V) {
    data["rejected_antipatterns"].as_array_mut().unwrap().push(json!({
        "id":format!("rejected-{}",verdict["design_id"].as_str().unwrap()),
        "screens":verdict["screens"],"description":verdict["feedback"],"root_causes":verdict["root_causes"]
    }));
    for critic in verdict["missed_by_critics"].as_array().unwrap() {
        let lesson = &verdict["critic_lesson"];
        data["critic_misses"]
            .as_array_mut()
            .unwrap()
            .push(json!({"critic":critic,"lesson":lesson,"design_id":verdict["design_id"]}));
        data["critic_rubrics"][critic.as_str().unwrap()]
            .as_array_mut()
            .unwrap()
            .push(lesson.clone());
    }
    data["verdict_history"]
        .as_array_mut()
        .unwrap()
        .push(verdict);
}
fn style_violations(paths: &[&Path]) -> Vec<(PathBuf, &'static str)> {
    let mut violations = vec![];
    for (rule, pattern) in [
        ("style.no_raw_color_texture", r":SetColorTexture\s*\("),
        ("style.no_raw_font_object", r"\bCreateFont\s*\("),
        ("style.no_raw_set_font", r":SetFont\s*\("),
    ] {
        let re = Regex::new(pattern).unwrap();
        for path in paths {
            for line in wowsim_core::record::read_addon_string(path).unwrap().lines() {
                if re.is_match(line.split("--").next().unwrap()) {
                    violations.push((path.to_path_buf(), rule));
                }
            }
        }
    }
    violations
}
#[test]
fn taste_and_style() {
    let tmp = Temp::new("taste");
    let dir = &tmp.0;
    let bad = dir.join("BadPage.lua");
    let good = dir.join("GoodPage.lua");
    fs::write(
            &bad,
            "local t = frame:CreateTexture()\nt:SetColorTexture(0.1, 0.2, 0.3, 1)\nlocal f = CreateFont('AdHocFont')\n",
        ).unwrap();
    fs::write(
            &good,
            "local well = WC.Style.Well(p, 'claude')\n-- comment mentioning :SetColorTexture(1,1,1) is ignored\n",
        ).unwrap();

    assert_eq!(
        style_violations(&[&bad, &good]),
        [
            (bad.clone(), "style.no_raw_color_texture"),
            (bad, "style.no_raw_font_object")
        ]
    );
    let mut data = ledger();
    let designer = brief(&data, &["compendium:home", "counter:sell"], None);
    for k in ["no-press-and-hold-collision", "every-pixel-earns-space"] {
        assert!(designer.contains(k))
    }
    for k in ["style_craft", "info_value", "nav_flow"] {
        assert!(brief(&data, &["compendium:home"], Some(k)).contains(k));
    }
    reject(
        &mut data,
        json!({"verdict":"rejected","screens":["compendium:zone"],"feedback":"Filter bar wrapped onto two awkward rows","design_id":"filter-trial-1","root_causes":["Too many fixed chips on narrow width"],"promoted_invariants":["layout.single_row_filter"],"missed_by_critics":["nav_flow","style_craft"],"critic_lesson":"Check filter controls at small/narrow window widths for wrapping."}),
    );
    let path = dir.join("ui-taste.json");
    fs::write(&path, serde_json::to_vec(&data).unwrap()).unwrap();
    let updated: V = serde_json::from_slice(&fs::read(path).unwrap()).unwrap();
    assert_eq!(updated["verdict_history"].as_array().unwrap().len(), 1);
    assert_eq!(updated["critic_misses"].as_array().unwrap().len(), 2);
    assert!(
        updated["rejected_antipatterns"]
            .as_array()
            .unwrap()
            .iter()
            .any(|a| a["id"].as_str().unwrap().contains("filter-trial-1"))
    );
    assert!(
        updated["critic_rubrics"]["nav_flow"]
            .as_array()
            .unwrap()
            .iter()
            .any(|a| a.as_str().unwrap().contains("wrapping"))
    );
}
#[test]
fn loading_telemetry() {
    let check = |frames: V, home| loading::rules(frames.as_array().unwrap(), home);
    let r = check(
        json!([
            {
                "bar_shown": true,
                "bar_text": "Building the search 0%",
                "ui_waiting": true,
                "placeholder_texts": [],
                "row_ys": [{"i": 1, "y": -10.0, "name": "Drops from Mushgog"}],
                "visible_texts": ["Home > Black Lotus", "GET IT", "Search", "Close"]},
            {
                "bar_shown": true,
                "bar_text": "Building the search 0%",
                "ui_waiting": true,
                "placeholder_texts": ["Working out where it is"],
                "row_ys": [{"i": 3, "y": -125.0, "name": "Drops from Mushgog"}],
                "visible_texts": ["Home > Black Lotus", "Map 1418", ", …", "Faction 609"]},]),
        false,
    );
    for name in [
        "no_settled_loading_leak",
        "no_cross_frame_row_jump",
        "no_stale_home_footer",
        "no_raw_internal_ids",
    ] {
        assert!(r.contains(&format!("loading.{name}").as_str()), "{r:?}");
    }
    assert!(check(json!([
            {
                "bar_shown": true,
                "bar_text": "Loading 50%",
                "ui_waiting": true,
                "placeholder_texts": [],
                "row_ys": [{"i": 3, "y": -125.0, "name": "Drops from Mushgog"}],
                "visible_texts": ["Home > Black Lotus", "Black Lotus", "Home", "More"]},
            {
                "bar_shown": false,
                "bar_text": "",
                "ui_waiting": false,
                "placeholder_texts": [],
                "row_ys": [{"i": 3, "y": -125.0, "name": "Drops from Mushgog"}],
                "visible_texts": ["Home > Black Lotus", "Silithus", "Cenarion Circle", "Home", "More"]},]),false).is_empty());
    assert!(
        check(
            json!([{"bar_shown":true,"bar_text":"100%","ui_waiting":false}]),
            true
        )
        .is_empty()
    );
    assert_eq!(
        check(
            json!([{"bar_shown":false,"bar_text":"","ui_waiting":false,"placeholder_texts":[],"row_ys":[],"visible_texts":["Home","Things","…"]}]),
            true
        ),
        ["loading.no_settled_loading_leak"]
    );
}
#[test]
fn filmstrip_suite_and_cli() {
    let tmp = Temp::new("loading");
    let before = tmp.0.join("before.json");
    let rows=[("01_cold_home","loading.no_settled_loading_leak","stuck"),("03_cold_item_cache","loading.no_cross_frame_row_jump","jump")].map(|(name,rule,m)|json!({"name":name,"violations":[{"rule":rule,"screen":name,"severity":"error","message":m}]}));
    fs::write(
        &before,
        json!({"suite":"compendium_loading","scenarios":rows}).to_string(),
    )
    .unwrap();
    let args = [
        "--suite",
        "compendium_loading",
        "--out",
        tmp.0.to_str().unwrap(),
        "--only",
        "01_cold_home",
        "--compare",
        before.to_str().unwrap(),
    ];
    let report = storyboard::command(
        "filmstrip",
        args.into_iter().map(String::from).collect(),
        Some(&root()),
    )
    .unwrap();
    assert_eq!(report["suite"], "compendium_loading");
    assert_eq!(report["scenarios"].as_array().unwrap().len(), 1);
    assert_eq!(report["scenarios"][0]["name"], "01_cold_home");
    assert_eq!(report["comparison"]["before_total"], 1);
    assert_eq!(report["comparison"]["after_total"], 0);
    let clean = rows.map(|row| json!({"name":row["name"],"violations":[]}));
    for n in [2, 1] {
        let d = loading::comparison(&before, &clean[..n]).unwrap();
        assert_eq!(d["before_total"], n);
        assert_eq!(d["before_full_total"], 2);
        assert_eq!(d["after_total"], 0);
        assert_eq!(d["improved"], true);
        assert_eq!(d["all_clear"], n == 2);
        assert_eq!(
            d["unrun_before_scenarios"],
            json!(vec!["03_cold_item_cache"; 2 - n])
        );
    }
}

fn inspect_counter(s: &mut Session) -> V {
    s.lua(include_str!("counter.lua"))
}
fn crawl(s: &mut Session) {
    s.do_op(json!({"op":"mode","mode":"controller"}));
    s.tick(0.05, 2).unwrap();
    let mut stops = std::collections::BTreeSet::new();
    let step = |s: &mut Session, button: &str, n| {
        s.do_op(json!({"op":"pad","button":button,"action":"press"}));
        s.tick(0.05, n).unwrap();
        inspect_counter(s)
    };
    let mut current = inspect_counter(s);
    for _ in 0..3 {
        stops.insert(current["chosen"].as_str().unwrap().to_owned());
        current = step(s, "DOWN", 1);
    }
    stops.insert(current["chosen"].as_str().unwrap().to_owned());
    assert!(stops.len() >= 2);
    for _ in 0..3 {
        current = step(s, "UP", 1);
    }
    if current["door"] == true {
        let inside = step(s, "CROSS", 3);
        if inside["depth"].as_u64() > current["depth"].as_u64() {
            let back = step(s, "CIRCLE", 3);
            for k in ["depth", "chosen"] {
                assert_eq!(back[k], current[k])
            }
        }
    }
    s.do_op(json!({"op":"mode","mode":"mouse"}));
    s.tick(0.05, 2).unwrap();
    let info = inspect_counter(s);
    assert_eq!(info["legend"], false);
    for fraction in [0.25, 0.4, 0.55, 0.7] {
        let y = s.height as f64 - info["top"].as_f64().unwrap()
            + fraction * info["height"].as_f64().unwrap();
        s.do_op(json!({"op":"mouse","action":"move","x":info["x"],"y":y}));
        s.tick(0.05, 1).unwrap();
    }
    s.do_op(json!({"op":"mode","mode":"controller"}));
    s.clean();
}
#[test]
fn live_invariants_and_review() {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot","fixtures":s.pack.fixtures()}));
        s.do_op(json!({"op":"size","size":"medium"}));
        s.frames(120);
        s.do_op(json!({"op":"snapshot"}));
        let go = |s: &mut Session| {
            s.do_op(json!({"op":"goto","screen":"counter:front"}));
            s.tick(0.05, 4).unwrap();
            let r = s.render(1, Some(40.), None).unwrap().0;
            assert!(
                r["non_blank_coverage"].as_f64().unwrap() >= 0.05
                    && r["pixel_std"].as_f64().unwrap() >= 3.
            );
            let audit = s.do_op(json!({"op":"audit"}));
            assert_eq!(audit["overlap_count"], 0);
            assert_eq!(audit["overflow_count"], 0);
            let info = inspect_counter(s);
            assert_eq!(info["dual"], false);
            assert_eq!(info["side"], true);
            s.clean();
        };
        s.do_op(json!({"op":"restore"}));
        s.lua("FIRE('AUCTION_HOUSE_SHOW'); AddBagItem(2318,10)");
        s.tick(0.05, 4).unwrap();
        go(s);
        crawl(s);
        s.lua(r#"local items=WC.Kept("RowOwners").Counter.items
            items[#items+1]={kind="door",key="bad_dual",ident="bad_dual",name="Bad Dual Row",go={kind="sell"},press={words="Sell",hold=0.8,fn=function() end}}"#);
        assert_eq!(inspect_counter(s)["dual"], true);
        s.do_op(json!({"op":"restore"}));
        go(s);
    });
    let tmp = Temp::new("review");
    let dir = &tmp.0;
    let before = dir.join("before");
    let after = dir.join("after");
    let brief_path = dir.join("brief.md");
    fs::write(&brief_path, brief(&ledger(), &["counter:front"], None)).unwrap();
    assert!(brief_path.is_file());
    for path in [&before, &after] {
        let report = storyboard::command(
            "storyboard",
            vec![
                "--out".into(),
                path.display().to_string(),
                "--screens".into(),
                "counter:front:populated".into(),
            ],
            Some(&root()),
        )
        .unwrap();
        assert_eq!(report["ok"], true, "{report}");
        assert!(Path::new(report["contact_sheet"].as_str().unwrap()).is_file());
    }
    let diff = storyboard::command(
        "diff",
        vec![
            "--out".into(),
            dir.display().to_string(),
            "--before".into(),
            before.display().to_string(),
            "--after".into(),
            after.display().to_string(),
            "--include-identical".into(),
        ],
        None,
    )
    .unwrap();
    assert_eq!(diff["ok"], true, "{diff}");
    let sheet = diff["diff_sheet"].as_str().unwrap();
    assert!(Path::new(sheet).is_file());
    let review = dir.join("review.md");
    fs::write(
        &review,
        format!(
            "# smoke-check\n\n{} identical captures\n\n![Counter]({sheet})\n",
            diff["identical"]
        ),
    )
    .unwrap();
    assert!(review.is_file());
}
