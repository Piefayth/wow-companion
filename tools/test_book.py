"""Property tests for the Compendium's rules (addon/Harvest_Checklist/Book.lua).

    python -I tools/guard.py tools/test_book.py [runs] [seed]      (needs `pip install lupa`)

They run under Lua 5.1 (as the game's). For random journals of Harvest's records (test_checklist.py's
generator, with edges, object sightings and the game's other interaction windows besides):
  1. an entry exists exactly for each creature and object a record of Harvest's named (the
     Compendium shows only what Harvest saw: nothing of a database), and each says exactly what an
     independent statement of the fold gives: the times it was first and last recorded and on each
     map, its levels' range, its classification and reactions as last read, whether it could be
     attacked, its kills, the windows it opened (the first time of each), the quests its lists
     showed (the last state of each, by the character whose list it was), its hand-ins (the first
     time of each, by character), an NPC's or an object's alike, its vendor and trainer list (the
     last whole one, else the last while none was; a list of unknown rows is no read), an object's
     openings, the gathering that opened it, a fishing catch from it (the bobber), the places it was
     opened from (one per whole thousandth), what its loot windows gave and the interaction
     windows it opened (a mailbox), the services its last gossip list's option icons offer
  2. each kind (B.KINDS, Nearby's filters: B.Holds) holds exactly the entries its statement names:
     every creature, objects only once opened, gathering independently of role, never a fishing
     bobber; "all" every entry some kind holds; B.KindOf the first kind in B.KINDS' order; B.Takes
     and B.OfferedTo say what the lists and hand-ins said
  3. B.Add says which entry it changed exactly when it folded a record of one
  4. the fold of the records as Harvest hands them over equals the fold of the same records
     written and read back (Model.lua's lines, Records.lua)
  5. B.Distance is the distance the row's words say (B.Place's near: the nearest edge of all its
     places, spots, where it moves (Sure, else Weakly) and the areas apart from every spot (B.Apart); 0 inside one), nil with no
     place or no player's place: one distance for the order and the words
  6. B.Gaps names exactly the open gaps: wares unread while a merchant window opened, lessons
     read with a filter on or a lesson hidden, a giver none of whose quest lists was read, a place
     never recorded (no map), a friendly creature with a title never spoken to (no window, list,
     offer or hand-in); never how well a place is known (its row says it) nor its drops (a count of
     kills, no visit). B.Standing the game's three reactions
  11. B.Todo names exactly what there is to do (To do's items, in B.TASKS's sections): quests to hand
     in and to take as counted, every gap (B.Gaps), a creature some character could attack none ever
     killed, a creature placed only in areas (no spot, no roaming); nothing else, drops never
  0. the generators make only records Harvest writes: Model.lua's fields and rows, and no dialog
     of a window Units.lua leaves to its own reader (a trainer's)
  7. B.Place says what a place is (the kind of the nearest of its places, an area holding a spot
     being none of its own; without the player's place a spot, else roaming, else an area) and the
     yards to the nearest one's edges
  10. an offer to a character lapses when a later whole list of the giver (gossip or greeting,
     nothing hidden) by that character lacks it; a fact newer records carry (B.FACTS: whether a
     vendor repairs, a trainer's kind) is the newest record's that carries it, in its three states
     (known yes, known no or a kind, not known: B.Fact nil), whatever list that record's rows are in
  8. B.ObjectSpots: every point within reach of its spot; a group of points joined by overlapping
     reaches that one spot holds is one object (at the centre of the circle round them), a chain
     no one spot holds several, whatever the points' order
  13. other players' claims (Claims.lua over the real data addons, addon/Compendium_EGLink and
      addon/Compendium_DropTables): every record parses; Drop Tables' item index names only mobs
      whose counts hold the item; a claim makes an unseen entry on its claims' maps, a record of Harvest's makes
      it seen with its maps Harvest's alone, a claim never adds maps to a seen entry; an unseen
      thing's kind comes from its claims, its one gap is a visit (none for a creature or an
      object), and it has no kill or walk to-do; B.Claimed says the claim's facts
  12. the search (Find.lua), for random entries' fields (words sharing prefixes, mixed case,
     apostrophes) changed and removed at random: the index kept by F.Set and F.Remove equals one
     built anew from the entries as they end (its words, their byte order, each entry's words); a
     query matches exactly the entries every one of whose words is a prefix of some word of theirs;
     every entry is found by each word of each of its fields, and by each word's every prefix; each
     match says its best field, its whole words, the text that says why (the best field's text
     matching the most query words) and whether that text is exactly the query; F.Before orders
     by best field, whole words, exactness, distance (here, then by zone, then no place), name, key
"""
import math
import os
import re
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402
import harness_checklist as tc  # noqa: E402 (the record generator, plain, to_lua)

ADDON = os.path.join(HERE, "..", "addon", "Harvest_Checklist")
FIND_FIELDS = ["name", "title", "service", "ware", "lesson", "drop", "gave", "quest", "zone"]
FIND_RANK = {"name": 1, "title": 2, "service": 3, "ware": 4, "lesson": 4, "drop": 4, "gave": 4, "quest": 5, "zone": 6}
# a vocabulary with shared prefixes, cases and apostrophes, and a UTF-8 letter
VOCAB = ["Linen", "Cloth", "Light", "Leather", "lin", "Grunt", "Grunts", "Mok'Nathal", "Mok", "Thrall", "bank", "Banker",
         "Stable", "Master", "Orgrimmar", "Durotar", "Ogre", "Og", "Silk", "silken", "Zul'jin", "Braseroé"]
MODEL = os.path.join(HERE, "..", "addon", "Harvest", "Model.lua")
MAPS = [1411, 1454]
# the dialog lines Harvest writes (Units.lua): gossip, merchant, quest, text, trainer (schema 17), and
# the game's other interaction windows by name, never one its own events read without a line;
# main() holds this to Units.lua (its OWN, and the windows its events write a line of)
WHAT = ["merchant", "gossip", "quest", "banker", "taxiNode", "binder", "text", "mailInfo", "trainer"]
UNITS = os.path.join(HERE, "..", "addon", "Harvest", "Units.lua")
GATHER = {"herb": 182, "mine": 186}


