"""The API surface (tools/api_surface.py) is what its sources make, byte for byte, and names every
widget method by its script object; the client's list of names (ApiNames.lua) reads back whole.

    python -I tools/guard.py tools/test_api_surface.py"""
import os
import re
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402 (Blizzard's UI source, found from a worktree too; Lua 5.1)
import api_names  # noqa: E402
import api_surface  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILES = ("api-1.60.1-signatures.txt", "api-surface.tsv", "api-surface.md")
failures = []


def check(ok, what):
    if not ok:
        failures.append(what)


def read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


# the same sources make the committed files: the surface is a function of its build's sources
source = luagame._ui_source()
with tempfile.TemporaryDirectory() as out:
    api_surface.generate(out, source)
    made = {name: read(os.path.join(out, name)) for name in FILES}
build = api_surface.ui_build(source)
for name in FILES:
    committed = read(os.path.join(ROOT, "docs", name))
    check(committed == made[name], f"docs/{name} is not what the sources make (Blizzard's UI source of build "
                                   f"{build}): python -I tools/guard.py tools/api_surface.py")

# every method row is under a script object of the docs, and every documented method has its row
objects = set()
folder = os.path.join(source, api_surface.GENERATED)
for file in os.listdir(folder):
    if file.endswith(".lua"):
        text = read(os.path.join(folder, file))
        if 'Type = "ScriptObject"' in text:
            objects.add(re.search(r'^\tName = "([^"]+)"', text, re.M).group(1))
rows = [line.split("\t") for line in made["api-surface.tsv"].splitlines()[1:]]
listed = set(read(os.path.join(ROOT, "docs", "api-1.60.1.txt")).splitlines()[1:])
methods = {re.match(r"^([\w]+:\w+)\(", line).group(1) for line in made["api-1.60.1-signatures.txt"].splitlines()
           if re.match(r"^\w+:\w+\(", line)}
check(methods, "no method in the signatures")
named = set()
for row in rows:
    name = row[0]
    if ":" in name:
        check(name.split(":")[0] in objects, f"{name}: a method row not under a script object")
        named.add(name)
    else:
        check(name in listed, f"{name}: a row neither the client listed nor a method under its script object")
check(methods == named, f"methods without their row: {sorted(methods - named)[:5]}")
for name, tier in (("SimpleScriptRegionAPI:SetParent", "protected"), ("SimpleFrameAPI:SetScale", "protected")):
    found = [row for row in rows if row[0] == name]
    check(found and found[0][1] == tier, f"{name} is not {tier}: {found}")

# ApiNames.lua's list reads back as the names it was given, under the build's line
lua = luagame.runtime()
lua.execute("""
fake = { CreateFrame = print, UnitName = print, AddonsOwn = print, NotAFunction = 1,
	C_Spell = { GetSpellInfo = print, GetSpellName = print, Mine = print, field = 2 }, C_Odd_Name = { X = print } }
insecure = { AddonsOwn = true, Mine = true }
""")
load = lua.eval("function(text) local env = setmetatable({ _G = fake, "
                "issecurevariable = function(t, k) return not insecure[k or t] end, "
                "GetBuildInfo = function() return '1.60.1', '71309' end }, { __index = _G }) "
                "local f = assert(loadstring(text)) setfenv(f, env) f() return env.WowCompanion_ApiNames end")
dump = load(read(os.path.join(ROOT, "addon", "WowCompanion_Agent", "ApiNames.lua")))
size, count = dump.Dump()
text = "".join(dump.Page(i, 7) for i in range(1, size // 7 + 2))
build, names = api_names.decode(text)
check(len(text) == size and count == len(names), f"{len(text)} bytes of {size}, {len(names)} names of {count}")
check(build == "1.60.1 71309", f"the build line: {build!r}")
check(sorted(names) == ["C_Spell.GetSpellInfo", "C_Spell.GetSpellName", "CreateFrame", "UnitName"], f"names: {names}")

for failure in failures:
    print("FAIL", failure)
print(f"{len(failures)} failed" if failures else "api surface: ok")
sys.exit(1 if failures else 0)
