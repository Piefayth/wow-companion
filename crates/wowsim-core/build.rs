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
    build.cpp(true);
    // MSVC: /EHs enables synchronous C++ exceptions without assuming extern "C"
    // functions never throw (unlike /EHsc). GCC/Clang: -fexceptions.
    build.flag_if_supported("/EHs");
    build.flag_if_supported("-fexceptions");
    for entry in fs::read_dir(source).unwrap() {
        let entry = entry.unwrap();
        let src_path = entry.path();
        if src_path.extension().is_some_and(|s| s == "c") {
            let dst = out.join(entry.file_name()).with_extension("cpp");
            fs::copy(&src_path, &dst).unwrap();
            build.file(dst);
        } else {
            let dst = out.join(entry.file_name());
            fs::copy(&src_path, &dst).unwrap();
        }
    }
    let edit = |file: &str, old: &str, new: &str| {
        let path = out.join(file);
        let code = fs::read_to_string(&path).unwrap();
        assert_eq!(code.matches(old).count(), 1, "{file}: {old}");
        fs::write(path, code.replace(old, new)).unwrap();
    };

    // Compile Lua 5.1 as C++ so LUAI_THROW throws a C++ exception instead of calling
    // longjmp across Rust frames, while keeping C linkage for public LUA_API symbols.
    let luaconf = fs::read_to_string(out.join("luaconf.h")).unwrap();
    assert!(
        luaconf.contains("#define LUAI_THROW(L,c)\tthrow(c)"),
        "expected C++ exception LUAI_THROW in luaconf.h"
    );
    edit(
        "luaconf.h",
        "#define LUA_API\t\textern",
        "#define LUA_API\t\textern \"C\"",
    );
    // Bridge Lua's C++ exception (`struct lua_longjmp *`) cleanly across Rust's
    // `catch_unwind` boundary without triggering Rust's foreign-exception abort.
    edit(
        "ldo.cpp",
        "int luaD_rawrunprotected (lua_State *L, Pfunc f, void *ud) {",
        "extern \"C\" void *wowsim_lua_try (lua_State *L, void (*fn)(lua_State *, void *), void *ud) {\n\
  try {\n\
    fn(L, ud);\n\
    return NULL;\n\
  } catch (struct lua_longjmp *e) {\n\
    return (void *)e;\n\
  }\n\
}\n\
extern \"C\" void wowsim_lua_rethrow (void *e) {\n\
  throw (struct lua_longjmp *)e;\n\
}\n\
int luaD_rawrunprotected (lua_State *L, Pfunc f, void *ud) {",
    );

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
        "lstate.cpp",
        "L->tt = LUA_TTHREAD;",
        "L->tt = LUA_TTHREAD; L->hash = g->serial = 0;
         g->counts.active = g->counts.profile = 0;
         g->counts.clock = g->counts.ours = g->counts.api = 0;",
    );
    edit(
        "lstate.cpp",
        "g->panic = NULL;",
        "g->panic = NULL;\n  g->rng_state = 1u;",
    );
    edit(
        "lgc.cpp",
        "o->gch.tt = tt;",
        "o->gch.tt = tt; o->gch.hash = ++g->serial;",
    );
    edit(
        "lstring.cpp",
        "u->uv.tt = LUA_TUSERDATA;",
        "u->uv.tt = LUA_TUSERDATA; u->uv.hash = ++G(L)->serial;",
    );
    edit(
        "ltable.cpp",
        "hashpointer(t, gcvalue(key))",
        "hashmod(t, gcvalue(key)->gch.hash)",
    );
    // Keep math.random / math.randomseed state inside global_State (in the VM arena)
    // instead of the process/thread C runtime rand() state so snapshot/restore is exact.
    // Source: WoW's closed-source math.random PRNG is undocumented; stock Lua 5.1 on
    // Windows MSVC calls UCRT rand() (32-bit LCG: state = state * 214013 + 2531011,
    // initial seed 1, output (state >> 16) & 0x7fff). Choosing the same LCG here is our
    // choice and does not affect any verdict: addon code uses math.random only for UUID
    // hex generation and confetti animation, and gates require only identical repeatability
    // across snapshot/restore. Mask and divisor share WOWSIM_RAND_MAX.
    edit(
        "lmathlib.cpp",
        "#include \"lualib.h\"",
        "#include \"lualib.h\"\n#include \"lstate.h\"",
    );
    edit(
        "lmathlib.cpp",
        "static int math_random (lua_State *L) {",
        "#define WOWSIM_RAND_MAX 0x7fff\n\
static int wowsim_rand (lua_State *L) {\n\
  global_State *g = G(L);\n\
  g->rng_state = g->rng_state * 214013u + 2531011u;\n\
  return (int)((g->rng_state >> 16) & WOWSIM_RAND_MAX);\n\
}\n\
static int math_random (lua_State *L) {",
    );
    edit(
        "lmathlib.cpp",
        "(rand()%RAND_MAX) / (lua_Number)RAND_MAX",
        "(wowsim_rand(L)%WOWSIM_RAND_MAX) / (lua_Number)WOWSIM_RAND_MAX",
    );
    edit(
        "lmathlib.cpp",
        "srand(luaL_checkint(L, 1));",
        "G(L)->rng_state = (unsigned int)luaL_checkint(L, 1);",
    );
    // The addon also builds string keys from widget identities.
    edit(
        "lbaselib.cpp",
        "#include \"lualib.h\"",
        "#include \"lualib.h\"\n#include \"lstate.h\"",
    );
    edit(
        "lbaselib.cpp",
        "lua_pushfstring(L, \"%s: %p\"",
        "if (iscollectable(L->base))
           lua_pushfstring(L, \"%s: %d\", luaL_typename(L, 1), (int)gcvalue(L->base)->gch.hash);
         else lua_pushfstring(L, \"%s: %p\"",
    );
    edit(
        "ldblib.cpp",
        "static const luaL_Reg dblib[] = {",
        "#include \"count.h\"\nstatic const luaL_Reg dblib[] = {\n{\"counter\", counter}, {\"instructions\", instructions},",
    );
    build
        .include(out)
        .include("src")
        .warnings(false)
        .compile("lua5.1");
}
