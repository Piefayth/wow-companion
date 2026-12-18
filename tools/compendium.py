"""Offline inputs for Compendium pack builders and collector tests."""
import json
import subprocess
from contextlib import contextmanager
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


def _object(obj):
    # JSON stringifies integer keys in ID maps.
    return {int(k) if k.removeprefix("-").isdecimal() else k: v for k, v in obj.items()}


@contextmanager
def journal(path=None):
    """Verified prefix followed by (chunk number, records) in journal order."""
    args = [] if path is None else [path]
    with subprocess.Popen([game.companion(), "harvest", "snapshot", *args], stdout=subprocess.PIPE) as proc:
        rows = (json.loads(line, object_hook=_object) for line in proc.stdout)
        yield next(rows, None), rows
        proc.stdout.close()
        if proc.wait():
            raise subprocess.CalledProcessError(proc.returncode, proc.args)


def observations():
    with journal() as (_, chunks):
        for _, records in chunks:
            yield from records


@contextmanager
def offline():
    """Read an archive in order, or individual unnumbered collector fragments."""
    with subprocess.Popen([game.companion(), "harvest", "snapshot", "-"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
        def read(text, seq=None):
            proc.stdin.write(json.dumps([seq, text]).encode() + b"\n")
            proc.stdin.flush()
            line = proc.stdout.readline()
            if not line:
                raise ValueError(proc.stderr.read().decode().strip())
            return json.loads(line, object_hook=_object)[1]

        if json.loads(proc.stdout.readline()) is not None:
            raise ValueError("unexpected manifest for offline input")
        yield read


def archive(chunks):
    with offline() as read:
        for seq, text in chunks:
            yield seq, read(text, seq)
