/* WoWSim's Lua 5.1 debug counter. The VM inherits hooks across coroutine
 * creation. All threads of the VM charge the same dispatch. */
#include "lstate.h"

static int addon(CallInfo *ci) {
    if (!isLua(ci)) return 0;
    const char *s = getstr(ci_func(ci)->l.p->source);
    return *s == '@' && strchr(s, '/') != NULL;
}

/* Only stack profiles sample. Every instruction counts for the gate. */
#define SAMPLE 100

static void count(lua_State *L, lua_Debug *ar) {
    global_State *g = G(L);
    if (ar->event == LUA_HOOKCOUNT) {
        g->counts.clock++;
        if (!g->counts.active || !addon(L->ci)) return;
        g->counts.ours++;
        if (!g->counts.profile || (unsigned)g->counts.ours % SAMPLE) return;
        lua_getfield(L, LUA_REGISTRYINDEX, "counter.profile");
        lua_pushinteger(L, SAMPLE);
    } else {
        if (!g->counts.active || L->ci <= L->base_ci + 1 ||
            !addon(L->ci - 1) || addon(L->ci)) return;
        lua_getfield(L, LUA_REGISTRYINDEX, "counter.library");
        lua_getinfo(L, "f", ar);
        lua_rawget(L, -2);
        if (lua_toboolean(L, -1)) return;
        lua_getinfo(L, "n", ar);
        if (!isLua(L->ci) && ar->name && !strcmp(ar->name, "(for generator)")) return;
        g->counts.api++;
        if (!g->counts.profile) return;
        lua_getfield(L, LUA_REGISTRYINDEX, "counter.profile");
        lua_pushstring(L, ar->name);
    }
    lua_call(L, 1, 0);
}

static int instructions(lua_State *L) {
    lua_pushnumber(L, G(L)->counts.clock);
    return 1;
}

static int counter(lua_State *L) {
    global_State *g = G(L);
    lua_settop(L, 2);
    g->counts.active = lua_istable(L, 1);
    g->counts.profile = lua_isfunction(L, 2);
    lua_setfield(L, LUA_REGISTRYINDEX, "counter.profile");
    lua_setfield(L, LUA_REGISTRYINDEX, "counter.library");
    lua_pushnumber(L, g->counts.ours);
    lua_pushnumber(L, g->counts.api);
    g->counts.ours = g->counts.api = 0;
    lua_sethook(L, count, LUA_MASKCOUNT | LUA_MASKCALL, 1);
    return 2;
}
