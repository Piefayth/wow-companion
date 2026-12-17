"""Read a complete SavedVariables snapshot from one account and addon."""
from dataclasses import dataclass
from pathlib import Path
import glob
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402


@dataclass
class Snapshot:
    path: Path
    text: str
    variables: dict


def read(path):
    path = Path(path)
    text = path.read_bytes().decode("utf-8-sig", "replace")
    return Snapshot(path, text, variables(text))


def variables(text):
    """Parse every assignment before making any part of the save available."""
    found = {}
    parser = _Reader(text)
    while parser.token:
        if not re.fullmatch(r"[A-Za-z_]\w*", parser.token, re.ASCII):
            raise ValueError("expected a saved variable name")
        name = parser.token
        parser.advance()
        parser.take("=")
        found[name] = parser.value()
    return found


def saved(addon):
    """A complete snapshot of the newest account's save, or None."""
    path = newest(addon)
    return read(path) if path else None


def newest(addon):
    client = game.client()
    if not client:
        return None
    paths = glob.glob(os.path.join(client, "WTF", "Account", "*", "SavedVariables", addon + ".lua"))
    if not paths:
        return None
    # A tie cannot identify the account for an offline write (Account::latest).
    newest_first = sorted(((os.stat(p).st_mtime_ns, p) for p in paths), reverse=True)
    if len(newest_first) > 1 and newest_first[0][0] == newest_first[1][0]:
        raise ValueError(f"ambiguous account: simultaneous {addon} saves")
    return newest_first[0][1]


# a Lua literal's tokens as the game writes a save: strings, numbers, keys, braces
_TOKENS = re.compile(
    r'\s+|"([^"\\\r\n]*(?:\\(?:\r\n|\n\r|.)[^"\\\r\n]*)*)"|'
    r'([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?)|'
    # a long comment runs to its matching close: the game writes a value it may not
    # save as `nil --[[ secret value ]],` (12.0's secret values); the group after the
    # string's and number's keeps their group numbers
    r'--\[(=*)\[.*?\]\3\]|--[^\n]*|[A-Za-z_]\w*|[][=,;{}]|.',
    re.S | re.ASCII,
)

ESCAPES = {b"a": b"\a", b"b": b"\b", b"f": b"\f", b"n": b"\n", b"r": b"\r",
           b"t": b"\t", b"v": b"\v", b"\r": b"\n", b"\r\n": b"\n", b"\n\r": b"\n"}


def _escape(match):
    escaped = match[1]
    if escaped.isdigit():
        return bytes([int(escaped)])
    return ESCAPES.get(escaped, escaped)


class _Reader:
    def __init__(self, text):
        self.tokens = (m for m in _TOKENS.finditer(text)
                       if not m[0].isspace() and not m[0].startswith("--"))
        self.advance()

    def advance(self):
        self.match = next(self.tokens, None)
        self.token = self.match[0] if self.match else ""

    def take(self, token):
        if self.token != token:
            raise ValueError(f"expected {token!r}, found {self.token!r}")
        self.advance()

    def value(self):
        m = self.match
        if self.token == "{":
            return self.table()
        self.advance()
        if m and m[1] is not None:
            if "\\" not in m[1]:
                return m[1]
            return re.sub(rb"\\([0-9]{1,3}|\r\n|\n\r|.)", _escape, m[1].encode(), flags=re.S).decode("utf-8", "replace")
        if m and m[2] is not None:
            number = float(m[2]) if any(c in m[2] for c in ".eE") else int(m[2])
            if not math.isfinite(number):
                raise ValueError("expected a finite number")
            return number
        if m and m[0] in ("true", "false", "nil"):
            return {"true": True, "false": False, "nil": None}[m[0]]
        raise ValueError(f"expected a saved value, found {m[0] if m else 'end of file'}")

    def table(self):
        self.take("{")
        out, n = {}, 0
        while self.token != "}":
            if self.token == "[":
                self.advance()
                key = self.value()
                if type(key) not in (int, float, str):
                    raise ValueError("expected a string or number key")
                self.take("]")
                self.take("=")
            else:
                n += 1
                key = n
            out[key] = self.value()
            if self.token == "}":
                break
            if self.token not in (",", ";"):
                raise ValueError("missing table separator or closing brace")
            self.advance()
        self.advance()
        if out and all(isinstance(k, int) for k in out) and sorted(out) == list(range(1, len(out) + 1)):
            return [out[k] for k in range(1, len(out) + 1)]
        return out


def records(snapshot):
    """Every character's Market trades, oldest first."""
    every = snapshot.variables.get("WowCompanionMarketDB", {}).get("trades", {}) if snapshot else {}
    rows = (t for who in every.values() for t in (who.values() if isinstance(who, dict) else who))
    return sorted((t for t in rows if isinstance(t, dict)), key=lambda t: t.get("at", 0))
