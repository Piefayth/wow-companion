// rcbake_lib: in-process C-ABI library for baking one map tile's (ADT's) walking mesh with upstream Recast
// (crates/wc-nav/recast: recastnavigation's Recast library at commit 9f4ce644, altered where its files say so; zlib licence,
// Copyright (c) 2009 Mikko Mononen, its notice in crates/wc-nav/recast/License.txt).
//
// Coordinates are Recast's: X = world y, Y = world z (up), Z = world x (a rotation of the world frame, so a
// triangle's winding keeps its facing).
//
// Input buffer format: "RCB2", 12 floats (cs ch height climb radius maxErr maxEdge swim drop slope adtMinX adtMinZ),
// 6 ints (tileCells border nvp mergeArea tilesPerSide spacingCells),
// int nTris, float[nTris*9], u8 area[nTris] (A_NONE steep, A_WATER swum, A_GROUND),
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
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace {

// Where two tops fall in one voxel Recast keeps the greater area, so ground is the greatest. A steep face is rasterized
// as A_STEEP + the axis (one of AXES over the half turn) its fall line runs along, until the step-over has read it.
enum { A_NONE = 0, A_STEEP = 1, AXES = 8, A_WATER = 62, A_GROUND = 63 };
enum { K_WATER = 1, K_DEEP = 2, K_MAGMA = 3, K_SLIME = 4 };

static const double PI = 3.14159265358979323846;
// Takeoffs: each open edge of a ground polygon is cut into pieces of at most spacingCells / 2,
// tried along the edge's outward normal and ANGLES either side.
static const int ANGLES = 2;
static const double ANGLE = PI / 6;  // 30 degrees between the directions tried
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

// The area a triangle too steep to walk (Recast's axes) is rasterized with: its fall line's axis. A_NONE for an
// underside: a floor's own lies as close under the feet as the floor is thin.
static unsigned char steep(const float* v) {
    const double ux = v[3] - v[0], uy = v[4] - v[1], uz = v[5] - v[2], wx = v[6] - v[0], wy = v[7] - v[1], wz = v[8] - v[2];
    const double nx = uy * wz - uz * wy, nz = ux * wy - uy * wx;
    if (uz * wx - ux * wz < 0) return A_NONE;
    const int axis = (int)lround(atan2(nz, nx) * AXES / PI);
    return (unsigned char)(A_STEEP + (axis + AXES) % AXES);
}

// A triangle's plane about (px, pz) seen from above: its height there and the height it gains a yard along x and z.
struct Plane { double y, dx, dz; };

// The plane of a triangle that holds (px, pz) seen from above; false where it does not, or stands upright.
static bool under(const float* v, float px, float pz, Plane* out) {
    const double ax = v[0] - px, az = v[2] - pz, bx = v[3] - px, bz = v[5] - pz, cx = v[6] - px, cz = v[8] - pz;
    const double area = (bx - ax) * (cz - az) - (cx - ax) * (bz - az);
    if (area == 0) return false;
    const double wa = (bx * cz - cx * bz) / area, wb = (cx * az - ax * cz) / area, wc = 1 - wa - wb;
    if (wa < 0 || wb < 0 || wc < 0) return false;
    out->y = wa * v[1] + wb * v[4] + wc * v[7];
    out->dx = ((v[4] - v[1]) * (cz - az) - (v[7] - v[1]) * (bz - az)) / area;
    out->dz = ((v[7] - v[1]) * (bx - ax) - (v[4] - v[1]) * (cx - ax)) / area;
    return true;
}

// How far a triangle lies over a plane, at its lowest and highest, within `reach` of (px, pz) seen from above; false
// where it comes no nearer. Over a disc and a triangle that is at a point of an edge where the disc cuts it off, or at
// the disc's own lowest and highest point.
static bool over(const float* v, float px, float pz, float reach, const Plane& g, double* lo, double* hi) {
    bool found = false;
    const auto take = [&](double x, double y, double z) {
        const double h = y - (g.y + g.dx * x + g.dz * z);
        *lo = found ? std::min(*lo, h) : h;
        *hi = found ? std::max(*hi, h) : h;
        found = true;
    };
    for (int i = 0; i < 3; ++i) {
        const float *a = v + 3 * i, *b = v + 3 * ((i + 1) % 3);
        const double ax = a[0] - px, az = a[2] - pz, ex = b[0] - a[0], ez = b[2] - a[2];
        const double len = ex * ex + ez * ez, along = ax * ex + az * ez, cut = along * along - len * (ax * ax + az * az - (double)reach * reach);
        if (len == 0 || cut < 0) continue;
        const double from = std::max(0.0, (-along - sqrt(cut)) / len), to = std::min(1.0, (-along + sqrt(cut)) / len);
        if (from > to) continue;
        for (const double t : {from, to}) take(ax + t * ex, a[1] + t * (b[1] - a[1]), az + t * ez);
    }
    Plane f;
    if (under(v, px, pz, &f)) take(0, f.y, 0);
    const double ux = v[3] - v[0], uz = v[5] - v[2], wx = v[6] - v[0], wz = v[8] - v[2], area = ux * wz - wx * uz;
    if (area == 0) return found;
    const double dx = ((v[4] - v[1]) * wz - (v[7] - v[1]) * uz) / area - g.dx, dz = ((v[7] - v[1]) * ux - (v[4] - v[1]) * wx) / area - g.dz;
    const double steepest = sqrt(dx * dx + dz * dz);
    if (steepest == 0) return found;
    for (const double side : {-reach / steepest, reach / steepest})
        if (under(v, (float)(px + side * dx), (float)(pz + side * dz), &f)) take(side * dx, f.y, side * dz);
    return found;
}

// Whether two vertices are one place seen from above.
static bool samePlace(const int* a, const int* b) { return a[0] == b[0] && a[2] == b[2]; }

// A simplified contour as a pick of its raw vertices, in their order: the indices of its corners.
struct Loop {
    rcContour* c;
    std::vector<int> corners;

    const int* at(int raw) const { return &c->rverts[raw * 4]; }
    const int* start(size_t edge) const { return at(corners[edge]); }
    const int* end(size_t edge) const { return at(corners[(edge + 1) % corners.size()]); }

    // Recast's flags of an edge: the region across, which the raw vertex after its start holds. Recast's mark on a corner
    // of two regions on the tile's border is left out: rcBuildPolyMesh takes such corners out of the finished polygons
    // and closes the gap over both regions, now and then only in part. The join (mesh.rs) needs no corner across a
    // border to match.
    int flags(size_t edge) const { return at((corners[edge] + 1) % c->nrverts)[3] & (RC_CONTOUR_REG_MASK | RC_AREA_BORDER); }

    // Calls take(raw vertex, its index) for those strictly between an edge's ends.
    template <class F> void between(size_t edge, const F& take) const {
        for (int k = corners[edge], last = corners[(edge + 1) % corners.size()]; (k = (k + 1) % c->nrverts) != last;) take(at(k), k);
    }

    // Gives each edge the raw vertices pick(edge, vertex) takes from between its ends, but no place twice in a row.
    // -> whether it took any.
    template <class F> bool add(const F& pick) {
        std::vector<int> out;
        for (size_t j = 0; j < corners.size(); ++j) {
            out.push_back(corners[j]);
            between(j, [&](const int* r, int k) {
                if (!samePlace(r, at(out.back())) && !samePlace(r, end(j)) && pick(j, r)) out.push_back(k);
            });
        }
        const bool any = out.size() > corners.size();
        corners = std::move(out);
        return any;
    }
};

static uint64_t place(int reg, const int* v) { return (uint64_t)reg << 40 | (uint64_t)(v[0] & 0xfffff) << 20 | (uint64_t)(v[2] & 0xfffff); }

// Recast draws the border two regions share as one straight edge between the corners where the region across changes,
// however far it bends in between, and each region finds those corners alone. Where a third cell touches the border at a
// point, only the region round it has a corner there, and the floor between the bent edge and the straight one was in no
// polygon. Each such edge gets the corners the region across has on it, at its own raw vertices' heights.
static void portals(std::vector<Loop>& loops) {
    std::unordered_set<uint64_t> corners;
    for (const Loop& l : loops)
        for (const int raw : l.corners) corners.insert(place(l.c->reg, l.at(raw)));
    for (Loop& l : loops)
        l.add([&](size_t edge, const int* r) {
            const int across = l.flags(edge) & RC_CONTOUR_REG_MASK;
            return across != 0 && !(across & RC_BORDER_REG) && corners.count(place(across, r));
        });
}

// Recast leaves an edge along the tile's border untessellated (its maxEdgeLen applies to walls and area edges
// only): one edge the tile long, with heights at its ends alone. Each simplified contour edge lying on a border line
// gets back the raw vertices (their own heights) at every column a multiple of `stride` cells: the largest power of
// two under maxEdgeLen, so it divides the tile and the tiles on both sides of a border cut it at the same columns.
static void seams(std::vector<Loop>& loops, int cells, int maxEdge) {
    int stride = 1;
    while (stride * 2 <= maxEdge) stride *= 2;
    for (Loop& l : loops)
        l.add([&](size_t edge, const int* r) {
            const int *a = l.start(edge), *b = l.end(edge);
            for (const int side : {0, 2})
                if (a[side] == b[side] && r[side] == a[side] && (a[side] == 0 || a[side] == cells) && r[2 - side] % stride == 0) return true;
            return false;
        });
}

static int64_t turn(const int* a, const int* b, const int* c) {
    return (int64_t)(b[0] - a[0]) * (c[2] - a[2]) - (int64_t)(c[0] - a[0]) * (b[2] - a[2]);
}

// Twice a closed line's area: positive for an outline, negative for a hole.
template <class F> static int64_t area(size_t n, const F& at) {
    int64_t sum = 0;
    for (size_t i = 0, j = n - 1; i < n; j = i++) sum += (int64_t)at(i)[0] * at(j)[2] - (int64_t)at(j)[0] * at(i)[2];
    return sum;
}

// Whether c lies on the line from a to b, its ends aside.
static bool within(const int* a, const int* b, const int* c) {
    const int64_t along = (int64_t)(c[0] - a[0]) * (b[0] - a[0]) + (int64_t)(c[2] - a[2]) * (b[2] - a[2]);
    const int64_t len = (int64_t)(b[0] - a[0]) * (b[0] - a[0]) + (int64_t)(b[2] - a[2]) * (b[2] - a[2]);
    return turn(a, b, c) == 0 && along > 0 && along < len;
}

// Whether q lies strictly between the edges that meet in corner b, from a and to c, on the side of the floor.
static bool inside(const int* a, const int* b, const int* c, const int* q) {
    if (samePlace(a, c)) return turn(a, b, q) != 0 || within(a, q, b);  // (a crack's tip: floor all round)
    if (turn(a, b, c) <= 0) return turn(b, q, a) < 0 && turn(q, b, c) < 0;
    return turn(b, q, c) > 0 || turn(q, b, a) > 0;
}

// Recast moves each line of a contour up to its maxErr off the cells and never looks whether it still goes round them:
// one could cross itself or a hole of its region, run into its own other side, or turn over. No polygons fill such an
// outline, or only a part of it. Its edges at fault get back the raw vertex furthest off them, or the one another touches
// them at, until none is. The raw contour follows the cells' sides, so there it ends. A contour runs along a ledge
// between cells side by side, but more than a climb apart, and straight back: that crack stays, the wall it is.
// -> whether an edge got any.
static bool untangle(std::vector<Loop>& loops) {
    // an edge, what is wrong with it, with the corner it starts at, and where another touches it
    struct Edge { const Loop* loop; size_t at, before; const int *a, *b; bool bad, corner; const int* touch; };
    std::unordered_map<int, std::vector<Edge>> regions;
    for (const Loop& l : loops) {
        const size_t n = l.corners.size();
        const int64_t raw = area(l.c->nrverts, [&](size_t k) { return l.at((int)k); }), now = area(n, [&](size_t j) { return l.start(j); });
        const bool turned = (raw > 0) != (now > 0) || (raw < 0) != (now < 0);
        for (size_t j = 0; j < n; ++j) regions[l.c->reg].push_back({&l, j, (j + n - 1) % n, l.start(j), l.end(j), turned, false, nullptr});
    }
    std::unordered_map<const Loop*, std::unordered_set<const int*>> back;
    const auto give = [&](const Loop& l, size_t edge, const int* touch) {
        const int *a = l.start(edge), *b = l.end(edge), *far = nullptr;
        const double x = b[0] - a[0], z = b[2] - a[2], len = x * x + z * z;
        double most = 0;
        l.between(edge, [&](const int* r, int) {
            const double t = std::clamp(((r[0] - a[0]) * x + (r[2] - a[2]) * z) / len, 0.0, 1.0);
            const double off = hypot(r[0] - a[0] - t * x, r[2] - a[2] - t * z);
            if (off > most || (!far && touch && samePlace(r, touch))) { most = off; far = r; }
        });
        if (far) back[&l].insert(far);
    };
    const auto left = [](const Edge& e) { return std::min(e.a[0], e.b[0]); };
    const auto holds = [](const Edge& e, const Edge& f) {
        const int* before = e.loop->start(e.before);
        return inside(before, e.a, e.b, f.loop->start(f.before)) || inside(before, e.a, e.b, f.b);
    };
    const auto crack = [](const Edge& e, const Edge& f) {
        if (!samePlace(e.a, f.b) || !samePlace(e.b, f.a)) return false;
        std::vector<const int*> out, back;
        e.loop->between(e.at, [&](const int* r, int) { out.push_back(r); });
        f.loop->between(f.at, [&](const int* r, int) { back.push_back(r); });
        return std::equal(out.begin(), out.end(), back.rbegin(), back.rend(), samePlace);
    };
    for (auto& [reg, edges] : regions) {
        std::sort(edges.begin(), edges.end(), [&](const Edge& e, const Edge& f) { return left(e) < left(f); });
        for (size_t i = 0; i < edges.size(); ++i)
            for (size_t j = i + 1; j < edges.size() && left(edges[j]) <= std::max(edges[i].a[0], edges[i].b[0]); ++j) {
                Edge &e = edges[i], &f = edges[j];
                if (std::max(e.a[2], e.b[2]) < std::min(f.a[2], f.b[2]) || std::max(f.a[2], f.b[2]) < std::min(e.a[2], e.b[2])) continue;
                const int64_t fa = turn(e.a, e.b, f.a), fb = turn(e.a, e.b, f.b), ea = turn(f.a, f.b, e.a), eb = turn(f.a, f.b, e.b);
                const bool cross = ((fa < 0 && fb > 0) || (fa > 0 && fb < 0)) && ((ea < 0 && eb > 0) || (ea > 0 && eb < 0));
                if (cross || (samePlace(e.a, f.b) && samePlace(e.b, f.a) && !crack(e, f))) e.bad = f.bad = true;
                for (const int* v : {f.a, f.b}) if (within(e.a, e.b, v)) e.touch = v;
                for (const int* v : {e.a, e.b}) if (within(f.a, f.b, v)) f.touch = v;
                if (samePlace(e.a, f.a) && (holds(e, f) || holds(f, e))) e.corner = f.corner = true;
            }
        for (const Edge& e : edges) {
            if (e.bad || e.corner || e.touch) give(*e.loop, e.at, e.touch);
            if (e.corner) give(*e.loop, e.before, nullptr);
        }
    }
    for (Loop& l : loops) {
        const auto it = back.find(&l);
        if (it != back.end()) l.add([&](size_t, const int* r) { return it->second.count(r) != 0; });
    }
    return !back.empty();
}

// Works Recast's simplified contours into outlines polygons can fill, their regions' holes merged into them.
static bool outlines(Ctx& ctx, rcContourSet& cset, int maxRegions, int cells, int maxEdge) {
    std::vector<Loop> loops;
    for (int i = 0; i < cset.nconts; ++i) {
        rcContour& c = cset.conts[i];
        loops.push_back({&c, {}});
        for (int j = 0; j < c.nverts; ++j) loops.back().corners.push_back(c.verts[j * 4 + 3]);
    }
    do {
        portals(loops);
        seams(loops, cells, maxEdge);
    } while (untangle(loops));
    for (Loop& l : loops) {
        rcContour& c = *l.c;
        rcFree(c.verts);
        c.nverts = (int)l.corners.size();
        c.verts = (int*)rcAlloc(sizeof(int) * 4 * c.nverts, RC_ALLOC_PERM);
        for (int j = 0; j < c.nverts; ++j) {
            memcpy(&c.verts[j * 4], l.start(j), sizeof(int) * 3);
            c.verts[j * 4 + 3] = l.flags(j);
        }
    }
    return rcMergeContourHoles(&ctx, maxRegions, cset);
}

// Whether the polygons cover the outlines, no more and no less.
static bool filled(const rcContourSet& cset, const rcPolyMesh& pm) {
    int64_t want = 0, got = 0;
    for (int i = 0; i < cset.nconts; ++i) {
        const rcContour& c = cset.conts[i];
        if (c.nverts >= 3) want += area(c.nverts, [&](size_t k) { return &c.verts[k * 4]; });
    }
    for (int i = 0; i < pm.npolys; ++i) {
        const unsigned short* p = &pm.polys[i * 2 * pm.nvp];
        size_t n = 0;
        while (n < (size_t)pm.nvp && p[n] != RC_MESH_NULL_IDX) ++n;
        got += std::abs(area(n, [&](size_t k) { return &pm.verts[p[k] * 3]; }));
    }
    return want == got;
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
    const int stepOver = (int)ceil((climbV * p.ch / tan(p.slope * PI / 180) + 2 * p.radius) / p.cs);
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
                    sa[k] = ta[pick[k]] == A_NONE ? steep(&sv[k * 9]) : ta[pick[k]];
                }
                if (!rcRasterizeTriangles(&ctx, sv.data(), sa.data(), (int)pick.size(), *hf, 1)) { rcFreeHeightField(hf); return 6; }

                // The rasterizer calls a cell ground that ground so much as touches: ground meeting at a point between
                // steep faces was joined through it, and ground's edge ran up to a cell out over a cliff. A cell is ground
                // where a body stands on it: its middle is not over a steep face alone, and within the body's circle there no
                // steep face rises from the ground it stands on. A face under that ground, as the steps under a ramp, or
                // falling away from it is in nobody's way.
                {
                    struct Stand { Plane ground; double rise; unsigned char face; };
                    std::unordered_map<rcSpan*, Stand> stands;
                    const double up = p.radius * tan(p.slope * PI / 180);  // the most ground itself gains over the radius
                    const auto each = [&](bool ground, float reach, const auto& take) {
                        for (size_t k = 0; k < pick.size(); ++k) {
                            if (sa[k] == A_NONE || sa[k] == A_WATER || (sa[k] == A_GROUND) != ground) continue;
                            const float* v = &sv[k * 9];
                            const auto cell = [&](float at, float from) { return (at - from) / p.cs - 0.5f; };
                            const int cx0 = std::max(0, (int)ceilf(cell(std::min({v[0], v[3], v[6]}) - reach, bmin[0])));
                            const int cx1 = std::min(W - 1, (int)floorf(cell(std::max({v[0], v[3], v[6]}) + reach, bmin[0])));
                            const int cz0 = std::max(0, (int)ceilf(cell(std::min({v[2], v[5], v[8]}) - reach, bmin[2])));
                            const int cz1 = std::min(W - 1, (int)floorf(cell(std::max({v[2], v[5], v[8]}) + reach, bmin[2])));
                            for (int z = cz0; z <= cz1; ++z)
                                for (int x = cx0; x <= cx1; ++x)
                                    take(v, sa[k], hf->spans[x + z * W], bmin[0] + (x + 0.5f) * p.cs, bmin[2] + (z + 0.5f) * p.cs);
                        }
                    };
                    // the ground span whose top (voxels) the height y is
                    const auto spanAt = [&](rcSpan* s, double y) -> rcSpan* {
                        const double h = (y - bmin[1]) / p.ch;
                        while (s && s->smax < h - 0.5) s = s->next;
                        return s && s->smin <= h + 0.5 && s->area == A_GROUND ? s : nullptr;
                    };
                    Plane f;
                    each(true, 0, [&](const float* v, unsigned char, rcSpan* s, float x, float z) {
                        if (!under(v, x, z, &f) || !(s = spanAt(s, f.y))) return;
                        Stand& at = stands.try_emplace(s, Stand{f, 0, A_NONE}).first->second;
                        if (f.y > at.ground.y) at.ground = f;
                    });
                    each(false, p.radius, [&](const float* v, unsigned char face, rcSpan* s, float x, float z) {
                        rcSpan* alone = under(v, x, z, &f) ? spanAt(s, f.y) : nullptr;
                        if (alone && !stands.count(alone)) alone->area = face;
                        for (; s; s = s->next) {
                            const auto at = stands.find(s);
                            if (at == stands.end()) continue;
                            double lo, hi;
                            if (!over(v, x, z, p.radius, at->second.ground, &lo, &hi) || lo > up || hi <= at->second.rise + 1e-3) continue;
                            at->second.rise = hi;
                            at->second.face = face;
                        }
                    });
                    for (const auto& [s, at] : stands)
                        if (at.face != A_NONE) s->area = at.face;
                }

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
                // step-over: a steep span is walked over where its face, followed up and down its fall line, is a step:
                // walkable ground at both ends, a climb apart at most. Across the fall line it proves nothing: the side of
                // a tall face is as level as its foot. stepOver cells hold a face `slope` steep and a climb high, with the
                // body's radius either side.
                {
                    auto topNear = [&](int x, int z, int y) -> int {
                        if (x < 0 || z < 0 || x >= W || z >= W) return -1000000;
                        int best = -1000000;
                        for (const rcSpan* t = hf->spans[x + z * W]; t; t = t->next)
                            if (t->area >= A_WATER && std::abs((int)t->smax - y) < std::abs(best - y)) best = (int)t->smax;
                        return best;
                    };
                    std::vector<rcSpan*> mark;
                    for (int z = 0; z < W; ++z)
                        for (int x = 0; x < W; ++x)
                            for (rcSpan* sp = hf->spans[x + z * W]; sp; sp = sp->next) {
                                if (sp->area == A_NONE || sp->area >= A_WATER) continue;
                                const double turn = (sp->area - A_STEEP) * PI / AXES, dx = cos(turn), dz = sin(turn);
                                const int y = (int)sp->smax;
                                bool step = false;
                                for (int a = 1; a <= stepOver && !step; ++a)
                                    for (int b = 1; b + a <= stepOver + 1 && !step; ++b) {
                                        const int ya = topNear(x - (int)lround(dx * a), z - (int)lround(dz * a), y);
                                        const int yb = topNear(x + (int)lround(dx * b), z + (int)lround(dz * b), y);
                                        if (ya < -100000 || yb < -100000) continue;
                                        step = std::abs(ya - yb) <= climbV && y <= std::max(ya, yb) + 1 && y >= std::min(ya, yb) - climbV;
                                    }
                                if (step) mark.push_back(sp);
                            }
                    for (rcSpan* sp : mark) sp->area = A_GROUND;
                    for (int c = 0; c < W * W; ++c)
                        for (rcSpan* sp = hf->spans[c]; sp; sp = sp->next)
                            if (sp->area < A_WATER) sp->area = A_NONE;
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
                const bool whole = outlines(ctx, *cset, chf->maxRegions, p.tileCells, (int)(p.maxEdge / p.cs));
                rcPolyMesh* pm = rcAllocPolyMesh();
                if (!rcBuildPolyMesh(&ctx, *cset, p.nvp, *pm)) {
                    rcFreePolyMesh(pm); rcFreeContourSet(cset); rcFreeCompactHeightfield(chf); rcFreeHeightField(hf); return 7;
                }
                if (!whole || !filled(*cset, *pm)) {
                    if (err_buf && err_cap > 0) snprintf(err_buf, err_cap, "rcbake: an outline of band %d is not filled with polygons", bi);
                    rcFreePolyMesh(pm); rcFreeContourSet(cset); rcFreeCompactHeightfield(chf); rcFreeHeightField(hf);
                    return 13;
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
