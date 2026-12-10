"""The client's WDB cache files, read only: what this client has been told by the server.

    python -I tools/guard.py tools/wdb.py              each file: its build, locale and how many records
    python -I tools/guard.py tools/wdb.py <file> [n]   one file's records (creature, gameobject, quest, npc,
                                        pagetext), the newest n (default all): creatures and
                                        objects decoded, the others as ID and length

Each file (Cache\\WDB\\<locale>\\<kind>cache.wdb) is a 24-byte header, then records
until an ID of 0 or the end:
    header: magic (4, the kind's name backwards: "BOMW" creatures, "BOGW" objects,
            "TSQW" quests, "CPNW" npc text, "XTPW" page text, "NTPW" petitions),
            build (u32), locale (4, backwards), a size the client keeps (u32), version (u32), 0 (u32)
    record: ID (u32), payload length (u32), payload; the last is ID 0, length 0
A record is the server's answer to the client's query for that ID: a creature or object
seen, a quest's text read. Gameobject payloads begin type (u32), display ID (u32), name
(zero-ended); the rest is not read here.

A creature's payload (build 71139, version 4: every one of this install's 3,321 decodes to
its exact length, 2026-12-02) begins with bits, high bit first: its title's length + 1
(11 bits, 0 for none: "General Goods", "Wind Rider Master", a trainer's), the alternative
title's (11), the cursor name's (6), one flag, then four names' and four alternative names'
lengths + 1 (11 each); the byte after them starts the names, zero-ended. Then, little-endian:
flags (2 u32), a u32, type (u8: CreatureType), family (i32: CreatureFamily), classification
(u8: 0 normal, 1 elite, 2 rare elite, 3 boss, 4 rare), pet spells (i32), a u32, displays
(u32 n, float total, n x (display ID u32, scale float, chance float)), health and power
multipliers (floats), quest items (u32 n) and currencies (u32 m), eight i32s (retail's
movement, health scaling, expansion, vignette, unit class, difficulty, widget set, widget
condition; unchecked), then the title, alternative title and cursor name (zero-ended), then
n quest item IDs and m currency IDs (i32). The two unnamed u32s are 0 in every record.

The files are rewritten when the game closes (measured 2026-12-01: unchanged while it ran,
data-harvest plan m12).
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402

# the client's own locale folder (one per language installed; the newest written)
_wdb = os.path.join(game.need(), "Cache", "WDB")
_locales = [os.path.join(_wdb, name) for name in os.listdir(_wdb)] if os.path.isdir(_wdb) else []
WDB = max(_locales, key=os.path.getmtime) if _locales else os.path.join(_wdb, "enUS")
KINDS = {"BOMW": "creature", "BOGW": "gameobject", "TSQW": "quest", "CPNW": "npc text", "XTPW": "page text", "NTPW": "petition"}


def read(path):
    """(header dict, [(id, payload bytes)]), and the bytes left unread at the end."""
    data = open(path, "rb").read()
    magic, build, locale, size, version, zero = struct.unpack_from("<4sI4sIII", data, 0)
    head = {"kind": KINDS.get(magic.decode("ascii", "replace"), magic), "build": build,
            "locale": locale.decode("ascii", "replace")[::-1], "size": size, "version": version}
    out, at = [], 24
    while at + 8 <= len(data):
        rid, n = struct.unpack_from("<II", data, at)
        if rid == 0:
            break
        out.append((rid, data[at + 8:at + 8 + n]))
        at += 8 + n
    return head, out, len(data) - at


def gameobject(payload):
    kind, display = struct.unpack_from("<II", payload, 0)
    end = payload.index(b"\0", 8)
    return kind, display, payload[8:end].decode("utf-8", "replace")


def _bits(data, widths):
    """Unsigned fields of these widths, high bit first; and the byte after them."""
    out, at = [], 0
    for w in widths:
        v = 0
        for _ in range(w):
            v = (v << 1) | ((data[at >> 3] >> (7 - (at & 7))) & 1)
            at += 1
        out.append(v)
    return out, (at + 7) >> 3


def creature(payload):
    """A creature record as a dict (name, title, type, family, classification, health,
    quest_items); ValueError when it does not decode to its own length."""
    lengths, at = _bits(payload, [11, 11, 6, 1] + [11] * 8)
    title, alt, cursor = lengths[:3]

    def text(n):
        nonlocal at
        if not n:
            return ""
        if payload[at + n - 1] != 0:
            raise ValueError("a string not zero-ended at %d" % (at + n - 1))
        at += n
        return payload[at - n:at - 1].decode("utf-8", "replace")

    names = [text(n) for n in lengths[4:]]
    kind, family, rank = payload[at + 12], struct.unpack_from("<i", payload, at + 13)[0], payload[at + 17]
    displays = struct.unpack_from("<I", payload, at + 26)[0]
    at += 34 + 12 * displays
    health, _, items, currencies = struct.unpack_from("<ffII", payload, at)
    at += 16 + 4 * 8
    rec = {"name": names[0], "title": text(title), "type": kind, "family": family, "classification": rank,
           "health": health}
    text(alt)
    text(cursor)
    rec["quest_items"] = list(struct.unpack_from("<%di" % items, payload, at))
    if at + 4 * (items + currencies) != len(payload):
        raise ValueError("%d bytes left over" % (len(payload) - at - 4 * (items + currencies)))
    return rec


def main():
    args = sys.argv[1:]
    if not args:
        for name in sorted(os.listdir(WDB)):
            head, recs, left = read(os.path.join(WDB, name))
            decoded = ""
            if head["kind"] == "creature":
                titled = undecoded = 0
                for _, payload in recs:
                    try:
                        titled += bool(creature(payload)["title"])
                    except (ValueError, IndexError, struct.error):
                        undecoded += 1
                decoded = " (%d decoded, %d with a title, %d not decoded)" % (len(recs) - undecoded, titled, undecoded)
            print("%-22s %-10s build %d %s version %d: %d records%s%s" % (
                name, head["kind"], head["build"], head["locale"], head["version"], len(recs), decoded,
                "" if left == 8 else ", %d bytes after the last unread" % left))
        return
    head, recs, _ = read(os.path.join(WDB, args[0] if args[0].endswith(".wdb") else args[0] + ".wdb"))
    for rid, payload in recs[-int(args[1]):] if len(args) > 1 else recs:
        if head["kind"] == "gameobject":
            print("%d type %d display %d %s" % ((rid,) + gameobject(payload)))
        elif head["kind"] == "creature":
            try:
                c = creature(payload)
            except (ValueError, IndexError, struct.error) as e:
                print(rid, len(payload), "not decoded:", e)
                continue
            print("%d type %d family %d class %d health x%g %s%s%s" % (
                rid, c["type"], c["family"], c["classification"], c["health"], c["name"],
                " <%s>" % c["title"] if c["title"] else "",
                " quest items " + ",".join(map(str, c["quest_items"])) if c["quest_items"] else ""))
        else:
            print(rid, len(payload))


if __name__ == "__main__":
    main()
