"""Pack bare reference facts from the pinned, unpacked Forever release. Only local Book code runs."""
import argparse
from hashlib import sha256
import sys
import base64
from collections import defaultdict
from io import BytesIO
from pathlib import Path
import re
import struct
import tempfile
import zlib

ADDON = Path(__file__).resolve().parents[2] / "addon"
sys.path.insert(0, str(ADDON.parent / "tools"))
from data.compendium_index import chunk

OUT = ADDON / "Compendium_Baseline"
SOURCE = Path(tempfile.gettempdir()) / "tier3-baseline/QuestieDB-Forever/QuestieDB"
VERSION = "1.1.14"
COMMIT = "1fe38c78a2b4cebe09f8d8a0e50181f0d59681b3"
PACKED = "2026-12-13"


def decode(data):
    """CBOR subset used by the baked tables, including indefinite containers."""
    stream = BytesIO(data)

    def read():
        kind, size = divmod(stream.read(1)[0], 32)
        if kind == 7:
            if size in (25, 26, 27):
                return struct.unpack(">" + "efd"[size - 25], stream.read(1 << (size - 24)))[0]
            return {20: False, 21: True, 22: None, 31: ...}[size]
        indefinite = size == 31
        if 24 <= size <= 27:
            size = int.from_bytes(stream.read(1 << (size - 24)), "big")
        if kind < 2:
            return size if not kind else -1 - size
        if kind < 4:
            return stream.read(size).decode()
        if kind == 6:
            return read()
        keys = iter(read, ...) if indefinite else (read() for _ in range(size))
        return list(keys) if kind == 4 else {key: read() for key in keys}

    return read()


def tables(source):
    lines = (source / "QuestieDB_Forever.toc").read_text(encoding="utf-8").splitlines()
    toc = dict(line[3:].split(": ", 1) for line in lines if line.startswith("## ") and ": " in line)
    if (toc["Version"], toc["X-BUILD-COMMIT"]) != (VERSION, COMMIT):
        raise ValueError("Wrong Forever release")

    def payload(key):
        value = toc[key]
        if value.startswith("~"):
            value = "".join(toc[f"{key}-{n+1}"] for n in range(int(value.strip("~"))))
        return base64.b64decode(value)

    def rows(kind, *fields):
        raw = payload(f"X-{kind}-IDS")
        for ident in decode(zlib.decompress(raw)):
            key = f"X-{kind}-{ident}-"
            row = decode(payload(key + "S"))
            if isinstance(row, list):
                row = dict(enumerate(row, 1))
            for field in fields:
                if row.get("p", 0) & (1 << (field - 1)):
                    row[field] = decode(payload(key + str(field)))
            yield ident, row

    return rows


def group(table, index):
    if isinstance(table, dict):
        return table.get(index) or []
    if table and index <= len(table):
        return table[index-1] or []
    return []


def csv(values):
    return ",".join(map(str, values))


def compact(values):
    """Sorted unique integers, delta encoded in unsigned 5-bit groups (ASCII 63..126)."""
    result = []
    last = 0
    for value in sorted(set(values)):
        delta, last = value - last, value
        while delta >= 32:
            result.append(chr(95 + delta % 32))
            delta //= 32
        result.append(chr(63 + delta))
    return "".join(result)


def maps(source):
    def read(name):
        return (source / "support/Forever/Zones" / name).read_text(encoding="utf-8")

    areas = {}
    for area, ui in re.findall(r"^\s*\[(\d+)\] = (\d+)", read("areaIdToUiMapId.lua"), re.M):
        areas.setdefault(int(area), int(ui))
    instances = {int(k): name for k, name in re.findall(r'^\s*\[(\d+)\] = \{"([^"]+)"', read("dungeons.lua"), re.M)}
    for k, name in re.findall(r"^\s*\[\d+\] = (\d+), -- ([^\n(]+)", read("instanceIdToAreaId.lua"), re.M):
        instances[int(k)] = name.strip()
    enum = (source / "src/corrections/enum/zones.lua").read_text(encoding="utf-8")
    aliases = read("areaIdToUiMapId.lua").split("}]]", 1)[0]
    dungeon_areas = set(map(int, re.findall(r"\[(\d+)\] = \d+, -- Referenced", aliases)))
    for name, k in re.findall(r"^\s*(\w+) = (\d+),", enum, re.M):
        if int(k) in dungeon_areas:
            instances.setdefault(int(k), name.replace("_", " ").title())

    used = {}

    def instance(area):
        used[area] = instances[area]
        return f"inst:{area}"

    def zone(area):
        if area in instances:
            return instance(area)
        if area and area > 0:
            return areas.get(area) or f"area:{area}"
        return area

    def positions(spawns):
        points, inside = defaultdict(list), set()
        for area, pairs in (spawns.items() if isinstance(spawns, dict) else enumerate(spawns or [], 1)):
            for x, y, *_ in pairs:
                if (x, y) == (-1, -1) or area in instances:
                    inside.add(area)
                elif areas.get(area) and 0 <= x <= 100 and 0 <= y <= 100:
                    points[areas[area]].append(round(10*x)*1001 + round(10*y))
        return [f"{m}:{compact(points[m])}" for m in sorted(points)], sorted(inside)

    def locations(spawns):
        world, inside = positions(spawns)
        return ";".join(world + [instance(area) for area in inside])

    def trigger(event):
        world, _ = positions(group(event, 2))
        return ";".join(world)

    return used, zone, locations, trigger


