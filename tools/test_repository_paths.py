"""Check the Parts index and repository paths in backticks, including arguments in commands."""
import glob
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from living import RECORDS, ROOT, git_paths, living

# Fences start on their own line. An inline span can wrap, but ends within its paragraph.
SPAN = re.compile(r"(?ms)^(\x60{3,})[^\n]*\n(.*?)^\1$"
                  r"|(?<!\x60)(\x60+)([^\x60\n]+(?:\n[^\x60\n]+)*)\3(?!\x60)")


def expand(path):
    m = re.search(r"\{([^{}]*)\}", path)
    if not m:
        yield path
        return
    for part in m[1].split(","):
        yield from expand(path[:m.start()] + part + path[m.end():])


def references(text, roots):
    for span in SPAN.finditer(text):
        for token in (span[2] or span[4] or '').split():
            value = re.sub(r"^--[\w-]+=", "", token)
            path = value.strip("'\"").replace("\\", "/").removeprefix("./")
            folder, slash, _ = path.partition("/")
            if slash and folder in roots and "<" not in path:
                yield from expand(re.sub(r":(?:\d[\d,-]*|:[\w:]+)$", "", path).rstrip("/"))


def missing_paths(paths):
    absent = {p for p in paths if not glob.glob(p, root_dir=ROOT)}
    if not absent:
        return set()
    # A directory-only ignore rule also matches descendants of an absent directory.
    asked = "".join(f"{p}\0{p}/_\0" for p in absent).encode()
    ignored = git_paths("check-ignore", "--no-index", "--stdin", "-z", data=asked)
    return absent - {p.removesuffix("/_") for p in ignored}


def check_index():
    text = (ROOT / "docs/architecture.md").read_text(encoding="utf-8")
    section = re.search(r"^## Parts\n(.*?)(?=^## |\Z)", text, re.M | re.S)
    assert section, "docs/architecture.md has no Parts section"
    heads = {h.rstrip("/") for h in re.findall(r"^- `([^`]+)`", section[1], re.M)}
    patterns = ("addon/*/", "crates/*/", "src/*.rs", "src/agent/engine/*.rs")
    parts = {
        p.relative_to(ROOT).as_posix()
        for pattern in patterns
        for p in ROOT.glob(pattern)
        if not pattern.endswith("/") or p.is_dir()
    }
    families = tuple(h[:-1] for h in heads if h.endswith("*"))
    missing = {p for p in parts - heads if not p.startswith(families)}
    assert not missing, f"Missing from docs/architecture.md Parts: {sorted(missing)}"
    return len(parts)


def examples(roots):
    spans = [
        "src/{main,run}.rs", "src/main.rs:12", "addon/WowCompanion_Walk*/", "docs/releases/v<version>.md",
        "docs/wow-ui-source", "crates/wc-dev/target/release/wc-dev.exe",
        "tools/no_such_tool.py", "src/{main,no_such}.rs", "docs/no_such/",
        "python -I tools/guard.py tools/no_such_test.py",
        "wc-dev cargo test --manifest-path=crates/wrong/Cargo.toml",
        "worker/no_such.py", "assets/no_such.png", ".github/workflows/no_such.yml",
        "python tools/missing.py\n//! tools/also_missing.py --check",
    ]
    text = "A literal \x60 in source\n\ntools/outside.py\n\n" + " ".join(f"\x60{s}\x60" for s in spans)
    text += "\n\x60\x60\x60sh\npython tools/guard.py\n\npython tools/fenced.py\n\x60\x60\x60"
    paths = set(references(text, roots))
    assert {"tools/guard.py", "src/run.rs", "src/main.rs", "docs/wow-ui-source"} <= paths
    gone = missing_paths(paths)
    assert gone == {
        "tools/no_such_tool.py", "src/no_such.rs", "docs/no_such", "tools/no_such_test.py",
        "worker/no_such.py", "assets/no_such.png", ".github/workflows/no_such.yml",
        "tools/missing.py", "tools/also_missing.py", "tools/fenced.py", "crates/wrong/Cargo.toml",
    }, gone


def main():
    assert all((ROOT / record).exists() for record in RECORDS), "a record named in RECORDS is gone"
    roots = git_paths("ls-tree", "-d", "--name-only", "-z", "HEAD")
    examples(roots)
    parts = check_index()
    sources = {}
    files = living("grep", "-I", "-l", "-z", "-F", "\x60", "--", ".")
    assert "CLAUDE.md" in files
    for name in files:
        for path in references((ROOT / name).read_text(encoding="utf-8"), roots):
            sources.setdefault(path, set()).add(name)
    gone = missing_paths(sources)
    assert not gone, "\n".join(f"{name} names missing {p}" for p in sorted(gone) for name in sorted(sources[p]))
    print(f"{parts} indexed parts, {len(sources)} paths in {len(files)} files and negative cases passed")


if __name__ == "__main__":
    main()
