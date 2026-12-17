"""What Harvest's journal says: this player's rates, the stage-0 measurements, the path.

    python -I tools/guard.py tools/harvest.py            everything below
    (an [id] may be several IDs, each answered on one read of the journal: never a loop of calls)
    python -I tools/guard.py tools/harvest.py rates [npc id]
                                          per source, each rate with its 95% Wilson interval
    python -I tools/guard.py tools/harvest.py measure    the measurements built into the collector
    python -I tools/guard.py tools/harvest.py path       the ground walked, per map
    python -I tools/guard.py tools/harvest.py compare    its kills beside WowCompanion_Loot's kill log, and its
                                          creature rates beside Loot's tallies
                                          (tools/farm.py) for the same creatures
    python -I tools/guard.py tools/harvest.py vendors [id]   what each vendor opened sells (id: an npc or an item)
    python -I tools/guard.py tools/harvest.py stock [id]     each limited item's stock at every visit, and what that
                                          bounds its restock to (id: an npc or an item)
    python -I tools/guard.py tools/harvest.py trainers [id]  what each trainer opened teaches (id: an npc or a spell)
    python -I tools/guard.py tools/harvest.py handins [item] what each hand-in of one kind of item gives
    python -I tools/guard.py tools/harvest.py vignettes [id] each vignette seen and where (id: a vignette, npc or object)
    python -I tools/guard.py tools/harvest.py questgivers [id]  the quests each map offers, where their givers stand
                                          (id: a map or a quest)
    python -I tools/guard.py tools/harvest.py offers [id]    the quests each giver's windows showed, offered or the
                                          player's (id: an npc, object or quest)
    python -I tools/guard.py tools/harvest.py taxis [id]     the flight masters on each map (id: a map or a node)
    python -I tools/guard.py tools/harvest.py pois [id]      the points of interest on each map (id: a map or a POI)
    python -I tools/guard.py tools/harvest.py respawns [npc] each kill and the creatures of its ID first seen after
                                          it, nearer and nearer its spot, with the seconds between
    python -I tools/guard.py tools/harvest.py edges [npc]    each creature's plate coming and going and interaction distances
                                          crossed, in yards from where its dialog opened, and how they spread
    python -I tools/guard.py tools/harvest.py recipes [character]  the recipes each character knows per
                                          profession, its rank, and when each cooldown is ready
    python -I tools/guard.py tools/harvest.py quest <ids or title> [--blizzard]  objectives apart from rewards, cache links, observed order and dated personal state
    python -I tools/guard.py tools/harvest.py quests [character]   each character's completed quests and when,
                                          its level-ups, and its quest log as last read
    python -I tools/guard.py tools/harvest.py reps [character]     each character's reputation standings, and
                                          when each reaction changed
    python -I tools/guard.py tools/harvest.py check      lines no game could have written: a place off its map,
                                          a kill number used twice, a creature level outside
                                          1 to 63 (-1, a boss's, allowed);
                                          each listed, none dropped

It reads HarvestDB from the newest SavedVariables (written at a reload or logout), every
chunk kept there, and the companion's copy (src/harvest.rs) of each chunk
tools/harvest_archive.py pruned from it, each verified against the save's manifest.
tools/plan.py and tools/recipes.py read it too. A vendor's or trainer's
price is kept by the NPC's reaction to whoever read it, the highest seen being the least
discounted, never the newest. `measure` and `respawns` read the layer stretches (layered): cut
at each layer move, instance and group change. `respawns` goes by place: a GUID names a life,
never its spawn point (plan.md m3). IDs only: the journal holds no names (player/research/data-harvest/plan.md).

A creature's rate per kill is two steps (plan.md, 3.2), solo kills only:

    P(item per kill) = lootable / (lootable + empty)  x  corpses with the item / corpses opened

so a corpse left unopened is neutral and an empty one counts. The first step is over the
kills whose corpse the game answered for and whose tap was read (not another player's): a
corpse with loot is known without its tap and an empty one is not, so kills with the tap
unread would lean to "lootable". Its interval is the product of the two steps' Wilson
intervals, each at 97.5%, which holds 95% between them. In a group an unlootable corpse may
be another player's, so a group's rate is per opened corpse only, and reads high.

Not yet told apart: a quest item drops only while its objective is open, and which item an
objective asks for is in the quest data the cache reader will bring (stage 4); until then a
quest item's rate here is over every corpse, and reads low.
"""
import collections
import glob
from hashlib import sha256
import io
import json
import math
import os
import re
import sys
import time
from collections import Counter, defaultdict
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import saves  # noqa: E402
from lupa import lua51  # noqa: E402


def _journal_schema():
    lua = lua51.LuaRuntime()
    lua.execute("Harvest = {}")
    model = Path(__file__).resolve().parents[1] / "addon/Harvest/Model.lua"
    schema = lua.execute(model.read_bytes()).Schema

    def columns(kinds):
        return {kind: [names[i] for i in range(1, len(names) + 1)] for kind, names in kinds.items()}

    older = {version: columns(kinds) for version, kinds in schema.BEFORE.items()}
    return schema.version, columns(schema.FIELDS), columns(schema.ROWS), older, set(schema.FLAGS), dict(schema.SOURCES)


SCHEMA, FIELDS, ROWS, BEFORE, FLAGS, SOURCES = _journal_schema()
HEADERS = {"session", "count"}  # key=value lines
WORDS = {"result", "by", "window", "via", "class", "what", "as", "open", "state", "error", "edge", "guid", "soft"}  # kept as text
VISIBILITY = [name for name in FIELDS["at"] if name.startswith("nameplate")]
WORDS.update(VISIBILITY)
TABLES = {"items", "currencies", "rewards", "choices", "range", "events"}  # {id: n}, empty for "-"
LISTS = {"add", "drop", "objectives", "creatures", "area", "bonus", "shiftedBonus", "quests", "spells", "hops"}  # numbers joined by "," (a row's by "+"), empty for "-"
Z95, Z975 = 1.959964, 2.241403


def number(text):
    try:
        return int(text)
    except ValueError:
        try:
            return float(text)
        except ValueError:
            return text


def value(name, word, pair=":", sep=",", schema=SCHEMA):
    """One field's word as its value; None for "-" (not known); a table empty for "." (known to
    hold nothing; before schema 12 "-" was both, read as empty); a list (text its writer joined)
    empty for "-", which its writers give for none."""
    empty = word == "." or (word == "-" and schema < 12)
    if name in TABLES:
        return {} if empty else None if word == "-" else {int(i): int(n) for i, n in (p.split(pair) for p in word.split(sep))}
    if name in LISTS:
        return [] if word == "-" else [int(n) for n in re.split("[,+]", word)]
    if word == "-":
        return None
    if name in FLAGS:
        if word not in ("0", "1"):
            raise ValueError(f"invalid {name} flag")
        return word == "1"
    if name in WORDS:
        return word
    return number(word)


def parse_line(line, schema=SCHEMA):
    """One journal line of a chunk in `schema` as a record: its `dt`, `kind` and fields; None
    for an unknown value."""
    dt, kind, *words = line.split(" ")
    rec = {"dt": number(dt), "kind": kind}
    if kind in HEADERS:
        for word in words:
            key, _, v = word.partition("=")
            if key in TABLES:
                rec[key] = value(key, v)  # only schema 18 on writes one
                continue
            rec[key] = None if v == "-" else int(v) if key != "install" and v.lstrip("-").isdigit() else v
        return rec
    if not 1 <= schema <= SCHEMA:
        raise ValueError(f"unsupported journal schema {schema}")
    fields = BEFORE.get(schema, {}).get(kind) or FIELDS.get(kind, [])
    for name, word in zip(fields, words):
        if name == "source":
            rec["src"], rec["id"] = (None, None) if word == "-" else (SOURCES[word[0]], int(word[1:]))
        elif name == "rows":
            rec[name] = [] if word == "." or (word == "-" and schema < 12) else None if word == "-" else [
                {n: value(n, w, "*", "+", schema=schema) for n, w in zip(ROWS[kind], row.split("/"))} for row in word.split(",")]
        else:
            rec[name] = value(name, word, schema=schema)
    return rec


def events(chunks):
    """Lines with their session context. A new chunk resets both clock and schema."""
    for text in chunks:
        began, schema = None, 1
        for line in text.split("\n"):
            if not line:
                continue
            kind = line.split(" ", 2)[1]
            if kind == "session":
                header = parse_line(line, schema)
                began, schema = header.get("time"), header.get("schema") or 1
                line = header
            yield kind, (line, schema, began)


def decode(event):
    line, schema, began = event
    rec = line if isinstance(line, dict) else parse_line(line, schema)
    rec["at"] = began + rec["dt"] if began is not None else None
    return rec


def records(chunks):
    """Every record in journal order with server time when known."""
    return [decode(event) for _, event in events(chunks)]


def store(db):
    """The folder the companion copies the journal's chunks into (src/harvest.rs)."""
    return os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "harvest", str(db.get("install")))


class Chunk:
    """A closed chunk has its own session headers and never depends on its neighbours."""

    def __init__(self, text):
        self.pending = defaultdict(list)
        self.index = {}
        for pos, (kind, event) in enumerate(events([text])):
            self.pending[kind].append((pos, event))
        self.count = sum(map(len, self.pending.values()))

    def select(self, kinds):
        rows = []
        for kind in kinds or self.pending.keys() | self.index.keys():
            if kind in self.pending:
                self.index[kind] = [(pos, decode(event)) for pos, event in self.pending[kind]]
                del self.pending[kind]
            rows.extend(self.index.get(kind, ()))
        rows.sort()
        return (row for _, row in rows)


