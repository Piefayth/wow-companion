"""Check the shipped Python import graph."""
import ast
from pathlib import Path
import sys


def check(files):
    files = set(files)
    local = {p.stem: p for d in (Path("tools"), Path("tools/data")) for p in d.glob("*.py")}
    for path in files:
        tree = ast.parse(path.read_bytes(), filename=str(path))
        for node in ast.walk(tree):
            names = []
            if isinstance(node, ast.Import):
                names = [alias.name for alias in node.names]
            elif isinstance(node, ast.ImportFrom):
                names = [node.module] if node.module != "data" else [alias.name for alias in node.names]
            for name in names:
                need = local.get((name or "").split(".")[-1])
                if need and need not in files:
                    raise SystemExit(f"{path}:{node.lineno} imports missing {need}")


if __name__ == "__main__":
    check(map(Path, sys.argv[1:]))
