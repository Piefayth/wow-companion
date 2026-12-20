//! Executable UI design laws and live gamepad/mouse input crawler on Session.
use super::*;
use regex::Regex;
use serde::Serialize;

/// Files that legitimately define visual primitives (exempt from page-level raw-texture lint).
pub const STYLE_PRIMITIVE_FILES: &[&str] = &[
    "Style.lua",
    "StyleControls.lua",
    "StyleTip.lua",
    "StyleSummary.lua",
    "StyleList.lua",
    "Window.lua",
    "Drawer.lua",
    "ChatTab.lua",
    "ScrollBar.lua",
    "ConvLooks.lua",
    "ConvMenu.lua",
    "Chart.lua",
    "Map.lua",
    "MapView.lua",
    "Panel.lua",
    "PanelBuild.lua",
    "Transcript.lua",
    "ChatWheel.lua",
    "Pad.lua",
    "Lamp.lua",
];

/// Screens that must show a populated side/detail panel in full/medium layout.
pub const SPLIT_PANE_SCREENS: &[&str] = &[
    "compendium:home",
    "compendium:zone",
    "counter:front",
    "counter:sell",
    "counter:posts",
    "mailbox:inbox",
    "errands:front",
];

pub const DEFAULT_SWEEP_SCREENS: &[&str] = &[
    "compendium:home",
    "compendium:zone",
    "counter:front",
    "counter:sell",
    "mailbox:inbox",
    "errands:front",
    "agent:chat",
];

#[derive(Clone, Debug, Serialize)]
pub struct Violation {
    pub rule: String,
    pub severity: String,
    pub screen: String,
    pub message: String,
    pub evidence: V,
}

#[derive(Clone, Debug)]
pub struct CrawlReport {
    pub screen: String,
    pub pad_steps: usize,
    pub pad_unique_stops: Vec<String>,
    pub door_pushed: bool,
    pub door_pop_restored_ident: Option<bool>,
    pub mouse_hovers: usize,
    pub mouse_legend_hidden: Option<bool>,
    pub violations: Vec<Violation>,
}

impl CrawlReport {
    fn new(screen: &str) -> Self {
        Self {
            screen: screen.to_owned(),
            pad_steps: 0,
            pad_unique_stops: Vec::new(),
            door_pushed: false,
            door_pop_restored_ident: None,
            mouse_hovers: 0,
            mouse_legend_hidden: None,
            violations: Vec::new(),
        }
    }

    pub fn passed(&self) -> bool {
        !self.violations.iter().any(|v| v.severity == "error")
    }

    pub fn to_json(&self) -> V {
        json!({
            "screen": self.screen,
            "pad_steps": self.pad_steps,
            "pad_unique_stops": self.pad_unique_stops,
            "door_pushed": self.door_pushed,
            "door_pop_restored_ident": self.door_pop_restored_ident,
            "mouse_hovers": self.mouse_hovers,
            "mouse_legend_hidden": self.mouse_legend_hidden,
            "violations": self.violations,
            "passed": self.passed(),
        })
    }
}

#[derive(Clone, Debug)]
pub struct InvariantReport {
    pub screens_checked: Vec<String>,
    pub violations: Vec<Violation>,
    pub crawls: Vec<CrawlReport>,
    pub metrics: V,
}

impl InvariantReport {
    pub fn errors(&self) -> Vec<&Violation> {
        self.violations
            .iter()
            .filter(|v| v.severity == "error")
            .collect()
    }

    pub fn warnings(&self) -> Vec<&Violation> {
        self.violations
            .iter()
            .filter(|v| v.severity == "warn")
            .collect()
    }

    pub fn passed(&self) -> bool {
        self.errors().is_empty() && self.crawls.iter().all(CrawlReport::passed)
    }