def numbered(values):
    return dict(enumerate(values, 1)) if isinstance(values, list) else values


def digest(data, root=1):
    """Model.Digest on decoded wire bytes."""
    for byte in data:
        root = (root * 65599 + byte) % 4294967291
    return root


def closed(text, install, seq):
    head = parse_line(text.partition("\n")[0])
    if (head["kind"] != "session" or head["dt"] != 0 or head.get("time") is None
            or not install or head.get("install") != install or not 1 <= head.get("schema", 1) <= SCHEMA
            or parse_line(text.rpartition("\n")[2])["kind"] != "count"
            or re.search(r"\n\d+ session |\n\d+ count[^\n]*\n", text)):
        raise ValueError(f"invalid closed journal chunk {seq}")
    return head


def verified_prefix(db, chunks, through=None):
    """The journal's identity through chunk `through` (all of it by default). `chunks` is the whole journal
    (journal_chunks': the save's, and the archive's copy of each chunk pruned from the save), every link
    verified against the save's manifest wherever its bytes came from. A filename alone cannot recover a
    missing chunk."""
    install, seq = db.get("install"), db.get("seq")
    m = db.get("manifest") or {}
    generation = m.get("generation")
    roots = numbered(m.get("roots") or {})
    if (not isinstance(install, str) or not re.fullmatch(r"[A-Za-z0-9_-]+", install)
            or not isinstance(generation, str) or not generation or m.get("install") != install
            or type(seq) is not int or seq < 0 or m.get("cut") != seq or len(roots) != seq):
        raise ValueError("incomplete journal generation or sequence")
    missing = sorted(set(range(1, seq+1)) - set(chunks))
    if missing:
        raise ValueError(f"journal chunks {missing[0]}..{missing[-1]} ({len(missing)}) in neither the save nor the archive")
    if len(chunks) != seq:
        raise ValueError(f"the archive holds chunks past the save's {seq}")
    if through is None:
        through = seq
    if not 0 <= through <= seq:
        raise ValueError("journal prefix past the save")
    root, size, strong = 1, 0, sha256()
    for n in range(1, through+1):
        text = chunks[n]
        closed(text, install, n)
        raw = text.encode()
        size += len(raw)
        root = digest(f"{n}:{len(raw)}:{digest(raw)};".encode(), root)
        if roots.get(n) != root:
            raise ValueError(f"journal digest mismatch at chunk {n}")
        strong.update(f"{n}:{len(raw)}:".encode())
        strong.update(raw)
    if through == seq and (size != m.get("bytes") or (seq and root != m.get("root"))):
        raise ValueError("journal manifest does not match its prefix")
    return dict(install=install, generation=generation, seq=through, root=root, sha256=strong.hexdigest())


def carried(text, install):
    """The carried import, chunk 0 of the archive: sessions carried from this install or none."""
    if not text:
        raise ValueError("empty carried archive")
    for i, line in enumerate(text.splitlines()):
        if i == 0 or line.split(" ", 2)[1] == "session":
            head = parse_line(line)
            if (head["kind"] != "session" or head.get("start") != "carried"
                    or head.get("install", install) != install):
                raise ValueError("invalid carried archive origin")
    return text


def archive(db):
    """The companion's copies of the save's chunks (src/harvest.rs, their one writer): {path: bytes}."""
    return {p: p.read_bytes() for p in sorted(Path(store(db)).glob("*.txt")) if p.stem.isdigit()}


def journal_chunks(db, archive):
    """The journal's identity and its chunks by number: the save's, the archive's copy (archive()'s) of each
    one tools/harvest_archive.py pruned from the save, and the carried import at zero. A chunk in both is the
    same bytes in both."""
    install = db.get("install")
    chunks = dict(numbered(db.get("chunks") or {}))
    for path, raw in archive.items():
        n = int(path.stem)
        if path.stem != str(n):
            raise ValueError(f"ambiguous archive sequence {path.name}")
        if n == 0:
            chunks[0] = carried(raw.decode(), install)
        elif n not in chunks:
            chunks[n] = raw.decode()
        elif raw != chunks[n].encode():
            raise ValueError(f"archive conflict at chunk {n}")
    return verified_prefix(db, {n: text for n, text in chunks.items() if n}), dict(sorted(chunks.items()))


def archive_prefix(paths, journal, install):
    """A snapshot of numbered chunk files that is a prefix of `journal` (journal_chunks'), and its carried import."""
    result = {}
    for expected, path in enumerate((p for p in paths if p.stem != "0"), 1):
        if path.stem != str(expected) or expected not in journal or path.read_bytes() != journal[expected].encode():
            raise ValueError(f"archive conflict or gap at chunk {path.stem}")
        result[expected] = journal[expected]
    for path in paths:
        if path.stem == "0":
            result[0] = carried(path.read_bytes().decode(), install)
    return dict(sorted(result.items()))


class Journal:
    """Index only verified bytes, sharing decoded rows within one generation."""

    def __init__(self):
        self.path = self.save = self.key = self.db = self.prefix = None
        self.copied_through = 0  # the last chunk n with the companion's copy of every chunk 1..n
        self.chunks = {}
        self.index = {}

    def refresh(self):
        path = saves.newest("Harvest")
        if not path:
            self.__init__()
            return
        raw = Path(path).read_bytes()
        save, db = sha256(raw).digest(), self.db
        if save != self.save:
            db = saves.variables(raw.decode("utf-8-sig")).get("HarvestDB")
            if not db:
                self.__init__()
                return
        copies = archive(db)
        key = sha256(save)
        for p, data in copies.items():
            key.update(f"{p.name}:{len(data)}:".encode())
            key.update(data)
        if key.digest() == self.key:
            return
        prefix, chunks = journal_chunks(db, copies)
        numbers, copied_through = {int(p.stem) for p in copies}, 0
        while copied_through + 1 in numbers:
            copied_through += 1
        if not self.prefix or self.prefix["generation"] != prefix["generation"]:
            self.index.clear()
        else:
            self.index = {n: index for n, index in self.index.items() if self.chunks[n] == chunks.get(n)}
        self.path, self.save, self.key, self.db, self.prefix, self.chunks = path, save, key.digest(), db, prefix, chunks
        self.copied_through = copied_through

    def select(self, kinds):
        wanted = {"session", *kinds.split()} if kinds else None
        rows = []
        for seq, text in self.chunks.items():
            if seq not in self.index:
                self.index[seq] = Chunk(text)
            rows.extend(self.index[seq].select(wanted))
        return rows


def numbered_journal():
    """Verified HarvestDB chunks by sequence, with carried imports at zero."""
    source = Journal()
    source.refresh()
    return source.db, source.chunks


def journal():
    db, chunks = numbered_journal()
    return db, list(chunks.values())


def read():
    """Every record of the journal, in order ([] without one)."""
    return records(journal()[1])


def lists(recs, kind, money):
    """Each NPC's vendor or trainer list by its records: {npc: {service ID: row}}, each row
    with `at`, when it was last seen. A list with nothing left out (and, for a trainer, its
    available and unavailable services both shown) is the whole list and replaces what the NPC had; any other only adds and
    updates rows, since what it lacks proves nothing (Errands' Sellers.lua keeps its index
    by the same rule). A vendor's old `filtered` flag is ignored: Forever's merchant window
    has none, and the API's answer marked every list (2026-12-02).
    A price falls with the buyer's standing with the NPC (the Fable audit's 1), so each row's
    `money` field (price, cost) is by reaction: `<money>s` {reaction: copper} over every list
    of the NPC (None: not told; a list before schema 12 takes the reaction of a sighting of the
    NPC earlier in its session, the same reading), and `<money>` the highest of them, the least
    discounted seen, never the newest."""
    out, by, react = {}, {}, {}
    for rec in recs:
        if rec["kind"] == "session":
            react = {}
        elif rec["kind"] == "unit" and rec.get("reaction") is not None:
            react[rec["npc"]] = rec["reaction"]
        if rec["kind"] != kind:
            continue
        reaction = rec.get("reaction")
        if reaction is None:
            reaction = react.get(rec["npc"])
        if rec["rows"] is None:
            continue
        whole = not rec["hid"] and (kind == "vendor" or rec["filtered"] is False)
        rows = {} if whole else out.get(rec["npc"], {})
        for row in rec["rows"]:
            ident = row.get("item")
            if kind == "trainer":
                ident = row["spell"] if row["spell"] is not None else f"item:{ident}"
                row = dict(row, type=rec.get("type"))
            seen = by.setdefault((rec["npc"], ident, rec.get("type")), {})
            if row[money] is not None:
                seen[reaction] = row[money]
            rows[ident] = dict(row, at=rec["at"], **{money + "s": dict(seen), money: max(seen.values(), default=None)})
        out[rec["npc"]] = rows
    return out


def reactions(recs):
    """{(character, npc): reaction} each NPC's reaction to each character (the session header's
    `character`), the newest the journal holds: a vendor's or trainer's list, or a sighting."""
    out, who = {}, None
    for rec in recs:
        if rec["kind"] == "session":
            who = rec.get("character")
        elif rec["kind"] in ("vendor", "trainer", "unit") and rec.get("reaction") is not None:
            out[(who, rec.get("npc"))] = rec["reaction"]
    return out


def vendors(recs):
    """What each vendor sells: {npc: {item: row}}, a row's price in copper for its stack,
    stock -1 for unlimited, and its extended cost (items, currencies: {id: n})."""
    return lists(recs, "vendor", "price")


