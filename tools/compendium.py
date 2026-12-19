"""Decode private Harvest records for local Places packs and collector tests."""
import json
import subprocess
from contextlib import contextmanager

import game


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
