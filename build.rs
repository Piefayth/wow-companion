//! A build inside a checkout is that checkout's: the companion finds its files
//! (agent/, addon/, player/) in the nearest folder holding its exe (home() in the
//! settings crate), so a worktree's build put in another checkout's target/ would run one
//! checkout's code on the other's files, and be the build `restart` and the watcher
//! pick there (2026-12-05: a worktree sharing target/ ran the player's companion until
//! the worktree was deleted, and every request then failed). A target outside every
//! checkout (the release workflow's) is a build nothing picks until it is packaged.

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    let checkout = std::path::PathBuf::from(std::env::var_os("CARGO_MANIFEST_DIR").unwrap());
    let out = std::path::PathBuf::from(std::env::var_os("OUT_DIR").unwrap());
    if let Some(other) = out
        .ancestors()
        .find(|dir| dir.join(".git").exists())
        .filter(|dir| *dir != checkout)
    {
        panic!(
            "{} builds into {}, another checkout's: build in this checkout's own target/ (unset CARGO_TARGET_DIR)",
            checkout.display(),
            other.display()
        );
    }
    let model = "addon/Harvest/Model.lua";
    println!("cargo:rerun-if-changed={model}");
    std::fs::write(out.join("harvest.rs"), harvest_schema(model).unwrap()).unwrap();
}

// Compile the writer's ordered fields, including historical layouts, into the reader.
fn harvest_schema(path: &str) -> mlua::Result<String> {
    use mlua::{Lua, Table};
    use std::collections::BTreeMap;
    type Fields = BTreeMap<String, Vec<String>>;
    let lua = Lua::new();
    lua.globals().set("Harvest", lua.create_table()?)?;
    let model: Table = lua.load(std::fs::read(path)?).eval()?;
    let schema: Table = model.get("Schema")?;
    let version: u32 = schema.get("version")?;
    let mut out = format!("pub(super) const VERSION: u32 = {version};\n");
    out.push_str("fn fields(schema: u32, kind: &str) -> &'static [&'static str] { match (schema,kind) {\n");
    for (version, changes) in schema.get::<BTreeMap<u32, Fields>>("BEFORE")? {
        for (kind, names) in changes {
            out += &format!("({version},{kind:?}) => &{names:?},\n");
        }
    }
    for (kind, names) in schema.get::<Fields>("FIELDS")? {
        out += &format!("(_,{kind:?}) => &{names:?},\n");
    }
    out.push_str("_ => &[] } }\nfn columns(kind: &str) -> &'static [&'static str] {match kind {\n");
    for (kind, names) in schema.get::<Fields>("ROWS")? {
        out += &format!("{kind:?} => &{names:?},\n");
    }
    out.push_str("_ => &[] } }\nfn flag(name: &str) -> bool { matches!(name, ");
    let flags = schema.get::<BTreeMap<String, bool>>("FLAGS")?;
    out += &flags.keys().map(|k| format!("{k:?}")).collect::<Vec<_>>().join(" | ");
    out.push_str(") }\nfn source_kind(tag: char) -> Option<&'static str> { match tag {\n");
    for (tag, kind) in schema.get::<BTreeMap<String, String>>("SOURCES")? {
        out += &format!("{:?} => Some({kind:?}),\n", tag.parse::<char>().unwrap());
    }
    out.push_str("_ => None } }\n");
    Ok(out)
}
