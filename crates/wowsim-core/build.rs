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
        "lstate.h",
        "stringtable strt;",
        "stringtable strt; unsigned int serial; struct { lua_Number clock, ours, api; int active, profile; } counts;",
    );
    edit(
        "lstate.h",
        "lua_CFunction panic;",
        "lua_CFunction panic;\n  unsigned int rng_state;",
    );
    edit(
        "lstate.c",
        "L->tt = LUA_TTHREAD;",
        "L->tt = LUA_TTHREAD; L->hash = g->serial = 0;
         g->counts.active = g->counts.profile = 0;
         g->counts.clock = g->counts.ours = g->counts.api = 0;",
    );
    edit(
        "lstate.c",
        "g->panic = NULL;",
        "g->panic = NULL;\n  g->rng_state = 1u;",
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
    // Keep math.random / math.randomseed state inside global_State (in the VM arena)
    // instead of the process/thread C runtime rand() state so snapshot/restore is exact.
    edit(
        "lmathlib.c",
        "#include \"lualib.h\"",
        "#include \"lualib.h\"\n#include \"lstate.h\"",
    );
    edit(
        "lmathlib.c",
        "static int math_random (lua_State *L) {",
        "static int wowsim_rand (lua_State *L) {\n\
  global_State *g = G(L);\n\
  g->rng_state = g->rng_state * 214013u + 2531011u;\n\
  return (int)((g->rng_state >> 16) & 0x7fff);\n\
}\n\
static int math_random (lua_State *L) {",
    );
    edit(
        "lmathlib.c",
        "rand()%RAND_MAX",
        "wowsim_rand(L)%RAND_MAX",
    );
    edit(
        "lmathlib.c",
        "srand(luaL_checkint(L, 1));",
        "G(L)->rng_state = (unsigned int)luaL_checkint(L, 1);",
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
