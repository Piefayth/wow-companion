use super::*;
use regex::Regex;
use std::collections::BTreeSet;

#[test]
fn surface() -> PyResult<()> {
    tools(|py| {
        let temp = tempfile::tempdir()?;
        let source = py.import("luagame")?.call_method0("_ui_source")?;
        let api = py.import("api_surface")?;
        api.call_method1("generate", (temp.path(), &source))?;
        let doc = |name: &str| {
            fs::read_to_string(root().join("docs").join(name))
                .unwrap()
                .replace("\r\n", "\n")
        };
        for file in ["api-1.60.1-signatures.txt", "api-surface.tsv", "api-surface.md"] {
            assert!(
                doc(file) == fs::read_to_string(temp.path().join(file))?,
                "stale {file} for {}",
                api.call_method1("ui_build", (&source,))?
            );
        }
        let folder = source
            .extract::<std::path::PathBuf>()?
            .join(api.getattr("GENERATED")?.extract::<String>()?);
        let mut objects = BTreeSet::new();
        let re = Regex::new(r#"(?m)^\tName = "([^"]+)""#).unwrap();
        for file in fs::read_dir(folder)? {
            let file = file?.path();
            if file.extension().is_some_and(|s| s == "lua") {
                let src = fs::read_to_string(&file)?;
                if src.contains("Type = \"ScriptObject\"") {
                    objects.insert(re.captures(&src).unwrap()[1].to_owned());
                }
            }
        }
        let list = doc("api-1.60.1.txt");
        let listed = list.lines().skip(1).collect::<BTreeSet<_>>();
        let signatures = doc("api-1.60.1-signatures.txt");
        let methods = Regex::new(r"(?m)^(\w+:\w+)\(")
            .unwrap()
            .captures_iter(&signatures)
            .map(|m| m.get(1).unwrap().as_str())
            .collect::<BTreeSet<_>>();
        assert!(!methods.is_empty());
        let surface = doc("api-surface.tsv");
        let mut named = BTreeSet::new();
        for row in surface.lines().skip(1) {
            let name = row.split('\t').next().unwrap();
            if let Some((object, _)) = name.split_once(':') {
                assert!(objects.contains(object), "{name}");
                named.insert(name);
            } else {
                assert!(listed.contains(name), "{name}")
            }
        }
        assert_eq!(methods, named);
        for name in ["SimpleScriptRegionAPI:SetParent", "SimpleFrameAPI:SetScale"] {
            let row = surface
                .lines()
                .find(|line| line.split('\t').next() == Some(name))
                .unwrap();
            assert_eq!(row.split('\t').nth(1), Some("protected"), "{name}");
        }
        Ok(())
    })
}

#[test]
fn client_names() -> PyResult<()> {
    tools(|py| {
        let lua = mlua::Lua::new();
        let (size, count, text): (usize, usize, String) = lua
            .load(
                r#"
            local fake={CreateFrame=print,UnitName=print,AddonsOwn=print,NotAFunction=1,
                C_Spell={GetSpellInfo=print,GetSpellName=print,Mine=print,field=2},C_Odd_Name={X=print}}
            local insecure={AddonsOwn=true,Mine=true}
            local env=setmetatable({_G=fake,issecurevariable=function(t,k) return not insecure[k or t] end,
                GetBuildInfo=function() return "1.60.1","71309" end},{__index=_G})
            local f=assert(loadstring(...))
            setfenv(f,env)
            f()
            local dump=env.WowCompanion_ApiNames
            local n,count=dump.Dump()
            local pages={}
            for i=1,math.floor(n/7)+1 do pages[i]=dump.Page(i,7) end
            return n,count,table.concat(pages)
        "#,
            )
            .call(fs::read_to_string(
                root().join("addon/WowCompanion_Agent/ApiNames.lua"),
            )?)
            .unwrap();
        assert_eq!(text.len(), size);
        let (build, mut names): (String, Vec<String>) =
            py.import("api_names")?.call_method1("decode", (text,))?.extract()?;
        names.sort();
        assert_eq!(count, names.len());
        assert_eq!(build, "1.60.1 71309");
        assert_eq!(
            names,
            [
                "C_Spell.GetSpellInfo",
                "C_Spell.GetSpellName",
                "CreateFrame",
                "UnitName"
            ]
        );
        Ok(())
    })
}
