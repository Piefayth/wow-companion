// rcbake_lib: in-process C-ABI library for baking one map tile's (ADT's) walking mesh with upstream Recast
// (crates/wc-nav/recast: recastnavigation's Recast library at commit 9f4ce644, unmodified; zlib licence,
// Copyright (c) 2009 Mikko Mononen, its notice in crates/wc-nav/recast/License.txt).
//
// Coordinates are Recast's: X = world y, Y = world z (up), Z = world x (a rotation of the world frame, so a
// triangle's winding keeps its facing).
//
// Input buffer format: "RCB2", 12 floats (cs ch height climb radius maxErr maxEdge swim drop slope adtMinX adtMinZ),
// 6 ints (tileCells border nvp mergeArea tilesPerSide spacingCells),
// int nTris, float[nTris*9], u8 area[nTris] (0 none, 1 water swum, 2 ground),
// int nLiq,  float[nLiq*9],  u8 kind[nLiq], float floor[nLiq] (liquid surfaces, for "sunk").
//
// Output buffer format: per Recast tile (tilesPerSide^2, ix fastest): int ix, iz, nbands; then per height band:
// float bmin[3]; int nverts, npolys, nvp;
// u16 verts[3n]; u16 polys[2*nvp*npolys]; u8 areas[npolys]; u32 regions[npolys] (band << 16 | Recast region);
// int nlinks; per link 8 ints: poly, edge, slot, slots, take (voxels), landing cell x, z, landing y (voxels);
// detail mesh (rcPolyMeshDetail): int nverts, ntris; u32 meshes[4*npolys]; float verts[3n]; u8 tris[4*ntris];
// then the tile's stacked regions: int npairs; u32 pairs[2*npairs], each two regions (as above) holding spans in one
// column of the heightfield, the relation RecastLayers.cpp's "Update overlapping regions" builds, across bands too.

#include "Recast.h"
#include "RecastAlloc.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <unordered_set>
#include <vector>

