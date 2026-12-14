"""Property tests for Harvest's model (addon/Harvest/Model.lua) and its reader (tools/harvest.py).

    python -I tools/guard.py tools/test_harvest.py [runs] [seed]      (needs `pip install lupa`)

The model runs under Lua 5.1 (LuaJIT, as the game's). A simulated world plays what the
game files hand it: creatures with a truth of their own (loot for us or none, another
player's tag or not), killed alone or in a group, asked about at a fight's end (the game
sometimes giving no answer), opened, opened again, area-looted, skinned, pickpocketed,
seen alive (which says nothing of a corpse: a GUID never lives again), with reloads (a new model on the saved store, after
which the game answers "no loot" for every corpse it has forgotten) and long waits.

After each random schedule, these must hold:
  1. every kill taken has its own k, one more than the last; a GUID killed twice in one
     life is taken once
  2. every kill gets a corpse line, and none after "unknown" or "lootable"; a line's `was`
     is the result before it
  3. a result is never wrong: lootable only for a corpse that held loot for us, tagged only
     for another player's, empty only for one that held nothing, was nobody else's, and
     was killed and read alone
  4. a window's source is recorded once per life and kind (also across a reload), a
     container's once per opening; a fishing window always
  5. a kill's own window carries its k and leaves it lootable; a record never carries a GUID
  6. every record's line reads back as the record (tools/harvest.py's parse_line), and the
     reader's counts are the journal's
And for containers that pay with no window: one record per opening, its coin its own; its
items its own when it settled alone, none and `mixed` when several settled at once; a use
refused, or a container that showed its loot, makes none.
"""
import math
import os
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import harvest  # noqa: E402

MODEL = os.path.join(HERE, "..", "addon", "Harvest", "Model.lua")
KEEP = 1800


def plain(value):
    """A Lua value as Python: tables as dicts."""
    if hasattr(value, "items") and not isinstance(value, dict):
        return {k: plain(v) for k, v in value.items()}
    return value


class Lua:
    def __init__(self):
        self.lua = luagame.runtime()
        self.lua.execute("Harvest = {}")
        self.M = self.lua.execute(open(MODEL, encoding="utf-8").read())
        self.out = []      # every record, as Python
        self.problems = []
        self.store = self.lua.table()
        self.dt = 0
        self.model()

    def model(self):
        self.m = self.M.new(self.store, self.emit)

    def emit(self, rec):
        line = self.M.Line(rec, self.dt)
        rec = plain(rec)
        back = harvest.parse_line(line)
        for key in ("guid", "left"):
            if key in rec:
                self.problems.append(f"5 a record carries {key}: {rec}")
        fields = [f for f in harvest.FIELDS[rec["kind"]] if f != "source"] + (["src", "id"] if "source" in harvest.FIELDS[rec["kind"]] else [])
        for f in fields:
            want = rec.get(f)
            if f in harvest.LISTS and want is None:
                want = []  # a list its writer joins is "-" when it holds none
            if back.get(f) != want:
                self.problems.append(f"6 {line!r}: {f} reads back {back.get(f)!r}, was {want!r}")
        rec["line"] = line
        self.note(rec)
        self.out.append(rec)

    def note(self, rec):
        pass

    def table(self, **fields):
        return self.lua.table_from({k: (self.lua.table_from(v) if isinstance(v, dict) else v) for k, v in fields.items() if v is not None})


class World(Lua):
    def __init__(self, rng):
        self.rng = rng
        self.now = 1_800_000_000
        self.group = 0
        self.next = 0
        self.creatures = {}  # guid -> the life it is on
        self.kills = {}      # k -> life
        self.sent = set()    # (life number or GUID, key) of windows that must be recorded once
        self.first = {}      # GUID of a node or container -> when the model first heard of it
        self.expect = []     # loot records owed, as (life number or None, window, source id)
        self.lives = 0
        super().__init__()

    def note(self, rec):
        rec["group_now"] = self.group

    def spawn(self):
        self.next += 1
        guid = f"Creature-0-1-2-3-{self.rng.choice([3242, 3243, 3244])}-{self.next:06X}"
        self.creatures[guid] = None
        return guid

    def life(self, guid):
        self.lives += 1
        return {"n": self.lives, "guid": guid, "npc": int(guid.split("-")[5]), "born": self.now}

    def kill(self):
        living = [g for g, life in self.creatures.items() if life is None or not life.get("dead")]
        guid = self.rng.choice(living) if living and self.rng.random() < 0.6 else self.spawn()
        life = self.creatures[guid] or self.life(guid)
        tagged = self.rng.random() < 0.12
        life.update(dead=True, at=self.now, group=self.group, tagged=tagged,
                    loot=not tagged and self.rng.random() < 0.7, opened=False)
        self.creatures[guid] = life
        k = self.m and self.M.Kill(self.m, guid, self.now, self.table(npc=life["npc"], group=self.group, map=1413, x=500, y=500))
        if k is None:
            self.problems.append(f"1 a kill of {guid} was not taken")
            return
        life["k"] = k
        self.kills[k] = life
        if self.rng.random() < 0.7:
            self.M.Tap(self.m, guid, tagged)
        if self.rng.random() < 0.2 and self.M.Kill(self.m, guid, self.now, self.table(npc=life["npc"], group=self.group)) is not None:
            self.problems.append(f"1 {guid} killed twice in one life was taken twice")

    def gone(self, life):
        return self.now - life["at"] >= 300

    def fight_end(self):
        # in k order: Lua's own order of a table's keys differs from run to run
        for kill in sorted(self.M.Unasked(self.m).values(), key=lambda kill: kill.k):
            life = self.kills.get(kill.k)
            if not life or life["guid"] != kill.guid:
                self.problems.append(f"2 asked about {kill.guid} as kill {kill.k}, which it is not")
                continue
            if self.rng.random() < 0.5:
                self.M.Tap(self.m, kill.guid, life["tagged"])
            # the game gives no answer at times, and none for a corpse that has gone
            answer = None if self.gone(life) or self.rng.random() < 0.15 else life["loot"] and not life["opened"]
            self.M.Verdict(self.m, kill.guid, answer, self.group)

    def dead(self, ours=None):
        return [life for life in self.creatures.values()
                if life and life.get("dead") and not self.gone(life) and (ours is None or ("k" in life) == ours)]

    def window(self, sources):
        """sources: (life or None, guid, src, id, window, key[, cast GUID])"""
        recs, again = [], 0
        for life, guid, src, ident, window, key, *cast in sources:
            cast = cast[0] if cast else None
            once = (life["n"] if life else guid, key)
            if not life and window != "fish":
                # a GUID is remembered KEEP seconds from its first record, then it is a new one
                if self.now - self.first.setdefault(guid, self.now) >= KEEP:
                    self.first[guid] = self.now
                    self.sent = {e for e in self.sent if e[0] != guid}
            if window != "fish" and once in self.sent:
                again += 1
            if window == "fish" or once not in self.sent:
                self.expect.append((life and life.get("k"), window, ident))
            self.sent.add(once)
            recs.append(self.table(guid=guid, src=src, id=ident, window=window, group=self.group, map=1413, x=501, y=499,
                                   cast=cast, copper=self.rng.randrange(50),
                                   items={2589: self.rng.randint(1, 3)} if self.rng.random() < 0.6 else {}))
        told = self.M.Window(self.m, self.now, self.group, self.lua.table_from(recs))
        if told != again:
            self.problems.append(f"4 a window of {len(recs)} sources said {told} again, owed {again}")

    def open(self):
        with_loot = [life for life in self.dead() if (life["loot"] or "k" not in life)]
        if not with_loot:
            return
        some = self.rng.sample(with_loot, min(len(with_loot), self.rng.choice([1, 1, 1, 3])))
        for life in some:
            life["opened"] = True
        self.window([(life, life["guid"], "npc", life["npc"], "kill", "kill") for life in some])

    def skin(self):
        bare = [life for life in self.dead() if life["opened"] or not life["loot"]]
        if not bare:
            return
        life = self.rng.choice(bare)
        if self.rng.random() < 0.5 and "k" in life:
            self.M.Tap(self.m, life["guid"], life["tagged"])
        self.window([(life, life["guid"], "npc", life["npc"], "skin", "skin")])

    def others_kill(self):
        """Another player's kill, which we may open in a group or skin: no kill of ours."""
        guid = self.spawn()
        life = self.life(guid)
        life.update(dead=True, at=self.now, group=self.group, tagged=False, loot=True, opened=False)
        self.creatures[guid] = life

    def pick(self):
        living = [g for g, life in self.creatures.items() if life is None or not life.get("dead")]
        if not living:
            return
        guid = self.rng.choice(living)
        life = self.creatures[guid] or self.life(guid)
        self.creatures[guid] = life
        self.window([(life, guid, "npc", life["npc"], "pick", "pick")])

    def node(self):
        # a vein gives several strikes, each its own cast; a window opened again is the same cast's
        guid = f"GameObject-0-1-2-3-1731-{self.rng.randrange(4):06X}"
        self.casts = getattr(self, "casts", 0) + (self.rng.random() < 0.7)
        cast = f"Cast-3-1-2-3-2575-{self.casts:010X}"
        self.window([(None, guid, "object", 1731, "mine", "mine" + cast, cast)])

    def container(self):
        self.stack = getattr(self, "stack", 40) - 1
        self.window([(None, "Item-1-0-ABCDEF", "item", 5523, "item", f"open{self.stack}")])

    def fish(self):
        self.window([(None, "GameObject-0-1-2-3-35591-000001", "object", 35591, "fish", "fish")])

    def reload(self):
        self.model()
        # the game has forgotten some corpses: it says they hold nothing
        for life in self.creatures.values():
            if life and life.get("dead"):
                self.M.Verdict(self.m, life["guid"], False, self.group)

    def run(self):
        steps = [self.kill] * 6 + [self.fight_end] * 5 + [self.open] * 5 + [self.skin] * 2 + [self.others_kill, self.pick, self.node, self.container, self.fish, self.reload]
        for _ in range(self.rng.randint(20, 120)):
            self.now += self.rng.choice([1, 3, 10, 40])
            self.dt += 1
            if self.rng.random() < 0.08:
                self.group = 0 if self.group else 4
            # a GUID is remembered KEEP seconds from its first record: the world moves on before that
            for guid, life in list(self.creatures.items()):
                if life and self.now - life["born"] > KEEP - 400:
                    del self.creatures[guid]
            self.rng.choice(steps)()
        self.now += KEEP + 1
        self.M.Expire(self.m, self.now)
        return self.check()

    def check(self):
        p = self.problems
        ks = [r["k"] for r in self.out if r["kind"] == "kill"]
        if ks != list(range(1, len(ks) + 1)) or len(ks) != len(self.kills):
            p.append(f"1 kills numbered {ks} for {len(self.kills)} kills")
        if any(r.get("late") for r in self.out):
            p.append("1 an opening manufactured a kill")
        said = {}
        for r in self.out:
            if r["kind"] != "corpse":
                continue
            life, before = self.kills[r["k"]], said.get(r["k"])
            if before in ("unknown", "lootable"):
                p.append(f"2 kill {r['k']} said {r['result']} after {before}")
            if r.get("was") != before:
                p.append(f"2 kill {r['k']}: was {r.get('was')}, the line before said {before}")
            said[r["k"]] = r["result"]
            wrong = {"lootable": not life["loot"], "tagged": not life["tagged"],
                     "empty": life["loot"] or life["tagged"] or life["group"] != 0 or r["group_now"] != 0, "unknown": False}
            if wrong[r["result"]]:
                p.append(f"3 kill {r['k']} said {r['result']} by {r['by']}: {life}")
        for k in self.kills:
            if k not in said:
                p.append(f"2 kill {k} never got a corpse line")
        got = [(r.get("k"), r["window"], r.get("id")) for r in self.out if r["kind"] == "loot"]
        if sorted(got, key=str) != sorted(self.expect, key=str):
            p.append(f"4 windows recorded {sorted(got, key=str)}, owed {sorted(self.expect, key=str)}")
        for r in self.out:
            if r["kind"] == "loot" and r["window"] == "kill" and r.get("k") and said.get(r["k"]) != "lootable":
                p.append(f"5 kill {r['k']} was opened and ended {said.get(r['k'])}")
        recs = [harvest.parse_line(r["line"]) for r in self.out]
        creatures, other, _ = harvest.facts(recs)
        kills = sum(c.kills for b in creatures.values() for c in b.values())
        opened = sum(c.opened.n for b in creatures.values() for c in b.values())
        unlinked = sum(t.n for (window, _, _), t in other.items() if window == "unlinked kill")
        if unlinked != sum(1 for k, window, _ in got if window == "kill" and k is None):
            p.append(f"6 the reader counts {unlinked} unlinked openings")
        if kills != len(ks) or opened != sum(1 for k, window, _ in got if window == "kill" and k is not None):
            p.append(f"6 the reader counts {kills} kills and {opened} corpses opened")
        return p


