"""Look up a Forever item: what the client knows and, separately, what players have seen.

    python -I tools/guard.py tools/items.py <item id | name> ...   each item's state, fields and where they came from
    python -I tools/guard.py tools/items.py bake                   rebuild separate availability evidence from saved observations
    python -I tools/guard.py tools/items.py summary                counts per state
    python -I tools/guard.py tools/items.py list <state>           every item ID in a state, one per line
    python -I tools/guard.py tools/items.py pack                   the game's answer packed: addon/WowCompanion_Items,
                                                    every named item's name, quality and the level it
                                                    needs (WowCompanionItems.Get), so our addons name
                                                    an item at once instead of asking the server

The public Python queries come from itemdb, also used directly by the data readers.
"""
import collections
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from itemdb import (Item, availability, described, effects, every, get, name, named, pack,
                    provenance, resolve, source, state)


def main(argv):
    if argv == ["bake"]:
        from item_availability import bake
        return bake()
    if argv[:1] == ["pack"]:
        return pack()
    rows, src = every(), source()
    head = "%s; probe %s" % (described(src), "done " + src["probe_done"] if src["probe_done"]
                             else "not finished or not run")
    if not argv or argv[0] == "summary":
        print(head)
        for st, n in collections.Counter(r.state for r in rows.values()).most_common():
            print("%-16s %d" % (st, n))
        return
    if argv[0] == "list":
        for i in sorted(k for k, r in rows.items() if r.state == argv[1]):
            print(i)
        return
    print(head)
    for q in argv:
        hits = [int(q)] if q.isdigit() else named(q)
        if not hits:
            print("%s: no item by that name in the client's tables or the cache" % q)
        for i in hits:
            it = rows.get(i)
            if not it:
                print("%d: definition unknown" % i)
            else:
                print("%d %s: %s (%s)" % (i, it.name or "?", it.state, it.why))
            evidence, at = availability(i)
            print("    availability (%s): %s" % (at, "; ".join(f"{k}: {v}" for k, v in evidence.items())))
            if not it:
                continue
            details = ["%s %s" % (f, getattr(it, f)) for f in Item._fields[3:-2] if getattr(it, f) is not None]
            details.append({"server": "name from the server", "client": "name from the client table"}.get(it.name_from, "name unknown"))
            print("    " + "; ".join(details))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    main(sys.argv[1:])