def trainers(recs):
    """Services by spell number or item:<number>. Pet trainers charge training points. Each row includes the level and
    skill rank it needs and its state (available, unavailable). Rows of services already
    known ("used") are wrong in this game (player/research/data-harvest/fields.md) and left out."""
    return {npc: {s: r for s, r in rows.items() if r["state"] != "used"}
            for npc, rows in lists(recs, "trainer", "cost").items()}


def handins(recs):
    """What a hand-in of one kind of item gives: {item: {"n": how many it asks, "currencies":
    {id: n}, "quest", "at"}}, the newest offer for each item."""
    out = {}
    for rec in recs:
        if rec["kind"] == "handin" and len(rec["items"] or {}) == 1:
            (item, n), = rec["items"].items()
            out[item] = {"n": n, "currencies": rec["currencies"], "quest": rec["quest"], "at": rec["at"]}
    return out


def offers(recs):
    """The quests each giver's windows showed: {(src, id): {quest: {"state", "window", "at"}}},
    each quest as last seen. Rows only add: a list is what this character was offered then
    (quests done or out of reach are not in it), not all the giver has."""
    out = defaultdict(dict)
    for rec in recs:
        if rec["kind"] == "offer" and rec["src"]:
            for row in rec["rows"]:
                out[(rec["src"], rec["id"])][row["quest"]] = {"state": row["state"], "window": rec["window"], "at": rec["at"]}
    return dict(out)


def maps(recs, kind, key):
    """A per-map list's rows ever seen: {map: {service ID: row}}, each row as last seen, with
    `at`. Rows only add: what a list lacks is what this character was offered then (quests
    done, a node unknown), not what the map holds."""
    out = defaultdict(dict)
    for rec in recs:
        if rec["kind"] == kind:
            for row in rec["rows"]:
                out[rec["map"]][row[key]] = dict(row, at=rec["at"])
    return dict(out)


def vignettes(recs):
    """Each vignette ID seen: {vignette: {"src", "id", "type", "quest", "places": [(map, x, y, at)]}},
    one place per instance the game listed in a session."""
    out = {}
    for rec in recs:
        if rec["kind"] == "vignette":
            v = out.setdefault(rec["vignette"], {"places": []})
            v.update(src=rec["src"], id=rec["id"], type=rec["type"], quest=rec["quest"])
            v["places"].append((rec["map"], rec["x"], rec["y"], rec["at"]))
    return out


def wilson(k, n, z=Z95):
    """The Wilson score interval of k hits in n trials, or None with no trial."""
    if n == 0:
        return None
    centre = (k + z * z / 2) / (n + z * z)
    half = z * math.sqrt(k * (n - k) / n + z * z / 4) / (n + z * z)
    return max(0.0, centre - half), min(1.0, centre + half)


def pct(k, n, z=Z95):
    lo, hi = wilson(k, n, z)
    return "%d/%d = %.1f%% [%.1f-%.1f%%]" % (k, n, 100 * k / n, 100 * lo, 100 * hi)


class Tally:
    """Windows of one source: how many, their coin, and per item the windows it was in, the
    total and the stacks."""

    def __init__(self):
        self.n = self.copper = self.mixed = self.busy = self.coins = self.known = 0
        self.items = defaultdict(lambda: [0, 0, Counter()])

    def add(self, rec):
        self.n += 1
        if rec.get("busy"):
            self.busy += 1
            return
        if rec.get("copper") is not None:
            self.coins += 1
            self.copper += rec["copper"]
        if rec.get("mixed"):
            self.mixed += 1
            return
        if rec.get("items") is None:
            return
        self.known += 1
        for item, q in rec["items"].items():
            r = self.items[item]
            r[0], r[1] = r[0] + 1, r[1] + q
            r[2][q] += 1


class Creature:
    def __init__(self):
        self.kills = 0
        self.results = Counter()  # the corpses' last word, and "unsaid"
        self.had, self.none = 0, 0  # the first step's lootable and empty: tap read, not denied
        self.opened = Tally()
        # lootable corpses no kill window of ours recorded, and of them the skinned: each was
        # emptied unrecorded (an empty window before schema 17 named no corpse), so none is in
        # `opened`, neither its contents nor its being empty
        self.unopened, self.skinned = 0, 0


def facts(recs):
    """The journal's counts: creatures per bucket ("solo", "group"), every other kind of
    window per source, and how many windows were left out for a hidden slot."""
    kills, last, trials = {}, {}, []
    opened, skinned = set(), set()
    install = None
    for rec in recs:
        kind = rec["kind"]
        key = install, rec.get("k")
        if kind == "session":
            install = rec.get("install")
        elif kind == "kill":
            kills[key] = rec
        elif kind == "corpse":
            last[key] = rec
        elif kind in ("loot", "container", "empty"):
            trials.append((key, rec))
            if kind == "loot" and rec.get("k") is not None:
                if rec["window"] == "kill":
                    opened.add(key)
                elif rec["window"] == "skin":
                    skinned.add(key)
    creatures = {"solo": defaultdict(Creature), "group": defaultdict(Creature)}
    for k, kill in kills.items():
        c = creatures["solo" if kill["group"] == 0 else "group"][kill["npc"]]
        c.kills += 1
        corpse = last.get(k)
        c.results[corpse["result"] if corpse else "unsaid"] += 1
        if corpse and corpse["tap"] is False:
            c.had += corpse["result"] == "lootable"
            c.none += corpse["result"] == "empty"
        if corpse and corpse["result"] == "lootable" and k not in opened:
            c.unopened += 1
            c.skinned += k in skinned
    other, hidden = defaultdict(Tally), 0
    for key, rec in trials:
        if rec["kind"] == "container":
            other[("container", "item", rec["id"])].add(rec)
        elif rec["kind"] == "empty":
            if rec["window"] and rec.get("src"):
                other[(rec["window"], rec["src"], rec["id"])].add(dict(items={}, copper=0))
        else:
            if rec.get("hid") or rec.get("odd") or rec.get("taken"):
                hidden += 1
            elif rec["window"] == "kill" and rec["src"] == "npc":
                kill = kills.get(key)
                if not kill or kill["npc"] != rec["id"]:
                    other[("unlinked kill", "npc", rec["id"])].add(rec)
                else:
                    creatures["solo" if kill["group"] == 0 else "group"][rec["id"]].opened.add(rec)
            elif rec["window"] == "fish":
                # by the catch's area IDs where the line has them (schema 12), else its map
                where = rec.get("area")
                other[("fish", "area", ",".join(map(str, where))) if where else ("fish", "map", rec["map"])].add(rec)
            elif rec["src"]:
                other[(rec["window"], rec["src"], rec["id"])].add(rec)
            else:
                other[(rec["window"], "unnamed", None)].add(rec)
    return creatures, other, hidden


def item_lines(tally, first=None):
    """One line per item of a tally, most windows first; `first` is the first step's (had, of)."""
    out = []
    for item, (n, q, stacks) in sorted(tally.items.items(), key=lambda e: (-e[1][0], e[0])):
        line = "    item %d: %s of its windows" % (item, pct(n, tally.known))
        if first and sum(first):
            a, b = wilson(first[0], sum(first), Z975), wilson(n, tally.known, Z975)
            line += "; per kill %.1f%% [%.1f-%.1f%%]" % (100 * first[0] / sum(first) * n / tally.known, 100 * a[0] * b[0], 100 * a[1] * b[1])
        out.append(line + "; %d in all (%s)" % (q, " ".join("%dx%d" % (s, t) for s, t in sorted(stacks.items()))))
    return out


def print_rates(recs, only=None):
    creatures, other, hidden = facts(recs)
    for bucket in ("solo", "group"):
        for npc, c in sorted(creatures[bucket].items(), key=lambda e: (-e[1].kills, e[0])):
            if only and npc != only:
                continue
            r = c.results
            print("npc %d %s: kills %d | corpses lootable %d empty %d tagged %d unknown %d not said yet %d | opened %d" % (
                npc, bucket, c.kills, r["lootable"], r["empty"], r["tagged"], r["unknown"], r["unsaid"], c.opened.n))
            if c.unopened:
                print("    lootable and never opened on record: %d (%d of them skinned, so emptied unrecorded): left out of the rates" % (
                    c.unopened, c.skinned))
            first = None
            if bucket == "solo":
                first = (c.had, c.none)
                print("    held loot: %s" % (pct(c.had, c.had + c.none) if sum(first) else "no corpse answered for with its tap read"))
            if c.opened.n:
                if c.opened.coins:
                    print("    %s per known coin trial (%d)" % (game.money(c.opened.copper / c.opened.coins), c.opened.coins))
                for line in item_lines(c.opened, first):
                    print(line)
    for (window, src, ident), t in sorted(other.items(), key=lambda e: (e[0][0], -e[1].n, str(e[0][2]))):
        if only and (src != "npc" or ident != only):
            continue
        mean = game.money(t.copper / t.coins) if t.coins else "unknown"
        print(f"{window} {src} {ident}: {t.n} windows, {t.busy} busy, {t.mixed} mixed, "
              f"{t.known} item trials, {t.coins} coin trials, mean coin {mean}")
        for line in item_lines(t):
            print(line)
    if hidden and not only:
        print("left out: %d window sources with hidden, taken or inconsistent slots" % hidden)


def counts(recs):
    total = Counter()
    for rec in recs:
        if rec["kind"] == "count":
            for key, n in rec.items():
                if key not in ("dt", "kind", "at") and isinstance(n, int):
                    total[key] += n
    return total