def drops(path):
    out = defaultdict(set)
    for line in path.read_text(encoding="utf-8").splitlines():
        match = re.match(r"\s*\[(\d+)\] = ([\d.{]+)", line)
        if match:
            key, value = match.groups()
            if value == "{":
                item = int(key)
            elif float(value) > 0:
                out[item].add(int(key))
    return out


def write(name, text):
    (OUT / name).write_text(text, encoding="utf-8", newline="\n")


def pack(source):
    rows = tables(source)
    instances, zone, locations, trigger = maps(source)
    client = {int(line.partition("\t")[0]) for line in (ADDON / "WowCompanion_Items/Data.lua")
              .read_text(encoding="utf-8").splitlines() if line.partition("\t")[0].isdigit()}
    extra = drops(source / "support/Forever/DropTables/classicItemDrops.lua")
    OUT.mkdir(exist_ok=True)

    starts, ends, loot = defaultdict(list), defaultdict(list), defaultdict(list)

    def actors(table, index, quest):
        for k, kind in enumerate("no", 1):
            for ident in group(table, k):
                index[kind, ident].append(quest)
        return csv(f"{kind}{v}" for k, kind in enumerate("noi", 1) for v in group(table, k))

    def objectives(table):
        targets = [f"{kind}{row[0]}" for k, kind in enumerate("noi", 1) for row in group(table, k)]
        targets.extend(f"k{v}" for row in group(table, 5) for v in row[0])
        return csv(dict.fromkeys(targets))

    def quests():
        for key, r in rows("Quest", 2, 3, 9, 10, 12, 13):
            yield (key, r.get(1, ''), r.get(5), r.get(4), zone(r.get(17)), actors(r.get(2), starts, key), actors(r.get(3), ends, key),
                   csv(r.get(13, [])), csv(r.get(12, [])), r.get(22), objectives(r.get(10)), trigger(r.get(9)))

    def items():
        records = dict(rows("Item", 2, 3, 6, 14))
        for key in client & (records.keys() | extra.keys()):
            r = records.get(key, {})
            mobs = set(r.get(2) or []) | extra.get(key, set())
            objects = r.get(3) or []
            for kind, sources in (("n", mobs), ("o", objects)):
                for ident in sources:
                    loot[kind, ident].append(key)
            fields = (compact(mobs), compact(objects),
                      compact(r.get(14) or []), compact(r.get(6) or []), r.get(5))
            if any(fields):
                yield key, *fields

    reduced = {}
    def emit(kind, records):
        reduced[kind] = {}
        lines = [f"local d = CompendiumBaseline.{kind}\n"]
        for key, *fields in sorted(records):
            value = "\t".join("" if x is None else str(x) for x in fields)
            reduced[kind][key] = value
            value = value.replace("\\", "\\\\").replace('"', '\\"')
            lines.append(f'd[{key}]="{value}"\n')
        write(f"Data_{kind}.lua", "".join(lines))
        print(kind, len(lines)-1, (OUT / f"Data_{kind}.lua").stat().st_size)

    emit("quest", quests())
    emit("item", items())

    def links(kind, key):
        return (compact(index[kind, key]) for index in (starts, ends, loot))

    emit("npc", ((k, r.get(1), r.get(4), r.get(5), r.get(6), zone(r.get(9)), locations(r.get(7)),
                  *links("n", k), r.get(13), r.get(14), r.get(15))
                 for k, r in rows("Npc", 7, 13, 14, 15)))
    emit("object", ((k, r.get(1), locations(r.get(4)), *links("o", k)) for k, r in rows("Object", 4)))
    write("Data_Init.lua", f'''CompendiumBaseline = {{
    meta = {{ source = "QuestieDB-Forever v{VERSION}", commit = "{COMMIT}", licence = "GPL-3.0", packed = "{PACKED}" }},
    quest = {{}}, npc = {{}}, object = {{}}, item = {{}}, instance = {{}}
}}
local d = CompendiumBaseline.instance
''' + "".join(f'd[{key}]="{name}"\n' for key, name in sorted(instances.items())))
    body = chunk("CompendiumBaseline", reduced)
    index = "Data_Index_" + sha256(body.encode()).hexdigest()[:16] + ".lua"
    write(index, body)
    write("Compendium_Baseline.toc", f"""## Interface: 16001
## Title: Compendium: Classic/Forever baseline
## Notes: Unverified Classic/Forever reference baseline (quests, NPCs, objects, items) used strictly as a Tier 3 fallback when your play and Forever player records lack a fact. Structured facts derived from QuestieDB-Forever v{VERSION} (GPL-3.0).
## Group: WowCompanion
## Author: structured facts: QuestieDB contributors (GPL-3.0); packed by WoW Companion

Data_Init.lua
Data_quest.lua
Data_npc.lua
Data_object.lua
Data_item.lua
{index}
""")
    for old in OUT.glob("Data_Index_*.lua"):
        if old.name != index:
            old.unlink()
    write("LICENSE-DATA.txt", f"""Structured facts reduced and repacked by WoW Companion on {PACKED}.
QuestieDB-Forever v{VERSION}, QuestieDB contributors
https://github.com/Questie/QuestieDB/tree/{COMMIT}
GPL-3.0 (see the accompanying WoW Companion LICENSE for the full terms).
Upstream LICENSE.md notes incomplete licensing consent for historical contributions.
This reference contains no addon code, quest prose or artwork from upstream.
""")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    pack(parser.parse_args().source)