namespace {

// Upstream Recast's mergeRegionHoles (RecastContour.cpp:771) indexes diags[i].vert
// with the hole index `i`, which can read past `ndiags` into uninitialized rcAlloc memory.
// Zero-initializing via rcAllocSetCustom makes in-process calls deterministic and matches
// a fresh OS process heap without modifying vendored Recast sources.
static void* rc_zero_alloc(size_t size, rcAllocHint) {
    return calloc(1, size > 0 ? size : 1);
}
static void rc_zero_free(void* ptr) {
    free(ptr);
}
static std::once_flag g_alloc_once;

enum { A_NONE = 0, A_WATER = 1, A_GROUND = 2 };
enum { K_WATER = 1, K_DEEP = 2, K_MAGMA = 3, K_SLIME = 4 };

// Steep strips stepped over: up to 2 cells, the old walking maps' sample (1.04 yd = 2 cells of 0.52).
static const int STEP_OVER = 2;
// Takeoffs: each open edge of a ground polygon is cut into pieces of at most spacingCells / 2,
// tried along the edge's outward normal and ANGLES either side.
static const int ANGLES = 2;
static const double ANGLE = 3.14159265358979323846 / 6;  // 30 degrees between the directions tried
// A takeoff is walked out over walkable spans up to WALK_OUT cells (with the body's radius in cells) before falling.
static const int WALK_OUT = 8;

struct P {
    float cs, ch, height, climb, radius, maxErr, maxEdge, swim, drop, slope, adtMinX, adtMinZ;
    int tileCells, border, nvp, mergeArea, tilesPerSide, spacingCells;
};

struct Liq { float top, floor; unsigned char kind; };

struct Ctx : rcContext {
    Ctx() : rcContext(true) {}
    void doLog(const rcLogCategory, const char*, const int) override {}
};

struct Reader {
    const uint8_t* data;
    size_t len;
    size_t pos;
    bool rd(void* dst, size_t n) {
        if (pos + n > len) return false;
        if (n > 0) memcpy(dst, data + pos, n);
        pos += n;
        return true;
    }
};

struct Writer {
    std::vector<uint8_t> buf;
    void wr(const void* src, size_t elem_size, size_t count) {
        size_t n = elem_size * count;
        if (n == 0) return;
        size_t old = buf.size();
        buf.resize(old + n);
        memcpy(buf.data() + old, src, n);
    }
};

struct Link { int poly, edge, slot, slots, take, lx, lz, ly; };

// Recast leaves an edge along the tile's border untessellated (its maxEdgeLen applies to walls and area edges
// only): one edge the tile long, with heights at its ends alone. Each simplified contour edge lying on a border line
// gets back the raw vertices (their own heights) at every column a multiple of `stride` cells: the largest power of
// two under maxEdgeLen, so it divides the tile and the tiles on both sides of a border cut it at the same columns.
static void seams(rcContourSet& cset, int cells, int maxEdge) {
    int stride = 1;
    while (stride * 2 <= maxEdge) stride *= 2;
    for (int ci = 0; ci < cset.nconts; ++ci) {
        rcContour& c = cset.conts[ci];
        if (c.nverts < 2 || c.nrverts < 2) continue;
        std::vector<int> out;
        int ri = 0;  // raw vertices are walked once, in the contour's order
        auto rawAt = [&](const int* v) {
            for (int k = 0; k < c.nrverts; ++k) {
                const int* r = &c.rverts[((ri + k) % c.nrverts) * 4];
                if (r[0] == v[0] && r[2] == v[2]) return (ri + k) % c.nrverts;
            }
            return -1;
        };
        for (int j = 0; j < c.nverts; ++j) {
            const int* a = &c.verts[j * 4];
            const int* b = &c.verts[((j + 1) % c.nverts) * 4];
            out.insert(out.end(), a, a + 4);
            const bool alongZ = a[0] == b[0] && (a[0] == 0 || a[0] == cells);
            const bool alongX = a[2] == b[2] && (a[2] == 0 || a[2] == cells);
            if (!alongZ && !alongX) continue;
            const int ia = rawAt(a);
            if (ia < 0) continue;
            ri = ia;
            const int ib = rawAt(b);
            if (ib < 0) continue;
            for (int k = (ia + 1) % c.nrverts; k != ib; k = (k + 1) % c.nrverts) {
                const int* r = &c.rverts[k * 4];
                const int col = alongZ ? r[2] : r[0];
                const bool on = alongZ ? r[0] == a[0] : r[2] == a[2];
                if (on && col % stride == 0 && col != (alongZ ? a[2] : a[0]) && col != (alongZ ? b[2] : b[0]))
                    out.insert(out.end(), {r[0], r[1], r[2], a[3] & ~RC_BORDER_VERTEX});
            }
            ri = ib;
        }
        if ((int)out.size() == c.nverts * 4) continue;
        int* v = (int*)rcAlloc(sizeof(int) * out.size(), RC_ALLOC_PERM);
        memcpy(v, out.data(), sizeof(int) * out.size());
        rcFree(c.verts);
        c.verts = v;
        c.nverts = (int)out.size() / 4;
    }
}

// Recast's watershed can grow a region over itself (a ramp turning over its own foot). rcBuildRegions finds such
// regions, logs "overlapping regions" where its comment says to split them, and leaves them; a region over itself has
// no single height in a column, and its polygons cannot be told from what they stand over. Each is split here by
// RecastLayers' own rule: from its first span not yet placed, a piece floods the span connections (first in first out)
// to every span of the region whose column the piece does not hold yet. The first piece keeps the region's id, the
// others take new ones. -> false when the ids run out (RC_BORDER_REG is the first not a region's).
static bool split(rcCompactHeightfield& chf) {
    const int w = chf.width, h = chf.height;
    std::vector<int> col(chf.spanCount);
    std::vector<unsigned char> twice(chf.maxRegions + 1, 0);
    for (int c = 0; c < w * h; ++c) {
        const rcCompactCell& cell = chf.cells[c];
        for (int i = (int)cell.index, ni = (int)(cell.index + cell.count); i < ni; ++i) {
            col[i] = c;
            const unsigned short r = chf.spans[i].reg;
            if (r == 0 || (r & RC_BORDER_REG)) continue;
            for (int j = (int)cell.index; j < i; ++j)
                if (chf.spans[j].reg == r) twice[r] = 1;
        }
    }
    std::vector<unsigned char> placed(chf.spanCount, 0), kept(chf.maxRegions + 1, 0);
    std::vector<int> holder(w * h, -1);  // the piece holding a column
    std::vector<int> queue;
    int piece = 0;
    for (int i = 0; i < chf.spanCount; ++i) {
        const unsigned short r = chf.spans[i].reg;
        if (r == 0 || (r & RC_BORDER_REG) || !twice[r] || placed[i]) continue;
        unsigned short id = r;
        if (kept[r]) {
            if (chf.maxRegions + 1 >= RC_BORDER_REG) return false;
            id = (unsigned short)++chf.maxRegions;
        }
        kept[r] = 1;
        ++piece;
        queue.assign(1, i);
        placed[i] = 1; chf.spans[i].reg = id; holder[col[i]] = piece;
        for (size_t q = 0; q < queue.size(); ++q) {
            const int u = queue[q];
            const rcCompactSpan& s = chf.spans[u];
            const int x = col[u] % w, z = col[u] / w;
            for (int dir = 0; dir < 4; ++dir) {
                if (rcGetCon(s, dir) == RC_NOT_CONNECTED) continue;
                const int nc = (x + rcGetDirOffsetX(dir)) + (z + rcGetDirOffsetY(dir)) * w;
                const int v = (int)chf.cells[nc].index + rcGetCon(s, dir);
                if (placed[v] || chf.spans[v].reg != r || holder[nc] == piece) continue;
                placed[v] = 1; chf.spans[v].reg = id; holder[nc] = piece;
                queue.push_back(v);
            }
        }
    }
    return true;
}

}  // namespace