    pub fn to_json(&self) -> V {
        let crawls: Vec<V> = self.crawls.iter().map(CrawlReport::to_json).collect();
        json!({
            "passed": self.passed(),
            "error_count": self.errors().len(),
            "warning_count": self.warnings().len(),
            "screens_checked": self.screens_checked,
            "violations": self.violations,
            "crawls": crawls,
            "metrics": self.metrics,
        })
    }
}

pub struct ScreenCheck {
    pub violations: Vec<Violation>,
    pub metrics: V,
}

fn lua_array(v: &V) -> &[V] {
    v.as_array().map(Vec::as_slice).unwrap_or_default()
}

fn lua_strings(v: &V) -> Vec<String> {
    lua_array(v)
        .iter()
        .map(|item| {
            item.as_str()
                .map_or_else(|| item.to_string(), ToOwned::to_owned)
        })
        .collect()
}

fn diagnostics(s: &mut Session) -> Result<(Vec<String>, Vec<String>)> {
    let diag = s
        .sim
        .eval_json("return Diagnostics()", "@ui_design_diag.lua", &V::Null)?;
    Ok((
        lua_strings(&diag["errors"]),
        lua_strings(&diag["problems"]),
    ))
}

pub fn clear_diagnostics(s: &mut Session) -> Result<()> {
    s.sim
        .eval_json("Diagnostics(true)", "@ui_design_clear.lua", &V::Null)?;
    Ok(())
}

/// Static style guide check on page Lua files (`docs/ui-style.md` §2).
pub fn check_style_purity(lua_paths: &[PathBuf], repo_root: &Path) -> Result<Vec<Violation>> {
    let re_color = Regex::new(r":SetColorTexture\s*\(").unwrap();
    let re_style_token = Regex::new(r":SetColorTexture\s*\(\s*(?:S|Style|WC\.Style)\.").unwrap();
    let re_create_font = Regex::new(r"\bCreateFont\s*\(").unwrap();
    let re_set_font = Regex::new(r":SetFont\s*\(").unwrap();

    let mut violations = Vec::new();
    for path in lua_paths {
        if !wowsim_core::record::is_file(&path)
            || !path
                .extension()
                .and_then(|e| e.to_str())
                .is_some_and(|e| e.eq_ignore_ascii_case("lua"))
        {
            continue;
        }
        if path
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|name| STYLE_PRIMITIVE_FILES.contains(&name))
        {
            continue;
        }
        let rel = path
            .strip_prefix(repo_root)
            .unwrap_or(path)
            .to_string_lossy()
            .replace('\\', "/");
        let raw = wowsim_core::record::read(path)?;
        let text = String::from_utf8_lossy(&raw);
        let text = text.strip_prefix('\u{feff}').unwrap_or(&text);
        for (idx, line) in text.lines().enumerate() {
            let line_no = idx + 1;
            let code = line.split("--").next().unwrap_or_default();
            if code.trim().is_empty() {
                continue;
            }
            if re_color.is_match(code) {
                let severity = if re_style_token.is_match(code) {
                    "warn"
                } else {
                    "error"
                };
                violations.push(Violation {
                    rule: "style.no_raw_color_texture".into(),
                    severity: severity.into(),
                    screen: rel.clone(),
                    message: format!(
                        "{rel}:{line_no} calls :SetColorTexture directly outside Style.lua (compose WC.Style parts instead)"
                    ),
                    evidence: json!({"file": rel, "line": line_no, "code": code.trim()}),
                });
            }
            if re_create_font.is_match(code) {
                violations.push(Violation {
                    rule: "style.no_raw_font_object".into(),
                    severity: "error".into(),
                    screen: rel.clone(),
                    message: format!("{rel}:{line_no} calls CreateFont directly outside Style.lua"),
                    evidence: json!({"file": rel, "line": line_no, "code": code.trim()}),
                });
            }
            if re_set_font.is_match(code) {
                violations.push(Violation {
                    rule: "style.no_raw_set_font".into(),
                    severity: "warn".into(),
                    screen: rel.clone(),
                    message: format!(
                        "{rel}:{line_no} calls :SetFont directly outside Style.lua (use Style font faces)"
                    ),
                    evidence: json!({"file": rel, "line": line_no, "code": code.trim()}),
                });
            }
        }
    }
    Ok(violations)
}

