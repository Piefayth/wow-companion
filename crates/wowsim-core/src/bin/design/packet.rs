//! Visual Anchor Design Packets and Before/After/Diff Review Packs for UI design loops.
use super::*;
use image::{Image, sheet};
use invariants::{
    check_screen_invariants, check_style_purity, clear_diagnostics, crawl_screen_input, goto_screen,
};
use taste::TasteLedger;

const STYLE_PART_QUICK_REF: &str = "\
## WC.Style Quick Part Catalog (addon/WowCompanion/Style.lua)
Compose ONLY these parts — never ad-hoc SetColorTexture / custom fonts / foreign frames:
- Lists & Rows: `Style.List`, `Style.Container`, `Style.Lamp`, `Style.Ember`, `Style.RowHover`, `Style.Inert`, `Style.StateRow`, `Style.Charge`
- Headers & Nav: `WC.PageHeader`, `Style.Trail`, `Style.Chips`, `Style.Heading`, `Style.Legend`
- Controls: `Style.Button` / `Style.ButtonLook` (`SetLabel(text, also)` fixes width), `Style.Field`, `Style.FieldBox`, `Style.AreaBox`, `Style.MoneyField`, `Style.NumberField`
- Details & Info: `Style.TipBlock` / `Style.ItemTip`, `Style.Summary`, `Style.Bar`, `Style.Progress`, `Style.Icon` / `Style.IconDim`, `WC.Chart`
- Grounds & Rules: `Style.Well`, `Style.Stone`, `Style.PageRock`, `Style.VineLine`, `Style.VineJoin`, `Style.Spine`, `Style.Hairline`, `Style.Hairframe`
- Formatters & Constants: `Style.UNKNOWN` (\"?\"), `Style.Money`, `Style.Count`, `Style.Yards`, `Style.Ago`, `Style.Clock`, `Style.PANEL_PAD`, `Style.CLEAR`, `Style.HEAD_PAD`, `Style.HEAD_END`, `Style.SPLIT`
";

fn slugify(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut prev_sep = true;
    for ch in text.chars() {
        let low = ch.to_ascii_lowercase();
        if low.is_ascii_alphanumeric() {
            out.push(low);
            prev_sep = false;
        } else if !prev_sep {
            out.push('_');
            prev_sep = true;
        }
    }
    let trimmed = out.trim_matches('_');
    if trimmed.is_empty() {
        "frame".into()
    } else {
        trimmed.into()
    }
}

pub fn capture_slug(screen: &str, state: &str) -> String {
    format!("{}__{}", slugify(screen), slugify(state))
}

pub fn capture_screen_set(
    s: &mut Session,
    screens: &[String],
    out_dir: &Path,
    states: &[String],
    crawl: bool,
) -> Result<V> {
    fs::create_dir_all(out_dir)?;

    let mut entries: Vec<V> = Vec::new();
    let mut sheet_images: Vec<(String, Image)> = Vec::new();
    let mut invariants_by_screen = serde_json::Map::new();
    let mut crawls_by_screen = serde_json::Map::new();
    let mut png_map = serde_json::Map::new();

    for scr in screens {
        for st in states {
            clear_diagnostics(s)?;
            let mode = if st == "mouse" { "mouse" } else { "controller" };
            s.run(&json!({"op": "mode", "mode": mode}))?;
            goto_screen(s, scr)?;
            s.tick(0.05, 4)?;

            let t0 = Instant::now();
            let slug = capture_slug(scr, st);
            let png_name = format!("{slug}.png");
            let png_path = out_dir.join(&png_name);
            let checked = check_screen_invariants(s, scr, st, None, Some(&png_path))?;
            let wall_ms = (t0.elapsed().as_secs_f64() * 10000.0).round() / 10.0;

            let has_err = checked.violations.iter().any(|v| v.severity == "error");
            let has_warn = checked.violations.iter().any(|v| v.severity == "warn");
            let status = if has_err {
                "FAIL"
            } else if has_warn {
                "WARN"
            } else {
                "PASS"
            };

            let key = format!("{scr}@{st}");
            invariants_by_screen.insert(
                key.clone(),
                json!({
                    "passed": !has_err,
                    "violations": checked.violations,
                    "metrics": checked.metrics,
                }),
            );

            if crawl && st == "populated" && scr != "agent:chat" {
                let cr = crawl_screen_input(s, scr, 8, true)?;
                crawls_by_screen.insert(scr.clone(), serde_json::to_value(cr)?);
            }

            png_map.insert(key, json!(png_path.to_string_lossy()));

            let mut entry = checked.audit;
            entry["screen"] = json!(scr);
            entry["state"] = json!(st);
            entry["slug"] = json!(slug);
            entry["title"] = json!(format!("{scr} ({st})"));
            entry["png_path"] = json!(png_name);
            entry["width"] = json!(checked.image.w);
            entry["height"] = json!(checked.image.h);
            entry["wall_ms"] = json!(wall_ms);
            entry["lua_errors"] = json!(checked.lua_errors);
            entry["wc_problems"] = json!(checked.wc_problems);
            entry["non_blank_coverage"] = checked.metrics["non_bg"].clone();
            entry["pixel_std"] = checked.metrics["std_luma"].clone();
            entry["status"] = json!(status);

            sheet_images.push((format!("{scr}  {st}  {status}"), checked.image));
            entries.push(entry);
        }
    }

    let sheet_path = out_dir.join("contact_sheet.png");
    let sheet_str = if sheet_images.is_empty() {
        String::new()
    } else {
        let cells: Vec<(String, Option<&Image>)> = sheet_images
            .iter()
            .map(|(label, img)| (label.clone(), Some(img)))
            .collect();
        sheet(&sheet_path, cells.len().min(3), &cells)?;
        sheet_path.to_string_lossy().into_owned()
    };

    let manifest = json!({
        "out_dir": out_dir.to_string_lossy(),
        "sheet_path": sheet_str,
        "entries": entries,
        "pngs": png_map,
        "invariants": invariants_by_screen,
        "crawls": crawls_by_screen,
    });
    let mut text = serde_json::to_string_pretty(&manifest)?;
    text.push('\n');
    fs::write(out_dir.join("manifest.json"), &text)?;
    fs::write(out_dir.join("storyboard.json"), &text)?;
    Ok(manifest)
}

pub fn build_design_packet(
    addon_root: &Path,
    repo_root: &Path,
    target_screens: &[String],
    out_dir: &Path,
    goal_text: &str,
    include_gold_siblings: bool,
    states: &[String],
    window_size: &str,
) -> Result<V> {
    fs::create_dir_all(out_dir)?;
    let ledger = TasteLedger::load(&repo_root.join("docs/ui-taste.json"))?;

    let gold_screens: Vec<String> = if include_gold_siblings {
        ledger
            .relevant_gold(Some(target_screens))
            .into_iter()
            .filter_map(|g| g["screen"].as_str())
            .filter(|scr| !target_screens.iter().any(|t| t == scr))
            .map(ToOwned::to_owned)
            .collect()
    } else {
        Vec::new()
    };

    let before_dir = out_dir.join("before");
    let gold_dir = out_dir.join("gold_siblings");
    let pack = pack::Pack::load(addon_root, &[])?;
    let (before_manifest, gold_manifest) = with_session(&pack, |s| {
        boot_populated(s, window_size)?;
        let before = capture_screen_set(s, target_screens, &before_dir, states, true)?;
        let gold = if gold_screens.is_empty() {
            json!({})
        } else {
            capture_screen_set(s, &gold_screens, &gold_dir, &["populated".into()], false)?
        };
        Ok((before, gold))
    })?;

    let screen_list = target_screens
        .iter()
        .map(|s| format!("`{s}`"))
        .collect::<Vec<_>>()
        .join(", ");
    let mut brief_lines = vec![
        "# UI Design Anchor Packet".to_owned(),
        String::new(),
        format!("**Target screens:** {screen_list}"),
    ];
    if !goal_text.is_empty() {
        brief_lines.push(String::new());
        brief_lines.push("## Design Goal".to_owned());
        brief_lines.push(goal_text.to_owned());
    }

    brief_lines.push(String::new());
    brief_lines.push("## Rendered Visual References (INSPECT THESE WITH `read_file` BEFORE CODING)".to_owned());
    brief_lines.push(format!(
        "- Before contact sheet: `{}`",
        before_manifest["sheet_path"].as_str().unwrap_or_default()
    ));
    if let Some(pngs) = before_manifest["pngs"].as_object() {
        for (key, path) in pngs {
            brief_lines.push(format!(
                "- Target `{key}`: `{}`",
                path.as_str().unwrap_or_default()
            ));
        }
    }
    if let Some(sheet_str) = gold_manifest["sheet_path"]
        .as_str()
        .filter(|s| !s.is_empty())
    {
        brief_lines.push(format!("- Gold-standard sibling sheet: `{sheet_str}`"));
        if let Some(pngs) = gold_manifest["pngs"].as_object() {
            for (key, path) in pngs {
                brief_lines.push(format!(
                    "- Gold reference `{key}`: `{}`",
                    path.as_str().unwrap_or_default()
                ));
            }
        }
    }

    brief_lines.push(String::new());
    brief_lines.push(STYLE_PART_QUICK_REF.to_owned());
    brief_lines.push(String::new());
    brief_lines.push(ledger.format_designer_brief(Some(target_screens)));
    brief_lines.push(String::new());
    brief_lines.push("## Mandatory Verification Command Before Submitting Candidate".to_owned());
    brief_lines.push(format!(
        "```powershell\nwc-dev cargo run --manifest-path crates/wowsim-core/Cargo.toml --release --locked --bin wowsim -- design check --screens {}\n```",
        target_screens.join(" ")
    ));

    let brief_path = out_dir.join("DESIGN_PACKET.md");
    fs::write(&brief_path, format!("{}\n", brief_lines.join("\n")))?;

    let packet = json!({
        "brief_path": brief_path.to_string_lossy(),
        "before_dir": before_dir.to_string_lossy(),
        "before_manifest": before_manifest,
        "gold_manifest": gold_manifest,
        "target_screens": target_screens,
        "gold_screens": gold_screens,
    });
    let mut text = serde_json::to_string_pretty(&packet)?;
    text.push('\n');
    fs::write(out_dir.join("packet.json"), text)?;
    Ok(packet)
}

pub fn build_review_pack(
    addon_root: &Path,
    repo_root: &Path,
    before_dir: &Path,
    target_screens: &[String],
    out_dir: &Path,
    design_id: &str,
    states: &[String],
    purity_paths: &[PathBuf],
    window_size: &str,
) -> Result<V> {
    let after_dir = out_dir.join("after");
    let diff_dir = out_dir.join("diff");
    fs::create_dir_all(&diff_dir)?;

    let pack = pack::Pack::load(addon_root, &[])?;
    let after_manifest = with_session(&pack, |s| {
        boot_populated(s, window_size)?;
        capture_screen_set(s, target_screens, &after_dir, states, true)
    })?;

    let diff_report = storyboard::diff::compare(before_dir, &after_dir, &diff_dir, true)?;

    let purity_viols = if purity_paths.is_empty() {
        Vec::new()
    } else {
        check_style_purity(purity_paths, repo_root)?
    };

    let mut all_errors: Vec<V> = purity_viols
        .iter()
        .filter(|v| v.severity == "error")
        .map(serde_json::to_value)
        .collect::<std::result::Result<_, _>>()?;

    if let Some(invs) = after_manifest["invariants"].as_object() {
        for inv in invs.values() {
            if let Some(viols) = inv["violations"].as_array() {
                for v in viols {
                    if v["severity"] == "error" {
                        all_errors.push(v.clone());
                    }
                }
            }
        }
    }
    if let Some(crawls) = after_manifest["crawls"].as_object() {
        for cr in crawls.values() {
            if let Some(viols) = cr["violations"].as_array() {
                for v in viols {
                    if v["severity"] == "error" {
                        all_errors.push(v.clone());
                    }
                }
            }
        }
    }

    let diff_sheet = diff_report["diff_sheet"]
        .as_str()
        .unwrap_or_default()
        .to_owned();
    let gate_text = if all_errors.is_empty() {
        "PASS (0 errors)".to_owned()
    } else {
        format!("FAIL ({} errors)", all_errors.len())
    };

    let mut md = vec![
        format!("# UI Review Pack: {design_id}"),
        String::new(),
        format!("- **Mechanical Gate:** {gate_text}"),
        format!("- **Diff Sheet:** `{diff_sheet}`"),
        format!(
            "- **After Contact Sheet:** `{}`",
            after_manifest["sheet_path"].as_str().unwrap_or_default()
        ),
        String::new(),
    ];

    if !all_errors.is_empty() {
        md.push("## Blocking Mechanical Violations".to_owned());
        for err in &all_errors {
            md.push(format!(
                "- `{}` on `{}`: {}",
                err["rule"].as_str().unwrap_or_default(),
                err["screen"].as_str().unwrap_or_default(),
                err["message"].as_str().unwrap_or_default()
            ));
        }
        md.push(String::new());
    }

    md.push("## Visual Before / After / Diff Summary".to_owned());
    if let Some(entries) = diff_report["entries"].as_array() {
        for entry in entries {
            let screen = entry["screen"].as_str().unwrap_or_default();
            let state = entry["state"].as_str().unwrap_or_default();
            let status = entry["status"].as_str().unwrap_or_default();
            let ssim = entry["ssim"].as_f64().unwrap_or(0.0);
            let pct = entry["changed_ratio"].as_f64().unwrap_or(0.0) * 100.0;
            md.push(format!(
                "- `{screen}@{state}`: status=`{status}`, SSIM=`{ssim:.4}`, diff_pixels=`{pct:.2}%`"
            ));
        }
    }
    md.push(String::new());

    md.push("## Record Verdict (Feeds Back Into Self-Improving Taste Ledger)".to_owned());
    md.push("```powershell".to_owned());
    md.push(format!(
        "wc-dev cargo run --manifest-path crates/wowsim-core/Cargo.toml --release --locked --bin wowsim -- design verdict --id {design_id} --verdict approved --screens {} --feedback \"...\"",
        target_screens.join(" ")
    ));
    md.push("```".to_owned());

    let review_md = out_dir.join("REVIEW.md");
    fs::write(&review_md, format!("{}\n", md.join("\n")))?;

    let result = json!({
        "design_id": design_id,
        "mechanical_passed": all_errors.is_empty(),
        "error_count": all_errors.len(),
        "errors": all_errors,
        "after_manifest": after_manifest,
        "diff_sheet_path": diff_sheet,
        "diff_entries": diff_report["entries"],
        "review_md": review_md.to_string_lossy(),
    });
    let mut text = serde_json::to_string_pretty(&result)?;
    text.push('\n');
    fs::write(out_dir.join("review.json"), text)?;
    Ok(result)
}
