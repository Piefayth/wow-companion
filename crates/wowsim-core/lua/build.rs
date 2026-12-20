include!("../metadata.rs");

fn main() {
    use std::{env, fs, path::Path};
    println!("cargo:rerun-if-changed=src/count.h");
    println!("cargo:rerun-if-changed=src/record.h");
    println!("cargo:rerun-if-changed=src/blocks.h");
    println!("cargo:rerun-if-changed=src/secrets.h");
    // lua-src exposes its compiled library and public headers only. Locate the
    // locked sources through Cargo, including when using a vendored registry.
    let data = cargo_metadata();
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

    // Count executed basic blocks in the Lua standard libraries. Keep the VM
    // dispatch, allocator, collector and the counter callback outside the pass.
    let mut library = cc::Build::new();
    let msvc = env::var("CARGO_CFG_TARGET_ENV").unwrap() == "msvc";
    if msvc {
        library.archiver("llvm-lib");
    }
    library.cpp(true);
    library.define("lua_pushcclosure", "wowsim_pushlibrary");
    library
        .compiler(if msvc { "clang-cl" } else { "clang++" })
        .flag(if msvc { "/EHs" } else { "-fexceptions" })
        .flag(if msvc {
            "/clang:-fsanitize-coverage=trace-pc,bb,no-prune"
        } else {
            "-fsanitize-coverage=trace-pc,bb,no-prune"
        });
    for entry in fs::read_dir(source).unwrap() {
        let entry = entry.unwrap();
        let src_path = entry.path();
        if src_path.extension().is_some_and(|s| s == "c") {
            let dst = out.join(entry.file_name()).with_extension("cpp");
            fs::copy(&src_path, &dst).unwrap();
            if entry.file_name().to_string_lossy().ends_with("lib.c") {
                library.file(dst);
            } else {
                build.file(dst);
            }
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
        "lfunc.cpp",
        "c->c.isC = 1;",
        "c->c.isC = 1; c->c.is_library = 0;",
    );
    edit(
        "lapi.cpp",
        "LUA_API void lua_pushcclosure (lua_State *L, lua_CFunction fn, int n) {",
        "LUA_API void wowsim_pushlibrary (lua_State *L, lua_CFunction fn, int n) {\n\
           lua_pushcclosure(L, fn, n);\n\
           clvalue(L->top - 1)->c.is_library = 1;\n\
         }\n\
         LUA_API void lua_pushcclosure (lua_State *L, lua_CFunction fn, int n) {",
    );
    edit(
        "lobject.h",
        "  lu_byte maxstacksize;\n} Proto;",
        "  lu_byte maxstacksize;\n  lu_byte is_host, seen;\n  unsigned short slice;\n  unsigned int slot;\n} Proto;",
    );
    edit(
        "lfunc.cpp",
        "  f->maxstacksize = 0;",
        "  f->maxstacksize = 0;\n  f->is_host = f->seen = 0; f->slice = 0; f->slot = 0;",
    );
    // Bind declarations at compile time. A call via pcall has no Lua caller name.
    edit(
        "lparser.cpp",
        "  getlocvar(fs, fs->nactvar - 1).startpc = fs->pc;",
        r#"  LocVar *local = &getlocvar(fs, fs->nactvar - 1);
  local->startpc = fs->pc;
  global_State *g = G(ls->L);
  for (int i = 0; i < g->nslices; ++i) {
    if (!strcmp(g->slices[i].source, getstr(ls->source)) &&
        !strcmp(g->slices[i].name, getstr(local->varname))) {
      fs->f->p[fs->np - 1]->slice = i + 1;
      g->slices[i].definitions++;
    }
  }"#,
    );
    edit(
        "lstate.h",
        "typedef struct global_State {",
        "struct Slice { const char *source, *name; double work; int definitions; };\ntypedef struct global_State {\n  Slice *slices; int nslices;\n  unsigned char *cov_seen; unsigned int cov_size; int recording;",
    );
    edit(
        "lstate.h",
        "stringtable strt;",
        "stringtable strt; unsigned int serial; int secure; struct { lua_Number clock, ours, api, blocks; int active, profile, clock_on; } counts;",
    );
    edit(
        "lstate.h",
        "LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);",
        "LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);\nLUAI_FUNC void wowsim_profile_tick (lua_State *L);\nLUAI_FUNC lua_Number *wowsim_count_call (lua_State *L);",
    );
    edit(
        "lstate.h",
        "lua_CFunction panic;",
        "lua_CFunction panic;\n  unsigned int rng_state;\n  struct { int armed, what; } alloc_trace;",
    );
    edit(
        "lstate.h",
        "#define G(L)\t(L->l_G)",
        "#define G(L)\t(L->l_G)\nstruct WowsimAllocScope {\n  global_State *g;\n  int prev;\n  WowsimAllocScope(lua_State *L, int what) : g(G(L)), prev(g->alloc_trace.what) { g->alloc_trace.what = what; }\n  ~WowsimAllocScope() { g->alloc_trace.what = prev; }\n};",
    );
    edit(
        "lstate.cpp",
        "L->tt = LUA_TTHREAD;",
        "L->tt = LUA_TTHREAD; L->hash = g->serial = g->secure = 0;\n\
         g->slices = NULL; g->nslices = 0;\n\
         g->cov_seen = NULL; g->cov_size = g->recording = 0;\n\
         g->counts.active = g->counts.profile = g->counts.clock_on = 0;\n\
         g->counts.clock = g->counts.ours = g->counts.api = g->counts.blocks = 0;",
    );
    edit(
        "ldump.cpp",
        " n=f->sizep;",
        "}\nstatic void DumpChildren(const Proto* f, DumpState* D) {\n int i, n=f->sizep;",
    );
    edit(
        "ldump.cpp",
        " DumpConstants(f,D);",
        " DumpConstants(f,D);\n DumpChildren(f,D);",
    );
    edit(
        "ldump.cpp",
        " return D.status;\n}",
        " return D.status;\n}\n#include \"record.h\"",
    );
    edit(
        "lstate.h",
        "struct Slice {",
        "void wowsim_enter(Proto *p);\nvoid wowsim_index(Proto *p, unsigned int &slot);\nstruct Slice {",
    );
    edit(
        "ldo.cpp",
        "  cl = luaF_newLclosure(L, tf->nups, hvalue(gt(L)));",
        "  if (G(L)->recording) { unsigned int slot = 0; wowsim_index(tf, slot); }\n  cl = luaF_newLclosure(L, tf->nups, hvalue(gt(L)));",
    );
    // TValue copies (including table slots and upvalues) copy the whole tag.
    // Constructors overwrite it. GC and type dispatch see only the Lua type.
    edit(
        "lobject.h",
        "#define ttype(o)\t((o)->tt)",
        "#define SECRET_BIT 0x100\n#define issecret(o) ((o)->tt & SECRET_BIT)\n#define ttype(o) ((o)->tt & ~SECRET_BIT)",
    );
    edit(
        "lobject.h",
        "#define setttype(obj, tt) (ttype(obj) = (tt))",
        "#define setttype(obj, tag) ((obj)->tt = (tag))",
    );
    edit(
        "lstate.h",
        "#define G(L)\t(L->l_G)",
        "#define G(L)\t(L->l_G)\n#define checksecret(L,o,op) do { if (issecret(o) && !G(L)->secure) luaG_runerror(L, \"attempt to \" op \" a secret value\"); } while (0)",
    );
    for (op, values, action) in [
        ("NOT", "RB(i)", "test"),
        ("TEST", "ra", "test"),
        ("TESTSET", "RB(i)", "test"),
        ("EQ", "RKB(i) RKC(i)", "compare"),
        ("LE", "RKB(i) RKC(i)", "compare"),
        ("UNM", "RB(i)", "perform arithmetic on"),
        ("LEN", "RB(i)", "get length of"),
        ("FORPREP", "ra ra+1 ra+2", "perform arithmetic on"),
    ] {
        let case = format!("case OP_{op}: {{");
        let mut guarded = case.clone();
        for value in values.split_whitespace() {
            guarded.push_str(&format!("\n        guard({value}, \"{action}\");"));
        }
        edit("lvm.cpp", &case, &guarded);
    }
    edit(
        "lvm.cpp",
        "#define arith_op(op,tm) {",
        "#define guard(o,op) do { if (issecret(o)) Protect(checksecret(L,o,op)); } while (0)\n\
         #define arith_op(op,tm) { \\\n        guard(RKB(i), \"perform arithmetic on\"); guard(RKC(i), \"perform arithmetic on\");",
    );
    for op in ["gettable", "settable"] {
        let start = format!("void luaV_{op} (lua_State *L, const TValue *t, TValue *key, StkId val) {{");
        edit("lvm.cpp", &start, &format!("{start}\n  checksecret(L, key, \"index with\");"));
    }
    edit(
        "lvm.cpp",
        "void luaV_concat (lua_State *L, int total, int last) {",
        "void luaV_concat (lua_State *L, int total, int last) {\n  for (int i = 0; i < total; ++i) checksecret(L, L->base + last - i, \"concatenate\");",
    );
    for (line, value, op) in [
        ("setobj2s(L, L->top - 1, luaH_get(hvalue(t), L->top - 1));", "L->top-1", "index with"),
        ("setobj2t(L, luaH_set(L, hvalue(t), L->top-2), L->top-1);", "L->top-2", "index with"),
        ("more = luaH_next(L, hvalue(t), L->top - 1);", "L->top-1", "index with"),
        ("return !l_isfalse(o);", "o", "test"),
    ] {
        edit("lapi.cpp", line, &format!("checksecret(L, {value}, \"{op}\");\n  {line}"));
    }
    for line in ["return (o1 == luaO_nilobject", "i = (o1 == luaO_nilobject || o2 == luaO_nilobject) ? 0 : equalobj"] {
        edit("lapi.cpp", line, &format!("checksecret(L, o1, \"compare\"); checksecret(L, o2, \"compare\");\n  {line}"));
    }
    edit("lvm.cpp", "if (!ttisnil(cb))", "guard(cb, \"test\");\n        if (!ttisnil(cb))");
    edit(
        "lvm.cpp",
        "int luaV_lessthan (lua_State *L, const TValue *l, const TValue *r) {",
        "int luaV_lessthan (lua_State *L, const TValue *l, const TValue *r) {\n  checksecret(L, l, \"compare\"); checksecret(L, r, \"compare\");",
    );
    edit("lbaselib.cpp", "static const luaL_Reg base_funcs[] = {", include_str!("src/secrets.h"));

    // Reentry covers calls, returns, tail calls and coroutine resumes. Charge the
    // innermost named scope once, without a profiler callback on each instruction.
    edit(
        "lvm.cpp",
        "  /* main loop of interpreter */",
        r#"  if (G(L)->recording && !cl->p->seen) wowsim_enter(cl->p);
  lua_Number *work = &G(L)->counts.ours;
  if (G(L)->nslices && !cl->p->is_host) {
    for (CallInfo *ci = L->ci; ci > L->base_ci; --ci) {
      int slot = isLua(ci) ? ci_func(ci)->l.p->slice : 0;
      if (slot) { work = &G(L)->slices[slot - 1].work; break; }
    }
  }"#,
    );
    edit(
        "lvm.cpp",
        "const Instruction i = *pc++;",
        "const Instruction i = *pc++;\n    if (G(L)->counts.clock_on && L->allowhook) G(L)->counts.clock++;\n    if (G(L)->cov_seen && !cl->p->is_host) {\n      int _cov_line = getline(cl->p, pcRel(pc, cl->p));\n      if (_cov_line < 0) {\n        unsigned int _cov_id = (unsigned int)(-_cov_line);\n        if (_cov_id <= G(L)->cov_size) G(L)->cov_seen[_cov_id] = 1;\n      }\n    }\n    if (G(L)->counts.active && L->allowhook && !cl->p->is_host) {\n      (*work)++;\n      if (G(L)->counts.profile) {\n        L->savedpc = pc;\n        wowsim_profile_tick(L);\n        base = L->base;\n      }\n    }",
    );
    edit(
        "ldo.cpp",
        "    if (L->hookmask & LUA_MASKCALL) {\n      L->savedpc++;  /* hooks assume 'pc' is already incremented */\n      luaD_callhook(L, LUA_HOOKCALL, -1);\n      L->savedpc--;  /* correct 'pc' */\n    }",
        "    if (L->hookmask & LUA_MASKCALL) {\n      L->savedpc++;  /* hooks assume 'pc' is already incremented */\n      luaD_callhook(L, LUA_HOOKCALL, -1);\n      L->savedpc--;  /* correct 'pc' */\n    }\n    if (G(L)->counts.active && L->allowhook) {\n      L->savedpc++;\n      wowsim_count_call(L);\n      L->savedpc--;\n    }",
    );
    // Bridge Lua's C++ exception (`struct lua_longjmp *`) cleanly across Rust's
    // `catch_unwind` boundary without triggering Rust's foreign-exception abort,
    // and scope Clang's trace-pc callback destination to each C invocation.
    edit(
        "ldo.cpp",
        "int luaD_rawrunprotected (lua_State *L, Pfunc f, void *ud) {",
        r#"#include "blocks.h"
extern "C" void *wowsim_lua_try (lua_State *L, void (*fn)(lua_State *, void *), void *ud) {
  try {
    fn(L, ud);
    return NULL;
  } catch (struct lua_longjmp *e) {
    return (void *)e;
  }
}
extern "C" void wowsim_lua_rethrow (void *e) {
  throw (struct lua_longjmp *)e;
}
int luaD_rawrunprotected (lua_State *L, Pfunc f, void *ud) {
  lua_Number *outer = blocks;"#,
    );
    edit(
        "ldo.cpp",
        "return lj.status;",
        "blocks = outer; return lj.status;",
    );
    edit(
        "ldo.cpp",
        "n = (*curr_func(L)->c.f)(L);",
        "n = count_native(L);",
    );
    edit(
        "lstate.cpp",
        "g->panic = NULL;",
        "g->panic = NULL;\n  g->rng_state = 1u;\n  g->alloc_trace.armed = g->alloc_trace.what = 0;",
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
    // Lua 5.1 halves a thread's stack and call list once per collection, so the
    // size a collection leaves, and what the next calls allocate growing them,
    // depend on how deep everything before went. Leave the size a fresh thread
    // starts with, or what is in use (Lua's own HARDSTACKTESTS shrink): the heap
    // an input grows by is then the input's, whatever ran before it.
    edit(
        "lgc.cpp",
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
        "lgc.cpp",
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
        "ltable.cpp",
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
        "ltable.cpp",
        "  t->lastfree = gnode(t, size);  /* all positions are free */",
        "  t->lastfree = gnode(t, size);  /* all positions are free */
  t->placed = 0;
  t->phead = t->ptail = -1;",
    );
    edit(
        "ltable.cpp",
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
        "ltable.cpp",
        "      *n = *mp;  /* copy colliding node into free pos. (mp->next also goes) */",
        "      *n = *mp;  /* copy colliding node into free pos. (mp->next also goes) */
      { int i = cast_int(n - t->node);  /* and its place in the list */
        if (n->pprev >= 0) gnode(t, n->pprev)->pnext = i; else t->phead = i;
        if (n->pnext >= 0) gnode(t, n->pnext)->pprev = i; else t->ptail = i; }
      setnilvalue(gkey(mp));  /* `mp' is no longer in the list */",
    );
    edit(
        "ltable.cpp",
        "  gkey(mp)->value = key->value; gkey(mp)->tt = key->tt;",
        "  if (!ttisnil(gkey(mp))) unplace(t, mp);  /* a removed key's node, taken again */
  place(t, mp);
  gkey(mp)->value = key->value; gkey(mp)->tt = key->tt;",
    );
    edit(
        "ltable.cpp",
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
        "ltable.cpp",
        "  Node *nold = t->node;  /* save old hash ... */",
        "  Node *nold = t->node;  /* save old hash ... */
  int ohead = t->phead;",
    );
    edit(
        "ltable.cpp",
        "  for (i = twoto(oldhsize) - 1; i >= 0; i--) {
    Node *old = nold+i;",
        "  for (i = ohead; i >= 0; i = nold[i].pnext) {  /* in the order placed */
    Node *old = nold+i;",
    );
    edit(
        "ltable.cpp",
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
    edit(
        "ltable.cpp",
        "  resize(L, t, nasize, totaluse - na);",
        "  { int nh = totaluse - na, h = t->node == dummynode ? 0 : sizenode(t);
    resize(L, t, nasize > t->sizearray ? nasize : t->sizearray, nh > h ? nh : h); }",
    );
    // Registry keys include addresses of statics (e.g. TRACEBACK_KEY, NODE_MT_KEY).
    // Light userdata has no GC header or serial. Keep these keys in a single chain with
    // pointer equality, so relocating the executable cannot reorder the registry.
    edit(
        "ltable.cpp",
        "hashpointer(t, pvalue(key))",
        "hashmod(t, LUA_TLIGHTUSERDATA)",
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
           { char id[17]; sprintf(id, \"%016x\", gcvalue(L->base)->gch.hash);
             lua_pushfstring(L, \"%s: %s\", luaL_typename(L, 1), id); }
         else lua_pushfstring(L, \"%s: %p\"",
    );
    // Trace heap changes with their call stacks before
    // the allocator runs, while the old block and the CallInfo chain it may hold are still whole.
    // The armed flag and VM resize tag (1: thread stack, 2: call records, 3: string table,
    // 4: table array/hash parts; 0: object) live inside global_State (in the VM arena) so there
    // are no C globals and snapshot/restore restores them byte-for-byte. WowsimAllocScope restores
    // alloc_trace.what even across C++ OOM exceptions.
    edit(
        "lmem.cpp",
        "#include \"lstate.h\"",
        "#include \"lstate.h\"\nextern \"C\" void wowsim_alloc_trace (lua_State *L, void *ud, long long delta, int what);\nextern \"C\" void wowsim_alloc_set_armed (lua_State *L, int armed) { G(L)->alloc_trace.armed = armed; }",
    );
    edit(
        "lmem.cpp",
        "  block = (*g->frealloc)(g->ud, block, osize, nsize);",
        "  if (g->alloc_trace.armed) wowsim_alloc_trace(L, g->ud, (long long)nsize - (long long)osize, g->alloc_trace.what);\n  block = (*g->frealloc)(g->ud, block, osize, nsize);",
    );
    for (file, old, what) in [
        (
            "ldo.cpp",
            "  luaM_reallocvector(L, L->stack, L->stacksize, realsize, TValue);",
            1,
        ),
        (
            "ldo.cpp",
            "  luaM_reallocvector(L, L->base_ci, L->size_ci, newsize, CallInfo);",
            2,
        ),
        (
            "lstring.cpp",
            "    luaS_resize(L, tb->size*2);  /* too crowded */",
            3,
        ),
        ("ltable.cpp", "  resize(L, t, nasize, nsize);", 4),
        // rehash's resize as the placement-order edit above rewrote it
        (
            "ltable.cpp",
            "    resize(L, t, nasize > t->sizearray ? nasize : t->sizearray, nh > h ? nh : h);",
            4,
        ),
    ] {
        edit(
            file,
            old,
            // one block: lstring.cpp's resize is the body of an unbraced if
            &format!("  {{ WowsimAllocScope _alloc_scope(L, {what});\n{old}\n  }}"),
        );
    }
    edit(
        "ldblib.cpp",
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
