/* Use Lua's own dump format. The source is a separate key and each child
 * prototype records its own bytecode and debug information. */
#include <vector>

extern "C" void wowsim_hit(const char *, unsigned int, const unsigned char *, size_t);

extern "C" void wowsim_record(lua_State *L) {
    G(L)->recording = 1;
}

void wowsim_index(Proto *p, unsigned int &slot) {
    p->slot = slot++;
    for (int i = 0; i < p->sizep; ++i) wowsim_index(p->p[i], slot);
}

static int append_bytes(lua_State *, const void *src, size_t size, void *out) {
    auto &v = *static_cast<std::vector<unsigned char> *>(out);
    auto bytes = static_cast<const unsigned char *>(src);
    if (size) v.insert(v.end(), bytes, bytes + size);
    return 0;
}

void wowsim_enter(Proto *p) {
    p->seen = 1;
    std::vector<unsigned char> bytes;
    DumpState state = { NULL, append_bytes, &bytes, 0, 0 };
    DumpInt(p->linedefined, &state);
    DumpInt(p->lastlinedefined, &state);
    DumpChar(p->nups, &state);
    DumpChar(p->numparams, &state);
    DumpChar(p->is_vararg, &state);
    DumpChar(p->maxstacksize, &state);
    DumpCode(p, &state);
    DumpConstants(p, &state);
    DumpDebug(p, &state);
    wowsim_hit(getstr(p->source), p->slot, bytes.data(), bytes.size());
}
