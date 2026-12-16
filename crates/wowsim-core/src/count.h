/* WoWSim's Lua 5.1 VM-wide debug counter.
 * Dispatch hooks in lvm.c and ldo.c check global_State.counts directly so every
 * thread/coroutine obeys the current measurement state regardless of when it
 * was created. */
#include <string.h>
#include "ldo.h"
#include "lstate.h"

int wowsim_proto_addon(Proto *p) {
    if (!p->is_addon) {
        const char *s = getstr(p->source);
        p->is_addon = (*s == '@' && strchr(s, '/') != NULL) ? 2 : 1;
    }
    return p->is_addon == 2;
}

static int addon(CallInfo *ci) {
    if (!isLua(ci)) return 0;
    Proto *p = ci_func(ci)->l.p;
    return p->is_addon ? (p->is_addon == 2) : wowsim_proto_addon(p);
}

/* Only stack profiles sample. Every instruction counts for the gate. */
#define SAMPLE 100

void wowsim_profile_tick(lua_State *L) {
    global_State *g = G(L);
    if ((unsigned)g->counts.ours % SAMPLE) return;
    ptrdiff_t top = savestack(L, L->top);
    ptrdiff_t ci_top = savestack(L, L->ci->top);
    luaD_checkstack(L, LUA_MINSTACK);
    L->ci->top = L->top + LUA_MINSTACK;
    L->allowhook = 0;
    lua_getfield(L, LUA_REGISTRYINDEX, "counter.profile");
    lua_pushinteger(L, SAMPLE);
    lua_call(L, 1, 0);
    L->allowhook = 1;
    L->ci->top = restorestack(L, ci_top);
    L->top = restorestack(L, top);
}

void wowsim_count_call(lua_State *L) {
    global_State *g = G(L);
    if (L->ci <= L->base_ci + 1 ||
        !addon(L->ci - 1) || addon(L->ci)) return;
    ptrdiff_t top = savestack(L, L->top);
    ptrdiff_t ci_top = savestack(L, L->ci->top);
    lua_Debug ar;
    ar.event = LUA_HOOKCALL;
    ar.currentline = -1;
    ar.i_ci = cast_int(L->ci - L->base_ci);
    luaD_checkstack(L, LUA_MINSTACK);
    L->ci->top = L->top + LUA_MINSTACK;
    L->allowhook = 0;
    lua_getfield(L, LUA_REGISTRYINDEX, "counter.library");
    lua_getinfo(L, "f", &ar);
    lua_rawget(L, -2);
    if (!lua_toboolean(L, -1)) {
        lua_getinfo(L, "n", &ar);
        if (isLua(L->ci) || !ar.name || strcmp(ar.name, "(for generator)")) {
            g->counts.api++;
            if (g->counts.profile) {
                lua_getfield(L, LUA_REGISTRYINDEX, "counter.profile");
                lua_pushstring(L, ar.name);
                lua_call(L, 1, 0);
            }
        }
    }
    L->allowhook = 1;
    L->ci->top = restorestack(L, ci_top);
    L->top = restorestack(L, top);
}

static int instructions(lua_State *L) {
    lua_pushnumber(L, G(L)->counts.clock);
    return 1;
}

static int counter(lua_State *L) {
    global_State *g = G(L);
    lua_settop(L, 2);
    g->counts.clock_on = !(lua_isboolean(L, 1) && !lua_toboolean(L, 1));
    g->counts.active = lua_istable(L, 1);
    g->counts.profile = lua_isfunction(L, 2);
    lua_setfield(L, LUA_REGISTRYINDEX, "counter.profile");
    lua_setfield(L, LUA_REGISTRYINDEX, "counter.library");
    lua_pushnumber(L, g->counts.ours);
    lua_pushnumber(L, g->counts.api);
    g->counts.ours = g->counts.api = 0;
    return 2;
}
