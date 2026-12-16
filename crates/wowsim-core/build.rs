#[cfg(not(feature = "lua"))]
fn main() {}

#[cfg(feature = "lua")]
fn main() {
    use std::{env, fs, path::Path, process::Command};
    println!("cargo:rerun-if-changed=src/count.h");
    println!("cargo:rerun-if-changed=src/snap.h");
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
        "  int sizearray;  /* size of `array' array */",
        "  int sizearray;  /* size of `array' array */\n  unsigned long long mut_seq;",
    );
    edit(
        "lstate.h",
        "stringtable strt;",
        "stringtable strt; unsigned int serial; unsigned long long mut_seq; struct { lua_Number clock, ours, api; int active, profile; } counts;",
    );
    edit(
        "lstate.c",
        "L->tt = LUA_TTHREAD;",
        "L->tt = LUA_TTHREAD; L->hash = g->serial = 0; g->mut_seq = 0;
         g->counts.active = g->counts.profile = 0;
         g->counts.clock = g->counts.ours = g->counts.api = 0;",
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
        "#include \"count.h\"\n#include \"snap.h\"\nstatic const luaL_Reg dblib[] = {\n{\"counter\", counter}, {\"instructions\", instructions},",
    );
    edit(
        "ltable.c",
        "  t->sizearray = 0;",
        "  t->sizearray = 0;\n  t->mut_seq = 0;",
    );
    edit(
        "ltable.c",
        "  t->flags = 0;",
        "  t->flags = 0;\n  t->mut_seq = ++G(L)->mut_seq;",
    );
    edit(
        "ltable.c",
        "  const TValue *p = luaH_getnum(t, key);",
        "  t->mut_seq = ++G(L)->mut_seq;\n  const TValue *p = luaH_getnum(t, key);",
    );
    edit(
        "ltable.c",
        "  const TValue *p = luaH_getstr(t, key);",
        "  t->mut_seq = ++G(L)->mut_seq;\n  const TValue *p = luaH_getstr(t, key);",
    );
    edit(
        "lapi.c",
        "      hvalue(obj)->metatable = mt;",
        "      hvalue(obj)->metatable = mt;\n      hvalue(obj)->mut_seq = ++G(L)->mut_seq;",
    );
    edit(
        "lgc.c",
        "static void cleartable (GCObject *l) {",
        "static void cleartable (global_State *g, GCObject *l) {",
    );
    edit(
        "lgc.c",
        "          setnilvalue(o);  /* remove value */",
        "          { setnilvalue(o); h->mut_seq = ++g->mut_seq; }  /* remove value */",
    );
    edit(
        "lgc.c",
        "        setnilvalue(gval(n));  /* remove value ... */",
        "        setnilvalue(gval(n)); h->mut_seq = ++g->mut_seq;  /* remove value ... */",
    );
    edit(
        "lgc.c",
        "  cleartable(g->weak);  /* remove collected objects from weak tables */",
        "  cleartable(g, g->weak);  /* remove collected objects from weak tables */",
    );
    edit(
        "ltable.c",
        "void luaH_resizearray (lua_State *L, Table *t, int nasize) {",
        "unsigned long long wowsim_table_mut_seq (lua_State *L, int idx) {\n\
  return hvalue(L->base + (idx - 1))->mut_seq;\n\
}\n\
void wowsim_table_set_mut_seq (lua_State *L, int idx, unsigned long long seq) {\n\
  hvalue(L->base + (idx - 1))->mut_seq = seq;\n\
}\n\
void wowsim_table_caps (lua_State *L, int idx, int *nasize, int *nhsize) {\n\
  Table *t = hvalue(L->base + (idx - 1));\n\
  *nasize = t->sizearray;\n\
  *nhsize = (t->node == dummynode) ? 0 : sizenode(t);\n\
}\n\
void wowsim_table_resize (lua_State *L, int idx, int nasize, int nhsize) {\n\
  Table *t = hvalue(L->base + (idx - 1));\n\
  resize(L, t, nasize, nhsize);\n\
}\n\
void luaH_resizearray (lua_State *L, Table *t, int nasize) {",
    );
    build
        .include(out)
        .include("src")
        .warnings(false)
        .compile("lua5.1");
}
