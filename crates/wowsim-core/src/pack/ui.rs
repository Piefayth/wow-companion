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
    let root = fs::read_to_string(super::cache_dir()?.join(SOURCE))?;
    Ok(Path::new(&root).join(ADDONS))
}

pub fn xml(path: &Path) -> Result<V> {
    let mut stack = vec![];
    for event in EventReader::new(fs::File::open(path)?) {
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

pub(super) const ENGINE: &str =
    include_str!("../../../../tools/wowsim/forever_1601_engine_data.json");

pub(super) struct Sources {
    pub(super) root: PathBuf,
    docs: Vec<PathBuf>,
    toc: PathBuf,
    fonts: Vec<PathBuf>,
}

impl Sources {
    pub(super) fn load() -> Result<Self> {
        let local = crate::offline::addon()
            .parent()
            .unwrap()
            .join("docs/wow-ui-source");
        let root = if local.join(ADDONS).is_dir() {
            local
        } else {
            crate::installation::checkout()?.join("docs/wow-ui-source")
        };
        let root = std::path::absolute(root)?;
        let ui = root.join(ADDONS);
        if !ui.is_dir() {
            return Err(format!("missing Blizzard UI source at {}", ui.display()).into());
        }
        let docs = ui.join("Blizzard_APIDocumentationGenerated");
        crate::record::dir(&docs);
        let docs = crate::installation::files(&docs)?
            .into_iter()
            .filter(|p| p.extension().is_some_and(|ext| ext == "lua"))
            .collect();
        let folder = ui.join("Blizzard_Fonts_Shared");
        let toc = folder.join("Blizzard_Fonts_Shared.toc");
        let fonts = crate::boot::parse(&fs::read_to_string(&toc)?)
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

pub(super) const OUTPUTS: [&str; 4] = ["enums.json", "font_objects.json", "fonts.lua", SOURCE];

pub(super) fn extract(ui: &Sources, dir: &Path) -> Result<()> {
    let [enums_path, objects_path, scripts_path, source_path] = OUTPUTS.map(|name| dir.join(name));
    fs::write(
        source_path,
        ui.root.to_str().ok_or("non-UTF8 UI source path")?,
    )?;
    let mut sim = crate::offline::simulator()?;
    let engine: V = serde_json::from_str(ENGINE)?;
    sim.call_host_chunk_json(include_str!("documentation.lua"), "@documentation", &engine)?;
    for path in &ui.docs {
        let text = fs::read_to_string(path)?;
        sim.exec_host(
            text.trim_start_matches('\u{feff}'),
            &format!("@{}", path.display()),
        )?;
    }
    let enums = sim.eval_json("return Documentation()", "@enums", &V::Null)?;
    fs::write(enums_path, serde_json::to_vec(&enums)?)?;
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