pub fn inspect_live_screen(s: &mut Session) -> Result<V> {
    Ok(s.sim
        .eval_json(include_str!("inspect.lua"), "@ui_design_inspect.lua", &V::Null)?)
}

/// Evaluate all deterministic runtime + layout invariants from a storyboard capture's `meta`
/// and the live session state.
pub fn check_captured_invariants(
    s: &mut Session,
    screen: &str,
    state: &str,
    require_side_panel: Option<bool>,
    meta: &V,
) -> Result<(Vec<Violation>, V)> {
    let mut violations = Vec::new();
    let label = format!("{screen}@{state}");

    let errors = lua_strings(&meta["lua_errors"]);
    if !errors.is_empty() {
        let sample: Vec<_> = errors.iter().take(5).cloned().collect();
        violations.push(Violation {
            rule: "runtime.zero_lua_errors".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: format!("{} Lua error(s) on {label}: {}", errors.len(), errors[0]),
            evidence: json!({"errors": sample}),
        });
    }
    let problems = lua_strings(&meta["wc_problems"]);
    if !problems.is_empty() {
        let sample: Vec<_> = problems.iter().take(5).cloned().collect();
        violations.push(Violation {
            rule: "runtime.zero_wc_problems".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: format!(
                "{} WC.Problem(s) on {label}: {}",
                problems.len(),
                problems[0]
            ),
            evidence: json!({"problems": sample}),
        });
    }

    let info = inspect_live_screen(s)?;

    let lit_rows = info["lit_rows"].as_u64().unwrap_or(0);
    if lit_rows > 1 {
        violations.push(Violation {
            rule: "nav.single_cursor".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: format!(
                "{lit_rows} lit/chosen rows shown simultaneously (docs/ui-style.md §4: one cursor only)"
            ),
            evidence: json!({"lit_rows": lit_rows}),
        });
    }

    for bad in lua_array(&info["dual_press_hold"]) {
        let who = bad["name"]
            .as_str()
            .filter(|s| !s.is_empty())
            .or_else(|| bad["ident"].as_str())
            .unwrap_or_default();
        violations.push(Violation {
            rule: "input.no_press_and_hold".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: format!(
                "Row '{who}' exposes BOTH press/navigate and hold (never combine press-to-navigate with hold-to-action)"
            ),
            evidence: bad.clone(),
        });
    }

    for bad in lua_array(&info["focusable_labels"]) {
        let who = bad["name"]
            .as_str()
            .filter(|s| !s.is_empty())
            .or_else(|| bad["ident"].as_str())
            .unwrap_or_default();
        violations.push(Violation {
            rule: "nav.headings_never_stops".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: format!("Heading/label '{who}' is focusable (docs/ui-style.md §3)"),
            evidence: bad.clone(),
        });
    }

    for bad in lua_array(&info["dash_unknowns"]) {
        let text = bad["text"].as_str().unwrap_or_default();
        violations.push(Violation {
            rule: "style.unknown_uses_question_mark".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: format!(
                "Cell uses '{text}' instead of Style.UNKNOWN ('?') (docs/ui-style.md §3)"
            ),
            evidence: bad.clone(),
        });
    }

    if info["mouse_mode"] == true && info["legend_shown"] == true {
        violations.push(Violation {
            rule: "input.mouse_hides_legend".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: "Gamepad legend is still visible in mouse mode (docs/ui-style.md §1)".into(),
            evidence: json!({}),
        });
    }

    let mut audit_issues: Vec<V> = Vec::new();
    audit_issues.extend(lua_array(&meta["overlaps"]).iter().cloned());
    audit_issues.extend(lua_array(&meta["overflows"]).iter().cloned());
    if !audit_issues.is_empty() {
        let sample: Vec<_> = audit_issues.iter().take(5).cloned().collect();
        violations.push(Violation {
            rule: "layout.zero_sanity_issues".into(),
            severity: "warn".into(),
            screen: label.clone(),
            message: format!(
                "{} layout sanity issue(s) in the native layout",
                audit_issues.len()
            ),
            evidence: json!({"sample": sample}),
        });
    }

    let must_have_side = require_side_panel.unwrap_or_else(|| {
        SPLIT_PANE_SCREENS.contains(&screen) && !matches!(state, "narrow" | "empty")
    });
    let has_side = info["has_side_panel"] == true;
    let side_texts = info["side_panel_text_count"].as_u64().unwrap_or(0);
    let side_w = info["side_panel_w"].as_f64().unwrap_or(0.0);
    let side_h = info["side_panel_h"].as_f64().unwrap_or(0.0);
    if must_have_side && !has_side {
        violations.push(Violation {
            rule: "space.split_pane_preserves_side_panel".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: format!(
                "Split-pane screen '{screen}' lost its side panel (0 visible right-hand panel regions)"
            ),
            evidence: json!({"side_panel_w": side_w, "side_panel_h": side_h, "side_panel_texts": side_texts}),
        });
    } else if must_have_side && side_texts == 0 {
        violations.push(Violation {
            rule: "space.side_panel_has_content".into(),
            severity: "warn".into(),
            screen: label.clone(),
            message: format!(
                "Side panel on '{label}' is visible ({side_w:.0}x{side_h:.0}) but renders 0 text strings"
            ),
            evidence: json!({"side_panel_w": side_w, "side_panel_h": side_h}),
        });
    }

    let non_blank_coverage = meta["non_blank_coverage"].as_f64().unwrap_or(0.0);
    let pixel_std = meta["pixel_std"].as_f64().unwrap_or(0.0);
    if non_blank_coverage < 0.05 || pixel_std < 3.0 {
        violations.push(Violation {
            rule: "render.non_blank_window".into(),
            severity: "error".into(),
            screen: label.clone(),
            message: format!(
                "Rendered window on '{label}' appears blank (non_blank_coverage={non_blank_coverage:.3}, pixel_std={pixel_std:.2})"
            ),
            evidence: json!({"non_blank_coverage": non_blank_coverage, "pixel_std": pixel_std}),
        });
    }

    let metrics = json!({
        "screen": screen,
        "state": state,
        "owner_kind": info["owner_kind"],
        "item_count": info["item_count"].as_u64().unwrap_or(0),
        "stop_count": info["stop_count"].as_u64().unwrap_or(0),
        "has_side_panel": has_side,
        "side_panel_texts": side_texts,
        "non_blank_coverage": meta["non_blank_coverage"],
        "pixel_std": meta["pixel_std"],
        "audit_issue_count": audit_issues.len(),
    });

    Ok((violations, metrics))
}