class Pouches(Lua):
    """Containers that pay with no window, several in flight."""

    POUCH = 5523

    def run(self, rng):
        slots = {(0, i): [self.POUCH, rng.randint(1, 3)] for i in range(1, 6)}
        bags = {}   # other items' counts
        purse = 1000
        self.M.Money(self.m, purse)
        flight, owed = [], []

        # The bags as the model asks for them, as Lua functions over a snapshot of Lua tables:
        # a Python callable handed to Lua again and again was at times called in place of
        # another (lupa's wrappers of short-lived closures), so nothing Python is called from Lua.
        reader = self.lua.eval("""function(at, all)
            return function(bag, index) local s = at[bag .. ":" .. index] if s then return s[1], s[2] end end,
                function() local t = {} for k, v in pairs(all) do t[k] = v end return t end
        end""")

        def bagsNow():
            t = dict(bags)
            for ident, stack in slots.values():
                t[ident] = t.get(ident, 0) + stack
            at = self.lua.table_from({f"{b}:{i}": self.lua.table_from([v[0], v[1]]) for (b, i), v in slots.items()})
            return reader(at, self.lua.table_from(t))

        def lock(key, locked=True):
            info = slots.get(key)
            _, counts = bagsNow()
            self.M.Lock(self.m, key[0], key[1], info and self.table(id=info[0], locked=locked, loot=True, stack=info[1]), False, counts)

        busy = False
        for _ in range(rng.randint(5, 40)):
            if rng.random() < 0.08:
                # a merchant, mail, trade, bank or auction window opens or closes: what is pending
                # then, or opened while it is open, records neither coin nor items
                busy = not busy
                self.M.Busy(self.m, busy)
                if busy:
                    for o in flight:
                        o["busy"] = True
                continue
            step = rng.random()
            free = [key for key in slots if all(o["key"] != key for o in flight)]
            waiting = [o for o in flight if not o["closed"]]
            closed = [o for o in flight if o["closed"]]
            if step < 0.35 and free and len(flight) < 3:
                key = rng.choice(free)
                lock(key)
                if rng.random() < 0.15:
                    lock(key, locked=False)  # the use was refused
                elif rng.random() < 0.15 and not waiting:  # windows close in the order their slots locked
                    self.M.Window(self.m, 0, 0, self.lua.table_from([]))  # it showed its loot: Windows.lua's to record
                    self.M.Closed(self.m, True)
                else:
                    flight.append({"key": key, "closed": False, "coin": rng.randrange(1, 500), "items": {4306: rng.randint(1, 2)} if rng.random() < 0.5 else {},
                                   "busy": busy})
            elif step < 0.7 and waiting:
                o = waiting[0]
                self.M.Closed(self.m, False)
                o["closed"] = True
                for part in (o["coin"] // 2, o["coin"] - o["coin"] // 2):  # the coin lands at once, sometimes in parts
                    purse += part
                    self.M.Money(self.m, purse)
            elif closed:
                # a pouch leaves its slot at the first bag change after its window closed, or the one after
                leaving = [o for o in closed if o.get("stayed") or rng.random() < 0.7]
                for o in closed:
                    o["stayed"] = True
                for o in leaving:
                    flight.remove(o)
                    slots[o["key"]][1] -= 1
                    if slots[o["key"]][1] == 0:
                        del slots[o["key"]]
                    for item, n in o["items"].items():
                        bags[item] = bags.get(item, 0) + n
                mixed = len(leaving) > 1 and any(o["items"] for o in leaving)
                for o in leaving:
                    if o["busy"]:
                        owed.append({"id": self.POUCH, "copper": None, "items": {}, "mixed": None, "busy": True})
                    else:
                        owed.append({"id": self.POUCH, "copper": o["coin"], "items": {} if mixed else o["items"], "mixed": mixed, "busy": None})
                self.M.Bags(self.m, *bagsNow())
            elif not flight:
                self.M.Bags(self.m, *bagsNow())  # a bag change of something else
        got = [{k: r.get(k) or ({} if k == "items" else r.get(k)) for k in ("id", "copper", "items", "mixed", "busy")} for r in self.out]
        if got != owed:
            self.problems.append(f"containers recorded {got}, owed {owed}")
        return self.problems


class State(Lua):
    """The character's completed quests and standings, read at random moments and written as
    what changed (Model.lua's Done and Standings), with recording switched off and on, a second
    character, and a journal begun anew (another install: the journal holds nothing of it)."""

    def run(self, rng):
        chars = {c: {"done": set(), "rep": {}} for c in ("c1", "c2")}
        held = {c: {} for c in chars}  # what the journal last held, as Quests.lua and Character.lua keep it
        chunks, lines, owed = [], None, []  # owed: (chunk index, line index, character, done set, standings)
        on, t, who = True, 1000, None
        for _ in range(rng.randint(5, 60)):
            step = rng.random()
            t += rng.randint(1, 100)
            if step < 0.15 or who is None:
                who = rng.choice(list(chars))
                lines = ["0 session start=login schema=7 time=%d character=%s" % (t, who)]
                chunks.append(lines)
                t0 = t
            elif step < 0.2:
                on = not on
            elif step < 0.23:
                held = {c: {} for c in chars}  # a journal begun anew
            elif step < 0.6:
                c = chars[who]
                c["done"] |= {rng.randint(1, 40) for _ in range(rng.choice([0, 1, 1, 3]))}
                if rng.random() < 0.1 and c["done"]:
                    c["done"].discard(rng.choice(sorted(c["done"])))
                now = self.lua.table_from({q: True for q in c["done"]})
                kept = held[who].get("done")
                rec = self.M.Done(self.lua.table_from({q: True for q in kept}) if kept is not None else None, now)
                if rec is not None and on:
                    lines.append(self.M.Line(rec, t - t0))
                    held[who]["done"] = set(c["done"])
                    owed.append((len(chunks) - 1, len(lines) - 1, who, set(c["done"]), None))
                elif rec is None and set(held[who].get("done") or ()) != c["done"]:
                    self.problems.append("done: nothing written for %s, held %s" % (sorted(c["done"]), held[who].get("done")))
            else:
                c = chars[who]
                for _ in range(rng.randint(0, 3)):
                    c["rep"][rng.randint(1, 6)] = (rng.randint(1, 8), rng.randint(0, 42000))
                if not c["rep"]:
                    continue
                kept = held[who].get("rep")
                rows = self.lua.table_from([self.table(faction=f, reaction=r, standing=s) for f, (r, s) in c["rep"].items()], recursive=True)
                rec = self.M.Standings(self.lua.table_from({f: r for f, r in kept.items()}) if kept is not None else None, rows)
                if rec is not None and on:
                    lines.append(self.M.Line(rec, t - t0))
                    held[who]["rep"] = {**(kept or {}), **{f: r for f, (r, _) in c["rep"].items()}}
                    owed.append((len(chunks) - 1, len(lines) - 1, who, None, dict(c["rep"])))
        # the reader, at each line written: the set and the reactions the game gave then
        texts = ["\n".join(lines) for lines in chunks]
        for ci, li, who, done, rep in owed:
            upto = texts[:ci] + ["\n".join(chunks[ci][:li + 1])]
            recs = harvest.records(upto)
            if done is not None:
                got = harvest.quests(recs).get(who, {}).get("done", {})
                if set(got) != done:
                    self.problems.append("done: the reader holds %s for %s, the game said %s" % (sorted(got), who, sorted(done)))
            if rep is not None:
                got = {f: seen[-1][1] for f, seen in harvest.standings(recs).get(who, {}).items()}
                if got != {f: r for f, (r, _) in rep.items()}:
                    self.problems.append("rep: the reader holds %s for %s, the game said %s" % (got, who, rep))
        return self.problems


def fixed():
    """What does not need a schedule."""
    p = []
    lua = Lua()
    schema = lua.M.Schema
    if harvest.SCHEMA != 31 or harvest.SCHEMA != schema.version or harvest.SOURCES != plain(schema.SOURCES):
        p.append("6 the PC reader disagrees with Harvest's journal version or source tags")
    fields = {kind: list(names.values()) for kind, names in plain(schema.FIELDS).items()}
    if fields != harvest.FIELDS:
        p.append(f"6 Model.lua's FIELDS {fields} are not harvest.py's")
    before = {int(n): {kind: list(names.values()) for kind, names in plain(kinds).items()}
              for n, kinds in plain(schema.BEFORE).items()}
    if before != harvest.BEFORE:
        p.append(f"6 Model.lua's BEFORE {before} is not harvest.py's")
    rows = {kind: list(names.values()) for kind, names in plain(schema.ROWS).items()}
    if rows != harvest.ROWS:
        p.append(f"6 Model.lua's ROWS {rows} are not harvest.py's")
    flags = set(plain(schema.FLAGS))
    if flags != harvest.FLAGS:
        p.append(f"6 Model.lua's FLAGS {sorted(flags)} are not harvest.py's {sorted(harvest.FLAGS)}")
    # the lists, hand-ins and vignettes read back, rows and their tables too
    for rec in (
        {"kind": "vendor", "npc": 248201, "map": 1413, "x": 516, "y": 300, "hid": 2, "rows": [
            {"item": 2320, "price": 10, "stack": 1, "stock": -1, "usable": True, "items": {}, "currencies": {}, "purchasable": True,
             "queststart": False},
            {"item": 252850, "price": 0, "stack": 1, "stock": 3, "usable": False, "items": {248772: 2, 2321: 1},
             "currencies": {3402: 150}, "purchasable": None, "queststart": None}], "reaction": 6, "repair": True},
        {"kind": "vendor", "npc": 3500, "map": None, "x": None, "y": None, "hid": None, "rows": [], "reaction": None, "repair": None},
        {"kind": "trainer", "npc": 3007, "map": 1456, "x": 410, "y": 422, "filtered": True, "hid": None, "rows": [
            {"spell": 2152, "cost": 50, "level": 5, "rank": 1, "state": "available", "item": None},
            {"spell": None, "cost": 100, "level": 10, "rank": 0, "state": "unavailable", "item": 6948},
            {"spell": 3753, "cost": None, "level": None, "rank": None, "state": "used", "item": None}], "reaction": 5, "type": 2},
        {"kind": "handin", "quest": 91234, "src": "npc", "id": 248201, "items": {248772: 1}, "currencies": {3402: 30},
         "rewards": {2589: 2, 6948: 1}, "choices": {2575: 1, 2576: 1}, "coin": 3500, "xp": 450, "spells": [2061, 5185], "skill": 5},
        {"kind": "handin", "quest": 91235, "src": None, "id": None, "items": {}, "currencies": {}, "rewards": {}, "choices": {},
         "coin": None, "xp": None, "spells": [], "skill": None},
        {"kind": "gossip", "src": "npc", "id": 3322, "rows": [{"option": 51521, "icon": 132060, "override": 132052},
                                                               {"option": 51522, "icon": None, "override": None}]},
        {"kind": "gossip", "src": "object", "id": 7, "rows": []},
        {"kind": "object", "src": "object", "id": 1731, "map": 1411, "x": 400, "y": 600},
        {"kind": "balk", "src": "object", "id": 1732, "error": "ERR_USE_LOCKED_WITH_SPELL_KNOWN_SI", "messageID": 3, "map": 1411, "x": 1, "y": 2},
        {"kind": "gain", "xp": 312, "rows": [], "pool": 4800, "rested": 4488},
        {"kind": "drunk", "degree": 0},
        {"kind": "turnin", "quest": 91234, "xp": 450, "coin": 3500},
        {"kind": "gain", "xp": None, "rows": [{"faction": 76, "delta": 25}, {"faction": 530, "delta": -10}], "pool": None, "rested": 0},
        {"kind": "progress", "quest": 7, "objective": 2, "have": 3, "need": 8, "map": 1411, "x": 10, "y": 990},
        {"kind": "refuse", "quest": 8, "error": "ERR_QUEST_FAILED_LOW_LEVEL"},
        {"kind": "questmap", "map": 1411, "rows": [{"quest": 7, "x": 501, "y": 220, "type": 0}, {"quest": 9, "x": 5, "y": 6, "type": None}]},
        {"kind": "empty", "window": "skin", "map": 1411, "x": 3, "y": 4, "rank": 1, "src": "npc", "id": 2956},
        {"kind": "craft", "spell": 2152, "color": 1, "line": 165, "rank": 37, "map": 1453, "x": 610.25, "y": 702.5},
        {"kind": "craft", "spell": 2153, "color": None, "line": None, "rank": None, "map": None, "x": None, "y": None},
        {"kind": "made", "item": 2304, "quantity": 1},
        {"kind": "empty", "window": None, "map": None, "x": None, "y": None, "rank": None, "src": None, "id": None},
        {"kind": "variant", "window": "kill", "src": "npc", "id": 3242, "item": 15210, "suffix": -19, "bonus": []},
        {"kind": "variant", "window": "open", "src": "object", "id": 2843, "item": 15211, "suffix": None, "bonus": [6654, 1691]},
        {"kind": "container", "id": 5523, "copper": None, "items": {}, "mixed": None, "busy": True},
        {"kind": "edge", "edge": "out", "npc": 3242, "life": 17, "near": 9, "dead": False, "loading": True, "map": 1413, "x": 501.25,
         "y": 499.003, "ms": 123456789, "alpha": 0.4, "range": {339: 1, 5185: 0}, "tap": False, "combat": False, "target": False,
         "threat": -1, "speed": 2.5, "runspeed": 7.14, "mine": True},
        {"kind": "edge", "edge": "range", "npc": 3242, "life": 17, "near": 9, "dead": False, "loading": False, "map": 1413, "x": 501,
         "y": 499, "ms": 6, "alpha": 1, "range": {}, "tap": True, "combat": True, "target": True, "threat": 3, "speed": 0,
         "runspeed": 7, "mine": False},
        {"kind": "edge", "edge": "in", "npc": 3242, "life": 18, "near": None, "dead": None, "loading": False, "map": None, "x": None,
         "y": None, "ms": 5, "alpha": None, "range": None, "tap": None, "combat": None, "target": None, "threat": None,
         "speed": None, "runspeed": None, "mine": None},
        {"kind": "soft", "soft": "interact", "src": "npc", "id": 3242, "life": 17, "map": 1413, "x": 501.25, "y": 499.003,
         "facing": 2.13, "arc": 1, "reach": 20, "near": 9, "combat": False, "target": False, "threat": -1},
        {"kind": "soft", "soft": "enemy", "src": None, "id": None, "life": None, "map": 1413, "x": 501, "y": 499,
         "facing": None, "arc": 1, "reach": 45, "near": None, "combat": None, "target": None, "threat": None},
        {"kind": "rungs", "rows": [{"spell": 339, "min": 0, "max": 36}, {"spell": 414924, "min": 8, "max": 25}]},
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 3242, "map": 1413, "x": 1, "y": 2, "life": 17},
        {"kind": "unit", "via": "plate", "npc": 3242, "level": 12, "class": "normal", "reaction": 2, "map": 1413, "x": 501, "y": 499,
         "dead": False, "attack": True, "near": 9, "tap": False, "them": 2, "sex": 3, "pvp": False,
         "uclass": 1, "behind": True, "drunk": 2, "ctype": 1, "related": True, "quests": [844, 845], "combat": False, "target": False,
         "threat": 0, "life": 7},
        {"kind": "vignette", "vignette": 5812, "src": "npc", "id": 14491, "type": 0, "quest": 84210, "map": 1413, "x": 421, "y": -3},
        {"kind": "vignette", "vignette": 6440, "src": "object", "id": 2843, "type": 3, "quest": None, "map": None, "x": None, "y": None},
        {"kind": "vignette", "vignette": 77, "src": None, "id": None, "type": None, "quest": None, "map": 1456, "x": None, "y": None},
        {"kind": "questline", "map": 1413, "rows": [
            {"quest": 844, "line": 5001, "x": 516, "y": 300}, {"quest": 845, "line": None, "x": None, "y": None}]},
        {"kind": "questline", "map": 1454, "rows": []},
        {"kind": "offer", "src": "npc", "id": 3429, "window": "gossip", "hid": None, "rows": [
            {"quest": 844, "state": "active", "trivial": None, "frequency": None, "repeatable": None},
            {"quest": 845, "state": "offer", "trivial": False, "frequency": 1, "repeatable": True}]},
        {"kind": "offer", "src": "object", "id": 2843, "window": "greeting", "hid": 1, "rows": []},
        {"kind": "taxi", "map": 1413, "rows": [
            {"node": 25, "x": 516, "y": 303, "faction": 1, "known": True},
            {"node": 80, "x": 1004, "y": 0, "faction": 0, "known": False},
            {"node": 81, "x": None, "y": None, "faction": None, "known": None}]},
        {"kind": "flight", "src": "npc", "id": 3310, "node": 23, "map": 1454, "x": 450.5, "y": 637.25, "rows": [
            {"node": 22, "reach": 1, "cost": 1500, "hops": [22]}, {"node": 23, "reach": 0, "cost": None, "hops": []},
            {"node": 25, "reach": 2, "cost": None, "hops": []}]},
        {"kind": "flight", "src": None, "id": None, "node": None, "map": None, "x": None, "y": None, "rows": []},
        {"kind": "flight", "src": "npc", "id": 2995, "node": 22, "map": 1456, "x": 470.5, "y": 500, "rows": [
            {"node": 23, "reach": 1, "cost": 1500, "hops": [25, 23]}, {"node": 22, "reach": 0, "cost": None, "hops": []}]},
        {"kind": "flew", "node": 23, "seconds": 245.7, "map": 1413, "x": 516.25, "y": 303},
        {"kind": "flew", "node": None, "seconds": 3.5, "map": None, "x": None, "y": None},
        {"kind": "jump", "spell": 8690, "ago": 0.25, "load": 4.12, "from": 1413, "fx": 516.25, "fy": 303, "map": 1454, "x": 540, "y": 700},
        {"kind": "jump", "spell": None, "ago": None, "load": None, "from": None, "fx": None, "fy": None, "map": 1454, "x": None, "y": None},
        {"kind": "ride", "inst": 1, "rows": [{"t": 63.5, "x": 1320.4, "y": -4649.9}, {"t": 0, "x": -995.2, "y": -3820}]},
        {"kind": "speed", "run": 9.8, "swim": 4.72, "mounted": True, "ghost": False, "form": None},
        {"kind": "speed", "run": 7, "swim": None, "mounted": False, "ghost": True, "form": 3},
        {"kind": "bound", "src": "npc", "id": 6929, "map": 1454, "x": 540.125, "y": 700, "area": [1637, 5170]},
        {"kind": "bound", "src": None, "id": None, "map": None, "x": None, "y": None, "area": []},
        {"kind": "graveyard", "map": 1411, "rows": [{"graveyard": 10, "poi": 2001, "x": 450, "y": 120, "selectable": False},
                                                     {"graveyard": 11, "poi": None, "x": None, "y": None, "selectable": None}]},
        {"kind": "poi", "map": 1440, "rows": [
            {"poi": 1171, "x": 452, "y": 551, "texture": 9, "faction": None, "link": 1450},
            {"poi": 1172, "x": 1, "y": 2, "texture": None, "faction": 469, "link": None}]},
        {"kind": "recipes", "line": 165, "rank": 230, "filtered": False, "rows": [
            {"spell": 2152, "ready": None}, {"spell": 19047, "ready": 1800086400}]},
        {"kind": "recipes", "line": 185, "rank": None, "filtered": None, "rows": []},
        {"kind": "log", "rows": [{"quest": 27, "state": "held", "objectives": [1, 3]}, {"quest": 28, "state": "ready", "objectives": []},
                                 {"quest": 29, "state": None, "objectives": []}]},
        {"kind": "log", "rows": []},
        {"kind": "done", "base": True, "add": [27, 31, 60412], "drop": []},
        {"kind": "done", "base": False, "add": [], "drop": [31]},
        {"kind": "level", "level": 12},
        {"kind": "rep", "base": True, "rows": [{"faction": 76, "reaction": 5, "standing": 3100}, {"faction": 530, "reaction": 4, "standing": None}]},
        {"kind": "layer", "map": 1454, "x": 491, "y": 600},
        {"kind": "layer", "map": None, "x": None, "y": None},
        {"kind": "instance", "type": "pvp", "id": 30, "difficulty": 0},
        {"kind": "instance", "type": "none", "id": 1, "difficulty": None},
        {"kind": "group", "size": 40, "raid": True},
        {"kind": "group", "size": 0, "raid": False},
        {"kind": "skill", "line": 356, "rank": 8},
        {"kind": "events", "events": {141: 235469, 409: 0}},
        {"kind": "events", "events": {}},
        {"kind": "loot", "window": "fish", "src": "object", "id": 35591, "k": None, "group": 0, "map": 1454, "x": 500,
         "y": 420, "copper": 0, "items": {6291: 1}, "rank": None, "hid": None, "facing": 4.712, "odd": 1, "currencies": {3402: 2}, "taken": 1, "area": [1519, 5148], "age": None},
        {"kind": "encounter", "id": 1084, "difficulty": 1, "size": 5, "won": True, "creatures": [11502, 12118]},
        {"kind": "encounter", "id": 1085, "difficulty": None, "size": None, "won": False, "creatures": []},
        {"kind": "at", "map": 1454, "x": 500, "y": 420, "as": None, "z": 17.1, "ze": 0.01, "area": [1519, 5148],
         "art": 1453, "ms": 123456, "sample": 5, "mounted": True, "eligible": True, "loading": False, "restricted": False,
         **dict.fromkeys(harvest.VISIBILITY, "1"), "nameplateMaxDistance": "45.000000", "complete": False, "missing": 1,
         "rows": [{"life": 2, "npc": 3242, "dead": False, "tap": False, "combat": False, "threat": None,
                   "near": 9, "range": {339: 1, 123: 0}, "mine": False, "speed": 0, "runspeed": 7}]},
        {"kind": "kill", "k": 1, "npc": 3242, "group": 0, "map": 1413, "x": 500.5, "y": 499.25, "late": None, "ms": 987654},
        {"kind": "kill", "k": 2, "npc": 3242, "group": 4, "map": 1413, "x": 500.5, "y": 499.25, "late": True, "ms": None},
    ):
        # a list goes to the game's record as its numbers joined (Model.lua's Done, Quests.lua)
        def joined(v, sep=","):
            return sep.join(map(str, v)) or None if isinstance(v, list) else v
        given = {k: joined(v) for k, v in rec.items() if k != "rows"}
        if "rows" in rec:
            given["rows"] = [{k: joined(v, "+") for k, v in row.items() if joined(v) is not None} for row in rec["rows"]]
        line = lua.M.Line(lua.lua.table_from({k: v for k, v in given.items() if v is not None}, recursive=True), 7)
        back = harvest.parse_line(line)
        back.pop("dt")
        if back != rec:
            p.append(f"6 {line!r} reads back {back}, was {rec}")
    # each chunk is read by its header's schema: a unit line of schema 1 held health, of 2 and
    # 3 nothing past its place, and a can line (a kind no longer written) reads as its kind alone
    unit = {"via": "plate", "npc": 3242, "level": 12, "class": "normal", "reaction": 2, "map": 1413, "x": 501, "y": 499}
    whole = {f: dict(unit, dead=False, attack=True, quests=[]).get(f) for f in harvest.FIELDS["unit"]}
    now = lua.M.Line(lua.table(kind="unit", **{k: v for k, v in whole.items() if v not in (None, [])}), 3)
    four = "0 session schema=4 time=100\n3 unit plate 3242 12 normal 2 1413 501 499 0 503 497 12"
    old = "0 session schema=1 time=100\n3 unit plate 3242 12 normal 2 - 1413 501 499\n4 can 1 4 1 1"
    three = "0 session schema=3 time=100\n3 unit plate 3242 12 normal 2 1413 501 499"
    carried = "0 session start=carried time=100\n3 unit plate 3242 12 normal 2 - 1413 501 499"
    for chunks, want in ((["0 session schema=%d time=100\n" % harvest.SCHEMA + now], whole),
                         ([four], dict(unit, dead=False, cx=503, cy=497, cd=12)), ([three], unit), ([old], dict(unit, health=None)),
                         ([carried], dict(unit, health=None))):
        recs = harvest.records(chunks)
        back = {k: v for k, v in recs[1].items() if k not in ("dt", "kind", "at")}
        if back != want or recs[1]["at"] != 103 or recs[2:] not in ([], [{"dt": 4, "kind": "can", "at": 104}]):
            p.append(f"6 {chunks} read back as {recs}")
    # the path's fixes counted per session, its later chunks with it, a session with none left out
    chunks = ["0 session start=login schema=8 time=1000 character=c1\n900 count path.free=3 path.tracked.Quest=1 height=2 place.map=4",
              "0 session start=chunk schema=8 time=1900 character=c1\n50 count path.fight=2 path.free=1 height=1",
              "0 session start=reload schema=8 time=3000 character=c1\n9 count place.map=1",
              "0 session start=login schema=8 time=4000 character=c2\n9 count path.unplaced=5"]
    got = [(t, c, dict(n)) for t, c, n in harvest.path_tracking(harvest.records(chunks))]
    want = [(1000, "c1", {"free": 4, "tracked.Quest": 1, "fight": 2, "height": 3}), (4000, "c2", {"unplaced": 5})]
    if got != want:
        p.append(f"path_tracking read {got}, want {want}")
    # the header's holidays (schema 18): a table of event ID to icon, "." none on, "-" unknown
    for word, want in (("141:235469,409:0", {141: 235469, 409: 0}), (".", {}), ("-", None)):
        recs = harvest.records(["0 session schema=18 time=100 events=%s" % word])
        if recs[0].get("events", "absent") != want:
            p.append(f"6 a header's events={word} read back as {recs[0]}")
    line = lua.M.Line(lua.lua.table_from({"kind": "session", "schema": 18, "events": {141: 235469}}, recursive=True), 0)
    if harvest.parse_line(line).get("events") != {141: 235469}:
        p.append(f"6 a header's events written {line!r} read back as {harvest.parse_line(line)}")
    # schema 9's loot line had no facing
    recs = harvest.records(["0 session schema=9 time=100\n3 loot fish o35591 - 0 1454 500 420 0 6291:1 - -"])
    if recs[1].get("facing", "absent") != "absent" or recs[1]["items"] != {6291: 1}:
        p.append(f"6 schema 9's loot line read back as {recs}")
    # schema 7's at line had no height
    recs = harvest.records(["0 session schema=7 time=100\n3 at 1454 500 420 -"])
    if recs[1] != {"dt": 3, "kind": "at", "map": 1454, "x": 500, "y": 420, "as": None, "at": 103}:
        p.append(f"6 schema 7's at line read back as {recs}")
    # schema 27's at and kill lines had no ms
    recs = harvest.records(["0 session schema=27 time=100\n3 at 1454 500 420 - 17.1 0.01 1519,5148 1453\n4 kill 1 3242 0 1413 500 499 0"])
    if (recs[1] != {"dt": 3, "kind": "at", "map": 1454, "x": 500, "y": 420, "as": None, "z": 17.1, "ze": 0.01,
                    "area": [1519, 5148], "art": 1453, "at": 103}
            or recs[2] != {"dt": 4, "kind": "kill", "k": 1, "npc": 3242, "group": 0, "map": 1413, "x": 500, "y": 499,
                           "late": False, "at": 104}):
        p.append(f"6 schema 27's at/kill lines read back as {recs[1:]}")
    # schema 6's quest line (the item objectives open) reads as its text
    recs = harvest.records(["0 session schema=6 time=100 quest=844.2\n3 quest 844.2,845.1"])
    if recs[1] != {"dt": 3, "kind": "quest", "open": "844.2,845.1", "at": 103} or recs[0]["quest"] != "844.2":
        p.append(f"6 schema 6's quest line read back as {recs}")
    # quests: a base replaces, each later line adds and drops, with its time, per character;
    # the log is its last line's; levels in order
    chunks = ["0 session start=login schema=7 time=1000 character=c1\n"
              "1 done 1 27,31 -\n2 log 27/held/1+3\n5 level 12\n9 done 0 28 31",
              "0 session start=login schema=7 time=2000 character=c2\n1 done 0 5 -",
              "0 session start=reload schema=7 time=3000 character=c1\n1 log -\n2 done 1 40 -\n3 done 0 41 -"]
    got = harvest.quests(harvest.records(chunks[:1]))["c1"]
    want = {"done": {27: 1001, 28: 1009}, "base": 1001, "dropped": [(1009, 31)],
            "log": {27: {"quest": 27, "state": "held", "objectives": [1, 3]}}, "log_at": 1002, "levels": [(1005, 12)]}
    if got != want:
        p.append(f"quests read {got}, want {want}")
    got = harvest.quests(harvest.records(chunks))
    if got["c1"]["done"] != {40: 3002, 41: 3003} or got["c1"]["log"] != {} or got["c2"]["done"] != {5: 2001} or got["c2"]["base"] is not None:
        p.append(f"quests after a second base read {got}")
    # a drop of a quest never offered again is a bad read; a repeatable's is not
    if harvest.bad_drops(harvest.records(chunks), {31}) != [] or harvest.bad_drops(harvest.records(chunks), set()) != [31]:
        p.append("bad drops: quest 31 dropped is bad unless repeatable")
    # standings: per faction each line naming it
    chunks = ["0 session schema=7 time=1000 character=c1\n1 rep 1 76/5/3100,530/4/-\n4 rep 0 76/6/9000"]
    got = harvest.standings(harvest.records(chunks))
    if got != {"c1": {76: [(1001, 5, 3100), (1004, 6, 9000)], 530: [(1001, 4, None)]}}:
        p.append(f"standings read {got}")
    # layer stretches: a new one at a login, reload or Record on, at each move, and at each
    # instance or group change; never at a chunk
    chunks = ["0 session start=login schema=7 time=1000\n1 at 1 2 3 -\n2 layer 1454 1 2\n3 at 1 2 3 -",
              "0 session start=chunk schema=7 time=1900\n1 at 1 2 3 -",
              "0 session start=reload schema=10 time=2000\n1 at 1 2 3 - - -\n2 group 5 0\n3 instance pvp 30 0\n4 at 1 2 3 - - -"]
    got = harvest.layered(harvest.records(chunks))
    if got != [1, 1, 2, 2, 2, 2, 3, 3, 4, 5, 5]:
        p.append(f"layer stretches {got}, want [1, 1, 2, 2, 2, 2, 3, 3, 4, 5, 5]")
    # respawns: a kill pairs with the plates first shown after it in its session, each nearer
    # than the last; a dead one, another map's, one before the kill or after a reload do not
    # count; a place is where the player stood (m19's cx, an old line's, is not read)
    chunks = ["0 session start=login schema=4 time=1000 character=c1\n"
              "5 unit plate 3242 12 normal 2 1413 500 500 0 - - -\n"
              "10 kill 1 3242 0 1413 500 500\n"
              "20 unit plate 3242 12 normal 2 1413 540 500 0 - - -\n"
              "25 unit plate 3242 12 normal 2 1413 501 500 1 - - -\n"
              "30 unit plate 3242 12 normal 2 1414 500 500 0 - - -\n"
              "40 unit plate 3242 12 normal 2 1413 560 500 0 - - -\n"
              "50 unit plate 3242 12 normal 2 1413 600 600 0 505 500 40\n"
              "60 back 1 3242",
              "0 session start=chunk schema=4 time=1100 character=c1\n"
              "5 unit plate 3242 12 normal 2 1413 502 500 0 - - -",
              "0 session start=reload schema=4 time=1200 character=c1\n"
              "5 unit plate 3242 12 normal 2 1413 500 500 0 - - -"]
    got = harvest.respawns(harvest.records(chunks))
    want = {3242: [{"at": 1010, "map": 1413, "x": 500, "y": 500,
                    "seen": [(10, 540, 500), (95, 502, 500)]}]}
    if got != want:
        p.append(f"respawns read {got}, want {want}")
    # quests added plate every creature again: a plate after them is no creature new since the kill
    chunks = ["0 session start=login schema=7 time=1000 character=c1\n"
              "5 unit plate 3242 12 normal 2 1413 500 500 0 - - -\n"
              "10 kill 1 3242 0 1413 500 500\n"
              "12 done 0 99 -\n"
              "20 unit plate 3242 12 normal 2 1413 501 500 0 - - -"]
    got = harvest.respawns(harvest.records(chunks))[3242][0]["seen"]
    if got != []:
        p.append(f"respawns after quests added saw {got}")
    # recipes: per character by its session; a list with no filter replaces, a filtered one adds
    chunks = ["0 session schema=4 time=1000 character=c1\n"
              "1 recipes 165 200 0 2152/-,3753/-\n"
              "2 recipes 165 205 1 9058/1001000",
              "0 session schema=4 time=2000 character=c2\n"
              "1 recipes 185 75 0 2538/-",
              "0 session schema=4 time=3000 character=c1\n"
              "1 recipes 165 210 0 2152/-"]
    got = harvest.recipes(harvest.records(chunks))
    want = {"c1": {165: {"rank": 210, "at": 3001, "spells": {2152: {"ready": None, "at": 3001}}}},
            "c2": {185: {"rank": 75, "at": 2001, "spells": {2538: {"ready": None, "at": 2001}}}}}
    mid = harvest.recipes(harvest.records(chunks[:1]))["c1"][165]
    if got != want or sorted(mid["spells"]) != [2152, 3753, 9058] or mid["spells"][9058]["ready"] != 1001000:
        p.append(f"recipes read {got} (after the first chunk {mid}), want {want}")
    # edges: each against its own life's dialog spot (another life's, or the same number after a
    # reload, is another creature), the plate's edges read as reach only out of every interaction
    # distance and neither dead nor loading; a distance crossed by the bit that changed
    chunks = ["0 session start=login schema=13 time=1000 nameplateMaxDistance=45\n"
              "1 at 1413 500 500 - 10 - - -\n"
              "2 edge in 3242 1 0 0 0 1413 545 500 100\n"
              "3 dialog gossip n3242 1413 500 500 1\n"
              "4 edge near 3242 1 8 0 0 1413 528 500 200\n"
              "5 edge near 3242 1 9 0 0 1413 510 500 300\n"
              "6 edge out 3242 1 0 0 0 1413 500 544 400\n"
              "7 edge in 3242 2 0 0 0 1413 900 900 500\n"
              "8 edge in 3242 1 0 0 1 1413 520 500 600\n"
              "9 edge out 3242 1 - 1 0 1413 500 500 700",
              "0 session start=chunk schema=13 time=1900 nameplateMaxDistance=45\n"
              "1 edge in 3242 1 9 0 0 1414 500 500 800",
              "0 session start=reload schema=13 time=2000 nameplateMaxDistance=45\n"
              "1 dialog gossip n3242 1413 100 100 1"]
    found = harvest.edges(harvest.records(chunks))
    st = harvest.edge_stats(found, {1413: (1000, 1000)})
    want = {"in": [(45.0, 45.0)], "out": [(44.0, 44.0)], "near": {8: [(28.0, 28.0)], 1: [(10.0, 10.0)]}, "rung": {},
            "outs": {"reach": 1, "dead": 1}, "reach": {45}, "unplaced": 1}
    got = {k: dict(v) if k in ("near", "outs", "rung") else v for k, v in st.items()}
    if list(found) != [(1, 1)] or got != want:
        p.append(f"edges read {sorted(found)} {got}, want [(1, 1)] {want}")
    # schema 14: a spell's range crossed where its answer changed (places to three decimals); a
    # rung that answered nothing on one edge is no crossing
    chunks = ["0 session start=login schema=14 time=1000 nameplateMaxDistance=45\n"
              "1 rungs 339/0/36,5185/0/40\n"
              "2 dialog gossip n3242 1413 500 500 1\n"
              "3 edge in 3242 1 0 0 0 1413 545 500 100 0.33 339:0\n"
              "4 edge range 3242 1 0 0 0 1413 536.5 500 200 0.41 339:1,5185:1\n"
              "5 edge range 3242 1 0 0 0 1413 541.25 500 300 0.38 339:1,5185:0"]
    st = harvest.edge_stats(harvest.edges(harvest.records(chunks)), {1413: (1000, 1000)})
    want = {(339, 0, 36): [(36.5, None)], (5185, 0, 40): [(41.25, None)]}
    if dict(st["rung"]) != want:
        p.append(f"spell ranges crossed {dict(st['rung'])}, want {want}")
    # schema 15: a life line names a life's GUID, so the same GUID numbered again after a reload
    # is the same life (its dialog before the reload pairs with its edges after)
    g9 = "Creature-0-1-1-1-3242-00000000AA"
    chunks = ["0 session start=login schema=15 time=1000 nameplateMaxDistance=45\n"
              f"1 life 1 3242 {g9}\n"
              "2 dialog gossip n3242 1413 500 500 1",
              "0 session start=reload schema=15 time=2000 nameplateMaxDistance=45\n"
              f"1 life 4 3242 {g9}\n"
              "2 edge in 3242 4 0 0 0 1413 545 500 100 - -"]
    found = harvest.edges(harvest.records(chunks))
    if list(found) != [g9]:
        p.append(f"a GUID's life across a reload read as {sorted(map(str, found))}, want [{g9}]")
    lo, hi = harvest.wilson(5, 10)
    if harvest.wilson(0, 0) is not None or abs(lo - 0.2366) > 1e-3 or abs(hi - 0.7634) > 1e-3:
        p.append("the Wilson interval of 5 in 10 is not 23.7-76.3%")
    # a GUID kept past KEEP is a new one: its kill is taken again, the old corpse unknown
    guid = "Creature-0-1-2-3-9-000001"
    first = lua.M.Kill(lua.m, guid, 0, lua.table(npc=9, group=0))
    again = lua.M.Kill(lua.m, guid, KEEP, lua.table(npc=9, group=0))
    results = [(r["k"], r["result"], r["by"]) for r in lua.out if r["kind"] == "corpse"]
    if (first, again, results) != (1, 2, [(1, "unknown", "expire")]):
        p.append(f"2 a GUID killed again after KEEP: kills {first}, {again}, corpses {results}")
    # a corpse called empty, then opened, is lootable after all
    lua.M.Tap(lua.m, guid, False)
    lua.M.Verdict(lua.m, guid, False, 0)
    lua.M.Window(lua.m, KEEP + 5, 0, lua.lua.table_from([lua.table(guid=guid, src="npc", id=9, window="kill", copper=0, items={})]))
    results = [(r["result"], r.get("was"), r["by"]) for r in lua.out if r["kind"] == "corpse" and r["k"] == 2]
    if results != [("empty", None, "read"), ("lootable", "empty", "open")]:
        p.append(f"2 a corpse called empty and then opened said {results}")
    p += emptied()
    # a session header and a chunk's counts read back
    line = lua.M.Line(lua.table(kind="session", install="00ab", schema=1, build="1.60.1.71139", prof={393: 150, 182: 75}), 0)
    back = harvest.parse_line(line)
    if (back["install"], back["schema"], back["build"], back["prof"]) != ("00ab", 1, "1.60.1.71139", "182:75,393:150"):
        p.append(f"6 a session header reads back {back}")
    return p + lua.problems