def print_measure(recs):
    total = counts(recs)

    print("m10 how far off a creature's nameplate comes and goes, and where its interaction distances are crossed")
    print("    (Edges.lua), against where its dialog opened (`edges` lists each creature):")
    print_edge_summary(edge_stats(edges(recs), map_yards() if any(r["kind"] == "edge" for r in recs) else {}))
    print("    the player's nameplate settings, read at each session:")
    for name in ("nameplateMaxDistance", "nameplateShowAll", "nameplateShowEnemies", "nameplateShowFriendlyNpcs",
                 "nameplateShowEnemyMinus", "nameplateShowOffscreen"):
        values = sorted({str(rec.get(name)) for rec in recs if rec["kind"] == "session"})
        print("      %s: %s" % (name, ", ".join(values) or "no session yet"))
    behind = Counter(rec["behind"] for rec in recs if rec["kind"] == "unit" and rec["via"] == "plate" and "behind" in rec)
    print("    a plate's unit behind the camera as its plate came (schema 12; the Fable audit's 4: whether a unit")
    print("    off the screen gets one): %d behind, %d in front, %d not told" % (behind[True], behind[False], behind[None]))
    for m, what in ((15, "vignette lists"), (16, "available quest lines"), (17, "flight master lists"), (18, "area POI lists")):
        print("m%d %s: %d read, %d holding any" % (m, what, total["m%d.calls" % m], total["m%d.some" % m]))
        if m == 17:
            print("      looks at a map said to show none: %d" % total["m17.unshown"])
    print("m20 GetAllCompletedQuestIDs: of %d quests turned in, %d in the set at the next read, %d flagged by"
          " IsQuestFlaggedCompleted then; reads that answered nothing: %d" % (
              total["m20.turnin"], total["m20.set"], total["m20.flag"], total["done.none"]))
    dropped = [q for r in recs if r["kind"] == "done" for q in r["drop"]]
    again = repeatable(recs)
    bad = bad_drops(recs, again or set())
    print("    quests that left a completed set: %d; %s" % (len(dropped), (
        "none of them" if not bad else "%d of them never seen offered again (Harvest's offer rows), each a set read"
        " before the game had loaded it: %s" % (len(bad), " ".join(map(str, bad)))) if again is not None else
        "which were repeatable is unknown (no offer line carries the game's repeatable flag yet)"))
    print("m25 logins whose set grew from PLAYER_ENTERING_WORLD to the first QUEST_LOG_UPDATE after it: %d of %d" % (
        total["m25.grew"], total["m25.logins"]))
    print("m24 reputation list: collapsed headers met (one a header a read): %d; reads with no faction (not loaded): %d" % (
        total["rep.collapsed"], total["rep.none"]))
    print("layer moves (SHARD_TRANSFER): %d, in %d layer stretches" % (
        sum(r["kind"] == "layer" for r in recs), max(layered(recs), default=0)))
    print("path records and height attempts by session")
    sessions = path_tracking(recs)
    for began, who, c in sessions:
        attempts = ", ".join(f"{k} {v}" for k, v in c.most_common() if k not in ("height", "records"))
        print(f"      {stamp(began) if began else '?'} {who or '-'}: {c['records']} records, "
              f"{c['height']} successful fixes, attempts by outcome {attempts}")
    if not sessions:
        print("      no session with heights counted yet (Harvest before schema 8)")
    print("read sites (reads, hidden by the game):")
    # a measurement's counts are "mNN.<...>", answered ones' too in older chunks; the path's are above
    for key in sorted(k for k in total if not k.endswith("!") and not re.match(r"m\d+\.|path\.", k)):
        print("      %-18s %8d %8d" % (key, total[key], total[key + "!"]))


def path_tracking(recs):
    """Count actual path lines separately from attempts and successful fixes."""
    reasons = {"free", "fight", "dungeonnav", "unplaced", "anchorless", "busy", "restore", "tooltip", "falling", "inactive"}
    out, cur = [], None
    for rec in recs:
        if rec["kind"] == "session" and rec.get("start") != "chunk":
            cur = (rec.get("time"), rec.get("character"), Counter())
            out.append(cur)
        elif rec["kind"] == "at" and cur:
            cur[2]["records"] += 1
        elif rec["kind"] == "count" and cur:
            for key, n in rec.items():
                if isinstance(n, int) and key.startswith("path.") and (key[5:] in reasons or key.startswith("path.tracked.")):
                    cur[2][key[5:]] += n
                elif key == "height" and isinstance(n, int):
                    cur[2]["height"] += n
    return [s for s in out if s[2]]


def repeatable(recs):
    """The quests the game said a giver offers again (an offer row's repeatable flag or a
    frequency, Harvest's own offer lines since schema 17); None while no offer line carries them."""
    rows = [row for r in recs if r["kind"] == "offer" for row in r["rows"]
            if row.get("repeatable") is not None or row.get("frequency") is not None]
    if not rows:
        return None
    return {row["quest"] for row in rows if row.get("repeatable") or (row.get("frequency") or 0) > 0}


def bad_drops(recs, again):
    """The quests a done line dropped that are not in `again` (repeatable): a completed flag is
    taken off only to offer a quest again, so each is a set read before the game loaded it."""
    return sorted(q for r in recs if r["kind"] == "done" for q in r["drop"] if q not in again)


def map_yards():
    """{uiMapID: (width, height) in yards} for each map drawn whole from one world region
    (UiMapAssignment, UiMin 0,0 to UiMax 1,1: every zone, city and battleground of
    Forever's; Azeroth is drawn from two). The map's x runs along world Y (Region_1 to
    Region_4), its y along world X (Region_0 to Region_3)."""
    rows = game.db2_by(game.db2_table("UiMapAssignment"), "UiMapID")
    out = {}
    for ui, assigned in rows.items():
        a = assigned[0]
        whole = [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] == [0, 0, 1, 1]
        if len(assigned) == 1 and whole:
            r = [float(a["Region_%d" % i]) for i in range(6)]
            out[int(ui)] = (r[4] - r[1], r[3] - r[0])
    return out


def edges(recs):
    """Each creature's life with both a dialog spot and edges (Edges.lua): {life: {"npc", "spots": [(map,
    x, y, z)], "edges": [edge record with "z" and "reach"]}}, life its GUID where a life line named one
    (schema 15: one GUID across reloads is one life), else (UI session, number): a life is numbered
    within a UI session (only chunk continuations keep the scope). A
    dialog's spot is where the player stood as the creature's window opened. z is the height of the path's
    last point on that map in the UI session (the path writes one at most 5 thousandths of the map
    apart, so it is the player's height up to there), None where the path had none; reach the
    session header's nameplateMaxDistance; each edge's "rungs" the spells' ranges as the last rungs
    record before it gave them, {spell: (min, max)}."""
    session, z, reach, rungs, guids = 0, {}, None, {}, {}
    spots, lines, npcs = defaultdict(list), defaultdict(list), {}

    def life(n):
        return guids.get((session, n), (session, n))
    for rec in recs:
        kind = rec["kind"]
        if kind == "session":
            if rec.get("start") != "chunk":
                session, z, rungs = session + 1, {}, {}
            reach = rec.get("nameplateMaxDistance")
        elif kind == "life" and rec["life"] is not None and rec["guid"] is not None:
            guids[(session, rec["life"])] = rec["guid"]
        elif kind == "at":
            z = {rec["map"]: rec.get("z")}
        elif kind == "rungs" and rec["rows"] is not None:
            rungs = {r["spell"]: (r["min"], r["max"]) for r in rec["rows"]}
        elif kind == "dialog" and rec.get("life") is not None and rec["src"] == "npc" and rec["x"] is not None:
            spots[life(rec["life"])].append((rec["map"], rec["x"], rec["y"], z.get(rec["map"])))
        elif kind == "edge" and rec["life"] is not None:
            lines[life(rec["life"])].append(dict(rec, z=z.get(rec["map"]), reach=reach, rungs=rungs))
            npcs[life(rec["life"])] = rec["npc"]
    return {key: {"npc": npcs[key], "spots": spots[key], "edges": lines[key]} for key in spots if key in lines}


def edge_stats(found, size):
    """What the edges say against their creature's dialog spot (the first), in yards by `size`
    (map_yards): {"in", "out": [(2D, 3D or None)] of the plate edges read as reach (not dead, not in a
    loading screen, out of every interaction distance: near 0); "near": {bit: [(2D, 3D)]} of each
    interaction distance crossed (its bit changed); "rung": {(spell, min, max): [(2D, 3D)]} of each
    spell range crossed (its answer changed between two edges of the life); "outs": Counter of every plate's going by what the
    game told of it ("dead", "loading", "within" an interaction distance, "unread": the unit already gone
    or a fight, "reach": none of those); "reach": the nameplateMaxDistance values; "unplaced": edges
    on another map than the spot or one whose size is unknown}."""
    out = {"in": [], "out": [], "near": defaultdict(list), "rung": defaultdict(list), "outs": Counter(), "reach": set(), "unplaced": 0}
    for life in found.values():
        sm, sx, sy, sz = life["spots"][0]
        last, ranges = None, None
        for e in life["edges"]:
            if e["edge"] == "out":
                out["outs"]["dead" if e["dead"] else "loading" if e["loading"] else "unread" if e["near"] is None else
                            "within" if e["near"] else "reach"] += 1
            w, h = size.get(e["map"], (None, None))
            if e["map"] != sm or not w or e["x"] is None:
                out["unplaced"] += 1
                last = e["near"] if e["edge"] != "out" else None
                ranges = e.get("range") if e["edge"] != "out" else None
                continue
            flat = math.hypot((e["x"] - sx) * w / 1000, (e["y"] - sy) * h / 1000)
            d = (flat, math.hypot(flat, e["z"] - sz) if e["z"] is not None and sz is not None else None)
            if e["edge"] in ("in", "out") and not e["dead"] and not e["loading"] and e["near"] == 0:
                out[e["edge"]].append(d)
                if e["reach"] is not None:
                    out["reach"].add(e["reach"])
            elif e["edge"] == "near" and last is not None:
                for bit in (1, 2, 4, 8):
                    if (last ^ e["near"]) & bit:
                        out["near"][bit].append(d)
            if e.get("range") is not None and ranges is not None:
                for spell, now in e["range"].items():
                    if spell in ranges and ranges[spell] != now and spell in e["rungs"]:
                        out["rung"][(spell,) + tuple(e["rungs"][spell])].append(d)
            last = e["near"] if e["edge"] != "out" else None
            ranges = e.get("range") if e["edge"] != "out" else None
    return out


