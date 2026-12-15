"""tools/requirements.txt is exactly what the shipped tools (packaging/shipped.ps1's
$Tools) import beyond the standard library and the tools themselves, by distribution
name.

    python tools/guard.py tools/test_requirements.py      (needs those installed anywhere, to name them)"""
import ast
import importlib.metadata
import importlib.util
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOLS = os.path.join(ROOT, "tools")
sys.path.insert(0, TOOLS)
import game  # noqa: E402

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


def check():
    missing = game.lacking() + [p for p in ('numpy', 'scipy') if not importlib.util.find_spec(p)]
    assert not missing, f'Install tools/requirements-dev.txt, missing {missing}'
    shipped = re.findall(r'"tools/([\w/]+)\.py"', open(os.path.join(ROOT, "packaging", "shipped.ps1"), encoding="utf-8").read())
    imported = set()
    for tool in shipped:
        assert tool in OWN_FILES, f"tools/{tool}.py listed to ship, but not found under tools/"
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