def emptied():
    p = []
    a = "Creature-0-1-2-3-9-0000A1"
    # a lootable corpse never opened, then skinned, is counted apart, out of the rates
    lua = Lua()
    lua.M.Kill(lua.m, a, 0, lua.table(npc=9, group=0))
    lua.M.Verdict(lua.m, a, True, 0)
    lua.M.Window(lua.m, 5, 0, lua.lua.table_from([lua.table(guid=a, src="npc", id=9, window="skin", copper=0, items={})]))
    c = harvest.facts([harvest.parse_line(r["line"]) for r in lua.out])[0]["solo"][9]
    if (c.unopened, c.skinned, c.opened.n) != (1, 1, 0):
        p.append(f"2 a lootable corpse skinned unopened reads unopened {c.unopened}, skinned {c.skinned}, opened {c.opened.n}")
    return p + lua.problems


def impossible():
    """harvest.py check lists every line no game could write, and only those (M32)."""
    chunk = "\n".join(["0 session schema=11 time=1", "1 kill 5 3242 0 1411 10 10", "2 kill 5 3242 0 1411 1001 10",
                       "3 unit plate 1 0 normal 2 1411 0 0", "4 unit plate 2 -1 elite 2 1411 4 5", "5 kill 6 3242 0 1411 3 3",
                       "6 dialog quest n7 1411 3 3", "6 dialog quest n7 1411 3 3"])
    got = sorted((line.split(" ")[0], why.split(" (")[0]) for _, _, line, why in harvest.impossible({1: chunk}))
    want = [("2", "a place off its map"), ("2", "kill number 5 used before"), ("3", "a level no creature has"), ("3", "a place off its map")]
    return [] if got == want else [f"check listed {got}, want {want}"]


