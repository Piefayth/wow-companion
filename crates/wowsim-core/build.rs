#[cfg(not(feature = "lua"))]
fn main() {}

#[cfg(feature = "lua")]
fn main() {
    use std::{env, fs, path::Path, process::Command};
    println!("cargo:rerun-if-changed=src/count.h");
    println!("cargo:rerun-if-changed=Cargo.lock");
    // lua-src exposes its compiled library and public headers only. Locate the
    // locked sources through Cargo, including when using a vendored registry.
    let metadata = Command::new(env::var_os("CARGO").unwrap())
        .args([
            "metadata",
            "--offline",
            "--locked",
            "--format-version=1",
            "--filter-platform",
        ])
        .arg(env::var_os("TARGET").unwrap())
        .output()
        .unwrap();
    assert!(
        metadata.status.success(),
        "{}",
        String::from_utf8_lossy(&metadata.stderr)
    );
    let data: serde_json::Value = serde_json::from_slice(&metadata.stdout).unwrap();
    let package = data["packages"]
        .as_array()
        .unwrap()
        .iter()
        .find(|p| p["name"] == "lua-src")
        .unwrap();
    let source = Path::new(package["manifest_path"].as_str().unwrap())
        .parent()
        .unwrap()
        .join("lua-5.1.5");
    let out = env::var_os("OUT_DIR").unwrap();
    let out = Path::new(&out);
    let mut build = cc::Build::new();
    for entry in fs::read_dir(source).unwrap() {
        let entry = entry.unwrap();
        let path = out.join(entry.file_name());
        fs::copy(entry.path(), &path).unwrap();
        if path.extension().is_some_and(|s| s == "c") {
            build.file(path);
        }
    }
    let edit = |file: &str, old: &str, new: &str| {
        let path = out.join(file);
        let code = fs::read_to_string(&path).unwrap();
        assert_eq!(code.matches(old).count(), 1, "{file}: {old}");
        fs::write(path, code.replace(old, new)).unwrap();
    };

    // Lua 5.1 hashes reference keys by address. That changes both iteration
    // order and whether a deleted slot can be reused without resizing. Use
    // the creation serial instead. Sharing the string hash field fits the
    // other objects' padding on 64-bit Lua and leaves equality alone.
    edit("lobject.h", "    unsigned int hash;", "");
    edit(
        "lobject.h",
        "GCObject *next; lu_byte tt;",
        "GCObject *next; unsigned int hash; lu_byte tt;",
    );
    edit(
        "lobject.h",
        "  lu_byte maxstacksize;\n} Proto;",
        "  lu_byte maxstacksize;\n  lu_byte is_addon;\n} Proto;",
    );
    edit(
        "lfunc.c",
        "  f->maxstacksize = 0;",
        "  f->maxstacksize = 0;\n  f->is_addon = 0;",
    );
    edit(
        "lstate.h",
        "stringtable strt;",
        "stringtable strt; unsigned int serial; struct { lua_Number clock, ours, api; int active, profile, clock_on; } counts;",
    );
    edit(
        "lstate.h",
        "LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);",
        "LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);\nLUAI_FUNC int wowsim_proto_addon (Proto *p);\nLUAI_FUNC void wowsim_profile_tick (lua_State *L);\nLUAI_FUNC void wowsim_count_call (lua_State *L);",
    );
    edit(
        "lstate.c",
        "L->tt = LUA_TTHREAD;",
        "L->tt = LUA_TTHREAD; L->hash = g->serial = 0;
         g->counts.active = g->counts.profile = g->counts.clock_on = 0;
         g->counts.clock = g->counts.ours = g->counts.api = 0;",
    );
    edit(
        "lvm.c",
        "  const Instruction *pc;\n reentry:",
        "  const Instruction *pc;\n  int is_addon;\n reentry:",
    );
    edit(
        "lvm.c",
        "  k = cl->p->k;",
        "  k = cl->p->k;\n  is_addon = cl->p->is_addon ? (cl->p->is_addon == 2) : wowsim_proto_addon(cl->p);",
    );
    edit(
        "lvm.c",
        "const Instruction i = *pc++;",
        "const Instruction i = *pc++;\n    if (G(L)->counts.clock_on && L->allowhook) G(L)->counts.clock++;\n    if (G(L)->counts.active && L->allowhook && is_addon) {\n      G(L)->counts.ours++;\n      if (G(L)->counts.profile) {\n        L->savedpc = pc;\n        wowsim_profile_tick(L);\n        base = L->base;\n      }\n    }",
    );
    edit(
        "ldo.c",
        "    if (L->hookmask & LUA_MASKCALL) {\n      L->savedpc++;  /* hooks assume 'pc' is already incremented */\n      luaD_callhook(L, LUA_HOOKCALL, -1);\n      L->savedpc--;  /* correct 'pc' */\n    }",
        "    if (L->hookmask & LUA_MASKCALL) {\n      L->savedpc++;  /* hooks assume 'pc' is already incremented */\n      luaD_callhook(L, LUA_HOOKCALL, -1);\n      L->savedpc--;  /* correct 'pc' */\n    }\n    if (G(L)->counts.active && L->allowhook) {\n      L->savedpc++;\n      wowsim_count_call(L);\n      L->savedpc--;\n    }",
    );
    edit(
        "ldo.c",
        "    if (L->hookmask & LUA_MASKCALL)\n      luaD_callhook(L, LUA_HOOKCALL, -1);",
        "    if (L->hookmask & LUA_MASKCALL)\n      luaD_callhook(L, LUA_HOOKCALL, -1);\n    if (G(L)->counts.active && L->allowhook)\n      wowsim_count_call(L);",
    );
    edit(
        "lgc.c",
        "o->gch.tt = tt;",
        "o->gch.tt = tt; o->gch.hash = ++g->serial;",
    );
    edit(
        "lstring.c",
        "u->uv.tt = LUA_TUSERDATA;",
        "u->uv.tt = LUA_TUSERDATA; u->uv.hash = ++G(L)->serial;",
    );
    edit(
        "ltable.c",
        "hashpointer(t, gcvalue(key))",
        "hashmod(t, gcvalue(key)->gch.hash)",
    );
    // The addon also builds string keys from widget identities.
    edit(
        "lbaselib.c",
        "#include \"lualib.h\"",
        "#include \"lualib.h\"\n#include \"lstate.h\"",
    );
    edit(
        "lbaselib.c",
        "lua_pushfstring(L, \"%s: %p\"",
        "if (iscollectable(L->base))
           lua_pushfstring(L, \"%s: %d\", luaL_typename(L, 1), (int)gcvalue(L->base)->gch.hash);
         else lua_pushfstring(L, \"%s: %p\"",
    );
    edit(
        "ldblib.c",
        "static const luaL_Reg dblib[] = {",
        "#include \"count.h\"\nstatic const luaL_Reg dblib[] = {\n{\"counter\", counter}, {\"instructions\", instructions},",
    );
    build
        .include(out)
        .include("src")
        .warnings(false)
        .compile("lua5.1");
}
