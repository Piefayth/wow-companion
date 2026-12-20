//! Self-improving Taste Ledger backed by `docs/ui-taste.json`.
use super::*;
use std::collections::BTreeSet;
use std::time::{SystemTime, UNIX_EPOCH};

pub struct TasteLedger {
    pub path: PathBuf,
    pub data: V,
}

pub struct VerdictInput<'a> {
    pub design_id: &'a str,
    pub verdict: &'a str,
    pub screens: &'a [String],
    pub feedback: &'a str,
    pub root_causes: &'a [String],
    pub promoted_invariants: &'a [String],
    pub missed_by_critics: &'a [String],
    pub critic_lesson: Option<&'a str>,
    pub screenshot_path: Option<&'a str>,
    pub model: Option<&'a str>,
}

pub fn utc_date_from_unix_secs(secs: i64) -> String {
    // Howard Hinnant's civil-from-days algorithm (Gregorian UTC date).
    let z = secs.div_euclid(86_400) + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = y + i64::from(m <= 2);
    format!("{year:04}-{m:02}-{d:02}")
}

fn today_iso() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64);
    utc_date_from_unix_secs(secs)
}

fn array<'a>(v: &'a V, key: &str) -> &'a [V] {
    v.get(key)
        .and_then(V::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default()
}

fn ensure_array<'a>(v: &'a mut V, key: &str) -> &'a mut Vec<V> {
    let obj = v.as_object_mut().expect("taste ledger root must be an object");
    if !obj.get(key).is_some_and(V::is_array) {
        obj.insert(key.to_owned(), V::Array(Vec::new()));
    }
    obj.get_mut(key).unwrap().as_array_mut().unwrap()
}

impl TasteLedger {
    pub fn load(path: &Path) -> Result<Self> {
        if !wowsim_core::record::is_file(&path) {
            return Err(format!("Taste ledger not found at {}", path.display()).into());
        }
        let data: V = serde_json::from_slice(&wowsim_core::record::read(path)?)?;
        Ok(Self {
            path: path.to_path_buf(),
            data,
        })
    }

