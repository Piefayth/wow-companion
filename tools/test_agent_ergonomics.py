"""Source checks for the always-loaded prompt, on-demand getter list, developer commands, and the
repository paths our files name.

Every tracked file outside the records of the past names a repository path in backticks only while it
exists, or while git ignores it (a build's output, the cloned UI source); `<...>` is a placeholder and
`{a,b}` names each. Every tracked Markdown file outside the records runs a build tool only through its
guard. The records (`RECORDS`: history, looks, proposals, releases, reviews) keep the paths and commands
of their day.
"""
from pathlib import Path
import glob
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LIMITS = {"rules.md": 22872, "think.md": 3565, "dev-load.md": 1212}
RECORDS = ("docs/history.md", "docs/looks.md", "docs/proposals", "docs/releases", "docs/reviews")
TOP = "addon|agent|crates|docs|integrations|packaging|src|tests|tools"
ESTIMATE = re.compile(r"[\x7e\uff5e][ \t]*(?=[+-]?(?:[0-9]|[.][0-9]))")
GUARDED = re.compile(r"(?<![\w.-])wc-dev(?:\.exe)?[ \t]+cargo\b")
CARGO = re.compile(r"(?i)(?<![\w.-])cargo(?:\.exe|\.py)?(?![\w.-])")
REPO_PATH = re.compile(rf"`((?:{TOP})/[^`\s]*)`")


def expand(path):
    m = re.search(r"\{([^{}]*)\}", path)
    if not m:
        return [path]
    return [p for part in m[1].split(",") for p in expand(path[:m.start()] + part + path[m.end():])]


def missing_paths(text):
    named = {p.rstrip("/") for m in REPO_PATH.finditer(text) if "<" not in m[1]
             for p in expand(re.sub(r":(?:\d[\d,-]*|:[\w:]+)$", "", m[1]))}
    absent = sorted(p for p in named if not glob.glob(p, root_dir=ROOT))
    if not absent:
        return []
    # an absent path matches a directory pattern (`docs/wow-ui-source/`) only through what is inside it
    asked = "".join(f"{p}\0{p}/_\0" for p in absent).encode()
    out = subprocess.run(["git", "check-ignore", "--no-index", "--stdin", "-z"], input=asked, cwd=ROOT,
                         capture_output=True).stdout.decode()
    ignored = {line.removesuffix("/_") for line in out.split("\0")}
    return [p for p in absent if p not in ignored]


def living(*command):
    """The tracked files outside the records that a git command lists."""
    excluded = [f":(exclude){record}" for record in RECORDS]
    run = subprocess.run(["git", *command, *excluded], cwd=ROOT, capture_output=True, check=False)
    assert run.returncode in (0, 1) and not run.stderr, run.stderr.decode()
    return set(filter(None, run.stdout.decode().split("\0")))


def stale(path):
    gone = missing_paths(path.read_text(encoding="utf-8"))
    assert not gone, f"{path} names {', '.join(gone)}, which do not exist"


def check(path, registry):
    stale(path)
    text = path.read_text(encoding="utf-8")
    if path.name in LIMITS:
        size, limit = len(text.encode()), LIMITS[path.name]
        report = f"{path.name} actual {size}, limit {limit}, delta {size-limit:+d}"
        assert size <= limit, report
        print(report)
    if path.parent.name == "agent":
        match = ESTIMATE.search(text)
        assert not match, f"{path} numeric estimate at offset {match.start()}"
    if path.name == "code.md" and path.parent.name == "agent":
        blocks = re.findall(r"(?ms)^\x60{3}game_read-getters\n(.*?)^\x60{3}$", text)
        assert len(blocks) == 1, "expected one getter reference"
        names = blocks[0].split()
        assert len(names) == len(set(names)) == 58 and set(names) == registry, "getter mismatch"
    examples = re.compile(r"(?ms)(\x60+|\x7e{3,})(.+?)\1|^(?: {4}|\t)([^\n]+)")
    for match in examples.finditer(text):
        code = match[2] or match[3]
        assert not CARGO.search(GUARDED.sub("", code)), f"{path} unguarded command {code!r}"


def mutations(registry):
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp) / "agent"
        folder.mkdir()
        valid = folder / "example.md"
        valid.write_text("Cargo is required. Use \x60wc-dev cargo test -j 2\x60.", encoding="utf-8")
        check(valid, registry)
        valid.write_text("\x60src/{main,run}.rs\x60 \x60src/main.rs:12\x60 \x60addon/WowCompanion_Walk*/\x60 "
                         "\x60docs/releases/v<version>.md\x60 \x60docs/wow-ui-source\x60 "
                         "\x60crates/wc-dev/target/release/wc-dev.exe\x60", encoding="utf-8")
        check(valid, registry)

        def reject(name, text, expected):
            path = folder / name
            path.write_text(text, encoding="utf-8")
            try:
                check(path, registry)
            except AssertionError as error:
                assert expected in str(error), error
            else:
                raise AssertionError(f"accepted mutation in {name}")

        for name, limit in LIMITS.items():
            text = (ROOT / "agent" / name).read_text(encoding="utf-8")
            reject(name, text + "x" * (limit-len(text.encode())+1), "delta +1")
        code = (ROOT / "agent/code.md").read_text(encoding="utf-8")
        for replacement in ("GetWrong", "GetMoney GetMoney"):
            reject("code.md", code.replace("GetMoney", replacement), "getter mismatch")
        for cmd in ("cargo build", "cd x && cargo test", r'& ".\cargo.exe" test', "other-wc-dev cargo test"):
            reject("example.md", f"\x60{cmd}\x60", "unguarded")
        reject("example.md", "\x60\x60\x60sh\ncargo test\n\x60\x60\x60", "unguarded")
        reject("example.md", "    Cargo.exe build", "unguarded")
        reject("example.md", "\x7e\x7e\x7eps1\nCARGO TEST\n\x7e\x7e\x7e", "unguarded")
        for text in ("\x7e13 s", "\uff5e -.1"):
            reject("example.md", text, "numeric estimate")
        for text in ("\x60tools/no_such_tool.py\x60", "\x60src/{main,no_such}.rs\x60", "\x60docs/no_such/\x60"):
            reject("example.md", text, "which do not exist")


def main():
    assert all((ROOT / record).exists() for record in RECORDS), "a record named in RECORDS is gone"
    docs = living("ls-files", "-z", "--", "*.md")
    assert {"agent/" + name for name in (*LIMITS, "code.md")} <= docs
    source = (ROOT / "src/mcp/live.rs").read_text(encoding="utf-8")
    literal, = re.findall(r'const GETTERS: &str = "([^"]+)";', source)
    names = literal.replace("\\\n", "").split()
    assert len(names) == len(set(names)) == 58
    for path in sorted(docs):
        check(ROOT / path, set(names))
    naming = living("grep", "-I", "-l", "-z", "-E", f"\x60({TOP})/", "--", ".") - docs
    for path in sorted(naming):
        stale(ROOT / path)
    mutations(set(names))
    print(f"{len(docs)} documents, {len(naming)} other files naming repository paths, "
          "58 getters and negative cases passed")


if __name__ == "__main__":
    main()
