//! Forever API documentation and in-game font definitions.
use super::Result;
use serde_json::{Value as V, json};
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};
use xml::reader::{EventReader, XmlEvent};

const SOURCE: &str = "ui-source.txt";
const ADDONS: &str = "Interface/AddOns";

pub fn source() -> Result<PathBuf> {
    let root = crate::record::read_to_string(super::cache_dir()?.join(SOURCE))?;
    Ok(Path::new(&root).join(ADDONS))
}

pub fn xml(path: &Path) -> Result<V> {
    let mut stack = vec![];
    for event in EventReader::new(crate::record::read(path)?.as_slice()) {
        match event? {
            XmlEvent::StartElement {
                name, attributes, ..
            } => {
                let mut a = BTreeMap::new();
                for attr in attributes {
                    a.insert(attr.name.local_name, attr.value);
                }
                stack.push(json!({"tag":name.local_name,"a":a,"children":[]}));
            }
            XmlEvent::Characters(t) | XmlEvent::CData(t) => {
                stack.last_mut().unwrap()["text"] = json!(t)
            }
            XmlEvent::EndElement { .. } => {
                let node = stack.pop().unwrap();
                let Some(parent) = stack.last_mut() else {
                    return Ok(node);
                };
                parent["children"].as_array_mut().unwrap().push(node);
            }
            _ => {}
        }
    }
    Err(format!("empty XML {}", path.display()).into())
}

pub fn flavor(line: &str) -> Option<String> {
    let mut value = line
        .replace("[Family]", "Mainline")
        .replace("[Game]", "Camelot");
    while let Some((head, tail)) = value.split_once('[') {
        let Some((tag, end)) = tail.split_once(']') else {
            break;
        };
        let Some((name, values)) = tag.split_once(' ') else {
            break;
        };
        let yes = values
            .split([',', ' '])
            .any(|v| v.eq_ignore_ascii_case("mainline") || v.eq_ignore_ascii_case("camelot"));
        match name.to_ascii_lowercase().as_str() {
            "allowload"
                if !values.eq_ignore_ascii_case("game") && !values.eq_ignore_ascii_case("both") =>
            {
                return None;
            }
            "allowloadgametype" if !yes => return None,
            "excludeloadgametype" if yes => return None,
            "allowload" | "allowloadgametype" | "excludeloadgametype" => {
                value = format!("{head}{end}")
            }
            _ => break,
        }
    }
    Some(value.trim().into())
}

pub(super) struct Sources {
    pub(super) root: PathBuf,
    docs: Vec<PathBuf>,
    toc: PathBuf,
    fonts: Vec<PathBuf>,
}

impl Sources {
    pub(super) fn load() -> Result<Self> {
        let local = super::worktree().join("docs/wow-ui-source");
        let root = if crate::record::is_dir(local.join(ADDONS)) {
            local
        } else {
            crate::installation::checkout()?.join("docs/wow-ui-source")
        };
        let root = std::path::absolute(root)?;
        let ui = root.join(ADDONS);
        if !crate::record::is_dir(&ui) {
            return Err(format!("missing Blizzard UI source at {}", ui.display()).into());
        }
        let docs = ui.join("Blizzard_APIDocumentationGenerated");
        let docs = crate::installation::files(&docs)?
            .into_iter()
            .filter(|p| p.extension().is_some_and(|ext| ext == "lua"))
            .collect();
        let folder = ui.join("Blizzard_Fonts_Shared");
        let toc = folder.join("Blizzard_Fonts_Shared.toc");
        let fonts = crate::boot::parse(&crate::record::read_to_string(&toc)?)
            .files
            .iter()
            .filter_map(|s| flavor(s))
            .map(|file| folder.join(file))
            .collect();
        Ok(Self {
            root,
            docs,
            toc,
            fonts,
        })
    }

    pub(super) fn files(&self) -> impl Iterator<Item = &PathBuf> {
        self.docs.iter().chain([&self.toc]).chain(&self.fonts)
    }
}

const SECRETS: &str = "secrets.json";
pub(super) const OUTPUTS: [&str; 5] = ["enums.json", "font_objects.json", "fonts.lua", SOURCE, SECRETS];

fn secrets() -> crate::lua_ffi::Result<&'static V> {
    use crate::record::Fixture;
    static RULES: Fixture<std::result::Result<V, String>> = Fixture::new(|| {
        let load = || -> Result<V> {
            let path = super::cache_dir()?.join(SECRETS);
            Ok(serde_json::from_slice(&crate::record::read(path)?)?)
        };
        load().map_err(|e| e.to_string())
    });
    RULES.as_ref().map_err(|e| crate::lua_ffi::Error(e.clone()))
}

