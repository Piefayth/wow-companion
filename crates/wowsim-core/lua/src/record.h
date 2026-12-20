/* Included by ldump.cpp. Hash the same signature, code and constants as the
 * offline dump reader. Child bodies, source positions and debug tables belong
 * to neither the creating closure nor its callers. */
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
    std::vector<unsigned char> bytes = { p->nups, p->numparams, p->is_vararg, p->maxstacksize };
    DumpState state = { NULL, append_bytes, &bytes, 0, 0 };
    DumpCode(p, &state);
    DumpConstants(p, &state);
    wowsim_hit(getstr(p->source), p->slot, bytes.data(), bytes.size());
}
