// rcbake: one map tile's (ADT's) walking mesh, baked with upstream Recast (tools/nav/recast: recastnavigation's
// Recast library at commit 9f4ce644, unmodified; zlib licence, Copyright (c) 2009 Mikko Mononen, its notice in
// tools/nav/recast/License.txt). Built and fed by tools/nav/bake.py, which says the settings and why.
//
//   rcbake <in.bin> <out.bin>
//
// Coordinates are Recast's: X = world y, Y = world z (up), Z = world x (a rotation of the world frame, so a
// triangle's winding keeps its facing).
//
// in.bin:  "RCB2", 11 floats (cs ch height climb radius maxErr maxEdge swim drop slope adtMinX adtMinZ: adtMin* last),
//          6 ints (tileCells border nvp mergeArea tilesPerSide spacingCells),
//          int nTris, float[nTris*9], u8 area[nTris]        (0 none, 1 water swum, 2 ground)
//          int nLiq,  float[nLiq*9],  u8 kind[nLiq], float floor[nLiq]   (liquid surfaces, for "sunk")
// out.bin: per Recast tile (tilesPerSide^2, ix fastest) and band of its heights (below): int ix, iz; float bmin[3]; int nverts, npolys, nvp;
//          u16 verts[3n]; u16 polys[2*nvp*npolys]; u8 areas[npolys];
//          int nlinks; per link 8 ints: poly, edge, slot, slots, take (voxels), landing cell x, z
//          (the heightfield's, border included), landing y (voxels)
//
// Three things of ours around Recast's calls:
//  - sunk: a span deeper in the lowest liquid over it than SWIM (water), or under magma or slime at all, is no
//    ground (the game's liquid rules, surfaces as the client gives them).
//  - step-over: a steep span between walkable spans of one column line within a climb of each other, at most
//    STEP_OVER cells apart, that rises no more than a voxel over the higher, is walkable (a body steps across
//    what does not rise over its feet).
//  - drops: one-way links off the open edges of ground polygons, down steep ground or through the air, along every
//    straight line past the edge (swept exactly, below).
#include "Recast.h"
#include "RecastAlloc.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <unordered_set>
#include <vector>

enum { A_NONE = 0, A_WATER = 1, A_GROUND = 2 };
enum { K_WATER = 1, K_DEEP = 2, K_MAGMA = 3, K_SLIME = 4 };

// Steep strips stepped over: up to 2 cells, the old walking maps' sample (1.04 yd = 2 cells of 0.52) that a step
// was checked across. Proposed, for the player's approval.
static const int STEP_OVER = 2;
// Takeoffs: each open edge of a ground polygon is cut into pieces of at most spacingCells / 2 (half the spacing
// below), a takeoff at each piece's middle, falling along every direction past the edge (a fall slides down steep
// ground, which seldom falls along the normal). Proposed, for the player's approval.
// A takeoff is walked out over walkable spans up to WALK_OUT cells (with the body's radius in cells) before its fall
// begins: a polygon's open edge can lie inside the ledge (contour simplification, specks it dropped), and the walk
// crosses that. Proposed, for the player's approval.
static const int WALK_OUT = 8;
// A link is kept only when new for its polygon: its takeoff spacingCells from every kept one's, or its landing
// more than LAND_APART yards (flat plus height) from theirs. Proposed, for the player's approval.
static const float LAND_APART = 2.0f;

struct P {
    float cs, ch, height, climb, radius, maxErr, maxEdge, swim, drop, slope, adtMinX, adtMinZ;
    int tileCells, border, nvp, mergeArea, tilesPerSide, spacingCells;
};

struct Liq { float top, floor; unsigned char kind; };

struct Ctx : rcContext {
    Ctx() : rcContext(true) {}
    void doLog(const rcLogCategory c, const char* m, const int) override { if (c != RC_LOG_PROGRESS) fprintf(stderr, "recast: %s\n", m); }
};

static bool rd(FILE* f, void* p, size_t n) { return fread(p, 1, n, f) == n; }

struct Link { int poly, edge, slot, slots, take, lx, lz, ly; float tx, tz; };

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

