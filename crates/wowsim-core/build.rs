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
    edit(
        "lstate.h",
        "stringtable strt;",
        "stringtable strt; unsigned int serial; struct { lua_Number clock, ours, api; int active, profile; } counts;",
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
