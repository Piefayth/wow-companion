/* Clang's trace-pc callback has no context parameter. Scope the destination
 * to the C invocation, including nested calls and luaD_rawrunprotected exits. */
#ifdef _MSC_VER
static __declspec(thread) lua_Number *blocks;
#else
static _Thread_local lua_Number *blocks;
#endif

#ifdef __cplusplus
extern "C"
#endif
void __sanitizer_cov_trace_pc(void) {
    if (blocks) ++*blocks;
}

static int count_native(lua_State *L) {
    lua_Number *outer = blocks;
    blocks = G(L)->counts.active && L->allowhook ? wowsim_count_call(L) : NULL;
    int result = (*curr_func(L)->c.f)(L);
    blocks = outer;
    return result;
}
