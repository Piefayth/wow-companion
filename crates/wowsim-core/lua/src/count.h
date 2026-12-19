/* WoWSim's Lua 5.1 VM-wide debug counter.
 * Dispatch hooks in lvm.c and ldo.c check global_State.counts directly so every
 * thread/coroutine obeys the current measurement state regardless of when it
 * was created. */
#include "ldo.h"
#include "lstate.h"
#pragma clang attribute push(__attribute__((no_sanitize("coverage"))), apply_to=function)

/* Only the simulator loader marks chunks. All generated Lua (including
 * snippets, macro bodies and their nested functions) defaults to addon. */
static void mark_host(Proto *p) {
    p->is_host = 1;
    for (int i = 0; i < p->sizep; i++) mark_host(p->p[i]);
}

#ifdef __cplusplus
extern "C"
#endif
int wowsim_host(lua_State *L) {
    luaL_checktype(L, 1, LUA_TFUNCTION);
    luaL_argcheck(L, !lua_iscfunction(L, 1), 1, "Lua function required");
    mark_host(clvalue(L->base)->l.p);
    lua_settop(L, 1);
    return 1;
}

static int addon(CallInfo *ci) {
    return isLua(ci) && !ci_func(ci)->l.p->is_host;
}

extern "C" void wowsim_slices(lua_State *L, Slice *slices, int count) {
    G(L)->slices = slices;
    G(L)->nslices = count;
}

extern "C" void wowsim_coverage_set(lua_State *L, unsigned char *seen, unsigned int size) {
    global_State *g = G(L);
    g->cov_seen = seen;
    g->cov_size = size;
}

extern "C" double wowsim_frame(lua_State *L) {
    global_State *g = G(L);
    double work = g->counts.ours;
    g->counts.ours = 0;
    g->counts.active = 1;
    return work;
}

/* Stack profiles sample every counts.profile addon instructions. */
#define SAMPLE 100

void wowsim_profile_tick(lua_State *L) {
    global_State *g = G(L);
    if ((unsigned)g->counts.ours % (unsigned)g->counts.profile) return;
    ptrdiff_t top = savestack(L, L->top);
    ptrdiff_t ci_top = savestack(L, L->ci->top);
    luaD_checkstack(L, LUA_MINSTACK);
    L->ci->top = L->top + LUA_MINSTACK;
    L->allowhook = 0;
    lua_getfield(L, LUA_REGISTRYINDEX, "counter.profile");
    lua_pushinteger(L, g->counts.profile);
    lua_call(L, 1, 0);
    L->allowhook = 1;
    L->ci->top = restorestack(L, ci_top);
    L->top = restorestack(L, top);
}

lua_Number *wowsim_count_call(lua_State *L) {
    global_State *g = G(L);
    CallInfo *caller = L->ci - 1;
    while (caller > L->base_ci && !isLua(caller) && ci_func(caller)->c.is_library)
        --caller;  /* pcall and other library trampolines */
    if (caller <= L->base_ci || !addon(caller) || addon(L->ci)) return NULL;
    if (!isLua(L->ci) && ci_func(L->ci)->c.is_library) return &g->counts.blocks;
    g->counts.api++;
    if (!g->counts.profile) return NULL;
    ptrdiff_t top = savestack(L, L->top);
    ptrdiff_t ci_top = savestack(L, L->ci->top);
    lua_Debug ar;
    ar.event = LUA_HOOKCALL;
    ar.currentline = -1;
    ar.i_ci = cast_int(L->ci - L->base_ci);
    luaD_checkstack(L, LUA_MINSTACK);
    L->ci->top = L->top + LUA_MINSTACK;
    L->allowhook = 0;
    lua_getinfo(L, "n", &ar);
    lua_getfield(L, LUA_REGISTRYINDEX, "counter.profile");
    lua_pushstring(L, ar.name);
    lua_call(L, 1, 0);
    L->allowhook = 1;
    L->ci->top = restorestack(L, ci_top);
    L->top = restorestack(L, top);
    return NULL;
}

static int instructions(lua_State *L) {
    lua_pushnumber(L, G(L)->counts.clock);
    return 1;
}

static int counter(lua_State *L) {
    global_State *g = G(L);
    lua_Integer every = luaL_optinteger(L, 3, SAMPLE);
    luaL_argcheck(L, every > 0, 3, "sample interval must be positive");
    lua_settop(L, 2);
    g->counts.clock_on = !(lua_isboolean(L, 1) && !lua_toboolean(L, 1));
    g->counts.active = lua_toboolean(L, 1);
    g->counts.profile = lua_isfunction(L, 2) ? (int)every : 0;
    lua_setfield(L, LUA_REGISTRYINDEX, "counter.profile");
    lua_pushnumber(L, g->counts.ours);
    lua_pushnumber(L, g->counts.api);
    lua_pushnumber(L, g->counts.blocks);
    g->counts.ours = g->counts.api = g->counts.blocks = 0;
    return 3;
}

#pragma clang attribute pop
