"""Check semantic outcomes in nav_experience.py --json output, including focused runs."""
import json
from pathlib import Path
import sys


def check(row):
    name = row["name"]
    if name.startswith("passage-") or name in ("pier-lip", "pier-return", "harbor"):
        assert row["visible"] and row["result"] == "near", row["result"]
        assert not (row["gaps"] or row["stale"] or row["noLine"]), row["issues"]
        if name == "harbor":
            assert row["taken"] == ["ride"], row["taken"]


if __name__ == "__main__":
    failed = []
    for row in json.loads(Path(sys.argv[1]).read_text())["trips"]:
        try:
            check(row)
        except AssertionError as error:
            failed.append(f'{row["name"]} {error}')
    if failed:
        sys.exit("\n".join(failed))
