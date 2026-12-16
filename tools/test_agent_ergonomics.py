"""Hold the agents' prompts and getter list to their limits and guard build commands in living Markdown."""
from pathlib import Path
import re
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from living import ROOT, living

LIMITS = {"rules.md": 22115, "think.md": 3462, "dev-load.md": 1212}
ESTIMATE = re.compile(r"[\x7e\uff5e][ \t]*(?=[+-]?(?:[0-9]|[.][0-9]))")
GUARDED = re.compile(r"(?<![\w.-])wc-dev(?:\.exe)?[ \t]+cargo\b")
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
        valid.write_text("Cargo is required. Use \x60wc-dev cargo test -j 2\x60.", encoding="utf-8")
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


def main():
    docs = living("ls-files", "-z", "--", "*.md")
    assert {"agent/" + name for name in (*LIMITS, "code.md")} <= docs
    source = (ROOT / "src/mcp/live.rs").read_text(encoding="utf-8")
    literal, = re.findall(r'const GETTERS: &str = "([^"]+)";', source)
    names = literal.replace("\\\n", "").split()
    assert len(names) == len(set(names)) == 58
    for path in sorted(docs):
        check(ROOT / path, set(names))
    mutations(set(names))
    print(f"{len(docs)} documents, 58 getters and negative cases passed")


if __name__ == "__main__":
    main()
