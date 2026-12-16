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
    // order and whether a deleted slot can be reused without resizing. Hash an
    // object by where it was made instead: the function whose code made it (or
    // that called the C function that did) and how many that function made
    // before, so objects made anywhere else, by other code or the host, never
    // move it (the function's line spread by Knuth's multiplicative constant,
    // 2^32 over the golden ratio). Objects made with no Lua function running
    // take one count of their own. Sharing the string hash field fits the other objects' padding
    // on 64-bit Lua and leaves equality alone.
    edit("lobject.h", "    unsigned int hash;", "");
    edit(
        "lobject.h",
        "GCObject *next; lu_byte tt;",
        "GCObject *next; unsigned int hash; lu_byte tt;",
    );
    edit(
        "lobject.h",
        "  lu_byte maxstacksize;
} Proto;",
        "  lu_byte maxstacksize;
  unsigned int made;  /* objects its code has made */
} Proto;",
    );
    edit("lfunc.c", "  f->source = NULL;", "  f->source = NULL;
  f->made = 0;");
    edit(
        "lstate.h",
        "stringtable strt;",
        "stringtable strt; unsigned int serial; struct { lua_Number clock, ours, api; int active, profile; } counts;",
    );
    edit(
        "lstate.h",
        "LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);",
        "LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);
LUAI_FUNC unsigned int luaC_serial (lua_State *L);",
    );
    edit(
        "lstate.c",
        "L->tt = LUA_TTHREAD;",
        "L->tt = LUA_TTHREAD; L->hash = g->serial = 0;
         g->counts.active = g->counts.profile = 0;
         g->counts.clock = g->counts.ours = g->counts.api = 0;",
    );
    edit(
        "lgc.c",
        "void luaC_link (lua_State *L, GCObject *o, lu_byte tt) {",
        "unsigned int luaC_serial (lua_State *L) {
  CallInfo *ci;
  if (L->ci != NULL)
    for (ci = L->ci; ci >= L->base_ci; ci--)
      if (ttisfunction(ci->func) && !clvalue(ci->func)->c.isC) {
        Proto *p = clvalue(ci->func)->l.p;
        unsigned int site = (p->source ? p->source->tsv.hash : 0) ^ ((unsigned int)p->linedefined * 2654435761u);
        return site + ++p->made;
      }
  return ++G(L)->serial;
}

void luaC_link (lua_State *L, GCObject *o, lu_byte tt) {",
    );
    edit(
        "lgc.c",
        "o->gch.tt = tt;",
        "o->gch.tt = tt; o->gch.hash = luaC_serial(L);",
    );
    edit(
        "lstring.c",
        "u->uv.tt = LUA_TUSERDATA;",
        "u->uv.tt = LUA_TUSERDATA; u->uv.hash = luaC_serial(L);",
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
    edit(
        "lobject.h",
        "  int sizearray;  /* size of `array' array */
} Table;",
        "  int sizearray;  /* size of `array' array */
  int placed;  /* keys placed in `node' since it was made */
} Table;",
    );
    edit(
        "ltable.c",
        "  t->lastfree = gnode(t, size);  /* all positions are free */",
        "  t->lastfree = gnode(t, size);  /* all positions are free */
  t->placed = 0;",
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
