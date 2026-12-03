"""Compile every Lua file of ours as the game does, with Lua 5.1 (lupa's lua51).

The addon only ever executes inside the game, so a mistake in it costs a full
write-reload-read cycle to discover. Compiling catches every syntax error and the
compiler's limits: a function closing over more than 60 upvalues failed the whole
Explore tab at load (Harvest_Checklist/Window.lua's build, 2026-12-02), which a
bracket count never could. It will not catch a misspelled name or a bad argument
(tools/luaglobals.py and luarules.py look further). `strip` blanks strings and
comments for those two.

    python -I tools/luacheck.py addon/WowCompanion_Link/Link.lua
    python -I tools/luacheck.py            (every addon, player addon and module file)
"""

import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
from lupa import lua51  # noqa: E402

COMPILE = lua51.LuaRuntime().eval(
    "function(source, name) local _, err = loadstring(source, name) return err end")


def strip(source):
    """The source with strings and comments blanked, and any string left open."""
    out = []
    unterminated = None
    at, line = 0, 1
    length = len(source)
    while at < length:
        char = source[at]
        if char == "\n":
            line += 1
            out.append(char)
            at += 1
            continue
        # long comment or long string: --[[ ]] and [[ ]], with any number of =
        long_bracket = re.compile(r"(--)?\[(=*)\[").match(source, at)
        if long_bracket and (long_bracket.group(1) or source[at] == "["):
            level = long_bracket.group(2)
            close = source.find("]%s]" % level, long_bracket.end())
            body = source[at : close + len(level) + 2] if close != -1 else source[at:]
            line += body.count("\n")
            out.append("\n" * body.count("\n"))
            at += len(body)
            continue
        if source.startswith("--", at):
            stop = source.find("\n", at)
            at = length if stop == -1 else stop
            continue
        if char in "\"'":
            began, at = line, at + 1
            while at < length:
                if source[at] == "\\":
                    at += 2
                    continue
                if source[at] == char:
                    at += 1
                    break
                if source[at] == "\n":
                    # Lua does not allow a raw newline inside a short string, so
                    # this is the "escape arrived as a literal line break" failure
                    unterminated = unterminated or began
                    break
                at += 1
            else:
                unterminated = unterminated or began
            continue
        out.append(char)
        at += 1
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
            found += [os.path.relpath(os.path.join(folder, name), root) for name in files if name.endswith(".lua")]
    return sorted(found)


if __name__ == "__main__":
    paths = sys.argv[1:] or every()
    found = [complaint for path in paths for complaint in check(path)]
    for complaint in found:
        print(complaint)
    print(f"{len(paths)} file(s) compile under Lua 5.1" if not found else f"{len(found)} problem(s)")
    sys.exit(1 if found else 0)