def anchors(inst):
    """Harvest.Anchors[inst] (addon/Harvest/Anchors.lua) as [(id, x, y, z)]."""
    lua = luagame.runtime()
    lua.execute("Harvest = {}")
    lua.execute(open(os.path.join(HERE, "..", "addon", "Harvest", "Anchors.lua"), encoding="utf-8").read())
    flat = list(lua.eval("Harvest.Anchors")[inst].values())
    return [tuple(flat[i:i + 4]) for i in range(0, len(flat), 4)]


def height(rng):
    """Model.lua's M.Height, the player's height from distances to anchors (Height.lua)."""
    p = []
    lua = Lua()

    def solve(readings):
        out = lua.M.Height(lua.lua.table_from([lua.lua.table_from(r) for r in readings]))
        return out if isinstance(out, tuple) else (out, None)

    # a fix taken in game (2026-12-02, Orgrimmar, standing): the seven nearest Kalimdor anchors'
    # distances as the game gave them agree to 0.013 yd at z 17.13
    kal = {a[0]: a for a in anchors(1)}
    live = {23: 115.1218, 35: 414.6816, 64: 1188.8497, 44: 1997.4556, 61: 2002.5582, 80: 2642.0308, 25: 2789.9434}
    for ids in ((23, 35, 64, 44), tuple(live)):
        z, ze = solve([{"x": 1666.6, "y": -4421.5, "ax": kal[i][1], "ay": kal[i][2], "az": kal[i][3], "d": live[i]} for i in ids])
        if z is None or abs(z - 17.13) > 0.05 or ze > 0.05:
            p.append(f"height: the Orgrimmar fix of anchors {ids} solved to {z} (error {ze}), not 17.13")
    # synthetic players among the real anchors, the four nearest read with noise: the height is
    # found above and below the nearest anchor, its error said within reason (noise up to twice
    # the misses measured; at 0.1 yd a lone near anchor among far ones can take the mirror height)
    for anchors_of in (anchors(0), anchors(1)):
        for _ in range(300):
            near = rng.choice(anchors_of)
            x, y = near[1] + rng.uniform(-400, 400), near[2] + rng.uniform(-400, 400)
            z = near[3] + rng.uniform(-120, 120)
            noise = rng.choice((0.0, 0.01, 0.02))
            four = sorted(anchors_of, key=lambda a: (a[1] - x) ** 2 + (a[2] - y) ** 2)[:4]
            readings = [{"x": x + rng.gauss(0, 0.01), "y": y + rng.gauss(0, 0.01), "ax": a[1], "ay": a[2], "az": a[3],
                         "d": ((a[1] - x) ** 2 + (a[2] - y) ** 2 + (a[3] - z) ** 2) ** 0.5 + rng.gauss(0, noise)} for a in four]
            got, ze = solve(readings)
            if got is None:
                p.append(f"height: no fix at {x:.1f}, {y:.1f}, {z:.1f} from {four}")
            elif abs(got - z) > max(1.0, 6 * ze):
                p.append(f"height: {got:.2f} (error {ze:.3f}) for a true {z:.2f}, noise {noise}, anchors {four}")
    # one reading cannot tell the sign; anchors all level with the player tell nothing
    one = [{"x": 0, "y": 0, "ax": 30, "ay": 40, "az": 10, "d": 51}]
    level = [{"x": 0, "y": 0, "ax": 30, "ay": 40, "az": 5, "d": 50}, {"x": 0, "y": 0, "ax": -60, "ay": 80, "az": 5, "d": 100}]
    for readings in (one, level, [dict(r, d=r['d'] + 1) for r in level]):
        if solve(readings)[0] is not None:
            p.append(f"height: {readings} gave a height {solve(readings)}")
    return p


