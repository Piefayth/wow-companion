//! Static check comparing game APIs called by handwritten addons against WoWSim's implementation.
//!
//! Reads the Blizzard API catalog (`docs/api-surface.tsv`), the already-parsed addon
//! binding analyses, and WoWSim's Lua + Rust host sources (`crates/wowsim-core/src/`).
use crate::{
    Command,
    addons::Addons,
    bindings::{self, File, Kind},
    graph::{Graph, Set},
    lexer,
    lua::Analyses,
    ratchet, source,
};
use anyhow::{Context, Result};
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
};

const CATALOG_PATH: &str = "docs/api-surface.tsv";

const SIM_LUA_FILES: &[&str] = &[
    "crates/wowsim-core/src/widgets.lua",
    "crates/wowsim-core/src/secure.lua",
    "crates/wowsim-core/src/world.lua",
    "crates/wowsim-core/src/inventory.lua",
    "crates/wowsim-core/src/menu.lua",
    "crates/wowsim-core/src/addons.lua",
    "crates/wowsim-core/src/art.lua",
];

const SIM_RUST_FILES: &[&str] = &[
    "crates/wowsim-core/src/vm.rs",
    "crates/wowsim-core/src/api.rs",
    "crates/wowsim-core/src/boot.rs",
];

pub type Catalog = BTreeMap<String, String>;

pub fn parse_catalog(tsv: &str) -> Catalog {
    let mut out = Catalog::new();
    for line in tsv.lines().skip(1) {
        let mut cols = line.split('\t');
        let Some(name) = cols.next().map(str::trim) else {
            continue;
        };
        if name.is_empty() || name.contains(':') {
            continue;
        }
        let tier = cols.next().unwrap_or("").trim().to_owned();
        out.insert(name.to_owned(), tier);
    }
    out
}

fn load_catalog() -> Result<Catalog> {
    let text = source::read(CATALOG_PATH).with_context(|| format!("reading {CATALOG_PATH}"))?;
    Ok(parse_catalog(&text))
}

fn resolve_links(links: &Graph, path: &str) -> Set {
    fn visit(links: &Graph, p: &str, seen: &mut Set, out: &mut Set) {
        let mut prefix = p;
        loop {
            if let Some(targets) = links.get(prefix) {
                if prefix.len() < p.len() || !prefix.contains('.') {
                    if seen.insert(prefix.into()) {
                        for q in targets {
                            visit(links, &format!("{q}{}", &p[prefix.len()..]), seen, out);
                        }
                        seen.remove(prefix);
                    }
                    return;
                }
            }
            let Some((parent, _)) = prefix.rsplit_once('.') else {
                break;
            };
            prefix = parent;
        }
        if !p.starts_with('$') {
            out.insert(p.into());
        }
    }
    let mut out = Set::new();
    visit(links, path, &mut Set::new(), &mut out);
    out
}

fn file_links(file: &File<'_>) -> Graph {
    let mut links = Graph::new();
    for (from, targets) in &file.links {
        for to in targets {
            if from != to && !to.starts_with("$p") {
                links.entry(from.clone()).or_default().insert(to.clone());
            }
        }
    }
    links
}

/// Extract every global and `Namespace.Member` defined by a Lua source chunk.
pub fn collect_lua_definitions(src: &str, out: &mut Set) -> Result<()> {
    let code = lexer::lex(src);
    let file = bindings::analyze(&code.tokens)?;
    let links = file_links(&file);
    for a in &file.accesses {
        if a.kind == Kind::Read {
            continue;
        }
        for path in resolve_links(&links, &a.path) {
            out.insert(path);
        }
    }
    Ok(())
}

const LUA51_BASE_FUNCS: &[&str] = &[
    "assert",
    "collectgarbage",
    "dofile",
    "error",
    "gcinfo",
    "getfenv",
    "getmetatable",
    "ipairs",
    "load",
    "loadfile",
    "loadstring",
    "newproxy",
    "next",
    "pairs",
    "pcall",
    "print",
    "rawequal",
    "rawget",
    "rawset",
    "select",
    "setfenv",
    "setmetatable",
    "tonumber",
    "tostring",
    "type",
    "unpack",
    "xpcall",
];

