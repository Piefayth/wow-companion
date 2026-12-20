/* Included in lbaselib. Mutate only the call's argument slots, never the
 * underlying string, table, or the caller's copy of the value. */
static int sim_secure(lua_State *L) {
    lua_pushboolean(L, G(L)->secure);
    return 1;
}

static int sim_setsecure(lua_State *L) {
    G(L)->secure = lua_toboolean(L, 1);
    return 0;
}

static int sim_secret(lua_State *L) {
    lua_pushboolean(L, L->base < L->top && issecret(L->base));
    return 1;
}

static int sim_secrettable(lua_State *L) {
    lua_pushboolean(L, L->base < L->top && ttistable(L->base) && issecret(L->base));
    return 1;
}

static int sim_access(lua_State *L) {
    lua_pushboolean(L, G(L)->secure || L->base == L->top || !issecret(L->base));
    return 1;
}

static int sim_hassecrets(lua_State *L) {
    StkId p = L->base;
    while (p < L->top && !issecret(p)) ++p;
    lua_pushboolean(L, p < L->top);
    return 1;
}

static int sim_wrap(lua_State *L) {
    for (StkId p = L->base; p < L->top; ++p) p->tt |= SECRET_BIT;
    return lua_gettop(L);
}

static int sim_consume(lua_State *L) {
    for (StkId p = L->base; p < L->top; ++p) p->tt &= ~SECRET_BIT;
    return lua_gettop(L);
}

static int sim_scrub(lua_State *L) {
    for (StkId p = L->base; p < L->top; ++p)
        if (issecret(p)) setnilvalue(p);
    return lua_gettop(L);
}

static const luaL_Reg base_funcs[] = {
  {"issecure", sim_secure},
  {"issecretvalue", sim_secret},
  {"issecrettable", sim_secrettable},
  {"canaccessvalue", sim_access},
  {"scrubsecretvalues", sim_scrub},
  {"secretwrap", sim_wrap},
  {"SIM_SETSECURE", sim_setsecure},
  {"hasanysecretvalues", sim_hassecrets},
  {"SIM_CONSUME", sim_consume},
