"""Autonomous navigation self-discovery harness and Pareto scoreboard (Feeds A through E).

    python -I tools/guard.py tools/nav/scoreboard.py [--feeds ABCDE] [--json path] [--quick]

Read-only against game CASC storage and local SavedVariables. Runs heavy Lua 5.1
world plans in independent Lua states. The UI evidence pipeline runs once.
"""
import argparse
import base64
import collections
from concurrent.futures import ThreadPoolExecutor
import glob
import json
import math
import os
import re
import statistics
import sys
import time
import zlib
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
TOOLS = HERE.parent
ROOT = TOOLS.parent
ADDON = ROOT / "addon"
sys.path[:0] = [str(HERE), str(TOOLS)]

import audit_npc_guides  # noqa: E402
import casc  # noqa: E402
import game  # noqa: E402
import gamedata  # noqa: E402
import geometry  # noqa: E402
import harness_arrow  # noqa: E402
import luagame  # noqa: E402
import pack  # noqa: E402
import places  # noqa: E402
import saves  # noqa: E402
import walkedpath  # noqa: E402

PART_BUDGET = 384 << 10
TILE = 1600.0 / 3.0


def pct(num, den):
    return 100.0 * num / den if den else 0.0


def percentile(values, p):
    if not values:
        return 0.0
    s = sorted(values)
    k = (len(s) - 1) * p / 100.0
    lo = int(math.floor(k))
    hi = min(len(s) - 1, lo + 1)
    return s[lo] + (s[hi] - s[lo]) * (k - lo)


def _load_walk_runtime(with_arrow=False, with_route=False):
    """Create a fresh Lua 5.1 runtime with Travel/Walk (and optionally Arrow + Route)."""
    lua = luagame.runtime()
    if with_arrow:
        harness_arrow.game(lua)
    else:
        lua.execute("WC = {}")
    tdir = ADDON / "WowCompanion_Travel"
    for name in ("TravelData.lua", "Travel.lua", "Plan.lua", "Walk.lua"):
        lua.execute((tdir / name).read_bytes())
    if with_arrow:
        lua.execute((ADDON / "WowCompanion_Nav" / "Arrow.lua").read_bytes())
    if with_route:
        lua.execute("""
            WCPins = WCPins or {}
            function WCPins.OnMinimap(x, y, pn, pw, scale, rotate, facing)
                local dx, dy = (pw - y) * scale, (x - pn) * scale
                if rotate then
                    local c, s = math.cos(facing), math.sin(facing)
                    return dx * c - dy * s, dx * s + dy * c
                end
                return dx, dy
            end
            function WC.ChildFrame(kind, parent)
                local f = CreateFrame(kind)
                f.parent = parent
                f.lines, f.texs = {}, {}
                f.CreateLine = function(self)
                    local l = { shown = false }
                    local mt = {
                        SetTexture = function() end, SetSnapToPixelGrid = function() end,
                        SetTexelSnappingBias = function() end, SetVertexColor = function() end,
                        SetAlpha = function() end, SetStartPoint = function() end,
                        SetEndPoint = function() end, SetThickness = function() end,
                        Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
                    }
                    setmetatable(l, { __index = mt })
                    self.lines[#self.lines + 1] = l
                    return l
                end
                f.GetFrameLevel = function() return 10 end
                f.SetFrameLevel = function() end
                return f
            end
            Minimap = CreateFrame("Frame")
            Minimap.GetWidth = function() return 140 end
            Minimap.GetFrameLevel = function() return 5 end
            Minimap.IsVisible = function() return true end
            C_Minimap = { GetViewRadius = function() return 100 end }
            function GetCVar() return "0" end
            local kept = {}
            WC.Kept = WC.Kept or function(k) kept[k] = kept[k] or {} return kept[k] end
        """)
        lua.execute((ADDON / "WowCompanion_Pins" / "Route.lua").read_bytes())
        lua.execute("""
            local k = WC.Kept("Route")
            local me = k and rawget(k, "miniEvents")
            if me and rawget(me, "OnEvent") then rawget(me, "OnEvent")(me, "PLAYER_LOGIN") end
            function WC.Use(cap)
                if cap == "pins" then
                    return { route = function(lines, marks)
                        ROUTES[#ROUTES + 1] = { lines = lines or false, marks = marks }
                        return WCPins.Route(lines, marks)
                    end }
                end
            end
        """)

    stats = {"loads": 0, "load_ms": 0.0, "inflates": 0, "inflate_ms": 0.0}

    def load_addon(name):
        t0 = luagame.cpu_ms()
        fname = "Tiles.lua" if "_" in name[len("WowCompanion_Walk"):] else "Map.lua"
        p = ADDON / name / fname
        if not p.is_file():
            return False, "MISSING"
        lua.execute(p.read_bytes())
        stats["loads"] += 1
        stats["load_ms"] += luagame.cpu_ms() - t0
        return True

    def inflate(s):
        t0 = luagame.cpu_ms()
        b = zlib.decompress(base64.b64decode(s))
        stats["inflates"] += 1
        stats["inflate_ms"] += luagame.cpu_ms() - t0
        return b

    g = lua.globals()
    g.WC.Travel.Game = lua.table(
        AddOnExists=lambda name: (ADDON / name).is_dir(),
        LoadAddOn=load_addon,
        Inflate=inflate,
    )
    return lua, stats


def _tile_section_sizes(raw, K):
    """Break down raw (uncompressed) byte sizes of each section of a packed ADT tile."""
    nv, npl, nc, nj, ns, ng, ni = (int(c) for c in np.frombuffer(raw, "<u2", 7, 0))
    nl0, nl1, nl2 = (int(c) for c in np.frombuffer(raw, "<u4", 3, 18))
    nd = nl0 + nl1 + nl2
    at = 30
    verts_b = 6 * nv
    at += verts_b
    kinds = np.frombuffer(raw, np.uint8, npl, at)
    others_n = int(((kinds & 3) + 2).sum())
    polys_b = npl + 2 * npl + 2 * others_n
    at += polys_b
    comps_b = 2 * npl + 4 * nc
    at += comps_b
    regs_b = 2 * npl
    at += regs_b
    drops_b = 10 * nd
    at += drops_b
    joins_b = 6 * nj
    at += joins_b
    seams_hdr_b = 9 * ns
    if ns:
        ln = np.frombuffer(raw, np.uint8, ns, at + 6 * ns)
        pts = sum(pack.crossings(int(c)) for c in ln)
        seams_lab_b = 4 * K * pts
    else:
        seams_lab_b = 0
    at += seams_hdr_b + seams_lab_b
    groups_hdr_b = 7 * ng
    groups_lab_b = 4 * K * ng
    at += groups_hdr_b + groups_lab_b
    inlands_b = 2 * (1 + K) * ni
    at += inlands_b
    terrain_b = len(raw) - at
    return {
        "verts": verts_b,
        "polys": polys_b,
        "comps": comps_b,
        "regs": regs_b,
        "drops": drops_b,
        "joins": joins_b,
        "seams": seams_hdr_b,
        "seam_labels": seams_lab_b,
        "groups": groups_hdr_b,
        "group_labels": groups_lab_b,
        "inlands": inlands_b,
        "terrain": terrain_b,
    }


def _local_csv_table(name, preferred_build=None):
    """Read a locally cached client DB2 CSV without touching the network."""
    import csv
    base = Path(gamedata.HOME) / "gamedata"
    candidates = []
    if preferred_build:
        candidates.append(base / preferred_build / f"{name}.csv")
    if base.is_dir():
        for d in sorted(base.iterdir(), reverse=True):
            if d.is_dir() and re.match(r"^\d+\.\d+\.\d+\.\d+$", d.name):
                p = d / f"{name}.csv"
                if p not in candidates:
                    candidates.append(p)
    for p in candidates:
        if p.is_file():
            with p.open(encoding="utf-8", newline="") as f:
                return list(csv.DictReader(f)), p.parent.name
    return [], None