/// Extract globals and `Namespace.Member` APIs registered from Rust C-API calls in WoWSim.
pub fn collect_rust_definitions(src: &str, out: &mut Set) -> Result<()> {
    // 0. Standard Lua 5.1 base library when opened via luaopen_base, minus explicit nil removals.
    if src.contains("ffi::luaopen_base") {
        for &name in LUA51_BASE_FUNCS {
            out.insert(name.to_owned());
        }
        for m in re!(r#"for\s+\w+\s+in\s+\[([^\]]+)\]\s*\{[^}]*lua_pushnil"#).captures_iter(src) {
            for removed in re!(r#"c"([A-Za-z_]\w*)""#).captures_iter(&m[1]) {
                out.remove(&removed[1]);
            }
        }
    }
    // 1. Direct global C-functions: set_field_cfunc(..., LUA_GLOBALSINDEX, c"Name", ...)
    for m in re!(r#"set_field_cfunc\s*\([^;]*?LUA_GLOBALSINDEX\s*,\s*c"([A-Za-z_]\w*)""#)
        .captures_iter(src)
    {
        out.insert(m[1].to_owned());
    }
    // 2. Direct global values/tables: lua_setfield(..., LUA_GLOBALSINDEX, c"Name".as_ptr())
    for m in re!(r#"lua_setfield\s*\([^;]*?LUA_GLOBALSINDEX\s*,\s*c"([A-Za-z_]\w*)"\.as_ptr\(\)"#)
        .captures_iter(src)
    {
        out.insert(m[1].to_owned());
    }
    // 3. Inline Lua chunks passed to load_host_chunk(l, b"...", ...)
    for m in re!(r#"load_host_chunk\s*\(\s*\w+\s*,\s*b"([^"]+)"\s*,"#).captures_iter(src) {
        collect_lua_definitions(&m[1], out)?;
    }
    // 4. Existing global namespace augmented in-place:
    //    lua_getfield(l, LUA_GLOBALSINDEX, c"NS".as_ptr());
    //    ... set_field_cfunc(l, -1, c"Member", ...) ...
    //    lua_pop(l, 1);
    for m in re!(r#"lua_getfield\s*\([^;]*?LUA_GLOBALSINDEX\s*,\s*c"([A-Za-z_]\w*)"\.as_ptr\(\)\s*\)"#)
        .captures_iter(src)
    {
        let ns = &m[1];
        let rest = &src[m.get(0).unwrap().end()..];
        let end = rest
            .find("lua_pop(")
            .into_iter()
            .chain(rest.find("LUA_GLOBALSINDEX"))
            .min()
            .unwrap_or(rest.len());
        let window = &rest[..end];
        for f in re!(r#"set_field_cfunc\s*\([^;]*?,\s*-1\s*,\s*c"([A-Za-z_]\w*)""#)
            .captures_iter(window)
        {
            out.insert(format!("{ns}.{}", &f[1]));
        }
    }
    // 5. Newly constructed global namespace tables populated before
    //    lua_setfield(l, LUA_GLOBALSINDEX, c"NS".as_ptr()).
    for m in re!(r#"lua_setfield\s*\([^;]*?LUA_GLOBALSINDEX\s*,\s*c"([A-Za-z_]\w*)"\.as_ptr\(\)"#)
        .captures_iter(src)
    {
        let ns = &m[1];
        let before = &src[..m.get(0).unwrap().start()];
        let start = before
            .rfind("LUA_GLOBALSINDEX")
            .into_iter()
            .chain(before.rfind("lua_createtable("))
            .chain(before.rfind("\nunsafe fn "))
            .chain(before.rfind("\nfn "))
            .max()
            .unwrap_or(0);
        let block = &before[start..];
        for f in re!(r#"set_field_cfunc\s*\([^;]*?,\s*-1\s*,\s*c"([A-Za-z_]\w*)""#)
            .captures_iter(block)
        {
            out.insert(format!("{ns}.{}", &f[1]));
        }
        for f in re!(r#"\(\s*c"([A-Za-z_]\w*)"\s*,\s*\d+\s*\)"#).captures_iter(block) {
            out.insert(format!("{ns}.{}", &f[1]));
        }
        for ret in re!(r#"return\s*\{([^}]+)\}"#).captures_iter(block) {
            for f in re!(r#"([A-Za-z_]\w*)\s*="#).captures_iter(&ret[1]) {
                out.insert(format!("{ns}.{}", &f[1]));
            }
        }
    }
    Ok(())
}

fn collect_sim_apis() -> Result<Set> {
    let mut implemented = Set::new();
    for path in SIM_LUA_FILES {
        let src = source::read(path).with_context(|| format!("reading {path}"))?;
        collect_lua_definitions(&src, &mut implemented)
            .with_context(|| format!("analyzing {path}"))?;
    }
    for path in SIM_RUST_FILES {
        let src = source::read(path).with_context(|| format!("reading {path}"))?;
        collect_rust_definitions(&src, &mut implemented)
            .with_context(|| format!("scanning {path}"))?;
    }
    Ok(implemented)
}

/// Extract every catalog game API read by handwritten addon files.
pub fn collect_addon_calls(
    files: &[(&Path, &File<'_>)],
    catalog: &Catalog,
) -> BTreeMap<String, Set> {
    let mut called: BTreeMap<String, Set> = BTreeMap::new();
    for &(path, file) in files {
        let links = file_links(file);
        let display = path.to_string_lossy().replace('\\', "/");
        for a in &file.accesses {
            if a.kind != Kind::Read {
                continue;
            }
            for resolved in resolve_links(&links, &a.path) {
                if catalog.contains_key(&resolved) {
                    called.entry(resolved).or_default().insert(display.clone());
                }
            }
        }
    }
    called
}

pub fn run(cmd: &Command, addons: &Addons, parsed: &Analyses<'_>) -> Result<bool> {
    let catalog = load_catalog()?;
    let implemented = collect_sim_apis()?;

    let mut files: Vec<(PathBuf, &File<'_>)> = Vec::new();
    for (name, addon) in &addons.parts {
        for (_, path) in addon.handwritten(name) {
            if let Some(file) = parsed.get(&path) {
                files.push((path, file));
            }
        }
    }
    let refs: Vec<(&Path, &File<'_>)> = files.iter().map(|(p, f)| (p.as_path(), *f)).collect();
    let called = collect_addon_calls(&refs, &catalog);

    let mut gaps = Set::new();
    for api in called.keys() {
        if !implemented.contains(api) {
            gaps.insert(api.clone());
        }
    }

    if let Command::SimApiGaps { list: true } = cmd {
        println!(
            "{} game APIs called by handwritten addons; {} implemented in WoWSim; {} gaps:",
            called.len(),
            called.len() - gaps.len(),
            gaps.len()
        );
        for api in &gaps {
            let tier = catalog.get(api).map_or("", String::as_str);
            let callers: Vec<&str> = called[api].iter().map(String::as_str).collect();
            println!("  {api:<48} [{tier:<12}] {}", callers.join(", "));
        }
        return Ok(true);
    }

    ratchet(
        "sim_api_gaps",
        &gaps,
        &format!(" ({} called, {} implemented)", called.len(), called.len() - gaps.len()),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_catalog() -> Catalog {
        parse_catalog(
            "name\ttier\tdocumented\tconditions\tsecret_args\tforever_uses\tblizzard_uses\tours\tsignature\n\
             GetTime\tread\tyes\t\t\t10\t10\t\tGetTime() -> time: number\n\
             C_Map.GetBestMapForUnit\tread\tyes\t\t\t10\t10\t\tC_Map.GetBestMapForUnit(unitToken: string)\n\
             C_Item.GetItemInfo\tread\tyes\t\t\t10\t10\t\tC_Item.GetItemInfo(item: number)\n\
             CopyTable\tblizzard-lua\tno\t\t\t10\t10\t\t\n\
             SimpleFrameAPI:SetScale\tread\tyes\t\t\t10\t10\t\tSimpleFrameAPI:SetScale(scale: number)\n",
        )
    }

    #[test]
    fn skips_methods_and_respects_local_shadowing() {
        let catalog = test_catalog();
        assert!(!catalog.contains_key("SimpleFrameAPI:SetScale"));

        let src = r#"
            local function GetTime() return 0 end
            local M = C_Map
            local x = GetTime() + M.GetBestMapForUnit("player")
            local y = CopyTable({})
        "#;
        let code = lexer::lex(src);
        let file = bindings::analyze(&code.tokens).unwrap();
        let called = collect_addon_calls(&[(Path::new("addon/Test/A.lua"), &file)], &catalog);
        assert!(!called.contains_key("GetTime"), "shadowed local must not register as game API");
        assert!(called.contains_key("C_Map.GetBestMapForUnit"));
        assert!(called.contains_key("CopyTable"));
        assert!(!called.contains_key("C_Item.GetItemInfo"));
    }

    #[test]
    fn extracts_lua_definitions_across_namespaces_and_literals() {
        let mut impls = Set::new();
        collect_lua_definitions(
            r#"
                function CopyTable(t) return t end
                C_Item = { GetItemInfo = function() end }
                C_Map = C_Map or {}
                local M = C_Map
                function M.GetBestMapForUnit() return 1 end
            "#,
            &mut impls,
        )
        .unwrap();
        assert!(impls.contains("CopyTable"));
        assert!(impls.contains("C_Item.GetItemInfo"));
        assert!(impls.contains("C_Map.GetBestMapForUnit"));
    }

    #[test]
    fn extracts_rust_registrations() {
        let mut impls = Set::new();
        collect_rust_definitions(
            r#"
                open_lib(l, c"", ffi::luaopen_base)?;
                for name in [c"os", c"dofile", c"loadfile", c"loadlib"] {
                    ffi::lua_pushnil(l);
                    ffi::lua_setfield(l, LUA_GLOBALSINDEX, name.as_ptr());
                }
                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"InCombatLockdown", in_combat_lockdown);
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"date".as_ptr());
                ffi::load_host_chunk(l, b"function debugprofilestop() return 0 end", "@clock.lua")?;
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"C_Texture".as_ptr());
                ffi::set_field_cfunc(l, -1, c"GetAtlasInfo", get_atlas_info);
                ffi::lua_pop(l, 1);
                unsafe fn install_encoding(l: *mut lua_State) -> Result<()> {
                    let src = concat!(include_str!("cbor.lua"), "\nreturn {SerializeCBOR=serialize,DeserializeCBOR=decode}");
                    ffi::set_field_cfunc(l, -1, c"EncodeBase64", encode_base64);
                    for (name, encode) in [(c"CompressString", 1)] {
                        ffi::lua_setfield(l, -2, name.as_ptr());
                    }
                    ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"C_EncodingUtil".as_ptr());
                    Ok(())
                }
            "#,
            &mut impls,
        )
        .unwrap();
        for expected in [
            "pairs",
            "unpack",
            "InCombatLockdown",
            "date",
            "debugprofilestop",
            "C_Texture.GetAtlasInfo",
            "C_EncodingUtil.SerializeCBOR",
            "C_EncodingUtil.DeserializeCBOR",
            "C_EncodingUtil.EncodeBase64",
            "C_EncodingUtil.CompressString",
        ] {
            assert!(impls.contains(expected), "missing {expected}");
        }
        assert!(!impls.contains("dofile"), "nil-cleared base global must be excluded");
        assert!(!impls.contains("loadfile"), "nil-cleared base global must be excluded");
    }
}