def spread(ds):
    """n, mean, standard deviation, least and most of distances; None for none."""
    if not ds:
        return None
    mean = sum(ds) / len(ds)
    sd = math.sqrt(sum((d - mean) ** 2 for d in ds) / (len(ds) - 1)) if len(ds) > 1 else 0.0
    return len(ds), mean, sd, min(ds), max(ds)


def print_spread(label, pairs):
    for dim, ds in (("2D", [p[0] for p in pairs]), ("3D", [p[1] for p in pairs if p[1] is not None])):
        s = spread(ds)
        print("      %-34s %s %s" % (label, dim, "none" if not s else "%d: %.1f yd, sd %.1f, %.1f to %.1f" % s))


def print_edge_summary(st):
    print("      the plates' reach in the session headers: %s" % (", ".join(map(str, sorted(st["reach"], key=str))) or "none read"))
    print_spread("a plate coming, read as reach", st["in"])
    print_spread("a plate going, read as reach", st["out"])
    for bit in sorted(st["near"]):
        print_spread("interaction distance %d crossed" % (bit.bit_length()), st["near"][bit])
    for spell, lo, hi in sorted(st["rung"], key=lambda k: (k[2], k[1], k[0])):
        print_spread("spell %d's range (%g-%g yd) crossed" % (spell, lo, hi), st["rung"][(spell, lo, hi)])
    n = sum(st["outs"].values())
    print("      plates gone: %d; %s" % (n, ", ".join("%s %d (%.0f%%)" % (k, v, 100.0 * v / n) for k, v in st["outs"].most_common()) or "none"))
    print("      edges on another map than the dialog's, or on a map of unknown size: %d" % st["unplaced"])


def print_edges(recs, only=None):
    found = {k: v for k, v in edges(recs).items() if only in (None, v["npc"])}
    size = map_yards() if found else {}
    if not found:
        print("no creature with both a dialog and edges yet" + ("" if only is None else " of npc %d" % only))
        return
    print("each creature's edges (Edges.lua), against where the player stood as its dialog opened: in or out (its plate),")
    print("near (an interaction distance crossed: the bits after), its yards off in 2D (and 3D by the path's height),")
    print("and what the game told: dead, loading, the interaction distances it was within (near bits)")
    for life, c in sorted(found.items(), key=lambda kv: str(kv[0])):
        m, x, y, _ = c["spots"][0]
        w, h = size.get(m, (None, None))
        named = life if isinstance(life, str) else "UI session %d, life %d" % life
        print("npc %d (%s): dialog on map %d at %s, %d dialogs" % (c["npc"], named, m, spot(x, y), len(c["spots"])))
        for e in c["edges"]:
            if e["map"] == m and w and e["x"] is not None:
                flat = math.hypot((e["x"] - x) * w / 1000, (e["y"] - y) * h / 1000)
                off = "%.1f yd" % flat
            else:
                off = "map %s" % e["map"]
            within = sorted(s for s, v in (e.get("range") or {}).items() if v)
            print("    %s %-5s %-9s near %s%s%s%s%s" % (
                time.strftime("%H:%M:%S", time.localtime(e["at"])) if e["at"] else "?", e["edge"], off,
                "-" if e["near"] is None else e["near"], "" if e.get("range") is None else " within " + (",".join(map(str, within)) or "none"),
                "" if e.get("alpha") is None else " alpha %.2f" % e["alpha"], " dead" if e["dead"] else "", " loading" if e["loading"] else ""))
    print()
    print_edge_summary(edge_stats(found, size))


def snapshot_counts(recs):
    """Attempts by recording conditions. Missing counts affected identities only for scans
    that could run. A restricted scan has no known upper bound on omitted identities."""
    groups = defaultdict(Counter)
    for r in recs:
        if r["kind"] != "at" or "sample" not in r:
            continue
        key = (r["map"], r["art"], r["mounted"], r["as"], r["loading"], r["restricted"], r["eligible"],
               *(r[name] for name in VISIBILITY))
        counts = groups[key]
        counts["attempts"] += 1
        if r["complete"]:
            counts["complete"] += 1
        elif r["missing"] is None:
            counts["unavailable"] += 1
        else:
            counts["missing"] += r["missing"]
    return groups


def print_path(recs):
    sizes = map_yards() if any(r["kind"] == "at" for r in recs) else {}
    maps = defaultdict(lambda: {"n": 0, "xs": [], "ys": [], "zs": [], "walked": Counter(), "as": Counter()})
    before = None
    for rec in recs:
        kind = rec["kind"]
        if kind in ("jump", "layer", "instance") or kind == "session" and rec.get("start") != "chunk":
            before = None
        if kind != "at":
            continue
        ui = rec["map"]
        m = maps[ui]
        m["n"] += 1
        mode = rec["as"] or ("mounted" if rec.get("mounted") else "on foot")
        m["as"][mode] += 1
        if rec.get("z") is not None:
            m["zs"].append(rec["z"])
        x, y = rec["x"], rec["y"]
        if x is None or y is None:
            before = None
            continue
        m["xs"].append(x)
        m["ys"].append(y)
        if mode in ("taxi", "ghost") or rec.get("loading") or ui not in sizes:
            before = None
            continue
        key = ui, rec.get("art"), mode
        if before and before[0] == key:
            w, h = sizes[ui]
            m["walked"][mode] += math.hypot((x-before[1])*w, (y-before[2])*h) / 1000
        before = key, x, y
    if not maps:
        print("no ground walked yet")
    for where, m in sorted(maps.items(), key=lambda e: -e[1]["n"]):
        extent = "x %.1f-%.1f%%, y %.1f-%.1f%%" % (min(m["xs"]) / 10, max(m["xs"]) / 10, min(m["ys"]) / 10, max(m["ys"]) / 10) if m["xs"] else "no position given there"
        height = ", %d with a height (%.1f to %.1f yd)" % (len(m["zs"]), min(m["zs"]), max(m["zs"])) if m["zs"] else ""
        distance = ", ".join(f"{mode} {d:.1f} yd" for mode, d in sorted(m["walked"].items()))
        print("map %s: %d breadcrumbs (%s)%s, %s, %s" % (
            where, m["n"], ", ".join("%s %d" % e for e in sorted(m["as"].items())), height, extent, distance or "no measured ground segments"))

    for key, counts in snapshot_counts(recs).items():
        ui, art, mounted, travel, loading, restricted, eligible, *settings = key
        print(f"map {ui} art {art} mounted={mounted} travel={travel} loading={loading} restricted={restricted} "
              f"eligible={eligible} plates={settings}: {counts['complete']}/{counts['attempts']} complete, "
              f"{counts['unavailable']} unavailable, {counts['missing']} partial or unread plates in attempted scans")


def print_compare(recs):
    """Loot's kills since the journal's first record, from its kill log, beside the
    journal's (equal while Loot is fed by Harvest alone); and each item's share of the
    corpses opened, the journal's beside Loot's over all its time (its item tallies
    carry no times), quest items from its quest tally."""
    snapshot = saves.saved("WowCompanion_Loot")
    db = snapshot.variables.get("WowCompanionLootDB") if snapshot else None
    if db is None:
        print("no WowCompanion_Loot save to compare with")
        return
    mobs = db.get("mobs") or {}
    since = min((r["at"] for r in recs if r["at"] is not None), default=None)
    logged = Counter()
    for line in (db.get("log") or {}).values() if isinstance(db.get("log"), dict) else db.get("log") or []:
        t, npc, _ = line.split(" ")
        if since is not None and int(t) >= since:
            logged[int(npc)] += 1
    creatures, _, _ = facts(recs)
    journal_kills = {npc: c.kills for npc, c in creatures["solo"].items()}
    for npc, c in creatures.get("group", {}).items():
        journal_kills[npc] = journal_kills.get(npc, 0) + c.kills
    differ = {npc for npc in set(journal_kills) | set(logged) if journal_kills.get(npc, 0) != logged[npc]}
    print("kills since the journal began: journal %d, Loot's log %d; %s" % (
        sum(journal_kills.values()), sum(logged.values()),
        "every creature the same" if not differ else "differ for " + ", ".join(
            "npc %d (%d against %d)" % (n, journal_kills.get(n, 0), logged[n]) for n in sorted(differ))))
    shown = 0
    for npc, c in sorted(creatures["solo"].items(), key=lambda e: (-e[1].opened.n, e[0])):
        m = mobs.get(npc)
        if not m or not c.opened.n:
            continue
        shown += 1
        corpses = m.get("n", 0) + m.get("e", 0)
        theirs = {r["id"]: r.get("n", 0) for r in (m.get("q") or {}).values() if isinstance(r, dict) and "id" in r}
        theirs.update({item: r["n"] for item, r in (m.get("i") or {}).items()})
        print("npc %d: journal %d corpses opened | Loot, all its time, %d opened + %d empty" % (
            npc, c.opened.n, m.get("n", 0), m.get("e", 0)))
        for item, (n, _, _) in sorted(c.opened.items.items(), key=lambda e: (-e[1][0], e[0])):
            lo, hi = wilson(n, c.opened.known)
            r = theirs.get(item)
            print("    item %d: journal %d/%d opened [%.1f-%.1f%%] | Loot %s" % (
                item, n, c.opened.known, 100 * lo, 100 * hi,
                "%d/%d, %.1f%%" % (r, corpses, 100 * r / corpses) if r and corpses else "never"))
    if not shown:
        print("no creature in both yet")