MODE = os.path.join(HERE, "..", "addon", "Harvest", "Mode.lua")
MODE_ON = {"nameplateShowFriendlyNpcs": "1", "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1",
           "nameplateShowAll": "1"}
MODE_HIDDEN = {"nameplateMinAlpha": "0", "nameplateMaxAlpha": "0", "nameplateSelectedAlpha": "0",
               "nameplateOccludedAlphaMult": "0"}


def mode(rng):
    """Mode.lua on a stand-in of the game's settings (C_CVar, CVAR_UPDATE fired inside the set,
    as measured): random switchings of Harvest mode and its hidden plates, the player's own
    changes, logouts and logins. While the mode is on, each of its settings the player has not
    changed since holds the mode's value; once it is off, and after every logout, every setting
    holds exactly the player's own value (their first, or the last they set themselves)."""
    p = []
    for _ in range(200):
        lua = luagame.runtime()
        first = {name: rng.choice(("0", "1")) for name in MODE_ON}
        first.update({name: rng.choice(("0.6", "1", "0.4")) for name in MODE_HIDDEN})
        first["nameplateMaxDistance"] = rng.choice(("20", "45", "60"))
        lua.execute("""
            Harvest = {}
            local handlers = {}
            function Harvest.Events(_, h) for k, v in pairs(h) do handlers[k] = v end end
            function Harvest.Calm(fn) return fn end
            Fire = function(event, ...) if handlers[event] then handlers[event](...) end end
            CV = {}
            C_CVar = {
                GetCVar = function(n) return CV[n] end,
                SetCVar = function(n, v) CV[n] = tostring(v) Fire("CVAR_UPDATE", n, tostring(v)) return true end,
            }
            HarvestDB = {}
        """)
        for name, value in first.items():
            lua.globals().CV[name] = value
        lua.execute(open(MODE, encoding="utf-8").read())
        g = lua.globals()
        g.Fire("PLAYER_LOGIN")
        truth, touched, steps = dict(first), set(), []
        on = hidden = False
        for _ in range(rng.randint(1, 12)):
            act = rng.choice(("mode", "hidden", "theirs", "logout"))
            steps.append(act)
            if act == "mode":
                on = not on
                if on:
                    touched = set()
                g.HarvestDB.mode = on
                g.Harvest.ModeApply()
            elif act == "hidden":
                hidden = not hidden
                g.HarvestDB.modeHidden = hidden
                g.Harvest.ModeApply()
            elif act == "theirs":
                name = rng.choice(sorted(first))
                value = rng.choice(("0", "1", "0.5", "30", "45"))
                g.C_CVar.SetCVar(name, value)
                truth[name] = value
                touched.add(name)
                steps.append(f"{name}={value}")
            else:
                g.Fire("PLAYER_LOGOUT")
                now = {n: g.CV[n] for n in first}
                if now != truth:
                    p.append(f"mode: after logout {now}, wanted {truth} ({steps})")
                    break
                g.Fire("PLAYER_LOGIN")
            now = {n: g.CV[n] for n in first}
            if not on:
                if now != truth:
                    p.append(f"mode: off, settings {now}, wanted the player's {truth} ({steps})")
                    break
                continue
            want = dict(MODE_ON)
            if hidden:
                want.update(MODE_HIDDEN)
            for name, value in want.items():
                if name not in touched and now[name] != value:
                    p.append(f"mode: on, {name}={now[name]}, wanted {value} ({steps})")
            dist = now["nameplateMaxDistance"]
            if "nameplateMaxDistance" not in touched and float(dist) < 45:
                p.append(f"mode: on, the plates reach {dist} ({steps})")
            for name in set(first) - set(want) - {"nameplateMaxDistance"}:
                if now[name] != truth[name]:
                    p.append(f"mode: on, {name}={now[name]} changed, wanted the player's {truth[name]} ({steps})")
            if p:
                break
        if p:
            break
    return p


POIS = os.path.join(HERE, "..", "addon", "Harvest", "Pois.lua")


def graveyards():
    """Pois.lua on a stand-in of the game's map lists: a change of map writes the map's points of
    interest and no graveyard list (the server's list has not come: before schema 25 an empty one was
    written then, as known-empty, 308 times); the server's answer (REQUEST_CEMETERY_LIST_RESPONSE,
    CEMETERY_PREFERENCE_UPDATED) writes the map's graveyards, an empty answer as empty; no entrance
    record is ever written (its reader is gone)."""
    p = []
    lua = luagame.runtime()
    lua.execute("""
        Harvest = {}
        local H = Harvest
        local handlers, onMap = {}, {}
        WRITTEN = {}
        function H.Events(_, h) for k, v in pairs(h) do handlers[k] = v end end
        function H.MapChanged(_, fn) onMap[#onMap + 1] = fn end
        function H.Calm(fn) return fn end
        function H.Count() end
        function H.Read(_, v) return v end
        function H.Point(_, pos) if pos then return pos.x * 1000, pos.y * 1000 end end
        function H.Place() return MAP end
        function H.Changed() return true end
        function H.Write(rec) WRITTEN[#WRITTEN + 1] = rec end
        Fire = function(event, ...) if handlers[event] then handlers[event](...) end end
        Move = function() for _, fn in ipairs(onMap) do fn() end end
        MAP, GRAVES = 1454, nil
        C_AreaPoiInfo = { GetAreaPOIForMap = function() return { 7 } end,
            GetAreaPOIInfo = function(_, id) return { areaPoiID = id, position = { x = 0.5, y = 0.5 }, textureIndex = 3 } end }
        C_DeathInfo = { GetGraveyardsForMap = function() return GRAVES or {} end }
        C_EncounterJournal = { GetDungeonEntrancesForMap = function() return { { journalInstanceID = 226, areaPoiID = 1, position = { x = 0.1, y = 0.1 } } } end }
    """)
    lua.execute(open(POIS, encoding="utf-8").read())
    g = lua.globals()

    def kinds():
        out = [(r["kind"], len(list(r["rows"].values())) if r["rows"] else 0) for r in g.WRITTEN.values()]
        g.WRITTEN = lua.table()
        return out
    g.Move()
    g.Fire("ZONE_CHANGED_NEW_AREA")
    seen = kinds()
    if any(k == "graveyard" for k, _ in seen) or ("poi", 1) not in seen:
        p.append(f"graveyards: a change of map wrote {seen}, wanted its points of interest alone")
    g.GRAVES = lua.eval("{ { graveyardID = 5, areaPoiID = 9, position = { x = 0.2, y = 0.3 }, isGraveyardSelectable = true } }")
    g.Fire("REQUEST_CEMETERY_LIST_RESPONSE", False)
    seen = kinds()
    if seen != [("graveyard", 1)]:
        p.append(f"graveyards: the server's list wrote {seen}, wanted its one graveyard")
    g.GRAVES = lua.table()
    g.Fire("CEMETERY_PREFERENCE_UPDATED")
    seen = kinds()
    if seen != [("graveyard", 0)]:
        p.append(f"graveyards: the server's empty answer wrote {seen}, wanted an empty list")
    for event in ("PLAYER_ENTERING_WORLD", "ZONE_CHANGED", "AREA_POIS_UPDATED"):
        g.Fire(event)
    if any(k in ("entrance", "graveyard") for k, _ in kinds()):
        p.append("graveyards: an entrance, or a graveyard list unanswered, written")
    return p


WINDOWS = os.path.join(HERE, "..", "addon", "Harvest", "Windows.lua")


def variants():
    """Windows.lua's variant: an item link's suffix and bonus IDs read from its fields by their places
    (Blizzard's item string, LinkUtil and the client's own links): real links of this game, a random
    suffix as a bonus ID (Greenweave Bracers of the Owl), the modifiers after the bonuses on most loot
    (1:28:5239) neither, a suffix in its own field (-19). Before schema 27 empty fields were dropped:
    5239 read as a suffix on many items, the Owl's bonus missed."""
    p = []
    lua = luagame.runtime()
    body = open(WINDOWS, encoding="utf-8").read()
    fn = re.search(r"(?ms)^local function variant\(link\).*?^end$", body)
    if not fn:
        return ["variants: Windows.lua's variant not found"]
    variant = lua.execute(fn.group(0) + " return variant")
    cases = [
        ("Shadowcraft Gloves, a modifier after no bonus", "item:16712::::::::1:1485::1::1:28:5239:::::", (None, None)),
        ("Greenweave Bracers of the Owl, a bonus", "item:9768::::::::23:1484:::1:12720::::::", (None, "12720")),
        ("two bonuses", "item:15211::::::::30:1484:::2:6654:1691::::::", (None, "6654,1691")),
        ("a suffix in its own field", "item:15210::::::-19::30:1484:::::::::", (-19, None)),
        ("a plain item", "item:2592::::::::23:1484:::::::::", (None, None)),
    ]
    for what, link, want in cases:
        got = tuple(variant(link)) if variant(link) is not None else (None, None)
        got = got + (None,) * (2 - len(got))
        if got != want:
            p.append(f"variant, {what}: {got}, wanted {want}")
    return p


