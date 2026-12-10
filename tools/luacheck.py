"""Compile every Lua file of ours as the game does, with Lua 5.1 (lupa's lua51).

The addon only ever executes inside the game, so a mistake in it costs a full
write-reload-read cycle to discover. Compiling catches every syntax error and the
compiler's limits: a function closing over more than 60 upvalues failed the whole
Explore tab at load (Harvest_Checklist/Window.lua's build, 2026-12-02), which a
bracket count never could. It will not catch a misspelled name or a bad argument
(tools/luaglobals.py and luarules.py look further). `strip` blanks strings and
comments for those two.

    python -I tools/guard.py tools/luacheck.py addon/WowCompanion_Link/Link.lua
    python -I tools/guard.py tools/luacheck.py            (every addon, player addon and module file)
"""

import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
from lupa import lua51  # noqa: E402

COMPILE = lua51.LuaRuntime().eval(
    "function(source, name) local _, err = loadstring(source, name) return err end")


# what strip looks for, the first at a place winning: a long comment, a long string (--[[ ]] and
# [[ ]], with any number of =), a line comment, a short string's quote
_TOKEN = re.compile(r"--\[(=*)\[|\[(=*)\[|--|[\"']")
# a short string's inside: an escape (a backslash and what follows it, a line break too) or any
# character but its quote, a backslash and a raw line break (which Lua refuses in one)
_SHORT = {q: re.compile(r"[^%s\\\n]*(?:(?:\\.|\\\Z)[^%s\\\n]*)*" % (q, q), re.S) for q in "\"'"}


def strip(source):
    """The source with strings and comments blanked (a long one's line breaks kept), and the line
    of the first short string left open (None). A scan from one of _TOKEN's to the next: a
    character at a time it was most of luarules' and luaglobals' minute."""
    out = []
    unterminated = None
    at, length = 0, len(source)
    while True:
        m = _TOKEN.search(source, at)
        if not m:
            out.append(source[at:])
            break
        out.append(source[at:m.start()])
        token = m.group(0)
        if token[-1] == "[":
            level = m.group(1) if m.group(1) is not None else m.group(2)
            close = source.find("]%s]" % level, m.end())
            stop = close + len(level) + 2 if close != -1 else length
            out.append("\n" * source.count("\n", m.start(), stop))
            at = stop
        elif token == "--":
            stop = source.find("\n", m.end())
            at = length if stop == -1 else stop
        else:
            at = _SHORT[token].match(source, m.end()).end()
            if at < length and source[at] == token:
                at += 1
            elif unterminated is None:
                # a raw line break, or the source's end: the "escape arrived as a literal line
                # break" failure
                unterminated = source.count("\n", 0, m.start()) + 1
    return "".join(out), unterminated


def check(path):
    """Compile errors from Lua 5.1, the game's: syntax, and the compiler's limits
    (60 upvalues a function, 200 locals), which a file over them meets only at load."""
    with open(path, "rb") as handle:
        source = handle.read()
    error = COMPILE(source, "@" + path)
    return [error] if error else []


def every():
    """Every Lua file the game loads from this repository: the addons, this player's own
    and the agent's modules."""
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    found = []
    for top in (os.path.join(root, "addon"), os.path.join(game.DATA, "addons"), os.path.join(game.DATA, "modules")):
        for folder, _, files in os.walk(top):
            found += [game.rel(os.path.join(folder, name), root) for name in files if name.endswith(".lua")]
    return sorted(found)


if __name__ == "__main__":
    paths = sys.argv[1:] or every()
    found = [complaint for path in paths for complaint in check(path)]
    for complaint in found:
        print(complaint)
    print(f"{len(paths)} file(s) compile under Lua 5.1" if not found else f"{len(found)} problem(s)")
    sys.exit(1 if found else 0)