def record(rnd, npcs, objs):
    mp, npc, obj = rnd.choice(MAPS), rnd.choice(npcs), rnd.choice(objs)
    x, y = rnd.uniform(0, 1000), rnd.uniform(0, 1000)
    r = rnd.random()
    if r < 0.12:
        return {"kind": "edge", "edge": rnd.choice(["in", "out", "near"]), "npc": npc, "life": rnd.randint(1, 4),
                "map": mp, "x": round(x, 3), "y": round(y, 3), "ms": 5}
    if r < 0.18:
        return {"kind": "object", "src": "object", "id": obj, "map": mp, "x": round(x, 3), "y": round(y, 3)}
    if r < 0.26:
        src = rnd.choice(["npc", "npc", "object"])
        return {"kind": "dialog", "what": rnd.choice(WHAT), "src": src, "id": npc if src == "npc" else obj,
                "map": mp, "x": round(x, 3), "y": round(y, 3)}
    if r < 0.28:
        # a gossip list: option IDs and icons (the game's service art, Book's GOSSIP, or the plain bubble)
        src = rnd.choice(["npc", "npc", "object"])
        # (the icon the game sets in its place, override, schema 17, replaces it)
        rows = [dict({"option": rnd.randint(1, 99999), "icon": rnd.choice(ICONS)},
                     **({"override": rnd.choice(ICONS)} if rnd.random() < 0.3 else {})) for _ in range(rnd.randint(0, 3))]
        return {"kind": "gossip", "src": src, "id": npc if src == "npc" else obj, "rows": None if rnd.random() < 0.1 else rows}
    if r < 0.30:
        return {"kind": "loot", "window": rnd.choice(["herb", "mine", "chest", "fish"]), "src": "object", "id": obj, "map": mp,
                "x": round(x, 3), "y": round(y, 3), "items": {rnd.choice([2447, 765, 2770]): rnd.randint(1, 3)}}
    if r < 0.32:
        # a corpse's loot window: what it gave, or nothing (an empty window tied to its corpse,
        # schema 17), or items not known ("-": no claim it was empty)
        items = rnd.choice([{2447: 1}, {}, {}, None])
        rec = {"kind": "loot", "window": "kill", "src": "npc", "id": npc, "map": mp, "x": round(x, 3), "y": round(y, 3),
               "copper": rnd.choice([0, 0, 12])}
        if items is not None:
            rec["items"] = items
        return rec
    if r < 0.34:
        return {"kind": "unit", "via": rnd.choice(["plate", "soft"]), "npc": npc, "level": rnd.choice([None, 5, 9, 12]),
                "class": rnd.choice(["normal", "elite", "rare"]), "reaction": rnd.randint(1, 8), "them": rnd.randint(1, 8),
                "map": mp, "x": round(x, 3), "y": round(y, 3), "attack": rnd.random() < 0.4}
    rec = tc.record(rnd, mp, npc, obj)
    if rec["kind"] == "trainer" and rnd.random() < 0.7:
        rec["type"] = rnd.choice([0, 2, 3])  # C_Trainer.GetTrainerType, schema 17
    if rec["kind"] in ("vendor", "trainer", "offer") and rnd.random() < 0.15:
        rec["rows"] = None  # a list whose rows went unread: Model.lua writes "-"
    return rec


CHAR = "c1"
# Book's B.FACTS: a fact newer records carry and older ones lack, said by the newest record that
# carries it whatever list its rows are kept in; absent (not known) while none has
FACTS = {"repair": ("vendor", "repair"), "trainerType": ("trainer", "type")}
# gossip option icons: each service's art (Book.lua's GOSSIP, stated again) and the plain bubble
GOSSIP = {132050: "banker", 132051: "battleMaster", 132052: "binder", 132054: "spiritHealer", 132057: "taxiNode",
          132058: "trainer", 132060: "merchant"}
ICONS = list(GOSSIP) + [132053]


def model(recs):
    """The fold, stated again: { ("npc", id) or ("object", id): entry }."""
    out = {}

    def ent(key):
        if key not in out:
            out[key] = {"maps": {}, "windows": {}, "offers": {}, "handins": {}, "kills": 0, "opened": 0, "points": {}, "approached": {},
                        "gave": {}, "first": None, "last": None, "fish": False, "corpses": 0, "empty": 0}
        return out[key]

    def seen(e, r, t):
        e["first"] = t if e["first"] is None else min(e["first"], t)
        e["last"] = t if e["last"] is None else max(e["last"], t)
        if r.get("map"):
            e["maps"][r["map"]] = max(e["maps"].get(r["map"], t), t)

    def point(e, r, field="points"):
        if r.get("map") and r.get("x") is not None:
            pts = e[field].setdefault(r["map"], {})
            pts.setdefault((math.floor(r["x"]), math.floor(r["y"])), (r["x"], r["y"]))

    def listed(e, kind, r, t, whole):
        if r.get("rows") is None:
            return
        was = e.get(kind)
        if was and was["whole"] and not whole:
            return
        if was and t < was["time"] and (was["whole"] or not whole):
            return
        e[kind] = {"n": len(r.get("rows") or []), "whole": whole, "time": t, "reaction": r.get("reaction"), "by": CHAR}

    def fact(e, r, t):
        for name, (kind, field) in FACTS.items():
            if r["kind"] == kind and r.get(field) is not None:
                at = e.setdefault("factAt", {}).get(name)
                if at is None or t >= at:
                    e.setdefault("facts", {})[name] = r[field]
                    e["factAt"][name] = t

    for r, t in recs:
        k = r["kind"]
        if k == "unit":
            e = ent(("npc", r["npc"]))
            seen(e, r, t)
            if r.get("level"):
                lv = e.get("level")
                e["level"] = (r["level"], r["level"]) if not lv else (min(lv[0], r["level"]), max(lv[1], r["level"]))
            for f in ("class", "reaction", "them"):
                if r.get(f) is not None:
                    e[f] = r[f]
            if r.get("attack"):
                e["attack"] = True
        elif k == "edge" or (k == "vignette" and r.get("src") == "npc"):
            seen(ent(("npc", r.get("npc") or r.get("id"))), r, t)
        elif k == "dialog":
            if r["src"] == "object":
                e = ent(("object", r["id"]))
                seen(e, r, t)
                point(e, r)
                e["opened"] += 1
                if r.get("what"):
                    e["windows"].setdefault(r["what"], t)
            elif r["src"] == "npc":
                e = ent(("npc", r["id"]))
                seen(e, r, t)
                e["windows"].setdefault(r["what"], t)
        elif k in ("vendor", "trainer"):
            e = ent(("npc", r["npc"]))
            seen(e, r, t)
            listed(e, k, r, t, r.get("hid") is None and (k == "vendor" or r.get("filtered") is False))
            fact(e, r, t)
        elif k == "offer" and r["src"] in ("npc", "object"):
            e = ent((r["src"], r["id"]))
            seen(e, r, t)
            if r["src"] == "object":
                point(e, r)
            if r.get("rows") is not None:
                rd = e.setdefault("read", {})
                rd[CHAR] = max(rd.get(CHAR, t), t)
            for row in r.get("rows") or []:
                e["offers"].setdefault(row["quest"], {})[CHAR] = row.get("state") or "offer"
            if r.get("window") in ("gossip", "greeting") and r.get("rows") is not None and r.get("hid") is None:
                shown = {row["quest"] for row in r["rows"]}
                for q in list(e["offers"]):
                    if e["offers"][q].get(CHAR) == "offer" and q not in shown:
                        del e["offers"][q][CHAR]
                        if not e["offers"][q]:
                            del e["offers"][q]
        elif k == "handin" and r["src"] in ("npc", "object"):
            e = ent((r["src"], r["id"]))
            seen(e, r, t)
            if r["src"] == "object":
                point(e, r)
            # a reward window is a read of the giver's quests, as an offer line of it is
            rd = e.setdefault("read", {})
            rd[CHAR] = max(rd.get(CHAR, t), t)
            by = e["handins"].setdefault(r["quest"], {})
            by[CHAR] = min(by.get(CHAR, t), t)
        elif k == "gossip" and r.get("rows") is not None:
            e = ent((r["src"], r["id"]))
            seen(e, r, t)
            if r["src"] == "object":
                point(e, r)
            e["gossip"] = {GOSSIP[row.get("override") or row["icon"]] for row in r["rows"]
                           if (row.get("override") or row["icon"]) in GOSSIP}
        elif k == "kill":
            e = ent(("npc", r["npc"]))
            seen(e, r, t)
            e["kills"] += 1
        elif k == "loot" and r.get("src") == "npc" and r.get("window") == "kill":
            e = ent(("npc", r["id"]))
            seen(e, r, t)
            e["corpses"] += 1
            if r.get("items") is not None and not r["items"] and not r.get("copper"):
                e["empty"] += 1
        elif k in ("loot", "object") and r.get("src") == "object":
            e = ent(("object", r["id"]))
            seen(e, r, t)
            point(e, r, "points" if k == "loot" else "approached")
            if k == "loot" and r.get("window") == "fish":
                e["fish"] = True
            elif k == "loot":
                e["opened"] += 1
                if r.get("window") in GATHER:
                    e["gather"] = GATHER[r["window"]]
                for item, n in (r.get("items") or {}).items():
                    e["gave"][item] = e["gave"].get(item, 0) + n
    return out