def empty_source():
    """Windows.lua on a stand-in of the game: an empty window names what its cast was aimed at only when
    that is sure: the soft target or the target as the cast was sent, whose name is the name the cast was
    sent at, still the same at the window, of the kind the cast opens. A herb cast at the soft target node
    names it with its rank; the target changed before the window, a skinning cast at an object, and a
    herb gathered with the mouse while the soft target was another node name nothing. A UI error at a
    world object keeps the words locally, never in the journal."""
    p = []
    lua = luagame.runtime()
    lua.execute("""
        Harvest = {}
        local H = Harvest
        local handlers = {}
        WRITTEN = {}
        function H.Events(_, h) for k, v in pairs(h) do handlers[k] = v end end
        function H.Count() end
        function H.Read(_, v) return v end
        function H.Place() return 1454, 500, 600 end
        function H.Group() return 0 end
        function H.HarvestRank() return 2 end
        function H.Professions(fn) fn(182, nil, 1, 0) fn(393, nil, 1, 1) fn(186, nil, 1, 2) end
        function H.Parse(guid)
            if not guid then return nil end
            local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
            return ({ GameObject = "object", Creature = "npc" })[kind], tonumber(id)
        end
        function H.Write(rec) WRITTEN[#WRITTEN + 1] = rec end
        Fire = function(event, ...) if handlers[event] then handlers[event](...) end end
        wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
        Enum = { SpellBookSpellBank = { Player = 0 } }
        C_SpellBook = { GetSpellBookItemInfo = function(i) return { spellID = ({2366, 8613, 2575})[i] } end }
        GUIDS, NAMES = {}, {}
        UnitGUID = function(unit) return GUIDS[unit] end
        UnitPlayerControlled = function() return false end
        UnitName = function(unit) return NAMES[unit] end
        GetNumLootItems = function() return 0 end
        IsFishingLoot = function() return false end
        GetTime = function() return 10 end
        GetServerTime = function() return 100 end
        GetGameMessageInfo = function() return "ERR_USE_LOCKED_WITH_SPELL_KNOWN_SI" end
        CanLootUnit = function() return false end
        -- a cast sent at a name, with these units then; the units at the window; the empty window's record
        Cast = function(spell, at, soft, softName, target, targetName, nowSoft, nowTarget)
            WRITTEN = {}
            GUIDS, NAMES = { softinteract = soft, target = target }, { softinteract = softName, target = targetName }
            Fire("UNIT_SPELLCAST_SENT", "player", at, "Cast-1", spell)
            Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", spell)
            GUIDS = { softinteract = nowSoft, target = nowTarget }
            Fire("LOOT_READY")
            Fire("LOOT_OPENED")
            Fire("LOOT_CLOSED")
            return WRITTEN[1]
        end
    """)
    lua.execute(open(MODEL, encoding="utf-8").read())
    lua.execute(open(WINDOWS, encoding="utf-8").read())
    g = lua.globals()
    g.Fire("PLAYER_LOGIN")
    lua.execute("""
        Harvest.model = Harvest.Model.new({}, Harvest.Write)
        local m = Harvest.model
        Harvest.Model.Kill(m, "corpse", 100, {npc=9, group=0})
        Harvest.Model.Verdict(m, "corpse", true, 0)
        Fire("LOOT_OPENED")
        Harvest.Model.Verdict(m, "corpse", false, 0)
        Fire("LOOT_CLOSED")
        assert(#WRITTEN == 3 and WRITTEN[3].kind=="empty" and not WRITTEN[3].src)
    """)
    node, other, wolf = "GameObject-0-1-1-1-1617-0000000001", "GameObject-0-1-1-1-1618-0000000002", "Creature-0-1-1-1-2956-0000000003"
    cases = [
        ("the soft target node", (2366, "Peacebloom", node, "Peacebloom", None, None, node, None), ("object", 1617, 2)),
        ("herbed creature", (2366, "Wolf", wolf, "Wolf", None, None, wolf, None), ("npc", 2956, 2)),
        ("mined creature", (2575, "Wolf", None, None, wolf, "Wolf", None, wolf), ("npc", 2956, 2)),
        ("the target creature skinned", (8613, "Wolf", None, None, wolf, "Wolf", None, wolf), ("npc", 2956, None)),
        ("the target changed before the window", (8613, "Wolf", None, None, wolf, "Wolf", None, "Creature-0-1-1-1-2957-0000000004"), None),
        ("a skinning cast at an object", (8613, "Peacebloom", node, "Peacebloom", None, None, node, None), None),
        ("a mouse gather, the soft target another node", (2366, "Silverleaf", other, "Peacebloom", None, None, other, None), None),
    ]
    for what, args, want in cases:
        rec = g.Cast(*args)
        got = (rec["src"], rec["id"], rec["rank"]) if rec and rec["src"] else None
        if rec is None or rec["kind"] != "empty":
            p.append(f"empty source, {what}: no empty line written")
        elif (got[:2] if got and want and want[2] is None else got) != (want[:2] if want and want[2] is None else want):
            p.append(f"empty source, {what}: {got}, wanted {want}")
    lua.execute("""
        Enum.LootSlotType = { Item = 1 }
        GetNumLootItems = function() return 1 end
        GetLootSlotType = function() return 1 end
        GetLootSlotLink = function() return "item:101" end
        GetLootSlotInfo = function() return nil, nil, 2 end
        C_Item = { GetItemInfoInstant = function() return 101 end }
        Harvest.Tap = function() end
        Harvest.UnitOf = function() return "target" end
        UnitIsDead = function() return true end
        local mob = "Creature-0-1-1-1-2956-0000000003"
        GetLootSourceInfo = function() return mob, 1 end
        for spell, kind in pairs({[2366]="herb", [2575]="mine"}) do
            local r = Cast(spell, "Wolf", mob, "Wolf", nil, nil, nil, nil)
            assert(r.src == "npc" and r.window == kind and r.items[101] == 2 and r.rank == 2)
        end
        Cast(2575, "Vein", "GameObject-0-1-1-1-1732-0000000003", "Vein")
        assert(WRITTEN[#WRITTEN].window == "kill", "node cast leaked onto corpse")
    """)
    g.WRITTEN = lua.table()
    g.GUIDS = lua.eval("{ softinteract = 'GameObject-0-1-1-1-1732-0000000003' }")
    g.HarvestDB = lua.table(on=True)
    for words in ("Requires Herbalism 175", "Requires Mining 175", "Requires Herbalism 175", None):
        g.Fire("UI_ERROR_MESSAGE", 1, words)
    g.HarvestDB.on = False
    g.Fire("UI_ERROR_MESSAGE", 1, "Not recording")
    got = [dict(r.items()) for r in g.WRITTEN.values()]
    if ([r.get("messageID") for r in got] != [1, 2, 1, None, None] or len(g.HarvestDB.messages) != 2
            or g.Harvest.ErrorText(1) != "Requires Herbalism 175" or g.Harvest.ErrorText(2) != "Requires Mining 175"
            or any(r.get("kind") != "balk" or r.get("error") != "ERR_USE_LOCKED_WITH_SPELL_KNOWN_SI"
                   or set(r) - {"kind", "src", "id", "map", "x", "y", "error", "messageID"} for r in got)):
        p.append(f"balk: {got}, expected local messages and only their IDs on records")
    return p


def travel(rng):
    """Model.lua's Travel against schedules of travel whose truth is known: walks; flights taken, a flight
    whose taxi flag the game hid and one under way at a reload; Hearthstone jumps with and without a
    loading screen (samples taken during it); instances, where the game gives no position; knockbacks;
    boats that stop at docks; stretches ended by a loading screen (M.TravelEnd); hidden speeds; and a
    stretch longer than RIDE_MAX rows. Every flight seen whole is one flew with its node and seconds,
    every jump one jump with its spell and loading seconds, every stretch carried one ride or more
    whose rows are its samples at their times, from the place before it to its last, and nothing else
    is written."""
    p = []
    lua = Lua()
    M = lua.M
    keep = M.RIDE_MAX
    for _ in range(60):
        seed = rng.randrange(1 << 30)
        r = random.Random(seed)
        M.RIDE_MAX = r.choice([keep, 7])
        clock = {"t": 100.0}
        out = []

        def emit(rec):
            rec = plain(rec)
            rec["_t"] = clock["t"]
            out.append(rec)
        state = {"s": M.Travel(emit)}
        inst, x, y = 1, 0.0, 0.0
        node = None
        seen = {}          # time -> (x, y) of every sample
        stretches = []     # [first time, last time] of each stretch carried
        carrying = [False]
        want = {"flew": [], "jump": []}
        cast = [None]  # the last spell: a jump says it, however long before

        def sample(speed=0.0, taxi=False, place=True, ride=False):
            clock["t"] += 0.25
            t = clock["t"]
            rec = {"t": t, "inst": inst, "map": inst * 10, "speed": speed, "taxi": taxi, "node": node}
            if place:
                rec.update(wx=x, wy=y, x=round(x, 3), y=round(y, 3))
                seen[round(t, 2)] = (round(x, 1), round(y, 1))
            if ride:
                if not carrying[0]:
                    stretches.append([round(t - 0.25, 2), round(t, 2)])
                stretches[-1][1] = round(t, 2)
            carrying[0] = ride
            M.TravelSample(state["s"], lua.table(**{k: v for k, v in rec.items() if v is not None}))

        def stop():
            carrying[0] = False
            sample()

        sample()
        for _ in range(r.randint(6, 14)):
            what = r.choice(["walk", "fly", "hidden", "reload", "hearth", "load", "dungeon", "knock", "boat", "unread"])
            if what == "walk":
                for _ in range(r.randint(1, 40)):
                    step = r.uniform(-3.5, 3.5)  # at most 14 yd/s
                    x += step
                    sample(speed=abs(step) / 0.25)
            elif what == "unread":
                for _ in range(r.randint(1, 10)):
                    x += r.uniform(-3, 3)
                    sample(speed=None)
            elif what in ("fly", "hidden", "reload"):
                node = r.randint(1, 400)
                sample()
                start = clock["t"] + 0.25
                if what == "reload":
                    state["s"] = M.Travel(emit)
                    cast[0] = None
                n = r.randint(4, 400)
                hide = r.randrange(n) if what == "hidden" else -1
                for i in range(n):
                    x += 7.49  # 29.96 yd/s
                    sample(taxi=None if i == hide else True)
                taken, node = node, None
                sample()
                if what == "fly":
                    want["flew"].append((taken, math.floor((clock["t"] - start) * 10 + 0.5) / 10))
            elif what == "hearth":
                spell = r.choice([8690, 556, 18960])
                M.TravelSpell(state["s"], clock["t"] + 0.1, spell)
                cast[0] = spell
                x += r.choice([1, -1]) * r.uniform(30, 9000)
                sample()
                want["jump"].append((spell, None))
            elif what == "load":
                spell = r.choice([8690, 556, 18960, 3567])
                M.TravelSpell(state["s"], clock["t"] + 0.1, spell)
                cast[0] = spell
                M.TravelEnd(state["s"], clock["t"])  # PLAYER_LEAVING_WORLD
                on = clock["t"] + 0.2
                M.TravelLoading(state["s"], on, True)
                if r.random() < 0.5:
                    inst = 3 - inst
                x += r.choice([1, -1]) * r.uniform(1, 9000)
                for _ in range(r.randint(0, 3)):
                    sample()  # during the loading screen: taken into account nowhere
                M.TravelLoading(state["s"], clock["t"] + 3.05, False)
                want["jump"].append((spell, round(clock["t"] + 3.05 - on, 2)))
                sample()
            elif what == "dungeon":
                inst += 100
                sample(place=False)
                for _ in range(r.randint(1, 10)):
                    sample(place=False)
                inst -= 100
                sample()
                want["jump"] += [(cast[0], None), (cast[0], None)]
            elif what == "knock":
                for _ in range(r.randint(1, 3)):
                    x += 3  # 12 yd/s, the player's own speed 0
                    sample(ride=True)
                stop()
            elif what == "boat":
                for leg in range(r.randint(1, 3)):
                    for _ in range(r.randint(8, 120)):
                        x += 2.5  # 10 yd/s
                        sample(ride=True)
                    for _ in range(r.randint(1, 20)):
                        stop()  # docked: nobody moves
                if r.random() < 0.3:
                    for _ in range(r.randint(8, 40)):
                        x += 2.5
                        sample(ride=True)
                    M.TravelEnd(state["s"], clock["t"])  # a loading screen ends it
                    carrying[0] = False
                    stop()
        stop()
        M.TravelEnd(state["s"], clock["t"])
        got = {k: [rec for rec in out if rec["kind"] == k] for k in ("flew", "jump", "ride")}
        if len(out) != sum(len(v) for v in got.values()):
            p.append(f"seed {seed}: other records {[o for o in out if o['kind'] not in got]}")
        flew = [(rec.get("node"), rec["seconds"]) for rec in got["flew"]]
        if flew != want["flew"]:
            p.append(f"seed {seed}: flew {flew}, want {want['flew']}")
        jumps = [(rec.get("spell"), rec.get("load")) for rec in got["jump"]]
        if jumps != want["jump"]:
            p.append(f"seed {seed}: jumps {jumps}, want {want['jump']}")
        # each ride's rows are samples at their times; each stretch is covered from its start to its end
        covered = []
        for rec in got["ride"]:
            rows = list(rec["rows"].values()) if isinstance(rec["rows"], dict) else rec["rows"]
            if len(rows) > M.RIDE_MAX + 1:
                p.append(f"seed {seed}: a ride of {len(rows)} rows, past RIDE_MAX")
            ts = []
            for row in rows:
                t = round(round((rec["_t"] - row["t"]) * 4) / 4, 2)
                if abs((rec["_t"] - row["t"]) - t) > 0.06 or seen.get(t) != (row["x"], row["y"]):
                    p.append(f"seed {seed}: a ride's row {row} is no sample at its time")
                    break
                ts.append(t)
            if ts:
                covered.append((min(ts), max(ts)))
        for first, last in stretches:
            mine = [c for c in covered if first <= c[0] and c[1] <= last]
            if not mine or min(c[0] for c in mine) != first or max(c[1] for c in mine) != last:
                p.append(f"seed {seed}: the stretch {first}..{last} is written as {mine}")
                break
        if len(got["ride"]) < len(stretches):
            p.append(f"seed {seed}: {len(got['ride'])} rides for {len(stretches)} stretches")
        if p:
            break
    M.RIDE_MAX = keep
    return p


