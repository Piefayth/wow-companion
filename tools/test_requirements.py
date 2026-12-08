"""tools/requirements.txt is exactly what the shipped tools (packaging/shipped.ps1's
$Tools) import beyond the standard library and the tools themselves, by distribution
name; and each shipped tool has game imported before any of those, since importing game
puts the packages' folder (game.PACKAGES) in reach:

    python tools/test_requirements.py      (needs those installed anywhere, to name them)"""
import ast
import importlib.metadata
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOLS = os.path.join(ROOT, "tools")
sys.path.insert(0, TOOLS)
import game  # noqa: E402, F401  (the packages in reach, to name their distributions)

# the tools and their data importers (tools/data, which farm.py and item_availability.py import)
OWN_FILES = {name[:-3]: os.path.join(TOOLS, name)
             for name in os.listdir(TOOLS) if name.endswith(".py")}
for _sub in ("data",):
    _folder = os.path.join(TOOLS, _sub)
    for _name in os.listdir(_folder):
        if _name.endswith(".py"):
            _path = os.path.join(_folder, _name)
            OWN_FILES[f"{_sub}/{_name[:-3]}"] = _path
            OWN_FILES.setdefault(_name[:-3], _path)
OWN_PACKAGES = {"data"}
OWN = set(OWN_FILES) | OWN_PACKAGES


def tree(tool):
    return ast.parse(open(OWN_FILES[tool], encoding="utf-8").read())


def names(node):
    """The top-level module names an import statement brings in."""
    if isinstance(node, ast.Import):
        return {a.name.split(".")[0] for a in node.names}
    if isinstance(node, ast.ImportFrom) and node.module and not node.level:
        return {node.module.split(".")[0]}
    return set()


def third(found):
    return found - set(sys.stdlib_module_names) - OWN


_GAME = {}


def brings_game(tool):
    """Whether importing the tool imports game (its module-level imports, transitively)."""
    if tool not in OWN_FILES:
        return False
    if tool not in _GAME:
        _GAME[tool] = False
        _GAME[tool] = any(n == "game" or (n in OWN_FILES and brings_game(n))
                          for node in tree(tool).body for n in names(node))
    return _GAME[tool]


def check():
    shipped = re.findall(r'"tools/([\w/]+)\.py"', open(os.path.join(ROOT, "packaging", "shipped.ps1"), encoding="utf-8").read())
    imported = set()
    for tool in shipped:
        assert tool in OWN_FILES, f"tools/{tool}.py listed to ship, but not found under tools/"
        body = tree(tool).body
        reached = False
        for node in body:
            found = names(node)
            assert reached or not third(found), f"tools/{tool}.py imports {sorted(third(found))} before game"
            reached = reached or any(n == "game" or (n in OWN_FILES and brings_game(n)) for n in found)
        nested = {n for node in ast.walk(tree(tool)) if node not in body for n in third(names(node))}
        assert not nested or brings_game(tool), f"tools/{tool}.py imports {sorted(nested)} and never game"
        imported |= {n for node in ast.walk(tree(tool)) for n in third(names(node))}
    by_module = importlib.metadata.packages_distributions()
    unknown = sorted(m for m in imported if m not in by_module)
    assert not unknown, f"not installed here, so their distributions are unknown: {unknown}"
    needed = {d.lower() for m in imported for d in by_module[m]}
    listed = {re.split(r"[<>=!~;\s\[]", line.strip(), 1)[0].lower()
              for line in open(os.path.join(TOOLS, "requirements.txt"), encoding="utf-8")
              if line.strip() and not line.startswith("#")}
    assert needed == listed, f"tools/requirements.txt lists {sorted(listed)}; the shipped tools import {sorted(needed)}"
    print("requirements: all checks pass")


if __name__ == "__main__":
    check()
