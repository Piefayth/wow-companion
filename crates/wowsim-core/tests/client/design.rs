use super::*;
use crate::design::{
    boot_populated,
    invariants::{check_screen_invariants, check_style_purity, crawl_screen_input},
    packet::{build_design_packet, build_review_pack},
    taste::{TasteLedger, VerdictInput, utc_date_from_unix_secs},
};
use storyboard::loading;

#[test]
fn taste_and_style() {
    assert_eq!(utc_date_from_unix_secs(0), "1970-01-01");
    assert_eq!(utc_date_from_unix_secs(951_782_400), "2000-02-29");
    assert_eq!(utc_date_from_unix_secs(1_709_164_800), "2024-02-29");
    assert_eq!(utc_date_from_unix_secs(1_797_638_400), "2026-12-19");

    let tmp = Temp::new("taste");
    let dir = &tmp.0;
    let bad = dir.join("BadPage.lua");
    let good = dir.join("GoodPage.lua");
    let prim = dir.join("Style.lua");
    fs::write(
        &bad,
        "local t = frame:CreateTexture()\nt:SetColorTexture(0.1, 0.2, 0.3, 1)\nlocal f = CreateFont('AdHocFont')\n",
    )
    .unwrap();
    fs::write(
        &good,
        "local well = WC.Style.Well(p, 'claude')\n-- comment mentioning :SetColorTexture(1,1,1) is ignored\n",
    )
    .unwrap();
    fs::write(&prim, "t:SetColorTexture(0.1, 0.2, 0.3, 1)\n").unwrap();

    let viols = check_style_purity(&[bad.clone(), good, prim], dir).unwrap();
    let got: Vec<(&str, &str, &str)> = viols
        .iter()
        .map(|v| (v.screen.as_str(), v.rule.as_str(), v.severity.as_str()))
        .collect();
    assert_eq!(
        got,
        [
            ("BadPage.lua", "style.no_raw_color_texture", "error"),
            ("BadPage.lua", "style.no_raw_font_object", "error"),
        ]
    );

    let ledger_copy = dir.join("ui-taste.json");
    wowsim_core::record::copy(root().join("../docs/ui-taste.json"), &ledger_copy).unwrap();
    let mut ledger = TasteLedger::load(&ledger_copy).unwrap();
    let screens = vec!["compendium:home".into(), "counter:sell".into()];
    let designer = ledger.format_designer_brief(Some(&screens));
    for k in ["no-press-and-hold-collision", "every-pixel-earns-space"] {
        assert!(designer.contains(k), "{k}");
    }
    for role in ["style_craft", "info_value", "nav_flow"] {
        let brief = ledger
            .format_critic_brief(role, Some(&["compendium:home".into()]))
            .unwrap();
        assert!(brief.contains(role), "{role}");
    }
    ledger
        .record_verdict(VerdictInput {
            design_id: "filter-trial-1",
            verdict: "rejected",
            screens: &["compendium:zone".into()],
            feedback: "Filter bar wrapped onto two awkward rows",
            root_causes: &["Too many fixed chips on narrow width".into()],
            promoted_invariants: &["layout.single_row_filter".into()],
            missed_by_critics: &["nav_flow".into(), "style_craft".into()],
            critic_lesson: Some("Check filter controls at small/narrow window widths for wrapping."),
            screenshot_path: None,
            model: None,
        })
        .unwrap();

    let updated = TasteLedger::load(&ledger_copy).unwrap();
    assert_eq!(updated.data["verdict_history"].as_array().unwrap().len(), 1);
    assert_eq!(updated.data["critic_misses"].as_array().unwrap().len(), 2);
    assert!(
        updated.data["rejected_antipatterns"]
            .as_array()
            .unwrap()
            .iter()
            .any(|a| a["id"].as_str().unwrap().contains("filter-trial-1"))
    );
    assert!(
        updated.data["critic_rubrics"]["nav_flow"]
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
    assert!(
        check(
            json!([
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
                "visible_texts": ["Home > Black Lotus", "Silithus", "Cenarion Circle", "Home", "More"]},]),
            false
        )
        .is_empty()
    );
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
    let rows = [
        ("01_cold_home", "loading.no_settled_loading_leak", "stuck"),
        ("03_cold_item_cache", "loading.no_cross_frame_row_jump", "jump"),
    ]
    .map(|(name, rule, m)| {
        json!({"name":name,"violations":[{"rule":rule,"screen":name,"severity":"error","message":m}]})
    });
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

#[test]
fn live_invariants_and_review() {
    session(&root(), &[], |s| {
        boot_populated(s, "medium").unwrap();
        s.do_op(json!({"op":"snapshot"}));
        let check_clean = |s: &mut Session| {
            s.do_op(json!({"op":"goto","screen":"counter:front"}));
            s.settle();
            let res = check_screen_invariants(s, "counter:front", "populated", None).unwrap();
            assert!(
                !res.violations.iter().any(|v| v.severity == "error"),
                "{:?}",
                res.violations
            );
            assert_eq!(res.metrics["has_side_panel"], true);
            assert_eq!(res.metrics["audit_issue_count"], 0);
        };
        s.do_op(json!({"op":"restore"}));
        s.lua("FIRE('AUCTION_HOUSE_SHOW'); AddBagItem(2318,10)");
        s.settle();
        check_clean(s);
        let crawl = crawl_screen_input(s, "counter:front", 4, true)
            .unwrap()
            .unwrap();
        assert!(crawl.passed(), "{:?}", crawl.violations);
        assert!(crawl.pad_unique_stops.len() >= 2);
        assert_eq!(crawl.mouse_legend_hidden, Some(true));
        assert!(crawl.mouse_hovers > 0);
        assert!(
            crawl_screen_input(s, "agent:chat", 4, true)
                .unwrap()
                .is_none()
        );

        s.lua(r#"local items=WC.Kept("RowOwners").Counter.items
            items[#items+1]={kind="door",key="bad_dual",ident="bad_dual",name="Bad Dual Row",go={kind="sell"},press={words="Sell",hold=0.8,fn=function() end}}"#);
        let broken = check_screen_invariants(s, "counter:front", "populated", None).unwrap();
        assert!(
            broken
                .violations
                .iter()
                .any(|v| v.rule == "input.no_press_and_hold"),
            "{:?}",
            broken.violations
        );
        s.do_op(json!({"op":"restore"}));
        check_clean(s);
    });

    let tmp = Temp::new("review");
    let dir = &tmp.0;
    let addon_root = root();
    let repo_root = addon_root.parent().unwrap();
    let screens = vec!["counter:front".into()];
    let states = vec!["populated".into()];

    let pkt = build_design_packet(
        &addon_root,
        repo_root,
        &screens,
        dir,
        "smoke-check",
        false,
        &states,
        "medium",
    )
    .unwrap();
    let before_dir = Path::new(pkt["before_dir"].as_str().unwrap());
    assert!(wowsim_core::record::is_file(before_dir.join("storyboard.json")));
    assert!(!wowsim_core::record::exists(before_dir.join("manifest.json")));
    assert!(wowsim_core::record::is_file(Path::new(pkt["brief_path"].as_str().unwrap())));
    assert!(
        wowsim_core::record::is_file(Path::new(pkt["before_manifest"]["sheet_path"].as_str().unwrap()))
    );

    let review = build_review_pack(
        &addon_root,
        repo_root,
        before_dir,
        &screens,
        dir,
        "smoke-check",
        &states,
        &[],
        "medium",
    )
    .unwrap();
    assert_eq!(review["mechanical_passed"], true, "{review}");
    assert!(wowsim_core::record::is_file(Path::new(review["diff_sheet_path"].as_str().unwrap())));
    assert!(wowsim_core::record::is_file(Path::new(review["review_md"].as_str().unwrap())));
}