pub fn check_screen_invariants(
    s: &mut Session,
    screen: &str,
    state: &str,
    require_side_panel: Option<bool>,
) -> Result<ScreenCheck> {
    let (meta, _) = storyboard::capture::snapshot_meta(s, None)?;
    let (violations, metrics) =
        check_captured_invariants(s, screen, state, require_side_panel, &meta)?;
    Ok(ScreenCheck {
        violations,
        metrics,
    })
}

fn value_as_ident(v: &V) -> Option<String> {
    match v {
        V::Null => None,
        V::String(s) if !s.is_empty() => Some(s.clone()),
        V::Number(n) => Some(n.to_string()),
        V::Bool(b) => Some(b.to_string()),
        _ => None,
    }
}

/// Drive gamepad + mouse input on the open screen. Returns `Ok(None)` for screens without list
/// cursor navigation (`agent:chat`).
pub fn crawl_screen_input(
    s: &mut Session,
    screen: &str,
    max_pad_steps: usize,
    test_door_roundtrip: bool,
) -> Result<Option<CrawlReport>> {
    if screen == "agent:chat" {
        return Ok(None);
    }

    let mut report = CrawlReport::new(screen);
    let err_before = diagnostics(s)?.0.len();

    // Phase A: Gamepad D-pad traversal
    s.run(&json!({"op": "mode", "mode": "controller"}))?;
    s.tick(0.05, 2)?;

    let mut seen_stops: Vec<String> = Vec::new();
    let start_info = inspect_live_screen(s)?;
    if let Some(ch) = value_as_ident(&start_info["chosen"]) {
        seen_stops.push(ch);
    }

    for _ in 0..max_pad_steps {
        let pressed = s.run(&json!({"op": "pad", "button": "DOWN"}))?;
        if pressed != V::Bool(true) {
            return Err("DOWN button press was not dispatched".into());
        }
        s.tick(0.05, 1)?;
        report.pad_steps += 1;
        let cur = inspect_live_screen(s)?;
        let lit_rows = cur["lit_rows"].as_u64().unwrap_or(0);
        if lit_rows > 1 {
            report.violations.push(Violation {
                rule: "crawl.single_cursor_during_walk".into(),
                severity: "error".into(),
                screen: screen.into(),
                message: format!(
                    "D-pad down step {} left {lit_rows} lit rows",
                    report.pad_steps
                ),
                evidence: json!({}),
            });
        }
        if let Some(ch) = value_as_ident(&cur["chosen"])
            && !seen_stops.contains(&ch)
        {
            seen_stops.push(ch);
        }
    }

    for _ in 0..max_pad_steps {
        s.run(&json!({"op": "pad", "button": "UP"}))?;
    }
    s.tick(0.05, 2)?;
    report.pad_unique_stops = seen_stops;

    // Phase B: Door push/pop round-trip
    if test_door_roundtrip {
        let cur = inspect_live_screen(s)?;
        if cur["chosen_door"] == true {
            let before_ident = value_as_ident(&cur["chosen"]);
            let before_depth = cur["nav_depth"].as_u64().unwrap_or(0);
            s.run(&json!({"op": "pad", "button": "CROSS"}))?;
            s.tick(0.05, 3)?;
            let inside = inspect_live_screen(s)?;
            if inside["nav_depth"].as_u64().unwrap_or(0) > before_depth {
                report.door_pushed = true;
                s.run(&json!({"op": "pad", "button": "CIRCLE"}))?;
                s.tick(0.05, 3)?;
                let back = inspect_live_screen(s)?;
                let back_depth = back["nav_depth"].as_u64().unwrap_or(0);
                let back_ident = value_as_ident(&back["chosen"]);
                let restored = back_depth == before_depth && back_ident == before_ident;
                report.door_pop_restored_ident = Some(restored);
                if !restored {
                    report.violations.push(Violation {
                        rule: "nav.pop_restores_cursor_ident".into(),
                        severity: "error".into(),
                        screen: screen.into(),
                        message: format!(
                            "Circle back did not restore prior cursor: expected depth={before_depth} ident={before_ident:?}, got depth={back_depth} ident={back_ident:?}"
                        ),
                        evidence: json!({}),
                    });
                }
            }
        }
    }

    // Phase C: Mouse hover & legend-hiding check
    s.run(&json!({"op": "mode", "mode": "mouse"}))?;
    s.tick(0.05, 2)?;
    let m_info = inspect_live_screen(s)?;
    let legend_hidden = m_info["legend_shown"] != true;
    report.mouse_legend_hidden = Some(legend_hidden);
    if !legend_hidden {
        report.violations.push(Violation {
            rule: "input.mouse_hides_legend".into(),
            severity: "error".into(),
            screen: screen.into(),
            message: "Gamepad legend remained shown after switching to mouse mode".into(),
            evidence: json!({}),
        });
    }

    let region = s.run(&json!({"op": "region", "name": "WowCompanionLog"}))?;
    let rect = lua_array(&region["wow_rect"]);
    let screen_h = s
        .sim
        .eval_json(
            "return select(2, GetPhysicalScreenSize())",
            "@ui_design_screen_h.lua",
            &V::Null,
        )?
        .as_f64()
        .unwrap_or(s.height as f64);
    if rect.len() == 4 {
        let left = rect[0].as_f64().unwrap_or(0.0);
        let bottom = rect[1].as_f64().unwrap_or(0.0);
        let width = rect[2].as_f64().unwrap_or(0.0);
        let height = rect[3].as_f64().unwrap_or(0.0);
        if width > 100.0 && height > 100.0 {
            for frac_y in [0.25, 0.40, 0.55, 0.70] {
                let sx = left + width * 0.22;
                let wow_y = bottom + height - height * frac_y;
                let sy = screen_h - wow_y;
                s.run(&json!({"op": "mouse", "action": "move", "x": sx, "y": sy}))?;
                s.tick(0.02, 1)?;
                report.mouse_hovers += 1;
            }
        }
    }

    // Restore gamepad mode cleanly
    s.run(&json!({"op": "mode", "mode": "controller"}))?;
    s.tick(0.05, 2)?;

    let errs_after = diagnostics(s)?.0;
    if errs_after.len() > err_before {
        let new_errs: Vec<_> = errs_after[err_before..].iter().take(5).cloned().collect();
        report.violations.push(Violation {
            rule: "crawl.zero_lua_errors".into(),
            severity: "error".into(),
            screen: screen.into(),
            message: format!(
                "Input crawl triggered {} Lua error(s): {}",
                errs_after.len() - err_before,
                new_errs[0]
            ),
            evidence: json!({"errors": new_errs}),
        });
    }

    let stop_count = start_info["stop_count"].as_u64().unwrap_or(0);
    if stop_count > 1 && report.pad_unique_stops.len() < 2 {
        report.violations.push(Violation {
            rule: "crawl.dpad_advances_cursor".into(),
            severity: "error".into(),
            screen: screen.into(),
            message: format!(
                "Screen '{screen}' reports {stop_count} stops but D-pad crawl visited only {} unique stop(s)",
                report.pad_unique_stops.len()
            ),
            evidence: json!({"stop_count": stop_count, "visited": report.pad_unique_stops}),
        });
    }

    Ok(Some(report))
}