def collector():
    """A synthetic client for the real collector files."""
    lua = luagame.runtime()
    lua.execute("""
        TOOLTIP_UPDATE_TIME = 0.2
        NOW = 10.0
        COMBAT = false
        PX, PY = 0.500, 0.500
        UNITS, SECRET, MAP = {}, {}, 1413
        function issecretvalue(v) return rawequal(v, SECRET) end
        function wipe(t) for k in pairs(t) do t[k] = nil end end
        function GetServerTime() return 1000 + math.floor(NOW) end
        function UnitOnTaxi() return TAXI == true end
        function UnitIsGhost() return GHOST == true end
        function IsMounted() return MOUNTED == true end
        function GetBuildInfo() return "1", "2" end
        function UnitRace() end
        function UnitClass() end
        function UnitFactionGroup() end
        function GetLocale() end
        function UnitLevel() end
        function GetNumGroupMembers() return 0 end
        function IsInRaid() return false end
        function GetInstanceInfo() return nil, "none" end
        C_GameRules = { GetForeverExperiencePreset = function() end, GetCurrentGameModeRecordID = function() end }
        C_CVar = { GetCVar = function(name)
            if name == "nameplateMaxDistance" then return "45.000000" end
            if name == "nameplateShowEnemies" and HIDDEN then return "0" end
            return "1"
        end }
        C_Secrets = { HasSecretRestrictions = function() return SECRETS == true end }
        C_RestrictedActions = { IsAddOnRestrictionActive = function() return RESTRICTED == true end }
        C_MapExplorationInfo = { GetExploredAreaIDsAtPosition = function() return {17} end }
        GetTime = function() return NOW end
        InCombatLockdown = function() return COMBAT end
        geterrorhandler = function() return error end
        strsplit = function(sep, s)
            local out = {}
            for part in (s .. sep):gmatch("([^" .. sep .. "]*)" .. sep) do out[#out + 1] = part end
            return unpack(out)
        end
        CreateVector2D = function(x, y) return { x = x, y = y } end
        C_Map = {
            GetBestMapForUnit = function() return MAP end, GetMapArtID = function() return MAP+1 end,
            GetPlayerMapPosition = function() return { x = PX, y = PY } end,
        }
        C_NamePlate = { GetNamePlateForUnit = function(u, includeForbidden)
            assert(includeForbidden == false)
            if UNITS[u].hidden then return nil end
            return { GetAlpha = function() return 1 end }
        end }
        C_SpellBook = { GetNumSpellBookSkillLines = function() return 1 end,
            GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = 1 } end,
            GetSpellBookItemInfo = function() return { itemType = 1, isPassive = false, spellID = 339 } end }
        function UnitPosition() return 1753.78555322, -4317.38351367, 0, 1 end
        function GetMerchantNumItems() return 0 end
        function UnitReaction() return 5 end
        function CanMerchantRepair() return true end
        Enum = { PlayerInteractionType = { Banker=1, Merchant=2 }, AddOnRestrictionType = { Combat = 1 }, SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1 }, UIMapType = { Continent = 2 } }
        C_Spell = { GetSpellInfo = function() return { minRange = 0, maxRange = 30 } end,
            IsSpellHelpful = function() return false end, IsSpellHarmful = function() return true end,
            IsSpellInRange = function(_, u) return UNITS[u] and UNITS[u].inRange end }
        CheckInteractDistance = function(u, i)
            if i == 3 and UNITS[u].hiddenRing then return SECRET end
            return UNITS[u] and UNITS[u].near and (UNITS[u].near % (2 ^ i) >= 2 ^ (i - 1)) or false end
        UnitGUID = function(u)
            if u == "player" then return "Player-1" end
            READS = (READS or 0) + 1
            if UNITS[u] and UNITS[u].forbidden then error("forbidden") end
            return UNITS[u] and UNITS[u].guid
        end
        UnitPlayerControlled = function(u) return UNITS[u] and UNITS[u].controlled end
        UnitIsDead = function(u) return UNITS[u] and UNITS[u].dead end
        UnitIsTapDenied = function(u) return UNITS[u] and UNITS[u].tap end
        UnitAffectingCombat = function(u) return UNITS[u] and UNITS[u].combat end
        UnitExists = function(u) return UNITS[u] ~= nil end
        UnitThreatSituation = function(_, u) return UNITS[u] and UNITS[u].threat end
        GetUnitSpeed = function(u) return UNITS[u] and UNITS[u].speed or 0, 7 end
        Enum.TooltipDataLineType = { QuestTitle = 1 }
        C_NamePlateManager = { IsNamePlateUnitBehindCamera = function() return false end }
        C_QuestLog = { UnitIsRelatedToActiveQuest = function() return false end }
        function UnitClassification() end
        function UnitCanAttack() end
        function UnitSex() end
        function UnitIsPVP() end
        function UnitClassBase() end
        function UnitCreatureType() end
        FRAMES = {}
        function CreateFrame()
            local f = { events = {}, scripts = {} }
            function f:Show() self.shown = true end
            function f:Hide() self.shown = false end
            function f:RegisterEvent(e) self.events[e] = true end
            function f:RegisterUnitEvent(e) self.events[e] = true end
            function f:UnregisterEvent(e) self.events[e] = nil end
            function f:UnregisterAllEvents() self.events = {} end
            function f:SetScript(k, fn) self.scripts[k] = fn end
            FRAMES[#FRAMES + 1] = f
            return f
        end
        function FIRE(event, ...)
            for _, f in ipairs(FRAMES) do
                if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
            end
        end
    """)
    for file in ("Core", "Model", "Journal", "Units", "Edges", "Path", "Layers", "Kills", "Vendors", "Recipes", "Soft", "Windows", "Travel", "Handins"):
        lua.execute(open(os.path.join(os.path.dirname(MODEL), file + ".lua"), encoding="utf-8").read())
    lua.execute("""
        local H = Harvest
        function H.Holidays() end
        function H.Professions() end
        function H.HarvestRank() end
        local height = H.State("Height")
        function H.CancelHeight()
            if height.job then FIX() end
        end
        C_SuperTrack = { GetHighestPrioritySuperTrackingType = function() end }
        function H.Height(done, rec, stationary)
            if not WAIT then return false, "unplaced" end
            local job = {stationary=stationary}
            assert(H.Write(rec, job))
            height.job = job
            function FIX(z, ze)
                height.job = nil
                done(z, ze, nil, job)
            end
            return true
        end
        LINES = {}
        H.On("test", function(rec, written, line)
            if written then LINES[#LINES+1] = line end
        end)
        function STEP()
            PX = PX + .01
            local f = H.Frame("Path")
            f.scripts.OnUpdate(f, .5)
        end
        function POLL()
            local f = H.Frame("Edges.screen")
            f.scripts.OnUpdate(f, .2)
        end
        FIRE("ADDON_LOADED", "Harvest")
        FIRE("PLAYER_ENTERING_WORLD", true)
        FIRE("LOADING_SCREEN_DISABLED")
    """)
    return lua


def snapshots():
    """Drive the real event handlers, journal and subscriber, including a delayed height."""
    p = []
    lua = collector()
    g = lua.globals()

    def step():
        g.STEP()
        return harvest.parse_line(g.LINES[len(g.LINES)])

    empty = step()
    assert empty["complete"] and empty["eligible"] and empty["rows"] == [] and empty["missing"] == 0
    g.COMBAT = True
    unavailable = step()
    assert unavailable["restricted"] and not unavailable["complete"] and unavailable["rows"] is None
    g.COMBAT, g.SECRETS = False, True
    empty = step()
    assert empty["eligible"] and empty["complete"] and empty["missing"] == 0 and empty["rows"] == []
    for i in (1, 2, 3):
        token = f"nameplate{i}"
        g.UNITS[token] = lua.table_from(dict(guid=f"Creature-0-1-1-1-3242-00000{i}", controlled=False, dead=i == 3,
                                              tap=False, combat=i == 2, threat=3 if i == 2 else None, near=0, inRange=False))
        g.FIRE("NAME_PLATE_UNIT_ADDED", token)
    one, two = g.UNITS.nameplate1, g.UNITS.nameplate2
    populated = step()
    assert populated["eligible"] and populated["complete"] and populated["missing"] == 0
    assert len(populated["rows"]) == 3
    g.SECRETS = False
    one.hidden = True
    assert step()["missing"] == 1
    one.hidden = False
    g.RESTRICTED, g.READS = True, 0
    blocked = step()
    assert blocked["rows"] is None and blocked["missing"] is None and not blocked["eligible"] and g.READS == 0
    g.RESTRICTED = False
    g.NOW, g.WAIT, g.MOUNTED = 12.345, True, True
    one.near, one.inRange = 9, True
    before = len(g.LINES)
    g.STEP()
    g.POLL()
    one.inRange = False
    g.POLL()
    one.combat, one.tap, one.threat, one.dead = True, True, 2, True
    g.FIRE("NAME_PLATE_UNIT_REMOVED", "nameplate2")
    g.FIRE("SHARD_TRANSFER")
    assert len(g.LINES) == before
    g.MAP, g.MOUNTED, g.NOW, g.WAIT = 7, False, 14.5, False
    g.FIX(12.34, .051)
    after = [harvest.parse_line(g.LINES[i]) for i in range(before + 1, len(g.LINES) + 1)]
    assert [r.get("edge", r["kind"]) for r in after] == ["at", "near", "range", "out", "layer"]
    frozen = after[0]
    assert frozen["complete"] and frozen["mounted"] and frozen["z"] == 12.3 and frozen["ze"] == .05
    assert frozen["map"] == 1413 and frozen["art"] == 1414 and frozen["ms"] == after[3]["ms"] == 12345
    assert [(r["npc"], r["life"], r["dead"]) for r in frozen["rows"]] == [(3242, 1, False), (3242, 2, False), (3242, 3, True)]
    first, second, _ = frozen["rows"]
    assert first["near"] == 9 and first["range"] == {339: 1} and not first["combat"] and not first["tap"] and first["threat"] == -1
    assert second["combat"] and second["threat"] == 3
    g.FIRE("LOADING_SCREEN_ENABLED")
    loading = step()
    assert loading["map"] == 7 and loading["loading"] and not loading["eligible"] and not loading["complete"]
    assert loading["rows"][0]["dead"] and loading["rows"][0]["tap"]
    g.FIRE("LOADING_SCREEN_DISABLED")
    one.threat, one.hiddenRing, one.inRange = g.SECRET, True, g.SECRET
    two.guid = g.SECRET
    g.FIRE("NAME_PLATE_UNIT_ADDED", "nameplate2")
    partial = step()
    assert partial["eligible"] and not partial["complete"] and partial["missing"] == 2
    assert all(partial["rows"][0][k] is None for k in ("threat", "near", "range"))
    one.forbidden = True
    assert step()["missing"] == 2
    one.forbidden, one.threat, one.hiddenRing, one.inRange = False, None, False, False
    g.FIRE("NAME_PLATE_UNIT_REMOVED", "nameplate2")
    g.HIDDEN = True
    hidden = step()
    assert not hidden["eligible"] and hidden["nameplateShowEnemies"] == "0"
    g.HIDDEN, g.TAXI = False, True
    assert not step()["eligible"]
    g.TAXI, g.GHOST = False, True
    assert not step()["eligible"]
    g.GHOST, g.WAIT = False, True
    # Vertical motion with identical x/y. An unchanged interval produces no extra sample.
    lua.execute("""
        local f = Harvest.Frame("Path")
        function VERTICAL(z)
            f.scripts.OnUpdate(f,.5)
            FIX(z,.01)
        end
    """)
    g.VERTICAL(9)
    g.VERTICAL(25.2)
    before = len(g.LINES)
    g.VERTICAL(25.2)
    assert before == len(g.LINES)
    assert [harvest.parse_line(g.LINES[i])["z"] for i in (before-1,before)] == [9,25.2]
    g.STEP()
    g.HarvestDB.on = False
    g.Harvest.Switched()
    g.HarvestDB.on = True
    g.Harvest.Switched()
    g.FIX(99, 1)
    g.WAIT = False
    resumed = step()
    assert resumed["z"] is None and resumed["complete"]
    # Identical stock twice. Only successful opens are interactions, and only a
    # completed height fix belongs to the recorded player observation.
    g.UNITS.npc = lua.table(guid="Creature-0-1-1-1-3331-0000AB", controlled=False)
    g.WAIT = True
    g.FIRE("MERCHANT_SHOW")
    g.FIRE("MERCHANT_UPDATE")
    g.FIX(6, .01)
    g.FIRE("MERCHANT_CLOSED")
    g.FIRE("MERCHANT_SHOW")
    g.FIX(None, None)
    g.FIRE("MERCHANT_CLOSED")
    g.FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 1)
    g.FIX(16.35, .02)
    g.UNITS.npc.controlled = True
    g.FIRE("MERCHANT_SHOW")
    g.WAIT = False
    g.FIRE("PARTY_KILL", "Player-1", one.guid)
    g.FIRE("PLAYER_LOGOUT")
    chunks = list(g.HarvestDB.chunks.values())
    recs = harvest.records(chunks)
    services = [r for r in recs if r["kind"] == "interaction"]
    assert [(r["what"],r["id"],r["z"],r["ze"]) for r in services] == [
        ("merchant",3331,6,.01), ("merchant",3331,None,None), ("banker",3331,16.4,.02)]
    assert services[0]["repair"] and services[0]["inst"] == 1 and services[0]["map"] == 7
    assert (services[0]["north"], services[0]["west"]) == (1753.78555322,-4317.38351367)
    surface = g.Harvest.Model.InteractionSurface
    low = surface(lua.table_from(services[0]))
    assert (low.c, low.x, low.y, low.z, low.ze) == (1, services[0]["north"], services[0]["west"], 6, .065)
    assert surface(lua.table_from(services[1])) is None
    assert len([r for r in recs if r["kind"] == "vendor"]) == 2
    epoch = chunks[-1].splitlines()
    first_sample = next(i for i, line in enumerate(epoch) if " at " in line)
    assert any(" life 1 3242 " in line for line in epoch[:first_sample])
    assert any(" rungs " in line for line in epoch[:first_sample])
    assert [line for chunk in chunks for line in chunk.splitlines() if " count " not in line] == list(g.LINES.values())
    samples = [r for r in recs if r["kind"] == "at"]
    assert [r["sample"] for r in samples] == list(range(1, len(samples) + 1))
    assert [r["ms"] for r in samples] == sorted(r["ms"] for r in samples)
    assert samples[-2]["z"] is None and samples[-1]["sample"] == resumed["sample"]
    assert harvest.layered(recs)[-1] == 3 and next(r for r in recs if r["kind"] == "kill")["ms"] == 14500
    counts = harvest.snapshot_counts(recs).values()
    assert sum(c["attempts"] for c in counts) == len(samples) and sum(c["missing"] for c in counts) == 5

    # "hold" does not pollute harvest.edge_stats ring crossings or plate reach stats
    chunks = ["0 session start=login schema=28 time=1000 nameplateMaxDistance=45\n"
              "1 rungs 339/0/36\n"
              "2 dialog gossip n3242 1413 500 500 1\n"
              "3 edge in 3242 1 0 0 0 1413 545 500 100 1 339:0 0 0 0 -1 0 7 0\n"
              "4 edge hold 3242 1 0 0 0 1413 535 520 200 1 339:0 0 0 0 -1 0 7 0\n"
              "5 edge out 3242 1 0 0 0 1413 500 544 300 1 339:0 0 0 0 -1 0 7 0"]
    st = harvest.edge_stats(harvest.edges(harvest.records(chunks)), {1413: (1000, 1000)})
    if st["in"] != [(45.0, None)] or st["out"] != [(44.0, None)] or dict(st["near"]) != {} or dict(st["rung"]) != {}:
        p.append(f"snapshots: hold affected edge_stats: {st}")

    old = harvest.records(["0 session schema=28 time=100\n3 at 1413 500 510 - - - 17 42 789"])
    assert old[1]["ms"] == 789 and "sample" not in old[1] and "rows" not in old[1]

    # Settings.lua Advanced Combat Logging status warning (never touches CVar)
    for case, combat_log, acl, has_cvar, want_warn, want_log in (
        ("off while enabled", None, "0", True, True, True),
        ("on while enabled", True, "1", True, False, True),
        ("off while disabled", False, "0", True, False, False),
        ("no C_CVar mock", True, None, False, False, True),
    ):
        lua3 = luagame.runtime()
        lua3.execute("""
            Harvest = { Kept = function() return 0 end, Switched = function() end, ModeApply = function() end }
            local H = Harvest
            HANDLERS, LABELS, LOGGED, SET_CALLS = {}, {}, 0, 0
            function H.Events(_, h) HANDLERS = h end
            LoggingCombat = function(v) if v then LOGGED = LOGGED + 1 end end
            Settings = {
                VarType = { Boolean = "boolean" },
                Default = { True = true, False = false },
                RegisterVerticalLayoutCategory = function() return {} end,
                RegisterAddOnSetting = function(_, key, _, _, _, label)
                    LABELS[key] = label
                    return { SetValueChangedCallback = function() end }
                end,
                CreateCheckbox = function() end,
                RegisterAddOnCategory = function() end,
            }
        """)
        g3 = lua3.globals()
        g3.HarvestDB = lua3.table_from({} if combat_log is None else {"combatLog": combat_log})
        if has_cvar:
            g3.C_CVar = lua3.table_from({
                "GetCVar": lambda n: acl if n == "advancedCombatLogging" else "0",
                "SetCVar": lua3.eval("function() SET_CALLS = SET_CALLS + 1 end"),
            })
        lua3.execute(open(os.path.join(HERE, "..", "addon", "Harvest", "Settings.lua"), encoding="utf-8").read())
        g3.HANDLERS["PLAYER_LOGIN"]()
        label = g3.LABELS["HARVEST_COMBAT_LOG"]
        has_warn = "Advanced Combat Logging" in label
        if has_warn != want_warn or (g3.LOGGED > 0) != want_log or g3.SET_CALLS != 0:
            p.append(f"settings ({case}): label={label!r}, logged={g3.LOGGED}, set_calls={g3.SET_CALLS}")
    return p


