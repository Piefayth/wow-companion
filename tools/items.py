"""Look up a Forever item: what the client knows and, separately, what players have seen.

    python -I tools/guard.py tools/items.py [--] <item id | name> ...       state, stats, damage, set, effects, provenance,
                                                                            the quests asking for it and rewarding it
    python -I tools/guard.py tools/items.py compare <cur...> -- <prop...>   compare 1+ worn items vs 1+ candidate items with deltas
    python -I tools/guard.py tools/items.py bake                            rebuild separate availability evidence from saved observations
    python -I tools/guard.py tools/items.py summary                         counts per state
    python -I tools/guard.py tools/items.py list <state>                    every item ID in a state, one per line
    python -I tools/guard.py tools/items.py pack                            the game's answer packed: addon/WowCompanion_Items,
                                                                            every named item's name, quality and the level it
                                                                            needs (WowCompanionItems.Get), so our addons name
                                                                            an item at once instead of asking the server

The public Python queries come from itemdb, also used directly by the data readers.
"""
import collections
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from itemdb import (Item, availability, compare, described, effects, every, get, item_effects,
                    item_set, name, named, pack, provenance, resolve, source, state, stats)

_BASIC_FIELDS = ("quality", "level", "required_level", "inventory", "sell", "buy", "stack",
                 "bonding", "skill", "skill_rank", "cls", "sub", "icon")


def _signed(n):
    return ("+%d" % n) if n > 0 else str(n)


def _format_gear_lines(st):
    lines = []
    if st["armor"] is not None:
        if st["bonus_armor"]:
            lines.append("    armor: %d (%d base + %d bonus)" % (st["armor"], st["base_armor"] or 0, st["bonus_armor"]))
        else:
            lines.append("    armor: %d" % st["armor"])
    if st["damage"]:
        d = st["damage"]
        tag = " [caster-flagged: verify live tooltip]" if d["caster_flagged"] else ""
        lines.append("    weapon: %d-%d damage, speed %.2fs (%.2f dps)%s" % (d["min"], d["max"], d["speed"], d["dps"], tag))
    elif st["delay_ms"]:
        lines.append("    speed: %.2fs" % (st["delay_ms"] / 1000.0))
    if st["stats"]:
        lines.append("    stats: " + ", ".join("%s %s" % (_signed(v), k) for k, v in st["stats"].items()))
    if st["resistances"]:
        lines.append("    resistances: " + ", ".join("%s %s" % (_signed(v), k) for k, v in st["resistances"].items()))
    if st["effects"]:
        eff = []
        for e in st["effects"]:
            cd = (", %gs cd" % (e["cooldown_ms"] / 1000.0)) if e["cooldown_ms"] else ""
            eff.append("%s: %s (spell %d%s)" % (e["trigger_name"], e["spell_name"], e["spell_id"], cd))
        lines.append("    effects: " + "; ".join(eff))
    if st["set"]:
        s = st["set"]
        members = ", ".join("%s (%d)" % (name(m) or "?", m) for m in s["items"])
        lines.append("    set: %s (id %d) [%s]" % (s["name"], s["id"], members))
        if s["bonuses"]:
            lines.append("    set bonuses: " + "; ".join("(%d) %s (spell %d)" % (b["threshold"], b["spell_name"], b["spell_id"])
                                                         for b in s["bonuses"]))
    if st["sockets"]:
        lines.append("    sockets: %s" % ", ".join(str(x) for x in st["sockets"]))
    if st["description"]:
        lines.append("    description: %s" % st["description"])
    return lines


def _quests(i):
    """The quests other players recorded asking for item i (an objective) and giving it (a reward), as the
    Compendium's item page reads them (Claims.QuestsAsking, Claims.Item): an objective is never a reward."""
    import compendium
    cl = compendium.catalogue("quest", "item").Claims

    def named(q):
        row = cl.Quest(q)
        return "%d %s" % (q, row.title if row and row.title else "(title unknown)")
    asking = ["%s (x%d)" % (named(a.quest), a.amount) for a in cl.QuestsAsking(i).values()]
    claim = cl.Item(i)
    giving = [named(q) for q in (claim.rewards.values() if claim else [])]
    return "quests (EG Link): asked for by %s; rewarded by %s" % (", ".join(asking) or "none recorded",
                                                                 ", ".join(giving) or "none recorded")


