"""SavedVariables Lua reader shared by offline tools (no market/analysis imports):

- saved(addon): newest account's `<addon>.lua` in WTF as text, or None.
- read(path): the text of a save, including strings the game cut inside a UTF-8 character.
- lua_table(text, at): parse a Lua table literal starting at `text[at] == '{'` into Python.
- records(text): every character's trade record in a WowCompanion_Market save, oldest first.
"""
import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import guard  # noqa: E402,F401


def read(path):
    with open(path, encoding="utf-8", errors="replace", newline="") as f:
        return f.read()


def saved(addon):
    """The newest account's save of an addon (`<addon>.lua` in WTF), as text, or None."""
    client = game.client()
    if not client:
        return None
    paths = glob.glob(os.path.join(client, "WTF", "Account", "*", "SavedVariables", addon + ".lua"))
    if not paths:
        return None
    return read(max(paths, key=os.path.getmtime))


# a Lua literal's tokens as the game writes a save: strings, numbers, keys, braces
LUA_TOKENS = re.compile(
    r'--[^\n]*|"([^"\\]*(?:\\.[^"\\]*)*)"|(-?\d+(?:\.\d+)?(?:e[-+]?\d+)?)|\[|\]|=|,|\{|\}|true|false|nil',
    re.I | re.S,
)

ESCAPES = {b"a": b"\a", b"b": b"\b", b"f": b"\f", b"n": b"\n", b"r": b"\r",
           b"t": b"\t", b"v": b"\v", b"\r": b"\n", b"\r\n": b"\n", b"\n\r": b"\n"}


def _escape(match):
    escaped = match[1]
    if escaped.isdigit():
        return bytes([int(escaped)])
    return ESCAPES.get(escaped, escaped)


def lua_table(text, at):
    """The table literal whose `{` is at text[at], as Python (dicts; a list where the keys
    are 1..n)."""
    toks = LUA_TOKENS.finditer(text, at)

    def value(m):
        t = m.group()
        if t == "{":
            return table()
        if m.group(1) is not None:
            word = m.group(1)
            if "\\" not in word:
                return word
            # Decimal escapes are bytes. Several together can encode one UTF-8 character.
            return re.sub(rb"\\([0-9]{1,3}|\r\n|\n\r|.)", _escape, word.encode(), flags=re.S).decode("utf-8", "replace")
        if m.group(2) is not None:
            return float(t) if any(c in t for c in ".eE") else int(t)
        return {"true": True, "false": False}.get(t)

    def table():
        out, n = {}, 0
        for m in toks:
            t = m.group()
            if t == "}":
                break
            if t == "," or t.startswith("--"):
                continue
            if t == "[":
                key = value(next(toks))
                next(toks)  # ]
                next(toks)  # =
                out[key] = value(next(toks))
            else:
                n += 1
                out[n] = value(m)
        if out and all(isinstance(k, int) for k in out) and sorted(out) == list(range(1, len(out) + 1)):
            return [out[k] for k in range(1, len(out) + 1)]
        return out

    next(toks)  # the opening brace
    return table()


def records(text):
    """Every character's trade record in the Market save (Trade.lua), as one list oldest first."""
    start = text.find('["trades"] = {')
    if start < 0:
        return []
    every = lua_table(text, text.index("{", start))
    rows = (t for who in every.values() for t in (who.values() if isinstance(who, dict) else who))
    return sorted((t for t in rows if isinstance(t, dict)), key=lambda t: t.get("at", 0))
