use super::{GENERATED, decode, generate};
use crate::source;
use anyhow::{Context, Result};
use std::{
    collections::{BTreeMap as Map, BTreeSet as Set},
    path::Path,
};

const ROOT: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

#[test]
fn surface() -> Result<()> {
    let root = Path::new(ROOT).canonicalize()?;
    let ui = [root.clone(), source::checkout_of(&root).unwrap()]
        .map(|p| p.join("docs/wow-ui-source"))
        .into_iter()
        .find(|p| p.join(GENERATED).is_dir())
        .context("missing UI source")?;
    let files = generate(&root, &ui)?;
    for (name, text) in &files {
        let committed = source::read(root.join("docs").join(name))?;
        if text != &committed {
            for (i, (a, b)) in text.lines().zip(committed.lines()).enumerate() {
                assert_eq!(a, b, "{name} line {}", i + 1);
            }
            panic!("{name}: {} bytes, expected {}", text.len(), committed.len())
        }
    }
    let mut objects = Set::new();
    for path in source::files(ui.join(GENERATED), "lua")? {
        let text = source::read(path)?;
        if text.contains("Type = \"ScriptObject\"") {
            objects
                .insert(re!(r#"(?m)^\tName = "([^"]+)""#).captures(&text).unwrap()[1].to_owned());
        }
    }
    let methods: Set<_> = re!(r"(?m)^(\w+:\w+)\(")
        .captures_iter(&files[0].1)
        .map(|m| m.get(1).unwrap().as_str())
        .collect();
    assert!(!methods.is_empty());
    let listed = source::read(root.join("docs/api-1.60.1.txt"))?;
    let listed: Set<_> = listed.lines().skip(1).collect();
    let mut rows = Map::new();
    for row in files[1].1.lines().skip(1) {
        let (name, fields) = row.split_once('\t').unwrap();
        if let Some((obj, _)) = name.split_once(':') {
            assert!(objects.contains(obj), "{name}");
            rows.insert(name, fields.split('\t').next().unwrap());
        } else {
            assert!(listed.contains(name), "{name}")
        }
    }
    assert_eq!(rows.keys().copied().collect::<Set<_>>(), methods);
    for name in ["SimpleScriptRegionAPI:SetParent", "SimpleFrameAPI:SetScale"] {
        assert_eq!(rows[name], "protected");
    }
    Ok(())
}

#[test]
fn secure_names() {
    let lua = mlua::Lua::new();
    let (text, size, count): (String, usize, usize) = lua
        .load(
            r#"
local fake={CreateFrame=print,UnitName=print,AddonsOwn=print,NotAFunction=1,
 C_Spell={GetSpellInfo=print,GetSpellName=print,Mine=print,field=2},C_Odd_Name={X=print}}
local insecure={AddonsOwn=true,Mine=true}
local env=setmetatable({_G=fake,issecurevariable=function(t,k) return not insecure[k or t] end,
 GetBuildInfo=function() return '1.60.1','71309' end},{__index=_G})
setfenv(assert(loadstring(...)),env)()
local api=env.WowCompanion_ApiNames
local n,count=api.Dump()
local pages={}
for i=1,math.ceil(n/7) do pages[i]=api.Page(i,7) end
return table.concat(pages),n,count"#,
        )
        .call(include_str!(
            "../../../../addon/WowCompanion_Agent/ApiNames.lua"
        ))
        .unwrap();
    assert_eq!(
        decode(&text, size, count).unwrap(),
        "-- World of Warcraft 1.60.1 build 71309\nC_Spell.GetSpellInfo\nC_Spell.GetSpellName\nCreateFrame\nUnitName\n"
    );
}
