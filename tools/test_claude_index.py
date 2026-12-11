"""CLAUDE.md's index of the parts, held to the tree (python -I tools/guard.py tools/test_claude_index.py).

The index is the lines of its "## Parts" section that begin "- `<path>`". Every addon folder
(addon/*), every crate (crates/*) and every top-level Rust module and agent engine has a line, a family of
folders by one line whose path ends in `*` (`addon/WowCompanion_Walk*/`); every repository path
written in backticks anywhere in the section exists. A part added without its line, or a line
left after its part went, fails here.
"""
import glob
import os
import re
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
REPO_PATH = re.compile(r"`((?:addon|crates|src|tools|docs|agent|packaging|integrations)/[^`\s]*)`")


def main():
    text = open(os.path.join(ROOT, "CLAUDE.md"), encoding="utf-8").read()
    section = re.search(r"^## Parts\n(.*?)(?=^## )", text, re.M | re.S)
    if not section:
        print("FAIL CLAUDE.md has no ## Parts section")
        sys.exit(1)
    body = section.group(1)
    heads = [m.group(1).rstrip("/") for m in re.finditer(r"^- `([^`]+)`", body, re.M)]
    fails = []

    def indexed(path):
        return any(path == h or (h.endswith("*") and path.startswith(h[:-1])) for h in heads)

    parts = [p.replace(os.sep, "/") for p in
             glob.glob("addon/*/", root_dir=ROOT) + glob.glob("crates/*/", root_dir=ROOT)]
    parts = [p.rstrip("/") for p in parts] + [p.replace(os.sep, "/") for pattern in ("src/*.rs", "src/agent/engine/*.rs")
                                               for p in glob.glob(pattern, root_dir=ROOT)]
    for part in sorted(parts):
        if not indexed(part):
            fails.append(f"{part} has no line in CLAUDE.md's Parts")
    for path in sorted(set(REPO_PATH.findall(body))):
        if not glob.glob(path.rstrip("/"), root_dir=ROOT):
            fails.append(f"CLAUDE.md's Parts names {path}, which does not exist")
    for f in fails:
        print("FAIL", f)
    print(f"claude index: {len(heads)} lines, {len(parts)} parts, {len(fails)} failed")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