int main(int argc, char** argv) {
    if (argc < 3) { fprintf(stderr, "rcbake <in> <out>\n"); return 2; }
    FILE* f = fopen(argv[1], "rb");
    if (!f) return 3;
    char magic[4];
    P p;
    float fl[12];
    int in[6];
    if (!rd(f, magic, 4) || memcmp(magic, "RCB2", 4) || !rd(f, fl, sizeof fl) || !rd(f, in, sizeof in)) return 4;
    p.cs = fl[0]; p.ch = fl[1]; p.height = fl[2]; p.climb = fl[3]; p.radius = fl[4]; p.maxErr = fl[5];
    p.maxEdge = fl[6]; p.swim = fl[7]; p.drop = fl[8]; p.slope = fl[9]; p.adtMinX = fl[10]; p.adtMinZ = fl[11];
    p.tileCells = in[0]; p.border = in[1]; p.nvp = in[2]; p.mergeArea = in[3]; p.tilesPerSide = in[4]; p.spacingCells = in[5];
    int nt = 0, nl = 0;
    if (!rd(f, &nt, 4)) return 4;
    std::vector<float> tv((size_t)nt * 9);
    std::vector<unsigned char> ta(nt);
    if (!rd(f, tv.data(), tv.size() * 4) || !rd(f, ta.data(), nt) || !rd(f, &nl, 4)) return 4;
    std::vector<float> lv((size_t)nl * 9), lf(nl);
    std::vector<unsigned char> lk(nl);
    if (!rd(f, lv.data(), lv.size() * 4) || !rd(f, lk.data(), nl) || !rd(f, lf.data(), (size_t)nl * 4)) return 4;
    fclose(f);

    FILE* o = fopen(argv[2], "wb");
    if (!o) return 5;
    Ctx ctx;
    // Recast keeps whole voxels: room rounds up, a climb down
    const int heightV = (int)ceilf(p.height / p.ch);
    const int climbV = (int)floorf(p.climb / p.ch);
    // the rasterizer already counts a cell any solid touches as solid (0 to 1 cell, half on average, round every
    // wall): erosion takes the body's radius less that half cell, in whole cells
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
            // The heightfields' heights. A span holds only RC_SPAN_MAX_HEIGHT voxels and an ADT's models reach
            // 2,400 yd: a heightfield goes from the lowest walkable triangle to a body over the highest (what lies
            // outside that decides nothing: no one stands under the lowest, and what is a body over the highest is
            // no ceiling), one for each band of walkable triangles more than a fall and a body apart (no fall, step
            // or ceiling joins two such bands), each a record of its own.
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
            if (bands.empty()) {
                fwrite(&ix, 4, 1, o); fwrite(&iz, 4, 1, o);
                float b3[3] = {bmin[0] + p.border * p.cs, 0, bmin[2] + p.border * p.cs};
                int hdr[3] = {0, 0, p.nvp}, none = 0;
                fwrite(b3, 4, 3, o); fwrite(hdr, 4, 3, o); fwrite(&none, 4, 1, o);
                continue;
            }
            for (const auto& band : bands) {
            fwrite(&ix, 4, 1, o); fwrite(&iz, 4, 1, o);
            bmin[1] = band.first - 2 * p.ch;
            bmax[1] = band.second + p.height + 2 * p.ch;
            if (bmax[1] - bmin[1] > (RC_SPAN_MAX_HEIGHT - 1) * p.ch) {
                fprintf(stderr, "rcbake: its walkable ground is %.0f yd tall, more than a span holds\n", bmax[1] - bmin[1]);
                return 8;
            }

            rcHeightfield* hf = rcAllocHeightfield();
            if (!rcCreateHeightfield(&ctx, *hf, W, W, bmin, bmax, p.cs, p.ch)) return 6;
            std::vector<float> sv(pick.size() * 9);
            std::vector<unsigned char> sa(pick.size());
            for (size_t k = 0; k < pick.size(); ++k) {
                memcpy(&sv[k * 9], &tv[(size_t)pick[k] * 9], 36);
                sa[k] = ta[pick[k]];
            }
            if (!rcRasterizeTriangles(&ctx, sv.data(), sa.data(), (int)pick.size(), *hf, 1)) return 6;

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
                    // a swum surface lies SWIM under its water's: it is not itself sunk in that water
                    const float deep = best->kind >= K_MAGMA ? 0.0f : p.swim + (s->area == A_WATER ? p.ch : 0.0f);
                    if (best->top - top > deep) { s->area = RC_NULL_AREA; sunk.insert(s); }
                }
            }
            // step-over
            {
                auto topNear = [&](int x, int z, int y) -> int {  // the walkable span whose top is nearest y, or none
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
            if (!rcBuildCompactHeightfield(&ctx, heightV, climbV, *hf, *chf)) return 6;
            if (radiusV > 0 && !rcErodeWalkableArea(&ctx, radiusV, *chf)) return 6;
            if (!rcBuildDistanceField(&ctx, *chf)) return 6;
            // minRegionArea 0: merging never erases ground
            if (!rcBuildRegions(&ctx, *chf, p.border, 0, p.mergeArea)) return 6;
            rcContourSet* cset = rcAllocContourSet();
            if (!rcBuildContours(&ctx, *chf, p.maxErr, (int)(p.maxEdge / p.cs), *cset, RC_CONTOUR_TESS_WALL_EDGES | RC_CONTOUR_TESS_AREA_EDGES)) return 6;
            seams(*cset, p.tileCells, (int)(p.maxEdge / p.cs));
            rcPolyMesh* pm = rcAllocPolyMesh();
            if (!rcBuildPolyMesh(&ctx, *cset, p.nvp, *pm)) return 7;

            // drops
            // the heightfield's columns laid flat (a fall reads them millions of times an ADT)
            struct Sp { int smin, smax; bool walk, sunk; };
            std::vector<int> colAt((size_t)W * W + 1, 0);
            std::vector<Sp> sps;
            for (int c = 0; c < W * W; ++c) {
                colAt[c] = (int)sps.size();
                for (const rcSpan* s = hf->spans[c]; s; s = s->next)
                    sps.push_back({(int)s->smin, (int)s->smax, s->area != RC_NULL_AREA, sunk.count(s) > 0});
            }
            colAt[(size_t)W * W] = (int)sps.size();
            struct V2 { double x, z; };
            auto cross = [](const V2& a, const V2& b) { return a.x * b.z - a.z * b.x; };
            struct Ray { int cur, take, walked; bool falling; };
            struct Beam { int cx, cz; V2 lo, hi; Ray r; };
            struct Land { double a; int lx, lz, ly, take; };
            std::vector<Beam> beams;
            std::vector<Land> lands;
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
                    const V2 N{n0x, n0z};
                    // the half-plane past the edge, from -T through N to T (cross(-T, N) > 0)
                    V2 T{-n0z, n0x};
                    if (cross(V2{-T.x, -T.z}, N) < 0) T = V2{n0z, -n0x};
                    // pieces of at most half the spacing; Walk.lua finds the same takeoff from slot and slots
                    const int slots = std::max(1, (int)ceil(len * 2 / p.spacingCells));
                    for (int k = 0; k < slots; ++k) {
                        const double t = (k + 0.5) / slots;
                        // the takeoff in the heightfield's cells (border included)
                        const double sx = va[0] + t * ex + p.border, sz = va[2] + t * ez + p.border;
                        const int cur = (int)lround(va[1] + t * ((double)vb[1] - va[1]));
                        // Every ray from ceil(maxErr) cells behind the edge (contour simplification moves an edge up to
                        // maxErr: there the ray is on the polygon's own ground) out into the half-plane past it, until it
                        // leaves the heightfield, whose border holds the longest fall a tile's edge starts (bake.py). The
                        // rays are swept exactly: a beam is the directions that crossed the same cells; at each cell it
                        // splits at the directions of the cell's corners, each piece going on into the cell its rays
                        // leave by.
                        const double Sx = sx - n0x * ceil(p.maxErr), Sz = sz - n0z * ceil(p.maxErr);
                        const int c0x = (int)floor(Sx), c0z = (int)floor(Sz);
                        beams.clear();
                        lands.clear();
                        beams.push_back({c0x, c0z, V2{-T.x, -T.z}, N, {cur, cur, 0, false}});
                        beams.push_back({c0x, c0z, N, T, {cur, cur, 0, false}});
                        while (!beams.empty()) {
                            Beam B = beams.back();
                            beams.pop_back();
                            const int cx = B.cx, cz = B.cz;
                            if (cx < 0 || cz < 0 || cx >= W || cz >= W) continue;
                            Ray& r = B.r;
                            // the highest span the ray can stand on here
                            const Sp* fl = nullptr;
                            const Sp* end = sps.data() + colAt[cx + cz * W + 1];
                            const int lim = r.cur + (r.falling ? 1 : climbV);
                            for (const Sp* s = sps.data() + colAt[cx + cz * W]; s < end; ++s) if (s->smax <= lim) fl = s; else break;
                            if (!fl || fl->sunk) continue;
                            if (fl + 1 < end && fl[1].smin < std::max(r.cur, fl->smax) + heightV) continue;  // a wall or no room
                            const int fz = fl->smax;
                            if (!r.falling && fz >= r.cur - climbV) {
                                if (!fl->walk) {
                                    if (fz > r.cur + 1) continue;
                                    r.falling = true; r.take = r.cur; r.cur = fz;
                                } else {
                                    r.cur = fz;
                                    if (++r.walked > radiusV + WALK_OUT) continue;  // not a ledge here
                                }
                            } else {
                                if (!r.falling) { r.falling = true; r.take = r.cur; }
                                if (r.take - fz > dropV || fz > r.cur + 1) continue;
                                if (fl->walk) {
                                    if (r.take - fz >= 1) {
                                        const V2 m{B.lo.x + B.hi.x, B.lo.z + B.hi.z};
                                        lands.push_back({atan2(cross(N, m), N.x * m.x + N.z * m.z), cx, cz, fz, r.take});
                                    }
                                    continue;
                                }
                                r.cur = fz;
                            }
                            V2 cut[6];
                            int nc = 0;
                            cut[nc++] = B.lo;
                            for (int q = 0; q < 4; ++q) {
                                const V2 c{cx + (q & 1) - Sx, cz + (q >> 1) - Sz};
                                if (cross(B.lo, c) > 0 && cross(c, B.hi) > 0) {
                                    const double L = sqrt(c.x * c.x + c.z * c.z);
                                    cut[nc++] = V2{c.x / L, c.z / L};
                                }
                            }
                            std::sort(cut + 1, cut + nc, [&](const V2& a, const V2& b) { return cross(a, b) > 0; });
                            cut[nc++] = B.hi;
                            int px = 0, pz = 0;
                            bool have = false;
                            V2 from{0, 0};
                            for (int q = 0; q + 1 < nc; ++q) {
                                if (!(cross(cut[q], cut[q + 1]) > 0)) continue;
                                const double dx = cut[q].x + cut[q + 1].x, dz = cut[q].z + cut[q + 1].z;
                                const double tx = dx > 0 ? (cx + 1 - Sx) / dx : dx < 0 ? (cx - Sx) / dx : 1e300;
                                const double tz = dz > 0 ? (cz + 1 - Sz) / dz : dz < 0 ? (cz - Sz) / dz : 1e300;
                                int nx = cx, nz = cz;
                                if (tx < tz) nx += dx > 0 ? 1 : -1; else nz += dz > 0 ? 1 : -1;
                                if (have && nx == px && nz == pz) continue;
                                if (have) beams.push_back({px, pz, from, cut[q], r});
                                px = nx; pz = nz; from = cut[q]; have = true;
                            }
                            if (have) beams.push_back({px, pz, from, B.hi, r});
                        }
                        // in the order of their directions, from -T to T
                        std::sort(lands.begin(), lands.end(), [](const Land& a, const Land& b) { return a.a < b.a; });
                        for (const Land& D : lands) {
                            Link L{pi, j, k, slots, D.take, D.lx, D.lz, D.ly, (float)(sx - p.border), (float)(sz - p.border)};
                            bool fresh = true;
                            for (size_t q = links.size(); q-- > first;) {
                                const Link& K = links[q];
                                const float dt = hypotf(K.tx - L.tx, K.tz - L.tz) * p.cs;
                                const float dl = hypotf((float)(K.lx - L.lx), (float)(K.lz - L.lz)) * p.cs + fabsf((float)(K.ly - L.ly)) * p.ch;
                                if (dt < p.spacingCells * p.cs && dl < LAND_APART) { fresh = false; break; }
                            }
                            if (fresh) links.push_back(L);
                        }
                    }
                }
            }
            fwrite(pm->bmin, 4, 3, o);
            int hdr[3] = {pm->nverts, pm->npolys, pm->nvp};
            fwrite(hdr, 4, 3, o);
            fwrite(pm->verts, 2, (size_t)pm->nverts * 3, o);
            fwrite(pm->polys, 2, (size_t)pm->npolys * 2 * nvp, o);
            fwrite(pm->areas, 1, pm->npolys, o);
            int nlk = (int)links.size();
            fwrite(&nlk, 4, 1, o);
            for (const Link& L : links) {
                int row[8] = {L.poly, L.edge, L.slot, L.slots, L.take, L.lx, L.lz, L.ly};
                fwrite(row, 4, 8, o);
            }
            rcFreePolyMesh(pm);
            rcFreeContourSet(cset);
            rcFreeCompactHeightfield(chf);
            rcFreeHeightField(hf);
            }
        }
    fclose(o);
    return 0;
}