def rerun_height():
    lua = collector()
    lua.execute("""
        Enum.SuperTrackingMapPinType = {TaxiNode=1}
        Enum.SuperTrackingType = {Quest=1,UserWaypoint=2,Content=3,Vignette=4,MapPin=5}
        function debugprofilestop() return 0 end
        function IsFalling() return false end
        local function none() end
        C_SuperTrack = {
            GetHighestPrioritySuperTrackingType=function() if PIN then return 5 end end,
            GetSuperTrackedQuestID=none, IsSuperTrackingUserWaypoint=none, GetSuperTrackedContent=none,
            GetSuperTrackedVignette=none, GetSuperTrackedMapPin=function() if PIN then return 1,PIN end end,
            SetSuperTrackedMapPin=function(_,id) assert(not COMBAT) PIN=id end,
            ClearSuperTrackedMapPin=function() assert(not COMBAT and not FAILED) PIN=nil end,
        }
        C_Navigation={GetDistance=function() return PIN == 1 and 20 or 10 end}
        function UnitPosition() return 0,0,0,1 end
        Harvest.Anchors={[1]={1,0,0,0, 2,0,0,10}}
        function TICK()
            for i=1,6 do
                NOW=NOW+.01
                local frame=Harvest.Frame("Height")
                if frame.shown then frame.scripts.OnUpdate() end
            end
        end
    """)
    with open(os.path.join(os.path.dirname(MODEL), "Height.lua"), encoding="utf-8") as src:
        height = src.read()
    lua.execute(height)
    lua.execute("""
        STEP()
        FIRE("SHARD_TRANSFER")
        assert(PIN and #LINES==1 and not Harvest.Write({kind="at"},{}))
    """)
    lua.execute(height)
    lua.execute("""
        TICK()
        assert(not PIN and not Harvest.State("Journal").fix and not Harvest.State("Height").job)
        STEP()
        FIRE("SHARD_TRANSFER")
        TICK()
        assert(not PIN and #LINES==5)
        local solve = Harvest.Model.Height
        Harvest.Model.Height = function() error("solver") end
        STEP()
        TICK()
        Harvest.Model.Height = solve
        assert(not PIN and not Harvest.State("Journal").fix)
        STEP()
        COMBAT=true
        FIRE("PLAYER_REGEN_DISABLED")
        assert(PIN and not Harvest.State("Journal").fix)
        COMBAT=false
        FIRE("PLAYER_REGEN_ENABLED")
        assert(not PIN)
        STEP()
        FAILED=true
        FIRE("CVAR_UPDATE","nameplateMaxDistance")
        assert(PIN and Harvest.State("Height").pending and not Harvest.State("Journal").fix)
        FAILED=false
        FIRE("PLAYER_REGEN_ENABLED")
        assert(not PIN and not Harvest.State("Height").pending)

        local calls = 0
        function GetServerTime() calls=calls+1 return 10000-calls end
        STEP()
        assert(calls==1)
        Harvest.On("nested", function(rec)
            if rec.kind=="at" then Harvest.Write({kind="level", level=42}) end
        end)
        NOW=NOW+901
        FIRE("SHARD_TRANSFER")
        TICK()
        assert(HarvestDB.seq==2 and HarvestDB.chunks[2]:find("901 layer"))
        assert(Harvest.OpenLines()[2]=="0 level 42")
        STEP()
        FIRE("PLAYER_LOGOUT")
        assert(not PIN)
    """)
    g = lua.globals()
    recs = [harvest.parse_line(s) for s in g.LINES.values()]
    assert [r["kind"] for r in recs[:5]] == ["session", "at", "layer", "at", "layer"]
    assert recs[1]["z"] is None and recs[3]["z"] == 20
    db = plain(g.HarvestDB)
    harvest.verified_prefix(db, db["chunks"])
    assert list(g.LINES.values()) == [s for _, c in sorted(db["chunks"].items()) for s in c.splitlines() if " count" not in s]


def evidence():
    lua = collector()
    lua.execute("""
        local H = Harvest
        function H.Professions(fn) fn(165, 80) end
        C_TradeSkillUI = {
            GetRecipeInfo=function(id) return {recipeID=id, learned=id~=99} end,
            GetTradeSkillLineForRecipe=function(id) return id==9850 and 134 or 165 end
        }
        for _, spell in ipairs({9850,99,2152}) do FIRE("UNIT_SPELLCAST_SUCCEEDED","player","Cast",spell) end
        assert(#LINES==2 and LINES[2]:find(" craft 2152 "))
        local creature = "Creature-0-1-1-1-123-1"
        local u = { guid=creature, controlled=true, dead=true }
        UNITS.target,UNITS.npc = u,u
        FIRE("MERCHANT_SHOW")
        FIRE("NAME_PLATE_UNIT_ADDED",SECRET)
        UNITS.softenemy = {guid=SECRET}
        FIRE("PLAYER_SOFT_ENEMY_CHANGED")
        assert(#LINES==2)
        Enum.LootSlotType = {Item=1,None=0}
        function GetNumLootItems() return 1 end
        function GetLootSlotType() return 1 end
        function IsFishingLoot() return false end
        function GetLootSlotLink() return LINK end
        function GetLootSlotInfo() return nil,nil,2 end
        function GetLootSourceInfo() return creature,1 end
        C_Item = {GetItemInfoInstant=function() return 9768 end}
        function loot()
            LINK=SECRET
            FIRE("LOOT_READY")
            LINK="item:9768::::::::23:1484:::1:12720::::::"
            FIRE("LOOT_OPENED")
            FIRE("LOOT_CLOSED")
        end
        loot()
        u.controlled,u.dead=false,SECRET
        loot()
        assert(not table.concat(LINES):find(" kill "))
        u.dead=true
        loot()
        loot()
        UNITS.nameplate1=u
        u.forbidden=true
        H.State("Edges").plates.nameplate1=false
        POLL()
        u.forbidden=false
        POLL()
        assert(H.Life(creature))
        GetMerchantNumItems=function() return SECRET end
        FIRE("MERCHANT_SHOW")
        assert(not table.concat(LINES):find(" vendor "))
        GetMerchantNumItems=function() return 0 end
        FIRE("MERCHANT_UPDATE")
        assert(table.concat(LINES):find(" vendor "))
        UNITS.questnpc=u
        function GetQuestID() return 27 end
        function GetNumQuestItems() return SECRET end
        function GetNumQuestRewards() return SECRET end
        function GetNumQuestChoices() return 0 end
        C_QuestInfoSystem = {GetQuestRewardCurrencies=function() return {} end, GetQuestRewardSpells=function() return {} end}
        function GetRewardMoney() return 0 end
        function GetRewardXP() return 0 end
        function GetRewardSkillPoints() end
        FIRE("QUEST_PROGRESS")
        FIRE("QUEST_COMPLETE")
        function GetNumQuestItems() return 0 end
        FIRE("QUEST_PROGRESS")
        FIRE("QUEST_COMPLETE")
        assert(not table.concat(LINES):find(" handin "))
        function GetNumQuestRewards() return 0 end
        FIRE("QUEST_COMPLETE")
        FIRE("QUEST_COMPLETE")
    """)
    recs = [harvest.parse_line(s) for s in lua.globals().LINES.values()]
    assert [r["quest"] for r in recs if r["kind"]=="handin"] == [27]
    assert [r["items"] for r in recs if r["kind"]=="loot" and r["src"]=="npc"] == [{9768:2}]
    assert len([r for r in recs if r["kind"]=="variant" and r["src"]=="npc"]) == 1


def journal_queries():
    import io
    import json
    import tempfile
    from pathlib import Path
    from unittest.mock import patch
    from contextlib import redirect_stdout

    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        save = root / "synthetic.lua"
        first = "0 session time=10 install=A schema=31 start=login\n1 level 41\n2 count"
        second = "0 session time=20 install=A schema=31 start=chunk\n3 level 42\n4 count"

        def put(generation="G", corrupt=0):
            lua = Lua()
            m = lua.table(bytes=0, roots={})
            for n, text in enumerate((first, second), 1):
                lua.M.Commit(m, n, len(text), lua.M.Digest(text))
            save.write_text('HarvestDB={["install"]="A",["seq"]=2,["chunks"]={%s,%s},'
                            '["manifest"]={["install"]="A",["generation"]="%s",["cut"]=2,'
                            '["bytes"]=%d,["root"]=%d,["roots"]={%d,%d}}}' %
                            (json.dumps(first), json.dumps(second), generation, m.bytes, m.root, m.roots[1]+corrupt, m.root))

        def reject():
            try:
                journal.refresh()
            except ValueError:
                return
            raise AssertionError("accepted unverified prefix")

        with patch.object(harvest.saves, "newest", return_value=save), patch.object(harvest, "store", return_value=root):
            put()
            journal = harvest.Journal()
            journal.refresh()
            last = journal.select("level")[-1]
            assert last["at"] == 23
            with patch.object(harvest.saves, "variables", side_effect=AssertionError), patch.object(harvest, "parse_line", side_effect=AssertionError):
                journal.refresh()
                assert journal.select("level offer")[-1] is last
            older, later = root / "1.txt", root / "2.txt"
            later.write_bytes(second.encode())
            reject()
            older.write_bytes(first.encode())
            journal.refresh()
            assert journal.select("level")[-1] is last
            older.write_bytes(first.replace("41","40").encode())
            reject()
            older.write_bytes(first.encode())
            tail = root / "3.txt"
            tail.write_bytes(second.encode())
            reject()
            tail.unlink()
            put(corrupt=1)
            reject()
            put("H")
            journal.refresh()
            assert journal.prefix["generation"] == "H" and journal.select("level")[-1] is not last
            (root / "0.txt").write_text("0 session start=carried time=1")
            journal.refresh()
            assert list(journal.chunks) == [0,1,2]
            save.write_text("HarvestDB={}")
            journal.refresh()
            assert not journal.chunks

    journal.db = {"install":"A", "schema":31}
    journal.chunks = {3: "0 session schema=31 install=A time=1\n1 container 42 - - - 1\n"
                         "1 trainer 42 1 2 3 0 - -/10/1/2/available/99,-/2/1/2/available/98,99/4/1/2/available/- 4 3\n"
                         "3 unit plate 42 99"}
    point = {"kind": "at", "map": 1, "x": 0, "y": 0, "as": None}
    walk = [point, {"kind": "session", "start": "chunk"}, dict(point, x=3, y=8),
            {**point, "x": 10, "as": "taxi"}, dict(point, y=30)]
    with patch.object(harvest, "map_yards", return_value={1: (1000, 500)}), redirect_stdout(io.StringIO()) as out:
        harvest.print_path(walk)
    assert "on foot 5.0 yd" in out.getvalue()

    with tempfile.TemporaryDirectory() as folder, patch.object(harvest.game, "addons", return_value=None):
        import item_availability
        file = Path(folder) / "Availability.lua"
        rows = item_availability.derive({1: {"defined:eglink-quest": "Reward"},
                                         2: {"observed:eglink-use": "Used"},
                                         3: {"observed:harvest-loot": "Found"}},
                                        {1: {"makes": [(4, 1)], "spell": 1}})
        item_availability.publish(rows, "fixture", file)
        contents = file.read_text()
        for i, label in enumerate(("EG Link quest data", "Recorded by EG Link players", "Recorded in play", "Game data only"), 1):
            assert f"{i}\t{label}\t" in contents
    requests = [["rates"], ["trainers"], ["check"], ["bad-action"], ["trainers","98"]]
    stdin = io.TextIOWrapper(io.BytesIO("".join(json.dumps(q)+"\n" for q in requests).encode()))
    with patch.object(sys, "stdin", stdin), patch.object(journal, "refresh"), redirect_stdout(io.StringIO()) as out:
        harvest.serve(journal)
    replies = [json.loads(line) for line in out.getvalue().splitlines()]
    assert [code for code, _ in replies] == [0,0,0,1,0], replies
    assert "1 busy" in replies[0][1] and "0 item trials, 0 coin trials" in replies[0][1]
    assert all(s in replies[1][1] for s in ("item 99", "item 98", "spell 99", "10 training points"))
    assert "chunk 3 line 4" in replies[2][1] and "item 99" not in replies[4][1]


def main():
    journal_queries()
    rerun_height()
    evidence()
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    base = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    failed = 0
    for line in (fixed() + impossible() + height(random.Random(base)) + mode(random.Random(base))
                 + travel(random.Random(base)) + graveyards() + empty_source() + variants() + snapshots()):
        failed += 1
        print("fixed:", line)
    print(f"seeds {base} to {base + runs - 1} (one again: python -I tools/guard.py tools/test_harvest.py 1 <seed>)")
    for seed in range(base, base + runs):
        problems = World(random.Random(seed)).run() + Pouches().run(random.Random(seed)) + State().run(random.Random(seed))
        if problems:
            failed += 1
            if failed <= 8:
                print(f"seed {seed}:")
                for line in problems[:6]:
                    print("   ", line)
    print(f"{runs - min(failed, runs)}/{runs} schedules held every invariant")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
