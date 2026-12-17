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

    // Lua 5.1 hashes reference keys by address, which differs every run. Hash
    // them by a creation serial instead (tostring's identity below too). Where
    // a key hashes then decides only how long its chain is: when a table grows
    // and the order `next` visits it are the table's own (below). Sharing the
    // string hash field fits the other objects' padding on 64-bit Lua and
    // leaves equality alone.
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
    // Lua 5.1 halves a thread's stack and call list once per collection, so the
    // size a collection leaves, and what the next calls allocate growing them,
    // depend on how deep everything before went. Leave the size a fresh thread
    // starts with, or what is in use (Lua's own HARDSTACKTESTS shrink): the heap
    // an input grows by is then the input's, whatever ran before it.
    edit(
        "lgc.c",
        "  if (4*ci_used < L->size_ci && 2*BASIC_CI_SIZE < L->size_ci)
    luaD_reallocCI(L, L->size_ci/2);  /* still big enough... */
  condhardstacktests(luaD_reallocCI(L, ci_used + 1));
  if (4*s_used < L->stacksize &&
      2*(BASIC_STACK_SIZE+EXTRA_STACK) < L->stacksize)
    luaD_reallocstack(L, L->stacksize/2);  /* still big enough... */
  condhardstacktests(luaD_reallocstack(L, s_used));",
        "  int ci = ci_used + 1 > BASIC_CI_SIZE ? ci_used + 1 : BASIC_CI_SIZE;
  int s = s_used > BASIC_STACK_SIZE - 1 ? s_used : BASIC_STACK_SIZE - 1;
  if (L->size_ci != ci) luaD_reallocCI(L, ci);
  if (L->stacksize != s + 1 + EXTRA_STACK) luaD_reallocstack(L, s);",
    );
    // The same for the string table and the concatenation buffer: the string
    // table the size growth from a fresh one reaches for the strings alive,
    // the buffer empty, as a fresh state's.
    edit(
        "lgc.c",
        "  if (g->strt.nuse < cast(lu_int32, g->strt.size/4) &&
      g->strt.size > MINSTRTABSIZE*2)
    luaS_resize(L, g->strt.size/2);  /* table is too big */
  /* check size of buffer */
  if (luaZ_sizebuffer(&g->buff) > LUA_MINBUFFER*2) {  /* buffer too big? */
    size_t newsize = luaZ_sizebuffer(&g->buff) / 2;
    luaZ_resizebuffer(L, &g->buff, newsize);
  }",
        "  int size = MINSTRTABSIZE;
  while (g->strt.nuse > cast(lu_int32, size)) size *= 2;
  if (g->strt.size != size) luaS_resize(L, size);
  luaZ_resizebuffer(L, &g->buff, 0);",
    );
    // Lua 5.1 grows a table when a key's main position is taken and no node
    // below `lastfree` is free, so when a table grows, and the heap an input
    // grows by, depend on where keys hash, which any change to the code that
    // made them moves. Grow when as many keys have been placed
    // since the last resize as the table has nodes. Every placement uses at
    // most one never-used node and a used one never frees again before a
    // resize (Lua keeps a removed key's node), so while fewer have been placed
    // a free node is always found. Lua also shrinks a table only when such an
    // insert happens to come while few keys are alive, so a table's size
    // depended on when its inserts came; it never shrinks here. A table's size
    // is Lua's size for the most keys it has held.
    //
    // Lua 5.1's `next` visits the hash part in node order, which is where keys
    // hash: the order `pairs` gives, and so what an order-dependent loop does,
    // moved with every object made anywhere before the keys (a shared maker's,
    // CreateFrame's, the host's). Lua leaves the order unspecified; here `next`
    // visits the hash part in the order its keys were placed, a list through
    // the nodes (a node moved to make room keeps its place in it; a resize
    // places the live keys again in that order), so the order is the table's
    // own operations' alone.
    edit(
        "lobject.h",
        "  TKey i_key;
} Node;",
        "  TKey i_key;
  int pnext, pprev;  /* the nodes placed after and before it, -1 for none */
} Node;",
    );
    edit(
        "ltable.c",
        "  {{{NULL}, LUA_TNIL, NULL}}  /* key */
};",
        "  {{{NULL}, LUA_TNIL, NULL}},  /* key */
  -1, -1
};",
    );
    edit(
        "lobject.h",
        "  int sizearray;  /* size of `array' array */
} Table;",
        "  int sizearray;  /* size of `array' array */
  int placed;  /* keys placed in `node' since it was made */
  int phead, ptail;  /* the first and last node placed, -1 for none */
} Table;",
    );
    edit(
        "ltable.c",
        "  t->lastfree = gnode(t, size);  /* all positions are free */",
        "  t->lastfree = gnode(t, size);  /* all positions are free */
  t->placed = 0;
  t->phead = t->ptail = -1;",
    );
    edit(
        "ltable.c",
        "static TValue *newkey (lua_State *L, Table *t, const TValue *key) {",
        "/* a node with a key is in the placement list, one without is not */
static void unplace (Table *t, Node *n) {
  if (n->pprev >= 0) gnode(t, n->pprev)->pnext = n->pnext; else t->phead = n->pnext;
  if (n->pnext >= 0) gnode(t, n->pnext)->pprev = n->pprev; else t->ptail = n->pprev;
}
static void place (Table *t, Node *n) {
  int i = cast_int(n - t->node);
  n->pnext = -1;
  n->pprev = t->ptail;
  if (t->ptail >= 0) gnode(t, t->ptail)->pnext = i; else t->phead = i;
  t->ptail = i;
}
static TValue *newkey (lua_State *L, Table *t, const TValue *key) {",
    );
    edit(
        "ltable.c",
        "      *n = *mp;  /* copy colliding node into free pos. (mp->next also goes) */",
        "      *n = *mp;  /* copy colliding node into free pos. (mp->next also goes) */
      { int i = cast_int(n - t->node);  /* and its place in the list */
        if (n->pprev >= 0) gnode(t, n->pprev)->pnext = i; else t->phead = i;
        if (n->pnext >= 0) gnode(t, n->pnext)->pprev = i; else t->ptail = i; }
      setnilvalue(gkey(mp));  /* `mp' is no longer in the list */",
    );
    edit(
        "ltable.c",
        "  gkey(mp)->value = key->value; gkey(mp)->tt = key->tt;",
        "  if (!ttisnil(gkey(mp))) unplace(t, mp);  /* a removed key's node, taken again */
  place(t, mp);
  gkey(mp)->value = key->value; gkey(mp)->tt = key->tt;",
    );
    edit(
        "ltable.c",
        "  for (i -= t->sizearray; i < sizenode(t); i++) {  /* then hash part */
    if (!ttisnil(gval(gnode(t, i)))) {  /* a non-nil value? */
      setobj2s(L, key, key2tval(gnode(t, i)));
      setobj2s(L, key+1, gval(gnode(t, i)));
      return 1;
    }
  }",
        "  /* then hash part, in placement order */
  for (i = i > t->sizearray ? gnode(t, i - 1 - t->sizearray)->pnext : t->phead; i >= 0; i = gnode(t, i)->pnext) {
    if (!ttisnil(gval(gnode(t, i)))) {  /* a non-nil value? */
      setobj2s(L, key, key2tval(gnode(t, i)));
      setobj2s(L, key+1, gval(gnode(t, i)));
      return 1;
    }
  }",
    );
    edit(
        "ltable.c",
        "  Node *nold = t->node;  /* save old hash ... */",
        "  Node *nold = t->node;  /* save old hash ... */
  int ohead = t->phead;",
    );
    edit(
        "ltable.c",
        "  for (i = twoto(oldhsize) - 1; i >= 0; i--) {
    Node *old = nold+i;",
        "  for (i = ohead; i >= 0; i = nold[i].pnext) {  /* in the order placed */
    Node *old = nold+i;",
    );
    edit(
        "ltable.c",
        "  Node *mp = mainposition(t, key);
  if (!ttisnil(gval(mp)) || mp == dummynode) {
    Node *othern;
    Node *n = getfreepos(t);  /* get a free place */
    if (n == NULL) {  /* cannot find a free place? */
      rehash(L, t, key);  /* grow table */
      return luaH_set(L, t, key);  /* re-insert key into grown table */
    }",
        "  Node *mp = mainposition(t, key);
  if (t->node == dummynode || t->placed == sizenode(t)) {
    rehash(L, t, key);
    return luaH_set(L, t, key);
  }
  t->placed++;
  if (!ttisnil(gval(mp))) {
    Node *othern;
    Node *n = getfreepos(t);  /* found: fewer placed than nodes */",
    );
    edit("ltable.c", "  resize(L, t, nasize, totaluse - na);",
      "  { int nh = totaluse - na, h = t->node == dummynode ? 0 : sizenode(t);
    resize(L, t, nasize > t->sizearray ? nasize : t->sizearray, nh > h ? nh : h); }");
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
           { char id[17]; sprintf(id, \"%016x\", gcvalue(L->base)->gch.hash);
             lua_pushfstring(L, \"%s: %s\", luaL_typename(L, 1), id); }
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
        // rehash's resize as the placement-order edit above rewrote it
        ("ltable.c", "    resize(L, t, nasize > t->sizearray ? nasize : t->sizearray, nh > h ? nh : h); }", 4),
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
