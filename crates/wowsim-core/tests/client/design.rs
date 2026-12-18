use super::*;
fn rules(viols: Obj) -> PyResult<Vec<String>> {
    viols
        .try_iter()?
        .map(|v| v?.getattr("rule")?.extract())
        .collect()
}
#[test]
fn taste_and_style() {
    client(|py| {
        let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
        let dir: PathBuf = tmp.getattr("name")?.extract()?;
        let bad = dir.join("BadPage.lua");
        let good = dir.join("GoodPage.lua");
        fs::write(
            &bad,
            "local t = frame:CreateTexture()\nt:SetColorTexture(0.1, 0.2, 0.3, 1)\nlocal f = CreateFont('AdHocFont')\n",
        )?;
        fs::write(
            &good,
            "local well = WC.Style.Well(p, 'claude')\n-- comment mentioning :SetColorTexture(1,1,1) is ignored\n",
        )?;
        let v = py.import("ui_design.invariants")?.call_method1(
            "check_style_purity",
            (vec![path(py, bad)?, path(py, good)?],),
        )?;
        for row in v.try_iter()? {
            assert!(row?.getattr("screen")?.contains("BadPage.lua")?)
        }
        let r = rules(v)?;
        for k in ["style.no_raw_color_texture", "style.no_raw_font_object"] {
            assert!(r.iter().any(|s| s == k))
        }
        let taste = py.import("ui_design.taste")?;
        let src = taste.getattr("DEFAULT_LEDGER_PATH")?;
        let ledger = taste.call_method1("load_taste_ledger", (&src,))?;
        let brief = ledger.call_method1(
            "format_designer_brief",
            (vec!["compendium:home", "counter:sell"],),
        )?;
        for k in ["no-press-and-hold-collision", "every-pixel-earns-space"] {
            assert!(brief.contains(k)?)
        }
        for k in ["style_craft", "info_value", "nav_flow"] {
            assert!(
                ledger
                    .call_method1("format_critic_brief", (k, vec!["compendium:home"]))?
                    .contains(k)?
            )
        }
        let copy = dir.join("ui-taste.json");
        fs::copy(src.extract::<PathBuf>()?, &copy)?;
        let file = path(py, &copy)?;
        taste.call_method(
            "record_verdict",
            (),
            kw!(
                py,
                verdict = "rejected",
                screens = vec!["compendium:zone"],
                feedback = "Filter bar wrapped onto two awkward rows",
                design_id = "filter-trial-1",
                root_causes = vec!["Too many fixed chips on narrow width"],
                promoted_invariants = vec!["layout.single_row_filter"],
                missed_by_critics = vec!["nav_flow", "style_craft"],
                critic_lesson = "Check filter controls at small/narrow window widths for wrapping.",
                ledger_path = &file
            )
            .as_ref(),
        )?;
        let updated = taste
            .call_method1("load_taste_ledger", (file,))?
            .getattr("data")?;
        assert_eq!(updated.get_item("verdict_history")?.len()?, 1);
        assert_eq!(updated.get_item("critic_misses")?.len()?, 2);
        assert!(
            updated
                .get_item("rejected_antipatterns")?
                .try_iter()?
                .any(|a| a
                    .unwrap()
                    .get_item("id")
                    .unwrap()
                    .contains("filter-trial-1")
                    .unwrap())
        );
        assert!(
            updated
                .get_item("critic_rubrics")?
                .get_item("nav_flow")?
                .extract::<Vec<String>>()?
                .iter()
                .any(|v| v.contains("wrapping"))
        );
        Ok(())
    })
}
#[test]
fn loading_telemetry() {
    client(|py| {
        let check = |name: &str, frames: V, home: bool| {
            rules(py.import("ui_design.invariants")?.call_method(
                "check_filmstrip_telemetry",
                (name, data(py, frames)?),
                kw!(py, is_home = home).as_ref(),
            )?)
        };
        let r = check(
            "synthetic_cold",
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
        )?;
        for name in [
            "no_settled_loading_leak",
            "no_cross_frame_row_jump",
            "no_stale_home_footer",
            "no_raw_internal_ids",
        ] {
            assert!(r.contains(&format!("loading.{name}")), "{r:?}");
        }
        assert!(check("synthetic_clean",json!([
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
                "visible_texts": ["Home > Black Lotus", "Silithus", "Cenarion Circle", "Home", "More"]},]),false)?.is_empty());
        assert!(
            check(
                "complete",
                json!([{"bar_shown":true,"bar_text":"100%","ui_waiting":false}]),
                true
            )?
            .is_empty()
        );
        assert_eq!(
            check(
                "synthetic_ellipsis",
                json!([{"bar_shown":false,"bar_text":"","ui_waiting":false,"placeholder_texts":[],"row_ys":[],"visible_texts":["Home","Things","…"]}]),
                true
            )?,
            ["loading.no_settled_loading_leak"]
        );
        Ok(())
    })
}
#[test]
fn filmstrip_suite_and_cli() {
    client(|py| {
        let f = py.import("ui_design.filmstrips")?;
        assert!(f.getattr("SUITES")?.contains("compendium_loading")?);
        let args = py
            .import("ui_design.cli")?
            .call_method0("build_parser")?
            .call_method1(
                "parse_args",
                (vec![
                    "filmstrip",
                    "--suite",
                    "compendium_loading",
                    "--out",
                    "out_dir",
                    "--only",
                    "01_cold_home",
                    "--compare",
                    "before.json",
                ],),
            )?;
        assert!(
            args.getattr("cmd")?.eq("filmstrip")? && args.getattr("compare")?.eq("before.json")?
        );
        assert_eq!(
            args.getattr("only")?.extract::<Vec<String>>()?,
            ["01_cold_home"]
        );
        let code = fs::read_to_string(root().join("tools/ui_design/audit_workflow.py"))?;
        py.import("builtins")?.call_method1(
            "compile",
            (
                code,
                "audit_workflow.py",
                "exec",
                py.import("ast")?.getattr("PyCF_ALLOW_TOP_LEVEL_AWAIT")?,
            ),
        )?;
        let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
        let dir: PathBuf = tmp.getattr("name")?.extract()?;
        let before = dir.join("before.json");
        let after = dir.join("after.json");
        let mut rows=[("01_cold_home","loading.no_settled_loading_leak","stuck"),("03_cold_item_cache","loading.no_cross_frame_row_jump","jump")].map(|(name,rule,m)|json!({"name":name,"violations":[{"rule":rule,"screen":name,"severity":"error","message":m}]}));
        let write = |p: &Path, rows: &[V]| {
            fs::write(
                p,
                json!({"suite":"compendium_loading","scenarios":rows}).to_string(),
            )
        };
        write(&before, &rows)?;
        for row in &mut rows {
            row["violations"] = json!([])
        }
        for n in [2, 1] {
            write(&after, &rows[..n])?;
            let d = f.call_method1(
                "compare_filmstrip_suites",
                (path(py, &before)?, path(py, &after)?),
            )?;
            assert!(d.get_item("before_total")?.eq(n)? && d.get_item("before_full_total")?.eq(2)?);
            assert!(d.get_item("after_total")?.eq(0)? && d.get_item("improved")?.is_truthy()?);
            assert!(d.get_item("all_clear")?.eq(n == 2)?);
            assert_eq!(
                d.get_item("unrun_before_scenarios")?
                    .extract::<Vec<String>>()?,
                vec!["03_cold_item_cache"; 2 - n]
            );
        }
        Ok(())
    })
}
#[test]
fn live_invariants_and_review() {
    client(|py| {
        let screen = "counter:front";
        let api = py.import("ui_design.invariants")?;
        let sim = py
            .import("wowsim.native")?
            .call_method1("populated_session", ("medium",))?;
        sim.call_method1("snapshot", ("populated",))?;
        let restore = || sim.call_method1("restore", ("populated",));
        let check = || api.call_method1("check_screen_invariants", (&sim, screen, "populated"));
        let go = || -> PyResult<()> {
            sim.call_method1("goto", (screen,))?;
            sim.call_method1("tick", (0.05, 4))?;
            Ok(())
        };
        restore()?;
        sim.call_method1(
            "script",
            ("FIRE('AUCTION_HOUSE_SHOW'); AddBagItem(2318,10)",),
        )?;
        sim.call_method1("tick", (0.05, 4))?;
        go()?;
        let report = check()?;
        for v in report.get_item(0)?.try_iter()? {
            assert!(!v?.getattr("severity")?.eq("error")?, "{report}")
        }
        assert!(
            report
                .get_item(1)?
                .get_item("has_side_panel")?
                .is_truthy()?
        );
        let crawl = api.call_method(
            "crawl_screen_input",
            (&sim, screen),
            kw!(py, max_pad_steps = 3).as_ref(),
        )?;
        assert!(
            crawl.getattr("passed")?.is_truthy()?
                && crawl.getattr("pad_unique_stops")?.len()? >= 2
                && crawl.getattr("mouse_legend_hidden")?.is_truthy()?,
            "{crawl}"
        );
        sim.call_method1(
            "script",
            (r#"local tools = WC.Kept("RowOwners")
for name, owner in pairs(tools or {}) do
    if name == "Counter" and owner and owner.items then
        owner.items[#owner.items + 1] = {
            kind = "door",
            key = "bad_dual",
            ident = "bad_dual",
            name = "Bad Dual Row",
            go = { kind = "sell" },
            press = { words = "Sell", hold = 0.8, fn = function() end },
        }
        break
    end
end"#,),
        )?;
        let dual = || -> PyResult<bool> {
            Ok(rules(check()?.get_item(0)?)?
                .iter()
                .any(|s| s == "input.no_press_and_hold"))
        };
        assert!(dual()?);
        restore()?;
        go()?;
        assert!(!dual()?);
        let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
        let out = path(py, tmp.getattr("name")?.extract::<PathBuf>()?.join("run1"))?;
        let packet = py.import("ui_design.packet")?;
        restore()?;
        let before = packet.call_method(
            "build_design_packet",
            (vec![screen], &out),
            kw!(
                py,
                goal_text = "Verify packet + diff pipeline",
                include_gold_siblings = false,
                states = ("populated",),
                sim = &sim
            )
            .as_ref(),
        )?;
        assert!(
            before
                .get_item("brief_path")?
                .extract::<PathBuf>()?
                .is_file()
        );
        assert!(
            before
                .get_item("before_manifest")?
                .get_item("sheet_path")?
                .extract::<PathBuf>()?
                .is_file()
        );
        restore()?;
        let review = packet.call_method(
            "build_review_pack",
            (before.get_item("before_dir")?, vec![screen], out),
            kw!(
                py,
                design_id = "smoke-check",
                states = ("populated",),
                sim = &sim
            )
            .as_ref(),
        )?;
        assert!(
            review.get_item("mechanical_passed")?.is_truthy()?,
            "{review}"
        );
        for p in ["diff_sheet_path", "review_md"] {
            assert!(review.get_item(p)?.extract::<PathBuf>()?.is_file());
        }
        sim.call_method0("close")?;
        Ok(())
    })
}