pub fn run_invariant_sweep(
    addon_root: &Path,
    repo_root: &Path,
    screens: &[String],
    crawl_input: bool,
    purity_paths: &[PathBuf],
    window_size: &str,
) -> Result<InvariantReport> {
    let target_screens: Vec<String> = if screens.is_empty() {
        DEFAULT_SWEEP_SCREENS
            .iter()
            .map(|s| (*s).to_owned())
            .collect()
    } else {
        screens.to_vec()
    };

    let mut report = InvariantReport {
        screens_checked: Vec::new(),
        violations: Vec::new(),
        crawls: Vec::new(),
        metrics: json!({}),
    };

    if !purity_paths.is_empty() {
        report
            .violations
            .extend(check_style_purity(purity_paths, repo_root)?);
    }

    let pack = pack::Pack::load(addon_root, &[])?;
    let mut screen_metrics = serde_json::Map::new();
    with_session(&pack, |s| {
        boot_populated(s, window_size)?;
        for scr in &target_screens {
            clear_diagnostics(s)?;
            storyboard::capture::goto_screen(s, scr)?;
            s.tick(0.05, 4)?;
            report.screens_checked.push(scr.clone());
            let checked = check_screen_invariants(s, scr, "populated", None)?;
            report.violations.extend(checked.violations);
            screen_metrics.insert(scr.clone(), checked.metrics);
            if crawl_input
                && let Some(cr) = crawl_screen_input(s, scr, 8, true)?
            {
                report.crawls.push(cr);
            }
        }
        Ok(())
    })?;

    report.metrics = json!({"screens": screen_metrics});
    Ok(report)
}