// Keep the declaration index outside the snapshotted Lua heap. Each client
// only needs the rules for installed APIs and the structures they return.
pub(super) unsafe extern "C-unwind" fn declaration(l: *mut crate::lua_ffi::lua_State) -> i32 {
    use crate::lua_ffi as ffi;
    unsafe {
        ffi::callback(l, |l| {
            let mut value = secrets().map_err(|e| e.0)?;
            for i in 1..=ffi::lua_gettop(l) {
                let key = ffi::arg_string(l, i)?;
                let Some(child) = value.get(key) else { return Ok(0) };
                value = child;
            }
            ffi::push_json(l, value);
            Ok(1)
        })
    }
}

#[test]
fn secret_annotations_follow_blizzard() -> Result<()> {
    let rules = secrets()?;
    let mut counts = BTreeMap::new();
    for path in Sources::load()?.docs {
        let text = crate::record::read_to_string(path)?;
        for line in text.lines().map(str::trim) {
            if let Some((name, value)) = line.split_once(" = ") {
                if name.starts_with("SecretWhen") && value == "true," {
                    *counts.entry(name.to_owned()).or_insert(0usize) += 1;
                } else if name == "SecretArguments" {
                    *counts.entry(value.trim_matches([',', '"']).to_owned()).or_default() += 1;
                }
            }
            if line.contains(" NeverSecret = true") {
                *counts.entry("NeverSecret".into()).or_default() += 1;
            }
        }
    }
    let mut actual = BTreeMap::<String, usize>::new();
    fn entries(v: &V) -> impl Iterator<Item = &V> { v.as_object().unwrap().values() }
    for rule in entries(&rules["functions"]).chain(entries(&rules["methods"]))
        .flat_map(entries).chain(entries(&rules["events"])) {
        if let Some(args) = rule["args"].as_str() {
            *actual.entry(args.to_owned()).or_default() += 1;
        }
        for key in rule["when"].as_array().into_iter().flatten() {
            let name = key.as_str().unwrap();
            if name.starts_with("SecretWhen") {
                *actual.entry(name.to_owned()).or_default() += 1;
            }
        }
        *actual.entry("NeverSecret".into()).or_default() +=
            rule["public"].as_array().map_or(0, Vec::len)
            + rule["results"].as_array().into_iter().flatten().filter(|v| **v == false).count();
    }
    *actual.get_mut("NeverSecret").unwrap() += entries(&rules["structures"])
        .flat_map(entries).filter(|v| **v == false).count();
    assert_eq!(counts, actual);
    Ok(())
}

pub(super) fn extract(ui: &Sources, dir: &Path) -> Result<()> {
    let [enums_path, objects_path, scripts_path, source_path, secrets_path] = OUTPUTS.map(|name| dir.join(name));
    fs::write(
        source_path,
        ui.root.to_str().ok_or("non-UTF8 UI source path")?,
    )?;
    // The game API is built from these declarations. Extraction needs only Lua.
    let mut sim = crate::vm::Simulator::runtime(
        crate::tree::Tree::new(0, 0, crate::text::Fonts::default()),
        crate::assets::Assets::default(),
    )?;
    let engine: V = serde_json::from_str(include_str!("forever_1601_engine_data.json"))?;
    sim.call_host_chunk_json(include_str!("documentation.lua"), "@documentation", &engine)?;
    for path in &ui.docs {
        let text = crate::record::read_to_string(path)?;
        sim.exec_host(
            text.trim_start_matches('\u{feff}'),
            &format!("@{}", path.display()),
        )?;
    }
    let enums = sim.eval_json("return Documentation()", "@enums", &V::Null)?;
    fs::write(enums_path, serde_json::to_vec(&enums)?)?;
    let rules = sim.eval_json("return SecretRules()", "@secrets", &V::Null)?;
    fs::write(secrets_path, serde_json::to_vec(&rules)?)?;
    let mut objects = vec![];
    let mut scripts = String::new();
    for file in &ui.fonts {
        let doc = xml(file)?;
        for node in doc["children"].as_array().unwrap() {
            if node["tag"] == "Script" {
                scripts.push_str(node["text"].as_str().ok_or("missing font script")?);
                scripts.push('\n');
            } else {
                objects.push(node.clone());
            }
        }
    }
    let fonts = sim.eval_json(include_str!("fonts.lua"), "@fonts", &V::Array(objects))?;
    fs::write(objects_path, serde_json::to_vec(&fonts)?)?;
    fs::write(scripts_path, scripts)?;
    Ok(())
}