    pub fn save(&self) -> Result<()> {
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent)?;
        }
        let mut text = serde_json::to_string_pretty(&self.data)?;
        text.push('\n');
        fs::write(&self.path, text)?;
        Ok(())
    }

    pub fn relevant_antipatterns(&self, screens: Option<&[String]>) -> Vec<&V> {
        let all = array(&self.data, "rejected_antipatterns");
        let Some(screens) = screens.filter(|s| !s.is_empty()) else {
            return all.iter().collect();
        };
        let want: BTreeSet<&str> = screens.iter().map(String::as_str).collect();
        let prefixes: BTreeSet<&str> = want
            .iter()
            .map(|s| s.split_once(':').map_or(*s, |(p, _)| p))
            .collect();
        all.iter()
            .filter(|ap| {
                let ap_screens = array(ap, "screens");
                ap_screens.iter().filter_map(V::as_str).any(|s| {
                    s == "*"
                        || want.contains(s)
                        || prefixes.contains(s.split_once(':').map_or(s, |(p, _)| p))
                })
            })
            .collect()
    }

    pub fn relevant_gold(&self, screens: Option<&[String]>) -> Vec<&V> {
        let all = array(&self.data, "gold_references");
        let Some(screens) = screens.filter(|s| !s.is_empty()) else {
            return all.iter().collect();
        };
        let want: BTreeSet<&str> = screens.iter().map(String::as_str).collect();
        let mut exact: Vec<&V> = all
            .iter()
            .filter(|g| g["screen"].as_str().is_some_and(|s| want.contains(s)))
            .collect();
        let others: Vec<&V> = all
            .iter()
            .filter(|g| !g["screen"].as_str().is_some_and(|s| want.contains(s)))
            .collect();
        let take_others = 2usize.max(4usize.saturating_sub(exact.len()));
        exact.extend(others.into_iter().take(take_others));
        exact
    }

    pub fn format_designer_brief(&self, screens: Option<&[String]>) -> String {
        let mut lines = vec!["## Companion UI Design Laws (Executable + Taste Ledger)".to_owned()];
        for p in array(&self.data, "design_principles") {
            let id = p["id"].as_str().unwrap_or_default();
            let rule = p["rule"].as_str().unwrap_or_default();
            let enforced = p["enforced_by"]
                .as_str()
                .filter(|s| !s.is_empty())
                .map_or_else(String::new, |e| format!(" [ENFORCED: {e}]"));
            lines.push(format!("- **{id}**{enforced}: {rule}"));
        }

        let gold = self.relevant_gold(screens);
        if !gold.is_empty() {
            lines.push(
                "\n## Gold-Standard Reference Screens (Match This Aesthetic & Density)".to_owned(),
            );
            for g in gold {
                let scr = g["screen"].as_str().unwrap_or_default();
                let why = g["why_kept"].as_str().unwrap_or_default();
                lines.push(format!("- `{scr}`: {why}"));
            }
        }

        let aps = self.relevant_antipatterns(screens);
        if !aps.is_empty() {
            lines.push("\n## Hard-Rejected Anti-Patterns (Never Repeat These)".to_owned());
            for ap in aps {
                let id = ap["id"].as_str().unwrap_or_default();
                let date = ap["date"].as_str().unwrap_or_default();
                let quote = ap["player_quote"].as_str().unwrap_or_default();
                lines.push(format!("- **{id}** ({date}): \"{quote}\""));
                for rc in array(ap, "root_causes") {
                    if let Some(rc) = rc.as_str() {
                        lines.push(format!("  - Root cause: {rc}"));
                    }
                }
            }
        }
        lines.join("\n")
    }

    pub fn format_critic_brief(&self, role: &str, screens: Option<&[String]>) -> Result<String> {
        let rubrics = self
            .data
            .get("critic_rubrics")
            .and_then(V::as_object)
            .ok_or("missing critic_rubrics")?;
        let Some(items) = rubrics.get(role).and_then(V::as_array) else {
            let mut expected: Vec<_> = rubrics.keys().map(String::as_str).collect();
            expected.sort();
            return Err(format!("Unknown critic role {role:?}; expected one of {expected:?}").into());
        };

        let mut lines = vec![format!("## Adversarial Critic Rubric: {role}")];
        for item in items {
            if let Some(s) = item.as_str() {
                lines.push(format!("- {s}"));
            }
        }

        let rel_principles: Vec<&V> = array(&self.data, "design_principles")
            .iter()
            .filter(|p| p["category"].as_str() == Some(role))
            .collect();
        if !rel_principles.is_empty() {
            lines.push("\n### Governing Principles".to_owned());
            for p in rel_principles {
                let id = p["id"].as_str().unwrap_or_default();
                let rule = p["rule"].as_str().unwrap_or_default();
                lines.push(format!("- **{id}**: {rule}"));
            }
        }

        let misses: Vec<&V> = array(&self.data, "critic_misses")
            .iter()
            .filter(|m| matches!(m["critic_role"].as_str(), Some(r) if r == role || r == "*"))
            .collect();
        if !misses.is_empty() {
            lines.push("\n### Past Critic Blind Spots (Do NOT Miss These Again)".to_owned());
            let start = misses.len().saturating_sub(10);
            for m in &misses[start..] {
                let date = m["date"].as_str().unwrap_or_default();
                let lesson = m["lesson"].as_str().unwrap_or_default();
                let fb = m["player_feedback"].as_str().unwrap_or_default();
                lines.push(format!("- [{date}] {lesson} (verdict: {fb})"));
            }
        }

        let aps = self.relevant_antipatterns(screens);
        if !aps.is_empty() {
            lines.push("\n### Known Rejected Anti-Patterns".to_owned());
            for ap in aps {
                let id = ap["id"].as_str().unwrap_or_default();
                let quote = ap["player_quote"].as_str().unwrap_or_default();
                lines.push(format!("- **{id}**: \"{quote}\""));
            }
        }
        Ok(lines.join("\n"))
    }

    pub fn record_verdict(&mut self, input: VerdictInput<'_>) -> Result<V> {
        if !matches!(input.verdict, "approved" | "rejected" | "revised") {
            return Err(format!(
                "Invalid verdict {:?}; must be approved, rejected, or revised",
                input.verdict
            )
            .into());
        }
        let today = today_iso();
        let entry = json!({
            "id": input.design_id,
            "date": today,
            "verdict": input.verdict,
            "screens": input.screens,
            "feedback": input.feedback,
            "model": input.model.unwrap_or_default(),
            "screenshot": input.screenshot_path.unwrap_or_default(),
            "promoted_invariants": input.promoted_invariants,
        });
        ensure_array(&mut self.data, "verdict_history").push(entry.clone());

        if input.verdict == "approved" {
            let gold = ensure_array(&mut self.data, "gold_references");
            for scr in input.screens {
                if let Some(existing) = gold.iter_mut().find(|g| g["screen"].as_str() == Some(scr))
                {
                    let prev = existing["why_kept"].as_str().unwrap_or_default().to_owned();
                    existing["why_kept"] = json!(format!("{prev} | [{today}] {}", input.feedback));
                    if let Some(shot) = input.screenshot_path {
                        existing["screenshot"] = json!(shot);
                    }
                } else {
                    let tag = scr.split_once(':').map_or(scr.as_str(), |(t, _)| t);
                    gold.push(json!({
                        "id": format!("gold-{}-{}", input.design_id, scr.replace(':', "-")),
                        "screen": scr,
                        "why_kept": input.feedback,
                        "screenshot": input.screenshot_path.unwrap_or_default(),
                        "tags": [tag],
                    }));
                }
            }
        } else if input.verdict == "rejected" {
            let causes: Vec<&str> = if input.root_causes.is_empty() {
                vec![input.feedback]
            } else {
                input.root_causes.iter().map(String::as_str).collect()
            };
            ensure_array(&mut self.data, "rejected_antipatterns").push(json!({
                "id": format!("reject-{today}-{}", input.design_id),
                "date": today,
                "screens": input.screens,
                "verdict": "rejected",
                "player_quote": input.feedback,
                "root_causes": causes,
                "promoted_invariants": input.promoted_invariants,
                "screenshot": input.screenshot_path.unwrap_or_default(),
            }));
        }

        if !input.missed_by_critics.is_empty() {
            let lesson = input.critic_lesson.unwrap_or(input.feedback);
            for role in input.missed_by_critics {
                ensure_array(&mut self.data, "critic_misses").push(json!({
                    "date": today,
                    "design_id": input.design_id,
                    "critic_role": role,
                    "player_feedback": input.feedback,
                    "lesson": lesson,
                }));
                if let Some(rubric_list) = self
                    .data
                    .get_mut("critic_rubrics")
                    .and_then(V::as_object_mut)
                    .and_then(|m| m.get_mut(role))
                    .and_then(V::as_array_mut)
                {
                    let learned = format!("[Learned {today}] {lesson}");
                    let already = rubric_list
                        .iter()
                        .filter_map(V::as_str)
                        .any(|s| s == lesson || s == learned);
                    if !already {
                        rubric_list.push(json!(learned));
                    }
                }
            }
        }

        self.save()?;
        Ok(entry)
    }
}
