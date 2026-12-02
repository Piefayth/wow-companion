"""The client's WDB cache files, read only: what this client has been told by the server.

    python -I tools/wdb.py              each file: its build, locale and how many records
    python -I tools/wdb.py <file> [n]   one file's record IDs (creature, gameobject, quest,
                                        npc, pagetext), the newest n (default all)

Each file (Cache\\WDB\\<locale>\\<kind>cache.wdb) is a 24-byte header, then records
until an ID of 0 or the end:
    header: magic (4, the kind's name backwards: "BOMW" creatures, "BOGW" objects,
            "TSQW" quests, "CPNW" npc text, "XTPW" page text, "NTPW" petitions),
            build (u32), locale (4, backwards), a size the client keeps (u32), version (u32), 0 (u32)
    record: ID (u32), payload length (u32), payload; the last is ID 0, length 0
A record is the server's answer to the client's query for that ID: a creature or object
seen, a quest's text read. Gameobject payloads begin type (u32), display ID (u32), name
(zero-ended); the rest is not read here. The files are rewritten when the game closes
(measured 2026-12-01: unchanged while it ran, data-harvest plan m12).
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


def main():
    args = sys.argv[1:]
    if not args:
        for name in sorted(os.listdir(WDB)):
            head, recs, left = read(os.path.join(WDB, name))
            print("%-22s %-10s build %d %s version %d: %d records%s" % (
                name, head["kind"], head["build"], head["locale"], head["version"], len(recs),
                "" if left == 8 else ", %d bytes after the last unread" % left))
        return
    head, recs, _ = read(os.path.join(WDB, args[0] if args[0].endswith(".wdb") else args[0] + ".wdb"))
    for rid, payload in recs[-int(args[1]):] if len(args) > 1 else recs:
        if head["kind"] == "gameobject":
            print("%d type %d display %d %s" % ((rid,) + gameobject(payload)))
        else:
            print(rid, len(payload))


if __name__ == "__main__":
    main()
