"""Offline inputs for Compendium pack builders and collector tests."""
import os
import re
from collections import defaultdict
from functools import lru_cache
from hashlib import sha256
from pathlib import Path

from lupa import lua51

import saves

ADDON = Path(__file__).resolve().parents[1] / "addon"


@lru_cache
def catalogue(*kinds):
    lua = lua51.LuaRuntime()
    pack = ADDON / "Compendium_EGLink"
    # Read the published generation, never unrelated or retired chunks.
    wanted = {"Init", *kinds}
    for name in (pack / "Compendium_EGLink.toc").read_text(encoding="utf-8").splitlines():
        if name.endswith(".lua") and name.removeprefix("Data_").rsplit("_", 1)[0] in wanted:
            lua.execute((pack / name).read_bytes())
    lua.execute("HarvestChecklist = {Sources={EGLink=function() return CompendiumEGLink end, DropTables=function() end, Baseline=function() end}}")
    lua.execute((ADDON / "Harvest_Checklist/Claims.lua").read_bytes())
    return lua.globals().HarvestChecklist


def lessons():
    cl = catalogue("trainer").Claims
    for npc in cl.Ids("trainer").values():
        for row in cl.Trainer(npc).rows.values():
            yield npc, row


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
    one the archive compiler pruned from the save, and the carried import at zero. A chunk in both is the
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