def when(at):
    return time.strftime("%Y-%m-%d", time.localtime(at)) if at else "?"


def stamp(at):
    return time.strftime("%Y-%m-%d %H:%M", time.localtime(at)) if at else "?"


def costs(row):
    parts = ["item %d x%d" % e for e in sorted(row["items"].items())]
    parts += ["currency %d x%d" % e for e in sorted(row["currencies"].items())]
    return " + " + ", ".join(parts) if parts else ""


def by_reaction(prices, format_cost=game.money):
    """A row's prices by the NPC's reaction, when they differ: "; by reaction 4 5s, 6 4s50c"."""
    if len(set(prices.values())) < 2:
        return ""
    return "; by reaction " + ", ".join("%s %s" % ("?" if r is None else r, format_cost(c)) for r, c in
                                        sorted(prices.items(), key=lambda e: (e[0] is None, e[0] or 0)))


def print_vendors(recs, only=None):
    shown = False
    for npc, rows in sorted(vendors(recs).items()):
        rows = rows if only in (None, npc) else {i: r for i, r in rows.items() if i == only}
        if not rows:
            continue
        shown = True
        print("npc %d:" % npc)
        for item, r in sorted(rows.items()):
            print("    item %d: %s for %d%s%s (seen %s)%s" % (item, game.money(r["price"]), r["stack"], costs(r),
                  "" if r["stock"] == -1 else ", stock %d" % r["stock"], when(r["at"]), by_reaction(r["prices"])))
    if not shown:
        print("no vendor list holds it yet")


def stock_seen(recs):
    """{(npc, item): [(time, stock), ...]} for each limited row (stock not -1), one entry per
    sighting (a change of stock, or the same stock over 10 minutes later), oldest first. A list with rows left out
    (hid) still counts for the rows it holds."""
    out = collections.defaultdict(list)
    for rec in recs:
        if rec["kind"] != "vendor":
            continue
        for row in rec["rows"]:
            if row["stock"] != -1:
                seen = out[(rec["npc"], row["item"])]
                # the same stock again within one stop is the same sighting
                if not seen or seen[-1][1] != row["stock"] or rec["at"] - seen[-1][0] > 600:
                    seen.append((rec["at"], row["stock"]))
    return out


def restocks(seen):
    """What the visits bound a restock to: each rise in stock between two visits says one
    came in that gap ((before, after) seconds); a fall is a purchase, ours or another's."""
    return [(a[0], b[0]) for a, b in zip(seen, seen[1:]) if b[1] > a[1]]


def print_stock(recs, only=None):
    shown = False
    for (npc, item), seen in sorted(stock_seen(recs).items()):
        if only not in (None, npc, item):
            continue
        shown = True
        print("npc %d item %d: %s" % (npc, item, ", ".join(
            "%s %d" % (time.strftime("%m-%d %H:%M", time.localtime(t)), n) for t, n in seen)))
        for a, b in restocks(seen):
            print("    restocked between %s and %s (within %.1f h)" % (
                time.strftime("%m-%d %H:%M", time.localtime(a)), time.strftime("%m-%d %H:%M", time.localtime(b)), (b - a) / 3600))
    if not shown:
        print("no limited stock seen yet" + ("" if only is None else " for %d" % only))


def print_trainers(recs, only=None):
    shown = False
    for npc, rows in sorted(trainers(recs).items()):
        rows = rows if only in (None, npc) else {s: r for s, r in rows.items() if only in (r["spell"], r.get("item"))}
        if not rows:
            continue
        shown = True
        print("npc %d:" % npc)
        for r in sorted(rows.values(), key=lambda r: (r["spell"] is None, r["spell"] or r.get("item"))):
            need = ", ".join(p for p in ("level %s" % r["level"] if r["level"] else "",
                                         "skill %s" % r["rank"] if r["rank"] else "") if p)
            service = f"spell {r['spell']}" if r["spell"] is not None else f"item {r['item']}"
            unit = (lambda n: f"{n} training points") if r["type"] == 3 else game.money
            cost = "?" if r["cost"] is None else unit(r["cost"])
            print(f"    {service}: {cost}, {r['state']}{', needs ' + need if need else ''} "
                  f"(trainer type {r['type']}, seen {when(r['at'])}){by_reaction(r['costs'], unit)}")
    if not shown:
        print("no trainer list holds it yet")


def print_handins(recs, only=None):
    for item, h in sorted(handins(recs).items()):
        if only not in (None, item):
            continue
        gives = ", ".join("currency %d x%d" % e for e in sorted(h["currencies"].items())) or "no currency"
        print("item %d x%d: %s (quest %s, seen %s)" % (item, h["n"], gives, h["quest"], when(h["at"])))


def spot(x, y):
    return "?" if x is None else "%.1f,%.1f" % (x / 10, y / 10)


def print_vignettes(recs, only=None):
    shown = False
    for vid, v in sorted(vignettes(recs).items()):
        if only not in (None, vid, v["id"]):
            continue
        shown = True
        places = sorted({(m, spot(x, y)) for m, x, y, _ in v["places"]}, key=str)
        print("vignette %d: %s, type %s%s; seen %d times, last %s; at %s" % (
            vid, "%s %d" % (v["src"], v["id"]) if v["src"] else "no creature or object", v["type"],
            ", rewards quest %d" % v["quest"] if v["quest"] else "", len(v["places"]), when(v["places"][-1][3]),
            ", ".join("map %s %s" % p for p in places)))
    if not shown:
        print("no vignette seen yet")


def print_maps(recs, kind, key, only, line):
    shown = False
    for where, rows in sorted(maps(recs, kind, key).items()):
        rows = rows if only in (None, where) else {k: r for k, r in rows.items() if k == only}
        if not rows:
            continue
        shown = True
        print("map %d:" % where)
        for k, r in sorted(rows.items()):
            print("    %s %d at %s%s (seen %s)" % (key, k, spot(r["x"], r["y"]), line(r), when(r["at"])))
    if not shown:
        print("no %s list holds it yet" % kind)


def print_questgivers(recs, only=None):
    print_maps(recs, "questline", "quest", only, lambda r: ", quest line %d" % r["line"] if r["line"] else "")


def print_offers(recs, only=None):
    shown = False
    for (src, gid), quests in sorted(offers(recs).items()):
        quests = quests if only in (None, gid) else {q: r for q, r in quests.items() if q == only}
        if not quests:
            continue
        shown = True
        print("%s %d:" % (src, gid))
        for quest, r in sorted(quests.items()):
            print("    quest %d: %s, in its %s window (seen %s)" % (quest, r["state"], r["window"], when(r["at"])))
    if not shown:
        print("no giver's window has shown it yet")


def print_taxis(recs, only=None):
    print_maps(recs, "taxi", "node", only, lambda r: ", faction %s, %s" % (
        r["faction"], {True: "known", False: "unknown", None: "known?"}[r["known"]]))


def print_pois(recs, only=None):
    print_maps(recs, "poi", "poi", only, lambda r: "".join(
        ", %s %s" % (name, r[name]) for name in ("texture", "faction", "link") if r[name] is not None))


def respawns(recs):
    """Each kill of a creature and what was seen after it: {npc: [kill]}, a kill
    {"at", "map", "x", "y", "seen"}. `seen`: the creatures of the same ID seen
    for the first time after the death (a first nameplate, not dead) on the same map in the
    same session, each nearer the death's spot than every one seen before it, as (seconds,
    x, y): where the player stood when its plate showed. A nameplate is recorded once per creature a session, so a
    plate after the death is a creature not plated before it; a session is from a login or
    reload, or Record turned on, or quests added to the completed set (each creature is plated
    again), to the next, and cut where the layer stretch changes (layered: a creature on another
    layer is not the one that died, RareScanner's gap; the Fable audit's 11)."""
    out, kills, plates = defaultdict(list), [], defaultdict(list)
    session = 0
    for pos, (rec, stretch) in enumerate(zip(recs, layered(recs))):
        kind = rec["kind"]
        if (kind == "session" and rec.get("start") != "chunk") or (kind == "done" and rec["add"] and not rec["base"]):
            session += 1
        elif kind == "kill" and rec["at"] is not None:
            kills.append(((session, stretch), pos, rec))
        elif kind == "unit" and rec["via"] == "plate" and rec.get("dead") is False and rec["at"] is not None:
            if rec["x"] is not None:
                plates[((session, stretch), rec["npc"], rec["map"])].append((pos, rec["at"], rec["x"], rec["y"]))
    for session, ordinal, kill in kills:
        k = {"at": kill["at"], "map": kill["map"], "x": kill["x"], "y": kill["y"], "seen": []}
        if kill["x"] is not None:
            nearest = None
            for pos, at, x, y in plates[(session, kill["npc"], kill["map"])]:
                d = math.hypot(x - kill["x"], y - kill["y"])
                if pos > ordinal and at >= kill["at"] and (nearest is None or d < nearest):
                    nearest = d
                    k["seen"].append((at - kill["at"], x, y))
        out[kill["npc"]].append(k)
    return dict(out)


