"""Source checks for the always-loaded prompt, on-demand getter list and developer commands."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LIMITS = {"rules.md": 22872, "think.md": 3565, "dev-load.md": 1212}
DOCS = ("CLAUDE.md", "CONTRIBUTING.md", "README.md", "docs/review.md", "docs/game-code-rules.md")
ESTIMATE = re.compile(r"[\x7e\uff5e][ \t]*(?=[+-]?(?:[0-9]|[.][0-9]))")
GUARDED = re.compile(r"(?<![\w./\\-])python[ \t]+-I[ \t]+tools/guard\.py[ \t]+tools/cargo\.py\b")
CARGO = re.compile(r"(?i)(?<![\w.-])cargo(?:\.exe|\.py)?(?![\w.-])")


def check(path, registry):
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
        valid.write_text("Cargo is required. Use \x60python -I tools/guard.py tools/cargo.py test\x60.", encoding="utf-8")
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
        for cmd in ("cargo build", "cd x && cargo test", r'& ".\cargo.exe" test', "python tools/cargo.py test"):
            reject("example.md", f"\x60{cmd}\x60", "unguarded")
        reject("example.md", "\x60\x60\x60sh\ncargo test\n\x60\x60\x60", "unguarded")
        reject("example.md", "    Cargo.exe build", "unguarded")
        reject("example.md", "\x7e\x7e\x7eps1\nCARGO TEST\n\x7e\x7e\x7e", "unguarded")
        for text in ("\x7e13 s", "\uff5e -.1"):
            reject("example.md", text, "numeric estimate")


def main():
    files = subprocess.check_output(["git", "ls-files", "-z", "--", "agent/*.md"], cwd=ROOT)
    paths = files.decode().rstrip("\0").split("\0")
    assert {"agent/" + name for name in (*LIMITS, "code.md")} <= set(paths)
    source = (ROOT / "src/mcp/live.rs").read_text(encoding="utf-8")
    literal, = re.findall(r'const GETTERS: &str = "([^"]+)";', source)
    names = literal.replace("\\\n", "").split()
    assert len(names) == len(set(names)) == 58
    for path in (*paths, *DOCS):
        check(ROOT / path, set(names))
    mutations(set(names))
    print(f"{len(paths)} agent documents, {len(DOCS)} developer documents, 58 getters and negative cases passed")


if __name__ == "__main__":
    main()