def _resolve_one(token):
    if token.isdigit():
        return int(token)
    hits = named(token)
    if len(hits) == 1:
        return hits[0]
    if not hits:
        sys.exit("no item named %r in the client's tables or cache" % token)
    sys.exit("ambiguous item %r: %s" % (token, ", ".join("%d (%s)" % (i, name(i)) for i in hits[:5])))


def _run_compare(args, head):
    if "--" in args:
        cut = args.index("--")
        cur_tokens, prop_tokens = args[:cut], args[cut + 1:]
    elif len(args) == 2:
        cur_tokens, prop_tokens = [args[0]], [args[1]]
    else:
        sys.exit("usage: items.py compare <current...> -- <proposed...>")
    if not prop_tokens:
        sys.exit("usage: items.py compare <current...> -- <proposed...>")
    cur_ids = [_resolve_one(t) for t in cur_tokens]
    prop_ids = [_resolve_one(t) for t in prop_tokens]
    cmp = compare(cur_ids, prop_ids)
    print(head)
    for title, side in (("Current", cmp["current"]), ("Proposed", cmp["proposed"])):
        names = ", ".join("%d %s" % (x["item_id"], x.get("name") or "?") for x in side["items"]) or "(empty)"
        print("%s: %s" % (title, names))
        for x in side["items"]:
            if x.get("missing"):
                print("    %d: definition unknown" % x["item_id"])
                continue
            print("  [%d %s] (%s)" % (x["item_id"], x["name"] or "?", x["source"]))
            for ln in _format_gear_lines(x):
                print("  " + ln)
    print("Deltas (Proposed - Current):")
    d = cmp["deltas"]
    if d["armor"] is not None:
        print("    Armor: %s (%s -> %s)" % (_signed(d["armor"]), cmp["current"]["armor"] or 0, cmp["proposed"]["armor"] or 0))
    for k, v in d["stats"].items():
        print("    %s: %s (%d -> %d)" % (k, _signed(v), cmp["current"]["stats"].get(k, 0), cmp["proposed"]["stats"].get(k, 0)))
    for k, v in d["resistances"].items():
        print("    %s: %s (%d -> %d)" % (k, _signed(v), cmp["current"]["resistances"].get(k, 0), cmp["proposed"]["resistances"].get(k, 0)))
    if d["set_bonuses_gained"]:
        print("    Set bonuses gained: " + "; ".join("%s (%d) %s (spell %d)" % (b["set_name"], b["threshold"], b["spell_name"], b["spell_id"])
                                                     for b in d["set_bonuses_gained"]))
    if d["set_bonuses_lost"]:
        print("    Set bonuses lost: " + "; ".join("%s (%d) %s (spell %d)" % (b["set_name"], b["threshold"], b["spell_name"], b["spell_id"])
                                                   for b in d["set_bonuses_lost"]))
    for lim in cmp["limits"]:
        print("    limit: %s" % lim)


def main(argv):
    if argv == ["bake"]:
        from item_availability import bake
        return bake()
    if argv[:1] == ["pack"]:
        return pack()
    rows, src = every(), source()
    casc_note = "; CASC %s (%d tables)" % (src["casc_version"], src.get("casc_tables", 0)) if src.get("casc_version") else ""
    head = "%s%s; probe %s" % (described(src), casc_note, "done " + src["probe_done"] if src["probe_done"]
                                else "not finished or not run")
    if argv[:1] == ["compare"]:
        return _run_compare(argv[1:], head)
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
    for q in argv[1:] if argv[0] == "--" else argv:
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
            print("    " + _quests(i))
            if not it:
                continue
            details = ["%s %s" % (f, getattr(it, f)) for f in _BASIC_FIELDS if getattr(it, f) is not None]
            details.append({"server": "name from the server", "client": "name from the client table"}.get(it.name_from, "name unknown"))
            print("    " + "; ".join(details))
            st = stats(i, it=it)
            if st:
                gear_lines = _format_gear_lines(st)
                for ln in gear_lines:
                    print(ln)
                if gear_lines:
                    for lim in st["limits"]:
                        print("    limit: %s" % lim)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    main(sys.argv[1:])