def span(seconds):
    m, s = divmod(int(seconds), 60)
    return "%dh%02dm" % divmod(m, 60) if m >= 60 else "%dm%02ds" % (m, s)


def print_respawns(recs, only=None):
    found = {npc: ks for npc, ks in respawns(recs).items() if only in (None, npc)}
    size = map_yards() if found else {}

    def off(k, x, y):
        w, h = size.get(k["map"], (None, None))
        if w:
            return "%.0f yd" % math.hypot((x - k["x"]) * w / 1000, (y - k["y"]) * h / 1000)
        return "%.1f thousandths" % math.hypot(x - k["x"], y - k["y"])

    if found:
        print("each kill: where the player stood, then each creature of its ID first seen after it nearer than the"
              " last, how long after and how far off (where the player stood when its plate showed)")
    for npc, ks in sorted(found.items(), key=lambda e: (-len(e[1]), e[0])):
        print("npc %d: %d kills, %d with a new one seen after" % (npc, len(ks), sum(bool(k["seen"]) for k in ks)))
        for k in ks:
            seen = "; ".join("%s later %s off" % (span(s), off(k, x, y)) for s, x, y in k["seen"]) or "none seen after"
            print("    %s map %s %s: %s" % (time.strftime("%m-%d %H:%M:%S", time.localtime(k["at"])), k["map"], spot(k["x"], k["y"]), seen))
    if not found:
        print("no kill recorded yet" + ("" if only is None else " of %d" % only))


def characters():
    """{character ID: its folder name, "First-Last"}: each character's own Harvest save
    (WTF\\Account\\<account>\\<realm>\\<character>\\SavedVariables\\Harvest.lua) holds the
    random ID the journal's session headers name it by."""
    out = {}
    for path in glob.glob(os.path.join(game.client() or "", "WTF", "Account", "*", "*", "*", "SavedVariables", "Harvest.lua")):
        ident = saves.read(path).variables.get("HarvestCharacterDB", {}).get("id")
        if ident:
            out[ident] = os.path.basename(os.path.dirname(os.path.dirname(path)))
    return out


def recipes(recs):
    """What each character knows, by the character ID of the session each record is in:
    {character: {line: {"rank", "at", "spells": {spell: {"ready", "at"}}}}}. A list with no
    filter on replaces the profession's; any other only adds and updates, since what it
    lacks proves nothing. `ready` is when the recipe could next be made, as of `at`; None
    when it could be then (or has no cooldown)."""
    out, who = defaultdict(dict), None
    for rec in recs:
        if rec["kind"] == "session":
            who = rec.get("character")
        elif rec["kind"] == "recipes" and who:
            known = out[who].get(rec["line"])
            spells = {} if rec["filtered"] is False or not known else known["spells"]
            for row in rec["rows"]:
                spells[row["spell"]] = {"ready": row["ready"], "at": rec["at"]}
            out[who][rec["line"]] = {"rank": rec["rank"], "at": rec["at"], "spells": spells}
    return dict(out)


def chosen(found, who):
    """(each character ID's name, the entries of `found` {character: ...} for the character asked
    for by its whole name or its first, or all with no `who`)."""
    names = characters()
    want = who and who.replace(" ", "-").lower()
    return names, {c: v for c, v in found.items()
                   if want is None or want in (names.get(c, "").lower(), names.get(c, "").lower().split("-")[0])}


def quests(recs):
    """Each character's quests as the journal tells them, by the session each record is in:
    {character: {"done": {quest: at}, "base", "dropped": [(at, quest)], "log": {quest: row},
    "log_at", "levels": [(at, level)]}}. `done` holds each quest completed and when it entered
    the set: a base's quests at the base's time ("done by then": nothing earlier is known),
    `base` that time (None: no base read, the set holds only what was added since). A quest
    dropped leaves `done`. `log` is the last log line's rows (quest, state, objectives)."""
    out, who = {}, None
    for rec in recs:
        kind = rec["kind"]
        if kind == "session":
            who = rec.get("character")
            continue
        if not who or kind not in ("done", "log", "level"):
            continue
        c = out.setdefault(who, {"done": {}, "base": None, "dropped": [], "log": {}, "log_at": None, "levels": []})
        if kind == "done":
            if rec["base"]:
                c["done"], c["base"] = {}, rec["at"]
            for q in rec["add"]:
                c["done"][q] = rec["at"]
            for q in rec["drop"]:
                c["done"].pop(q, None)
                c["dropped"].append((rec["at"], q))
        elif kind == "log":
            c["log"], c["log_at"] = {row["quest"]: row for row in rec["rows"]}, rec["at"]
        else:
            c["levels"].append((rec["at"], rec["level"]))
    return out


def standings(recs):
    """Each character's reputation standings, by the session each record is in: {character:
    {faction: [(at, reaction, points)]}}, one entry per line naming the faction (a base names
    every faction; after it, only a faction new or at another reaction)."""
    out, who = defaultdict(lambda: defaultdict(list)), None
    for rec in recs:
        if rec["kind"] == "session":
            who = rec.get("character")
        elif rec["kind"] == "rep" and who:
            for row in rec["rows"]:
                out[who][row["faction"]].append((rec["at"], row["reaction"], row["standing"]))
    return {c: dict(f) for c, f in out.items()}


def layered(recs):
    """Each record's layer stretch, a number per record in order: records with the same number
    were on one layer. A stretch begins at every login, reload or Record turned on (which layer
    the game put the character on is unknown), at every layer line (the game moved it), and at
    every instance or group line (an instance left or a group joined can put it on another
    layer; whether SHARD_TRANSFER fires then is unmeasured: Layers.lua)."""
    out, n = [], 0
    for rec in recs:
        if (rec["kind"] == "session" and rec.get("start") != "chunk") or rec["kind"] in ("layer", "instance", "group"):
            n += 1
        out.append(n)
    return out


REACTIONS = {1: "hated", 2: "hostile", 3: "unfriendly", 4: "neutral", 5: "friendly", 6: "honored", 7: "revered", 8: "exalted"}


def quest_lookup(terms, recs, official=False):
    """Resolve all IDs or one title against one reading of each character's history."""
    import compendium
    cl = compendium.catalogue("quest", "questText", "also", "instance").Claims
    if all(term.isdecimal() for term in terms):
        ids = list(map(int, terms))
    else:
        title = " ".join(terms).casefold()
        ids = sorted(q for q in cl.Ids("quest").values() if title in (cl.Quest(q).title or "").casefold())
    if not ids:
        print("No matching recorded quest")
        return
    names, characters_seen = chosen(quests(recs), None)
    giver_windows = defaultdict(list)
    who = None
    for rec in recs:
        if rec["kind"] == "session":
            who = rec.get("character")
        elif rec["kind"] == "offer":
            for offered in rec["rows"] or []:
                giver_windows[offered["quest"]].append((names.get(who, who), rec, offered["state"]))
    for q in ids:
        row, also = cl.Quest(q), cl.AlsoDone(q)
        print(f"Quest {q}  {row.title if row and row.title else '(title unknown)'}")
        text, hidden = cl.QuestText(q), cl.HiddenQuest(q)
        if text and text.instructions:
            print("Instructions:", text.instructions)
        if text and text.description and text.description != text.instructions:
            print("Description:", text.description)
        recipients = [f"npc:{ref.npc}" if ref.npc else f"object:{ref.object}" for ref in row.enders.values()] if row else []
        if hidden:
            recipients.extend(f"instance:{h.instance} (NPC hidden)" for h in hidden.takes.values())
        print("EG Link hand-in windows:", ", ".join(recipients) or "none recorded")
        if row:
            print("Cache links (EG Link %s): incoming %s, successor %s" %
                  (cl.Source(row.build, "quests.enUS").build, sorted(row.prev.values()), row.next or "unrecorded"))
            asks = ["%s %s x%s" % (o.kind, o.id, o.amount or 1) for o in row.objectives.values()]
            gives = ["item %d x%d" % (r.item, r.count) for r in row["items"].values()]
            print("Asks for (objectives): %s; rewards: %s%s%s" % (
                ", ".join(asks) or "none recorded", ", ".join(gives) or "no item",
                ", a choice of " + ", ".join("item %d x%d" % (r.item, r.count) for r in row.choices.values()) if len(row.choices) else "",
                ", %d copper" % row.money if row.money else ""))
        if also:
            print(f"These {also.characters} characters ({also.members} members, EG Link {also.source.build}) "
                  f"had also done (direct observed links): {sorted(also.before.values())}")
        if official:
            import base64
            import urllib.error
            import urllib.request
            import scans as _scans
            cfg = _scans.blizzard_settings()
            if not cfg:
                print("Blizzard quest requirements unavailable without API settings")
            else:
                try:
                    auth = base64.b64encode(f"{cfg['client_id']}:{cfg['client_secret']}".encode()).decode()
                    tok_req = urllib.request.Request(
                        f"https://oauth.battle.net/token",
                        data=b"grant_type=client_credentials",
                        headers={"Authorization": f"Basic {auth}"},
                    )
                    token = json.loads(urllib.request.urlopen(tok_req, timeout=30).read())["access_token"]
                    url = f"https://{cfg['region']}.api.blizzard.com/data/wow/quest/{q}?namespace=static-classic1x-{cfg['region']}&locale=en_US"
                    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
                    requirements = json.loads(urllib.request.urlopen(req, timeout=30).read()).get("requirements", {})
                    print("Blizzard quest requirement expression:", requirements.get("quests", "none supplied"))
                except urllib.error.URLError as error:
                    print("Blizzard quest requirements unavailable:", error.reason)
        for character, c in characters_seen.items():
            who = names.get(character, character)
            if q in c["done"]:
                print(who, "completed by" if c["done"][q] == c["base"] else "completion recorded", stamp(c["done"][q]))
            elif c["base"] is not None:
                print(who, "absent from recorded completion set (base", stamp(c["base"]) + ")")
            else:
                print(who, "completion unknown")
            if c["log_at"] is not None:
                print(who, "log", stamp(c["log_at"]), c["log"].get(q, "absent"))
        for who, rec, state in giver_windows[q]:
            print(who, stamp(rec["at"]), rec["window"], rec["src"], rec["id"], state)


