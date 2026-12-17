"""Every standing plant (tools/plants/**/*.patch, run by `wc-dev plant`) applies to the tree as it
is, so a plant cannot rot unseen. Each patch's target files are read here too, which is what
selects this check when one of them changes."""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def targets(patch):
    out = subprocess.run(["git", "apply", "--numstat", "-z", patch], cwd=ROOT, check=True,
                         capture_output=True).stdout.decode()
    fields = iter(out.split("\0"))
    for record in fields:
        if not record:
            continue
        path = record.split("\t", 2)[2]
        yield from ([next(fields), next(fields)] if not path else [path])


def main():
    patches = sorted((ROOT / "tools" / "plants").rglob("*.patch"))
    assert patches, "no standing plants"
    stale = []
    for patch in patches:
        for target in targets(patch):
            if (ROOT / target).is_file():
                (ROOT / target).read_bytes()
        check = subprocess.run(["git", "apply", "--check", patch], cwd=ROOT, capture_output=True, text=True)
        if check.returncode:
            stale.append(f"{patch.relative_to(ROOT).as_posix()}: {check.stderr.strip()}")
    assert not stale, "plants that no longer apply (re-anchor each to the code it plants into):\n" + "\n".join(stale)
    print(f"plants: all {len(patches)} apply")


if __name__ == "__main__":
    sys.exit(main())