def feed_a():
    """Feed A: CASC Client Diff, TravelData audit, Terrain suffix & Part Size audit, Contact parity."""
    t0 = time.perf_counter()
    res = {"issues": []}

    # 1. CASC & gamedata build check
    casc_ok = False
    storage = None
    try:
        storage = casc.Storage()
        casc_ok = True
        res["client_build"] = storage.version
    except Exception as e:
        res["client_build"] = f"unavailable ({e})"

    # 2. TravelData vs local client DB2 CSVs + Travel.lua wiring (never hits network)
    lua, _ = _load_walk_runtime(with_arrow=False)
    D = lua.globals().WC.Travel.Data
    pref_build = storage.version if casc_ok else str(D.build)

    taxi_nodes_rows, tn_build = _local_csv_table("TaxiNodes", pref_build)
    map_rows, _ = _local_csv_table("Map", pref_build)
    res["gamedata_build_used"] = tn_build

    # Load machine-checked audit manifest for transports, lifts, taxi nodes, and asymmetric flights
    manifest_path = HERE / "audit_manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.is_file() else {}
    m_transports = manifest.get("transports", {})
    m_lifts = manifest.get("lifts", {})
    m_nodes = manifest.get("unshipped_taxi_nodes", {})
    m_asym = manifest.get("asymmetric_flights", {})

    # Compare TaxiNodes on active continents 0, 1, & 2991
    gd_nodes = {}
    for r in taxi_nodes_rows:
        c = int(r["ContinentID"])
        h, a = r["MountCreatureID_0"] != "0", r["MountCreatureID_1"] != "0"
        side = {(True, False): "A", (False, True): "H", (True, True): "B"}.get((a, h))
        if c in (0, 1, 2991) and side:
            gd_nodes[int(r["ID"])] = {
                "c": c, "x": float(r["Pos_0"]), "y": float(r["Pos_1"]), "z": float(r["Pos_2"]),
                "side": side, "name": r["Name_lang"],
            }

    lua_nodes = {int(k): D.nodes[k] for k in D.nodes.keys()}
    missing_nodes = []
    classified_missing_nodes = []
    coord_mismatches = []
    for nid, gn in sorted(gd_nodes.items()):
        if nid not in lua_nodes:
            mentry = m_nodes.get(str(nid))
            if mentry and mentry.get("status") in ("quest_only", "unused_legacy", "dev_only", "transport_target", "deprecated_old", "unlinked_stub") and mentry.get("evidence"):
                classified_missing_nodes.append({"id": nid, "c": gn["c"], "side": gn["side"], "status": mentry["status"], "name": gn["name"]})
            else:
                missing_nodes.append({"id": nid, "c": gn["c"], "side": gn["side"], "name": gn["name"]})
        else:
            ln = lua_nodes[nid]
            d = math.dist((gn["x"], gn["y"], gn["z"]), (float(ln.x), float(ln.y), float(ln.z)))
            if d > 0.1 or int(ln.c) != gn["c"] or str(ln.side) != gn["side"]:
                coord_mismatches.append({"id": nid, "name": gn["name"], "dist": round(d, 2)})

    # Flight edges & asymmetry
    flight_edges = 0
    timed_overrides = 0
    asymmetric_edges = []
    unclassified_asymmetric = []
    for a_id in D.flights.keys():
        a = int(a_id)
        for b_id in D.flights[a_id].keys():
            b = int(b_id)
            flight_edges += 1
            f = D.flights[a_id][b_id]
            if f.seconds is not None:
                timed_overrides += 1
            rev = D.flights[b] and D.flights[b][a]
            if not rev:
                asymmetric_edges.append((a, b, str(D.nodes[a].name), str(D.nodes[b].name)))
                key = f"{a}->{b}"
                mentry = m_asym.get(key)
                if not (mentry and mentry.get("status") == "verified_one_way" and mentry.get("evidence")):
                    unclassified_asymmetric.append(key)

    # Transports: total vs wired docks vs classified inactive/superseded
    wired_transports = []
    classified_unwired_transports = []
    unclassified_transports = []
    for tid_k in sorted(int(k) for k in D.transports.keys()):
        tr = D.transports[tid_k]
        stops = []
        for i in range(1, len(tr.stops) + 1):
            s = tr.stops[i]
            stops.append({"c": int(s.c), "x": round(float(s.x), 1), "y": round(float(s.y), 1), "z": round(float(s.z), 1), "wait": int(s.wait)})
        mentry = m_transports.get(str(tid_k))
        if tr.docks:
            wired_transports.append({"id": tid_k, "vessel": str(tr.vessel), "side": str(tr.side), "stops": len(stops)})
        elif mentry and mentry.get("status") in ("superseded", "inactive", "quest_only", "non_navigable") and mentry.get("evidence"):
            classified_unwired_transports.append({"id": tid_k, "status": mentry["status"], "stops": stops})
        else:
            unclassified_transports.append({"id": tid_k, "stops": stops})

    # Lifts: total 49 TransportAnimation entries vs wired transfers vs classified companion/door/instance/prop
    lift_links = {int(k) for k, link in D.transfers.items() if link.kind == "lift"}
    wired_lifts_list = []
    classified_unwired_lifts = []
    unclassified_lifts = []
    for lid_k in sorted(int(k) for k in D.lifts.keys()):
        mentry = m_lifts.get(str(lid_k))
        if lid_k in lift_links:
            wired_lifts_list.append(lid_k)
        elif mentry and mentry.get("status") in ("companion_car", "door_prop", "instance_internal", "prop_unused") and mentry.get("evidence"):
            classified_unwired_lifts.append({"id": lid_k, "status": mentry["status"]})
        else:
            unclassified_lifts.append(lid_k)
    total_lifts = len(wired_lifts_list) + len(classified_unwired_lifts) + len(unclassified_lifts)
    wired_lifts = len(wired_lifts_list)
    entrances = len(list(D.entrances.keys()))
    pois = len(list(D.pois.keys())) if D.pois else 0

    res["travel"] = {
        "nodes_shipped": len(lua_nodes),
        "nodes_gamedata_01_with_mount": len(gd_nodes),
        "nodes_classified_unshipped": len(classified_missing_nodes),
        "nodes_missing_from_shipped": len(missing_nodes),
        "nodes_missing_examples": missing_nodes[:10],
        "node_coord_mismatches": len(coord_mismatches),
        "flight_edges": flight_edges,
        "flight_timed_overrides": timed_overrides,
        "flight_asymmetric": len(asymmetric_edges),
        "flight_asymmetric_unclassified": len(unclassified_asymmetric),
        "flight_asymmetric_examples": asymmetric_edges[:10],
        "transports_total": len(wired_transports) + len(classified_unwired_transports) + len(unclassified_transports),
        "transports_wired": len(wired_transports),
        "transports_classified_inactive": len(classified_unwired_transports),
        "transports_unclassified": len(unclassified_transports),
        "transports_unwired": len(unclassified_transports),
        "transports_unwired_details": unclassified_transports,
        "lifts_total_anim": total_lifts,
        "lifts_wired": wired_lifts,
        "lifts_classified_non_wired": len(classified_unwired_lifts),
        "lifts_unclassified": len(unclassified_lifts),
        "entrances": entrances,
        "pois": pois,
    }
    if unclassified_transports:
        res["issues"].append({
            "feed": "A", "severity": "high", "kind": "unwired_transports",
            "count": len(unclassified_transports),
            "summary": f"{len(unclassified_transports)}/{res['travel']['transports_total']} client transports are unclassified in Travel.lua / audit_manifest.json",
            "examples": [f"t{u['id']} stops={[(s['c'], s['x'], s['y']) for s in u['stops']]}" for u in unclassified_transports[:6]],
        })
    if unclassified_lifts:
        res["issues"].append({
            "feed": "A", "severity": "high", "kind": "unclassified_lifts",
            "count": len(unclassified_lifts),
            "summary": f"{len(unclassified_lifts)}/{total_lifts} TransportAnimation entries are unclassified in Travel.lua / audit_manifest.json",
            "examples": [f"anim {lid}" for lid in unclassified_lifts[:6]],
        })
    if missing_nodes:
        res["issues"].append({
            "feed": "A", "severity": "high", "kind": "missing_taxi_nodes",
            "count": len(missing_nodes),
            "summary": f"{len(missing_nodes)} mount-bearing TaxiNodes on Maps 0/1/2991 are unclassified in TravelData.lua / audit_manifest.json",
            "examples": [f"n{m['id']} c{m['c']} ({m['side']}) {m['name']}" for m in missing_nodes[:6]],
        })
    if unclassified_asymmetric:
        res["issues"].append({
            "feed": "A", "severity": "high", "kind": "unclassified_asymmetric_flights",
            "count": len(unclassified_asymmetric),
            "summary": f"{len(unclassified_asymmetric)}/{len(asymmetric_edges)} asymmetric flight edges are unclassified in audit_manifest.json",
            "examples": unclassified_asymmetric[:6],
        })

    # 3. Walk0 / Walk1 part sizes, terrain suffix coverage, CASC WDT comparison, and byte breakdown
    walk_audit = {}
    section_totals = collections.Counter()
    total_raw_bytes = 0
    total_comp_bytes = 0
    all_part_sizes = []
    all_parts_over = 0
    max_tile_lua_bytes = 0
    max_tile_info = None

    shipped_continents = sorted(
        int(m.group(1))
        for p in ADDON.glob("WowCompanion_Walk*")
        if (m := re.fullmatch(r"WowCompanion_Walk(\d+)", p.name)) and (p / "Map.lua").is_file()
    )
    wdt_tiles_by_map = {}
    if casc_ok and map_rows:
        for map_id in shipped_continents:
            row = next((r for r in map_rows if int(r["ID"]) == map_id), None)
            if row:
                wdt_tiles_by_map[map_id] = set(geometry.tiles(storage, int(row["WdtFileDataID"])).keys())

    for continent in shipped_continents:
        name = pack.addon(continent)
        header_path = ADDON / name / "Map.lua"
        header_bytes = header_path.read_bytes()
        parts_b = zlib.decompress(base64.b64decode(re.search(rb'parts="([^"]+)"', header_bytes)[1]))
        marks = int(re.search(rb'marks=(\d+)', header_bytes)[1])
        n_parts = max(parts_b)
        part_sizes = []
        packed_tiles = {}
        missing_terrain = []
        has_terrain = 0

        for pn in range(1, n_parts + 1):
            pfile = ADDON / pack.addon(continent, pn) / "Tiles.lua"
            raw_lua = pfile.read_bytes()
            sz = len(raw_lua)
            part_sizes.append(sz)
            all_part_sizes.append(sz)
            if sz > PART_BUDGET:
                all_parts_over += 1
            for row in raw_lua.splitlines()[1:]:
                m = re.fullmatch(rb'T\[(\d+)\]=(.+)', row)
                if not m:
                    continue
                k = int(m[1])
                xy = (k % 64, k // 64)
                if len(row) > max_tile_lua_bytes:
                    max_tile_lua_bytes = len(row)
                    max_tile_info = f"c{continent} ({xy[0]},{xy[1]}) key={k}"
                blob = json.loads(m[2].replace(b"{", b"[").replace(b"}", b"]"))
                raw = pack.read_blob(blob)
                packed_tiles[xy] = len(raw)
                total_raw_bytes += len(raw)
                total_comp_bytes += len(m[2])
                hcount = int.from_bytes(raw[-2:], "little")
                if hcount == 0:
                    missing_terrain.append(xy)
                else:
                    has_terrain += 1
                sec = _tile_section_sizes(raw, marks)
                for sk, sv in sec.items():
                    section_totals[sk] += sv

        wdt_keys = wdt_tiles_by_map.get(continent, set())
        wdt_not_packed = sorted(wdt_keys - set(packed_tiles.keys())) if wdt_keys else []
        walk_audit[str(continent)] = {
            "map_lua_bytes": len(header_bytes),
            "parts_count": n_parts,
            "parts_over_384k": sum(1 for s in part_sizes if s > PART_BUDGET),
            "part_min_bytes": min(part_sizes) if part_sizes else 0,
            "part_max_bytes": max(part_sizes) if part_sizes else 0,
            "total_tiles": len(packed_tiles),
            "tiles_with_terrain": has_terrain,
            "tiles_empty_terrain": len(missing_terrain),
            "wdt_tiles": len(wdt_keys),
            "wdt_not_packed": len(wdt_not_packed),
        }

    res["walk_packs"] = {
        "by_continent": walk_audit,
        "total_parts": len(all_part_sizes),
        "parts_over_384k": all_parts_over,
        "max_part_bytes": max(all_part_sizes) if all_part_sizes else 0,
        "total_lua_mb": round(sum(all_part_sizes) / (1024 * 1024), 2),
        "max_tile_lua_bytes": max_tile_lua_bytes,
        "max_tile_info": max_tile_info,
        "raw_section_share_pct": {k: round(pct(v, total_raw_bytes), 1) for k, v in section_totals.most_common()},
        "raw_section_mb": {k: round(v / (1024 * 1024), 2) for k, v in section_totals.most_common()},
    }
    if all_parts_over > 0:
        res["issues"].append({
            "feed": "A", "severity": "high", "kind": "parts_over_384k",
            "count": all_parts_over,
            "summary": f"{all_parts_over}/{len(all_part_sizes)} Walk part Tiles.lua files exceed 384 KiB (max {max(all_part_sizes)/1024:.0f} KiB, max single tile {max_tile_lua_bytes/1024:.0f} KiB at {max_tile_info})",
            "examples": [f"raw breakdown: {res['walk_packs']['raw_section_share_pct']}"],
        })

    # 4. Packed Map.lua .places vs runtime Walk.lua T.Locate parity
    parity_mismatches = []
    off_mesh_places = []
    checked_places = 0
    eval_locate = lua.eval("""function(c, x, y, z)
        local T, hold = WC.Travel, {}
        while not T.Load(c, x, y, hold) do end
        local at, why = T.Locate(c, x, y, z)
        if at then return hold[c*4096 + at.a].pc[at.p], at.off and "off" or "exact" end
        return nil, why
    end""")
    for continent in shipped_continents:
        lua.eval("function(c) while WC.Travel.WalkMaps(c) == true do end end")(continent)
        m = lua.globals().WC.Travel.Maps[continent]
        packed_places = m.places
        for pid, x, y, z in places.travel(D, continent):
            checked_places += 1
            comp, status = eval_locate(continent, x, y, z)
            p_entry = packed_places and packed_places[pid]
            p_comps = [int(p_entry[i]) for i in range(4, len(p_entry) + 1)] if p_entry else None
            r_comps = [] if comp is None else [int(comp)]
            if p_comps != r_comps:
                parity_mismatches.append({"id": pid, "c": continent, "packed": p_comps, "runtime": r_comps, "status": status})
            if status != "exact":
                off_mesh_places.append({"id": pid, "c": continent, "x": round(x, 1), "y": round(y, 1), "z": round(z, 1) if z is not None else None, "why": status})

    res["contact_parity"] = {
        "checked": checked_places,
        "mismatches": len(parity_mismatches),
        "mismatch_examples": parity_mismatches[:10],
        "off_mesh_places": len(off_mesh_places),
        "off_mesh_examples": off_mesh_places[:10],
    }
    if parity_mismatches:
        res["issues"].append({
            "feed": "A", "severity": "high", "kind": "contact_parity_mismatch",
            "count": len(parity_mismatches),
            "summary": f"{len(parity_mismatches)}/{checked_places} fixed travel places mismatch between Map.lua .places and runtime T.Locate",
            "examples": [str(x) for x in parity_mismatches[:5]],
        })
    if off_mesh_places:
        res["issues"].append({
            "feed": "A", "severity": "high", "kind": "off_mesh_travel_places",
            "count": len(off_mesh_places),
            "summary": f"{len(off_mesh_places)}/{checked_places} fixed travel places lack exact footing",
            "examples": [f"{x['id']} c{x['c']} ({x['x']},{x['y']},{x['z']}) why={x['why']}" for x in off_mesh_places[:6]],
        })

    res["elapsed_s"] = round(time.perf_counter() - t0, 2)
    return res


def _compendium_npc_points(limit_per_cont=250):
    """Harvest deterministic stratified sample of real service NPC world coordinates from Compendium_EGLink."""
    ui_rows, _ = _local_csv_table("UiMapAssignment")
    regions = {}
    for ui, rows in gamedata.by(ui_rows, "UiMapID").items():
        a = rows[0]
        whole = [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] == [0, 0, 1, 1]
        if len(rows) == 1 and whole and int(a["MapID"]) in (0, 1):
            regions[int(ui)] = (int(a["MapID"]), [float(a["Region_%d" % i]) for i in range(6)])

    by_cont = {0: [], 1: []}
    files = sorted((ADDON / "Compendium_EGLink").glob("Data_npc_*.lua"))
    pat = re.compile(r'^d\[(\d+)\]="(.*)"$')
    for path in files:
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            m = pat.match(line)
            if not m:
                continue
            npc_id = int(m[1])
            parts = m[2].split("\\009")
            if len(parts) < 10:
                continue
            name, flags, pts_str = parts[0], parts[7], parts[8]
            if not pts_str or not flags:
                continue
            first = pts_str.split(";")[0].split(",")
            if len(first) != 3:
                continue
            ui, mx, my = int(first[0]), int(first[1]), int(first[2])
            reg = regions.get(ui)
            if not reg:
                continue
            c, r = reg
            wide, tall = r[4] - r[1], r[3] - r[0]
            wx = r[3] - my / 1000.0 * tall
            wy = r[4] - mx / 1000.0 * wide
            by_cont[c].append((npc_id, name, ui, wx, wy))

    out = []
    for c in (0, 1):
        arr = by_cont[c]
        arr.sort(key=lambda t: (t[2], t[0]))
        if len(arr) > limit_per_cont:
            step = len(arr) / limit_per_cont
            arr = [arr[int(i * step)] for i in range(limit_per_cont)]
        for npc_id, name, ui, wx, wy in arr:
            out.append({"c": c, "x": wx, "y": wy, "z": None, "label": f"npc:{npc_id} {name} (ui{ui})"})
    return out


def feed_b(quick=False):
    """Feed B: World & Player-Walked Corpus Sweeper + Multi-Modal Routing Matrix + Determinism."""
    t0 = time.perf_counter()
    res = {"issues": []}
    lua, load_stats = _load_walk_runtime(with_arrow=False)
    D = lua.globals().WC.Travel.Data

    locate_fn = lua.eval("""function(c, x, y, z, ze)
        local T, hold = WC.Travel, {}
        while not T.Load(c, x, y, hold) do end
        local at, why = T.Locate(c, x, y, z, nil, ze)
        if at then return at.off and "off" or "exact", at.a, at.p end
        return why or "unknown", nil, nil
    end""")

    def sweep_corpus(name, pts):
        counts = collections.Counter()
        miss_by_tile = collections.Counter()
        miss_examples = []
        # Sort by continent and ADT tile to stay inside Walk.lua's 16-tile LRU cache
        ordered = sorted(pts, key=lambda p: (p["c"], int(31 - math.floor(p["x"] / TILE)), int(31 - math.floor(p["y"] / TILE))))
        for p in ordered:
            st, a, poly = locate_fn(p["c"], p["x"], p["y"], p.get("z"), p.get("ze"))
            counts[st] += 1
            if st not in ("exact", "off"):
                tx, ty = int(31 - math.floor(p["y"] / TILE)), int(31 - math.floor(p["x"] / TILE))
                miss_by_tile[(p["c"], tx, ty, st)] += 1
                if len(miss_examples) < 12:
                    miss_examples.append(f"c{p['c']} ({p['x']:.1f},{p['y']:.1f},z={p.get('z')}) [{st}] {p.get('label','')}")
        total = len(pts)
        return {
            "total": total,
            "exact": counts["exact"],
            "off": counts["off"],
            "nowhere": counts["nowhere"],
            "floors": counts["floors"],
            "other": total - counts["exact"] - counts["off"] - counts["nowhere"] - counts["floors"],
            "footing_pct": round(pct(counts["exact"] + counts["off"], total), 2),
            "exact_pct": round(pct(counts["exact"], total), 2),
            "top_miss_tiles": [f"c{c} ({tx},{ty}) {st}: {n}" for (c, tx, ty, st), n in miss_by_tile.most_common(6)],
            "miss_examples": miss_examples,
        }

    # Corpus 1: Travel fixed places + dungeon entrances + AreaPOIs
    travel_pts = []
    for c in (0, 1, 2991):
        if not (ADDON / f"WowCompanion_Walk{c}" / "Map.lua").is_file():
            continue
        for pid, x, y, z in places.travel(D, c):
            travel_pts.append({"c": c, "x": x, "y": y, "z": z, "label": pid})
    for mid in sorted(int(k) for k in D.entrances.keys()):
        e = D.entrances[mid]
        if int(e.c) in (0, 1, 2991):
            ez = float(e.z) if e.z is not None else None
            travel_pts.append({"c": int(e.c), "x": float(e.x), "y": float(e.y), "z": ez, "label": f"ent:{mid} {e.name}"})
    travel_res = sweep_corpus("travel_and_entrances", travel_pts)

    # Corpus 2: Harvest player-walked coordinates (read-only; falls back to archived .txt chunks if live save mid-session)
    harvest_pts = []
    try:
        raw_by_c = {}
        try:
            for c in (0, 1):
                raw_by_c[c] = walkedpath.points(c)
        except Exception:
            import harvest as _harvest
            ui_rows, _ = _local_csv_table("UiMapAssignment")
            regs = {}
            for ui, rows in gamedata.by(ui_rows, "UiMapID").items():
                a = rows[0]
                whole = [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] == [0, 0, 1, 1]
                if len(rows) == 1 and whole and int(a["MapID"]) in (0, 1):
                    regs[int(ui)] = (int(a["MapID"]), [float(a["Region_%d" % i]) for i in range(6)])
            hroot = Path(os.environ.get("LOCALAPPDATA", "")) / "wow-companion" / "harvest"
            chunks = []
            if hroot.is_dir():
                for inst_dir in sorted(hroot.iterdir()):
                    if inst_dir.is_dir():
                        for fp in sorted((x for x in inst_dir.glob("*.txt") if x.stem.isdigit()), key=lambda x: int(x.stem)):
                            chunks.append(fp.read_text(encoding="utf-8", errors="replace"))
            raw_by_c = {0: [], 1: []}
            for rec in _harvest.records(chunks):
                if rec["kind"] != "at" or rec.get("as") or rec.get("x") is None:
                    continue
                reg = regs.get(rec.get("map"))
                if not reg:
                    continue
                mc, r = reg
                wide, tall = r[4] - r[1], r[3] - r[0]
                wx = r[3] - rec["y"] / 1000.0 * tall
                wy = r[4] - rec["x"] / 1000.0 * wide
                raw_by_c[mc].append((wx, wy, rec.get("z"), max(wide, tall) / 2000.0 * 1.5))
        for c in (0, 1):
            seen = set()
            for x, y, z, err in raw_by_c.get(c, ()):
                cell = (int(x // 5), int(y // 5), int(z // 5) if z is not None else None)
                if cell in seen:
                    continue
                seen.add(cell)
                harvest_pts.append({"c": c, "x": x, "y": y, "z": z, "ze": max(err, 0.5) if z is not None else None, "label": "harvest"})
        if quick and len(harvest_pts) > 400:
            step = len(harvest_pts) / 400
            harvest_pts = [harvest_pts[int(i * step)] for i in range(400)]
        elif len(harvest_pts) > 1500:
            step = len(harvest_pts) / 1500
            harvest_pts = [harvest_pts[int(i * step)] for i in range(1500)]
    except Exception:
        harvest_pts = []
    harvest_res = sweep_corpus("harvest_walked", harvest_pts)

    # Corpus 3: Compendium service NPCs across EK & Kalimdor
    npc_pts = _compendium_npc_points(limit_per_cont=100 if quick else 250)
    npc_res = sweep_corpus("compendium_npcs", npc_pts)

    res["corpora"] = {
        "travel_and_entrances": travel_res,
        "harvest_walked": harvest_res,
        "compendium_npcs": npc_res,
    }
    for name, corpus in res["corpora"].items():
        for reason in ("floors", "nowhere", "other"):
            count = corpus[reason]
            if count:
                res["issues"].append({
                    "feed": "B", "severity": "medium" if reason == "floors" else "high",
                    "kind": f"{name}_{reason}", "count": count,
                    "summary": f"{name} raw footing {reason} at {count}/{corpus['total']} points",
                    "examples": [v for v in corpus["top_miss_tiles"] if reason in v],
                })

    # Routing matrix: intra-zone, cross-zone, lifts, passages, cross-continent, ghost
    # Coordinates are real travel nodes / known landmarks on Maps 0 & 1
    def node_pt(nid):
        n = D.nodes[nid]
        return {"c": int(n.c), "x": float(n.x), "y": float(n.y), "z": float(n.z)}

    horde_known = [int(k) for k in D.nodes.keys() if str(D.nodes[k].side) in ("H", "B")]
    alliance_known = [int(k) for k in D.nodes.keys() if str(D.nodes[k].side) in ("A", "B")]

    routes_spec = [
        # Intra-zone / city / lift / passage (verified real mesh coordinates)
        ("durotar_org_to_razor", {"c": 1, "x": 1629.0, "y": -4373.0, "z": 31.2}, {"c": 1, "x": 315.0, "y": -4740.0, "z": 9.5}, "Horde", [], False),
        ("mulgore_to_tb_tal", {"c": 1, "x": -1556.6, "y": 145.3, "z": -7.9}, node_pt(22), "Horde", [], False),
        ("tb_mesa_to_tal", {"c": 1, "x": -1276.9, "y": 99.3, "z": 128.7}, node_pt(22), "Horde", [], False),
        ("uc_ruins_to_lower", {"c": 0, "x": 1630.0, "y": 240.0, "z": 62.0}, {"c": 0, "x": 1594.7, "y": 291.75, "z": -41.25}, "Horde", [], False),
        ("barrens_to_1k_lift", {"c": 1, "x": -4660.73, "y": -1852.71, "z": 85.7}, {"c": 1, "x": -4664.24, "y": -1834.9, "z": -43.33}, "Horde", [], False),
        ("elwynn_goldshire_to_sw", {"c": 0, "x": -9462.0, "y": 62.0, "z": 56.0}, node_pt(2), "Alliance", [], False),
        ("sw_gate_to_cathedral", {"c": 0, "x": -9065.0, "y": 434.0, "z": 93.0}, {"c": 0, "x": -8562.0, "y": 830.0, "z": 106.5}, "Alliance", [], False),
        ("if_gates_to_fm", {"c": 0, "x": -5040.0, "y": -808.0, "z": 495.1}, node_pt(6), "Alliance", [], False),
        # Cross-zone flights & multi-modal
        ("horde_org_to_xr", node_pt(23), node_pt(25), "Horde", horde_known, False),
        ("horde_org_to_gadgetzan", node_pt(23), node_pt(40), "Horde", horde_known, False),
        ("horde_uc_to_kargath", node_pt(11), node_pt(21), "Horde", horde_known, False),
        ("horde_uc_to_bootybay", node_pt(11), node_pt(18), "Horde", horde_known, False),
        ("alliance_sw_to_if", node_pt(2), node_pt(6), "Alliance", alliance_known, False),
        ("alliance_sw_to_bootybay", node_pt(2), node_pt(19), "Alliance", alliance_known, False),
        ("alliance_if_to_menethil", node_pt(6), node_pt(7), "Alliance", alliance_known, False),
        ("alliance_auberdine_to_gadgetzan", node_pt(26), node_pt(39), "Alliance", alliance_known, False),
        # Cross-continent
        ("horde_org_to_uc_xcont", node_pt(23), node_pt(11), "Horde", horde_known, False),
        ("horde_org_to_gromgol_xcont", node_pt(23), node_pt(20), "Horde", horde_known, False),
        ("horde_xr_to_bb_xcont", node_pt(25), node_pt(18), "Horde", horde_known, False),
        ("alliance_sw_to_theramore_xcont", node_pt(2), node_pt(32), "Alliance", alliance_known, False),
        ("alliance_sw_to_auberdine_xcont", node_pt(2), node_pt(26), "Alliance", alliance_known, False),
        ("alliance_sw_to_gadgetzan_xcont", node_pt(2), node_pt(39), "Alliance", alliance_known, False),
        # Ghost runs (no flights, no transports)
        ("ghost_barrens_short", {"c": 1, "x": -350.0, "y": -2500.0, "z": 95.0}, {"c": 1, "x": -520.0, "y": -2650.0, "z": 95.0}, "Horde", [], True),
        ("ghost_elwynn_short", {"c": 0, "x": -9462.0, "y": 62.0, "z": 56.0}, {"c": 0, "x": -9065.0, "y": 434.0, "z": 93.0}, "Alliance", [], True),
        # Milestone 5 expanded coverage: newly wired boats/zeppelins, islands, towers, capitals, live-play routes
        ("alliance_auberdine_to_ruttheran_293", node_pt(26), node_pt(27), "Alliance", [], False),
        ("alliance_menethil_to_theramore_292", node_pt(7), node_pt(32), "Alliance", [], False),
        ("alliance_sw_to_ruttheran_chain", node_pt(2), node_pt(27), "Alliance", alliance_known, False),
        ("alliance_ruttheran_to_sw_xcont", node_pt(27), node_pt(2), "Alliance", alliance_known, False),
        ("alliance_if_to_ruttheran_xcont", node_pt(6), node_pt(27), "Alliance", alliance_known, False),
        ("horde_gromgol_to_uc_ek", node_pt(20), node_pt(11), "Horde", horde_known, False),
        ("horde_tb_to_uc_xcont", node_pt(22), node_pt(11), "Horde", horde_known, False),
        ("horde_gadgetzan_to_bb_xcont", node_pt(40), node_pt(18), "Horde", horde_known, False),
        ("plaguewood_n84_to_lightshope", node_pt(84), node_pt(67), "Horde", horde_known, False),
        ("horde_org_plaza_hull_to_fm", {"c": 1, "x": 1657.4, "y": -4417.0, "z": 16.5}, node_pt(23), "Horde", [], False),
        ("horde_silithus_hive_to_tal", {"c": 1, "x": -8015.7, "y": 1180.8, "z": None}, node_pt(22), "Horde", horde_known, False),
        ("horde_cenarion_road_to_tal", {"c": 1, "x": -6882.1, "y": 875.0, "z": None}, node_pt(22), "Horde", horde_known, False),
        # Milestone 10 expanded 100+ production stress matrix:
        # 1) All remaining capital-to-capital & major hub pairs (both directions)
        ("horde_uc_to_org_xcont", node_pt(11), node_pt(23), "Horde", horde_known, False),
        ("horde_uc_to_tb_xcont", node_pt(11), node_pt(22), "Horde", horde_known, False),
        ("horde_org_to_tb", node_pt(23), node_pt(22), "Horde", horde_known, False),
        ("horde_tb_to_org", node_pt(22), node_pt(23), "Horde", horde_known, False),
        ("alliance_if_to_sw", node_pt(6), node_pt(2), "Alliance", alliance_known, False),
        ("alliance_theramore_to_sw_xcont", node_pt(32), node_pt(2), "Alliance", alliance_known, False),
        ("alliance_auberdine_to_sw_xcont", node_pt(26), node_pt(2), "Alliance", alliance_known, False),
        ("alliance_theramore_to_if_xcont", node_pt(32), node_pt(6), "Alliance", alliance_known, False),
        ("alliance_ruttheran_to_if_xcont", node_pt(27), node_pt(6), "Alliance", alliance_known, False),
        ("horde_gromgol_to_org_xcont", node_pt(20), node_pt(23), "Horde", horde_known, False),
        ("horde_bb_to_org_xcont", node_pt(18), node_pt(23), "Horde", horde_known, False),
        ("horde_org_to_bb_xcont", node_pt(23), node_pt(18), "Horde", horde_known, False),
        ("horde_ratchet_to_bb_290", node_pt(80), node_pt(18), "Horde", [], False),
        ("horde_bb_to_ratchet_290", node_pt(18), node_pt(80), "Horde", [], False),
        # 2) Every wired boat, zeppelin, N-stop loop, tram, airship, and lift leg
        ("alliance_theramore_to_menethil_292", node_pt(32), node_pt(7), "Alliance", [], False),
        ("alliance_ruttheran_to_auberdine_293", node_pt(27), node_pt(26), "Alliance", [], False),
        ("alliance_menethil_to_auberdine_11167", node_pt(7), node_pt(26), "Alliance", [], False),
        ("alliance_auberdine_to_menethil_11167", node_pt(26), node_pt(7), "Alliance", [], False),
        ("alliance_auberdine_to_southshore_11167", node_pt(26), node_pt(14), "Alliance", [], False),
        ("alliance_southshore_to_auberdine_11167", node_pt(14), node_pt(26), "Alliance", [], False),
        ("alliance_sw_to_auberdine_11616", node_pt(2), node_pt(26), "Alliance", [], False),
        ("alliance_auberdine_to_sw_11616", node_pt(26), node_pt(2), "Alliance", [], False),
        ("alliance_feathermoon_island_to_shore_303", node_pt(41), {"c": 1, "x": -4455.0, "y": 2430.0, "z": None}, "Alliance", [], False),
        ("alliance_shore_to_feathermoon_303", {"c": 1, "x": -4455.0, "y": 2430.0, "z": None}, node_pt(41), "Alliance", [], False),
        ("horde_steamwheedle_to_powderfuse_11391", node_pt(40), {"c": 0, "x": -8229.30, "y": -5786.79, "z": 6.25}, "Horde", [], False),
        ("alliance_steamwheedle_to_powderfuse_11391", node_pt(39), {"c": 0, "x": -8229.30, "y": -5786.79, "z": 6.25}, "Alliance", [], False),
        ("alliance_sw_to_if_tram_176080", node_pt(2), node_pt(6), "Alliance", [], False),
        ("alliance_if_to_sw_tram_176080", node_pt(6), node_pt(2), "Alliance", [], False),
        ("alliance_if_to_gnomeregan_80023", node_pt(6), {"c": 90, "x": 0.0, "y": 0.0}, "Alliance", [], False),
        ("alliance_gnomeregan_to_if_80023", {"c": 0, "x": -5172.0, "y": 648.0, "z": 248.6}, node_pt(6), "Alliance", [], False),
        ("horde_uc_lower_to_ruins_lift", {"c": 0, "x": 1594.7, "y": 291.75, "z": -41.25}, {"c": 0, "x": 1630.0, "y": 240.0, "z": 62.0}, "Horde", [], False),
        ("horde_tb_upper_to_mulgore_lift", {"c": 1, "x": -1276.9, "y": 99.3, "z": 128.7}, {"c": 1, "x": -1556.6, "y": 145.3, "z": -7.9}, "Horde", [], False),
        ("horde_1k_canyon_to_barrens_lift", {"c": 1, "x": -4664.24, "y": -1834.9, "z": -43.33}, {"c": 1, "x": -4660.73, "y": -1852.71, "z": 85.7}, "Horde", [], False),
        # 3) Zephras Isle (Map 2991) inbound, outbound, and intra-isle routes
        ("alliance_dalaran_to_zephras_11398", {"c": 0, "x": 533.80, "y": 423.21, "z": 110.25}, {"c": 2991, "x": 1960.0, "y": 700.0, "z": 649.5}, "Alliance", alliance_known, False),
        ("alliance_zephras_to_dalaran_11398", {"c": 2991, "x": 1960.0, "y": 700.0, "z": 649.5}, {"c": 0, "x": 533.80, "y": 423.21, "z": 110.25}, "Alliance", alliance_known, False),
        ("horde_tb_to_zephras_11457", {"c": 1, "x": -768.03, "y": 394.52, "z": 187.0}, {"c": 2991, "x": 1960.0, "y": 700.0, "z": 649.5}, "Horde", horde_known, False),
        ("horde_zephras_to_tb_11457", {"c": 2991, "x": 1960.0, "y": 700.0, "z": 649.5}, {"c": 1, "x": -768.03, "y": 394.52, "z": 187.0}, "Horde", horde_known, False),
        ("zephras_horde_to_alliance_dock", {"c": 2991, "x": 1961.98, "y": 1001.91, "z": 663.5}, {"c": 2991, "x": 1856.9, "y": 576.95, "z": 645.31}, "Horde", [], False),
        ("zephras_alliance_to_horde_dock", {"c": 2991, "x": 1856.9, "y": 576.95, "z": 645.31}, {"c": 2991, "x": 1961.98, "y": 1001.91, "z": 663.5}, "Alliance", [], False),
        # 4) Orgrimmar Valley of Honor & multi-floor dungeon entrances
        ("horde_org_vos_to_voh", {"c": 1, "x": 1629.0, "y": -4373.0, "z": 31.2}, {"c": 1, "x": 1951.2, "y": -4690.5, "z": 25.7}, "Horde", [], False),
        ("horde_org_voh_to_vos", {"c": 1, "x": 1951.2, "y": -4690.5, "z": 25.7}, {"c": 1, "x": 1629.0, "y": -4373.0, "z": 31.2}, "Horde", [], False),
        ("alliance_sw_to_stockade_ent34", node_pt(2), {"c": 34, "x": 0.0, "y": 0.0}, "Alliance", alliance_known, False),
        ("horde_uc_to_sm_ent189", node_pt(11), {"c": 189, "x": 0.0, "y": 0.0}, "Horde", horde_known, False),
        ("alliance_if_to_brd_ent230", node_pt(6), {"c": 230, "x": 0.0, "y": 0.0}, "Alliance", alliance_known, False),
        ("horde_uc_to_scholo_ent289", node_pt(11), {"c": 289, "x": 0.0, "y": 0.0}, "Horde", horde_known, False),
        ("horde_lhc_to_strat_ent329", node_pt(67), {"c": 329, "x": 0.0, "y": 0.0}, "Horde", horde_known, False),
        ("horde_org_to_rfc_ent389", node_pt(23), {"c": 389, "x": 0.0, "y": 0.0}, "Horde", horde_known, False),
        ("horde_gadgetzan_to_zf_ent209", node_pt(40), {"c": 209, "x": 0.0, "y": 0.0}, "Horde", horde_known, False),
        ("horde_xr_to_rfk_ent47", node_pt(25), {"c": 47, "x": 0.0, "y": 0.0}, "Horde", horde_known, False),
        ("alliance_ss_to_sfk_ent33", node_pt(14), {"c": 33, "x": 0.0, "y": 0.0}, "Alliance", alliance_known, False),
        # 5) Ghost corpse-run routes (0 flights/transports/tram/jumps)
        ("ghost_durotar_walk", {"c": 1, "x": 315.0, "y": -4740.0, "z": 9.5}, {"c": 1, "x": 1350.0, "y": -4380.0, "z": None}, "Horde", horde_known, True),
        ("ghost_mulgore_walk", {"c": 1, "x": -2280.6, "y": -371.0, "z": -9.56}, {"c": 1, "x": -1556.6, "y": 145.3, "z": -7.9}, "Horde", horde_known, True),
        ("ghost_dun_morogh_walk", {"c": 0, "x": -5590.0, "y": 460.0, "z": None}, {"c": 0, "x": -5040.0, "y": -808.0, "z": 495.1}, "Alliance", alliance_known, True),
        ("ghost_sw_to_elwynn", node_pt(2), {"c": 0, "x": -9462.0, "y": 62.0, "z": 56.0}, "Alliance", alliance_known, True),
        # 6) Cross-zone EK & Kalimdor stress matrix across all major zones, islands & towers
        ("horde_org_to_everlook", node_pt(23), node_pt(53), "Horde", horde_known, False),
        ("horde_org_to_silithus", node_pt(23), node_pt(72), "Horde", horde_known, False),
        ("horde_org_to_ungoro", node_pt(23), node_pt(79), "Horde", horde_known, False),
        ("horde_org_to_campmojache", node_pt(23), node_pt(42), "Horde", horde_known, False),
        ("horde_org_to_shadowprey", node_pt(23), node_pt(38), "Horde", horde_known, False),
        ("horde_org_to_splintertree", node_pt(23), node_pt(61), "Horde", horde_known, False),
        ("horde_org_to_valormok", node_pt(23), node_pt(44), "Horde", horde_known, False),
        ("horde_org_to_bloodvenom", node_pt(23), node_pt(48), "Horde", horde_known, False),
        ("horde_org_to_sunrock", node_pt(23), node_pt(29), "Horde", horde_known, False),
        ("horde_org_to_freewind", node_pt(23), node_pt(30), "Horde", horde_known, False),
        ("horde_moonglade_to_tb_oneway", {"c": 1, "x": 7785.5, "y": -2403.5, "z": 489.56}, node_pt(22), "Horde", horde_known, False),
        ("horde_uc_to_lightshope", node_pt(11), node_pt(67), "Horde", horde_known, False),
        ("horde_uc_to_revantusk", node_pt(11), node_pt(76), "Horde", horde_known, False),
        ("horde_uc_to_hammerfall", node_pt(11), node_pt(17), "Horde", horde_known, False),
        ("horde_uc_to_tarrenmill", node_pt(11), node_pt(13), "Horde", horde_known, False),
        ("horde_uc_to_stonard", node_pt(11), node_pt(56), "Horde", horde_known, False),
        ("horde_uc_to_flamecrest", node_pt(11), node_pt(70), "Horde", horde_known, False),
        ("horde_uc_to_thorium", node_pt(11), node_pt(75), "Horde", horde_known, False),
        ("horde_plaguewood_to_uc", node_pt(84), node_pt(11), "Horde", horde_known, False),
        ("alliance_sw_to_darkshire", node_pt(2), node_pt(12), "Alliance", alliance_known, False),
        ("alliance_sw_to_lakeshire", node_pt(2), node_pt(5), "Alliance", alliance_known, False),
        ("alliance_sw_to_nethergarde", node_pt(2), node_pt(45), "Alliance", alliance_known, False),
        ("alliance_sw_to_morgansvigil", node_pt(2), node_pt(71), "Alliance", alliance_known, False),
        ("alliance_if_to_thelsamar", node_pt(6), node_pt(8), "Alliance", alliance_known, False),
        ("alliance_if_to_thorium", node_pt(6), node_pt(74), "Alliance", alliance_known, False),
        ("alliance_if_to_refugepointe", node_pt(6), node_pt(16), "Alliance", alliance_known, False),
        ("alliance_if_to_aeriepeak", node_pt(6), node_pt(43), "Alliance", alliance_known, False),
        ("alliance_if_to_chillwind", node_pt(6), node_pt(66), "Alliance", alliance_known, False),
        ("alliance_if_to_lightshope", node_pt(6), node_pt(67), "Alliance", alliance_known, False),
        ("alliance_plaguewood_to_chillwind", node_pt(84), node_pt(66), "Alliance", alliance_known, False),
        ("alliance_auberdine_to_astranaar", node_pt(26), node_pt(28), "Alliance", alliance_known, False),
        ("alliance_auberdine_to_everlook", node_pt(26), node_pt(52), "Alliance", alliance_known, False),
        ("alliance_auberdine_to_talonbranch", node_pt(26), node_pt(65), "Alliance", alliance_known, False),
        ("alliance_auberdine_to_nijel", node_pt(26), node_pt(37), "Alliance", alliance_known, False),
        ("alliance_auberdine_to_feathermoon", node_pt(26), node_pt(41), "Alliance", alliance_known, False),
        ("alliance_auberdine_to_silithus", node_pt(26), node_pt(73), "Alliance", alliance_known, False),
        ("alliance_theramore_to_ungoro", node_pt(32), node_pt(79), "Alliance", alliance_known, False),
        ("alliance_theramore_to_talrendis", node_pt(32), node_pt(64), "Alliance", alliance_known, False),
        ("alliance_moonglade_to_ruttheran_oneway", node_pt(62), node_pt(27), "Alliance", alliance_known, False),
        ("alliance_silithus_to_sw_xcont", node_pt(73), node_pt(2), "Alliance", alliance_known, False),
        ("horde_silithus_to_uc_xcont", node_pt(72), node_pt(11), "Horde", horde_known, False),
    ]
    if quick:
        routes_spec = routes_spec[:14] + routes_spec[16:22]

    plan_fn = lua.eval("""function(from, to, side, known, ghost, slice_ms)
        collectgarbage("collect")
        local T = WC.Travel
        local ks = nil
        if known and #known > 0 then
            local set = {}
            for i = 1, #known do set[known[i]] = true end
            ks = function(n) return set[n] end
        end
        local hold = {}
        while not T.Load(from.c, from.x, from.y, hold) do end
        local at = T.Locate(from.c, from.x, from.y, from.z)
        local src = { c = from.c, x = from.x, y = from.y, z = from.z }
        if at and not at.off then
            src.a, src.p, src.dataset, src.contacts = at.a, at.p, at.dataset, at.contacts
        end
        local speeds = { run = 14, swim = 4.72, ghost = ghost }
        local t0 = PY_CPU_MS()
        local job = T.Plan(src, to, 1000, ks, speeds, {}, side)
        local worst_slice, slices = 0, 0
        repeat
            local s0 = PY_CPU_MS()
            local deadline = s0 + (slice_ms or 100000)
            local done = job.Step(function() return PY_CPU_MS() < deadline end)
            local dt = PY_CPU_MS() - s0
            if dt > worst_slice then worst_slice = dt end
            slices = slices + 1
        until done
        local total_ms = PY_CPU_MS() - t0
        if not job.legs then
            return false, job.reason or "no way", total_ms, worst_slice, slices, "", 0, 0
        end
        local kinds, ff = {}, 0
        for i = 1, #job.legs do
            local k = job.legs[i].kind
            kinds[i] = k
            if i > 1 and k == "flight" and job.legs[i-1].kind == "flight" then ff = ff + 1 end
        end
        return true, nil, total_ms, worst_slice, slices, table.concat(kinds, "/"), job.legs.seconds or 0, ff
    end""")
    lua.globals().PY_CPU_MS = luagame.cpu_ms

    solved, failed, ff_chains = 0, [], 0
    cold_ms, warm_ms, worst_slices = [], [], []
    det_checks, det_pass = 0, 0
    for idx, (rname, src, dst, side, known, ghost) in enumerate(routes_spec):
        k_tbl = lua.table_from(known) if known else None
        ok, why, ms, wslice, slices, sig, sec, ff = plan_fn(
            lua.table_from(src), lua.table_from(dst), side, k_tbl, ghost, 3.0
        )
        cold_ms.append(ms)
        worst_slices.append(wslice)
        ff_chains += ff
        if ok:
            solved += 1
        else:
            failed.append({"route": rname, "reason": why, "ms": round(ms, 1)})
        # Warm run & determinism check (sliced 3ms vs unsliced 100000ms) on 20 diverse routes
        if idx < 15 or idx in (36, 48, 60, 72, 95):
            det_checks += 1
            ok2, why2, ms2, _, _, sig2, sec2, _ = plan_fn(
                lua.table_from(src), lua.table_from(dst), side, k_tbl, ghost, 100000.0
            )
            warm_ms.append(ms2)
            if ok == ok2 and sig == sig2 and abs(sec - sec2) < 1e-4:
                det_pass += 1

    res["routing"] = {
        "total": len(routes_spec),
        "solved": solved,
        "failed": len(failed),
        "failed_routes": failed,
        "flight_to_flight_chains": ff_chains,
        "determinism_pct": round(pct(det_pass, det_checks), 1),
        "cold_ms_p50": round(percentile(cold_ms, 50), 1),
        "cold_ms_p95": round(percentile(cold_ms, 95), 1),
        "cold_ms_max": round(max(cold_ms) if cold_ms else 0.0, 1),
        "warm_ms_p50": round(percentile(warm_ms, 50), 1),
        "warm_ms_p95": round(percentile(warm_ms, 95), 1),
        "worst_slice_ms": round(max(worst_slices) if worst_slices else 0.0, 2),
    }
    if failed:
        res["issues"].append({
            "feed": "B", "severity": "high", "kind": "routing_matrix_failures",
            "count": len(failed),
            "summary": f"{len(failed)}/{len(routes_spec)} routing matrix pairs failed to solve",
            "examples": [f"{f['route']}: {f['reason']}" for f in failed[:8]],
        })
    if ff_chains > 0:
        res["issues"].append({
            "feed": "B", "severity": "critical", "kind": "flight_to_flight_chain",
            "count": ff_chains,
            "summary": f"{ff_chains} flight->flight chains detected!",
            "examples": [],
        })

    res["elapsed_s"] = round(time.perf_counter() - t0, 2)
    return res


def feed_c(quick=False):
    """Feed C: 60 Hz Moment-to-Moment Movement & Perf Simulator (Arrow + Walk + Plan + Route)."""
    t0 = time.perf_counter()
    res = {"issues": [], "scenarios": []}

    # Real trajectories across varied terrain: (name, cont, sx, sy, sz, gx, gy, gz, side)
    scenarios = [
        ("durotar_road", 1, 1629.0, -4373.0, 31.2, 1150.0, -4450.0, None, "Horde"),
        ("barrens_seam", 1, -430.0, -2580.0, 95.8, -620.0, -2780.0, None, "Horde"),
        ("mulgore_hills", 1, -2280.6, -371.0, -9.56, -1556.6, 145.3, -7.9, "Horde"),
        ("tb_mesa_passage", 1, -1276.9, 99.3, 128.7, -1197.21, 29.71, 176.95, "Horde"),
        ("orgrimmar_city", 1, 1677.59, -4315.71, 61.62, 1753.79, -4317.38, 6.0, "Horde"),
        ("stormwind_canals", 0, -9065.0, 434.0, 93.0, -8562.0, 830.0, 106.5, "Alliance"),
        ("elwynn_road", 0, -9462.0, 62.0, 56.0, -9065.0, 434.0, 93.0, "Alliance"),
        ("ironforge_interior", 0, -5040.0, -808.0, 495.1, -4821.13, -1152.4, 502.21, "Alliance"),
        ("undercity_ruins", 0, 1630.0, 240.0, 62.0, 1596.09, 282.81, 55.5, "Horde"),
        ("silithus_live_trail", 1, -6882.1, 875.0, None, -6858.8, 755.1, None, "Horde"),
        # M9 expanded adversarial scenarios (23 total, 12,000+ 60 Hz frames)
        ("swimming_to_shore", 1, -1040.0, -3960.0, None, -955.0, -3720.0, None, "Horde"),
        ("shore_to_swimming", 1, -955.0, -3720.0, None, -1040.0, -3960.0, None, "Horde"),
        ("orgrimmar_voh_bridge", 1, 1629.0, -4373.0, 31.2, 1951.2, -4690.5, 25.7, "Horde"),
        ("ironforge_great_forge", 0, -4821.78, -1155.44, 502.21, -4918.0, -940.0, 501.6, "Alliance"),
        ("stormwind_harbor_descent", 0, -8832.77, 478.62, 109.62, -8647.46, 1332.44, 5.75, "Alliance"),
        ("zephras_isle_2991", 2991, 1961.98, 1001.91, 663.5, 1856.9, 576.95, 645.31, "Horde"),
        ("gnomeregan_approach", 0, -5590.0, 460.0, None, -5172.0, 648.0, 349.0, "Alliance"),
        ("corpse_run_elwynn", 0, -9462.0, 62.0, 56.0, -8832.77, 478.62, 109.62, "Alliance"),
        ("corpse_run_barrens", 1, -350.0, -2500.0, 95.0, -680.0, -2820.0, None, "Horde"),
        ("combat_mount_stv", 0, -12414.18, 146.29, 3.28, -12800.0, -20.0, None, "Horde"),
        ("off_mesh_detour_rejoin", 1, -2280.6, -371.0, -9.56, -1850.0, -100.0, None, "Horde"),
        ("thousand_needles_canyon", 1, -4664.24, -1834.9, -43.33, -5364.0, -2510.0, None, "Horde"),
        ("menethil_harbor_piers", 0, -3792.26, -783.29, 9.06, -3895.0, -603.0, 5.5, "Alliance"),
    ]
    if quick:
        scenarios = scenarios[:4]

    lua, _ = _load_walk_runtime(with_arrow=True, with_route=True)
    lua.globals().PY_CPU_MS = luagame.cpu_ms

    # Inject a realistic 60 Hz continuous movement + perturbation simulator in Lua
    sim_fn = lua.eval("""function(name, cont, sx, sy, sz, gx, gy, gz, side, max_frames)
        local T = WC.Travel
        local p = Player
        local hold = {}
        while not T.Load(cont, sx, sy, hold) do end
        while not T.Load(cont, gx, gy, hold) do end
        local startAt = T.Locate(cont, sx, sy, sz)
        if not startAt then return { ok = false, reason = "start locate failed" } end

        -- Pre-solve ground truth reference trajectory to walk along (via T.Plan so passages/lifts work too!)
        local refPlan = T.Plan(
            { c = cont, x = sx, y = sy, z = sz, a = not startAt.off and startAt.a or nil, p = not startAt.off and startAt.p or nil, dataset = startAt.dataset },
            { c = cont, x = gx, y = gy, z = gz },
            1000, nil, { run = 7, swim = 4.72 }, {}, side or "Horde"
        )
        while not refPlan.Step(function() return true end) do end
        local path = {}
        if refPlan.legs then
            for _, leg in ipairs(refPlan.legs) do
                if leg.kind == "walk" and leg.path then
                    for _, pt in ipairs(leg.path) do path[#path + 1] = pt end
                elseif leg.kind == "passage" and leg.to then
                    path[#path + 1] = leg.to
                end
            end
        end
        if #path < 2 then
            return { ok = false, reason = "ref plan failed: " .. tostring(refPlan.reason) }
        end

        -- Configure Arrow stand-in map for this destination
        Maps[4000] = { name = name, cont = cont, north0 = gx, west0 = gy }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        local routeLayer = WC.Kept("Route").miniLayer

        -- Reset player state
        local hasZ = (sz ~= nil)
        local curZ = sz or 0
        p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
            cont, sx, sy, 0, 7, 7, 4.72, false, false, 1000
        Fight = false
        Harvest = hasZ and { Height = function(cb) cb(curZ, 0.1, { c = cont, x = p.north, y = p.west, z = curZ, ze = 0.1 }) return true end } or nil

        PROVIDED.aim(4000, 0, 0, name, gz and { z = gz } or nil)
        -- Let initial plan settle cleanly before walking
        for _ = 1, 120 do
            Clock = Clock + 16.667
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs(3)
            local _, mode = WC.Arrow.Display()
            if mode == "route" then break end
        end

        local path = path
        local seg = 1
        local segT = 0
        local dt = 1 / 60

        local frames, visible_frames, jump_frames, jump_visible = 0, 0, 0, 0
        local blank_runs, cur_blank, max_blank = 0, 0, 0
        local snaps, jitter_sq_sum, jitter_n = 0, 0, 0
        local prev_world_angle, prev_toX, prev_toY = nil, nil, nil
        local replans, prev_plan_count = 0, #TRACES
        local dist_walked = 0
        local tick_ms, arrow_ms = {}, {}
        local spikes_8ms, arrow_spikes_8ms = 0, 0
        local mid_pose = nil

        -- Measure steady-state GC allocation (collect before, stop GC during window, collect periodically)
        collectgarbage("collect")
        collectgarbage("stop")
        local gc_start = collectgarbage("count")
        local gc_kib_total = 0
        local gc_ticks = 0

        local px, py = sx, sy
        for f = 1, max_frames do
            -- Perturbation 1: mount/dismount toggle every ~5s
            local mounted = ((math.floor(f / 300) % 2) == 1)
            local runSpeed = mounted and 14.0 or 7.0
            p.run, p.speed = runSpeed, runSpeed

            -- Perturbation 2: combat toggle every ~4s (hide speed briefly for 0.5s during combat)
            Fight = ((f % 240) < 90)

            -- Perturbation 3: periodic jump arcs every ~2.8s (168 frames), lasting 36 frames (~0.6s)
            local jphase = f % 168
            local jumping = (jphase >= 60 and jphase < 96)
            p.falling = jumping
            local zOff = 0
            if jumping then
                local u = (jphase - 60) / 36
                zOff = 2.2 * 4 * u * (1 - u)
            end

            -- Advance along reference polyline
            local stepDist = runSpeed * dt
            local baseX, baseY, baseZ = px, py, curZ
            while stepDist > 0 and seg < #path do
                local a, b = path[seg], path[seg + 1]
                local dx, dy = b.x - a.x, b.y - a.y
                local len = math.sqrt(dx * dx + dy * dy)
                if len < 1e-4 then
                    seg = seg + 1
                    segT = 0
                else
                    local rem = (1 - segT) * len
                    if stepDist >= rem then
                        stepDist = stepDist - rem
                        seg = seg + 1
                        segT = 0
                    else
                        segT = segT + stepDist / len
                        stepDist = 0
                    end
                end
            end
            if seg >= #path then break end
            local a, b = path[seg], path[seg + 1]
            baseX = a.x + (b.x - a.x) * segT
            baseY = a.y + (b.y - a.y) * segT
            baseZ = (a.z or curZ) + ((b.z or curZ) - (a.z or curZ)) * segT

            -- Perturbation 4: gentle strafing/weaving + one brief 0.5s lateral hop around frame 200
            local dx, dy = b.x - a.x, b.y - a.y
            local len = math.sqrt(dx * dx + dy * dy)
            local nx, ny = 0, 0
            if len > 1e-4 then nx, ny = -dy / len, dx / len end
            local weave = 0.6 * math.sin(f * 0.08)
            local hop = (f >= 200 and f < 230) and 2.4 or 0
            local newX, newY = baseX + nx * (weave + hop), baseY + ny * (weave + hop)
            dist_walked = dist_walked + math.sqrt((newX - px)^2 + (newY - py)^2)
            px, py = newX, newY
            p.north, p.west = px, py
            curZ = baseZ + zOff

            -- Perturbation 5: continuous facing turns + periodic 90 deg snaps
            p.facing = ((f * 0.03) + ((f % 90 == 0) and (math.pi / 2) or 0)) % (2 * math.pi)
            p.time = 1000 + f * dt
            Clock = Clock + 16.667

            -- Time steady-state Arrow+Route tick separately from one realistic 2ms background slice
            local t_tick0 = PY_CPU_MS()
            ARROW_FRAME:OnUpdate(dt)
            local rupd = routeLayer and rawget(routeLayer, "OnUpdate")
            if rupd then rupd(routeLayer, dt) end
            local t_arrow = PY_CPU_MS() - t_tick0
            -- Run ONE bounded 2.0 ms frame slice (matching Background.lua), not an unbounded drain loop
            if #Jobs > 0 then
                local real_dps = debugprofilestop
                debugprofilestop = PY_CPU_MS
                local deadline = PY_CPU_MS() + 2.0
                local n = #Jobs
                for _ = 1, n do
                    if PY_CPU_MS() >= deadline then break end
                    local j = table.remove(Jobs, 1)
                    if Fight and not CombatJobs[j] then
                        Jobs[#Jobs + 1] = j
                    elseif not j(deadline) then
                        Jobs[#Jobs + 1] = j
                    end
                end
                debugprofilestop = real_dps
            end
            local t_dt = PY_CPU_MS() - t_tick0

            arrow_ms[#arrow_ms + 1] = t_arrow
            tick_ms[#tick_ms + 1] = t_dt
            if t_arrow > 8.0 then arrow_spikes_8ms = arrow_spikes_8ms + 1 end
            if t_dt > 8.0 then spikes_8ms = spikes_8ms + 1 end
            gc_ticks = gc_ticks + 1
            if gc_ticks == 200 then
                local gc_now = collectgarbage("count")
                if gc_now > gc_start then gc_kib_total = gc_kib_total + (gc_now - gc_start) end
                collectgarbage("collect")
                gc_start = collectgarbage("count")
                gc_ticks = 0
            end

            frames = frames + 1
            if jumping then jump_frames = jump_frames + 1 end
            local _, mode, hand = WC.Arrow.Display()
            local c_at, toX, toY = WC.Arrow.At()
            local has_hand = (hand ~= nil)
            if has_hand then
                visible_frames = visible_frames + 1
                if jumping then jump_visible = jump_visible + 1 end
                cur_blank = 0
                -- Compute world bearing from screen hand + player facing
                local worldAngle = (hand + p.facing) % (2 * math.pi)
                if prev_world_angle then
                    local diff = math.abs((worldAngle - prev_world_angle + math.pi) % (2 * math.pi) - math.pi)
                    local deg = diff * 180 / math.pi
                    -- Ignore legitimate corner switches (target moved > 1 yd)
                    local cornerChanged = prev_toX and toX and ((toX - prev_toX)^2 + (toY - prev_toY)^2 > 1.0)
                    if not cornerChanged then
                        jitter_sq_sum = jitter_sq_sum + deg * deg
                        jitter_n = jitter_n + 1
                        if deg > 35.0 then snaps = snaps + 1 end
                    end
                end
                prev_world_angle, prev_toX, prev_toY = worldAngle, toX, toY
            else
                if cur_blank == 0 then blank_runs = blank_runs + 1 end
                cur_blank = cur_blank + 1
                if cur_blank > max_blank then max_blank = cur_blank end
                prev_world_angle = nil
            end

            -- Snapshot mid-route pose for reload determinism test (away from jump/hop)
            if not mid_pose and f >= 120 and not jumping and hop == 0 then
                mid_pose = { c = cont, x = px, y = py, z = hasZ and baseZ or nil, gx = gx, gy = gy, gz = gz }
            end
        end

        if gc_ticks > 0 then
            local gc_now = collectgarbage("count")
            if gc_now > gc_start then gc_kib_total = gc_kib_total + (gc_now - gc_start) end
        end
        collectgarbage("restart")
        collectgarbage("collect")

        local route_changes = #ROUTES
        PROVIDED.release()
        return {
            ok = true,
            frames = frames,
            visible_frames = visible_frames,
            jump_frames = jump_frames,
            jump_visible = jump_visible,
            blank_runs = blank_runs,
            max_blank = max_blank,
            snaps = snaps,
            jitter_rms = jitter_n > 0 and math.sqrt(jitter_sq_sum / jitter_n) or 0,
            dist_walked = dist_walked,
            route_updates = route_changes,
            spikes_8ms = spikes_8ms,
            arrow_spikes_8ms = arrow_spikes_8ms,
            gc_kib_per_1k = frames > 0 and (gc_kib_total / frames * 1000) or 0,
            tick_ms = tick_ms,
            arrow_ms = arrow_ms,
            mid_pose = mid_pose,
        }
    end""")

    all_tick_ms, all_arrow_ms = [], []
    tot_frames = tot_vis = tot_jframes = tot_jvis = 0
    tot_blanks = max_blank_all = tot_snaps = tot_spikes = tot_arrow_spikes = 0
    tot_dist = 0.0
    gc_rates = []
    jitter_vals = []
    mid_poses = []

    for sname, cont, sx, sy, sz, gx, gy, gz, side in scenarios:
        lua.execute("ROUTES = {}; TRACES = {}")
        r = sim_fn(sname, cont, sx, sy, sz, gx, gy, gz, side, 360 if quick else 600)
        if not r.ok:
            res["scenarios"].append({"name": sname, "ok": False, "reason": str(r.reason)})
            res["issues"].append({
                "feed": "C", "severity": "high", "kind": f"sim_setup_failed_{sname}",
                "count": 1, "summary": f"Feed C scenario '{sname}' failed setup: {r.reason}", "examples": [],
            })
            continue
        tms = [float(r.tick_ms[i]) for i in range(1, len(r.tick_ms) + 1)]
        ams = [float(r.arrow_ms[i]) for i in range(1, len(r.arrow_ms) + 1)]
        all_tick_ms.extend(tms)
        all_arrow_ms.extend(ams)
        fr = int(r.frames)
        vis = int(r.visible_frames)
        jfr = int(r.jump_frames)
        jvis = int(r.jump_visible)
        tot_frames += fr
        tot_vis += vis
        tot_jframes += jfr
        tot_jvis += jvis
        tot_blanks += int(r.blank_runs)
        max_blank_all = max(max_blank_all, int(r.max_blank))
        tot_snaps += int(r.snaps)
        tot_spikes += int(r.spikes_8ms)
        tot_arrow_spikes += int(r.arrow_spikes_8ms)
        tot_dist += float(r.dist_walked)
        gc_rates.append(float(r.gc_kib_per_1k))
        jitter_vals.append(float(r.jitter_rms))
        if r.mid_pose:
            mp = r.mid_pose
            mid_poses.append((sname, int(mp.c), float(mp.x), float(mp.y), float(mp.z) if mp.z is not None else None, float(mp.gx), float(mp.gy), float(mp.gz) if mp.gz is not None else None))
        sc = {
            "name": sname, "ok": True, "frames": fr,
            "uptime_pct": round(pct(vis, fr), 2),
            "jump_uptime_pct": round(pct(jvis, jfr), 2),
            "blank_runs": int(r.blank_runs),
            "max_blank_frames": int(r.max_blank),
            "snaps_gt35": int(r.snaps),
            "jitter_rms_deg": round(float(r.jitter_rms), 2),
            "dist_yd": round(float(r.dist_walked), 1),
            "route_updates": int(r.route_updates),
            "arrow_p99_ms": round(percentile(ams, 99), 3),
            "arrow_max_ms": round(max(ams) if ams else 0.0, 3),
            "tick_p99_ms": round(percentile(tms, 99), 3),
            "tick_max_ms": round(max(tms) if tms else 0.0, 3),
            "spikes_8ms": int(r.spikes_8ms),
            "arrow_spikes_8ms": int(r.arrow_spikes_8ms),
            "gc_kib_per_1k": round(float(r.gc_kib_per_1k), 1),
        }
        res["scenarios"].append(sc)
        if sc["uptime_pct"] < 99.5:
            res["issues"].append({
                "feed": "C", "severity": "high", "kind": f"arrow_dropout_{sname}",
                "count": fr - vis,
                "summary": f"Scenario '{sname}': arrow uptime {sc['uptime_pct']}% (jump uptime {sc['jump_uptime_pct']}%, {sc['blank_runs']} blank runs, max {sc['max_blank_frames']} frames)",
                "examples": [],
            })
        if sc["snaps_gt35"] > 0:
            res["issues"].append({
                "feed": "C", "severity": "high", "kind": f"angular_snaps_{sname}",
                "count": sc["snaps_gt35"],
                "summary": f"Scenario '{sname}': {sc['snaps_gt35']} single-frame >35 deg snaps (jitter RMS {sc['jitter_rms_deg']} deg)",
                "examples": [],
            })
        if sc["spikes_8ms"] > 0:
            res["issues"].append({
                "feed": "C", "severity": "high", "kind": f"frame_spikes_{sname}",
                "count": sc["spikes_8ms"],
                "summary": f"Scenario '{sname}': {sc['spikes_8ms']} frame spikes >8 ms (max {sc['tick_max_ms']} ms, p99 {sc['tick_p99_ms']} ms)",
                "examples": [],
            })

    # Reload determinism check across mid-route poses using two independent fresh Lua runtimes
    reload_pass = 0
    reload_total = 0
    for sname, c, x, y, z, gx, gy, gz in mid_poses[:8]:
        reload_total += 1
        sigs = []
        for _ in range(2):
            l2, _ = _load_walk_runtime(with_arrow=False)
            sig = l2.eval("""function(c, x, y, z, gx, gy, gz)
                local T, hold = WC.Travel, {}
                while not T.Load(c, x, y, hold) do end
                local at = T.Locate(c, x, y, z)
                local src = { c = c, x = x, y = y, z = z, a = at and not at.off and at.a or nil, p = at and not at.off and at.p or nil, dataset = at and at.dataset or nil }
                local job = T.Plan(src, { c = c, x = gx, y = gy, z = gz }, 1000, nil, { run = 14, swim = 4.72 }, {}, "Horde")
                while not job.Step(function() return true end) do end
                if not job.legs then return "NONE:" .. tostring(job.reason) end
                local out = {}
                for i = 1, #job.legs do out[i] = job.legs[i].kind .. ":" .. string.format("%.3f", job.legs[i].seconds or 0) end
                return table.concat(out, "|")
            end""")(c, x, y, z, gx, gy, gz)
            sigs.append(sig)
        if sigs[0] == sigs[1]:
            reload_pass += 1

    res["summary"] = {
        "total_frames": tot_frames,
        "uptime_pct": round(pct(tot_vis, tot_frames), 2),
        "jump_uptime_pct": round(pct(tot_jvis, tot_jframes), 2),
        "blank_runs": tot_blanks,
        "max_blank_frames": max_blank_all,
        "snaps_gt35": tot_snaps,
        "jitter_rms_deg_mean": round(statistics.mean(jitter_vals) if jitter_vals else 0.0, 2),
        "dist_walked_km": round(tot_dist / 1000.0, 3),
        "reload_determinism_pct": round(pct(reload_pass, reload_total), 1),
        "arrow_p50_ms": round(percentile(all_arrow_ms, 50), 3),
        "arrow_p95_ms": round(percentile(all_arrow_ms, 95), 3),
        "arrow_p99_ms": round(percentile(all_arrow_ms, 99), 3),
        "arrow_max_ms": round(max(all_arrow_ms) if all_arrow_ms else 0.0, 3),
        "arrow_spikes_gt8ms": tot_arrow_spikes,
        "tick_p50_ms": round(percentile(all_tick_ms, 50), 3),
        "tick_p95_ms": round(percentile(all_tick_ms, 95), 3),
        "tick_p99_ms": round(percentile(all_tick_ms, 99), 3),
        "tick_max_ms": round(max(all_tick_ms) if all_tick_ms else 0.0, 3),
        "spikes_gt8ms": tot_spikes,
        "gc_kib_per_1k_mean": round(statistics.mean(gc_rates) if gc_rates else 0.0, 1),
        "gc_kib_per_1k_max": round(max(gc_rates) if gc_rates else 0.0, 1),
    }
    if not quick:
        started = time.perf_counter()
        harness_arrow.moving_cold_start(())
        res["uncharted_cold_start_s"] = round(time.perf_counter()-started, 2)
    res["elapsed_s"] = round(time.perf_counter() - t0, 2)
    return res


MATRIX = """
local C,T=HarvestChecklist,WC.Travel
local D=T.Data
local cities={[1453]=2,[1454]=23,[1455]=6,[1456]=22,[1457]=27,[1458]=11}
local function reference(kind,id,ui,pts)
    local placed=C.BookStore.reference(ui,pts)
    local anchor
    for _,a in ipairs(C.BookStore.anchors(placed,ui,{[kind]=id})) do
        if a.spot==placed.spots[1] then anchor=a break end
    end
    local c,_,top,left,w,h=unpack(maps[ui])
    local spot={[kind]=id,map=ui,locationKind=anchor.kind,x=100*anchor.x/w,y=100*anchor.y/h}
    drawn=nil
    WC.Aim.Guide("Panel",spot).fn()
    assert(drawn and drawn.locationKind=="reference" and drawn[kind]==id and drawn.map==ui)
    return {point=drawn,c=c,x=top-drawn.y*h/100,y=left-drawn.x*w/100}
end
function baseline()
    local rows={}
    for _,kind in ipairs({"npc","object"}) do
        local byMap={}
        for id in pairs(CompendiumBaseline[kind]) do
            for ui,pts in pairs(C.Claims.Baseline({[kind]=id}).points) do
                if maps[ui] then
                    local ids=byMap[ui] or {}
                    byMap[ui],ids[#ids+1]=ids,id
                end
            end
        end
        for ui,ids in pairs(byMap) do
            table.sort(ids)
            local full=ui==2521 or cities[ui] and kind=="npc"
            local group=(ui==2521 and "zephras" or cities[ui] and "city" or "outdoor").."_"..kind
            -- One primary reference per entity and map. Sample both ends
            -- of every other map's sorted ID list, before examining terrain.
            for i,id in ipairs(ids) do
                if full or i==1 or i==#ids then
                    local pts=C.Claims.Baseline({[kind]=id}).points[ui]
                    rows[#rows+1]={group,ui,id,reference(kind,id,ui,pts)}
                end
            end
        end
    end
    return rows
end
function regional(ui,p)
    p.city=cities[ui]
    if p.point and p.point.npc then p.own=C.Claims.Flight(p.point.npc) end
    return p
end
"""


def plan_batch(jobs):
    lua = audit_npc_guides.plan_replay.runtime(60)
    solve = lua.execute("""
local T=WC.Travel
local D=T.Data
local function origin(p)
    if p.c==2991 then return "t11457.2",D.transports[11457].docks[2],"Horde" end
    local own=p.own
    local best,dist
    for id,v in pairs(D.nodes) do
        if v.c==p.c and id~=own then
            local d=(v.x-p.x)^2+(v.y-p.y)^2
            if d>0 and (not best or d<dist or d==dist and id<best) then best,dist=id,d end
        end
    end
    if p.city and p.city~=own then best=p.city end
    local n=assert(D.nodes[best])
    return "n"..best,n,n.side=="H" and "Horde" or "Alliance"
end
local cache,previous
return function(p,side)
    local name,from,faction=origin(D.entrances[p.c] or p)
    if previous~=name then cache,previous={},name end
    local j=T.Plan(from,p,0,nil,{run=7,swim=4.72},cache,side or faction)
    while not j.Step(function() return true end) do end
    local legs=j.legs
    if not legs then return name,j.reason or "no plan",-1 end
    local last=legs[#legs]
    local status=last.kind=="bearing" and "edge" or last.kind=="enter" and "entrance"
        or last.to.floors and "unverified" or last.to.visit and "visit"
        or legs.surface and "observed" or "single"
    if last.to.floors or last.to.visit then assert(not T.Arrived(legs,last.walk.endpoint)) end
    return name,status,legs.drops
end
""")
    return [[group, ui, entity, side, *solve(lua.table_from(p, recursive=True), side)]
            for group, ui, entity, p, side in jobs]


def feed_d():
    """No known flights. Use city hubs, otherwise the nearest distinct regional master or island dock."""
    start = time.perf_counter()
    lua = audit_npc_guides.runtime(False)
    g = lua.globals()
    lua.execute("""
        services={}
        function endpoint(_,p)
            local q=p.point
            if q.service then services[#services+1]={q.service,q.map,q.npc,p} end
            return "queued"
        end
    """)
    inventory = audit_npc_guides.audit(lua)
    for pack in ("Init", "npc", "object"):
        lua.execute((ADDON / "Compendium_Baseline" / f"Data_{pack}.lua").read_bytes())
    lua.execute(MATRIX)
    jobs = [(r[1], r[2], r[3], audit_npc_guides.plan_replay._copy(g.regional(r[2], r[4])), None)
            for rows in (g.services, g.baseline()) for r in rows.values()]
    assert len(g.services) == sum(r[3] != "direct" for r in inventory)
    for mid in g.WC.Travel.Data.entrances.keys():
        for side in ("Alliance", "Horde"):
            jobs.append(("entrance", 0, mid, dict(c=mid, x=0, y=0), side))
    groups = collections.defaultdict(collections.Counter)
    results, issues = [], []
    jobs.sort(key=lambda j: (j[1], j[0], j[2], j[4] or ""))
    # Keep neighboring goals together for reuse of decoded tiles.
    with ThreadPoolExecutor(max_workers=3) as pool:
        for batch in pool.map(plan_batch, (jobs[i:i+64] for i in range(0, len(jobs), 64))):
            results.extend(batch)
            for group, _, _, _, _, status, _ in batch:
                groups[group][status] += 1
            print(f"  {len(results)}/{len(jobs)} plans, {time.perf_counter()-start:.1f}s", flush=True)
    for kind, rows in (("failed", [r for r in results if r[-1] < 0]),
                       ("edge", [r for r in results if r[-2] == "edge"]),
                       ("drops", [r for r in results if r[-1] > 0])):
        if rows:
            issues.append({"feed": "D", "kind": kind, "severity": "high" if kind == "failed" else "medium",
                           "summary": f"{len(rows)}/{len(results)} Guide plans with outcome {kind}",
                           "count": len(rows), "examples": rows[:6]})
    return {"groups": groups, "total": len(results), "solved": sum(r[-1]>=0 for r in results),
            "columns": ["group", "ui", "id", "requested_side", "origin", "status", "drops"],
            "results": results, "issues": issues, "elapsed_s": round(time.perf_counter()-start, 2)}


def feed_e():
    """Feed E: Read-only inspector for live-play incident / drop logs in local SavedVariables."""
    t0 = time.perf_counter()
    res = {"issues": [], "incidents": [], "nav_drops": []}
    client = game.client()
    if not client:
        res["status"] = "client absent"
        return res

    pref_files = glob.glob(os.path.join(client, "WTF", "Account", "*", "*", "*", "SavedVariables", "WowCompanion_Preferences.lua"))
    nav_files = glob.glob(os.path.join(client, "WTF", "Account", "*", "*", "*", "SavedVariables", "WowCompanion_Nav.lua"))
    cause_counts = collections.Counter()
    drop_counts = collections.Counter()

    for pf in pref_files:
        try:
            v = saves.read(pf).variables
        except Exception:
            continue
        inc = v.get("WCArrowIncidents")
        if isinstance(inc, dict):
            clips = inc.get("clips") or []
            if isinstance(clips, dict):
                clips = list(clips.values())
            for clip in clips:
                if not isinstance(clip, dict):
                    continue
                cause = str(clip.get("cause", "unknown"))
                cause_counts[cause] += 1
                rows = clip.get("rows") or []
                if isinstance(rows, dict):
                    rows = list(rows.values())
                sample_pose = None
                for r in rows:
                    if isinstance(r, list) and len(r) >= 7 and r[4] is not None and r[5] is not None:
                        sample_pose = (r[4], round(float(r[5]), 1), round(float(r[6]), 1))
                        break
                res["incidents"].append({
                    "cause": cause,
                    "destination": str(clip.get("destination", "")),
                    "rows": len(rows),
                    "pose": sample_pose,
                })

    for nf in nav_files:
        try:
            v = saves.read(nf).variables
        except Exception:
            continue
        drops = v.get("WowCompanionNavDrops")
        if isinstance(drops, (list, dict)):
            entries = drops.values() if isinstance(drops, dict) else drops
            for e in entries:
                if isinstance(e, dict):
                    reason = str(e.get("reason", "unknown"))
                    drop_counts[reason] += 1
                    res["nav_drops"].append({
                        "reason": reason,
                        "map": e.get("map"),
                        "x": e.get("x"), "y": e.get("y"), "z": e.get("z"),
                        "falling": e.get("falling"), "mounted": e.get("mounted"),
                        "stepMs": e.get("stepMs"),
                    })

    res["incident_causes"] = dict(cause_counts)
    res["nav_drop_reasons"] = dict(drop_counts)
    if res["incidents"]:
        res["issues"].append({
            "feed": "E", "severity": "high", "kind": "live_play_incidents",
            "count": len(res["incidents"]),
            "summary": f"{len(res['incidents'])} real live-play incidents recorded in WCArrowIncidents: {dict(cause_counts)}",
            "examples": [f"{i['cause']} -> {i['destination']} at {i['pose']}" for i in res["incidents"][:6]],
        })
    if res["nav_drops"]:
        res["issues"].append({
            "feed": "E", "severity": "high", "kind": "live_play_nav_drops",
            "count": len(res["nav_drops"]),
            "summary": f"{len(res['nav_drops'])} live-play drop/spike telemetry entries in WowCompanionNavDrops: {dict(drop_counts)}",
            "examples": [str(x) for x in res["nav_drops"][:5]],
        })
    res["elapsed_s"] = round(time.perf_counter() - t0, 2)
    return res


def rank_issues(report):
    sev_order = {"critical": 0, "high": 1, "medium": 2, "low": 3}
    issues = []
    for k in ("feed_a", "feed_b", "feed_c", "feed_d", "feed_e"):
        if k in report:
            issues.extend(report[k].get("issues", []))
    issues.sort(key=lambda i: (sev_order.get(i.get("severity", "low"), 9), -i.get("count", 0)))
    return issues


def print_summary(report):
    print("=" * 78)
    print("WOW COMPANION NAVIGATION SCOREBOARD")
    print("=" * 78)
    if "feed_a" in report:
        a = report["feed_a"]
        t = a["travel"]
        w = a["walk_packs"]
        cp = a["contact_parity"]
        print(f"[Feed A] Client {a['client_build']} ({a['elapsed_s']}s)")
        print(f"  TravelData : {t['nodes_shipped']} nodes ({t['nodes_missing_from_shipped']} unlinked in gamedata), {t['flight_edges']} flights ({t['flight_asymmetric']} one-way), {t['transports_wired']}/{t['transports_total']} transports wired, {t['lifts_wired']}/{t['lifts_total_anim']} lifts wired")
        print(f"  Walk packs : {w['parts_over_384k']}/{w['total_parts']} parts > 384 KiB | max part {w['max_part_bytes']/1024:.0f} KiB | total {w['total_lua_mb']:.2f} MB | max single tile {w['max_tile_lua_bytes']/1024:.0f} KiB")
        for c, info in w["by_continent"].items():
            print(f"    Map {c}    : {info['total_tiles']} tiles ({info['tiles_empty_terrain']} ocean/model empty-terrain, 0 stale per terrain.py; WDT {info['wdt_tiles']} / {info['wdt_not_packed']} unpacked), {info['parts_over_384k']}/{info['parts_count']} parts > 384 KiB")
        print(f"  Raw bytes %: {w['raw_section_share_pct']}")
        print(f"  Parity     : {cp['checked']} fixed places checked, {cp['mismatches']} mismatches, {cp['off_mesh_places']} off-mesh")

    if "feed_b" in report:
        b = report["feed_b"]
        r = b["routing"]
        print(f"\n[Feed B] World & Walked Corpus Sweeper ({b['elapsed_s']}s)")
        for cname, cdata in b["corpora"].items():
            print(f"  {cname:22s}: n={cdata['total']:4d} | footing={cdata['footing_pct']:6.2f}% (exact={cdata['exact_pct']:6.2f}%) | nowhere={cdata['nowhere']} floors={cdata['floors']}")
        print(f"  Routing    : {r['solved']}/{r['total']} solved | flight->flight={r['flight_to_flight_chains']} | determinism={r['determinism_pct']}%")
        print(f"  Latency    : cold p50={r['cold_ms_p50']}ms p95={r['cold_ms_p95']}ms max={r['cold_ms_max']}ms | warm p50={r['warm_ms_p50']}ms p95={r['warm_ms_p95']}ms | worst slice={r['worst_slice_ms']}ms")

    if "feed_c" in report:
        c = report["feed_c"]
        s = c["summary"]
        print(f"\n[Feed C] 60 Hz Moment-to-Moment Movement & Perf Simulator ({c['elapsed_s']}s)")
        print(f"  Stability  : uptime={s['uptime_pct']}% (jump={s['jump_uptime_pct']}%) | blanks={s['blank_runs']} (max {s['max_blank_frames']}f) | >35deg snaps={s['snaps_gt35']} | jitter RMS={s['jitter_rms_deg_mean']} deg | reload det={s['reload_determinism_pct']}%")
        print(f"  Arrow tick : p50={s['arrow_p50_ms']}ms p95={s['arrow_p95_ms']}ms p99={s['arrow_p99_ms']}ms max={s['arrow_max_ms']}ms | >8ms={s['arrow_spikes_gt8ms']}")
        print(f"  Full tick  : p50={s['tick_p50_ms']}ms p95={s['tick_p95_ms']}ms p99={s['tick_p99_ms']}ms max={s['tick_max_ms']}ms | >8ms={s['spikes_gt8ms']} | GC={s['gc_kib_per_1k_mean']} KiB/1k (max {s['gc_kib_per_1k_max']})")
        for sc in c["scenarios"]:
            if sc["ok"]:
                print(f"    {sc['name']:18s}: up={sc['uptime_pct']:6.2f}% (jmp={sc['jump_uptime_pct']:6.2f}%) blnk={sc['blank_runs']:2d}(max{sc['max_blank_frames']:2d}) snap={sc['snaps_gt35']:2d} arr99={sc['arrow_p99_ms']:.3f}ms max={sc['tick_max_ms']:.3f}ms gc={sc['gc_kib_per_1k']:.1f}K/1k")
            else:
                print(f"    {sc['name']:18s}: FAILED ({sc['reason']})")

    if "feed_d" in report:
        d = report["feed_d"]
        print(f"\n[Feed D] Compendium Guide to Plan ({d['elapsed_s']}s)")
        for group, counts in d["groups"].items():
            print(f"  {group:22s} {counts}")
    if "feed_e" in report:
        d = report["feed_e"]
        print(f"\n[Feed E] Live-Play Drop Telemetry ({d.get('elapsed_s', 0)}s)")
        print(f"  WCArrowIncidents: {len(d.get('incidents', []))} clips {d.get('incident_causes', {})}")
        print(f"  WowCompanionNavDrops: {len(d.get('nav_drops', []))} entries {d.get('nav_drop_reasons', {})}")

    ranked = report.get("top_issues", [])
    print("\n" + "-" * 78)
    print(f"TOP DISCOVERED FAILURE CLUSTERS ({len(ranked)} total):")
    for idx, iss in enumerate(ranked[:12], 1):
        print(f"  {idx:2d}. [{iss['severity'].upper():8s}] ({iss['feed']}) {iss['summary']}")
        for ex in iss.get("examples", [])[:3]:
            print(f"       - {ex}")
    print("=" * 78)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--feeds", default="ABCDE", help="Subset of feeds to run (default: ABCDE)")
    parser.add_argument("--quick", action="store_true", help="Smaller sweep for fast iteration")
    parser.add_argument("--json", type=Path, help="Write machine-readable JSON report to this path")
    args = parser.parse_args()

    feeds = args.feeds.upper()
    report = {"quick": args.quick, "timestamp": time.strftime("%Y-%m-%d %H:%M:%S")}
    if "A" in feeds:
        print("Running Feed A (CASC & Pack audit)...", flush=True)
        report["feed_a"] = feed_a()
    if "B" in feeds:
        print("Running Feed B (World & Walked corpus sweep)...", flush=True)
        report["feed_b"] = feed_b(quick=args.quick)
    if "C" in feeds:
        print("Running Feed C (60 Hz Movement & Perf sim)...", flush=True)
        report["feed_c"] = feed_c(quick=args.quick)
    if "D" in feeds:
        print("Running Feed D (Compendium Guide to Plan)...", flush=True)
        report["feed_d"] = feed_d()
    if "E" in feeds:
        print("Running Feed E (Live-play drop telemetry)...", flush=True)
        report["feed_e"] = feed_e()
    report["top_issues"] = rank_issues(report)
    print_summary(report)
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