def asdict(v):
    """A Lua table plain() made a list (its keys 1..n) as the dict it was."""
    if isinstance(v, list):
        return {i + 1: x for i, x in enumerate(v)}
    return {int(k) if not isinstance(k, str) else k: x for k, x in (v or {}).items()}


def kinds_of(key, e):
    is_npc = key[0] == "npc"
    w = set(e["windows"]) | e.get("gossip", set())
    out = set()
    service = any(x not in ("gossip", "merchant", "quest", "text", "trainer") for x in w)
    giver = bool(e["offers"] or e["handins"] or "quest" in w)
    if service and not e["fish"]:
        out.add("service")
    if giver and not e["fish"]:
        out.add("giver")
    if is_npc:
        if e.get("vendor") or "merchant" in w:
            out.add("vendor")
        if e.get("trainer") or "trainer" in w:
            out.add("trainer")
        out.add("creature")
    elif not e["fish"] and e["opened"] > 0:
        out.add("object")
        if e.get("gather"):
            out.add("gather")
    return out


def nested(v):
    """A Lua table of tables (quest -> { character -> x }) as dicts."""
    return {q: asdict(by) for q, by in asdict(v).items()}


def shape_near(shape, x, y):
    """The nearest and farthest yards from x, y to a shape (Grid.lua's G.Shape), stated again."""
    S, near, far = shape["step"], None, None
    rows = shape["rows"]
    # plain() makes a list of a table keyed 1..n
    for j, row in (rows.items() if isinstance(rows, dict) else enumerate(rows, 1)):
        row = list(row.values()) if isinstance(row, dict) else row
        ya, yb = j * S, (j + 1) * S
        cy = max(ya, min(y, yb))
        fy = max(abs(y - ya), abs(y - yb))
        for k in range(0, len(row), 2):
            xa, xb = row[k] * S, (row[k + 1] + 1) * S
            cx = max(xa, min(x, xb))
            d = math.hypot(cx - x, cy - y)
            if near is None or d < near:
                near = d
            f = math.hypot(max(abs(x - xa), abs(x - xb)), fy)
            if far is None or f > far:
                far = f
    return near, far


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = luagame.runtime()
    lua.execute("Harvest = {}")
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    lua.execute(open(os.path.join(ADDON, "Sources.lua"), encoding="utf-8").read())
    Rec = lua.execute(open(os.path.join(ADDON, "Records.lua"), encoding="utf-8").read())
    G = lua.execute(open(os.path.join(ADDON, "Grid.lua"), encoding="utf-8").read())
    B = lua.execute(open(os.path.join(ADDON, "Book.lua"), encoding="utf-8").read())
    plain = tc.plain

    def shaped(p, lo=0):
        # an area or a patch as T.Places hands it over: its true shape (G.Shape) beside its circle;
        # here the shape of one bound, a disc (or a ring, lo > 0)
        cons = tc.to_lua(lua, [{"x": p["x"], "y": p["y"], "lo": lo, "hi": p["r"]}])
        p["shape"] = plain(G.Shape(cons, p["x"], p["y"], p["r"] + G.SHAPE))
        p["lo"] = lo
        return p
    problems = []
    # 0: the generators make only what Harvest writes (the critique's third round: a generator that
    # invented trainer dialogs hid a gap that could never fire): every field of every record is one
    # Model.lua's FIELDS (and ROWS) names, and no dialog is of a window Units.lua leaves to its own
    # reader
    units = open(UNITS, encoding="utf-8").read()
    own = set(re.findall(r"(\w+) = true", re.search(r"local OWN = \{(.*?)\}", units).group(1)))
    lined = set(re.findall(r'(?:dialog|write)\("(\w+)"', units))
    for w in WHAT:
        if w in own and w not in lined:
            problems.append("the generator writes a %s dialog, which Harvest never writes" % w)
    shape_rnd = random.Random(seed)
    for _ in range(2000):
        r = record(shape_rnd, [100, 101], [500])
        fields = set(M.Schema.FIELDS[r["kind"]].values()) if M.Schema.FIELDS[r["kind"]] else set()
        extra = set(r) - fields - {"kind", "src", "id"}
        if extra:
            problems.append("a generated %s record has fields Harvest never writes: %s" % (r["kind"], sorted(extra)))
        shape = M.Schema.ROWS[r["kind"]]
        for row in r.get("rows") or []:
            bad = set(row) - set(shape.values() if shape else [])
            if bad:
                problems.append("a generated %s row has fields Harvest never writes: %s" % (r["kind"], sorted(bad)))
                break
        if len(problems) > 5:
            break

    def check(cond, what):
        if not cond:
            problems.append(what[:1500])

    def entries(b):
        out = {}
        for side, t in (("npc", b.npcs), ("object", b.objects)):
            for k, e in t.items():
                out[(side, k)] = plain(e)
        return out

    for run in range(runs):
        if len(problems) > 10:
            break
        npcs, objs = rnd.sample(range(100, 140), rnd.randint(1, 6)), rnd.sample(range(500, 520), rnd.randint(1, 4))
        recs, t = [], 1000
        for _ in range(rnd.randint(0, 60)):
            t += rnd.randint(1, 50)
            recs.append((record(rnd, npcs, objs), t))
        b = B.Facts()
        for r, tt in recs:
            said = B.Add(b, tc.to_lua(lua, r), tt, CHAR)
            kind, ident = said if isinstance(said, tuple) else (said, None)
            # 3: an entry named exactly when a record of one was folded
            names = model([(r, tt)])
            want = next(iter(names)) if names else None
            check((kind, ident) == (want or (None, None)), "run %d: B.Add said %s %s for %s" % (run, kind, ident, r))
        got = entries(b)
        want = model(recs)
        # 1
        check(set(got) == set(want), "run %d: entries %s, want %s" % (run, sorted(got), sorted(want)))
        for key, w in want.items():
            g = got.get(key)
            if g is None:
                continue
            check(g.get("first") == w["first"] and g.get("last") == w["last"], "run %d: %s's times %s" % (run, key, g))
            check(asdict(g.get("maps")) == w["maps"], "run %d: %s's maps %s, want %s" % (run, key, g.get("maps"), w["maps"]))
            if key[0] == "npc":
                lv = g.get("level")
                check((lv and (lv["lo"], lv["hi"])) == w.get("level") or (not lv and not w.get("level")), "run %d: %s's levels %s" % (run, key, lv))
                for f in ("class", "reaction", "them"):
                    check(g.get(f) == w.get(f), "run %d: %s's %s %s, want %s" % (run, key, f, g.get(f), w.get(f)))
                check(bool(g.get("attack")) == bool(w.get("attack")), "run %d: %s's attack" % (run, key))
                check(g["kills"] == w["kills"], "run %d: %s's kills" % (run, key))
                check(g["corpses"] == w["corpses"] and g["empty"] == w["empty"],
                      "run %d: %s's corpses %s (%s empty), want %s (%s)" % (run, key, g["corpses"], g["empty"], w["corpses"], w["empty"]))
                check(asdict(g.get("windows")) == w["windows"], "run %d: %s's windows %s, want %s" % (run, key, g.get("windows"), w["windows"]))
                check(nested(g.get("offers")) == w["offers"], "run %d: %s's offers %s, want %s" % (run, key, g.get("offers"), w["offers"]))
                check(nested(g.get("handins")) == w["handins"], "run %d: %s's hand-ins" % (run, key))
                check(asdict(g.get("read")) == w.get("read", {}), "run %d: %s's quests read %s, want %s" % (run, key, g.get("read"), w.get("read")))
                stand = None if w.get("reaction") is None else "hostile" if w["reaction"] <= 3 else "neutral" if w["reaction"] == 4 else "friendly"
                check(B.Standing(b.npcs[key[1]]) == stand, "run %d: %s's standing %s, want %s" % (run, key, B.Standing(b.npcs[key[1]]), stand))
                for lk in ("vendor", "trainer"):
                    gl, wl = g.get(lk), w.get(lk)
                    check((gl is None) == (wl is None), "run %d: %s's %s %s, want %s" % (run, key, lk, gl, wl))
                    if gl and wl:
                        check(len(gl.get("rows") or []) == wl["n"] and bool(gl.get("whole")) == wl["whole"] and gl.get("time") == wl["time"]
                              and gl.get("by") == wl["by"],
                              "run %d: %s's %s %s, want %s" % (run, key, lk, gl, wl))
                # each fact in its three states: known yes, known no (or a kind's value), not known
                for name in FACTS:
                    fg, fw = B.Fact(b.npcs[key[1]], name), w.get("facts", {}).get(name)
                    check(fg == fw, "run %d: %s's fact %s %s, want %s" % (run, key, name, fg, fw))
            else:
                check(g["opened"] == w["opened"] and g.get("gather") == w.get("gather"), "run %d: %s's openings %s" % (run, key, g))
                check(bool(g.get("fish")) == w["fish"], "run %d: %s's fishing %s" % (run, key, g.get("fish")))
                check(nested(g.get("offers")) == w["offers"], "run %d: %s's offers %s, want %s" % (run, key, g.get("offers"), w["offers"]))
                check(nested(g.get("handins")) == w["handins"], "run %d: %s's hand-ins" % (run, key))
                check(asdict(g.get("gave")) == w["gave"], "run %d: %s gave %s, want %s" % (run, key, g.get("gave"), w["gave"]))
                check(asdict(g.get("windows")) == w["windows"], "run %d: %s's windows %s, want %s" % (run, key, g.get("windows"), w["windows"]))
                for field in ("points", "approached"):
                    pts = {int(m): sorted((p["x"], p["y"]) for p in (l if isinstance(l, list) else [v for k2, v in l.items() if k2 != "has"]))
                           for m, l in asdict(g.get(field)).items()}
                    check(pts == {m: sorted(v.values()) for m, v in w[field].items()}, f"run {run}: {key}'s {field} {pts}, want {w[field]}")
        # 2
        order = [k["key"] for k in plain(B.KINDS)]
        for k in order + ["all"]:
            listed = {key for key in want if B.Holds((b.npcs if key[0] == "npc" else b.objects)[key[1]], k)}
            should = {key for key, e in want.items() if (kinds_of(key, e) if k == "all" else k in kinds_of(key, e))}
            check(listed == should, "run %d: list %s holds %s, want %s" % (run, k, sorted(listed), sorted(should)))
        for key, w in want.items():
            ks = kinds_of(key, w)
            first = next((k for k in order if k in ks), None)
            got_kind = B.KindOf((b.npcs if key[0] == "npc" else b.objects)[key[1]])
            check(got_kind == first, "run %d: %s is a %s, want %s" % (run, key, got_kind, first))
        for key, w in want.items():
            e = (b.npcs if key[0] == "npc" else b.objects)[key[1]]
            for q in set(w["offers"]) | set(w["handins"]):
                takes = q in w["handins"] or any(s in ("active", "ready") for s in w["offers"].get(q, {}).values())
                check(bool(B.Takes(e, q)) == takes, "run %d: %s takes %s: %s" % (run, key, q, B.Takes(e, q)))
                offered = w["offers"].get(q, {}).get(CHAR) == "offer"
                check(bool(B.OfferedTo(e, q, CHAR)) == offered, "run %d: %s offered %s to this character" % (run, key, q))
                check(not B.OfferedTo(e, q, "someone else"), "run %d: %s offered %s to another" % (run, key, q))
        # 4: written and read back
        head = {"kind": "session", "time": 1000, "schema": tc.SCHEMA, "character": "c1"}
        text = "\n".join([M.Line(tc.to_lua(lua, head), 0)] + [M.Line(tc.to_lua(lua, r), tt - 1000) for r, tt in recs])
        back = B.Facts()
        Rec.Read(text, lambda r, tt: B.Add(back, r, tt, CHAR))
        eb = entries(back)
        diff = [(k, {f: (got[k].get(f), eb.get(k, {}).get(f)) for f in got[k] if got[k].get(f) != eb.get(k, {}).get(f)}) for k in got if eb.get(k) != got[k]]
        check(eb == got, "run %d: the fold read back differs: %s" % (run, diff[:2]))
        # 5
        px, py = rnd.uniform(0, 500), rnd.uniform(0, 500)
        placed = {"spots": [{"x": rnd.uniform(0, 500), "y": rnd.uniform(0, 500), "r": rnd.choice([0, 5])} for _ in range(rnd.randint(0, 2))],
                  "areas": [shaped({"x": rnd.uniform(0, 500), "y": rnd.uniform(0, 500), "r": rnd.uniform(12, 60)}) for _ in range(rnd.randint(0, 2))]}
        moves = None
        if rnd.random() < 0.3:
            # where it may be while it moves, as T.Places hands it over (T.Tiers): Weakly, and Sure inside
            # it or none
            parts = []
            for _ in range(rnd.randint(1, 3)):
                r = rnd.uniform(5, 40)
                parts.append(shaped({"x": rnd.uniform(0, 500), "y": rnd.uniform(0, 500), "r": r}, rnd.choice([0, r / 2])))
            placed["weak"] = plain(G.Union(tc.to_lua(lua, [p["shape"] for p in parts])))
            if rnd.random() < 0.6:
                placed["sure"] = parts[0]["shape"]
            # its words speak of Sure, else Weakly
            moves = placed.get("sure") or placed["weak"]
        # the distance the list is ordered by is the one its words say: the nearest of all its places,
        # an area whose shape reaches a spot being none of its own; one clear of every spot is
        if rnd.random() < 0.3 and placed["spots"]:
            s0 = placed["spots"][0]
            placed["areas"].append(shaped({"x": s0["x"] + 3, "y": s0["y"], "r": 20}))
        if rnd.random() < 0.3 and placed["spots"]:
            # a ring round a spot, clear of it: its own
            s0 = placed["spots"][0]
            placed["areas"].append(shaped({"x": s0["x"], "y": s0["y"], "r": 40}, 20))

        def apart(a):
            return not any(shape_near(a["shape"], s["x"], s["y"])[0] <= s["r"] for s in placed["spots"])
        own = [a for a in placed["areas"] if apart(a)]
        every = [("spot", p) for p in placed["spots"]] + ([("roams", {"shape": moves})] if moves else []) \
            + [("area", p) for p in own]

        def near_far(kind, p):
            if kind == "spot":
                d = math.hypot(p["x"] - px, p["y"] - py)
                return max(0, d - p["r"]), d + p["r"]
            n, f = shape_near(p["shape"], px, py)
            # the shape holds the bound's disc, and lies within a square's diagonal of it
            if "r" in p:
                # its bound's own distance: past its most, or short of its least (a ring's hole)
                d = math.hypot(p["x"] - px, p["y"] - py)
                ring = max(0, d - p["r"], p.get("lo", 0) - d)
                check(n <= ring + 1e-9 and n >= ring - p["shape"]["step"] * 1.5 - 1e-9,
                      "run %d: a shape's near %s against its bound's %s" % (run, n, ring))
            return n, f
        ds = [near_far(k, p)[0] for k, p in every if not placed["spots"] or k == "spot"]
        got_d = B.Distance(tc.to_lua(lua, placed), px, py)
        check((got_d is None and not ds) or (ds and abs(got_d - min(ds)) < 1e-6), "run %d: distance %s, want %s" % (run, got_d, ds))
        check(B.Distance(None, px, py) is None, "run %d: a distance with no place" % run)
        check(B.Distance(tc.to_lua(lua, placed), None, None) is None, "run %d: a distance without the player's place" % run)
        # 6
        for key, w in want.items():
            e = (b.npcs if key[0] == "npc" else b.objects)[key[1]]
            title = rnd.choice([None, "Stable Master"])
            gaps = [g["key"] for g in plain(B.Gaps(e, title)) or []]
            should = []
            if (key[0] == "npc" and title and w.get("reaction") is not None and w["reaction"] >= 5 and not w["windows"]
                    and not w.get("vendor") and not w.get("trainer") and not w["offers"] and not w["handins"]):
                should.append("talk")
            offered = set(w["windows"]) | w.get("gossip", set())
            if key[0] == "npc" and "merchant" in offered and not (w.get("vendor") and w["vendor"]["whole"]):
                should.append("sells")
            if key[0] == "npc" and (w.get("trainer") and not w["trainer"]["whole"] or not w.get("trainer") and "trainer" in offered):
                should.append("teaches")
            if not w["fish"] and (w["offers"] or w["handins"] or "quest" in w["windows"]) and not w.get("read"):
                should.append("quests")
            if not w["maps"]:
                should.append("place")
            check(gaps == should, "run %d: %s's gaps %s, want %s" % (run, key, gaps, should))
            # 11: To do's items: the gaps, and quests, a first kill and a spot
            q = {"ready": rnd.randint(0, 2), "offered": rnd.randint(0, 2)} if rnd.random() < 0.5 else None
            shape = rnd.choice(["none", "spot", "area", "roams"])
            pl = None if shape == "none" else {
                "spots": [{"x": 1, "y": 1, "r": 0}] if shape == "spot" else [],
                "areas": [shaped({"x": 5, "y": 5, "r": 20})] if shape in ("area", "spot") else [],
                **({"weak": shaped({"x": 9, "y": 9, "r": 10})["shape"]} if shape == "roams" else {})}
            play = plain(B.Todo(tc.to_lua(lua, q) if q else None)) or []
            recording = plain(B.Recording(e, title, tc.to_lua(lua, pl) if pl else None)) or []
            assert all(t["key"] in ("take", "handin") for t in play)
            todo = [(t["key"], t.get("gap")) for t in play + recording]
            should_t = []
            if q and q["ready"]:
                should_t.append(("handin", None))
            if q and q["offered"]:
                should_t.append(("take", None))
            should_t += [("visit", g) for g in should]
            if key[0] == "npc" and w.get("attack") and w["kills"] == 0:
                should_t.append(("kill", None))
            if key[0] == "npc" and shape == "area":
                should_t.append(("pin", None))
            check(todo == should_t, "run %d: %s's to do %s, want %s" % (run, key, todo, should_t))
        # 7
        RANK = {"spot": 1, "roams": 2, "area": 3}
        best = min(every, key=lambda kp: (kp[0] != "spot", near_far(*kp)[0], RANK[kp[0]])) if every else None
        kind_want = best[0] if best else None
        got_k = B.Place(tc.to_lua(lua, placed), px, py)
        got_k = tuple(got_k) if isinstance(got_k, tuple) else (got_k,)
        got_kind, got_near, got_far = (got_k + (None, None, None))[:3]
        check(got_kind == kind_want, "run %d: place %s, want %s" % (run, got_kind, kind_want))
        bare = B.Place(tc.to_lua(lua, placed), None, None)
        bare = bare[0] if isinstance(bare, tuple) else bare
        check(bare == ("spot" if placed["spots"] else "roams" if moves else "area" if own else None),
              "run %d: place without the player's %s" % (run, bare))
        if kind_want:
            n, f = near_far(*best)
            check(abs(got_near - n) < 1e-6, "run %d: place's near %s, want %s" % (run, got_near, n))
            if kind_want == "area":
                check(abs(got_far - f) < 1e-6, "run %d: area's far %s, want %s" % (run, got_far, f))

        # 8: every point within reach of a spot; a group (points joined within two reaches, by chains)
        # one spot holds is one spot, a chain no one spot holds several; the same spots whatever the
        # points' order (the audit: a chain wider than one reach stood at its first point, 11 spots)
        reach = rnd.choice([5, 11.6])
        pts = [{"x": rnd.uniform(0, 120), "y": rnd.uniform(0, 120)} for _ in range(rnd.randint(0, 40))]
        if run % 3 == 0:
            # a chain in a line, each a reach and a half from the next: no one spot holds it
            x0, y0 = rnd.uniform(0, 60), rnd.uniform(0, 60)
            pts += [{"x": x0 + 1.5 * reach * k, "y": y0} for k in range(rnd.randint(3, 6))]
        parent = list(range(len(pts)))

        def root(i):
            while parent[i] != i:
                i = parent[i]
            return i
        for i in range(len(pts)):
            for j in range(i + 1, len(pts)):
                if math.hypot(pts[i]["x"] - pts[j]["x"], pts[i]["y"] - pts[j]["y"]) <= 2 * reach:
                    parent[root(i)] = root(j)
        groups = {}
        for i in range(len(pts)):
            groups.setdefault(root(i), []).append(pts[i])

        def spots_of(ps):
            s = plain(B.ObjectSpots(tc.to_lua(lua, ps), reach)) or []
            s = list(s.values()) if isinstance(s, dict) else s
            return sorted((round(v["x"], 6), round(v["y"], 6)) for v in s)
        spots = spots_of(pts)
        for p in pts:
            check(any(math.hypot(p["x"] - x, p["y"] - y) <= reach + 1e-6 for x, y in spots),
                  "run %d: a point %.1f,%.1f within reach (%s) of no spot" % (run, p["x"], p["y"], reach))
        for g in groups.values():
            one = spots_of(g)
            held = any(all(math.hypot(p["x"] - x, p["y"] - y) <= reach + 1e-6 for p in g) for x, y in one)
            check(len(one) >= 1 and (len(one) == 1) == held,
                  "run %d: a group of %d points as %d spots, one spot holding them %s" % (run, len(g), len(one), held))
        shuffled = list(pts)
        rnd.shuffle(shuffled)
        check(spots_of(shuffled) == spots, "run %d: other spots for the same points in another order" % run)

    # 9: a trainer line from before schema 5, whose filtered counted the used filter too, is a
    # list whose wholeness is not known: a gap a visit answers, never "a filter hid some"
    for schema, want_filtered in ((4, None), (5, True)):
        b = B.Facts()
        text = "0 session time=1000 schema=%d character=c1\n5 trainer 7 1454 100 200 1 - 123/0/1/0/available" % schema
        Rec.Read(text, lambda r, tt: B.Add(b, r, tt, CHAR))
        t = b.npcs[7].trainer
        check(t is not None and t.filtered == want_filtered and not t.whole,
              "schema %d trainer read with filtered 1: filtered %s, whole %s" % (schema, t and t.filtered, t and t.whole))
        words = [g.words for g in B.Gaps(b.npcs[7]).values()]
        check(words == (["Lessons: partly read"] if want_filtered is None else ["Lessons: read filtered"]),
              "schema %d trainer's gap: %s" % (schema, words))

    # 11: when each character last opened its bank: the newest time, never a record of no time (the
    # data coverage's records carry none: math.max took a nil)
    b = B.Facts()
    for t in (20, None, 10):
        B.Add(b, tc.to_lua(lua, {"kind": "dialog", "what": "banker", "src": "npc", "id": 7}), t, CHAR)
    banked = plain(b.banked) or {}
    check(banked == {CHAR: 20}, "the bank last opened: %s, want 20" % banked)
    b = B.Facts()
    B.Add(b, tc.to_lua(lua, {"kind": "dialog", "what": "banker", "src": "npc", "id": 7}), None, CHAR)
    check(b.banked is None, "a bank opened at no known time: %s" % plain(b.banked))

    # 10: an offer lapses when a later whole list by the same character lacks it, never by a detail
    # window's list nor another character's, nor a list with a quest hidden
    for window, hid, other, lapses in (("gossip", None, False, True), ("greeting", None, False, True), ("detail", None, False, False),
                                       ("gossip", 1, False, False), ("gossip", None, True, False)):
        b = B.Facts()
        B.Add(b, tc.to_lua(lua, {"kind": "offer", "src": "npc", "id": 7, "window": "gossip", "rows": [{"quest": 11, "state": "offer"}]}), 10, CHAR)
        B.Add(b, tc.to_lua(lua, dict({"kind": "offer", "src": "npc", "id": 7, "window": window, "rows": [{"quest": 12, "state": "offer"}]},
                                     **({"hid": hid} if hid else {}))), 20, "c2" if other else CHAR)
        still = bool(B.OfferedTo(b.npcs[7], 11, CHAR))
        check(still == (not lapses), "an offer after a later %s list (hid %s, %s): still offered %s" % (window, hid, "another's" if other else "own", still))

    # 12: the search's index and rules
    Fd = lua.execute(open(os.path.join(ADDON, "Find.lua"), encoding="utf-8").read())

    def words(text):
        b = text.encode("utf-8").lower()
        return [w.decode("utf-8", "replace") for w in re.findall(rb"[0-9a-z\x80-\xff']+", b)]

    def lua_list(v):
        v = plain(v)
        return list(v.values()) if isinstance(v, dict) else (v or [])
    for run in range(max(1, runs // 3)):
        if len(problems) > 10:
            break
        ix = Fd.New()
        live = {}
        keys = ["npc:%d" % i for i in range(rnd.randint(1, 12))]
        for _ in range(rnd.randint(1, 40)):
            key = rnd.choice(keys)
            if rnd.random() < 0.2:
                Fd.Remove(ix, key)
                live.pop(key, None)
                continue
            fields = {}
            for f in rnd.sample(FIND_FIELDS, rnd.randint(0, 4)):
                fields[f] = [" ".join(rnd.sample(VOCAB, rnd.randint(1, 3))) for _ in range(rnd.randint(1, 2))]
            Fd.Set(ix, key, tc.to_lua(lua, fields))
            live[key] = fields
        fresh = Fd.New()
        for key, fields in live.items():
            Fd.Set(fresh, key, tc.to_lua(lua, fields))
        kept = (plain(ix.words), lua_list(ix.sorted), {k: plain(e.has) for k, e in ix.entries.items()})
        anew = (plain(fresh.words), lua_list(fresh.sorted), {k: plain(e.has) for k, e in fresh.entries.items()})
        check(kept == anew, "find run %d: the index kept differs from one built anew" % run)
        allw = sorted({w for fields in live.values() for ts in fields.values() for t in ts for w in words(t)}, key=lambda w: w.encode("utf-8"))
        check(lua_list(ix.sorted) == allw, "find run %d: the words' order %s, want %s" % (run, lua_list(ix.sorted)[:8], allw[:8]))

        def entry_texts(fields):
            return [(f, t, words(t)) for f in FIND_FIELDS for t in fields.get(f, []) if words(t)]

        def expect(query):
            qs = words(query)
            out = {}
            if not qs:
                return out
            for key, fields in live.items():
                texts = entry_texts(fields)
                if not all(any(w.startswith(q) for _, _, ws in texts for w in ws) for q in qs):
                    continue
                best = None
                for f, t, ws in texts:
                    n = sum(1 for q in qs if any(w.startswith(q) for w in ws))
                    if n and (best is None or FIND_RANK[f] < best[0] or (FIND_RANK[f] == best[0] and n > best[3])):
                        best = (FIND_RANK[f], f, t, n, ws)
                whole = sum(1 for q in qs if any(w == q for _, _, ws in texts for w in ws))
                out[key] = {"best": best[0], "field": best[1], "why": best[2], "whole": whole, "exact": " ".join(best[4]) == " ".join(qs)}
            return out

        def got(query):
            return {h["key"]: {k: h[k] for k in ("best", "field", "why", "whole", "exact")} for h in lua_list(Fd.Query(ix, query))}
        queries = []
        for key, fields in live.items():
            for _, t, ws in entry_texts(fields):
                for w in ws:
                    queries.append((key, w))
                    queries.append((key, w[:rnd.randint(1, len(w))]))
        for key, q in queries[:60]:
            hits = got(q)
            check(key in hits, "find run %d: %s not found by %r" % (run, key, q))
        for _ in range(25):
            pool = [w for ws in ([words(v) for v in VOCAB]) for w in ws]
            q = " ".join(rnd.choice(pool)[:rnd.randint(1, 4)] for _ in range(rnd.randint(1, 3)))
            if rnd.random() < 0.2:
                q = q.upper() + " "
            check(got(q) == expect(q), "find run %d: %r matched %s, want %s" % (run, q, got(q), expect(q)))
        check(got("  ") == {}, "find run %d: a query of no words matched" % run)
        # F.Before: the order of random hits
        hits = []
        for i in range(rnd.randint(2, 12)):
            h = {"key": "k%d" % i, "best": rnd.randint(1, 3), "whole": rnd.randint(0, 2), "exact": rnd.random() < 0.3,
                 "name": rnd.choice(["Grunt", "Thrall", "Ogre"])}
            where = rnd.random()
            if where < 0.5:
                h["dist"] = rnd.choice([0, 5.5, 40, 40])
            elif where < 0.8:
                h["away"] = rnd.choice(["Durotar", "Orgrimmar", "Barrens"])
            hits.append(h)
        lua_hits = lua.table_from([tc.to_lua(lua, h) for h in hits])
        lua.globals().FIND_SORTED = lua_hits
        lua.execute("table.sort(FIND_SORTED, HarvestChecklist.Find.Before)")
        order = [h["key"] for h in lua_list(lua.globals().FIND_SORTED)]

        def rank(h):
            place = (0, h["dist"], "") if "dist" in h else (1, 0, h["away"].encode()) if "away" in h else (2, 0, b"")
            return (h["best"], -h["whole"], 0 if h["exact"] else 1, place[0], place[1], place[2], h["name"].encode(), h["key"].encode())
        want_order = [h["key"] for h in sorted(hits, key=rank)]
        check(order == want_order, "find run %d: F.Before ordered %s, want %s" % (run, order, want_order))

    # 13: other players' claims, over the real data addon
    data = os.path.join(HERE, "..", "addon", "Compendium_EGLink")
    if os.path.exists(os.path.join(data, "Compendium_EGLink.toc")):
        import time
        load_ms = {}
        for name in ("Compendium_EGLink", "Compendium_DropTables"):
            folder = os.path.join(HERE, "..", "addon", name)
            files = [l.strip() for l in open(os.path.join(folder, name + ".toc"), encoding="utf-8") if l.strip().endswith(".lua")]
            t0 = time.perf_counter()
            for f in files:
                lua.execute(open(os.path.join(folder, f), encoding="utf-8").read())
            load_ms[name] = (time.perf_counter() - t0) * 1000
        lua.execute(open(os.path.join(ADDON, "Sources.lua"), encoding="utf-8").read())
        Cl = lua.execute(open(os.path.join(ADDON, "Claims.lua"), encoding="utf-8").read())
        ids = {k: lua_list(Cl.Ids(k)) for k in ("npc", "object")}
        t0 = time.perf_counter()
        bad = [i for i in ids["npc"] if Cl.Npc(i) is None] + [i for i in ids["object"] if Cl.Object(i) is None]
        parse_ms = (time.perf_counter() - t0) * 1000
        check(not bad, "claims: %d records parse to nothing: %s" % (len(bad), bad[:5]))
        d = lua.globals().CompendiumEGLink
        for kind, get in (("vendor", Cl.Vendor), ("trainer", Cl.Trainer), ("quest", Cl.Quest)):
            ks = list(plain(d[kind]).keys())
            check(all(get(k) is not None for k in ks), "claims: a %s record parses to nothing" % kind)
        lk = list(plain(d.loot).keys())
        check(all(Cl.Loot(k) is not None for k in lk), "claims: a loot record parses to nothing")
        # the indexes the pack derives, each against the records it was derived from: an item's
        # vendors and loot sources hold it, a quest's givers and takers name it, a node's routes
        # start there and their masters stand at their nodes
        vend, loots = plain(d.vendor), plain(d.loot)
        wrong_items = 0
        for it in list(plain(d.item).keys())[:400]:
            ci = Cl.Item(it)
            for npc in lua_list(ci.vendors):
                rows = lua_list(Cl.Vendor(npc).rows)
                if not any(r.get("item") == it for r in rows):
                    wrong_items += 1
            for key in lua_list(ci.loot):
                if not any(x.get("item") == it for x in lua_list(Cl.Loot(key)["items"])):
                    wrong_items += 1
        check(wrong_items == 0, "claims: %d item index entries name a source that lacks the item" % wrong_items)
        wrong_q = 0
        for q in list(plain(d.quest).keys())[:600]:
            c = Cl.Quest(q)
            for t in lua_list(c.givers):
                n = Cl.Npc(t["npc"]) if t.get("npc") else Cl.Object(t["object"])
                if n is None or q not in plain(n.offers):
                    wrong_q += 1
            for t in lua_list(c.enders):
                n = Cl.Npc(t["npc"]) if t.get("npc") else Cl.Object(t["object"])
                if n is None or q not in plain(n.takes):
                    wrong_q += 1
            for o in lua_list(c.objectives):
                if o.get("kind") in ("monster", "item") and not o.get("id"):
                    wrong_q += 1
        check(wrong_q == 0, "claims: %d quests' givers, takers or objectives disagree with their records" % wrong_q)
        flights = plain(d.flight)
        wrong_r, routes = 0, 0
        for node in list(plain(d.route).keys()):
            for r in lua_list(Cl.Routes(node)):
                routes += 1
                hops = r.get("hops") or {}
                hops = list(hops.values()) if isinstance(hops, dict) else list(hops)
                if hops and (hops[0] != node or hops[-1] != r.get("to")):
                    wrong_r += 1
        for npc, node in flights.items():
            if Cl.Master(int(node)) is None:
                wrong_r += 1
        check(routes > 0 and wrong_r == 0, "claims: %d routes, %d disagree with their nodes or masters" % (routes, wrong_r))
        src = Cl.Source(1, "vendors")
        check(src is not None and src.link.startswith("https://github.com/JIVESCORP/eg-link-output-wowf/blob/"), "claims: a source's link %s" % (src and src.link))
        dt = lua.globals().CompendiumDropTables
        check(len(lua_list(Cl.CREDITS())) == 2 + len(lua_list(dt.imports)), "claims: a credit for each source and Drop Tables' imports")
        t0 = time.perf_counter()
        mobs = list(plain(dt.mob).keys())
        check(all(Cl.Drops(i) is not None for i in mobs), "claims: a Drop Tables record parses to nothing")
        dt_ms = (time.perf_counter() - t0) * 1000
        wrong_dt = 0
        for it in list(plain(dt.item).keys())[:600]:
            ci = Cl.Item(it)
            for field, items in (("dropped", "items"), ("skinned", "skins")):
                for npc in lua_list(ci[field]):
                    if not any(x.get("item") == it for x in lua_list(Cl.Drops(npc)[items])):
                        wrong_dt += 1
        check(wrong_dt == 0, "claims: %d Drop Tables index entries name a mob whose counts lack the item" % wrong_dt)
        def keyset(v):
            v = plain(v)
            return set(v.keys()) if isinstance(v, dict) else set(range(1, len(v or []) + 1))
        import harness_compendium
        world, _ = harness_compendium.setup(1, chunks=[], packs=True)
        world.execute("""
            HarvestChecklist.Game.MapInfo=function(m) return {mapID=m,mapType=3} end
            -- Publish the empty cut before delivering live records.
            HarvestChecklist.Read()
            for i=1,10 do if HarvestChecklist.Ready() then break end TICK(.05,true) end
            assert(HarvestChecklist.Ready())
        """)
        checklist = world.globals().HarvestChecklist
        store, joined = checklist.BookStore, checklist.Book
        unseen = list(ids["npc"])
        for run in range(max(1, runs // 10)):
            sample = rnd.sample(unseen, 20)
            for i in sample:
                c = checklist.Claims.Npc(i)
                e = store.applyClaim("npc", i, c)
                maps = set()
                for pts in (c.points, c.died, c.near, c.drops and c.drops.maps, c.drops and c.drops.cells):
                    maps |= keyset(pts)
                check(e.unseen and keyset(e.maps) == maps, "claims run %d: npc %d unseen %s maps %s, want %s" % (run, i, e.unseen, plain(e.maps), maps))
                kind = joined.KindOf(e)
                gaps = [g["key"] for g in lua_list(joined.Gaps(e))]
                want = [] if kind in (None, "creature", "object") else ["unseen"]
                check(gaps == want, "claims run %d: npc %d (%s) gaps %s, want %s" % (run, i, kind, gaps, want))
                todo = [t["key"] for t in lua_list(joined.Recording(e, None, None))]
                check(not ({"kill", "pin"} & set(todo)), "claims run %d: unseen npc %d to-dos %s" % (run, i, todo))
                if "merchant" in keyset(c.windows):
                    check(kind == "vendor", "claims run %d: npc %d with a claimed shop is %s" % (run, i, kind))
                check(joined.Claimed(e, "repair") == c.repairs, "claims run %d: npc %d repair %s, claim %s" % (run, i, joined.Claimed(e, "repair"), c.repairs))
            # A personal record adds a zone without erasing earlier evidence.
            i = sample[0]
            union = keyset(store.catalogue.npcs[i].maps) | {99999}
            unseen.remove(i)
            store.onRecord(tc.to_lua(world, {"kind": "unit", "npc": i, "map": 99999, "x": 500, "y": 500, "level": 3}), 10, CHAR)
            e = store.catalogue.npcs[i]
            check(not e.unseen and keyset(e.maps) == union, "claims run %d: npc %d after a record: unseen %s maps %s" % (run, i, e.unseen, plain(e.maps)))
            store.applyClaim("npc", i, checklist.Claims.Npc(i))
            check(keyset(e.maps) == union, "claims run %d: rejoining changed map membership: %s" % (run, plain(e.maps)))
        # G.Discs (an unseen creature's ground: within r of where other players' kills stood): every
        # point within r of a point is in it, and none of its squares lies wholly beyond r of all
        for run in range(max(1, runs // 10)):
            pts = [{"x": rnd.uniform(0, 300), "y": rnd.uniform(0, 300)} for _ in range(rnd.randint(1, 12))]
            r = rnd.choice([5.0, 12.5, 42.3])
            sh = G.Discs(tc.to_lua(lua, pts), r)
            for _ in range(200):
                p0 = rnd.choice(pts)
                a, d = rnd.uniform(0, 2 * math.pi), r * math.sqrt(rnd.random()) * 0.999
                x, y = p0["x"] + d * math.cos(a), p0["y"] + d * math.sin(a)
                check(G.InShape(sh, x, y), "discs run %d: %.1f,%.1f within %.1f of a point, not in the shape" % (run, x, y, r))
            S = float(G.SHAPE)
            rows = plain(sh.rows)
            for j, row in (rows.items() if isinstance(rows, dict) else enumerate(rows, 1)):
                row = list(row.values()) if isinstance(row, dict) else row
                for k in range(0, len(row), 2):
                    for c in (row[k], row[k + 1]):
                        cx, cy = (c + 0.5) * S, (j + 0.5) * S
                        near = min(math.hypot(cx - p0["x"], cy - p0["y"]) for p0 in pts)
                        check(near <= r + S * 0.75, "discs run %d: square %d,%d %.1f yd from every point, r %.1f" % (run, c, j, near, r))
        print("claims: %d creatures, %d objects; EG Link's addon read in %.0f ms, Drop Tables' in %.0f ms; every record parsed in %.0f ms, Drop Tables' %d mobs in %.0f ms (Lua 5.1, lupa)"
              % (len(ids["npc"]), len(ids["object"]), load_ms["Compendium_EGLink"], load_ms["Compendium_DropTables"], parse_ms, len(mobs), dt_ms))

    print("%d runs, seed %d: %s" % (runs, seed, "ok" if not problems else "%d problems" % len(problems)))
    for p in problems:
        print(" ", p)
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