def print_quests(recs, who=None):
    names, known = chosen(quests(recs), who)
    if not known:
        print("no quest state recorded yet" + ("" if who is None else " for %s" % who))
        return
    for c, q in sorted(known.items(), key=lambda e: names.get(e[0], e[0])):
        print("%s (character %s):" % (names.get(c, "a character with no save here"), c))
        base = [x for x, at in q["done"].items() if at == q["base"]] if q["base"] is not None else []
        print("    %d quests completed: %s" % (len(q["done"]), "%d by %s (the first read), %d since" % (
            len(base), when(q["base"]), len(q["done"]) - len(base)) if q["base"] is not None else "no whole set read; only those added since"))
        for quest, at in sorted(q["done"].items(), key=lambda e: (e[1] or 0, e[0])):
            if at != q["base"]:
                print("        quest %d completed %s" % (quest, stamp(at)))
        for at, quest in q["dropped"]:
            print("        quest %d left the set %s" % (quest, stamp(at)))
        for at, level in q["levels"]:
            print("    level %s reached %s" % (level, stamp(at)))
        print("    the log (%s): %s" % (when(q["log_at"]), ", ".join("quest %d %s%s" % (
            quest, r["state"] or "?", " (item objectives open: %s)" % " ".join(map(str, r["objectives"])) if r["objectives"] else "")
            for quest, r in sorted(q["log"].items())) or "empty"))


def print_reps(recs, who=None):
    names, known = chosen(standings(recs), who)
    if not known:
        print("no standing recorded yet" + ("" if who is None else " for %s" % who))
        return
    for c, factions in sorted(known.items(), key=lambda e: names.get(e[0], e[0])):
        print("%s (character %s):" % (names.get(c, "a character with no save here"), c))
        for faction, seen in sorted(factions.items()):
            print("    faction %d: %s" % (faction, "; then ".join("%s (%s points) %s" % (
                REACTIONS.get(r, r), s, stamp(at)) for at, r, s in seen)))


def print_recipes(recs, who=None):
    names, known = chosen(recipes(recs), who)
    if not known:
        print("no profession window recorded yet" + ("" if who is None else " for %s" % who))
        return
    cooldowns = game.spell_cooldowns()
    now = time.time()
    for c, lines in sorted(known.items(), key=lambda e: names.get(e[0], e[0])):
        print("%s (character %s):" % (names.get(c, "a character with no save here"), c))
        for line, p in sorted(lines.items()):
            print("    skill line %d, rank %s (seen %s): %d recipes known: %s" % (
                line, p["rank"], when(p["at"]), len(p["spells"]), " ".join(str(s) for s in sorted(p["spells"]))))
            for spell, r in sorted(p["spells"].items()):
                cd = cooldowns.get(str(spell))
                if r["ready"] is None and not cd:
                    continue
                every = " (cooldown %s%s)" % (game.format_duration(cd[0]), ", shared: " + cd[1] if cd[1] else "") if cd else ""
                if r["ready"] is None:
                    state = "ready when seen, %s" % time.strftime("%Y-%m-%d %H:%M", time.localtime(r["at"]))
                elif r["ready"] <= now:
                    state = "ready since %s" % time.strftime("%Y-%m-%d %H:%M", time.localtime(r["ready"]))
                else:
                    state = "ready at %s" % time.strftime("%Y-%m-%d %H:%M", time.localtime(r["ready"]))
                print("        spell %d%s: %s" % (spell, every, state))


def impossible(chunks):
    """The lines no game could have written (M32), as (sequence, ordinal, line, why): a place off
    its map (outside 0 to 1000, or 0,0, the game's "none"), a kill number used twice in the
    journal (a chunk doubled; other lines may repeat honestly: a quest window's dialog), a creature
    level outside 1 to 63 (-1 is a boss's). Read, never dropped: what to do with one is the
    reader's."""
    out, kills = [], {}
    for n, text in chunks.items():
        schema = 1
        for ordinal, line in enumerate(text.split("\n"), 1):
            if not line:
                continue
            rec = parse_line(line, schema)
            if rec["kind"] == "session":
                schema = rec.get("schema") or 1
            x, y = rec.get("x"), rec.get("y")
            if isinstance(x, (int, float)) and isinstance(y, (int, float)) and (not (0 <= x <= 1000 and 0 <= y <= 1000) or x == y == 0):
                out.append((n, ordinal, line, "a place off its map"))
            level = rec.get("level") if rec["kind"] == "unit" and not rec.get("drunk") else None
            if isinstance(level, int) and level != -1 and not 1 <= level <= 63:
                out.append((n, ordinal, line, "a level no creature has"))
            if rec["kind"] == "kill" and rec.get("k") is not None:
                if rec["k"] in kills:
                    out.append((n, ordinal, line, "kill number %s used before (chunk %d)" % (rec["k"], kills[rec["k"]])))
                kills.setdefault(rec["k"], n)
    return out


def print_check(chunks):
    found = impossible(chunks)
    for n, ordinal, line, why in found:
        origin = "carried" if n == 0 else "save"
        print(f"{origin} chunk {n} line {ordinal}: {line}  ({why})")
    print("%d lines no game could have written" % len(found))


# Session headers always travel with their events for schema, time and character.
QUESTS = "done log level"
RATES = "kill corpse loot container empty"
EDGES = "life at rungs dialog edge"
READERS = {
    "vendors": ("unit vendor", print_vendors), "stock": ("vendor", print_stock),
    "trainers": ("unit trainer", print_trainers), "handins": ("handin", print_handins),
    "vignettes": ("vignette", print_vignettes), "questgivers": ("questline", print_questgivers),
    "offers": ("offer", print_offers), "taxis": ("taxi", print_taxis), "pois": ("poi", print_pois),
    "respawns": ("done kill unit layer instance group", print_respawns), "edges": (EDGES, print_edges),
}
BY_CHARACTER = {"recipes": ("recipes", print_recipes), "quests": (QUESTS, print_quests), "reps": ("rep", print_reps)}


def query(source, argv):
    if not isinstance(argv, list) or not all(isinstance(a, str) for a in argv):
        raise ValueError("expected a list of arguments")
    what = argv[0] if argv else "all"
    args = argv[1:]
    if what in READERS or what == "rates":
        ids = [int(a) for a in args] or [None]
    elif what not in BY_CHARACTER and what != "quest":
        if what not in {"check", "measure", "path", "compare", "all"}:
            raise ValueError(f"unknown Harvest action: {what}")
        if args:
            raise ValueError(f"{what} takes no arguments")
        ids = [None]
    source.refresh()
    db, chunks = source.db, source.chunks.values()
    if what == "quest":
        args = [word for word in args if word != "--blizzard"]
        if not args:
            sys.exit("quest <id or title> [--blizzard]")
        quest_lookup(args, source.select(QUESTS + " offer"), "--blizzard" in argv)
        return
    if db is None:
        print("no journal yet: Harvest writes HarvestDB at the first reload or logout after it is installed")
        return
    if what == "check":
        print_check(source.chunks)
        return
    if what in BY_CHARACTER:
        kinds, show = BY_CHARACTER[what]
        show(source.select(kinds), " ".join(args) or None)
        return
    if what in READERS:
        kinds, show = READERS[what]
        recs = source.select(kinds)
        for only in ids:
            show(recs, only)
        return
    kinds = {"rates": RATES, "compare": RATES, "path": "at kill jump layer instance",
             "measure": EDGES + " count unit done offer layer instance group kill"}
    recs = source.select(kinds.get(what))
    sessions = [r for r in recs if r["kind"] == "session"]
    print("install %s, schema %s: %d chunks kept (%d KB), %d records, recording %s" % (
        db.get("install"), db.get("schema"), len(chunks), sum(len(c) for c in chunks) // 1024,
        sum(chunk.count for chunk in source.index.values()),
        "on" if db.get("on") else "off"))
    if sessions:
        print("builds %s; %d kills" % (", ".join(sorted({str(s.get("build")) for s in sessions if s.get("build")})), sum(r["kind"] == "kill" for r in recs)))
    if what in ("all", "rates"):
        print("\n-- rates")
        for only in ids:
            print_rates(recs, only)
    if what in ("all", "measure"):
        print("\n-- measurements")
        print_measure(recs)
    if what in ("all", "path"):
        print("\n-- path")
        print_path(recs)
    if what == "compare":
        print("\n-- beside WowCompanion_Loot's tallies")
        print_compare(recs)


def serve(source):
    for line in sys.stdin.buffer:
        out = io.StringIO()
        try:
            with redirect_stdout(out):
                query(source, json.loads(line))
            code, text = 0, out.getvalue()
        except (Exception, SystemExit) as error:
            code, text = 1, str(error)
        print(json.dumps([code, text[:65537]], ensure_ascii=False), flush=True)


if __name__ == "__main__":
    source = Journal()
    if sys.argv[1:] == ["--serve"]:
        serve(source)
    else:
        query(source, sys.argv[1:])
