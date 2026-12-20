use super::*;

#[derive(serde::Deserialize)]
struct Manifest {
    entries: Vec<Entry>,
}

#[derive(serde::Deserialize)]
struct Entry {
    screen: String,
    state: String,
    png_path: PathBuf,
    #[serde(default)]
    title: String,
    #[serde(default)]
    slug: String,
    status: String,
    #[serde(default)]
    overlap_count: usize,
    #[serde(default)]
    overflow_count: usize,
    #[serde(default)]
    lua_errors: Vec<V>,
}
impl Entry {
    fn key(&self) -> (&str, &str) {
        (&self.screen, &self.state)
    }
    fn issues(&self) -> [usize; 4] {
        [
            usize::from(self.status == "FAIL"),
            self.overlap_count,
            self.overflow_count,
            self.lua_errors.len(),
        ]
    }
}

fn manifest(dir: &Path) -> Result<Vec<Entry>> {
    let mut m: Manifest = serde_json::from_slice(&wowsim_core::record::read(dir.join("storyboard.json"))?)?;
    for e in &mut m.entries {
        e.png_path = dir.join(&e.png_path);
    }
    Ok(m.entries)
}

pub(crate) fn compare(before: &Path, after: &Path, out: &Path, include_identical: bool) -> Result<V> {
    let a = manifest(before)?;
    let b = manifest(after)?;
    let mut pairs = Vec::new();
    for entry in a.iter().chain(&b) {
        if !pairs.contains(&entry.key()) {
            pairs.push(entry.key());
        }
    }
    pairs.sort_by_key(|key| ORDER.iter().position(|p| p == key).unwrap_or(ORDER.len()));
    let mut entries = vec![];
    let mut rows = vec![];
    for key in pairs {
        let prev = a.iter().find(|e| e.key() == key);
        let next = b.iter().find(|e| e.key() == key);
        let e = next.or(prev).unwrap();
        let load = |e: &Entry| Image::read(&e.png_path);
        let left = prev
            .filter(|e| next.is_some() || wowsim_core::record::is_file(&e.png_path))
            .map(load)
            .transpose()?;
        let right = next
            .filter(|e| prev.is_some() || wowsim_core::record::is_file(&e.png_path))
            .map(load)
            .transpose()?;
        let (mut data, heat, status) = match (&left, &right) {
            (Some(l), Some(r)) => {
                let (m, h) = l.diff(r);
                let p = prev.unwrap().issues();
                let q = next.unwrap().issues();
                let status = if p.iter().zip(q).any(|(&x, y)| y > x) {
                    "regressed"
                } else if p != q {
                    "improved"
                } else if m["size_changed"] == true || m["changed_pixels"] != 0 {
                    "changed"
                } else {
                    "identical"
                };
                (m, Some(h), status)
            }
            _ => (
                json!({"mae":255.,"rmse":255.,"max_abs_diff":255,"changed_pixels":0,"total_pixels":0,"changed_ratio":1.,"ssim":0.,"size_changed":true}),
                None,
                if prev.is_some() { "removed" } else { "added" },
            ),
        };
        data["screen"] = json!(e.screen);
        data["state"] = json!(e.state);
        data["slug"] = json!(e.slug);
        data["title"] = json!(if e.title.is_empty() { &e.screen } else { &e.title });
        data["status"] = json!(status);
        for (side, item) in [("before", prev), ("after", next)] {
            data[format!("{side}_status")] = json!(item.map(|e| &e.status));
            data[format!("{side}_png")] = json!(item.map(|e| &e.png_path));
            data[format!("{side}_overlaps")] = json!(item.map_or(0, |e| e.overlap_count));
            data[format!("{side}_overflows")] = json!(item.map_or(0, |e| e.overflow_count));
            data[format!("{side}_lua_errors")] = json!(item.map_or(0, |e| e.lua_errors.len()));
        }
        if status != "identical" || include_identical {
            let labels = [
                format!("Before    {}   [{}]", e.screen, e.state),
                format!("After    {status}"),
                format!(
                    "Diff (4x)    SSIM {:.4}    {:.2}% changed",
                    data["ssim"].as_f64().unwrap(),
                    data["changed_ratio"].as_f64().unwrap() * 100.
                ),
            ];
            rows.push((labels, [left, right, heat]));
        }
        entries.push(data);
    }
    let path = out.join("diff_sheet.png");
    let mut cells = Vec::new();
    for (labels, images) in &rows {
        for (label, img) in labels.iter().zip(images) {
            cells.push((label.clone(), img.as_ref()));
        }
    }
    if cells.is_empty() {
        cells.push((format!("{} identical captures", entries.len()), None));
    }
    sheet(&path, 3, &cells)?;
    let mut report = json!({"before_dir":before,"after_dir":after,"diff_sheet":path,"total":entries.len()});
    for status in ["identical", "changed", "regressed", "improved", "added", "removed"] {
        report[status] = json!(entries.iter().filter(|e| e["status"] == status).count());
    }
    report["ok"] = json!(report["regressed"] == 0);
    report["entries"] = V::Array(entries);
    Ok(report)
}
