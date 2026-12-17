#[cfg(not(feature = "lua"))]
fn main() {}

#[cfg(feature = "lua")]
fn main() {
    use std::{env, fs, path::Path, process::Command};
    println!("cargo:rerun-if-changed=src/count.h");
    println!("cargo:rerun-if-changed=src/blocks.h");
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
    // Count executed basic blocks in the Lua standard libraries. Keep the VM
    // dispatch, allocator, collector and the counter callback outside the pass.
    let mut library = cc::Build::new();
    let msvc = env::var("CARGO_CFG_TARGET_ENV").unwrap() == "msvc";
    if msvc {
        library.archiver("llvm-lib");
    }
    library.define("lua_pushcclosure", "wowsim_pushlibrary");
    library
        .compiler(if msvc { "clang-cl" } else { "clang" })
        .flag(if msvc {
            "/clang:-fsanitize-coverage=trace-pc,bb,no-prune"
        } else {
            "-fsanitize-coverage=trace-pc,bb,no-prune"
        });
    for entry in fs::read_dir(source).unwrap() {
        let entry = entry.unwrap();
        let path = out.join(entry.file_name());
        fs::copy(entry.path(), &path).unwrap();
        if entry.file_name().to_string_lossy().ends_with("lib.c") {
            library.file(path);
        } else if path.extension().is_some_and(|s| s == "c") {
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
    // A library-created closure stays a library call through aliases and
    // iterators. No inspection of globals or debug names at dispatch time.
    edit(
        "lobject.h",
        "lu_byte nupvalues; GCObject *gclist;",
        "lu_byte nupvalues; lu_byte is_library; GCObject *gclist;",
    );
    edit(
        "lfunc.c",
        "c->c.isC = 1;",
        "c->c.isC = 1; c->c.is_library = 0;",
    );
    edit(
        "lapi.c",
        "LUA_API void lua_pushcclosure (lua_State *L, lua_CFunction fn, int n) {",
        "void wowsim_pushlibrary (lua_State *L, lua_CFunction fn, int n) {
           lua_pushcclosure(L, fn, n);
           clvalue(L->top - 1)->c.is_library = 1;
         }
         LUA_API void lua_pushcclosure (lua_State *L, lua_CFunction fn, int n) {",
    );
    edit(
        "lobject.h",
        "  lu_byte maxstacksize;\n} Proto;",
        "  lu_byte maxstacksize;\n  lu_byte is_host;\n} Proto;",
    );
    edit(
        "lfunc.c",
        "  f->maxstacksize = 0;",
        "  f->maxstacksize = 0;\n  f->is_host = 0;",
    );
    edit(
        "lstate.h",
        "stringtable strt;",
        "stringtable strt; unsigned int serial; struct { lua_Number clock, ours, api, blocks; int active, profile, clock_on; } counts;",
    );
    edit(
        "lstate.h",
        "LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);",
        "LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);\nLUAI_FUNC void wowsim_profile_tick (lua_State *L);\nLUAI_FUNC lua_Number *wowsim_count_call (lua_State *L);",
    );
    edit(
        "lstate.c",
        "L->tt = LUA_TTHREAD;",
        "L->tt = LUA_TTHREAD; L->hash = g->serial = 0;
         g->counts.active = g->counts.profile = g->counts.clock_on = 0;
         g->counts.clock = g->counts.ours = g->counts.api = g->counts.blocks = 0;",
    );
    edit(
        "lvm.c",
        "const Instruction i = *pc++;",
        "const Instruction i = *pc++;\n    if (G(L)->counts.clock_on && L->allowhook) G(L)->counts.clock++;\n    if (G(L)->counts.active && L->allowhook && !cl->p->is_host) {\n      G(L)->counts.ours++;\n      if (G(L)->counts.profile) {\n        L->savedpc = pc;\n        wowsim_profile_tick(L);\n        base = L->base;\n      }\n    }",
    );
    edit(
        "ldo.c",
        "    if (L->hookmask & LUA_MASKCALL) {\n      L->savedpc++;  /* hooks assume 'pc' is already incremented */\n      luaD_callhook(L, LUA_HOOKCALL, -1);\n      L->savedpc--;  /* correct 'pc' */\n    }",
        "    if (L->hookmask & LUA_MASKCALL) {\n      L->savedpc++;  /* hooks assume 'pc' is already incremented */\n      luaD_callhook(L, LUA_HOOKCALL, -1);\n      L->savedpc--;  /* correct 'pc' */\n    }\n    if (G(L)->counts.active && L->allowhook) {\n      L->savedpc++;\n      wowsim_count_call(L);\n      L->savedpc--;\n    }",
    );
    edit(
        "ldo.c",
        "int luaD_rawrunprotected (lua_State *L, Pfunc f, void *ud) {",
        r#"#include "blocks.h"
int luaD_rawrunprotected (lua_State *L, Pfunc f, void *ud) {
  lua_Number *outer = blocks;"#,
    );
    edit(
        "ldo.c",
        "return lj.status;",
        "blocks = outer; return lj.status;",
    );
    edit(
        "ldo.c",
        "n = (*curr_func(L)->c.f)(L);",
        "n = count_native(L);",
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
    // mlua keys the registry with addresses of statics. Light userdata
    // has no GC header or serial. Keep these keys in a single chain with
    // pointer equality, so relocating the executable cannot reorder the registry.
    edit(
        "ltable.c",
        "hashpointer(t, pvalue(key))",
        "hashmod(t, LUA_TLIGHTUSERDATA)",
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
    // The allocation trace (src/alloc.rs): each heap change with the stack making it, read before
    // the allocator runs, while the old block and the CallInfo chain it may hold are still whole.
    // The VM's own resizes say what they are (wowsim_alloc_what): a thread's stack (1) or call
    // records (2), the string table (3), a table's array and hash parts (4); 0 is an object.
    edit(
        "lmem.h",
        "LUAI_FUNC void *luaM_realloc_ (lua_State *L, void *block, size_t oldsize,",
        "extern int wowsim_alloc_what;\nLUAI_FUNC void *luaM_realloc_ (lua_State *L, void *block, size_t oldsize,",
    );
    edit(
        "lmem.c",
        "#include \"lmem.h\"",
        "#include \"lmem.h\"\nint wowsim_alloc_what = 0;\nextern volatile int wowsim_alloc_armed;\nvoid wowsim_alloc_trace (lua_State *L, long long delta, int what);",
    );
    edit(
        "lmem.c",
        "  block = (*g->frealloc)(g->ud, block, osize, nsize);",
        "  if (wowsim_alloc_armed) wowsim_alloc_trace(L, (long long)nsize - (long long)osize, wowsim_alloc_what);\n  block = (*g->frealloc)(g->ud, block, osize, nsize);",
    );
    for (file, old, what) in [
        (
            "ldo.c",
            "  luaM_reallocvector(L, L->stack, L->stacksize, realsize, TValue);",
            1,
        ),
        (
            "ldo.c",
            "  luaM_reallocvector(L, L->base_ci, L->size_ci, newsize, CallInfo);",
            2,
        ),
        (
            "lstring.c",
            "    luaS_resize(L, tb->size*2);  /* too crowded */",
            3,
        ),
        ("ltable.c", "  resize(L, t, nasize, nsize);", 4),
        ("ltable.c", "  resize(L, t, nasize, totaluse - na);", 4),
    ] {
        edit(
            file,
            old,
            // one block: lstring.c's resize is the body of an unbraced if
            &format!("  {{ wowsim_alloc_what = {what};\n{old}\n  wowsim_alloc_what = 0; }}"),
        );
    }
    edit(
        "ldblib.c",
        "static const luaL_Reg dblib[] = {",
        "#include \"count.h\"\nstatic const luaL_Reg dblib[] = {\n{\"counter\", counter}, {\"instructions\", instructions},",
    );
    library
        .include(out)
        .include("src")
        .warnings(false)
        .compile("lua-libraries");
    build
        .include(out)
        .include("src")
        .warnings(false)
        .compile("lua5.1");
}