extern "C" {

int rcbake_run(
    const uint8_t* in_data,
    size_t in_len,
    uint8_t** out_data,
    size_t* out_len,
    char* err_buf,
    size_t err_cap
) {
    *out_data = nullptr;
    *out_len = 0;
    if (err_buf && err_cap > 0) err_buf[0] = '\0';
    std::call_once(g_alloc_once, []() { rcAllocSetCustom(rc_zero_alloc, rc_zero_free); });

    Reader f{in_data, in_len, 0};
    char magic[4];
    P p;
    float fl[12];
    int in[6];
    if (!f.rd(magic, 4) || memcmp(magic, "RCB2", 4) || !f.rd(fl, sizeof fl) || !f.rd(in, sizeof in)) return 4;
    p.cs = fl[0]; p.ch = fl[1]; p.height = fl[2]; p.climb = fl[3]; p.radius = fl[4]; p.maxErr = fl[5];
    p.maxEdge = fl[6]; p.swim = fl[7]; p.drop = fl[8]; p.slope = fl[9]; p.adtMinX = fl[10]; p.adtMinZ = fl[11];
    p.tileCells = in[0]; p.border = in[1]; p.nvp = in[2]; p.mergeArea = in[3]; p.tilesPerSide = in[4]; p.spacingCells = in[5];
    int nt = 0, nl = 0;
    if (!f.rd(&nt, 4)) return 4;
    std::vector<float> tv((size_t)nt * 9);
    std::vector<unsigned char> ta(nt);
    if (!f.rd(tv.data(), tv.size() * 4) || !f.rd(ta.data(), nt) || !f.rd(&nl, 4)) return 4;
    std::vector<float> lv((size_t)nl * 9), lf(nl);
    std::vector<unsigned char> lk(nl);
    if (!f.rd(lv.data(), lv.size() * 4) || !f.rd(lk.data(), nl) || !f.rd(lf.data(), (size_t)nl * 4)) return 4;

    Writer o;
    Ctx ctx;
    const int heightV = (int)ceilf(p.height / p.ch);
    const int climbV = (int)floorf(p.climb / p.ch);
    const int radiusV = (int)lroundf(p.radius / p.cs - 0.5f);
    const int dropV = (int)floorf(p.drop / p.ch);
    const float tileW = p.tileCells * p.cs;
    const int W = p.tileCells + 2 * p.border;

    std::vector<float> tb((size_t)nt * 4);
    for (int t = 0; t < nt; ++t) {
        const float* v = &tv[(size_t)t * 9];
        tb[t * 4 + 0] = std::min({v[0], v[3], v[6]}); tb[t * 4 + 1] = std::min({v[2], v[5], v[8]});
        tb[t * 4 + 2] = std::max({v[0], v[3], v[6]}); tb[t * 4 + 3] = std::max({v[2], v[5], v[8]});
    }

    for (int iz = 0; iz < p.tilesPerSide; ++iz)
        for (int ix = 0; ix < p.tilesPerSide; ++ix) {
            float bmin[3], bmax[3];
            bmin[0] = p.adtMinX + ix * tileW - p.border * p.cs;
            bmin[2] = p.adtMinZ + iz * tileW - p.border * p.cs;
            bmax[0] = bmin[0] + W * p.cs;
            bmax[2] = bmin[2] + W * p.cs;
            std::vector<int> pick;
            std::vector<std::pair<float, float>> walk;
            for (int t = 0; t < nt; ++t) {
                if (tb[t * 4 + 2] < bmin[0] || tb[t * 4 + 0] > bmax[0] || tb[t * 4 + 3] < bmin[2] || tb[t * 4 + 1] > bmax[2]) continue;
                pick.push_back(t);
                if (ta[t] == A_NONE) continue;
                const float* v = &tv[(size_t)t * 9];
                walk.push_back({std::min({v[1], v[4], v[7]}), std::max({v[1], v[4], v[7]})});
            }
            std::sort(walk.begin(), walk.end());
            std::vector<std::pair<float, float>> bands;
            for (const auto& w : walk) {
                if (!bands.empty() && w.first <= bands.back().second + p.drop + p.height) bands.back().second = std::max(bands.back().second, w.second);
                else bands.push_back(w);
            }
            o.wr(&ix, 4, 1); o.wr(&iz, 4, 1);
            if (bands.empty()) {
                float b3[3] = {bmin[0] + p.border * p.cs, 0, bmin[2] + p.border * p.cs};
                int hdr[3] = {0, 0, p.nvp}, one = 1, none = 0;
                o.wr(&one, 4, 1); o.wr(b3, 4, 3); o.wr(hdr, 4, 3);
                o.wr(&none, 4, 1); o.wr(&none, 4, 1); o.wr(&none, 4, 1); o.wr(&none, 4, 1);
                continue;
            }
            const int nbands = (int)bands.size();
            o.wr(&nbands, 4, 1);
            // (column, region) for every span of a region, every band: the tile's columns are the bands' columns
            std::vector<std::pair<int, uint32_t>> held;
            for (int bi = 0; bi < nbands; ++bi) {
                const auto& band = bands[bi];
                bmin[1] = band.first - 2 * p.ch;
                bmax[1] = band.second + p.height + 2 * p.ch;
                if (bmax[1] - bmin[1] > (RC_SPAN_MAX_HEIGHT - 1) * p.ch) {
                    if (err_buf && err_cap > 0)
                        snprintf(err_buf, err_cap, "rcbake: its walkable ground is %.0f yd tall, more than a span holds", bmax[1] - bmin[1]);
                    return 8;
                }

                rcHeightfield* hf = rcAllocHeightfield();
                if (!rcCreateHeightfield(&ctx, *hf, W, W, bmin, bmax, p.cs, p.ch)) { rcFreeHeightField(hf); return 6; }
                std::vector<float> sv(pick.size() * 9);
                std::vector<unsigned char> sa(pick.size());
                for (size_t k = 0; k < pick.size(); ++k) {
                    memcpy(&sv[k * 9], &tv[(size_t)pick[k] * 9], 36);
                    sa[k] = ta[pick[k]];
                }
                if (!rcRasterizeTriangles(&ctx, sv.data(), sa.data(), (int)pick.size(), *hf, 1)) { rcFreeHeightField(hf); return 6; }

                // liquids over each column: (surface, floor, kind)
                std::vector<std::vector<Liq>> cols((size_t)W * W);
                for (int l = 0; l < nl; ++l) {
                    const float* v = &lv[(size_t)l * 9];
                    float x0 = std::min({v[0], v[3], v[6]}), x1 = std::max({v[0], v[3], v[6]});
                    float z0 = std::min({v[2], v[5], v[8]}), z1 = std::max({v[2], v[5], v[8]});
                    int cx0 = std::max(0, (int)floorf((x0 - bmin[0]) / p.cs)), cx1 = std::min(W - 1, (int)floorf((x1 - bmin[0]) / p.cs));
                    int cz0 = std::max(0, (int)floorf((z0 - bmin[2]) / p.cs)), cz1 = std::min(W - 1, (int)floorf((z1 - bmin[2]) / p.cs));
                    if (cx0 > cx1 || cz0 > cz1) continue;
                    const float ax = v[0], az = v[2], bx = v[3], bz = v[5], cx = v[6], cz = v[8];
                    const float den = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz);
                    if (den == 0) continue;
                    for (int zz = cz0; zz <= cz1; ++zz)
                        for (int xx = cx0; xx <= cx1; ++xx) {
                            const float px = bmin[0] + (xx + 0.5f) * p.cs, pz = bmin[2] + (zz + 0.5f) * p.cs;
                            const float a = ((bz - cz) * (px - cx) + (cx - bx) * (pz - cz)) / den;
                            const float b = ((cz - az) * (px - cx) + (ax - cx) * (pz - cz)) / den;
                            const float c = 1 - a - b;
                            if (a < 0 || b < 0 || c < 0) continue;
                            cols[xx + zz * W].push_back({a * v[1] + b * v[4] + c * v[7], lf[l], lk[l]});
                        }
                }
                // sunk: a span deeper in the lowest liquid over it than is waded (water), or under magma or slime at all
                std::unordered_set<const rcSpan*> sunk;
                for (int c = 0; c < W * W; ++c) {
                    if (cols[c].empty()) continue;
                    for (rcSpan* s = hf->spans[c]; s; s = s->next) {
                        const float top = bmin[1] + s->smax * p.ch;
                        const Liq* best = nullptr;
                        for (const Liq& q : cols[c])
                            if (q.top > top && top >= q.floor && (!best || q.top < best->top)) best = &q;
                        if (!best) continue;
                        const float deep = best->kind >= K_MAGMA ? 0.0f : p.swim + (s->area == A_WATER ? p.ch : 0.0f);
                        if (best->top - top > deep) { s->area = RC_NULL_AREA; sunk.insert(s); }
                    }
                }
                // step-over
                {
                    auto topNear = [&](int x, int z, int y) -> int {
                        if (x < 0 || z < 0 || x >= W || z >= W) return -1000000;
                        int best = -1000000;
                        for (const rcSpan* t = hf->spans[x + z * W]; t; t = t->next)
                            if (t->area != RC_NULL_AREA && std::abs((int)t->smax - y) < std::abs(best - y)) best = (int)t->smax;
                        return best;
                    };
                    std::vector<rcSpan*> mark;
                    for (int z = 0; z < W; ++z)
                        for (int x = 0; x < W; ++x)
                            for (rcSpan* sp = hf->spans[x + z * W]; sp; sp = sp->next) {
                                if (sp->area != RC_NULL_AREA || sunk.count(sp)) continue;
                                const int y = (int)sp->smax;
                                bool step = false;
                                for (int ax = 0; ax < 2 && !step; ++ax) {
                                    const int dx = ax == 0 ? 1 : 0, dz = ax == 0 ? 0 : 1;
                                    for (int a = 1; a <= STEP_OVER && !step; ++a)
                                        for (int b = 1; b + a <= STEP_OVER + 1 && !step; ++b) {
                                            const int ya = topNear(x - dx * a, z - dz * a, y), yb = topNear(x + dx * b, z + dz * b, y);
                                            if (ya < -100000 || yb < -100000) continue;
                                            if (std::abs(ya - yb) <= climbV && y <= std::max(ya, yb) + 1 && y >= std::min(ya, yb) - climbV) step = true;
                                        }
                                }
                                if (step) mark.push_back(sp);
                            }
                    for (rcSpan* sp : mark) sp->area = A_GROUND;
                }
                rcFilterWalkableLowHeightSpans(&ctx, heightV, *hf);

                rcCompactHeightfield* chf = rcAllocCompactHeightfield();
                if (!rcBuildCompactHeightfield(&ctx, heightV, climbV, *hf, *chf)) { rcFreeCompactHeightfield(chf); rcFreeHeightField(hf); return 6; }
                if (radiusV > 0 && !rcErodeWalkableArea(&ctx, radiusV, *chf)) { rcFreeCompactHeightfield(chf); rcFreeHeightField(hf); return 6; }
                if (!rcBuildDistanceField(&ctx, *chf)) { rcFreeCompactHeightfield(chf); rcFreeHeightField(hf); return 6; }
                if (!rcBuildRegions(&ctx, *chf, p.border, 0, p.mergeArea)) { rcFreeCompactHeightfield(chf); rcFreeHeightField(hf); return 6; }
                if (!split(*chf)) {
                    if (err_buf && err_cap > 0) snprintf(err_buf, err_cap, "rcbake: more regions than a region id holds");
                    rcFreeCompactHeightfield(chf); rcFreeHeightField(hf);
                    return 11;
                }
                for (int c = 0; c < W * W; ++c) {
                    const rcCompactCell& cell = chf->cells[c];
                    const size_t from = held.size();
                    for (int i = (int)cell.index, ni = (int)(cell.index + cell.count); i < ni; ++i) {
                        const unsigned short r = chf->spans[i].reg;
                        if (r == 0 || (r & RC_BORDER_REG)) continue;
                        const uint32_t tag = ((uint32_t)bi << 16) | r;
                        for (size_t k = from; k < held.size(); ++k)
                            if (held[k].second == tag) {
                                if (err_buf && err_cap > 0)
                                    snprintf(err_buf, err_cap, "rcbake: region %u of band %d holds two spans of column %d after the split", r, bi, c);
                                rcFreeCompactHeightfield(chf); rcFreeHeightField(hf);
                                return 12;
                            }
                        held.push_back({c, tag});
                    }
                }
                rcContourSet* cset = rcAllocContourSet();
                if (!rcBuildContours(&ctx, *chf, p.maxErr, (int)(p.maxEdge / p.cs), *cset, RC_CONTOUR_TESS_WALL_EDGES | RC_CONTOUR_TESS_AREA_EDGES)) {
                    rcFreeContourSet(cset); rcFreeCompactHeightfield(chf); rcFreeHeightField(hf); return 6;
                }
                seams(*cset, p.tileCells, (int)(p.maxEdge / p.cs));
                rcPolyMesh* pm = rcAllocPolyMesh();
                if (!rcBuildPolyMesh(&ctx, *cset, p.nvp, *pm)) {
                    rcFreePolyMesh(pm); rcFreeContourSet(cset); rcFreeCompactHeightfield(chf); rcFreeHeightField(hf); return 7;
                }

                // drops
                std::vector<Link> links;
                const int nvp = pm->nvp;
                for (int pi = 0; pi < pm->npolys; ++pi) {
                    if (pm->areas[pi] != A_GROUND) continue;
                    const unsigned short* poly = &pm->polys[pi * 2 * nvp];
                    int n = 0;
                    double cxs = 0, czs = 0;
                    while (n < nvp && poly[n] != RC_MESH_NULL_IDX) {
                        cxs += pm->verts[poly[n] * 3]; czs += pm->verts[poly[n] * 3 + 2]; ++n;
                    }
                    cxs /= n; czs /= n;
                    const size_t first = links.size();
                    for (int j = 0; j < n; ++j) {
                        if (poly[nvp + j] != RC_MESH_NULL_IDX) continue;
                        const unsigned short* va = &pm->verts[poly[j] * 3];
                        const unsigned short* vb = &pm->verts[poly[(j + 1) % n] * 3];
                        const double ex = (double)vb[0] - va[0], ez = (double)vb[2] - va[2];
                        const double len = sqrt(ex * ex + ez * ez);
                        if (len <= 0) continue;
                        double n0x = ez / len, n0z = -ex / len;
                        if (n0x * ((va[0] + vb[0]) * 0.5 - cxs) + n0z * ((va[2] + vb[2]) * 0.5 - czs) < 0) { n0x = -n0x; n0z = -n0z; }
                        const int slots = std::max(1, (int)ceil(len * 2 / p.spacingCells));
                        for (int k = 0; k < slots; ++k)
                            for (int ang = -ANGLES; ang <= ANGLES; ++ang) {
                                const double nx = n0x * cos(ang * ANGLE) - n0z * sin(ang * ANGLE);
                                const double nz = n0x * sin(ang * ANGLE) + n0z * cos(ang * ANGLE);
                                const double t = (k + 0.5) / slots;
                                const double sx = va[0] + t * ex + p.border, sz = va[2] + t * ez + p.border;
                                int cur = (int)lround(va[1] + t * ((double)vb[1] - va[1]));
                                int take = cur, walked = 0;
                                bool falling = false, landed = false;
                                int lx = 0, lz = 0, ly = 0;
                                const double back = ceil(p.maxErr);
                                double px = sx - nx * back, pz = sz - nz * back;
                                int cx = (int)floor(px), cz = (int)floor(pz);
                                const int stx = nx > 0 ? 1 : -1, stz = nz > 0 ? 1 : -1;
                                double tmx = nx != 0 ? ((stx > 0 ? cx + 1 - px : px - cx) / fabs(nx)) : 1e300;
                                double tmz = nz != 0 ? ((stz > 0 ? cz + 1 - pz : pz - cz) / fabs(nz)) : 1e300;
                                const double tdx = nx != 0 ? 1 / fabs(nx) : 1e300, tdz = nz != 0 ? 1 / fabs(nz) : 1e300;
                                while (cx >= 0 && cz >= 0 && cx < W && cz < W) {
                                    const rcSpan* fl = nullptr;
                                    const int lim = cur + (falling ? 1 : climbV);
                                    for (const rcSpan* s = hf->spans[cx + cz * W]; s; s = s->next) if ((int)s->smax <= lim) fl = s; else break;
                                    if (!fl) break;
                                    const rcSpan* up = fl->next;
                                    if (up && (int)up->smin < std::max(cur, (int)fl->smax) + heightV) break;
                                    const int fz = (int)fl->smax;
                                    if (sunk.count(fl)) break;
                                    bool stop = false;
                                    if (!falling && fz >= cur - climbV) {
                                        if (fl->area == RC_NULL_AREA) {
                                            if (fz > cur + 1) break;
                                            falling = true; take = cur; cur = fz;
                                        } else {
                                            cur = fz;
                                            if (++walked > radiusV + WALK_OUT) break;
                                        }
                                    } else {
                                        if (!falling) { falling = true; take = cur; }
                                        if (take - fz > dropV || fz > cur + 1) break;
                                        if (fl->area != RC_NULL_AREA) {
                                            if (take - fz >= 1) { landed = true; lx = cx; lz = cz; ly = fz; }
                                            stop = true;
                                        } else cur = fz;
                                    }
                                    if (stop) break;
                                    if (tmx < tmz) { tmx += tdx; cx += stx; } else { tmz += tdz; cz += stz; }
                                }
                                if (!landed) continue;
                                Link L{pi, j, k, slots, take, lx, lz, ly};
                                bool fresh = true;
                                for (size_t q = links.size(); q-- > first;) {
                                    const Link& K = links[q];
                                    if (K.edge == L.edge && K.slot == L.slot && K.lx == L.lx && K.lz == L.lz && K.ly == L.ly) { fresh = false; break; }
                                }
                                if (fresh) links.push_back(L);
                            }
                    }
                }
                rcPolyMeshDetail* dm = rcAllocPolyMeshDetail();
                if (!rcBuildPolyMeshDetail(&ctx, *pm, *chf, p.cs, p.ch, *dm)) {
                    rcFreePolyMeshDetail(dm); rcFreePolyMesh(pm); rcFreeContourSet(cset); rcFreeCompactHeightfield(chf); rcFreeHeightField(hf); return 9;
                }
                o.wr(pm->bmin, 4, 3);
                int hdr[3] = {pm->nverts, pm->npolys, pm->nvp};
                o.wr(hdr, 4, 3);
                o.wr(pm->verts, 2, (size_t)pm->nverts * 3);
                o.wr(pm->polys, 2, (size_t)pm->npolys * 2 * nvp);
                o.wr(pm->areas, 1, pm->npolys);
                for (int pi = 0; pi < pm->npolys; ++pi) {
                    const uint32_t tag = ((uint32_t)bi << 16) | pm->regs[pi];
                    o.wr(&tag, 4, 1);
                }
                int nlk = (int)links.size();
                o.wr(&nlk, 4, 1);
                for (const Link& L : links) {
                    int row[8] = {L.poly, L.edge, L.slot, L.slots, L.take, L.lx, L.lz, L.ly};
                    o.wr(row, 4, 8);
                }
                int dhdr[2] = {dm->nverts, dm->ntris};
                o.wr(dhdr, 4, 2);
                o.wr(dm->meshes, 4, (size_t)dm->nmeshes * 4);
                o.wr(dm->verts, 4, (size_t)dm->nverts * 3);
                o.wr(dm->tris, 1, (size_t)dm->ntris * 4);
                rcFreePolyMeshDetail(dm);
                rcFreePolyMesh(pm);
                rcFreeContourSet(cset);
                rcFreeCompactHeightfield(chf);
                rcFreeHeightField(hf);
            }
            std::sort(held.begin(), held.end());
            std::vector<std::pair<uint32_t, uint32_t>> pairs;
            for (size_t a = 0; a < held.size();) {
                size_t b = a;
                while (b < held.size() && held[b].first == held[a].first) ++b;
                for (size_t i = a; i < b; ++i)
                    for (size_t j = i + 1; j < b; ++j) pairs.push_back({held[i].second, held[j].second});
                a = b;
            }
            std::sort(pairs.begin(), pairs.end());
            pairs.erase(std::unique(pairs.begin(), pairs.end()), pairs.end());
            const int npairs = (int)pairs.size();
            o.wr(&npairs, 4, 1);
            for (const auto& q : pairs) {
                o.wr(&q.first, 4, 1);
                o.wr(&q.second, 4, 1);
            }
        }

    uint8_t* raw = (uint8_t*)malloc(o.buf.size() > 0 ? o.buf.size() : 1);
    if (!raw) return 10;
    if (!o.buf.empty()) memcpy(raw, o.buf.data(), o.buf.size());
    *out_data = raw;
    *out_len = o.buf.size();
    return 0;
}

void rcbake_free(uint8_t* ptr) {
    free(ptr);
}

}  // extern "C"
