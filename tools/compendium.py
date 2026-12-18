"""Offline inputs for Compendium pack builders and collector tests."""
import json
import re
import subprocess
from functools import lru_cache
from pathlib import Path

from lupa import lua51

import game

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


def closed(text, install, seq):
    head = parse_line(text.partition("\n")[0])
    if (head["kind"] != "session" or head["dt"] != 0 or head.get("time") is None
            or not install or head.get("install") != install or not 1 <= head.get("schema", 1) <= SCHEMA
            or parse_line(text.rpartition("\n")[2])["kind"] != "count"
            or re.search(r"\n\d+ session |\n\d+ count[^\n]*\n", text)):
        raise ValueError(f"invalid closed journal chunk {seq}")
    return head


def journal(*paths):
    return json.loads(subprocess.check_output([game.companion(), "harvest", "snapshot", *paths]))
