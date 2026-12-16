/* Exact Lua 5.1.5 VM state inspection and table-capacity helpers for snapshot/restore. */
#include "lstate.h"
#include "lobject.h"
#include "ltable.h"

typedef struct {
    unsigned int serial;
    lua_Number clock;
    lua_Number ours;
    lua_Number api;
    int active;
    int profile;
    lua_Hook hook;
    int hookmask;
    int hookcount;
} WowsimVmState;

void wowsim_vm_state_get(lua_State *L, WowsimVmState *out) {
    global_State *g = G(L);
    out->serial = g->serial;
    out->clock = g->counts.clock;
    out->ours = g->counts.ours;
    out->api = g->counts.api;
    out->active = g->counts.active;
    out->profile = g->counts.profile;
    out->hook = lua_gethook(L);
    out->hookmask = lua_gethookmask(L);
    out->hookcount = lua_gethookcount(L);
}

void wowsim_vm_state_set(lua_State *L, const WowsimVmState *in) {
    global_State *g = G(L);
    g->serial = in->serial;
    g->counts.clock = in->clock;
    g->counts.ours = in->ours;
    g->counts.api = in->api;
    g->counts.active = in->active;
    g->counts.profile = in->profile;
    lua_sethook(L, in->hook, in->hookmask, in->hookcount);
}

int wowsim_is_lua_closure(lua_State *L, int idx) {
    const TValue *o = L->base + (idx - 1);
    return ttisfunction(o) && !clvalue(o)->c.isC;
}

const void *wowsim_gc_ptr(lua_State *L, int idx) {
    const TValue *o = L->base + (idx - 1);
    return iscollectable(o) ? (const void *)gcvalue(o) : NULL;
}

int wowsim_thread_is_dead(lua_State *L, int idx) {
    lua_State *co = lua_tothread(L, idx);
    if (!co || co == G(L)->mainthread || co == L) return 1;
    int st = lua_status(co);
    if (st == LUA_YIELD) return 0;
    if (st == 0) {
        lua_Debug ar;
        if (lua_getstack(co, 0, &ar) > 0) return 0;
        return lua_gettop(co) == 0 ? 1 : 0;
    }
    return 1;
}
